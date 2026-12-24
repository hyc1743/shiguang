import SwiftUI
import UIKit

struct FlightModeView: View {
    let onOpenTrashSummary: (() -> Void)?

    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var statsStore: StatsStore
    @Environment(\.dismiss) private var dismiss

    @State private var showScopeSheet: Bool = false
    @State private var showClearAlert: Bool = false
    @State private var showCellularAlert: Bool = false
    @State private var pendingResumeExisting: Bool = false

    @State private var dummyPhotoSort: PhotoSortMode = .random
    @State private var dummyVideoFilter: VideoFilterMode = .all
    @State private var dummyVideoSort: VideoSortMode = .random

    private let photoCountOptions = [100, 200, 300, 500]
    private let videoCountOptions = [10, 20, 30]

    init(onOpenTrashSummary: (() -> Void)? = nil) {
        self.onOpenTrashSummary = onOpenTrashSummary
    }

    private var estimatedBytes: Int64 {
        flightPackService.estimatedPackBytes
    }

    private var hasEnoughDiskSpace: Bool {
        guard flightPackService.availableDiskBytes > 0 else { return true }
        return FlightPackService.hasSufficientDiskSpace(
            availableBytes: flightPackService.availableDiskBytes,
            requiredBytes: estimatedBytes,
            budgetBytes: flightPackService.config.storageBudget.rawValue
        )
    }

    private var packingProgressFraction: Double {
        let raw = flightPackService.progress.fraction
        guard raw.isFinite else { return 0 }
        return min(1, max(0, raw))
    }

    private var diskUsageFraction: Double {
        let available = flightPackService.availableDiskBytes
        guard available > 0 else { return 0 }
        let ratio = Double(min(estimatedBytes, flightPackService.config.storageBudget.rawValue)) / Double(available)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }

    private var scopeDisplayLabel: String {
        if flightPackService.config.scope.isAll {
            return flightPackService.config.prioritizeUnseen ? "随机未回顾" : "全部随机"
        }
        return flightPackService.config.scope.displayName
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        statusPillRow

                        if flightPackService.isPacking {
                            packingProgressCard
                        }

                        if flightPackService.hasPack {
                            activePackHeroCard
                        }

                        if let errorMessage = flightPackService.lastErrorMessage, !errorMessage.isEmpty {
                            errorBanner(errorMessage)
                        }

                        if !flightPackService.isPacking {
                            packingConfigSection
                        }

                        privacyReassuranceBanner
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showScopeSheet) {
            ScopeFilterSheet(
                isVideo: false,
                scope: $flightPackService.config.scope,
                photoSortMode: $dummyPhotoSort,
                videoFilterMode: $dummyVideoFilter,
                videoSortMode: $dummyVideoSort
            ) {}
            .environmentObject(settingsStore)
            .environmentObject(photoService)
            .environmentObject(seenStore)
        }
        .alert("使用蜂窝网络离线打包？", isPresented: $showCellularAlert) {
            Button("取消", role: .cancel) {}
            Button("继续打包") {
                beginPacking(resumeExisting: pendingResumeExisting)
            }
        } message: {
            Text("当前处于蜂窝网络，离线缓存 iCloud 照片或视频可能消耗较多流量。建议连接 Wi-Fi 后再操作。")
        }
        .alert("清空离线缓存？", isPresented: $showClearAlert) {
            Button("取消", role: .cancel) {}
            Button("确认清空", role: .destructive) {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                flightPackService.clearPack()
                flightPackService.refreshDiskSpace()
            }
        } message: {
            Text("仅清空应用沙盒内的离线缓存并退出飞行模式，绝不会删除或修改系统相册中的任何照片与视频。")
        }
        .onAppear {
            flightPackService.refreshDiskSpace()
        }
    }

    // MARK: - Header & Status Pills

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Image(systemName: "airplane")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(
                            flightPackService.isFlightModeActive
                                ? DesignTokens.freedLime
                                : DesignTokens.accentBlue
                        )
                    Text("飞行模式")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                }
                Text("出发前离线打包，万米高空零流量轻松整理")
                    .font(.system(size: 12))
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
            .accessibilityLabel("关闭飞行模式")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var statusPillRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: networkIconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(networkTintColor)
                Text(flightPackService.networkState.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(networkTintColor)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(Capsule().fill(networkTintColor.opacity(0.14)))
            .overlay(Capsule().strokeBorder(networkTintColor.opacity(0.32), lineWidth: 0.7))

            if flightPackService.networkState == .cellular {
                Text("建议使用 Wi-Fi")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color(hex: 0xFFD166))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(DesignTokens.textSecondary)
                Text(
                    flightPackService.availableDiskBytes > 0
                        ? "可用 \(Formatters.formatBytes(flightPackService.availableDiskBytes))"
                        : "空间检测中"
                )
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textSecondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .glassCapsule()
        }
    }

    // MARK: - Active Pack Hero

    private var activePackHeroCard: some View {
        let isActive = flightPackService.isFlightModeActive

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill((isActive ? DesignTokens.freedLime : DesignTokens.accentBlue).opacity(0.18))
                        .frame(width: 40, height: 40)
                    Image(systemName: isActive ? "airplane.departure" : "checkmark.icloud.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(isActive ? DesignTokens.freedLime : DesignTokens.accentBlue)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isActive ? "飞行模式已开启" : "离线飞行包已就绪")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                    Text(isActive ? "当前仅读取本地离线包，零网络消耗" : "可随时切换进入纯离线整理状态")
                        .font(.system(size: 12))
                        .foregroundColor(DesignTokens.textSecondary)
                }

                Spacer()
            }

            HStack(spacing: 8) {
                metricBox(title: "离线照片", value: "\(flightPackService.cachedPhotoCount) 张")
                metricBox(title: "离线视频", value: "\(flightPackService.cachedVideoCount) 段")
                metricBox(title: "占用空间", value: Formatters.formatBytes(flightPackService.totalCachedBytes))
            }

            Button {
                HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    if isActive {
                        flightPackService.deactivateFlightMode()
                    } else {
                        flightPackService.activateFlightMode()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isActive ? "wifi" : "airplane")
                        .font(.system(size: 15, weight: .bold))
                    Text(isActive ? "退出飞行模式" : "开启飞行模式")
                        .font(.system(size: 15.5, weight: .bold))
                }
                .foregroundColor(isActive ? .white : Color(hex: 0x0B0B0F))
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(
                    Capsule()
                        .fill(isActive ? DesignTokens.surfaceElevated : DesignTokens.freedLime)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isActive ? DesignTokens.glassBorder : Color.clear,
                            lineWidth: 0.8
                        )
                )
            }
            .buttonStyle(.plain)

            if flightPackService.isPackIncomplete && !flightPackService.isPacking {
                Button {
                    requestStartPacking(resumeExisting: true)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("继续完成离线打包")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(Capsule().fill(DesignTokens.accentIndigo))
                }
                .buttonStyle(.plain)
                .disabled(!photoService.authorizationState.canReadAssets)
            }

            HStack(spacing: 10) {
                if let onOpenTrashSummary = onOpenTrashSummary, trashStore.count > 0 {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        onOpenTrashSummary()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("本次待删 \(trashStore.count) 项")
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.88)))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showClearAlert = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "xmark.bin")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("清空离线缓存")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(DesignTokens.destructiveRed)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.14)))
                    .overlay(
                        Capsule()
                            .strokeBorder(DesignTokens.destructiveRed.opacity(0.3), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .disabled(flightPackService.isPacking)
            }
        }
        .padding(16)
        .shiguangCard(
            cornerRadius: 20,
            fill: isActive ? Color(hex: 0x131B17) : Color(hex: 0x141824),
            borderColor: (isActive ? DesignTokens.freedLime : DesignTokens.accentBlue).opacity(0.34)
        )
    }

    private func metricBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DesignTokens.textTertiary)
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundColor(DesignTokens.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
    }

    // MARK: - Packing Progress Card

    private var packingProgressCard: some View {
        let progress = flightPackService.progress
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(progress.currentPhase.isEmpty ? "正在准备离线包…" : progress.currentPhase)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                    Text("打包期间保持屏幕常亮，可随时暂停")
                        .font(.system(size: 11.5))
                        .foregroundColor(DesignTokens.textSecondary)
                }
                Spacer()
                Text("\(Int((packingProgressFraction * 100).rounded()))%")
                    .font(.system(size: 20, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.accentBlue)
            }

            ProgressView(value: packingProgressFraction)
                .tint(DesignTokens.accentIndigo)

            HStack(spacing: 12) {
                Text("\(progress.completedCount) / \(progress.totalCount) 项")
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textPrimary)

                Text("已写入 \(Formatters.formatBytes(progress.bytesWritten))")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.freedLime)

                Spacer()

                if progress.skippedCount > 0 || progress.failedCount > 0 {
                    Text("跳过 \(progress.skippedCount) · 失败 \(progress.failedCount)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundColor(DesignTokens.textTertiary)
                }
            }

            Button {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                flightPackService.pauseOrCancelPacking()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 12.5, weight: .bold))
                    Text("暂停并保留已缓存")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Capsule().fill(DesignTokens.surfaceElevated))
                .overlay(Capsule().strokeBorder(DesignTokens.glassBorder, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .shiguangCard(
            cornerRadius: 20,
            fill: Color(hex: 0x161724),
            borderColor: DesignTokens.accentIndigo.opacity(0.36)
        )
    }

    // MARK: - Config Section

    private var packingConfigSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(flightPackService.hasPack ? "重新配置并打包" : "离线包配置")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(DesignTokens.textSecondary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 16) {
                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    showScopeSheet = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("内容范围")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(DesignTokens.textPrimary)
                            Text("选择随机全部、指定月份或自定义相册")
                                .font(.system(size: 11.5))
                                .foregroundColor(DesignTokens.textSecondary)
                        }
                        Spacer()
                        Text(scopeDisplayLabel)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(DesignTokens.accentBlue)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(DesignTokens.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                divider

                Toggle(isOn: $flightPackService.config.prioritizeUnseen) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("优先未回顾内容")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(DesignTokens.textPrimary)
                        Text("优先打包你还没整理过的照片与视频")
                            .font(.system(size: 11.5))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                }
                .tint(DesignTokens.accentIndigo)

                divider

                VStack(alignment: .leading, spacing: 8) {
                    Text("照片数量")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(DesignTokens.textPrimary)
                    HStack(spacing: 8) {
                        ForEach(photoCountOptions, id: \.self) { count in
                            pillButton(
                                title: "\(count) 张",
                                isSelected: flightPackService.config.photoCount == count
                            ) {
                                flightPackService.config.photoCount = count
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("照片画质")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(DesignTokens.textPrimary)
                    HStack(spacing: 8) {
                        ForEach(FlightPhotoQuality.allCases) { quality in
                            pillButton(
                                title: quality.displayName,
                                isSelected: flightPackService.config.photoQuality == quality
                            ) {
                                flightPackService.config.photoQuality = quality
                            }
                        }
                    }
                }

                divider

                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $flightPackService.config.includeVideos) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("包含视频")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundColor(DesignTokens.textPrimary)
                            Text("逐个离线缓存，自动跳过超限大视频")
                                .font(.system(size: 11.5))
                                .foregroundColor(DesignTokens.textSecondary)
                        }
                    }
                    .tint(DesignTokens.accentIndigo)

                    if flightPackService.config.includeVideos {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                ForEach(videoCountOptions, id: \.self) { count in
                                    pillButton(
                                        title: "\(count) 段",
                                        isSelected: flightPackService.config.videoCount == count
                                    ) {
                                        flightPackService.config.videoCount = count
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                ForEach(FlightVideoQuality.allCases) { quality in
                                    pillButton(
                                        title: quality.displayName,
                                        isSelected: flightPackService.config.videoQuality == quality
                                    ) {
                                        flightPackService.config.videoQuality = quality
                                    }
                                }
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                divider

                Toggle(isOn: $flightPackService.config.includeLiveVideos) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("包含实况动态")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(DesignTokens.textPrimary)
                        Text("额外离线 Live Photo 附带短视频（体积更大）")
                            .font(.system(size: 11.5))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                }
                .tint(DesignTokens.accentIndigo)

                divider

                VStack(alignment: .leading, spacing: 8) {
                    Text("存储预算上限")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(DesignTokens.textPrimary)
                    HStack(spacing: 8) {
                        ForEach(FlightStorageBudget.allCases) { budget in
                            pillButton(
                                title: budget.displayName,
                                isSelected: flightPackService.config.storageBudget == budget
                            ) {
                                flightPackService.config.storageBudget = budget
                            }
                        }
                    }
                }

                storageEstimateCard

                Button {
                    requestStartPacking(resumeExisting: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                        Text("开始离线打包")
                            .font(.system(size: 15.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        Capsule()
                            .fill(
                                (!photoService.authorizationState.canReadAssets || !hasEnoughDiskSpace)
                                    ? DesignTokens.surfaceElevated
                                    : DesignTokens.accentIndigo
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!photoService.authorizationState.canReadAssets || !hasEnoughDiskSpace)
            }
            .padding(16)
            .shiguangCard(cornerRadius: 20)
        }
    }

    private var storageEstimateCard: some View {
        let budgetBytes = flightPackService.config.storageBudget.rawValue
        let overBudget = estimatedBytes > budgetBytes
        let tintColor: Color = !hasEnoughDiskSpace
            ? DesignTokens.destructiveRed
            : (overBudget ? Color(hex: 0xFFD166) : DesignTokens.freedLime)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("预计占用 \(Formatters.formatBytes(estimatedBytes))")
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(tintColor)
                Spacer()
                Text("上限 \(flightPackService.config.storageBudget.displayName)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(DesignTokens.textSecondary)
            }

            ProgressView(value: diskUsageFraction)
                .tint(tintColor)

            if !hasEnoughDiskSpace {
                Text("设备可用空间不足（需预留至少 2 GB 系统空间），请减少数量或调低存储预算。")
                    .font(.system(size: 11.5))
                    .foregroundColor(DesignTokens.destructiveRed)
                    .fixedSize(horizontal: false, vertical: true)
            } else if overBudget {
                Text("预计体积超出预算上限，打包将在达到 \(flightPackService.config.storageBudget.displayName) 时自动安全停止。")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: 0xFFD166))
                    .fixedSize(horizontal: false, vertical: true)
            } else if flightPackService.networkState == .offline {
                Text("当前无网络，将仅离线缓存本机已有的照片与视频。")
                    .font(.system(size: 11.5))
                    .foregroundColor(DesignTokens.accentBlue)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tintColor.opacity(0.24), lineWidth: 0.75)
        )
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13.5))
                .foregroundColor(Color(hex: 0xFFD166))
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(DesignTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .shiguangCard(
            cornerRadius: 14,
            fill: Color(hex: 0x241B14),
            borderColor: Color(hex: 0xFFD166).opacity(0.32)
        )
    }

    private var privacyReassuranceBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 14))
                .foregroundColor(DesignTokens.accentIndigo)
            Text("离线包仅保存在应用沙盒内（不进 iCloud 备份，绝不污染系统相册）。")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(13)
        .shiguangCard(
            cornerRadius: 14,
            fill: Color(hex: 0x151520),
            borderColor: DesignTokens.accentIndigo.opacity(0.24)
        )
    }

    // MARK: - Helpers

    private func pillButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                action()
            }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(isSelected ? .white : DesignTokens.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    Capsule()
                        .fill(isSelected ? DesignTokens.accentIndigo : DesignTokens.surfaceElevated)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.2) : DesignTokens.cardBorder,
                            lineWidth: 0.7
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var divider: some View {
        Rectangle()
            .fill(DesignTokens.subtleDivider)
            .frame(height: 0.75)
    }

    private var networkIconName: String {
        switch flightPackService.networkState {
        case .wifi:
            return "wifi"
        case .cellular:
            return "antenna.radiowaves.left.and.right"
        case .offline:
            return "wifi.slash"
        case .unknown:
            return "network"
        }
    }

    private var networkTintColor: Color {
        switch flightPackService.networkState {
        case .wifi:
            return DesignTokens.freedLime
        case .cellular:
            return Color(hex: 0xFFD166)
        case .offline:
            return DesignTokens.accentBlue
        case .unknown:
            return DesignTokens.textSecondary
        }
    }

    private func requestStartPacking(resumeExisting: Bool) {
        if flightPackService.networkState == .cellular {
            pendingResumeExisting = resumeExisting
            showCellularAlert = true
            return
        }
        beginPacking(resumeExisting: resumeExisting)
    }

    private func beginPacking(resumeExisting: Bool) {
        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
        flightPackService.startPacking(
            using: photoService,
            settingsStore: settingsStore,
            seenStore: seenStore,
            trashStore: trashStore,
            resumeExisting: resumeExisting
        )
    }
}
