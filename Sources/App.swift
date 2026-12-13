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
            list()

        case "--apply":
            guard args.count > 2 else {
                print("用法：displaytuner --apply 2304x1296 [--hz 160] [--rot 90]")
                exit(2)
            }
            apply(size: args[2], args: args)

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
      displaytuner --version

    说明:
      --hz   指定刷新率，省略则优先当前刷新率
      --rot  指定旋转角度（0 / 90 / 180 / 270），只会作用在主屏
      依赖   brew install displayplacer
    """

    private static func list() {
        let screens = DisplayService.list()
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

    private static func apply(size text: String, args: [String]) {
        let screens = DisplayService.list()
        guard let main = screens.first(where: { $0.isMain }) ?? screens.first else {
            print("未检测到显示器")
            exit(1)
        }

        let normalized = text.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: "*", with: "x")
        let parts = normalized.split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else {
            print("分辨率格式不对，示例：2304x1296")
            exit(2)
        }

        var rotation = main.rotation
        if let i = args.firstIndex(of: "--rot"), i + 1 < args.count, let value = Int(args[i + 1]) {
            rotation = value
        }
        let requestedHz: Int? = {
            guard let i = args.firstIndex(of: "--hz"), i + 1 < args.count else { return nil }
            return Int(args[i + 1])
        }()

        let candidates = (main.modes[rotation] ?? []).filter { $0.w == w && $0.h == h }
        guard !candidates.isEmpty,
              let mode = candidates.min(by: {
                  abs($0.hz - (requestedHz ?? main.hz)) < abs($1.hz - (requestedHz ?? main.hz))
              }) else {
            print("这块屏在旋转 \(rotation)° 下不支持 \(w)x\(h)")
            exit(1)
        }

        let config = DisplayConfig(id: main.id, mode: mode, rotation: rotation, ox: 0, oy: 0)
        let (ok, output) = DisplayService.apply([config], mainID: main.id)
        print(ok ? "OK \(w)x\(h) @\(mode.hz)Hz 旋转\(rotation)°" : "FAIL \(output)")
        exit(ok ? 0 : 1)
    }
}