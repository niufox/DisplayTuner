import SwiftUI

/// 顶部排列示意图：按真实比例画出每块屏，点击可设为主屏
struct ArrangePreviewView: View {
    let configs: [DisplayConfig]
    let mainID: String
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            let box = boundingBox
            let scale = scaleFactor(for: geo.size, box: box)

            ZStack(alignment: .topLeading) {
                ForEach(Array(configs.enumerated()), id: \.element.id) { index, config in
                    let isMain = config.id == mainID
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isMain ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(isMain ? Color.accentColor : Color.primary.opacity(0.25),
                                        lineWidth: isMain ? 2 : 1)
                        )
                        .overlay(
                            VStack(spacing: 2) {
                                Text("\(index + 1)")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(isMain ? Color.accentColor : .secondary)
                                Text(verbatim: "\(config.mode.w)×\(config.mode.h)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                        )
                        .frame(width: CGFloat(config.mode.w) * scale,
                               height: CGFloat(config.mode.h) * scale)
                        .offset(x: (CGFloat(config.ox) - box.minX) * scale,
                                y: (CGFloat(config.oy) - box.minY) * scale)
                        .onTapGesture { onSelect(config.id) }
                        .help(isMain ? "主屏" : "点击设为主屏")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
    }

    private var boundingBox: (minX: CGFloat, minY: CGFloat, width: CGFloat, height: CGFloat) {
        guard !configs.isEmpty else { return (0, 0, 1, 1) }
        let minX = configs.map { CGFloat($0.ox) }.min() ?? 0
        let minY = configs.map { CGFloat($0.oy) }.min() ?? 0
        let maxX = configs.map { CGFloat($0.ox + $0.mode.w) }.max() ?? 1
        let maxY = configs.map { CGFloat($0.oy + $0.mode.h) }.max() ?? 1
        return (minX, minY, max(maxX - minX, 1), max(maxY - minY, 1))
    }

    private func scaleFactor(for size: CGSize, box: (minX: CGFloat, minY: CGFloat, width: CGFloat, height: CGFloat)) -> CGFloat {
        let horizontal = (size.width - 40) / box.width
        let vertical = (size.height - 24) / box.height
        return max(0.02, min(horizontal, vertical))
    }
}