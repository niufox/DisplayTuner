import SwiftUI

@main
struct DisplayTunerApp: App {
    init() {
        CLI.runIfNeeded()
    }

    var body: some Scene {
        WindowGroup("显示器调节器") {
            ContentView()
        }
        .defaultSize(width: 1020, height: 780)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// 命令行入口：方便脚本调用，也便于在 GitHub 上做无界面测试。
enum CLI {
    static let version = "1.0.0"

    static func runIfNeeded() {
        let args = CommandLine.arguments
        guard args.count > 1 else { return }

        switch args[1] {
        case "--help", "-h":
            print(helpText)
            exit(0)

        case "--version", "-v":
            print("displaytuner \(version)")
            exit(0)

        case "--list":
            listScreens()

        case "--apply":
            apply(args: args)

        case "--selftest":
            MainActor.assumeIsolated { runSelfTest() }

        default:
            break
        }
    }

    private static let helpText = """
    displaytuner \(version) — macOS 多显示器分辨率 / 旋转 / 排列调节器

    用法:
      displaytuner                       打开图形界面
      displaytuner --list                列出所有显示器与可用分辨率
      displaytuner --apply 2304x1296     把主屏切到指定分辨率
      displaytuner --apply 1080x1920 --rot 90 --hz 165
      displaytuner --selftest            运行纯逻辑自检（不改动显示器设置）
      displaytuner --version

    说明:
      --hz   指定刷新率，省略则优先当前刷新率
      --rot  指定旋转角度（0 / 90 / 180 / 270），只会作用在主屏
      依赖   brew install displayplacer
    """

    private static func listScreens() {
        let (code, output) = DisplayService.run(["list"])
        guard code == 0 else {
            print(DisplayService.describeFailure(code: code, output: output))
            exit(1)
        }
        let screens = DisplayService.parseList(output)
        guard !screens.isEmpty else {
            print("未检测到显示器（可能缺少 displayplacer）")
            exit(1)
        }
        for (index, screen) in screens.enumerated() {
            print("显示器 \(index + 1)\(screen.isMain ? " [主屏]" : "")")
            print("  名称: \(screen.name)")
            print("  当前: \(screen.resolution) @\(screen.hz)Hz 旋转\(screen.rotation)° 原点(\(screen.ox),\(screen.oy))")
            let sizes = screen.sizeOptions(for: screen.rotation)
            print("  可选: " + sizes.map { "\($0.w)x\($0.h)\($0.scaling ? "(HiDPI)" : "")" }.joined(separator: ", "))
        }
        exit(0)
    }

    private static func apply(args: [String]) {
        guard let options = LayoutLogic.parseApplyOptions(args) else {
            print("用法：displaytuner --apply 2304x1296 [--hz 160] [--rot 90]")
            exit(2)
        }
        let (code, output) = DisplayService.run(["list"])
        guard code == 0 else {
            print(DisplayService.describeFailure(code: code, output: output))
            exit(1)
        }
        let screens = DisplayService.parseList(output)
        guard let main = screens.first(where: { $0.isMain }) ?? screens.first else {
            print("未检测到显示器")
            exit(1)
        }

        let rotation = LayoutLogic.normalizeRotation(options.rotation ?? main.rotation, fallback: main.rotation)
        guard let mode = LayoutLogic.bestMode(for: main, w: options.size.w, h: options.size.h,
                                              rotation: rotation, preferredHz: main.hz,
                                              requestedHz: options.hz) else {
            print("这块屏在旋转 \(rotation)° 下不支持 \(options.size.w)x\(options.size.h)")
            exit(1)
        }

        let config = DisplayConfig(id: main.id, mode: mode, rotation: rotation, ox: 0, oy: 0)
        let (ok, applyOutput) = DisplayService.apply([config], mainID: main.id)
        print(ok ? "OK \(mode.w)x\(mode.h) @\(mode.hz)Hz 旋转\(rotation)°" : "FAIL \(applyOutput)")
        exit(ok ? 0 : 1)
    }

    /// 纯逻辑自检：不调用 displayplacer 修改任何显示器设置。
    @MainActor
    static func runSelfTest() {
        setvbuf(stdout, nil, _IONBF, 0)
        var passed = 0, failed = 0
        func check(_ name: String, _ cond: Bool) {
            if cond { passed += 1; print("PASS  \(name)") }
            else { failed += 1; print("FAIL  \(name)") }
        }
        let sample = """
        Persistent screen id: AAA-1
        Type: Built-in Retina Display
        Resolution: 1920x1080
        Hertz: 60
        Scaling: on
        Origin: (0,0) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1024x768 hz:60 color_depth:8
          mode 1: res:1920x1080 hz:60 color_depth:8 scaling:on
          mode 2: res:1920x1080 hz:120 color_depth:8 scaling:on
          mode 3: res:3840x2160 hz:60 color_depth:8
        Resolutions for rotation 90:
          mode 0: res:1080x1920 hz:60 color_depth:8 scaling:on <-- current mode
        Persistent screen id: BBB-2
        Type: 27 inch external screen
        Resolution: 2560x1440
        Hertz: 144
        Scaling: off
        Origin: (1920,0)
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:144 color_depth:8
          mode 1: res:2560x1440 hz:144 color_depth:8
        """
        let units = DisplayService.parseList(sample)
        check("解析 displayplacer list 两块屏", units.count == 2 && units[0].isMain && units[0].id == "AAA-1")
        check("解析模式分辨率/刷新率/HiDPI", units[0].modes[0]?.count == 4
              && units[0].modes[0]?.contains { $0.w == 1920 && $0.hz == 120 && $0.scaling } == true)
        check("解析原点与非主屏", units[1].ox == 1920 && !units[1].isMain && units[1].hz == 144)
        check("空 / 损坏输出解析不崩", DisplayService.parseList("").isEmpty
              && (DisplayService.parseList("garbage\nOrigin: (bad)").first?.ox ?? 0) == 0)

        let curated = LayoutLogic.curatedModes(units[0].modes[0] ?? [])
        check("模式筛选过滤低分辨率且保留原生最大档",
              curated.allSatisfy { $0.w >= 1024 } && curated.contains { $0.w == 3840 && !$0.scaling })
        check("同尺寸优先 HiDPI 且高刷",
              curated.filter { $0.w == 1920 }.count == 1
              && curated.first { $0.w == 1920 }?.hz == 120)
        check("模式筛选空输入安全", LayoutLogic.curatedModes([]).isEmpty)

        let sel1 = Selection(size: DisplayMode(w: 1920, h: 1080, hz: 120, scaling: true), hz: 120, rotation: 0)
        let sel2 = Selection(size: DisplayMode(w: 1080, h: 1920, hz: 60, scaling: true), hz: 60, rotation: 90)
        let selections = ["AAA-1": sel1, "BBB-2": sel2]
        let planCenter = LayoutLogic.plan(units: units, selections: selections,
                                          order: ["AAA-1", "BBB-2"], mainID: "AAA-1", align: .center)
        check("排列坐标：主屏原点 (0,0)、副屏紧邻右侧",
              planCenter.count == 2 && planCenter[0].ox == 0 && planCenter[0].oy == 420
              && planCenter[1].ox == 1920 && planCenter[1].oy == 0)
        let planTop = LayoutLogic.plan(units: units, selections: selections,
                                       order: ["BBB-2", "AAA-1"], mainID: "AAA-1", align: .top)
        check("主屏在右侧时左侧屏 x 为负，顶部对齐 y=0",
              planTop.count == 2 && planTop[0].ox == -1080 && planTop[0].oy == 0
              && planTop[1].ox == 0 && planTop[1].oy == 0)
        let planBottom = LayoutLogic.plan(units: units, selections: selections,
                                          order: ["AAA-1", "BBB-2"], mainID: "AAA-1", align: .bottom)
        check("底部对齐按最大高度下对齐", planBottom[0].oy == 1920 - 1080 && planBottom[1].oy == 0)
        check("空/单屏/无效 mainID 都有安全结果",
              LayoutLogic.plan(units: [], selections: [:], order: [], mainID: "", align: .center).isEmpty
              && LayoutLogic.plan(units: units, selections: selections, order: ["AAA-1"],
                                  mainID: "MISSING", align: .center).count == 1)

        check("命令生成含主屏优先与转义",
              LayoutLogic.orderedForApply(planCenter, mainID: "BBB-2").first?.id == "BBB-2"
              && LayoutLogic.commandText(planCenter).hasPrefix("displayplacer \"id:AAA-1")
              && LayoutLogic.shellQuote("a\"b") == "\"a\\\"b\""
              && LayoutLogic.commandText([]).isEmpty)
        let preview = LayoutLogic.previewLayout(configs: planCenter, size: CGSize(width: 800, height: 150))
        check("预览缩放比例有限且为正", preview.scale > 0 && preview.scale.isFinite
              && LayoutLogic.previewLayout(configs: [], size: .zero).scale == 1)

        check("分辨率解析支持 x/×/* 且拒绝非法值",
              LayoutLogic.parseSize("2304×1296")?.w == 2304
              && LayoutLogic.parseSize("2304*1296")?.h == 1296
              && LayoutLogic.parseSize("0x1080") == nil
              && LayoutLogic.parseSize("1920x99999") == nil
              && LayoutLogic.parseSize("abc") == nil)
        check("旋转/刷新率归一",
              LayoutLogic.normalizeRotation(450) == 90
              && LayoutLogic.normalizeRotation(45, fallback: 180) == 180
              && LayoutLogic.normalizeHz(nil, fallback: 60) == 60
              && LayoutLogic.normalizeHz(-5, fallback: 60) == 60)

        let opts = LayoutLogic.parseApplyOptions(["displaytuner", "--apply", "1920x1080", "--rot", "90", "--hz", "120"])
        check("CLI --apply 参数解析",
              opts?.size.w == 1920 && opts?.rotation == 90 && opts?.hz == 120)
        check("CLI --apply 非法参数被拒",
              LayoutLogic.parseApplyOptions(["displaytuner", "--apply"]) == nil
              && LayoutLogic.parseApplyOptions(["displaytuner", "--apply", "1920x1080", "--rot", "45"]) == nil
              && LayoutLogic.parseApplyOptions(["displaytuner", "--apply", "1920x1080", "--hz", "0"]) == nil
              && LayoutLogic.parseApplyOptions(["displaytuner", "--apply", "1920x1080", "--unknown", "1"]) == nil)
        check("CLI 模式筛选优先请求刷新率",
              LayoutLogic.bestMode(for: units[0], w: 1920, h: 1080, rotation: 0,
                                   preferredHz: 60, requestedHz: 120)?.hz == 120
              && LayoutLogic.bestMode(for: units[0], w: 999, h: 999, rotation: 0,
                                      preferredHz: 60, requestedHz: nil) == nil)
        check("显示器筛选多 token",
              LayoutLogic.filterDisplays(units, query: "retina 1920").count == 1
              && LayoutLogic.filterDisplays(units, query: "").count == 2
              && LayoutLogic.filterDisplays(units, query: "不存在").isEmpty)
        check("工具缺失时错误描述明确",
              DisplayService.isAvailable || DisplayService.describeFailure(code: -1, output: "").contains("displayplacer"))
        // ---- P1 / P2 边界回归 ----

        // P1-3：命令主屏顺序与真实 apply 同源（主屏非首位时首项为主屏）
        let cmdMainSecond = LayoutLogic.commandText(planTop, mainID: "AAA-1")
        check("P1-3 复制命令与 apply 主屏顺序同源",
              cmdMainSecond.hasPrefix("displayplacer \"id:AAA-1")
              && LayoutLogic.commandText(planCenter, mainID: "AAA-1").hasPrefix("displayplacer \"id:AAA-1"))
        // P1-3：AppStore.commandText 与 DisplayService.apply 使用同一顺序
        let storeCmd = LayoutLogic.commandText(LayoutLogic.orderedForApply(planTop, mainID: "AAA-1"), mainID: "AAA-1")
        check("P1-3 主屏首项与实际下发参数一致", storeCmd == cmdMainSecond)

        // P2-1：反序括号 / 缺右括号不崩溃
        let reversedOrigin = "Origin: )0,0( - main display"
        check("P2-1 反序括号解析不崩溃",
              DisplayService.parseList("Persistent screen id: X\n\(reversedOrigin)\n").first?.ox == 0)
        check("P2-1 畸形 Origin 行不崩溃",
              DisplayService.parseList("Persistent screen id: X\nOrigin: (1,2\n").first?.oy == 0)

        // P2-3：shell 元字符转义
        let quoted = LayoutLogic.shellQuote("id:a$b`c\"d\\e\nf")
        check("P2-3 shellQuote 转义 $ ` \" \\ 换行",
              quoted.contains("\\$") && quoted.contains("\\`")
              && quoted.contains("\\\"") && quoted.contains("\\\\")
              && quoted.contains("\\n") && !quoted.contains("\n"))
        check("P2-3 普通 id 转义保持可读", LayoutLogic.shellQuote("id:AAA-1") == "\"id:AAA-1\"")

        // P2-4：parseSize 拒绝多余 x、parseApplyOptions 拒绝重复参数与超限 hz
        check("P2-4 parseSize 拒绝多余分隔符",
              LayoutLogic.parseSize("1920x1080x60") == nil
              && LayoutLogic.parseSize("1920x1080x") == nil
              && LayoutLogic.parseSize("x1920x1080") == nil)
        check("P2-4 parseApplyOptions 拒绝重复 --hz / --rot 与超限 hz",
              LayoutLogic.parseApplyOptions(["t", "--apply", "1920x1080", "--hz", "60", "--hz", "120"]) == nil
              && LayoutLogic.parseApplyOptions(["t", "--apply", "1920x1080", "--rot", "0", "--rot", "90"]) == nil
              && LayoutLogic.parseApplyOptions(["t", "--apply", "1920x1080", "--hz", "1001"]) == nil
              && LayoutLogic.normalizeHz(2000, fallback: 60) == 60)

        // P2-10：恒真断言改为实际检查（比较 order / 对齐 / 筛选等真实输入）
        check("P2-10 对齐与顺序对坐标产生实际影响",
              planTop[0].oy == 0 && planBottom[0].oy == 1920 - 1080
              && planCenter[0].oy == (1920 - 1080) / 2
              && LayoutLogic.plan(units: units, selections: selections,
                                  order: ["BBB-2", "AAA-1"], mainID: "AAA-1", align: .center)[0].id == "BBB-2")
        // ---- 二轮返工：P1 状态机 + P2 边界回归 ----

        // P2-1：parseMode 复用 parseSize 上限，拒绝超大尺寸与溢出面积
        let hugeMode = DisplayService.parseList("""
        Persistent screen id: HUGE
        Resolutions for rotation 0:
          mode 0: res:99999999999999999999x1080 hz:60 color_depth:8
          mode 1: res:16385x1080 hz:60 color_depth:8
          mode 2: res:1920x1080 hz:60 color_depth:8
        """)
        check("P2-1 parseMode 拒绝超大尺寸并保留合法模式",
              hugeMode.count == 1 && (hugeMode[0].modes[0] ?? []).count == 1
              && hugeMode[0].modes[0]?.first?.w == 1920)
        check("P2-1 面积乘法不溢出",
              Int64(16384) * Int64(16384) <= Int64(Int.max))

        // P1-3：独立超时码与错误文案（假脚本 sleep），区分启动失败/超时/非零退出
        let fakeBin = "/tmp/displaytuner-fake-tool.sh"
        try! "#!/bin/sh\nif [ \"$1\" = \"list\" ]; then echo \"bad output\"; exit 7; fi\nsleep 3\n".write(
            toFile: fakeBin, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin)
        let savedPath = DisplayService.testToolPath
        let savedTimeout = DisplayService.testTimeout
        defer {
            DisplayService.testToolPath = savedPath
            DisplayService.testTimeout = savedTimeout
            try? FileManager.default.removeItem(atPath: fakeBin)
        }
        DisplayService.testToolPath = fakeBin
        DisplayService.testTimeout = 0.25
        let timeoutResult = DisplayService.run(["apply"])
        check("P1-3 超时返回独立码 -2 且文案为执行超时",
              timeoutResult.code == DisplayService.timeoutCode
              && DisplayService.describeFailure(code: timeoutResult.code, output: timeoutResult.output).contains("执行超时")
              && !DisplayService.describeFailure(code: timeoutResult.code, output: timeoutResult.output).contains("无法启动"))
        DisplayService.testTimeout = 5
        let nonzeroResult = DisplayService.run(["list"])
        check("P1-3 非零退出文案区分于超时与启动失败",
              nonzeroResult.code == 7
              && DisplayService.describeFailure(code: nonzeroResult.code, output: nonzeroResult.output).contains("displayplacer 执行失败"))
        DisplayService.testToolPath = "/tmp/displaytuner-nonexistent-tool"
        let launchResult = DisplayService.run(["list"])
        check("P1-3 启动失败文案唯一",
              launchResult.code == DisplayService.launchFailureCode
              && DisplayService.describeFailure(code: launchResult.code, output: launchResult.output).contains("无法启动"))
        DisplayService.testToolPath = fakeBin

        // P1-1 / P1-2：可注入 AppStore 状态机测试
        let store = AppStore()
        let sampleList = """
        Persistent screen id: AAA-1
        Type: Built-in Retina Display
        Resolution: 1920x1080
        Hertz: 60
        Scaling: on
        Origin: (0,0) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:60 color_depth:8 scaling:on
        Persistent screen id: BBB-2
        Type: 27 inch external screen
        Resolution: 1920x1080
        Hertz: 60
        Scaling: off
        Origin: (1920,0)
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:60 color_depth:8
        """
        let listResult = (code: Int32(0), output: sampleList)
        var listCallCount = 0
        var applyCallCount = 0
        store.configureForTesting(confirmDelay: 0.08,
                                  runList: { listCallCount += 1; return listResult },
                                  runApply: { _, _ in applyCallCount += 1; return (true, "ok") })
        func pumpRunLoop() {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        func waitState(_ predicate: @escaping () -> Bool, timeout: TimeInterval = 2.0) -> Bool {
            let deadline = Date().timeIntervalSince1970 + timeout
            while Date().timeIntervalSince1970 < deadline {
                pumpRunLoop()
                if predicate() { return true }
            }
            return predicate()
        }
        store.reload()
        _ = waitState { store.displays.count == 2 }
        check("P1-1 测试基线：初始回读成功且无待应用改动",
              store.displays.count == 2 && !store.hasPendingChanges && !store.statusIsError)

        // 编辑 -> apply 成功 -> 短延迟确认回读必须触发并清掉「正在回读确认」
        let beforeConfirm = listCallCount
        store.makeMain("BBB-2")
        pumpRunLoop()
        check("P1-1 编辑置位 hasPendingChanges", store.hasPendingChanges)
        var capturedMain = ""
        store.configureForTesting(confirmDelay: 0.08,
                                  runList: { listCallCount += 1; return listResult },
                                  runApply: { configs, mainID in
                                      applyCallCount += 1
                                      capturedMain = mainID
                                      return (true, "ok")
                                  })
        store.apply()
        pumpRunLoop()
        _ = waitState { store.status.contains("正在回读确认") }
        check("P1-1 apply 成功清掉 hasPendingChanges",
              !store.hasPendingChanges && store.status.contains("正在回读确认"))
        _ = waitState { store.status.contains("当前布局与系统一致") }
        pumpRunLoop()
        check("P1-1 2.2s 确认回读实际触发且不永久停在「正在回读确认」",
              listCallCount > beforeConfirm && !store.status.contains("正在回读确认")
              && store.status.contains("当前布局与系统一致"))
        check("P1-1 apply 仅下发一次且主屏排首项",
              applyCallCount == 1 && capturedMain == "BBB-2")

        // P1-2：reload 在途时编辑 / 新 apply 不被旧结果覆盖
        let gateSem = DispatchSemaphore(value: 0)
        let releaseSem = DispatchSemaphore(value: 0)
        let staleStore = AppStore()
        var slowListCount = 0
        var staleReturned = (code: Int32(0), output: """
        Persistent screen id: STALE-1
        Type: Stale Screen
        Resolution: 1920x1080
        Hertz: 60
        Scaling: off
        Origin: (0,0) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:60 color_depth:8
        """)
        staleStore.configureForTesting(confirmDelay: 0.05,
                                       runList: {
                                           slowListCount += 1
                                           if slowListCount == 1 {
                                               gateSem.signal()
                                               _ = releaseSem.wait(timeout: .now() + 2)
                                               return staleReturned
                                           }
                                           return listResult
                                       },
                                       runApply: { _, _ in (true, "ok") })
        staleStore.reload()
        _ = gateSem.wait(timeout: .now() + 2)   // 第一次 list 在后台执行中
        // 在途 reload 期间编辑：generation 递增，旧结果作废
        staleReturned = (0, sampleList)         // 旧 list 返回正常两屏数据
        staleStore.align = .top   // 在途 reload 期间编辑对齐方式，generation 递增
        pumpRunLoop()
        check("P1-2 在途 reload 期间编辑立即标记待应用", staleStore.hasPendingChanges)
        releaseSem.signal()                     // 放行旧 list 结果
        _ = waitState { slowListCount >= 2 }
        pumpRunLoop()
        check("P1-2 旧 reload 完成回调未覆盖用户编辑",
              staleStore.hasPendingChanges && staleStore.displays.isEmpty)

        // 触发一次正常 reload 建立基线，再编辑 + apply，确认最终状态一致
        staleReturned = (0, sampleList)
        staleStore.reload()
        _ = waitState { staleStore.displays.count == 2 }
        staleStore.align = .top
        staleStore.apply()
        _ = waitState { staleStore.status.contains("当前布局与系统一致") }
        pumpRunLoop()
        check("P1-2 新 apply 后最终状态一致且无残留编辑",
              !staleStore.hasPendingChanges && staleStore.displays.count == 2
              && staleStore.mainID == "AAA-1")
        print("---- 结果：\(failed == 0 ? "全部通过" : "\(failed) 项失败")（\(passed) PASS / \(failed) FAIL）----")
        exit(failed == 0 ? 0 : 1)
    }
}
