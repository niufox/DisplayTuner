import Combine
#if canImport(SwiftUI)
import SwiftUI
#endif

/// 串行执行 displayplacer：避免多个 apply 并发下发冲突配置。
private enum DisplayApplyQueue {
    static let shared = DispatchQueue(label: "io.github.displaytuner.apply", qos: .userInitiated)
}

@MainActor
final class AppStore: ObservableObject {

    @Published private(set) var displays: [DisplayUnit] = []
    /// 每块屏当前在界面上选定的分辨率 / 刷新率 / 旋转
    @Published private(set) var selections: [String: Selection] = [:]
    /// 从左到右的排列顺序
    @Published private(set) var order: [String] = []
    @Published private(set) var mainID: String = ""
    @Published var align: AlignMode = .center {
        didSet {
            if align != oldValue { markChanged() }
        }
    }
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
    private var pendingReloadWork: DispatchWorkItem?
    private var confirmReloadWork: DispatchWorkItem?
    /// 可注入的确认回读延迟与命令执行器，供自检回归状态机
    private var confirmDelay: TimeInterval = 2.2
    private var runList: () -> (code: Int32, output: String) = { DisplayService.run(["list"]) }
    private var runApply: ([DisplayConfig], String) -> (Bool, String) = { DisplayService.apply($0, mainID: $1) }

    func configureForTesting(confirmDelay: TimeInterval,
                             runList: @escaping () -> (code: Int32, output: String),
                             runApply: @escaping ([DisplayConfig], String) -> (Bool, String)) {
        self.confirmDelay = confirmDelay
        self.runList = runList
        self.runApply = runApply
    }

    var maxDisplays: Int { 6 }

    // MARK: - 调度辅助

    /// 取消尚未开始的自动回读；手动刷新 / 新 apply / 新编辑都会使旧的延迟回读失效。
    private func cancelScheduledReloads() {
        pendingReloadWork?.cancel()
        pendingReloadWork = nil
        confirmReloadWork?.cancel()
        confirmReloadWork = nil
    }

    private func scheduleConfirmReload() {
        confirmReloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.confirmReloadWork = nil
            guard !self.applyInFlight, !self.hasPendingChanges, !self.statusIsError else { return }
            self.reload()
        }
        confirmReloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + confirmDelay, execute: work)
    }

    // MARK: - 读取

    /// 手动刷新：可打断自动回读，但 apply 进行中忽略（由 apply 自己负责最终结果）。
    func reload() {
        guard !applyInFlight else { return }
        cancelScheduledReloads()
        performReload(clearOnFailure: false)
    }

    /// 后台自动回读（热插拔 / 唤醒 / apply 后确认）：apply 进行中直接忽略，避免丢弃 apply 结果。
    func reloadAutomatically(delay: TimeInterval = 0) {
        guard !applyInFlight else { return }
        let generation = reloadGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingReloadWork = nil
            guard !self.applyInFlight, generation == self.reloadGeneration else { return }
            self.performReload(clearOnFailure: false)
        }
        pendingReloadWork?.cancel()
        pendingReloadWork = work
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            work.perform()
        }
    }

    /// 实际回读：后台执行 displayplacer，所有状态写入前统一校验 generation。
    /// 瞬时失败（工具报错/空列表）保留上次有效状态，只呈现错误提示。
    private func performReload(clearOnFailure: Bool) {
        reloadGeneration += 1
        let generation = reloadGeneration
        let available = DisplayService.isAvailable
        let captureList = runList

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = available ? captureList()
                : (DisplayService.launchFailureCode, "找不到 displayplacer，请先执行：brew install displayplacer")
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.reloadGeneration, !self.applyInFlight else { return }
                self.applyReloadResult(available: available, result: result, clearOnFailure: clearOnFailure)
            }
        }
    }

    private func applyReloadResult(available: Bool, result: (code: Int32, output: String), clearOnFailure: Bool) {
        isAvailable = available
        guard available else {
            setStatus("未安装 displayplacer，请先执行：brew install displayplacer", isError: true)
            if clearOnFailure { clearDisplays() }
            return
        }
        guard result.code == 0 else {
            setStatus(DisplayService.describeFailure(code: result.code, output: result.output), isError: true)
            if clearOnFailure { clearDisplays() }
            return
        }
        let list = DisplayService.parseList(result.output)
        guard !list.isEmpty else {
            setStatus("没有检测到显示器（热插拔或休眠后可按「刷新」重试）", isError: true)
            if clearOnFailure { clearDisplays() }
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
        displays = list
        selections = newSelections
        setStatus("已读取 \(list.count) 块屏幕，当前布局与系统一致")
        hasPendingChanges = false
    }

    private func clearDisplays() {
        displays = []
        selections = [:]
        order = []
        mainID = ""
        hasPendingChanges = false
    }

    private func setStatus(_ text: String, isError: Bool = false) {
        status = text
        statusIsError = isError
    }

    private func markChanged() {
        // 递增统一 generation：任何在途 reload 的结果都作废
        reloadGeneration += 1
        cancelScheduledReloads()
        hasPendingChanges = true
        if !statusIsError { status = "布局已调整，点「应用布局」生效" }
    }

    // MARK: - 查询

    func selection(for id: String) -> Selection? { selections[id] }

    /// "2304x1296" -> 2985984
    private static func area(_ resolution: String) -> Int {
        guard let (w, h) = LayoutLogic.parseSize(resolution) else { return 0 }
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
        LayoutLogic.commandText(plan(), mainID: mainID)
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
        cancelScheduledReloads()
        reloadGeneration += 1  // 作废所有在途 reload
        applyInFlight = true
        isApplying = true
        setStatus("正在应用 \(configs.count) 块屏幕的布局…")
        let targetMainID = mainID
        let captureApply = runApply
        // 串行队列 + 后台执行：进度提示先渲染，也不阻塞主线程；自动回读在 apply 期间被忽略
        DisplayApplyQueue.shared.async { [self] in
            let result = captureApply(configs, targetMainID)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.applyInFlight = false
                self.isApplying = false
                let (ok, output) = result
                if ok {
                    // 配置已下发成功，清掉待应用标记，否则确认回读会被自身守卫跳过
                    self.hasPendingChanges = false
                    self.reloadGeneration += 1
                    self.setStatus("已应用：\(configs.count) 块屏幕的布局，正在回读确认…")
                    self.scheduleConfirmReload()
                } else {
                    self.setStatus("应用失败：\(output)", isError: true)
                }
            }
        }
    }

    func copyCommand() {
        let text = commandText
        guard !text.isEmpty else { return }
#if canImport(SwiftUI)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
#endif
        setStatus("命令已复制到剪贴板")
    }
}
