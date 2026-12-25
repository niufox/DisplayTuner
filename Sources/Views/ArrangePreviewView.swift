import SwiftUI

/// 顶部排列示意图：按真实比例画出每块屏，点击可设为主屏
struct ArrangePreviewView: View {
    let configs: [DisplayConfig]
    let mainID: String
    let onSelect: (String) -> Void
    @State private var hoveredID: String? = nil

    var body: some View {
        GeometryReader { geo in
            let layout = LayoutLogic.previewLayout(configs: configs, size: geo.size)
            let box = layout.box
            let scale = layout.scale

            if configs.isEmpty {
                Text("暂无可预览的显示器")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: geo.size.width, height: geo.size.height)
            } else {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(configs.enumerated()), id: \.element.id) { index, config in
                        previewTile(index: index, config: config, scale: scale, box: box)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
        }
    }

    private func previewTile(index: Int, config: DisplayConfig,
                             scale: CGFloat, box: CGRect) -> some View {
        let isMain = config.id == mainID
        let isHovered = hoveredID == config.id
        return RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isMain ? Color.accentColor.opacity(isHovered ? 0.28 : 0.18)
                         : Color.primary.opacity(isHovered ? 0.11 : 0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(isMain ? Color.accentColor : Color.primary.opacity(isHovered ? 0.5 : 0.25),
                            lineWidth: isMain ? 2 : 1)
            )
            .overlay(
                VStack(spacing: 2) {
                    HStack(spacing: 3) {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                        if isMain {
                            Text("主屏")
                                .font(.system(size: 8, weight: .semibold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                        }
                    }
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
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .onTapGesture { onSelect(config.id) }
            .onHover { hoveredID = $0 ? config.id : (hoveredID == config.id ? nil : hoveredID) }
            .help(isMain ? "主屏（当前）" : "点击设为主屏 · 显示器 \(index + 1)")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("显示器 \(index + 1) \(config.mode.w)×\(config.mode.h)\(isMain ? "，主屏" : "")")
            .accessibilityAddTraits(isMain ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onSelect(config.id) }
    }
}
