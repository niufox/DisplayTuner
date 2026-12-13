import Foundation

/// 与 displayplacer 命令行工具交互的薄封装。
enum DisplayService {

    /// Homebrew 的两个常见安装前缀
    static var toolPath: String? {
        let candidates = [
            "/opt/homebrew/bin/displayplacer",
            "/usr/local/bin/displayplacer"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isAvailable: Bool { toolPath != nil }

    @discardableResult
    static func run(_ arguments: [String]) -> (code: Int32, output: String) {
        guard let path = toolPath else {
            return (-1, "找不到 displayplacer，请先执行：brew install displayplacer")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    // MARK: - 解析

    static func list() -> [DisplayUnit] {
        let (_, output) = run(["list"])
        var result: [DisplayUnit] = []
        var current = DisplayUnit(id: "", name: "", resolution: "", hz: 0, scaling: false,
                                  ox: 0, oy: 0, rotation: 0, isMain: false, modes: [:])
        var section: Int? = nil

        func flush() {
            if !current.id.isEmpty { result.append(current) }
            current = DisplayUnit(id: "", name: "", resolution: "", hz: 0, scaling: false,
                                  ox: 0, oy: 0, rotation: 0, isMain: false, modes: [:])
            section = nil
        }

        for rawLine in output.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("Persistent screen id:") {
                flush()
                current.id = line.replacingOccurrences(of: "Persistent screen id:", with: "")
                    .trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Resolutions for rotation") {
                // "Resolutions for rotation 90:"
                let digits = line.filter { $0.isNumber }
                section = Int(digits)
            } else if line.hasPrefix("mode "), let rotation = section {
                if let mode = parseMode(line) {
                    current.modes[rotation, default: []].append(mode)
                }
            } else if section == nil {
                if line.hasPrefix("Type:") {
                    current.name = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("Resolution:"), current.resolution.isEmpty {
                    current.resolution = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("Hertz:") {
                    current.hz = Int(String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)) ?? 0
                } else if line.hasPrefix("Scaling:") {
                    current.scaling = line.hasSuffix("on")
                } else if line.hasPrefix("Rotation:") {
                    current.rotation = Int(String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)) ?? 0
                } else if line.hasPrefix("Origin:") {
                    if let (x, y) = parseOrigin(line) { current.ox = x; current.oy = y }
                    current.isMain = line.contains("main display")
                }
            }
        }
        flush()
        return result
    }

    /// "mode 122: res:1920x1080 hz:160 color_depth:8 scaling:on <-- current mode"
    private static func parseMode(_ line: String) -> DisplayMode? {
        var mode = DisplayMode(w: 0, h: 0, hz: 0, scaling: false)
        for token in line.split(separator: " ") {
            if token.hasPrefix("res:") {
                let parts = token.dropFirst(4).split(separator: "x")
                guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else { continue }
                mode.w = w; mode.h = h
            } else if token.hasPrefix("hz:") {
                mode.hz = Int(token.dropFirst(3)) ?? 0
            } else if token.hasPrefix("scaling:") {
                mode.scaling = token.hasSuffix("on")
            }
        }
        return mode.w > 0 && mode.h > 0 ? mode : nil
    }

    /// "Origin: (-1080,-312) - main display"
    private static func parseOrigin(_ line: String) -> (Int, Int)? {
        guard let left = line.firstIndex(of: "("), let right = line.firstIndex(of: ")") else { return nil }
        let parts = line[line.index(after: left)..<right].split(separator: ",")
        guard parts.count == 2,
              let x = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let y = Int(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return (x, y)
    }

    // MARK: - 应用

    /// 一次性下发全部屏幕配置；主屏排在最前面，避免 displayplacer 选错主屏。
    static func apply(_ configs: [DisplayConfig], mainID: String) -> (Bool, String) {
        guard !configs.isEmpty else { return (false, "没有可应用的配置") }
        var ordered = configs
        if let index = ordered.firstIndex(where: { $0.id == mainID }) {
            let main = ordered.remove(at: index)
            ordered.insert(main, at: 0)
        }
        let args = ordered.map { $0.argument }
        let (code, output) = run(args)
        return (code == 0, output.isEmpty ? "ok" : output)
    }
}