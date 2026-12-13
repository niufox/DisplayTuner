import SwiftUI

struct ContentView: View {
    @StateObject private var store = AppStore()
    @State private var didPlaceWindow = false

    var body: some View {
        content
    }

    private var content: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    previewSection
                    cardsSection
                }
                .padding(20)
            }

            Divider()
            footerBar
        }
        .frame(minWidth: 920, minHeight: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            store.reload()
            placeWindowOnMainScreen()
        }
    }

    // MARK: - 顶部

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("显示器调节器")
                    .font(.system(size: 17, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                store.reload()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .controlSize(.regular)

            Button {
                store.apply()
            } label: {
                Label("应用布局", systemImage: "checkmark.circle.fill")
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(store.displays.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var subtitle: String {
        if store.displays.isEmpty { return "未检测到显示器" }
        let horizontal = store.plan().filter { $0.rotation == 0 || $0.rotation == 180 }.count
        let vertical = store.plan().count - horizontal
        return "\(store.displays.count) 块屏幕 · 横屏 \(horizontal) · 竖屏 \(vertical)"
    }

    // MARK: - 排列预览

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("排列预览")
                    .font(.system(size: 12, weight: .medium))
                Text("点击方块可设为主屏")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            ArrangePreviewView(configs: store.plan(), mainID: store.mainID) { id in
                store.makeMain(id)
            }
            .frame(height: 150)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
            )
        }
    }

    // MARK: - 显示器卡片

    private var cardsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("逐屏设置")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text("最多支持 \(store.maxDisplays) 块")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(store.orderedDisplays) { display in
                        DisplayCardView(store: store, display: display)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    // MARK: - 底部

    private var footerBar: some View {
        HStack(spacing: 12) {
            Picker("对齐", selection: $store.align) {
                ForEach(AlignMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)

            Button("复制命令") { store.copyCommand() }
                .controlSize(.small)

            Spacer()

            Text(store.status)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: 360, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// 首次打开时把窗口放到主屏中央，避免出现在副屏上
    private func placeWindowOnMainScreen() {
        guard !didPlaceWindow else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard !didPlaceWindow,
                  let window = NSApp.windows.first(where: { $0.isVisible }),
                  let screen = NSScreen.screens.first else { return }
            didPlaceWindow = true
            let size = window.frame.size
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                         y: frame.midY - size.height / 2))
        }
    }
}
