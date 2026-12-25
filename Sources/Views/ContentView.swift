import SwiftUI

struct ContentView: View {
    @StateObject private var store = AppStore()
    @State private var didPlaceWindow = false
    @State private var searchText = ""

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
        .overlay {
            if store.isApplying {
                ZStack {
                    Color.black.opacity(0.08)
                    ProgressView(store.status)
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: store.isApplying)
        .onAppear {
            store.reload()
            placeWindowOnMainScreen()
        }
        // 显示器热插拔 / 休眠唤醒后自动回读，避免界面停留在新旧状态之间
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in
            store.reloadAutomatically()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("NSApplicationDidChangeScreenParametersNotification"))) { _ in
            store.reloadAutomatically(delay: 0.4)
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
                store.reloadAutomatically()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .controlSize(.regular)
            .disabled(store.isApplying)

            Button {
                store.apply()
            } label: {
                Label(store.isApplying ? "应用中…" : "应用布局",
                      systemImage: store.isApplying ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill")
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(store.displays.isEmpty || store.isApplying)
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
                Text(store.hasPendingChanges ? "已调整 · 点「应用布局」生效" : "点击方块可设为主屏")
                    .font(.system(size: 10))
                    .foregroundStyle(store.hasPendingChanges ? Color.accentColor : Color.secondary)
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
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(store.hasPendingChanges ? Color.accentColor.opacity(0.35) : Color.clear,
                            lineWidth: 1)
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
                if !store.displays.isEmpty {
                    TextField("筛选显示器…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(width: 180)
                        .onChange(of: searchText) { _, new in store.filterText = new }
                }
                Text("最多支持 \(store.maxDisplays) 块")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(store.visibleDisplays) { display in
                        DisplayCardView(store: store, display: display)
                    }
                }
                .padding(.bottom, 6)
            }
            if store.displays.isEmpty {
                Text(store.isAvailable ? "没有检测到显示器，热插拔后可按「刷新」重试。"
                                       : "未安装 displayplacer，请先执行：brew install displayplacer")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else if store.visibleDisplays.isEmpty {
                Text("没有符合「\(searchText)」的显示器")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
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
                .foregroundStyle(store.statusIsError ? Color(nsColor: .systemRed) : Color.secondary)
                .lineLimit(2)
                .frame(maxWidth: 360, alignment: .trailing)
                .accessibilityLabel(store.status)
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
