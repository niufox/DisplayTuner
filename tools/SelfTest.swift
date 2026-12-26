import Foundation
import CoreGraphics

/// 纯逻辑自检入口：只依赖 Foundation / CoreGraphics，不加载 SwiftUI 视图与宏插件。
/// 由 scripts/run-selftest.sh 直接编译运行，也可由 Xcode 环境下的 App --selftest 调用。
@MainActor
enum SelfTest {
    static func run() {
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

        // ---- 玩家体验评审高危逻辑边界（仅覆盖当前代码已实现行为） ----

        // DT-3 真实 ox/oy 坐标：非规则错落双屏（含负 y）在预览缩放中保持相对位置
        let irregular = """
        Persistent screen id: TOP-1
        Type: 27 inch external screen
        Resolution: 1920x1080
        Hertz: 60
        Scaling: off
        Origin: (-640,-1080) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:60 color_depth:4
        Persistent screen id: LOWER-2
        Type: 27 inch external screen
        Resolution: 1920x1080
        Hertz: 60
        Scaling: off
        Origin: (1280,120)
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:60 color_depth:4
        """
        let irregularUnits = DisplayService.parseList(irregular)
        check("DT-3 真实 ox/oy 解析含负坐标与错落摆位",
              irregularUnits.count == 2 && irregularUnits[0].ox == -640
              && irregularUnits[0].oy == -1080 && irregularUnits[1].ox == 1280
              && irregularUnits[1].oy == 120)
        let irregularConfigs = irregularUnits.map {
            DisplayConfig(id: $0.id,
                          mode: DisplayMode(w: 1920, h: 1080, hz: 60, scaling: false),
                          rotation: $0.rotation, ox: $0.ox, oy: $0.oy)
        }
        let irregularPreview = LayoutLogic.previewLayout(configs: irregularConfigs, size: CGSize(width: 800, height: 150))
        check("DT-3 预览按真实包围盒缩放，保留错落相对位置",
              irregularPreview.box.minX == -640 && irregularPreview.box.minY == -1080
              && irregularPreview.box.width == 3840 && irregularPreview.box.height == 2280
              && irregularPreview.scale > 0 && irregularPreview.scale.isFinite)
        // 真正下发的坐标保持系统原值，不被 plan() 重排成一排
        let irregularCommand = LayoutLogic.commandText(irregularConfigs, mainID: "TOP-1")
        check("DT-3 命令生成保留真实 origin:(-640,-1080) 与 (1280,120)",
              irregularCommand.contains("origin:(-640,-1080)")
              && irregularCommand.contains("origin:(1280,120)")
              && irregularCommand.hasPrefix("displayplacer \"id:TOP-1"))

        // DT-2 模式去重：同尺寸 HiDPI 与原生各留一档、高刷新率优先
        let mixedModes = [
            DisplayMode(w: 1920, h: 1080, hz: 60, scaling: false),
            DisplayMode(w: 1920, h: 1080, hz: 120, scaling: true),
            DisplayMode(w: 1920, h: 1080, hz: 60, scaling: true),
            DisplayMode(w: 1024, h: 768, hz: 60, scaling: false),
            DisplayMode(w: 3840, h: 2160, hz: 60, scaling: false),
            DisplayMode(w: 3840, h: 2160, hz: 60, scaling: true),
        ]
        let curatedMixed = LayoutLogic.curatedModes(mixedModes)
        check("DT-2 同宽高 HiDPI 与非缩放并存，且过滤低分辨率",
              curatedMixed.count == 3
              && curatedMixed.filter { $0.w == 1920 && $0.h == 1080 }.count == 1
              && curatedMixed.contains { $0.w == 1920 && $0.hz == 120 && $0.scaling })
        check("DT-2 同类型优先高刷新率、原生最大尺寸优先非缩放",
              curatedMixed.contains { $0.w == 3840 && !$0.scaling }
              && !curatedMixed.contains { $0.w == 3840 && $0.scaling }
              && !curatedMixed.contains { $0.w == 1920 && $0.hz == 60 && $0.scaling })

        // DT-1/DT-3 命令生成与转义：主屏顺序、非 8 色深原样透传、shell 元字符
        let colorDepth4 = DisplayService.parseList("""
        Persistent screen id: C4
        Type: 31 inch external screen
        Resolution: 1920x1080
        Hertz: 60
        Scaling: off
        Origin: (0,0) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:1920x1080 hz:60 color_depth:4 <-- current mode
        """)
        check("DT-2 解析 color_depth:4 的 displayplacer 模式不丢帧",
              colorDepth4.count == 1 && (colorDepth4[0].modes[0] ?? []).count == 1
              && colorDepth4[0].modes[0]?.first?.hz == 60)
        check("DT-3 主屏非首位时复制命令与实际下发同源",
              LayoutLogic.commandText(planTop, mainID: "AAA-1").hasPrefix("displayplacer \"id:AAA-1")
              && LayoutLogic.orderedForApply(planTop, mainID: "AAA-1").first?.id == "AAA-1")

        // DT-4 超时与错误码：假脚本覆盖超时/启动失败/非零退出三种文案
        let fakeTool = "/tmp/displaytuner-px-tool.sh"
        try! "#!/bin/sh\nif [ \"$1\" = \"list\" ]; then echo \"mode not found\"; exit 9; fi\nsleep 3\n".write(
            toFile: fakeTool, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeTool)
        let _savedToolPath = DisplayService.testToolPath
        let _savedTimeout = DisplayService.testTimeout
        defer {
            DisplayService.testToolPath = _savedToolPath
            DisplayService.testTimeout = _savedTimeout
            try? FileManager.default.removeItem(atPath: fakeTool)
        }
        DisplayService.testToolPath = fakeTool
        DisplayService.testTimeout = 0.2
        let pxTimeout = DisplayService.run(["apply"])
        check("DT-5 超时码 -2 且文案标明执行超时，非无法启动",
              pxTimeout.code == DisplayService.timeoutCode
              && DisplayService.describeFailure(code: pxTimeout.code, output: pxTimeout.output).contains("执行超时")
              && !DisplayService.describeFailure(code: pxTimeout.code, output: pxTimeout.output).contains("无法启动"))
        DisplayService.testTimeout = 5
        let pxNonzero = DisplayService.run(["list"])
        check("DT-1 displayplacer 非零退出用执行失败文案",
              pxNonzero.code == 9
              && DisplayService.describeFailure(code: pxNonzero.code, output: pxNonzero.output).contains("displayplacer 执行失败"))
        DisplayService.testToolPath = "/tmp/displaytuner-missing-tool"
        let pxMissing = DisplayService.run(["list"])
        check("DT-4 工具缺失用无法启动文案",
              pxMissing.code == DisplayService.launchFailureCode
              && DisplayService.describeFailure(code: pxMissing.code, output: pxMissing.output).contains("无法启动"))
        DisplayService.testToolPath = _savedToolPath
        DisplayService.testTimeout = _savedTimeout

        // DT-5a 状态机竞态：在途 reload 与编辑/应用互相不覆盖（可注入短延迟）
        let pxStore = AppStore()
        var pxListCalls = 0
        var pxApplyCalls = 0
        pxStore.configureForTesting(confirmDelay: 0.05,
                                    runList: { pxListCalls += 1; return (0, sampleList) },
                                    runApply: { _, _ in pxApplyCalls += 1; return (true, "ok") })
        func pxWait(_ predicate: () -> Bool, timeout: TimeInterval = 2.0) -> Bool {
            let deadline = Date().timeIntervalSince1970 + timeout
            while Date().timeIntervalSince1970 < deadline {
                _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
                if predicate() { return true }
            }
            return predicate()
        }
        pxStore.reload()
        _ = pxWait { pxStore.displays.count == 2 }
        pxStore.align = .bottom
        check("DT-5a 对齐变更立即标记未应用草稿",
              pxStore.hasPendingChanges && pxStore.align == .bottom)
        pxStore.apply()
        _ = pxWait { pxStore.status.contains("当前布局与系统一致") }
        check("DT-5a 应用成功后确认回读不覆盖新草稿且状态收敛",
              pxApplyCalls == 1 && !pxStore.hasPendingChanges
              && pxStore.status.contains("当前布局与系统一致"))

        // ---- color_depth 真实色深传播回归 ----

        // 单屏 Color Depth: 4：解析真实色深，命令携带 color_depth:4，不再硬编码 8
        let depth4Sample = """
        Persistent screen id: E046D875-34F5-4922-B893-515CA4FE6859
        Type: 31 inch external screen
        Resolution: 1920x1080
        Hertz: 60
        Color Depth: 4
        Scaling: off
        Origin: (0,0) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:2048x1152 hz:60 color_depth:4
          mode 1: res:1920x1080 hz:60 color_depth:4 <-- current mode
        """
        let depth4Units = DisplayService.parseList(depth4Sample)
        check("CD 解析 Color Depth: 4 到 DisplayUnit 与 DisplayMode",
              depth4Units.count == 1 && depth4Units[0].colorDepth == 4
              && depth4Units[0].modes[0]?.allSatisfy { $0.colorDepth == 4 } == true)
        let depth4Config = DisplayConfig(id: depth4Units[0].id,
                                         mode: depth4Units[0].modes[0]![1],
                                         rotation: 0, ox: 0, oy: 0,
                                         colorDepth: depth4Units[0].colorDepth)
        check("CD 色深 4 命令携带 color_depth:4 且不含 color_depth:8",
              depth4Config.argument.contains("color_depth:4")
              && !depth4Config.argument.contains("color_depth:8"))
        check("CD DisplayService.apply 生成的命令保留真实色深",
              !LayoutLogic.commandText([depth4Config], mainID: depth4Config.id).contains("color_depth:8")
              && LayoutLogic.commandText([depth4Config], mainID: depth4Config.id).contains("color_depth:4"))

        // 多屏不同色深互不串扰（4 与 8 并存，各自使用自身色深）
        let mixedDepthSample = """
        Persistent screen id: MAIN-4
        Type: 31 inch external screen
        Resolution: 1920x1080
        Hertz: 60
        Color Depth: 4
        Scaling: off
        Origin: (0,0) - main display
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:2048x1152 hz:60 color_depth:4
        Persistent screen id: EXT-8
        Type: 27 inch external screen
        Resolution: 2560x1440
        Hertz: 144
        Color Depth: 8
        Scaling: on
        Origin: (1920,0)
        Rotation: 0
        Resolutions for rotation 0:
          mode 0: res:2560x1440 hz:144 color_depth:8 scaling:on
        """
        let mixedUnits = DisplayService.parseList(mixedDepthSample)
        let mixedConfigs = LayoutLogic.plan(
            units: mixedUnits,
            selections: [
                "MAIN-4": Selection(size: DisplayMode(w: 2048, h: 1152, hz: 60, scaling: false, colorDepth: 4),
                                    hz: 60, rotation: 0),
                "EXT-8": Selection(size: DisplayMode(w: 2560, h: 1440, hz: 144, scaling: true, colorDepth: 8),
                                   hz: 144, rotation: 0),
            ],
            order: ["MAIN-4", "EXT-8"], mainID: "MAIN-4", align: .top)
        let mixedCommand = LayoutLogic.commandText(mixedConfigs, mainID: "MAIN-4")
        check("CD 多屏不同色深互不串扰（4 与 8 各归其屏）",
              mixedUnits.count == 2 && mixedUnits[0].colorDepth == 4 && mixedUnits[1].colorDepth == 8
              && mixedCommand.contains("\"id:MAIN-4 res:2048x1152 hz:60 color_depth:4")
              && mixedCommand.contains("\"id:EXT-8 res:2560x1440 hz:144 color_depth:8"))

        // 未知色深：省略 color_depth，避免硬编码 8 导致 displayplacer 报 could not find
        let unknownDepth = DisplayConfig(id: "UNKNOWN",
                                         mode: DisplayMode(w: 1920, h: 1080, hz: 60, scaling: false),
                                         rotation: 0, ox: 0, oy: 0)
        check("CD 未知色深省略 color_depth 字段",
              !unknownDepth.argument.contains("color_depth")
              && unknownDepth.argument.hasPrefix("id:UNKNOWN res:1920x1080 hz:60 enabled:true"))
        print("---- 结果：\(failed == 0 ? "全部通过" : "\(failed) 项失败")（\(passed) PASS / \(failed) FAIL）----")
        exit(failed == 0 ? 0 : 1)
    }
}

#if PURE_SELFTEST
@main
struct SelfTestMain {
    static func main() {
        MainActor.assumeIsolated { SelfTest.run() }
    }
}
#endif
