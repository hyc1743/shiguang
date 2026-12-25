import SwiftUI
import UIKit

struct SettingsSheet: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var showResetSeenAlert: Bool = false
    @State private var showResetStatsAlert: Bool = false
    @State private var showFeatureCenter: Bool = false
    @State private var showExcludedAlbums: Bool = false
    @State private var showFlightMode: Bool = false
    @State private var isUpdatingReminder: Bool = false
    @State private var showReminderDeniedAlert: Bool = false

    private let batchColumns = [
        GridItem(.adaptive(minimum: 56), spacing: 6)
    ]

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.5.0"
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        modularSection
                        batchPaceSection
                        interactionSection
                        gestureGuideSection
                        permissionAndRecordsSection
                        aboutSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
            }
        }
        .onAppear {
            photoService.refreshAuthorizationStatus()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                photoService.refreshAuthorizationStatus()
            }
        }
        .sheet(isPresented: $showFeatureCenter) {
            FeatureCenterView()
                .environmentObject(settingsStore)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(seenStore)
                .environmentObject(trashStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(isPresented: $showExcludedAlbums) {
            ExcludedAlbumsSheet()
                .environmentObject(settingsStore)
        }
        .sheet(isPresented: $showFlightMode) {
            FlightModeView()
                .environmentObject(flightPackService)
                .environmentObject(photoService)
                .environmentObject(settingsStore)
                .environmentObject(seenStore)
                .environmentObject(trashStore)
                .environmentObject(statsStore)
                .environmentObject(bookmarkStore)
        }
        .alert("重置已回顾记录？", isPresented: $showResetSeenAlert) {
            Button("取消", role: .cancel) {}
            Button("确认重置", role: .destructive) {
                seenStore.reset()
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            }
        } message: {
            Text("当前已记录 \(seenStore.count) 项。重置后，之前看过的照片和视频可能会再次优先出现。")
        }
        .alert("重置统计数据？", isPresented: $showResetStatsAlert) {
            Button("取消", role: .cancel) {}
            Button("确认重置", role: .destructive) {
                statsStore.reset()
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            }
        } message: {
            Text("将清空查看、删除和释放空间的累计统计，不会影响相册中的任何内容。")
        }
        .alert("未获得通知权限", isPresented: $showReminderDeniedAlert) {
            Button("稍后再说", role: .cancel) {}
            Button("前往系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
        } message: {
            Text("请在系统设置中开启拾光的通知权限，即可接收每日「那年今日」温和提醒。")
        }
    }

    private var headerBar: some View {
        HStack {
            Text("设置")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(DesignTokens.textPrimary)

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
            .accessibilityLabel("关闭设置")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var modularSection: some View {
        sectionContainer(title: "功能模块") {
            VStack(spacing: 0) {
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    showFeatureCenter = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DesignTokens.accentIndigo.opacity(0.2))
                                .frame(width: 30, height: 30)
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(DesignTokens.accentIndigo)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("功能中心（开关与模块化配置）")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(DesignTokens.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text("已开启 \(settingsStore.featureFlags.enabledToolsCount) 项功能")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                divider

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    showFlightMode = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DesignTokens.accentBlue.opacity(0.2))
                                .frame(width: 30, height: 30)
                            Image(systemName: "airplane")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(DesignTokens.accentBlue)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("飞行模式")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(DesignTokens.textPrimary)
                            Text(flightModeStatusText)
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                divider

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    showExcludedAlbums = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DesignTokens.accentBlue.opacity(0.2))
                                .frame(width: 30, height: 30)
                            Image(systemName: "folder.fill.badge.minus")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(DesignTokens.accentBlue)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("排除相册（已排除 \(settingsStore.excludedAlbumIDs.count) 个）")
                                .font(.system(size: 15, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(DesignTokens.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text("白名单相册中的照片不会出现在随机回顾中")
                                .font(.system(size: 12))
                                .foregroundColor(DesignTokens.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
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

    private var batchPaceSection: some View {
        sectionContainer(title: "回顾节奏") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("照片每组数量")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    batchOptionGrid(selection: $settingsStore.photoBatchSize)
                }

                Rectangle()
                    .fill(DesignTokens.subtleDivider)
                    .frame(height: 0.75)

                VStack(alignment: .leading, spacing: 8) {
                    Text("视频每组数量")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    batchOptionGrid(selection: $settingsStore.videoBatchSize)
                }
            }
            .padding(16)
        }
    }

    private func batchOptionGrid(selection: Binding<Int>) -> some View {
        LazyVGrid(columns: batchColumns, spacing: 6) {
            ForEach(BatchSizeOption.allCases) { option in
                let isSelected = selection.wrappedValue == option.rawValue
                Button {
                    guard !isSelected else { return }
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                        selection.wrappedValue = option.rawValue
                    }
                } label: {
                    Text("\(option.rawValue)")
                        .font(.system(size: 13.5, weight: isSelected ? .bold : .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            Capsule()
                                .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.white.opacity(0.18) : Color.white.opacity(0.06),
                                    lineWidth: 0.7
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var interactionSection: some View {
        sectionContainer(title: "交互体验与提醒") {
            VStack(spacing: 0) {
                toggleRow(title: "触感反馈", icon: "waveform", isOn: $settingsStore.hapticsEnabled)
                divider
                toggleRow(title: "视频默认静音", icon: "speaker.slash.fill", isOn: $settingsStore.videoStartsMuted)
                divider
                toggleRow(title: "优先未回顾内容", icon: "sparkles", isOn: $settingsStore.prioritizeUnseen)
                divider
                toggleRow(title: "显示手势提示", icon: "hand.draw", isOn: $settingsStore.showGestureHints)
                divider
                toggleRow(title: "省流量模式", icon: "icloud.slash.fill", isOn: $settingsStore.featureFlags.dataSaverMode)
                divider
                toggleRow(title: "连续无限流", icon: "infinity", isOn: $settingsStore.featureFlags.continuousReviewMode)
                divider
                toggleRow(title: "断点续看", icon: "bookmark.fill", isOn: $settingsStore.featureFlags.resumeProgressEnabled)
                divider
                toggleRow(title: "无痕分享（去定位/EXIF）", icon: "lock.shield.fill", isOn: $settingsStore.featureFlags.privacyShareEnabled)
                divider
                toggleRow(title: "删除后提示返回相册", icon: "photo.on.rectangle", isOn: postDeletePromptBinding)
                divider
                toggleRow(title: "沉浸/视频允许横屏", icon: "rectangle.landscape.rotate", isOn: $settingsStore.featureFlags.landscapeViewerEnabled)
                divider
                Toggle(isOn: reminderToggleBinding) {
                    HStack(spacing: 12) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(DesignTokens.accentIndigo)
                            .frame(width: 24)
                        Text("那年今日提醒")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(DesignTokens.textPrimary)
                    }
                }
                .tint(DesignTokens.accentIndigo)
                .disabled(isUpdatingReminder)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if settingsStore.featureFlags.onThisDayReminderEnabled {
                    divider
                    HStack {
                        Text("每日提醒时间")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                        Spacer()
                        DatePicker(
                            "",
                            selection: reminderTimeBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .colorScheme(.dark)
                        .tint(DesignTokens.accentIndigo)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var postDeletePromptBinding: Binding<Bool> {
        Binding<Bool>(
            get: { !settingsStore.suppressPostDeletePhotosPrompt },
            set: { shouldPrompt in
                settingsStore.suppressPostDeletePhotosPrompt = !shouldPrompt
            }
        )
    }

    private var reminderToggleBinding: Binding<Bool> {
        Binding<Bool>(
            get: { settingsStore.featureFlags.onThisDayReminderEnabled },
            set: { wantsEnabled in
                if wantsEnabled {
                    guard !isUpdatingReminder else { return }
                    isUpdatingReminder = true
                    let hour = settingsStore.reminderHour
                    let minute = settingsStore.reminderMinute
                    Task {
                        let granted = await ReminderService.requestAndScheduleDaily(hour: hour, minute: minute)
                        isUpdatingReminder = false
                        settingsStore.featureFlags.onThisDayReminderEnabled = granted
                        if !granted {
                            showReminderDeniedAlert = true
                        }
                    }
                } else {
                    ReminderService.cancelDailyReminder()
                    settingsStore.featureFlags.onThisDayReminderEnabled = false
                }
            }
        )
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding<Date>(
            get: {
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                comps.hour = settingsStore.reminderHour
                comps.minute = settingsStore.reminderMinute
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let hour = min(23, max(0, comps.hour ?? 20))
                let minute = min(59, max(0, comps.minute ?? 30))
                settingsStore.reminderHour = hour
                settingsStore.reminderMinute = minute
                if settingsStore.featureFlags.onThisDayReminderEnabled {
                    Task {
                        try? await ReminderService.scheduleDailyReminder(hour: hour, minute: minute)
                    }
                }
            }
        )
    }

    private func toggleRow(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(DesignTokens.accentIndigo)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(DesignTokens.textPrimary)
            }
        }
        .tint(DesignTokens.accentIndigo)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var gestureGuideSection: some View {
        sectionContainer(title: "手势指南") {
            VStack(spacing: 0) {
                gestureRow(icon: "arrow.up", color: DesignTokens.destructiveRed, title: "上滑删除", detail: "移入待删列表，二次确认后才删除")
                divider
                gestureRow(icon: "arrow.left", color: DesignTokens.accentBlue, title: "左滑跳过", detail: "保留当前照片并切换到下一张")
                divider
                gestureRow(icon: "arrow.right", color: DesignTokens.accentIndigo, title: "右滑返回", detail: "回到上一张重新查看")
                divider
                gestureRow(icon: "arrow.down", color: DesignTokens.freedLime, title: "下滑详情", detail: "查看拍摄参数、位置与回到那天")
                divider
                gestureRow(icon: "heart.fill", color: DesignTokens.favoriteRed, title: "双击收藏", detail: "快速标记或取消收藏心动瞬间")
                divider
                gestureRow(icon: "livephoto", color: Color(hex: 0xFFD166), title: "长按实况", detail: "按住即可播放实况照片动态效果")
                divider
                gestureRow(icon: "hand.tap", color: .white.opacity(0.85), title: "单击沉浸", detail: "进入纯净全屏预览，支持双指缩放")
                divider
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        settingsStore.resetOnboarding()
                    }
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DesignTokens.accentIndigo.opacity(0.2))
                                .frame(width: 30, height: 30)
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(DesignTokens.accentIndigo)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("重新查看新手引导")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(DesignTokens.textPrimary)
                            Text("再次观看手势动画指导")
                                .font(.system(size: 12))
                                .foregroundColor(DesignTokens.textSecondary)
                        }

                        Spacer(minLength: 0)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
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

    private func gestureRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(color.opacity(0.15))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(DesignTokens.textSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var permissionAndRecordsSection: some View {
        sectionContainer(title: "相册权限与记录") {
            VStack(spacing: 0) {
                HStack {
                    Text("当前权限")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    Spacer()
                    Text(authStatusText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(authStatusColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(authStatusColor.opacity(0.15)))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                divider

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    HStack {
                        Text("前往系统设置")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(DesignTokens.accentBlue)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                divider

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已回顾记录")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(DesignTokens.textPrimary)
                        Text("已回顾 \(seenStore.count) 项")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    Spacer()
                    Button {
                        showResetSeenAlert = true
                    } label: {
                        Text("重置已回顾记录")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.destructiveRed)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                divider

                HStack {
                    Text("统计数据")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    Spacer()
                    Button {
                        showResetStatsAlert = true
                    } label: {
                        Text("重置统计数据")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.destructiveRed)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var aboutSection: some View {
        sectionContainer(title: "关于拾光") {
            VStack(spacing: 0) {
                HStack {
                    Text("应用名称")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    Spacer()
                    Text("拾光")
                        .font(.system(size: 14.5))
                        .foregroundColor(DesignTokens.textSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                divider

                HStack {
                    Text("版本")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                    Spacer()
                    Text(appVersion)
                        .font(.system(size: 14.5))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                divider

                VStack(alignment: .leading, spacing: 6) {
                    Text("100% 本地运行 · 零广告 · 零内购")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(DesignTokens.freedLime)
                    Text("所有回顾、分析、统计与删除操作均在本机通过系统相册完成，绝不联网上传任何照片或视频。")
                        .font(.system(size: 12.5))
                        .foregroundColor(DesignTokens.textSecondary)
                        .lineSpacing(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
    }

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

    private var divider: some View {
        Rectangle()
            .fill(DesignTokens.subtleDivider)
            .frame(height: 0.75)
            .padding(.leading, 16)
    }

    private var flightModeStatusText: String {
        let total = flightPackService.cachedPhotoCount + flightPackService.cachedVideoCount
        if flightPackService.isFlightModeActive {
            return "飞行中 · 已缓存 \(total) 项"
        }
        if flightPackService.hasPack {
            return "已就绪 · \(flightPackService.cachedPhotoCount) 张 · \(Formatters.formatBytes(flightPackService.totalCachedBytes))"
        }
        return "提前离线打包，没网也能零流量整理"
    }

    private var authStatusText: String {
        switch photoService.authorizationState {
        case .authorized:
            return "完整访问"
        case .limited:
            return "部分照片"
        case .notDetermined:
            return "未授权"
        case .denied:
            return "已拒绝"
        case .restricted:
            return "受限制"
        }
    }

    private var authStatusColor: Color {
        switch photoService.authorizationState {
        case .authorized:
            return DesignTokens.freedLime
        case .limited:
            return Color(hex: 0xFFD166)
        case .notDetermined, .denied, .restricted:
            return DesignTokens.destructiveRed
        }
    }
}
