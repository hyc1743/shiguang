import SwiftUI

struct OnboardingOverlayView: View {
    let onComplete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Int = 0

    private let totalSteps = 4

    private struct StepInfo: Identifiable {
        let id: Int
        let title: String
        let subtitle: String
        let accent: Color
    }

    private let steps: [StepInfo] = [
        StepInfo(
            id: 0,
            title: "左右滑切换",
            subtitle: "像系统相册一样丝滑切换照片；滑到最后一张轻滑即可进入「本组完成」。",
            accent: DesignTokens.accentIndigo
        ),
        StepInfo(
            id: 1,
            title: "上滑移入待删",
            subtitle: "不会立刻删掉原图，本组完成后二次确认才移入「最近删除」。",
            accent: DesignTokens.destructiveRed
        ),
        StepInfo(
            id: 2,
            title: "双击收藏 · 下滑详情",
            subtitle: "双击收藏心动瞬间；下滑查看拍摄参数、位置与那年今日。",
            accent: DesignTokens.favoriteRed
        ),
        StepInfo(
            id: 3,
            title: "纯享 · 实况 · 缩放",
            subtitle: "单击进入纯净全屏，双指直接缩放；其他功能都在左上角菜单里。",
            accent: Color(hex: 0xFFD166)
        )
    ]

    init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
    }

    private var currentAccent: Color {
        guard steps.indices.contains(step) else { return DesignTokens.accentIndigo }
        return steps[step].accent
    }

    var body: some View {
        ZStack {
            // Obsidian dark frosted glass scrim
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            Color.black.opacity(0.84)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    currentAccent.opacity(0.24),
                    DesignTokens.accentIndigo.opacity(0.08),
                    Color.clear
                ],
                center: .init(x: 0.5, y: 0.34),
                startRadius: 20,
                endRadius: 340
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.35), value: step)

            VStack(spacing: 0) {
                topBar

                TabView(selection: $step) {
                    ForEach(steps) { info in
                        stepPage(for: info)
                            .tag(info.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                bottomControls
            }
        }
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack {
            Text("新手引导 · \(step + 1) / \(totalSteps)")
                .font(.system(size: 12.5, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .glassCapsule()

            Spacer()

            Button {
                onComplete()
            } label: {
                Text("跳过")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跳过新手引导")
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private func stepPage(for info: StepInfo) -> some View {
        GeometryReader { proxy in
            let availableHeight = max(280, proxy.size.height)
            let stageHeight = min(310, max(196, availableHeight * 0.62))

            VStack(spacing: 0) {
                Spacer(minLength: 10)

                demoStage(for: info.id)
                    .frame(height: stageHeight)
                    .frame(maxWidth: .infinity)

                Spacer(minLength: 18)

                VStack(spacing: 10) {
                    Text(info.title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)

                    Text(info.subtitle)
                        .font(.system(size: 14.5))
                        .foregroundColor(DesignTokens.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                }
                .padding(.horizontal, 20)

                Spacer(minLength: 12)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    @ViewBuilder
    private func demoStage(for index: Int) -> some View {
        switch index {
        case 0:
            HorizontalSwipeDemo(
                isActive: step == 0,
                reduceMotion: reduceMotion
            )
        case 1:
            SwipeUpDeleteDemo(
                isActive: step == 1,
                reduceMotion: reduceMotion
            )
        case 2:
            DoubleTapAndDetailDemo(
                isActive: step == 2,
                reduceMotion: reduceMotion
            )
        default:
            ZenLiveZoomDemo(
                isActive: step == 3,
                reduceMotion: reduceMotion
            )
        }
    }

    private var bottomControls: some View {
        VStack(spacing: 18) {
            // Animated capsule page indicator dots
            HStack(spacing: 7) {
                ForEach(0..<totalSteps, id: \.self) { index in
                    let isCurrent = index == step
                    Capsule()
                        .fill(isCurrent ? DesignTokens.accentIndigo : Color.white.opacity(0.28))
                        .frame(width: isCurrent ? 24 : 7, height: 7)
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: step)
                }
            }

            Button {
                if step < totalSteps - 1 {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                        step += 1
                    }
                } else {
                    onComplete()
                }
            } label: {
                Text(step < totalSteps - 1 ? "下一步" : "开始整理")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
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
                    .shadow(color: DesignTokens.accentIndigo.opacity(0.36), radius: 18, x: 0, y: 8)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 22)
    }
}

// MARK: - Animation Helpers

private func easeInOutCubic(_ x: Double) -> Double {
    let t = min(1, max(0, x))
    return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
}

private func normalizePhase(_ date: Date, period: Double, reduceMotion: Bool, staticPhase: Double) -> Double {
    guard !reduceMotion, period > 0 else { return staticPhase }
    let raw = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
    let positive = raw >= 0 ? raw : raw + period
    let ratio = positive / period
    return ratio.isFinite ? min(1, max(0, ratio)) : staticPhase
}

// MARK: - Mockup Phone Frame & Sample Photos

private struct PhoneMockupFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: 204)
            .frame(maxHeight: 296)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2)
            )
            .shadow(color: Color.black.opacity(0.6), radius: 26, x: 0, y: 14)
    }
}

private struct TouchDotView: View {
    let opacity: Double
    let scale: CGFloat

    init(opacity: Double = 1.0, scale: CGFloat = 1.0) {
        self.opacity = opacity
        self.scale = scale
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(DesignTokens.accentIndigo.opacity(0.32))
                .frame(width: 42, height: 42)
            Circle()
                .fill(Color.white.opacity(0.92))
                .frame(width: 20, height: 20)
                .shadow(color: DesignTokens.accentIndigo.opacity(0.65), radius: 8)
        }
        .scaleEffect(scale)
        .opacity(min(1, max(0, opacity)))
        .allowsHitTesting(false)
    }
}

private struct MockPhotoArtwork: View {
    let palette: [Color]
    let symbol: String
    let accentColor: Color

    var body: some View {
        ZStack {
            LinearGradient(
                colors: palette,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(accentColor.opacity(0.35))
                .frame(width: 110, height: 110)
                .blur(radius: 18)
                .offset(x: 34, y: -48)

            // Subtle horizon silhouette
            VStack {
                Spacer()
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.45)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 90)
            }

            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundColor(Color.white.opacity(0.84))
                .shadow(color: Color.black.opacity(0.35), radius: 10, y: 4)
        }
    }
}

// MARK: - Step 1: Horizontal Swipe with 16pt Pure Black Gutter

private struct HorizontalSwipeDemo: View {
    let isActive: Bool
    let reduceMotion: Bool

    private let cardWidth: CGFloat = 204
    private let gutter: CGFloat = 16 // Literal 16pt pure black inter-page gutter

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !isActive)) { context in
            let p = normalizePhase(context.date, period: 4.2, reduceMotion: reduceMotion, staticPhase: 0.32)

            // 0.00-0.14 hold card 0; 0.14-0.42 slide to card 1; 0.42-0.56 hold card 1;
            // 0.56-0.84 slide to completion card; 0.84-1.00 fade reset
            let slideProgress: Double = {
                if p < 0.14 { return 0 }
                if p < 0.42 { return easeInOutCubic((p - 0.14) / 0.28) }
                if p < 0.56 { return 1 }
                if p < 0.84 { return 1 + easeInOutCubic((p - 0.56) / 0.28) }
                return 2
            }()

            let stageOpacity: Double = {
                if p > 0.90 { return max(0, 1 - (p - 0.90) / 0.10) }
                if p < 0.06 { return min(1, p / 0.06) }
                return 1
            }()

            let stride = cardWidth + gutter
            let offsetX = -CGFloat(slideProgress) * stride

            // Touch dot sweeps smoothly during the two swipe windows
            let touchInfo: (x: CGFloat, opacity: Double) = {
                if p >= 0.12 && p <= 0.44 {
                    let t = (p - 0.12) / 0.32
                    let env = sin(t * .pi)
                    return (CGFloat(56 - t * 112), env)
                }
                if p >= 0.54 && p <= 0.86 {
                    let t = (p - 0.54) / 0.32
                    let env = sin(t * .pi)
                    return (CGFloat(56 - t * 112), env)
                }
                if reduceMotion {
                    return (-18, 0.9)
                }
                return (0, 0)
            }()

            PhoneMockupFrame {
                ZStack {
                    Color.black

                    // Three full-width cards separated by literal 16pt pure black gutter
                    HStack(spacing: gutter) {
                        MockPhotoArtwork(
                            palette: [Color(hex: 0xFF7B54), Color(hex: 0x562B5A)],
                            symbol: "sun.horizon.fill",
                            accentColor: Color(hex: 0xFFD166)
                        )
                        .frame(width: cardWidth)

                        MockPhotoArtwork(
                            palette: [Color(hex: 0x3A7BD5), Color(hex: 0x162447)],
                            symbol: "water.waves",
                            accentColor: Color(hex: 0x5EEAD4)
                        )
                        .frame(width: cardWidth)

                        // Mini completion card hint
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundColor(DesignTokens.freedLime)
                            Text("本组完成")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                            Capsule()
                                .fill(DesignTokens.accentIndigo)
                                .frame(width: 96, height: 24)
                                .overlay(
                                    Text("抽取下一组")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(.white)
                                )
                        }
                        .frame(width: cardWidth)
                        .frame(maxHeight: .infinity)
                        .background(Color(hex: 0x111118))
                    }
                    .frame(width: cardWidth, alignment: .leading)
                    .offset(x: offsetX)
                    .opacity(stageOpacity)
                    .frame(width: cardWidth, alignment: .leading)
                    .clipped()

                    // Subtle "16pt" gutter callout while card seam is visible near center
                    if (p > 0.22 && p < 0.36) || reduceMotion {
                        VStack {
                            Spacer()
                            Text("16pt 纯黑间距")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Color.white.opacity(0.85))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .glassCapsule()
                                .padding(.bottom, 16)
                        }
                        .opacity(reduceMotion ? 1 : sin(((p - 0.22) / 0.14) * .pi))
                    }

                    TouchDotView(opacity: touchInfo.opacity, scale: touchInfo.opacity > 0.2 ? 1.0 : 0.7)
                        .offset(x: touchInfo.x, y: 26)
                }
            }
        }
    }
}

// MARK: - Step 2: Swipe Up to Queue Pending Delete

private struct SwipeUpDeleteDemo: View {
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !isActive)) { context in
            let p = normalizePhase(context.date, period: 3.4, reduceMotion: reduceMotion, staticPhase: 0.42)

            let lift: Double = {
                if p < 0.18 { return 0 }
                if p < 0.62 { return easeInOutCubic((p - 0.18) / 0.44) }
                if p < 0.80 { return 1 }
                return 0
            }()

            let frontOffsetY = -CGFloat(lift * 230)
            let frontOpacity = p >= 0.80 ? min(1, (p - 0.80) / 0.16) : max(0, 1 - max(0, (lift - 0.65) / 0.35))
            let backScale = CGFloat(0.95 + 0.05 * lift)
            let backOpacity = 0.74 + 0.26 * lift
            let redCueOpacity = min(1, lift * 1.4)

            let touchOpacity: Double = {
                if reduceMotion { return 0.9 }
                if p >= 0.14 && p <= 0.66 {
                    return sin(((p - 0.14) / 0.52) * .pi)
                }
                return 0
            }()

            PhoneMockupFrame {
                ZStack {
                    Color.black

                    // Next photo waiting cleanly beneath (0.95 -> 1.0)
                    MockPhotoArtwork(
                        palette: [Color(hex: 0x4F46E5), Color(hex: 0x1E1B4B)],
                        symbol: "mountain.2.fill",
                        accentColor: Color(hex: 0xA5B4FC)
                    )
                    .scaleEffect(backScale)
                    .opacity(backOpacity)

                    // Front photo lifting upward
                    ZStack {
                        MockPhotoArtwork(
                            palette: [Color(hex: 0xD946EF).opacity(0.75), Color(hex: 0x3B0764)],
                            symbol: "photo.fill",
                            accentColor: Color(hex: 0xF9A8D4)
                        )

                        Color(hex: 0xF2555A).opacity(redCueOpacity * 0.26)

                        if redCueOpacity > 0.08 {
                            HStack(spacing: 5) {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(lift > 0.45 ? "松手删除" : "上滑删除")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.9)))
                            .opacity(redCueOpacity)
                            .padding(.bottom, 16)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                    .offset(y: frontOffsetY)
                    .opacity(frontOpacity)

                    TouchDotView(opacity: touchOpacity)
                        .offset(y: 44 - CGFloat(lift * 116))
                }
            }
        }
    }
}

// MARK: - Step 3: Double-Tap Favorite & Swipe Down Detail

private struct DoubleTapAndDetailDemo: View {
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !isActive)) { context in
            let p = normalizePhase(context.date, period: 5.0, reduceMotion: reduceMotion, staticPhase: 0.26)

            // Phase A (0.00 - 0.50): Double-tap heart burst
            // Phase B (0.50 - 1.00): Pull down revealing detail card
            let isHeartPhase = p < 0.50
            let heartProgress = isHeartPhase ? p / 0.50 : 0
            let heartExpand = easeInOutCubic(min(1, max(0, (heartProgress - 0.16) / 0.42)))
            let heartFade = heartProgress > 0.62 ? max(0, 1 - (heartProgress - 0.62) / 0.28) : 1

            let detailProgress = isHeartPhase ? 0 : (p - 0.50) / 0.50
            let pullAmount: Double = {
                if isHeartPhase { return 0 }
                if detailProgress < 0.35 { return easeInOutCubic(detailProgress / 0.35) }
                if detailProgress < 0.78 { return 1 }
                return max(0, 1 - easeInOutCubic((detailProgress - 0.78) / 0.22))
            }()

            PhoneMockupFrame {
                ZStack {
                    Color.black

                    MockPhotoArtwork(
                        palette: [Color(hex: 0x0EA5E9).opacity(0.8), Color(hex: 0x1E293B)],
                        symbol: "camera.aperture",
                        accentColor: Color(hex: 0xFB7185)
                    )
                    .offset(y: CGFloat(pullAmount * 42))
                    .scaleEffect(1 - CGFloat(pullAmount * 0.04))

                    // Phase A: double-tap heart burst
                    if isHeartPhase {
                        let rippleScale = CGFloat(0.4 + heartProgress * 1.4)
                        let rippleAlpha = heartProgress < 0.35 ? sin((heartProgress / 0.35) * .pi) : 0

                        Circle()
                            .stroke(Color.white.opacity(0.85), lineWidth: 2)
                            .frame(width: 44, height: 44)
                            .scaleEffect(rippleScale)
                            .opacity(rippleAlpha)

                        if heartProgress > 0.12 {
                            ZStack {
                                RadialGradient(
                                    colors: [DesignTokens.favoriteRed.opacity(0.45), Color.clear],
                                    center: .center,
                                    startRadius: 4,
                                    endRadius: 68
                                )
                                ForEach(0..<6, id: \.self) { idx in
                                    let angle = Double(idx) * 60.0 * .pi / 180.0
                                    let dist = CGFloat(14 + heartExpand * 38)
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(DesignTokens.favoriteRed)
                                        .offset(
                                        x: CGFloat(cos(angle)) * dist,
                                        y: CGFloat(sin(angle)) * dist - CGFloat(heartExpand * 10)
                                    )
                                        .scaleEffect(CGFloat(0.4 + heartExpand * 0.6))
                                }
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 46, weight: .bold))
                                    .foregroundColor(DesignTokens.favoriteRed)
                                    .scaleEffect(CGFloat(0.3 + heartExpand * 0.85))
                                    .shadow(color: DesignTokens.favoriteRed.opacity(0.65), radius: 14)
                            }
                            .opacity(heartFade)
                        }
                    }

                    // Phase B: compact EXIF / Map / On-This-Day card
                    if pullAmount > 0.02 {
                        VStack {
                            Spacer()
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("2 年前")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(.white)
                                    Spacer()
                                    Text("那年今日")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(DesignTokens.freedLime)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(DesignTokens.freedLime.opacity(0.16)))
                                }

                                HStack(spacing: 5) {
                                    miniExifChip("f1.8")
                                    miniExifChip("1/500s")
                                    miniExifChip("ISO 40")
                                }

                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(hex: 0x34D158))
                                        .frame(width: 7, height: 7)
                                    Text("已记录拍摄位置")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(DesignTokens.textSecondary)
                                    Spacer()
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color(hex: 0x15151E).opacity(0.95))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                                    )
                            )
                            .padding(10)
                            .offset(y: CGFloat((1 - pullAmount) * 120))
                            .opacity(pullAmount)
                        }
                    }

                    // Pull indicator dot during Phase B entrance
                    if !isHeartPhase && detailProgress < 0.38 {
                        TouchDotView(opacity: sin((detailProgress / 0.38) * .pi))
                            .offset(y: -48 + CGFloat(pullAmount * 84))
                    }
                }
            }
        }
    }

    private func miniExifChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .monospacedDigit()
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.1))
            )
    }
}

// MARK: - Step 4: Zen Mode, Live Photo Pill & Pinch Zoom

private struct ZenLiveZoomDemo: View {
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !isActive)) { context in
            let p = normalizePhase(context.date, period: 5.4, reduceMotion: reduceMotion, staticPhase: 0.50)

            // 0.00 - 0.33: Zen Mode fades top chrome & tab bar
            // 0.33 - 0.66: Live Photo amber pill pulse
            // 0.66 - 1.00: Pinch zoom 1.0 -> 1.5
            let chromeVisible: Double = {
                if p < 0.10 { return 1 }
                if p < 0.24 { return max(0, 1 - (p - 0.10) / 0.14) }
                if p < 0.33 { return 0 }
                if p < 0.42 { return min(1, (p - 0.33) / 0.09) }
                if p < 0.66 { return 1 }
                return max(0, 1 - (p - 0.66) / 0.08)
            }()

            let isLivePhase = p >= 0.33 && p < 0.66
            let livePulse = isLivePhase ? 0.5 + 0.5 * sin(((p - 0.33) / 0.33) * .pi * 3) : 0

            let zoomAmount: Double = {
                if p < 0.66 { return 0 }
                let t = (p - 0.66) / 0.34
                if t < 0.55 { return easeInOutCubic(t / 0.55) }
                return max(0, 1 - easeInOutCubic((t - 0.55) / 0.45))
            }()

            PhoneMockupFrame {
                ZStack {
                    Color.black

                    MockPhotoArtwork(
                        palette: [Color(hex: 0x059669).opacity(0.8), Color(hex: 0x0F172A)],
                        symbol: "sparkles",
                        accentColor: Color(hex: 0xFFD166)
                    )
                    .scaleEffect(1.0 + CGFloat(zoomAmount * 0.52))

                    // Subtle live motion ring
                    if isLivePhase {
                        Circle()
                            .stroke(Color(hex: 0xFFD166).opacity(0.55), lineWidth: 2)
                            .frame(width: 90, height: 90)
                            .scaleEffect(CGFloat(0.75 + livePulse * 0.6))
                            .opacity(1 - livePulse * 0.65)
                    }

                    // Minimal top chrome (menu capsule + Live pill)
                    VStack(spacing: 0) {
                        // Hairline progress bar
                        Capsule()
                            .fill(Color.white.opacity(0.55))
                            .frame(width: 168, height: 2)
                            .padding(.top, 12)

                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Image(systemName: "photo")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("照片")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .glassCapsule()

                            HStack(spacing: 3) {
                                Image(systemName: "livephoto")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(isLivePhase ? Color(hex: 0xFFD166) : .white)
                                Text(isLivePhase ? "播放中" : "实况")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .glassCapsule()
                            .scaleEffect(isLivePhase ? CGFloat(1.0 + livePulse * 0.06) : 1.0)

                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 8)

                        Spacer()

                        // Floating bottom tab bar mini preview
                        Capsule()
                            .fill(Color(hex: 0x15151E).opacity(0.78))
                            .frame(width: 112, height: 24)
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
                            )
                            .padding(.bottom, 12)
                    }
                    .opacity(chromeVisible)

                    // Single-tap label during Zen phase
                    if p >= 0.14 && p < 0.34 {
                        VStack {
                            Spacer()
                            Text("单击纯享全屏")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .glassCapsule()
                                .padding(.bottom, 16)
                        }
                        .opacity(sin(((p - 0.14) / 0.20) * .pi))
                    }

                    // Pinch-out dots during zoom phase
                    if zoomAmount > 0.04 {
                        let spread = CGFloat(14 + zoomAmount * 42)
                        TouchDotView(opacity: min(1, zoomAmount * 1.4), scale: 0.85)
                            .offset(x: -spread, y: -spread * 0.7)
                        TouchDotView(opacity: min(1, zoomAmount * 1.4), scale: 0.85)
                            .offset(x: spread, y: spread * 0.7)
                    }
                }
            }
        }
    }
}
