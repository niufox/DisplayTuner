import SwiftUI

struct DisplayCardView: View {
    @ObservedObject var store: AppStore
    let display: DisplayUnit

    private var selection: Selection? { store.selection(for: display.id) }
    private var isMain: Bool { store.mainID == display.id }
    private var rotation: Int { selection?.rotation ?? display.rotation }
    private var sizeOptions: [DisplayMode] { display.sizeOptions(for: rotation) }

    private var sizeBinding: Binding<DisplayMode> {
        Binding(
            get: { selection?.size ?? sizeOptions.first ?? DisplayMode(w: 0, h: 0, hz: 60, scaling: false) },
            set: { store.setSize($0, for: display.id) }
        )
    }

    private var refreshBinding: Binding<Int> {
        Binding(
            get: { selection?.hz ?? display.hz },
            set: { store.setRefresh($0, for: display.id) }
        )
    }

    private var refreshOptions: [Int] {
        guard let size = selection?.size else { return [display.hz] }
        let list = display.refreshOptions(matching: size, rotation: rotation)
        return list.isEmpty ? [display.hz] : list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider().opacity(0.6)
            resolutionRow
            refreshRow
            rotationRow
            Divider().opacity(0.6)
            positionRow
        }
        .padding(14)
        .frame(width: 296)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isMain ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08),
                        lineWidth: isMain ? 1.5 : 1)
        )
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("显示器 \(store.index(of: display.id))")
                    .font(.system(size: 13, weight: .semibold))
                if isMain {
                    Text("主屏")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                Text(rotation == 90 || rotation == 270 ? "竖" : "横")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text(display.name)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text("当前 \(display.resolution) @\(display.hz)Hz · 旋转 \(display.rotation)° · 原点(\(display.ox),\(display.oy))")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help("当前系统状态 \(display.resolution) @\(display.hz)Hz 旋转 \(display.rotation)° 原点(\(display.ox),\(display.oy))")
        }
    }

    private var resolutionRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("分辨率").font(.system(size: 10)).foregroundStyle(.secondary)
            Picker("", selection: sizeBinding) {
                ForEach(sizeOptions, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
        }
    }

    private var refreshRow: some View {
        HStack {
            Text("刷新率").font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer()
            Picker("", selection: refreshBinding) {
                ForEach(refreshOptions, id: \.self) { hz in
                    Text("\(hz) Hz").tag(hz)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 96)
        }
    }

    private var rotationRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("旋转").font(.system(size: 10)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(display.rotations, id: \.self) { angle in
                    Button {
                        store.setRotation(angle, for: display.id)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: rotationSymbol(angle))
                                .font(.system(size: 9))
                            Text("\(angle)°").font(.system(size: 10))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(rotation == angle ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                        )
                        .foregroundStyle(rotation == angle ? Color.accentColor : Color.primary.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func rotationSymbol(_ angle: Int) -> String {
        switch angle {
        case 90: return "rectangle.portrait"
        case 180: return "arrow.uturn.down"
        case 270: return "rectangle.portrait.rotate"
        default: return "rectangle"
        }
    }

    private var positionRow: some View {
        HStack(spacing: 6) {
            Button {
                store.move(display.id, offset: -1)
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help("向左移动")

            Button {
                store.move(display.id, offset: 1)
            } label: {
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help("向右移动")

            Spacer()

            Button(isMain ? "已是主屏" : "设为主屏") {
                store.makeMain(display.id)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10))
            .foregroundStyle(isMain ? Color.secondary : Color.accentColor)
            .disabled(isMain)
        }
    }
}
