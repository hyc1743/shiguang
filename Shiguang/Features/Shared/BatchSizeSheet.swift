import SwiftUI

struct BatchSizeSheet: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var draftPhotoSize: Int = 30
    @State private var draftVideoSize: Int = 15
    @State private var draftContinuousMode: Bool = false

    private let optionColumns = [
        GridItem(.adaptive(minimum: 56), spacing: 8)
    ]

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
                endRadius: 260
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
                            Text("调整每组随机回顾抽取的卡片数量与衔接方式")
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

                        optionGrid(selection: $draftPhotoSize)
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

                        optionGrid(selection: $draftVideoSize)
                    }

                    // Continuous review mode toggle
                    Toggle(isOn: $draftContinuousMode) {
                        HStack(spacing: 10) {
                            Image(systemName: "infinity")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(DesignTokens.accentIndigo)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("连续无限流模式")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(DesignTokens.textPrimary)
                                Text("刷完当前一组后自动衔接下一组")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(DesignTokens.textSecondary)
                            }
                        }
                    }
                    .tint(DesignTokens.accentIndigo)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .shiguangCard(cornerRadius: 16, fill: DesignTokens.surfaceElevated.opacity(0.75))

                    // Bottom buttons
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
                            settingsStore.featureFlags.continuousReviewMode = draftContinuousMode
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
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                }
                .padding(.horizontal, 20)
            }
        }
        .onAppear {
            draftPhotoSize = settingsStore.photoBatchSize
            draftVideoSize = settingsStore.videoBatchSize
            draftContinuousMode = settingsStore.featureFlags.continuousReviewMode
        }
    }

    private func optionGrid(selection: Binding<Int>) -> some View {
        LazyVGrid(columns: optionColumns, spacing: 8) {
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
                        .font(.system(size: 14, weight: isSelected ? .bold : .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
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
