import SwiftUI

struct StatsView: View {
    let onOpenTrashSummary: () -> Void
    let onOpenBatchSize: () -> Void

    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @Environment(\.openURL) private var openURL

    @State private var showSettings: Bool = false
    @State private var showFeatureCenter: Bool = false
    @State private var activeTool: ActiveTool? = nil

    private enum ActiveTool: String, Identifiable {
        case flightMode
        case mediaCompression
        case screenshotScan
        case footprintMap
        case bookmarks
        case similar
        case blurry
        case liveToStill
        case onThisDay

        var id: String { rawValue }
    }

    private struct ToolCardDescriptor: Identifiable {
        let tool: ActiveTool
        let title: String
        let subtitle: String
        let icon: String
        let accent: Color

        var id: String { tool.id }
    }

    private let toolColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    init(
        onOpenTrashSummary: @escaping () -> Void,
        onOpenBatchSize: @escaping () -> Void
    ) {
        self.onOpenTrashSummary = onOpenTrashSummary
        self.onOpenBatchSize = onOpenBatchSize
    }

    private var flightModeSubtitle: String {
        let total = flightPackService.cachedPhotoCount + flightPackService.cachedVideoCount
        if flightPackService.isFlightModeActive {
            return "飞行中 · 已缓存 \(total) 项"
        }
        if flightPackService.hasPack {
            return "已就绪 · \(flightPackService.cachedPhotoCount) 张"
        }
        return "离线打包，没网也能刷"
    }

    private var enabledToolCards: [ToolCardDescriptor] {
        var cards: [ToolCardDescriptor] = []
        let flags = settingsStore.featureFlags
        if flags.flightModeEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .flightMode,
                    title: "飞行模式",
                    subtitle: flightModeSubtitle,
                    icon: "airplane",
                    accent: DesignTokens.accentBlue
                )
            )
        }
        if flags.mediaCompressionEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .mediaCompression,
                    title: "视频/大图压缩",
                    subtitle: "保留元数据无损瘦身",
                    icon: "rectangle.compress.vertical",
                    accent: Color(hex: 0x5EEAD4)
                )
            )
        }
        if flags.screenshotSmartScanEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .screenshotScan,
                    title: "截图智能整理",
                    subtitle: "二维码 / 账单 / 搜索",
                    icon: "text.viewfinder",
                    accent: DesignTokens.accentBlue
                )
            )
        }
        if flags.footprintMapEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .footprintMap,
                    title: "足迹地图",
                    subtitle: "回顾拍摄地点聚落",
                    icon: "map.fill",
                    accent: Color(hex: 0x34D158)
                )
            )
        }
        if flags.bookmarkEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .bookmarks,
                    title: "待定清单",
                    subtitle: bookmarkStore.count > 0 ? "已标记 \(bookmarkStore.count) 项待复核" : "暂存犹豫的照片视频",
                    icon: "bookmark.fill",
                    accent: Color(hex: 0xFFB020)
                )
            )
        }
        if flags.similarCleanupEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .similar,
                    title: "相似照片 / 连拍",
                    subtitle: "本地视觉分组对比",
                    icon: "square.on.square.dashed",
                    accent: DesignTokens.accentIndigo
                )
            )
        }
        if flags.blurDetectionEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .blurry,
                    title: "模糊废片筛查",
                    subtitle: "清晰度与曝光复核",
                    icon: "camera.metering.center.weighted",
                    accent: DesignTokens.accentBlue
                )
            )
        }
        if flags.liveToStillEnabled {
            cards.append(
                ToolCardDescriptor(
                    tool: .liveToStill,
                    title: "实况转静态",
                    subtitle: "无损保留元数据瘦身",
                    icon: "livephoto.slash",
                    accent: Color(hex: 0xFFD166)
                )
            )
        }
        // Always include On This Day memories entry
        cards.append(
            ToolCardDescriptor(
                tool: .onThisDay,
                title: "那年今日",
                subtitle: "重逢往年同日瞬间",
                icon: "clock.arrow.circlepath",
                accent: DesignTokens.freedLime
            )
        )
        return cards
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            // Subtle indigo/purple ambient header glow matching obsidian aesthetic
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        DesignTokens.accentIndigo.opacity(0.28),
                        Color(hex: 0x3D2E7E).opacity(0.14),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 290)
                Spacer()
            }
            .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    headerBar

                    highlightCard

                    categoryCardsRow

                    freedSpaceCard

                    featureCenterCard

                    toolboxSection

                    footerNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 114)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
                .environmentObject(settingsStore)
                .environmentObject(statsStore)
                .environmentObject(seenStore)
                .environmentObject(photoService)
                .environmentObject(trashStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(isPresented: $showFeatureCenter) {
            FeatureCenterView()
                .environmentObject(settingsStore)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(trashStore)
                .environmentObject(seenStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(item: $activeTool) { tool in
            switch tool {
            case .flightMode:
                FlightModeView(onOpenTrashSummary: {
                    activeTool = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        onOpenTrashSummary()
                    }
                })
                .environmentObject(flightPackService)
                .environmentObject(photoService)
                .environmentObject(settingsStore)
                .environmentObject(seenStore)
                .environmentObject(trashStore)
                .environmentObject(statsStore)
                .environmentObject(bookmarkStore)
            case .mediaCompression:
                MediaCompressorView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .screenshotScan:
                ScreenshotOrganizerView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .footprintMap:
                FootprintMapView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .bookmarks:
                BookmarksView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .similar:
                SimilarPhotosView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .blurry:
                BlurryPhotosView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .liveToStill:
                LiveToStillView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            case .onThisDay:
                SameDayView(isOnThisDayMode: true)
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(seenStore)
                    .environmentObject(flightPackService)
                    .environmentObject(bookmarkStore)
            }
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center) {
            Text("使用统计")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(DesignTokens.textPrimary)

            Spacer()

            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var highlightCard: some View {
        if trashStore.count > 0 {
            Button {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                onOpenTrashSummary()
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(DesignTokens.destructiveRed.opacity(0.22))
                            .frame(width: 46, height: 46)
                        Image(systemName: "trash.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(DesignTokens.destructiveRed)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("待确认删除 \(trashStore.count) 项")
                            .font(.system(size: 16.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundColor(.white)
                        Text("预计释放 \(Formatters.formatBytes(trashStore.totalEstimatedBytes))")
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundColor(DesignTokens.freedLime)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.72))
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    DesignTokens.accentIndigo.opacity(0.32),
                                    Color(hex: 0x1A1B2E)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(DesignTokens.accentIndigo.opacity(0.45), lineWidth: 0.9)
                )
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(DesignTokens.accentIndigo.opacity(0.24))
                        .frame(width: 44, height: 44)
                    Image(systemName: "sparkles")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(DesignTokens.accentIndigo)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("拾光")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Text("本地私密整理 · 已回顾 \(seenStore.count) 项")
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 8)

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    onOpenBatchSize()
                } label: {
                    Text("调整每组数量")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .glassCapsule()
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                DesignTokens.accentIndigo.opacity(0.24),
                                Color(hex: 0x171724)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(DesignTokens.accentIndigo.opacity(0.32), lineWidth: 0.85)
            )
        }
    }

    private var featureCenterCard: some View {
        Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            showFeatureCenter = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(DesignTokens.accentIndigo.opacity(0.2))
                        .frame(width: 42, height: 42)
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(DesignTokens.accentIndigo)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("功能中心")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                    Text("已开启 \(settingsStore.featureFlags.enabledToolsCount) 项功能 · 已排除 \(settingsStore.excludedAlbumIDs.count) 个相册")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.6))
            }
            .padding(14)
            .shiguangCard(cornerRadius: 18)
        }
        .buttonStyle(.plain)
    }

    private var toolboxSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("整理工具箱")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            LazyVGrid(columns: toolColumns, spacing: 10) {
                ForEach(enabledToolCards) { card in
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        activeTool = card.tool
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(card.accent.opacity(0.18))
                                    .frame(width: 36, height: 36)
                                Image(systemName: card.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(card.accent)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(card.title)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(DesignTokens.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                                Text(card.subtitle)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(DesignTokens.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .shiguangCard(cornerRadius: 18)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var categoryCardsRow: some View {
        HStack(spacing: 10) {
            ForEach(StatBucket.allCases, id: \.self) { bucket in
                categoryStatCard(for: bucket)
            }
        }
    }

    private func categoryStatCard(for bucket: StatBucket) -> some View {
        let bucketStats = statsStore.stats[bucket]

        return VStack(alignment: .leading, spacing: 12) {
            Text(bucket.displayName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(DesignTokens.textPrimary)

            Rectangle()
                .fill(DesignTokens.subtleDivider)
                .frame(height: 0.75)

            VStack(alignment: .leading, spacing: 11) {
                compactMetric(
                    icon: "eye.fill",
                    color: DesignTokens.accentBlue,
                    label: "查看",
                    value: "\(bucketStats.viewedCount)"
                )

                compactMetric(
                    icon: "trash.fill",
                    color: DesignTokens.destructiveRed,
                    label: "删除",
                    value: "\(bucketStats.deletedCount)"
                )

                compactMetric(
                    icon: "internaldrive.fill",
                    color: DesignTokens.freedLime,
                    label: "清理",
                    value: Formatters.formatBytes(bucketStats.freedBytes)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .shiguangCard(cornerRadius: 18)
    }

    private func compactMetric(icon: String, color: Color, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(color)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DesignTokens.textTertiary)
            }

            Text(value)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
    }

    private var freedSpaceCard: some View {
        let stats = statsStore.stats
        let photoFraction = clampedFiniteFraction(stats.fraction(of: .photo))
        let screenshotFraction = clampedFiniteFraction(stats.fraction(of: .screenshot))
        let videoFraction = clampedFiniteFraction(stats.fraction(of: .video))

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text("腾出空间")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)

                Spacer()

                Text("已删除 \(stats.totalDeletedCount) 项")
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textTertiary)
            }

            Text(Formatters.formatBytes(stats.totalFreedBytes))
                .font(.system(size: 40, weight: .bold))
                .monospacedDigit()
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            // Stacked horizontal rounded proportional bar
            GeometryReader { geometry in
                let totalWidth = max(0, geometry.size.width)
                let spacing: CGFloat = 2
                let segments: [(bucket: StatBucket, color: Color, fraction: Double)] = [
                    (.photo, DesignTokens.accentBlue, photoFraction),
                    (.screenshot, DesignTokens.destructiveRed, screenshotFraction),
                    (.video, DesignTokens.freedLime, videoFraction)
                ].filter { $0.fraction > 0 }
                let widths = proportionalWidths(
                    fractions: segments.map(\.fraction),
                    totalWidth: totalWidth,
                    spacing: spacing
                )

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.08))

                    if stats.totalFreedBytes > 0 && !segments.isEmpty {
                        HStack(spacing: spacing) {
                            ForEach(Array(segments.enumerated()), id: \.element.bucket) { index, segment in
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(segment.color)
                                    .frame(width: widths[index])
                            }
                        }
                        .clipShape(Capsule())
                        .animation(
                            .spring(response: 0.55, dampingFraction: 0.82),
                            value: stats.totalFreedBytes
                        )
                    }
                }
            }
            .frame(height: 12)

            // Legend row
            HStack(spacing: 14) {
                legendItem(color: DesignTokens.accentBlue, title: "照片", fraction: photoFraction)
                legendItem(color: DesignTokens.destructiveRed, title: "截屏", fraction: screenshotFraction)
                legendItem(color: DesignTokens.freedLime, title: "视频", fraction: videoFraction)
                Spacer(minLength: 0)
            }

            if stats.totalFreedBytes == 0 {
                Text("整理并确认删除后，这里会展示各类型释放空间占比")
                    .font(.system(size: 12))
                    .foregroundColor(DesignTokens.textTertiary)
            }

            HStack(spacing: 8) {
                Text("需前往系统「最近删除」彻底清空以立即释放空间")
                    .font(.system(size: 11.5))
                    .foregroundColor(DesignTokens.textTertiary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button {
                    if let url = URL(string: "photos-redirect://") {
                        openURL(url)
                    }
                } label: {
                    Text("打开系统相册")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .shiguangCard(cornerRadius: 20)
    }

    private func clampedFiniteFraction(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    private func proportionalWidths(
        fractions: [Double],
        totalWidth: CGFloat,
        spacing: CGFloat
    ) -> [CGFloat] {
        guard totalWidth.isFinite, totalWidth > 0, !fractions.isEmpty else { return Array(repeating: 0, count: fractions.count) }
        let safeFractions = fractions.map(clampedFiniteFraction)
        let gapTotal = spacing * CGFloat(max(0, safeFractions.count - 1))
        let available = max(0, totalWidth - gapTotal)
        let fractionSum = safeFractions.reduce(0, +)
        guard available > 0, fractionSum.isFinite, fractionSum > 0 else {
            return Array(repeating: 0, count: safeFractions.count)
        }

        let minSegment: CGFloat = min(6, available / CGFloat(safeFractions.count))
        var widths = safeFractions.map { max(minSegment, available * CGFloat($0 / fractionSum)) }
        let currentSum = widths.reduce(0, +)
        if currentSum > available && currentSum > 0 {
            let scale = available / currentSum
            widths = widths.map { $0 * scale }
        }
        return widths
    }

    private func legendItem(color: Color, title: String, fraction: Double) -> some View {
        let safeFraction = clampedFiniteFraction(fraction)
        let percent = Int((safeFraction * 100).rounded())
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text("\(title) \(percent)%")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var footerNote: some View {
        Text("所有统计与回顾记录仅保存在本机，无广告、无联网上传")
            .font(.system(size: 12))
            .foregroundColor(DesignTokens.textTertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 4)
    }
}
