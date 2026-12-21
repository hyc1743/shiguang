import SwiftUI

struct BatchSizeSheet: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var draftPhotoSize: Int = 30
    @State private var draftVideoSize: Int = 15

    var body: some View {
        ZStack {
            Color(hex: 0x13131A)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    DesignTokens.accentIndigo.opacity(0.18),
                    Color.clear
                ],
                center: .top,
                startRadius: 10,
                endRadius: 240
            )
            .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(DesignTokens.accentIndigo.opacity(0.2))
                            .frame(width: 36, height: 36)
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(DesignTokens.accentIndigo)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("每组数量")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(DesignTokens.textPrimary)
                        Text("调整每组随机回顾抽取的卡片数量")
                            .font(.system(size: 12))
                            .foregroundColor(DesignTokens.textSecondary)
                    }

                    Spacer()
                }
                .padding(.top, 20)

                // Photo picker
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "photo")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(DesignTokens.textSecondary)
                        Text("照片每组数量")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                    }

                    segmentedRow(selection: $draftPhotoSize)
                }

                // Video picker
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(DesignTokens.textSecondary)
                        Text("视频每组数量")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                    }

                    segmentedRow(selection: $draftVideoSize)
                }

                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Text("取消")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundColor(DesignTokens.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Capsule().fill(DesignTokens.surfaceElevated))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        settingsStore.photoBatchSize = draftPhotoSize
                        settingsStore.videoBatchSize = draftVideoSize
                        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                        dismiss()
                    } label: {
                        Text("确认")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Capsule().fill(DesignTokens.accentIndigo))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
                    .padding(.bottom, 18)
                }
                .padding(.horizontal, 20)
            }
        }
        .onAppear {
            draftPhotoSize = settingsStore.photoBatchSize
            draftVideoSize = settingsStore.videoBatchSize
        }
    }

    private func segmentedRow(selection: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(BatchSizeOption.allCases) { option in
                let isSelected = selection.wrappedValue == option.rawValue
                Button {
                    guard !isSelected else { return }
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        selection.wrappedValue = option.rawValue
                    }
                } label: {
                    Text("\(option.rawValue)")
                        .font(.system(size: 14.5, weight: isSelected ? .bold : .medium))
                        .monospacedDigit()
                        .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background {
                            Capsule()
                                .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                        }
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.white.opacity(0.2) : Color.white.opacity(0.07),
                                    lineWidth: 0.75
                                )
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
