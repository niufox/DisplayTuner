import Foundation

/// 一个可用的显示模式（分辨率 + 刷新率 + 是否 HiDPI 缩放）
struct DisplayMode: Hashable, Identifiable {
    var w: Int
    var h: Int
    var hz: Int
    var scaling: Bool

    /// 同一逻辑分辨率下的所有刷新率归为一档
    var id: String { "\(w)x\(h)-\(scaling ? "hidpi" : "native")" }

    var sizeLabel: String { "\(w) × \(h)" }

    var label: String {
        scaling ? "\(sizeLabel)　HiDPI" : "\(sizeLabel)　原生"
    }
}

/// 多屏之间的垂直对齐方式
enum AlignMode: String, CaseIterable, Identifiable {
    case top, center, bottom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .top: return "顶部对齐"
        case .center: return "居中对齐"
        case .bottom: return "底部对齐"
        }
    }

    var symbol: String {
        switch self {
        case .top: return "arrow.up.to.line"
        case .center: return "arrow.down.to.line.compact"
        case .bottom: return "arrow.down.to.line"
        }
    }
}

/// 一块显示器及其全部可用模式
struct DisplayUnit: Identifiable, Hashable {
    var id: String              // displayplacer 的持久化屏幕 id
    var name: String            // 例如 "27 inch external screen"
    var resolution: String      // 当前逻辑分辨率，例如 "2304x1296"
    var hz: Int
    var scaling: Bool
    var ox: Int
    var oy: Int
    var rotation: Int
    var isMain: Bool
    /// 旋转角度 -> 该角度下可用模式
    var modes: [Int: [DisplayMode]]

    var rotations: [Int] {
        let known = modes.keys.filter { !(modes[$0]?.isEmpty ?? true) }
        // macOS 只枚举当前角度的模式，其余角度按 0/90/180/270 全部开放
        return Array(Set(known + [0, 90, 180, 270])).sorted()
    }

    /// 某个旋转角度下去重后的分辨率档位（按面积从小到大）
    ///
    /// macOS 会为同一块面板枚举出几十个模式，其中大部分是自动生成的极低分辨率，
    /// 这里只保留日常可用的档位：宽度 ≥ 1024，同一尺寸优先 HiDPI，面板原生分辨率始终保留。
    func sizeOptions(for rotation: Int) -> [DisplayMode] {
        if let list = modes[rotation], !list.isEmpty {
            return curated(list)
        }
        // 该角度没有被系统枚举：按横竖关系从已知角度换算
        guard let sourceRotation = modes.keys.sorted().first(where: { !(modes[$0]?.isEmpty ?? true) }),
              let source = modes[sourceRotation], !source.isEmpty else { return [] }
        let sourceIsPortrait = (sourceRotation == 90 || sourceRotation == 270)
        let targetIsPortrait = (rotation == 90 || rotation == 270)
        let transformed = sourceIsPortrait == targetIsPortrait
            ? source
            : source.map { DisplayMode(w: $0.h, h: $0.w, hz: $0.hz, scaling: $0.scaling) }
        return curated(transformed)
    }

    private func curated(_ list: [DisplayMode]) -> [DisplayMode] {
        let nativeMax = list.filter { !$0.scaling }.max { $0.w * $0.h < $1.w * $1.h }
        let nativeKey = nativeMax.map { "\($0.w)x\($0.h)" }

        var best: [String: DisplayMode] = [:]
        for mode in list {
            let key = "\(mode.w)x\(mode.h)"
            let isNativeMax = key == nativeKey
            guard mode.w >= 1024 || isNativeMax else { continue }

            guard let existing = best[key] else {
                best[key] = mode
                continue
            }
            // 面板原生分辨率优先非缩放；其余优先 HiDPI；同类型取更高刷新率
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

    /// 某个分辨率档位下可选的刷新率（从高到低）
    func refreshOptions(matching size: DisplayMode, rotation: Int) -> [Int] {
        let list = (modes[rotation] ?? []).filter { $0.id == size.id }
        return Array(Set(list.map { $0.hz })).sorted(by: >)
    }

    func mode(matching size: DisplayMode, rotation: Int, hz: Int) -> DisplayMode? {
        (modes[rotation] ?? []).first { $0.id == size.id && $0.hz == hz }
    }
}

/// 用户在界面上为某块屏选定的状态
struct Selection: Hashable {
    var size: DisplayMode      // hz 字段忽略，仅用 w/h/scaling
    var hz: Int
    var rotation: Int

    var mode: DisplayMode { DisplayMode(w: size.w, h: size.h, hz: hz, scaling: size.scaling) }
}

/// 真正下发给 displayplacer 的一条屏幕配置
struct DisplayConfig {
    var id: String
    var mode: DisplayMode
    var rotation: Int
    var ox: Int
    var oy: Int

    var argument: String {
        "id:\(id) res:\(mode.w)x\(mode.h) hz:\(mode.hz) color_depth:8 enabled:true "
        + "scaling:\(mode.scaling ? "on" : "off") origin:(\(ox),\(oy)) degree:\(rotation)"
    }
}