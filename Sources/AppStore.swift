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
    @Published private(set) var statusIsError = false
    @Published var isAvailable = true
    @Published private(set) var isApplying = false
    @Published var filterText: String = "" {
        didSet { if filterText != oldValue { objectWillChange.send() } }
    }
    /// 未保存的布局改动（选分辨率/旋转/顺序/主屏/对齐后为 true）
    @Published private(set) var hasPendingChanges = false

    private var applyInFlight = false
    private var reloadGeneration = 0

    var maxDisplays: Int { 6 }

    // MARK: - 读取

    func reload() {
        reloadGeneration += 1
        let generation = reloadGeneration
        isAvailable = DisplayService.isAvailable
        guard isAvailable else {
            setStatus("未安装 displayplacer，请先执行：brew install displayplacer", isError: true)
            displays = []
            selections = [:]
            order = []
            mainID = ""
            hasPendingChanges = false
            return
        }

        let (code, output) = DisplayService.run(["list"])
        guard code == 0 else {
            setStatus(DisplayService.describeFailure(code: code, output: output), isError: true)
            displays = []
            selections = [:]
            order = []
            mainID = ""
            hasPendingChanges = false
            return
        }
        let list = DisplayService.parseList(output)
        displays = list
        guard !list.isEmpty else {
            setStatus("没有检测到显示器（热插拔或休眠后可按「刷新」重试）", isError: true)
            selections = [:]
            order = []
            mainID = ""
            hasPendingChanges = false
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
        guard generation == reloadGeneration else { return }
        setStatus("已读取 \(list.count) 块屏幕，当前布局与系统一致")
        hasPendingChanges = false
    }

    private func setStatus(_ text: String, isError: Bool = false) {
        status = text
        statusIsError = isError
    }

    private func markChanged() {
        hasPendingChanges = true
        if !statusIsError { status = "布局已调整，点「应用布局」生效" }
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

    /// 按筛选词过滤卡片（只改视图展示，不影响布局计算）
    var visibleDisplays: [DisplayUnit] {
        LayoutLogic.filterDisplays(orderedDisplays, query: filterText)
    }

    // MARK: - 修改

    func setSize(_ size: DisplayMode, for id: String) {
        guard let unit = display(for: id), var sel = selections[id] else { return }
        let hzOptions = unit.refreshOptions(matching: size, rotation: sel.rotation)
        sel.size = size
        if !hzOptions.contains(sel.hz) { sel.hz = hzOptions.first ?? sel.hz }
        selections[id] = sel
        markChanged()
    }

    func setRefresh(_ hz: Int, for id: String) {
        guard let unit = display(for: id), var sel = selections[id] else { return }
        let valid = unit.refreshOptions(matching: sel.size, rotation: sel.rotation)
        sel.hz = valid.contains(hz) ? hz : (valid.first ?? max(1, hz))
        selections[id] = sel
        markChanged()
    }

    func setRotation(_ rotation: Int, for id: String) {
        guard let unit = display(for: id), var sel = selections[id] else { return }
        let normalized = LayoutLogic.normalizeRotation(rotation, fallback: sel.rotation)
        let options = unit.sizeOptions(for: normalized)
        guard !options.isEmpty else { return }

        // 换成新角度下「缩放属性相同、面积最接近」的档位，竖屏/横屏互转时观感最自然
        let targetArea = sel.size.w * sel.size.h
        let sameScaling = options.filter { $0.scaling == sel.size.scaling }
        let pool = sameScaling.isEmpty ? options : sameScaling
        let best = pool.min {
            abs($0.w * $0.h - targetArea) < abs($1.w * $1.h - targetArea)
        } ?? pool[0]

        let hzOptions = unit.refreshOptions(matching: best, rotation: normalized)
        sel.rotation = normalized
        sel.size = best
        sel.hz = hzOptions.contains(sel.hz) ? sel.hz : (hzOptions.first ?? sel.hz)
        selections[id] = sel
        markChanged()
    }

    func move(_ id: String, offset: Int) {
        guard let index = order.firstIndex(of: id) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
        markChanged()
    }

    func makeMain(_ id: String) {
        guard displays.contains(where: { $0.id == id }), mainID != id else { return }
        mainID = id
        markChanged()
    }

    // MARK: - 计算布局

    /// 根据「从左到右的顺序 + 主屏 + 对齐方式」算出每块屏的真实原点
    func plan() -> [DisplayConfig] {
        LayoutLogic.plan(units: displays, selections: selections, order: order,
                         mainID: mainID, align: align)
    }

    var commandText: String {
        LayoutLogic.commandText(plan())
    }

    // MARK: - 执行

    func apply() {
        // 防重入：正在下发时重复点击/快捷键直接忽略
        guard !applyInFlight, !isApplying else { return }
        let configs = plan()
        guard !configs.isEmpty else {
            setStatus("没有可应用的配置", isError: true)
            return
        }
        applyInFlight = true
        isApplying = true
        setStatus("正在应用 \(configs.count) 块屏幕的布局…")
        let generation = reloadGeneration
        let targetMainID = mainID
        // 放到后台执行，让进度提示先渲染出来，也避免阻塞主线程
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = DisplayService.apply(configs, mainID: targetMainID)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.applyInFlight = false
                self.isApplying = false
                guard generation == self.reloadGeneration else { return }   // 期间刷新过，放弃旧回读
                let (ok, output) = result
                if ok {
                    self.setStatus("已应用：\(configs.count) 块屏幕的布局，正在回读确认…")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                        guard let self, !self.isApplying else { return }
                        self.reload()
                    }
                } else {
                    self.setStatus("应用失败：\(output)", isError: true)
                }
            }
        }
    }

    func copyCommand() {
        let text = commandText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        setStatus("命令已复制到剪贴板")
    }
}
