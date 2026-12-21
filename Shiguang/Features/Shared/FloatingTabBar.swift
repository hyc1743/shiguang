import SwiftUI

struct FloatingTabBar: View {
    @Binding var selectedTab: AppTab
    let pendingTrashCount: Int

    @EnvironmentObject private var settingsStore: SettingsStore
    @Namespace private var tabNamespace

    init(selectedTab: Binding<AppTab>, pendingTrashCount: Int) {
        self._selectedTab = selectedTab
        self.pendingTrashCount = pendingTrashCount
    }

    private struct TabDescriptor: Identifiable {
        let tab: AppTab
        let title: String
        let icon: String

        var id: Int { tab.rawValue }
    }

    private let tabs: [TabDescriptor] = [
        TabDescriptor(tab: .photos, title: "照片", icon: "rectangle.stack.fill"),
        TabDescriptor(tab: .videos, title: "视频", icon: "play.square.fill"),
        TabDescriptor(tab: .stats, title: "统计", icon: "person.fill")
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { item in
                let isSelected = selectedTab == item.tab
                Button {
                    guard selectedTab != item.tab else { return }
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        selectedTab = item.tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: 18, weight: isSelected ? .semibold : .medium))
                                .frame(width: 28, height: 22)

                            if item.tab == .stats && pendingTrashCount > 0 {
                                badgeView(count: pendingTrashCount)
                                    .offset(x: 11, y: -5)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }

                        Text(item.title)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundColor(isSelected ? .white : Color.white.opacity(0.55))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.vertical, 2)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            DesignTokens.accentIndigo.opacity(0.32),
                                            DesignTokens.accentIndigo.opacity(0.16)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [
                                                    DesignTokens.accentIndigo.opacity(0.55),
                                                    Color.white.opacity(0.14)
                                                ],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.8
                                        )
                                }
                                .matchedGeometryEffect(id: "floatingTabPill", in: tabNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 300)
        .background {
            ZStack {
                Capsule()
                    .fill(.ultraThinMaterial)
                Capsule()
                    .fill(Color(hex: 0x101018).opacity(0.58))
            }
        }
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.22),
                            Color.white.opacity(0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
        }
        .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 10)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: pendingTrashCount)
    }

    private func badgeView(count: Int) -> some View {
        let text = count > 99 ? "99+" : "\(count)"
        return Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .monospacedDigit()
            .foregroundColor(.white)
            .padding(.horizontal, count > 9 ? 4.5 : 0)
            .frame(minWidth: 16, minHeight: 16)
            .background(Capsule().fill(DesignTokens.destructiveRed))
            .overlay(
                Capsule()
                    .strokeBorder(Color(hex: 0x14141D), lineWidth: 1.5)
            )
    }
}
