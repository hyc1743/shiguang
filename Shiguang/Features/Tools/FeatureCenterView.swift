import SwiftUI
import UIKit
import UserNotifications

struct FeatureCenterView: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var bookmarkStore: BookmarkStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private enum ActiveToolSheet: String, Identifiable {
        case compressor
        case screenshots
        case footprint
        case bookmarks

        var id: String { rawValue }
    }

    @State private var showExcludedAlbumsSheet: Bool = false
    @State private var showFlightModeSheet: Bool = false
    @State private var activeToolSheet: ActiveToolSheet? = nil
    @State private var isUpdatingReminder: Bool = false
    @State private var reminderStatusMessage: String? = nil
    @State private var reminderNeedsSettings: Bool = false
    @State private var reminderTask: Task<Void, Never>? = nil
    @State private var widgetTask: Task<Void, Never>? = nil

    init() {}

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        minimalPhilosophyBanner
                        safetyAndFilterSection
                        cleanupToolboxSection
                        paceAndProgressSection
                        dataSaverAndMemorySection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showExcludedAlbumsSheet) {
            ExcludedAlbumsSheet()
                .environmentObject(settingsStore)
                .environmentObject(photoService)
        }
        .sheet(isPresented: $showFlightModeSheet) {
            FlightModeView()
                .environmentObject(flightPackService)
                .environmentObject(photoService)
                .environmentObject(settingsStore)
                .environmentObject(seenStore)
                .environmentObject(trashStore)
                .environmentObject(statsStore)
        }
        .sheet(item: $activeToolSheet) { sheet in
            switch sheet {
            case .compressor:
                MediaCompressorView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
            case .screenshots:
                ScreenshotOrganizerView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
            case .footprint:
                FootprintMapView()
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(bookmarkStore)
                    .environmentObject(flightPackService)
            case .bookmarks:
                BookmarksView()
                    .environmentObject(bookmarkStore)
                    .environmentObject(photoService)
                    .environmentObject(settingsStore)
                    .environmentObject(trashStore)
                    .environmentObject(statsStore)
                    .environmentObject(flightPackService)
            }
        }
        .onAppear {
            checkReminderAuthorizationIfNeeded()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                checkReminderAuthorizationIfNeeded()
            }
        }
        .onDisappear {
            reminderTask?.cancel()
            reminderTask = nil
            widgetTask?.cancel()
            widgetTask = nil
        }
    }

    // MARK: - Header & Banner

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("功能中心")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("已开启 \(settingsStore.featureFlags.enabledToolsCount) 项整理工具")
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭功能中心")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var minimalPhilosophyBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(DesignTokens.accentIndigo.opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(DesignTokens.accentIndigo)
            }

            Text("默认保持极简，所有功能均可按需开启；100% 本地运行，绝不自动删图。")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(DesignTokens.textPrimary.opacity(0.9))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(14)
        .shiguangCard(
            cornerRadius: 16,
            fill: Color(hex: 0x161622),
            borderColor: DesignTokens.accentIndigo.opacity(0.28)
        )
    }

    // MARK: - Sections

    private var safetyAndFilterSection: some View {
        sectionContainer(title: "防误伤与筛选") {
            VStack(spacing: 0) {
                featureToggleRow(
                    icon: "heart.fill",
                    iconColor: DesignTokens.favoriteRed,
                    title: "跳过已收藏",
                    subtitle: "整理队列中自动跳过红心收藏的照片与视频",
                    isOn: flagBinding(\.excludeFavorites)
                )

                divider

                featureToggleRow(
                    icon: "rectangle.stack.badge.checkmark",
                    iconColor: DesignTokens.accentBlue,
                    title: "跳过已归档照片",
                    subtitle: "仅随机回顾未入自定义相册的内容",
                    isOn: flagBinding(\.excludeAlbumOrganized)
                )

                divider

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    showExcludedAlbumsSheet = true
                } label: {
                    HStack(spacing: 12) {
                        iconBadge(systemName: "folder.badge.minus", color: DesignTokens.freedLime)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("排除相册（白名单）")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(DesignTokens.textPrimary)
                            Text("保护重要相册，不出现在待清理流中")
                                .font(.system(size: 12))
                                .foregroundColor(DesignTokens.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Text("已排除 \(settingsStore.excludedAlbumIDs.count) 个")
                            .font(.system(size: 12.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(
                                settingsStore.excludedAlbumIDs.isEmpty
                                    ? DesignTokens.textTertiary
                                    : DesignTokens.freedLime
                            )

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var cleanupToolboxSection: some View {
        sectionContainer(title: "整理工具箱") {
            VStack(spacing: 0) {
                featureToggleRow(
                    icon: "square.on.square",
                    iconColor: DesignTokens.accentIndigo,
                    title: "相似照片 / 连拍对比",
                    subtitle: "本地识别重复与连拍，推荐最佳保留项",
                    isOn: flagBinding(\.similarCleanupEnabled)
                )

                divider

                featureToggleRow(
                    icon: "aqi.medium",
                    iconColor: Color(hex: 0xFFB74D),
                    title: "模糊废片筛查",
                    subtitle: "筛选疑似模糊、过暗或过曝照片供人工复核",
                    isOn: flagBinding(\.blurDetectionEnabled)
                )

                divider

                featureToggleRow(
                    icon: "livephoto",
                    iconColor: Color(hex: 0xFFD166),
                    title: "Live Photo 实况转静态",
                    subtitle: "保留 EXIF 与相册归属，安全瘦身实况视频",
                    isOn: flagBinding(\.liveToStillEnabled)
                )

                divider

                featureToggleRow(
                    icon: "folder.badge.plus",
                    iconColor: DesignTokens.accentBlue,
                    title: "快捷「加入相册」归档",
                    subtitle: "回顾卡片与视频时一键归档至自定义相册",
                    isOn: flagBinding(\.quickAlbumArchiveEnabled)
                )

                divider

                featureToggleRow(
                    icon: "arrow.down.right.and.arrow.up.left",
                    iconColor: DesignTokens.freedLime,
                    title: "视频 / 大图压缩",
                    subtitle: "HEVC 或缩放瘦身，保留拍摄参数与相册归属",
                    isOn: flagBinding(\.mediaCompressionEnabled)
                )

                if settingsStore.featureFlags.mediaCompressionEnabled {
                    toolEntryRow(title: "打开压缩瘦身工具", subtitle: "按体积排序挑选大视频与大图") {
                        activeToolSheet = .compressor
                    }
                }

                divider

                featureToggleRow(
                    icon: "text.viewfinder",
                    iconColor: DesignTokens.accentBlue,
                    title: "截图智能整理",
                    subtitle: "本地 OCR 分类二维码/收据/聊天并支持搜文字",
                    isOn: flagBinding(\.screenshotSmartScanEnabled)
                )

                if settingsStore.featureFlags.screenshotSmartScanEnabled {
                    toolEntryRow(title: "打开截图智能整理", subtitle: "快速查找验证码、快递单与二维码") {
                        activeToolSheet = .screenshots
                    }
                }

                divider

                featureToggleRow(
                    icon: "map.fill",
                    iconColor: Color(hex: 0x5EC2B7),
                    title: "足迹地图",
                    subtitle: "按拍摄地点聚合回顾与批量清理",
                    isOn: flagBinding(\.footprintMapEnabled)
                )

                if settingsStore.featureFlags.footprintMapEnabled {
                    toolEntryRow(title: "打开足迹地图", subtitle: "探索并整理各地拍摄照片") {
                        activeToolSheet = .footprint
                    }
                }

                divider

                featureToggleRow(
                    icon: "bookmark.fill",
                    iconColor: Color(hex: 0xFFD166),
                    title: "「待定」清单",
                    subtitle: "拿不准的内容先暂存，稍后集中复核",
                    isOn: flagBinding(\.bookmarkEnabled)
                )

                if settingsStore.featureFlags.bookmarkEnabled {
                    toolEntryRow(
                        title: "查看待定清单",
                        subtitle: "当前共 \(bookmarkStore.count) 项待复核"
                    ) {
                        activeToolSheet = .bookmarks
                    }
                }
            }
        }
    }

    private func toolEntryRow(title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            action()
        } label: {
            HStack(spacing: 12) {
                Spacer()
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(DesignTokens.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DesignTokens.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var paceAndProgressSection: some View {
        sectionContainer(title: "节奏与进度") {
            VStack(spacing: 0) {
                featureToggleRow(
                    icon: "infinity",
                    iconColor: DesignTokens.accentIndigo,
                    title: "连续无限流模式",
                    subtitle: "刷完当前批次后自动无缝衔接下一组",
                    isOn: flagBinding(\.continuousReviewMode)
                )

                divider

                featureToggleRow(
                    icon: "clock.arrow.circlepath",
                    iconColor: DesignTokens.freedLime,
                    title: "断点续看",
                    subtitle: "重启应用后保留当前批次与浏览位置",
                    isOn: flagBinding(\.resumeProgressEnabled)
                )

                divider

                featureToggleRow(
                    icon: "internaldrive",
                    iconColor: DesignTokens.textPrimary.opacity(0.88),
                    title: "显示文件大小角标",
                    subtitle: "在卡片与列表中标注当前项预估体积",
                    isOn: flagBinding(\.showFileSizeBadge)
                )

                divider

                featureToggleRow(
                    icon: "rotate.right",
                    iconColor: DesignTokens.accentBlue,
                    title: "沉浸 / 视频允许横屏",
                    subtitle: "进入全屏预览或横屏视频时解锁旋转",
                    isOn: flagBinding(\.landscapeViewerEnabled)
                )
            }
        }
    }

    private var dataSaverAndMemorySection: some View {
        sectionContainer(title: "省流量与回忆") {
            VStack(spacing: 0) {
                featureToggleRow(
                    icon: "airplane",
                    iconColor: DesignTokens.freedLime,
                    title: "飞行模式（离线飞行包）",
                    subtitle: "提前将照片与视频离线缓存到沙盒，没网也能刷",
                    isOn: flagBinding(\.flightModeEnabled)
                )

                if settingsStore.featureFlags.flightModeEnabled {
                    divider

                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        showFlightModeSheet = true
                    } label: {
                        HStack(spacing: 12) {
                            Spacer()
                                .frame(width: 30)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("管理离线飞行包")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(DesignTokens.textPrimary)
                                Text(flightPackSubtitle)
                                    .font(.system(size: 12))
                                    .foregroundColor(
                                        flightPackService.isFlightModeActive
                                            ? DesignTokens.freedLime
                                            : DesignTokens.textSecondary
                                    )
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(DesignTokens.textTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                divider

                featureToggleRow(
                    icon: "antenna.radiowaves.left.and.right.slash",
                    iconColor: Color(hex: 0x5EC2B7),
                    title: "省流量模式",
                    subtitle: "不自动下载 iCloud 原图与原视频",
                    isOn: flagBinding(\.dataSaverMode)
                )

                divider

                featureToggleRow(
                    icon: "icloud",
                    iconColor: DesignTokens.accentBlue,
                    title: "显示 iCloud 徽标",
                    subtitle: "标记仅保存在云端尚未缓存到本地的项目",
                    isOn: flagBinding(\.showICloudBadge)
                )

                divider

                featureToggleRow(
                    icon: "hand.raised.slash.fill",
                    iconColor: DesignTokens.freedLime,
                    title: "无痕分享（去定位 / EXIF）",
                    subtitle: "分享时自动移除 GPS、设备型号等隐私信息",
                    isOn: flagBinding(\.privacyShareEnabled)
                )

                divider

                featureToggleRow(
                    icon: "square.grid.2x2",
                    iconColor: Color(hex: 0xFFD166),
                    title: "桌面「那年今日」小组件",
                    subtitle: "同步一张本地低体积预览图到桌面小组件",
                    isOn: widgetToggleBinding
                )

                divider

                VStack(spacing: 0) {
                    featureToggleRow(
                        icon: "bell.badge",
                        iconColor: DesignTokens.destructiveRed,
                        title: "「那年今日」每日提醒",
                        subtitle: "温和本地通知，轻点重温往年同一天",
                        isOn: reminderToggleBinding,
                        isDisabled: isUpdatingReminder
                    )

                    if settingsStore.featureFlags.onThisDayReminderEnabled {
                        HStack(spacing: 12) {
                            Spacer()
                                .frame(width: 30)

                            Text("每日提醒时间")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(DesignTokens.textSecondary)

                            Spacer()

                            DatePicker(
                                "每日提醒时间",
                                selection: reminderTimeBinding,
                                displayedComponents: .hourAndMinute
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .colorScheme(.dark)
                            .tint(DesignTokens.accentIndigo)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if let reminderStatusMessage = reminderStatusMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(Color(hex: 0xFFD166))
                            Text(reminderStatusMessage)
                                .font(.system(size: 12))
                                .foregroundColor(DesignTokens.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if reminderNeedsSettings {
                                Button("去设置") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        openURL(url)
                                    }
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(DesignTokens.accentBlue)
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }
            }
        }
    }

    // MARK: - Bindings

    private func flagBinding(_ keyPath: WritableKeyPath<FeatureFlags, Bool>) -> Binding<Bool> {
        Binding(
            get: { settingsStore.featureFlags[keyPath: keyPath] },
            set: { newValue in
                guard settingsStore.featureFlags[keyPath: keyPath] != newValue else { return }
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                settingsStore.featureFlags[keyPath: keyPath] = newValue
            }
        )
    }

    private var widgetToggleBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.featureFlags.onThisDayWidgetEnabled },
            set: { newValue in
                guard settingsStore.featureFlags.onThisDayWidgetEnabled != newValue else { return }
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                settingsStore.featureFlags.onThisDayWidgetEnabled = newValue
                widgetTask?.cancel()
                let service = photoService
                widgetTask = Task {
                    await WidgetBridgeService.updateSnapshot(using: service, enabled: newValue)
                }
            }
        )
    }

    private var reminderToggleBinding: Binding<Bool> {
        Binding(
            get: { settingsStore.featureFlags.onThisDayReminderEnabled },
            set: { newValue in
                updateReminderEnabled(newValue)
            }
        )
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                let calendar = Calendar.current
                let hour = min(23, max(0, settingsStore.reminderHour))
                let minute = min(59, max(0, settingsStore.reminderMinute))
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            },
            set: { newDate in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let hour = min(23, max(0, components.hour ?? 20))
                let minute = min(59, max(0, components.minute ?? 30))
                settingsStore.reminderHour = hour
                settingsStore.reminderMinute = minute
                reminderStatusMessage = nil

                guard settingsStore.featureFlags.onThisDayReminderEnabled else { return }
                reminderTask?.cancel()
                reminderTask = Task {
                    do {
                        try await ReminderService.scheduleDailyReminder(hour: hour, minute: minute)
                    } catch {
                        guard !Task.isCancelled else { return }
                        reminderStatusMessage = "提醒时间更新失败，请稍后重试"
                    }
                }
            }
        )
    }

    // MARK: - Reminder Logic

    private func updateReminderEnabled(_ enabled: Bool) {
        reminderTask?.cancel()
        reminderStatusMessage = nil
        reminderNeedsSettings = false

        if !enabled {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            ReminderService.cancelDailyReminder()
            withAnimation(.easeInOut(duration: 0.2)) {
                settingsStore.featureFlags.onThisDayReminderEnabled = false
            }
            return
        }

        isUpdatingReminder = true
        let hour = min(23, max(0, settingsStore.reminderHour))
        let minute = min(59, max(0, settingsStore.reminderMinute))

        reminderTask = Task {
            let granted = await ReminderService.requestAndScheduleDaily(hour: hour, minute: minute)
            guard !Task.isCancelled else {
                isUpdatingReminder = false
                return
            }
            isUpdatingReminder = false
            if granted {
                withAnimation(.easeInOut(duration: 0.2)) {
                    settingsStore.featureFlags.onThisDayReminderEnabled = true
                }
                reminderStatusMessage = nil
                reminderNeedsSettings = false
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    settingsStore.featureFlags.onThisDayReminderEnabled = false
                }
                reminderStatusMessage = "未获得通知权限，请在系统设置中开启拾光通知"
                reminderNeedsSettings = true
                HapticService.notification(.warning, enabled: settingsStore.hapticsEnabled)
            }
        }
    }

    private func checkReminderAuthorizationIfNeeded() {
        guard settingsStore.featureFlags.onThisDayReminderEnabled else {
            reminderNeedsSettings = false
            return
        }
        Task {
            let status = await ReminderService.authorizationStatus()
            if status == .denied {
                reminderStatusMessage = "系统通知权限已关闭，每日提醒暂无法送达"
                reminderNeedsSettings = true
            } else if reminderNeedsSettings {
                reminderStatusMessage = nil
                reminderNeedsSettings = false
            }
        }
    }

    // MARK: - Shared Row Helpers

    private func sectionContainer<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            content()
                .shiguangCard(cornerRadius: 18)
        }
    }

    private func featureToggleRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        isDisabled: Bool = false
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                iconBadge(systemName: icon, color: iconColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(DesignTokens.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .tint(DesignTokens.accentIndigo)
        .disabled(isDisabled)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var flightPackSubtitle: String {
        if flightPackService.isPacking {
            return "正在打包 \(flightPackService.progress.completedCount) / \(flightPackService.progress.totalCount)…"
        }
        if flightPackService.isFlightModeActive {
            return "飞行中 · 已缓存 \(flightPackService.cachedPhotoCount + flightPackService.cachedVideoCount) 项"
        }
        if flightPackService.hasPack {
            return "已就绪 · \(flightPackService.cachedPhotoCount) 张照片（\(Formatters.formatBytes(flightPackService.totalCachedBytes))）"
        }
        return "离线打包，无网环境零流量整理"
    }

    private func iconBadge(systemName: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color.opacity(0.15))
                .frame(width: 30, height: 30)
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(color)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(DesignTokens.subtleDivider)
            .frame(height: 0.75)
            .padding(.leading, 58)
    }
}
