import Foundation
import CoreGraphics

/// 纯逻辑层：布局坐标、模式筛选、命令生成与参数解析。
/// 不依赖 displayplacer、AppKit / SwiftUI，便于 --selftest 回归验证。
enum LayoutLogic {

    // MARK: - 分辨率解析与防御

    /// 解析 "2304x1296" / "2304×1296" / "2304*1296"；拒绝非正数与异常尺寸。
    static func parseSize(_ text: String) -> (w: Int, h: Int)? {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: "*", with: "x")
        // 必须恰好一个分隔符：拒绝 "1920x1080x60" 之类的多余 x
        let parts = normalized.components(separatedBy: "x")
        guard parts.count == 2,
              let w = Int(parts[0]), let h = Int(parts[1]),
              (1...16384).contains(w), (1...16384).contains(h) else { return nil }
        return (w, h)
    }

    /// 旋转角度归一到 0 / 90 / 180 / 270；非法值回退到 fallback。
    static func normalizeRotation(_ raw: Int, fallback: Int = 0) -> Int {
        let normalized = ((raw % 360) + 360) % 360
        return [0, 90, 180, 270].contains(normalized) ? normalized : fallback
    }

    /// 刷新率防御：非正数直接回退。
    static func normalizeHz(_ raw: Int?, fallback: Int) -> Int {
        guard let raw, (1...1000).contains(raw) else { return max(1, min(1000, fallback)) }
        return raw
    }

    /// 命令参数转义：覆盖 shell 元字符、反引号、$、换行与制表符。
    static func shellQuote(_ value: String) -> String {
        var escaped = ""
        for ch in value {
            switch ch {
            case "\\", "\"", "$", "`":
                escaped.append("\\")
                escaped.append(ch)
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            default: escaped.append(ch)
            }
        }
        return "\"\(escaped)\""
    }

    /// 生成 displayplacer 命令行文本（GUI「复制命令」与真实 apply 共用主屏优先顺序）。
    static func commandText(_ configs: [DisplayConfig], mainID: String = "") -> String {
        guard !configs.isEmpty else { return "" }
        return "displayplacer " + orderedForApply(configs, mainID: mainID)
            .map { shellQuote($0.argument) }
            .joined(separator: " \\\n  ")
    }

    /// 主屏排最前下发，避免 displayplacer 选错主屏。
    static func orderedForApply(_ configs: [DisplayConfig], mainID: String) -> [DisplayConfig] {
        var ordered = configs
        if let index = ordered.firstIndex(where: { $0.id == mainID }) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return ordered
    }

    // MARK: - 坐标计算

    /// 根据「从左到右顺序 + 主屏 + 对齐方式」算出每块屏的真实原点。
    /// 主屏原点固定 (0,0)，其余屏按各自宽度累加，主屏左侧的屏 x 为负。
    static func plan(
        units: [DisplayUnit],
        selections: [String: Selection],
        order: [String],
        mainID: String,
        align: AlignMode
    ) -> [DisplayConfig] {
        let ordered = order.compactMap { id in units.first { $0.id == id } }
            .filter { selections[$0.id] != nil }
        guard !ordered.isEmpty else { return [] }

        var offsetByID: [String: Int] = [:]
        var cursor = 0
        for unit in ordered {
            offsetByID[unit.id] = cursor
            cursor += max(1, selections[unit.id]!.size.w)
        }

        let mainOffset = offsetByID[mainID] ?? 0
        let maxHeight = ordered.compactMap { selections[$0.id]?.size.h }.max() ?? 0

        return ordered.map { unit in
            let sel = selections[unit.id]!
            let x = (offsetByID[unit.id] ?? 0) - mainOffset
            let height = sel.size.h
            let y: Int
            switch align {
            case .top: y = 0
            case .bottom: y = maxHeight - height
            case .center: y = (maxHeight - height) / 2
            }
            return DisplayConfig(id: unit.id, mode: sel.mode,
                                 rotation: normalizeRotation(sel.rotation), ox: x, oy: y,
                                 colorDepth: unit.colorDepth ?? sel.mode.colorDepth)
        }
    }

    /// 预览图包围盒与缩放比例；空布局与极小尺寸都有安全兜底。
    static func previewLayout(configs: [DisplayConfig], size: CGSize) -> (box: CGRect, scale: CGFloat) {
        guard !configs.isEmpty else { return (CGRect(x: 0, y: 0, width: 1, height: 1), 1) }
        let minX = configs.map { CGFloat($0.ox) }.min() ?? 0
        let minY = configs.map { CGFloat($0.oy) }.min() ?? 0
        let maxX = configs.map { CGFloat($0.ox + max(1, $0.mode.w)) }.max() ?? 1
        let maxY = configs.map { CGFloat($0.oy + max(1, $0.mode.h)) }.max() ?? 1
        let box = CGRect(x: minX, y: minY,
                         width: max(maxX - minX, 1), height: max(maxY - minY, 1))
        let horizontal = (size.width - 40) / box.width
        let vertical = (size.height - 24) / box.height
        let scale = max(0.02, min(horizontal.isFinite ? horizontal : 0.02,
                                  vertical.isFinite ? vertical : 0.02))
        return (box, scale)
    }

    // MARK: - 模式筛选

    /// 从 displayplacer 的模式列表里挑出日常可用档位（宽度 ≥ 1024，原生分辨率始终保留）。
    static func curatedModes(_ list: [DisplayMode]) -> [DisplayMode] {
        let nativeMax = list.filter { !$0.scaling }.max { $0.w * $0.h < $1.w * $1.h }
        let nativeKey = nativeMax.map { "\($0.w)x\($0.h)" }

        var best: [String: DisplayMode] = [:]
        for mode in list where mode.w > 0 && mode.h > 0 {
            let key = "\(mode.w)x\(mode.h)"
            let isNativeMax = key == nativeKey
            guard mode.w >= 1024 || isNativeMax else { continue }

            guard let existing = best[key] else {
                best[key] = mode
                continue
            }
            if isNativeMax {
                if existing.scaling && !mode.scaling { best[key] = mode }
            } else if mode.scaling && !existing.scaling {
                best[key] = mode
            } else if mode.scaling == existing.scaling && mode.hz > existing.hz {
                best[key] = mode
            }
        }

        return best.values.sorted {
            ($0.w * $0.h, $0.scaling ? 1 : 0) < ($1.w * $1.h, $1.scaling ? 1 : 0)
        }
    }

    /// 多 token 查询筛选显示器（名称 / 分辨率 / 当前模式 / id）；空查询返回全集，大小写不敏感。
    static func filterDisplays(_ units: [DisplayUnit], query: String) -> [DisplayUnit] {
        let tokens = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return units }
        return units.filter { unit in
            let hay = "\(unit.name) \(unit.resolution) \(unit.id) \(unit.hz)".lowercased()
            return tokens.allSatisfy { hay.contains($0) }
        }
    }

    // MARK: - CLI 参数解析

    struct ApplyOptions {
        var size: (w: Int, h: Int)
        var hz: Int?
        var rotation: Int?
    }

    /// 解析 `--apply WxH [--hz N] [--rot 0|90|180|270]`；非法选项返回 nil。
    static func parseApplyOptions(_ args: [String]) -> ApplyOptions? {
        guard args.count > 2, let size = parseSize(args[2]) else { return nil }
        var hz: Int? = nil
        var rotation: Int? = nil
        var seenHz = false
        var seenRot = false
        var i = 3
        while i < args.count {
            let key = args[i]
            guard i + 1 < args.count, let value = Int(args[i + 1]) else { return nil }
            switch key {
            case "--hz":
                guard !seenHz, (1...1000).contains(value) else { return nil }
                seenHz = true
                hz = value
            case "--rot":
                guard !seenRot else { return nil }
                seenRot = true
                guard [0, 90, 180, 270].contains(value) else { return nil }
                rotation = value
            default:
                return nil
            }
            i += 2
        }
        return ApplyOptions(size: size, hz: hz, rotation: rotation)
    }

    /// 为指定屏幕与旋转角从候选模式里挑最接近请求刷新率的一档。
    static func bestMode(
        for unit: DisplayUnit,
        w: Int, h: Int, rotation: Int,
        preferredHz: Int,
        requestedHz: Int?
    ) -> DisplayMode? {
        let candidates = (unit.modes[rotation] ?? []).filter { $0.w == w && $0.h == h }
        guard !candidates.isEmpty else { return nil }
        let target = requestedHz ?? preferredHz
        return candidates.min {
            let da = abs($0.hz - target), db = abs($1.hz - target)
            if da != db { return da < db }
            return $0.hz > $1.hz
        }
    }
}
