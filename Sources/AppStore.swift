import SwiftUI
import Combine

@MainActor
final class AppStore: ObservableObject {

    @Published private(set) var displays: [DisplayUnit] = []
    /// 每块屏当前在界面上选定的分辨率 / 刷新率 / 旋转
    @Published private(set) var selections: [String: Selection] = [:]
    /// 从左到右的排列顺序
    @Published private(set) var order: [String] = []
    @Published private(set) var mainID: String = ""
    @Published var align: AlignMode = .center
    @Published var status: String = "正在读取显示器…"
    @Published var isAvailable = true

    var maxDisplays: Int { 6 }

    // MARK: - 读取

    func reload() {
        isAvailable = DisplayService.isAvailable
        guard isAvailable else {
            status = "未安装 displayplacer，请先执行：brew install displayplacer"
            displays = []
            return
        }

        let list = DisplayService.list()
        displays = list
        guard !list.isEmpty else {
            status = "没有检测到显示器"
            return
        }

        // 保持用户手动排好的顺序，新出现的屏追加到右侧
        var newOrder = order.filter { id in list.contains { $0.id == id } }
        for unit in list.sorted(by: { $0.ox < $1.ox }) where !newOrder.contains(unit.id) {
            newOrder.append(unit.id)
        }
        order = newOrder

        if let systemMain = list.first(where: { $0.isMain }) {
            mainID = systemMain.id
        } else if !list.contains(where: { $0.id == mainID }) {
            mainID = newOrder.first ?? ""
        }

        var newSelections: [String: Selection] = [:]
        for unit in list {
            let rotation = unit.rotation
            let options = unit.sizeOptions(for: rotation)
            let exact = options.first { "\($0.w)x\($0.h)" == unit.resolution && $0.scaling == unit.scaling }
            let loose = options.first { "\($0.w)x\($0.h)" == unit.resolution }
            let fallback = options.min {
                abs($0.w * $0.h - Self.area(unit.resolution)) < abs($1.w * $1.h - Self.area(unit.resolution))
            }
            guard let size = exact ?? loose ?? fallback else { continue }
            let hzOptions = unit.refreshOptions(matching: size, rotation: rotation)
            let hz = hzOptions.contains(unit.hz) ? unit.hz : (hzOptions.first ?? unit.hz)
            newSelections[unit.id] = Selection(size: size, hz: hz, rotation: rotation)
        }
        selections = newSelections
        status = "已读取 \(list.count) 块屏幕，当前布局与系统一致"
    }

    // MARK: - 查询

    func selection(for id: String) -> Selection? { selections[id] }

    /// "2304x1296" -> 2985984
    private static func area(_ resolution: String) -> Int {
        let parts = resolution.lowercased().split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else { return 0 }
        return w * h
    }

    func display(for id: String) -> DisplayUnit? { displays.first { $0.id == id } }

    func index(of id: String) -> Int { (order.firstIndex(of: id) ?? 0) + 1 }

    var orderedDisplays: [DisplayUnit] {
        order.compactMap { id in displays.first { $0.id == id } }
    }

    // MARK: - 修改

    func setSize(_ size: DisplayMode, for id: String) {
        guard let unit = display(for: id), var sel = selections[id] else { return }
        let hzOptions = unit.refreshOptions(matching: size, rotation: sel.rotation)
        sel.size = size
        if !hzOptions.contains(sel.hz) { sel.hz = hzOptions.first ?? sel.hz }
        selections[id] = sel
    }

    func setRefresh(_ hz: Int, for id: String) {
        guard var sel = selections[id] else { return }
        sel.hz = hz
        selections[id] = sel
    }

    func setRotation(_ rotation: Int, for id: String) {
        guard let unit = display(for: id), var sel = selections[id] else { return }
        let options = unit.sizeOptions(for: rotation)
        guard !options.isEmpty else { return }

        // 换成新角度下「缩放属性相同、面积最接近」的档位，竖屏/横屏互转时观感最自然
        let targetArea = sel.size.w * sel.size.h
        let sameScaling = options.filter { $0.scaling == sel.size.scaling }
        let pool = sameScaling.isEmpty ? options : sameScaling
        let best = pool.min {
            abs($0.w * $0.h - targetArea) < abs($1.w * $1.h - targetArea)
        } ?? pool[0]

        let hzOptions = unit.refreshOptions(matching: best, rotation: rotation)
        sel.rotation = rotation
        sel.size = best
        sel.hz = hzOptions.contains(sel.hz) ? sel.hz : (hzOptions.first ?? sel.hz)
        selections[id] = sel
    }

    func move(_ id: String, offset: Int) {
        guard let index = order.firstIndex(of: id) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
    }

    func makeMain(_ id: String) {
        mainID = id
    }

    // MARK: - 计算布局

    /// 根据「从左到右的顺序 + 主屏 + 对齐方式」算出每块屏的真实原点
    func plan() -> [DisplayConfig] {
        let units = orderedDisplays.filter { selections[$0.id] != nil }
        guard !units.isEmpty else { return [] }

        var offsetByID: [String: Int] = [:]
        var cursor = 0
        for unit in units {
            offsetByID[unit.id] = cursor
            cursor += selections[unit.id]!.size.w
        }

        let mainOffset = offsetByID[mainID] ?? 0
        let maxHeight = units.compactMap { selections[$0.id]?.size.h }.max() ?? 0

        return units.map { unit in
            let sel = selections[unit.id]!
            let x = (offsetByID[unit.id] ?? 0) - mainOffset
            let height = sel.size.h
            let y: Int
            switch align {
            case .top: y = 0
            case .bottom: y = maxHeight - height
            case .center: y = (maxHeight - height) / 2
            }
            return DisplayConfig(id: unit.id, mode: sel.mode, rotation: sel.rotation, ox: x, oy: y)
        }
    }

    var commandText: String {
        let args = plan().map { "\"\($0.argument)\"" }.joined(separator: " \\\n  ")
        return args.isEmpty ? "" : "displayplacer \(args)"
    }

    // MARK: - 执行

    func apply() {
        let configs = plan()
        guard !configs.isEmpty else {
            status = "没有可应用的配置"
            return
        }
        let (ok, output) = DisplayService.apply(configs, mainID: mainID)
        if ok {
            status = "已应用：\(configs.count) 块屏幕的布局"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                self?.reload()
            }
        } else {
            status = "应用失败：\(output)"
        }
    }

    func copyCommand() {
        let text = commandText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = "命令已复制到剪贴板"
    }
}