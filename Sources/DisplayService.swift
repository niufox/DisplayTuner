import Foundation

/// 与 displayplacer 命令行工具交互的薄封装。
enum DisplayService {
    /// 独立结果码：无法启动 = -1，执行超时 = -2，其余沿用进程退出码。
    static let launchFailureCode: Int32 = -1
    static let timeoutCode: Int32 = -2

    /// 可注入的命令路径与超时，供自检验证；nil 表示按默认探测。
    static var testToolPath: String? = nil
    static var testTimeout: TimeInterval? = nil

    /// Homebrew 的两个常见安装前缀
    static var toolPath: String? {
        if let testToolPath { return testToolPath }
        let candidates = [
            "/opt/homebrew/bin/displayplacer",
            "/usr/local/bin/displayplacer"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isAvailable: Bool { toolPath != nil }

    @discardableResult
    static func run(_ arguments: [String]) -> (code: Int32, output: String) {
        run(arguments, timeout: testTimeout ?? 10)
    }

    /// 执行 displayplacer；带超时与有损 UTF-8 解码，避免子进程卡死主线程或非法字节导致输出丢失。
    @discardableResult
    static func run(_ arguments: [String], timeout: TimeInterval) -> (code: Int32, output: String) {
        guard let path = toolPath else {
            return (Self.launchFailureCode, "找不到 displayplacer，请先执行：brew install displayplacer")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let dataLock = NSLock()
        var data = Data()

        do {
            try process.run()
        } catch {
            return (Self.launchFailureCode, error.localizedDescription)
        }

        // 在另一个队列持续排空管道，避免子进程写满 64KB 缓冲区导致 waitUntilExit 永久挂起
        let outPipe = pipe.fileHandleForReading
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            repeat {
                let chunk = outPipe.readData(ofLength: 64 * 1024)
                if chunk.isEmpty { break }
                dataLock.lock()
                data.append(chunk)
                dataLock.unlock()
            } while true
            readGroup.leave()
        }

        let deadline = DispatchTime.now() + timeout
        let termGroup = DispatchGroup()
        termGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
            termGroup.leave()
        }
        // 先等待进程退出；只有退出确认后仍未结束才算超时
        let timedOut = termGroup.wait(timeout: deadline) != .success
        if timedOut {
            if process.isRunning { process.terminate() }
            _ = termGroup.wait(timeout: .now() + 1)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            _ = termGroup.wait(timeout: .now() + 1)
        }
        // 进程已退出，关闭写端后等待读线程收尾并回收句柄
        try? pipe.fileHandleForWriting.close()
        _ = readGroup.wait(timeout: .now() + 1)
        try? outPipe.close()
        dataLock.lock()
        let collected = data
        dataLock.unlock()
        let output = String(decoding: collected, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if timedOut {
            return (Self.timeoutCode, "displayplacer 执行超时（\(Int(timeout)) 秒）" + (output.isEmpty ? "" : "：\(output)"))
        }
        return (process.terminationStatus, output)
    }

    /// 更友好的错误描述：区分「工具缺失 / 启动失败」「执行超时」「工具返回非零」。
    static func describeFailure(code: Int32, output: String) -> String {
        if toolPath == nil { return "找不到 displayplacer，请先执行：brew install displayplacer" }
        if code == Self.launchFailureCode {
            return output.isEmpty ? "无法启动 displayplacer" : "无法启动 displayplacer：\(output)"
        }
        if code == Self.timeoutCode {
            return output.isEmpty ? "displayplacer 执行超时" : "displayplacer 执行超时：\(output)"
        }
        let detail = output.isEmpty ? "退出码 \(code)" : output
        return "displayplacer 执行失败：\(detail)"
    }

    // MARK: - 解析

    static func list() -> [DisplayUnit] {
        let (code, output) = run(["list"])
        guard code == 0 else { return [] }
        return parseList(output)
    }

    /// 解析 displayplacer list 的文本输出（纯函数，供自检注入样例）。
    static func parseList(_ output: String) -> [DisplayUnit] {
        var result: [DisplayUnit] = []
        var current = DisplayUnit(id: "", name: "", resolution: "", hz: 0, scaling: false,
                                  ox: 0, oy: 0, rotation: 0, isMain: false, colorDepth: nil, modes: [:])
        var section: Int? = nil

        func flush() {
            if !current.id.isEmpty { result.append(current) }
            current = DisplayUnit(id: "", name: "", resolution: "", hz: 0, scaling: false,
                                  ox: 0, oy: 0, rotation: 0, isMain: false, colorDepth: nil, modes: [:])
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
                } else if line.hasPrefix("Color Depth:") {
                    current.colorDepth = Int(String(line.dropFirst(12)).trimmingCharacters(in: .whitespaces))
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
        var mode = DisplayMode(w: 0, h: 0, hz: 0, scaling: false, colorDepth: nil)
        for token in line.split(separator: " ") {
            if token.hasPrefix("res:") {
                guard let (w, h) = LayoutLogic.parseSize(String(token.dropFirst(4))) else { continue }
                mode.w = w; mode.h = h
            } else if token.hasPrefix("hz:") {
                mode.hz = LayoutLogic.normalizeHz(Int(token.dropFirst(3)), fallback: 0)
            } else if token.hasPrefix("color_depth:") {
                mode.colorDepth = Int(token.dropFirst(12))
            } else if token.hasPrefix("scaling:") {
                mode.scaling = token.hasSuffix("on")
            }
        }
        // 乘法改用 Int64 防溢出（1...16384 上限下最大面积约 2.7 亿，不会溢出）
        let area = Int64(mode.w) * Int64(mode.h)
        return mode.w > 0 && mode.h > 0 && area <= Int64(Int.max) ? mode : nil
    }

    /// "Origin: (-1080,-312) - main display"
    private static func parseOrigin(_ line: String) -> (Int, Int)? {
        guard let left = line.firstIndex(of: "("), let right = line.firstIndex(of: ")") else { return nil }
        guard left < right else { return nil }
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
        // 防御非法角度与重复 id，避免下发损坏的 displayplacer 命令
        let ordered = LayoutLogic.orderedForApply(configs, mainID: mainID)
        let args = ordered.map { config in
            var safe = config
            safe.rotation = LayoutLogic.normalizeRotation(config.rotation)
            safe.mode = DisplayMode(w: max(1, config.mode.w), h: max(1, config.mode.h),
                                    hz: LayoutLogic.normalizeHz(config.mode.hz, fallback: 60),
                                    scaling: config.mode.scaling,
                                    colorDepth: config.mode.colorDepth)
            return safe.argument
        }
        let (code, output) = run(args)
        return (code == 0, code == 0 ? (output.isEmpty ? "ok" : output) : describeFailure(code: code, output: output))
    }
}
