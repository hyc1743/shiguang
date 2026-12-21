import SwiftUI
import UIKit

struct PermissionView: View {
    let state: PhotoAuthorizationState
    let onRequestPermission: () -> Void

    @Environment(\.openURL) private var openURL

    init(state: PhotoAuthorizationState, onRequestPermission: @escaping () -> Void) {
        self.state = state
        self.onRequestPermission = onRequestPermission
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            // Subtle ambient indigo glow
            RadialGradient(
                colors: [
                    DesignTokens.accentIndigo.opacity(0.32),
                    Color(hex: 0x3F2E7E).opacity(0.14),
                    Color.clear
                ],
                center: .init(x: 0.5, y: 0.16),
                startRadius: 20,
                endRadius: 340
            )
            .ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 20)

                // Stacked memory card emblem
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(DesignTokens.surfaceElevated.opacity(0.72))
                        .frame(width: 96, height: 112)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                        )
                        .rotationEffect(.degrees(-12))
                        .offset(x: -28, y: 8)

                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(DesignTokens.surfaceElevated.opacity(0.84))
                        .frame(width: 96, height: 112)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .rotationEffect(.degrees(10))
                        .offset(x: 28, y: 10)

                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    DesignTokens.accentIndigo,
                                    Color(hex: 0x3C44A8)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 108, height: 124)
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                        )
                        .overlay(
                            Image(systemName: "photo.stack.fill")
                                .font(.system(size: 40, weight: .medium))
                                .foregroundColor(.white)
                        )
                        .shadow(color: DesignTokens.accentIndigo.opacity(0.45), radius: 28, x: 0, y: 14)
                }
                .padding(.bottom, 34)

                VStack(spacing: 10) {
                    Text("拾光 · 随机回顾与整理相册")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                        .multilineTextAlignment(.center)

                    Text(subtitleText)
                        .font(.system(size: 14.5))
                        .foregroundColor(DesignTokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .padding(.horizontal, 12)
                }

                VStack(spacing: 14) {
                    featureRow(
                        icon: "sparkles",
                        iconColor: DesignTokens.accentIndigo,
                        title: "随机重逢往日记忆",
                        detail: "盲盒式浏览照片与视频，按组整理毫无压力"
                    )
                    featureRow(
                        icon: "hand.draw.fill",
                        iconColor: DesignTokens.accentBlue,
                        title: "轻盈手势随时挽回",
                        detail: "上滑加入待删、双击收藏心动，确认后才移至最近删除"
                    )
                    featureRow(
                        icon: "lock.shield.fill",
                        iconColor: DesignTokens.freedLime,
                        title: "100% 本地私密处理",
                        detail: "所有分析与清理均在本地完成，无广告、无联网上传"
                    )
                }
                .padding(18)
                .shiguangCard(cornerRadius: 22)
                .padding(.top, 30)

                Spacer(minLength: 28)

                VStack(spacing: 12) {
                    Button {
                        handlePrimaryAction()
                    } label: {
                        Text(primaryButtonTitle)
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                DesignTokens.accentIndigo,
                                                Color(hex: 0x4A5BE6)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
                            )
                            .shadow(color: DesignTokens.accentIndigo.opacity(0.35), radius: 18, x: 0, y: 8)
                    }
                    .buttonStyle(.plain)

                    Text("仅在本地读取你的相册，删除操作需经二次确认")
                        .font(.system(size: 12))
                        .foregroundColor(DesignTokens.textTertiary)
                        .multilineTextAlignment(.center)
                }
                        .padding(.bottom, 22)
                    }
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
            }
        }
    }

    private var subtitleText: String {
        switch state {
        case .notDetermined:
            return "所有分析与清理均在本地完成，无广告、无联网上传。\n授权后即可开始轻松整理你的照片与视频。"
        case .denied:
            return "暂未获得相册访问权限。\n请在系统设置中开启「照片」访问权限后返回拾光。"
        case .restricted:
            return "当前设备的相册访问受到系统限制。\n请检查屏幕使用时间或设备管理策略。"
        case .limited, .authorized:
            return "已准备就绪，开始回顾你的珍贵瞬间吧。"
        }
    }

    private var primaryButtonTitle: String {
        switch state {
        case .notDetermined:
            return "授权访问相册"
        case .denied, .restricted:
            return "前往系统设置"
        case .limited, .authorized:
            return "开始使用"
        }
    }

    private func handlePrimaryAction() {
        switch state {
        case .notDetermined:
            onRequestPermission()
        case .denied, .restricted:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        case .limited, .authorized:
            onRequestPermission()
        }
    }

    private func featureRow(icon: String, iconColor: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(iconColor.opacity(0.16))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(iconColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundColor(DesignTokens.textSecondary)
                    .lineSpacing(2)
            }

            Spacer(minLength: 0)
        }
    }
}
