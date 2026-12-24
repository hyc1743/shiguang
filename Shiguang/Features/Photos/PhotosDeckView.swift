import Photos
import PhotosUI
import SwiftUI
import UIKit

struct PhotosDeckView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var resumeStore: ResumeSessionStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore

    let isActiveTab: Bool
    let isSuspendedByModal: Bool
    let onImmersionChanged: (Bool) -> Void
    let onOpenBatchSize: () -> Void
    let onOpenTrashSummary: (String) -> Void
    let onOpenFlightMode: (() -> Void)?

    @State private var selectedCategory: MediaCategory = .photos
    @State private var batch: [MediaItem] = []
    @State private var batchID: UUID = UUID()
    @State private var currentIndex: Int = 0
    @State private var undoStack: [UndoRecord] = []
    @State private var batchViewedIDs: Set<String> = []
    @State private var batchFavoritedIDs: Set<String> = []
    @State private var batchDeletedIDs: Set<String> = []
    @State private var favoriteInFlightIDs: Set<String> = []

    @State private var ambientColors: [Color] = PhotosDeckView.defaultAmbientColors
    @State private var dominantColorCache: [String: [Color]] = [:]
    @State private var activePreviewImage: UIImage? = nil

    @State private var isImmersionActive: Bool = false
    @State private var immersionItem: MediaItem? = nil
    @State private var immersionImage: UIImage? = nil
    @State private var immersionDismissOffset: CGFloat = 0
    @State private var immersionLoadFailed: Bool = false
    @State private var immersionRetryToken: Int = 0
    @State private var immersionAllowOneTimeNetwork: Bool = false
    @State private var liveStopSignal: UUID? = nil

    @State private var showScopeSheet: Bool = false
    @State private var albumPickerTarget: AlbumPickerPayload? = nil
    @State private var convertingLiveToStillID: String? = nil
    @State private var batchLoadTask: Task<Void, Never>? = nil
    @State private var batchLoadGeneration: UInt64 = 0
    @State private var hasAttemptedSessionRestore: Bool = false
    @State private var autoAdvanceTask: Task<Void, Never>? = nil

    @State private var detailItem: MediaItem? = nil
    @State private var sharePayload: SharePayload? = nil
    @State private var isPreparingShare: Bool = false
    @State private var heartBurstTrigger: UUID? = nil
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    @State private var cachedAssets: [PHAsset] = []
    @State private var cachedTargetSize: CGSize = CGSize(width: 1080, height: 1440)
    @State private var isLoadingBatch: Bool = false
    @State private var hasLoadedInitialBatch: Bool = false
    @State private var showLimitedBanner: Bool = true

    @State private var undoEvent: CardUndoEvent? = nil
    @State private var showCompletionOverlay: Bool = false
    @State private var completionTask: Task<Void, Never>? = nil

    private static let defaultAmbientColors: [Color] = [
        Color(red: 0.16, green: 0.18, blue: 0.34),
        Color(red: 0.09, green: 0.11, blue: 0.22),
        DesignTokens.canvasBackground
    ]

    private enum UndoAction {
        case deleted
        case skipped
    }

    private struct UndoRecord {
        let item: MediaItem
        let previousIndex: Int
        let action: UndoAction
    }

    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
    }

    private struct AlbumPickerPayload: Identifiable {
        let id = UUID()
        let assetIDs: [String]
    }

    init(
        isActiveTab: Bool,
        isSuspendedByModal: Bool = false,
        onImmersionChanged: @escaping (Bool) -> Void,
        onOpenBatchSize: @escaping () -> Void,
        onOpenTrashSummary: @escaping (String) -> Void,
        onOpenFlightMode: (() -> Void)? = nil
    ) {
        self.isActiveTab = isActiveTab
        self.isSuspendedByModal = isSuspendedByModal
        self.onImmersionChanged = onImmersionChanged
        self.onOpenBatchSize = onOpenBatchSize
        self.onOpenTrashSummary = onOpenTrashSummary
        self.onOpenFlightMode = onOpenFlightMode
    }

    private var isLivePlaybackAllowed: Bool {
        isActiveTab &&
            !isSuspendedByModal &&
            !isImmersionActive &&
            !showScopeSheet &&
            albumPickerTarget == nil &&
            scenePhase == .active &&
            detailItem == nil &&
            sharePayload == nil
    }

    private var hasActiveScopeOrSort: Bool {
        !settingsStore.photoReviewScope.isAll || settingsStore.photoSortMode != .random
    }

    private var currentItem: MediaItem? {
        guard currentIndex >= 0, currentIndex < batch.count else { return nil }
        return batch[currentIndex]
    }

    private var isBatchCompleted: Bool {
        hasLoadedInitialBatch && !batch.isEmpty && currentIndex >= batch.count
    }

    private var progressFraction: Double {
        guard !batch.isEmpty else { return 0 }
        let displayed = min(currentIndex + 1, batch.count)
        return Double(displayed) / Double(batch.count)
    }

    private var progressText: String {
        guard !batch.isEmpty else { return "0 / 0" }
        let displayed = min(currentIndex + 1, batch.count)
        return "\(displayed) / \(batch.count)"
    }

    var body: some View {
        ZStack {
            ambientBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if !isImmersionActive {
                    topBar
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if flightPackService.isFlightModeActive && !isImmersionActive {
                    flightModeStatusPill
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }

                if !flightPackService.isFlightModeActive && photoService.authorizationState == .limited && showLimitedBanner && !isImmersionActive {
                    limitedLibraryBanner
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }

                if !flightPackService.isFlightModeActive && hasActiveScopeOrSort && !isImmersionActive {
                    activeScopeChip
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }

                deckContentArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 14)

                if !isImmersionActive && settingsStore.showGestureHints && currentItem != nil {
                    Text("上滑删除 · 左右切换 · 下滑详情 · 双击收藏")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(DesignTokens.textTertiary)
                        .padding(.top, 10)
                        .padding(.bottom, 2)
                        .transition(.opacity)
                }

                // Clearance for the floating tab bar owned by RootView.
                if !isImmersionActive {
                    Color.clear
                        .frame(height: 82)
                }
            }

            if let toastMessage, !isImmersionActive {
                VStack {
                    Spacer()
                    Text(toastMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.72))
                                .overlay(
                                    Capsule()
                                        .stroke(DesignTokens.glassBorder, lineWidth: 0.8)
                                )
                        )
                        .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
                        .padding(.bottom, settingsStore.showGestureHints && currentItem != nil ? 114 : 96)
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(40)
            }

            if isImmersionActive, let item = immersionItem {
                immersionOverlay(for: item)
                    .transition(.opacity)
                    .zIndex(60)
            }
        }
        .task {
            if !hasLoadedInitialBatch && photoService.authorizationState.canReadAssets {
                if !flightPackService.isFlightModeActive && settingsStore.featureFlags.resumeProgressEnabled && !hasAttemptedSessionRestore {
                    hasAttemptedSessionRestore = true
                    if tryRestorePersistedSession() {
                        return
                    }
                }
                drawNewBatch(category: selectedCategory)
            }
        }
        .onChange(of: flightPackService.isFlightModeActive) { isActive in
            liveStopSignal = UUID()
            stopAllCaching()
            autoAdvanceTask?.cancel()
            completionTask?.cancel()
            batchLoadTask?.cancel()
            if !isActive && settingsStore.featureFlags.resumeProgressEnabled && tryRestorePersistedSession() {
                return
            }
            drawNewBatch(category: selectedCategory)
        }
        .onChange(of: flightPackService.isPacking) { packing in
            if !packing && flightPackService.isFlightModeActive {
                let hasStaleItems = batch.contains { !flightPackService.containsEntry(id: $0.id) }
                let offlineCount = flightPackService.cachedPhotoCount
                if hasStaleItems || (batch.isEmpty && offlineCount > 0) {
                    drawNewBatch(category: selectedCategory)
                }
            }
        }
        .onChange(of: isSuspendedByModal) { suspended in
            if !suspended && flightPackService.isFlightModeActive && !flightPackService.isPacking {
                let hasStaleItems = batch.contains { !flightPackService.containsEntry(id: $0.id) }
                let offlineCount = flightPackService.cachedPhotoCount
                if hasStaleItems || (batch.isEmpty && offlineCount > 0) {
                    drawNewBatch(category: selectedCategory)
                }
            }
        }
        .onChange(of: settingsStore.featureFlags.landscapeViewerEnabled) { enabled in
            if !enabled {
                OrientationManager.shared.setLandscapeAllowed(false)
            }
        }
        .onChange(of: isLivePlaybackAllowed) { allowed in
            if !allowed {
                liveStopSignal = UUID()
            }
        }
        .onChange(of: isActiveTab) { active in
            if !active {
                if isImmersionActive {
                    exitImmersion()
                }
                OrientationManager.shared.setLandscapeAllowed(false)
                autoAdvanceTask?.cancel()
                liveStopSignal = UUID()
                stopAllCaching()
            } else {
                if batch.isEmpty && !isLoadingBatch && photoService.authorizationState.canReadAssets {
                    drawNewBatch(category: selectedCategory)
                } else {
                    updateCachingWindow()
                }
            }
        }
        .onChange(of: currentIndex) { _ in
            handleActiveCardChanged()
            persistSessionIfNeeded()
        }
        .onChange(of: photoService.libraryRevision) { _ in
            handleLibraryRevisionChanged()
        }
        .onChange(of: settingsStore.photoBatchSize) { newSize in
            guard hasLoadedInitialBatch else { return }
            if currentIndex == 0 || isBatchCompleted || batch.isEmpty {
                drawNewBatch(category: selectedCategory)
            } else {
                showToast("下次抽取将按每组 \(newSize) 张")
            }
        }
        .onChange(of: settingsStore.featureFlags.excludeFavorites) { _ in
            handleFilterRuleChanged()
        }
        .onChange(of: settingsStore.featureFlags.excludeAlbumOrganized) { _ in
            handleFilterRuleChanged()
        }
        .onChange(of: settingsStore.excludedAlbumIDs) { _ in
            handleFilterRuleChanged()
        }
        .onChange(of: settingsStore.featureFlags.resumeProgressEnabled) { enabled in
            if enabled {
                persistSessionIfNeeded()
            } else {
                resumeStore.clearPhotoSession()
            }
        }
        .onChange(of: settingsStore.featureFlags.dataSaverMode) { _ in
            stopAllCaching()
            updateCachingWindow()
        }
        .onDisappear {
            OrientationManager.shared.setLandscapeAllowed(false)
            stopAllCaching()
            toastTask?.cancel()
            completionTask?.cancel()
            autoAdvanceTask?.cancel()
            batchLoadTask?.cancel()
        }
        .sheet(item: $detailItem) { item in
            PhotoDetailSheet(item: item)
                .environmentObject(photoService)
                .environmentObject(statsStore)
                .environmentObject(trashStore)
                .environmentObject(settingsStore)
                .environmentObject(flightPackService)
                .environmentObject(bookmarkStore)
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
        }
        .sheet(isPresented: $showScopeSheet) {
            ScopeFilterSheet(
                isVideo: false,
                scope: $settingsStore.photoReviewScope,
                photoSortMode: $settingsStore.photoSortMode,
                videoFilterMode: .constant(.all),
                videoSortMode: .constant(.random),
                onApply: {
                    drawNewBatch(category: selectedCategory)
                }
            )
            .environmentObject(photoService)
            .environmentObject(settingsStore)
            .environmentObject(seenStore)
            .environmentObject(flightPackService)
            .environmentObject(bookmarkStore)
        }
        .sheet(item: $albumPickerTarget) { target in
            AlbumPickerSheet(assetIDs: target.assetIDs) { albumTitle in
                showToast("已加入「\(albumTitle)」")
            }
            .environmentObject(settingsStore)
            .environmentObject(photoService)
            .environmentObject(flightPackService)
            .environmentObject(bookmarkStore)
        }
    }

    private var ambientBackdrop: some View {
        ZStack {
            DesignTokens.canvasBackground

            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height

                Circle()
                    .fill(ambientColors.indices.contains(0) ? ambientColors[0] : Self.defaultAmbientColors[0])
                    .frame(width: w * 1.15, height: w * 1.15)
                    .blur(radius: 95)
                    .opacity(0.68)
                    .offset(x: -w * 0.18, y: -h * 0.08)

                Circle()
                    .fill(ambientColors.indices.contains(1) ? ambientColors[1] : Self.defaultAmbientColors[1])
                    .frame(width: w * 1.05, height: w * 1.05)
                    .blur(radius: 105)
                    .opacity(0.55)
                    .offset(x: w * 0.25, y: h * 0.26)

                Circle()
                    .fill(ambientColors.indices.contains(2) ? ambientColors[2] : Self.defaultAmbientColors[2])
                    .frame(width: w * 0.9, height: w * 0.9)
                    .blur(radius: 90)
                    .opacity(0.42)
                    .offset(x: -w * 0.08, y: h * 0.56)
            }

            LinearGradient(
                colors: [
                    Color.black.opacity(0.18),
                    Color.black.opacity(0.32),
                    DesignTokens.canvasBackground.opacity(0.86)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .animation(.easeInOut(duration: 0.65), value: ambientColors)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                CategoryMenuButton(
                    selectedCategory: selectedCategory,
                    onSelectCategory: { category in
                        guard category != selectedCategory else { return }
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        selectedCategory = category
                        drawNewBatch(category: category)
                    },
                    onOpenBatchSize: onOpenBatchSize,
                    onOpenScopeFilter: flightPackService.isFlightModeActive ? nil : {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        showScopeSheet = true
                    },
                    onOpenFlightMode: settingsStore.featureFlags.flightModeEnabled ? onOpenFlightMode : nil
                )

                if !flightPackService.isFlightModeActive {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        showScopeSheet = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "line.3.horizontal.decrease")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(hasActiveScopeOrSort ? DesignTokens.accentBlue : DesignTokens.textPrimary)
                                .glassCircle(size: 34)

                            if hasActiveScopeOrSort {
                                Circle()
                                    .fill(DesignTokens.accentBlue)
                                    .frame(width: 7, height: 7)
                                    .offset(x: -2, y: 2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("筛选与排序")
                }
            }

            // Center progress bar + compact index.
            VStack(spacing: 4) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                            .frame(height: 3.5)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [DesignTokens.accentBlue, DesignTokens.accentIndigo],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(0, proxy.size.width * progressFraction), height: 3.5)
                            .animation(.spring(response: 0.36, dampingFraction: 0.85), value: progressFraction)
                    }
                }
                .frame(height: 4)

                Text(progressText)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(DesignTokens.textSecondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 46, maxWidth: .infinity)
            .padding(.horizontal, 2)

            HStack(spacing: 8) {
                if trashStore.count > 0 {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        onOpenTrashSummary("待确认删除")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text("\(trashStore.count)")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(DesignTokens.destructiveRed.opacity(0.84))
                                .overlay(
                                    Capsule()
                                        .stroke(Color.white.opacity(0.24), lineWidth: 0.7)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("待确认删除，共 \(trashStore.count) 项")
                }

                Button {
                    prepareShareCurrentItem()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if isPreparingShare {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(currentItem == nil ? DesignTokens.textTertiary : DesignTokens.textPrimary)
                            }
                        }
                        .glassCircle(size: 36)

                        if settingsStore.featureFlags.privacyShareEnabled && !isPreparingShare {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(DesignTokens.freedLime)
                                .background(Circle().fill(DesignTokens.canvasBackground).padding(-1))
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(currentItem == nil || isPreparingShare)
                .accessibilityLabel(settingsStore.featureFlags.privacyShareEnabled ? "无痕分享当前照片" : "分享当前照片")
            }
        }
    }

    private var flightModeStatusPill: some View {
        Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            onOpenFlightMode?()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "airplane")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(DesignTokens.accentBlue)
                Text("飞行模式")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("· 离线 \(flightPackService.cachedPhotoCount) 张")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundColor(DesignTokens.textSecondary)
                Spacer(minLength: 4)
                Text("管理")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DesignTokens.accentBlue)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(DesignTokens.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassCapsule()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("飞行模式已开启，管理离线飞行包")
    }

    private var activeScopeChip: some View {
        HStack(spacing: 6) {
            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                showScopeSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: settingsStore.photoSortMode.sfSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                    Text("\(settingsStore.photoReviewScope.displayName) · \(settingsStore.photoSortMode.displayName)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                settingsStore.photoReviewScope = .all
                settingsStore.photoSortMode = .random
                drawNewBatch(category: selectedCategory)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(DesignTokens.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除筛选条件")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassCapsule()
    }

    private var limitedLibraryBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(DesignTokens.accentBlue)
            Text("当前仅访问部分照片")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)

            Spacer(minLength: 4)

            Button {
                presentLimitedLibraryPicker()
            } label: {
                Text("管理选择")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DesignTokens.textPrimary)
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    showLimitedBanner = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DesignTokens.textTertiary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassCapsule()
    }

    @ViewBuilder
    private var deckContentArea: some View {
        if isLoadingBatch && batch.isEmpty {
            VStack(spacing: 14) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                Text("正在抽取\(selectedCategory.displayName)盲盒…")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if batch.isEmpty {
            emptyCategoryCard
        } else {
            ZStack {
                if !showCompletionOverlay {
                    CardStackView(
                        items: batch,
                        currentIndex: currentIndex,
                        batchID: batchID,
                        canUndo: !undoStack.isEmpty,
                        queuedDeleteIDs: trashStore.idSet,
                        bookmarkedIDs: bookmarkStore.bookmarkedIDs,
                        showBookmarkAction: settingsStore.featureFlags.bookmarkEnabled,
                        isLivePlaybackAllowed: isLivePlaybackAllowed,
                        liveStopSignal: liveStopSignal,
                        showICloudBadge: settingsStore.featureFlags.showICloudBadge,
                        showFileSizeBadge: settingsStore.featureFlags.showFileSizeBadge,
                        dataSaverMode: settingsStore.featureFlags.dataSaverMode,
                        showQuickAlbumArchive: settingsStore.featureFlags.quickAlbumArchiveEnabled,
                        showLiveToStillAction: settingsStore.featureFlags.liveToStillEnabled && !flightPackService.isFlightModeActive,
                        convertingLiveToStillID: convertingLiveToStillID,
                        heartBurstTrigger: heartBurstTrigger,
                        hapticsEnabled: settingsStore.hapticsEnabled,
                        undoEvent: undoEvent,
                        onImageLoaded: { id, image in
                            handleImageLoaded(id: id, image: image)
                        },
                        onDeleteCurrent: {
                            handleDeleteCurrent()
                        },
                        onSkipNext: {
                            handleSkipNext()
                        },
                        onGoPrevious: {
                            handleGoPrevious()
                        },
                        onToggleFavorite: { item in
                            toggleFavorite(item: item)
                        },
                        onToggleBookmark: { item in
                            toggleBookmark(item: item)
                        },
                        onArchiveItem: { item in
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            albumPickerTarget = AlbumPickerPayload(assetIDs: [item.id])
                        },
                        onConvertLiveToStill: { item in
                            convertLiveToStill(item: item)
                        },
                        onTapUndo: {
                            undoLastAction()
                        },
                        onOpenDetail: { item in
                            detailItem = item
                        },
                        onEnterImmersion: { item in
                            enterImmersion(for: item)
                        },
                        onLivePhotoUnavailable: { blockedByDataSaver in
                            showToast(blockedByDataSaver ? "省流量模式下跳过云端实况" : "实况视频暂时无法加载")
                        },
                        onFlightLiveUnavailable: {
                            showToast("飞行模式未离线动态")
                        }
                    )
                    .padding(.bottom, 6)
                }

                if isBatchCompleted && showCompletionOverlay {
                    batchCompletedCard
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
        }
    }

    private var batchCompletedCard: some View {
        let queuedFromThisBatch = batchDeletedIDs.intersection(trashStore.idSet).count

        return VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(DesignTokens.freedLime.opacity(0.16))
                    .frame(width: 78, height: 78)
                Circle()
                    .stroke(DesignTokens.freedLime.opacity(0.45), lineWidth: 1.2)
                    .frame(width: 78, height: 78)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundColor(DesignTokens.freedLime)
            }

            VStack(spacing: 6) {
                Text("本组完成")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("已回顾 \(selectedCategory.displayName) · 共 \(batch.count) 张")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
            }

            HStack(spacing: 12) {
                summaryMetricTile(title: "已浏览", value: "\(batchViewedIDs.count)", tint: DesignTokens.accentBlue)
                summaryMetricTile(title: "已收藏", value: "\(batchFavoritedIDs.count)", tint: DesignTokens.favoriteRed)
                summaryMetricTile(title: "待删除", value: "\(queuedFromThisBatch)", tint: DesignTokens.destructiveRed)
            }

            VStack(spacing: 12) {
                if trashStore.count > 0 {
                    Button {
                        HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)
                        onOpenTrashSummary("本组完成")
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text("查看待删并确认 (\(trashStore.count))")
                                .font(.system(size: 16, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(DesignTokens.destructiveRed)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                    drawNewBatch(category: selectedCategory)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                        Text("抽取下一组")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [DesignTokens.accentBlue, DesignTokens.accentIndigo],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)

                if !undoStack.isEmpty {
                    Button {
                        undoLastAction()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12, weight: .semibold))
                            Text("撤销上一张")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundColor(DesignTokens.textSecondary)
                        .padding(.top, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(DesignTokens.surface.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(DesignTokens.glassBorder, lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.42), radius: 24, x: 0, y: 12)
        .padding(.horizontal, 8)
    }

    private func summaryMetricTile(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Text(value)
                .font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundColor(tint)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.7)
                )
        )
    }

    private var emptyCategoryCard: some View {
        let isFlightEmpty = flightPackService.isFlightModeActive

        return VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(DesignTokens.glassFill)
                    .frame(width: 72, height: 72)
                Image(systemName: isFlightEmpty ? "airplane" : selectedCategory.sfSymbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(isFlightEmpty ? DesignTokens.accentBlue : DesignTokens.textSecondary)
            }

            VStack(spacing: 6) {
                Text(
                    isFlightEmpty
                        ? (selectedCategory == .photos ? "飞行包内暂无照片" : "飞行包内暂无\(selectedCategory.displayName)")
                        : "暂无\(selectedCategory.displayName)"
                )
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(DesignTokens.textPrimary)

                Text(
                    isFlightEmpty
                        ? "飞行模式仅展示已离线缓存的照片，点此准备或切换回全部离线照片。"
                        : "当前分类下没有找到可整理的内容，可切换分类或重新加载。"
                )
                .font(.system(size: 13.5, weight: .regular))
                .foregroundColor(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            }

            VStack(spacing: 10) {
                if isFlightEmpty {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        onOpenFlightMode?()
                    } label: {
                        Text("飞行包内暂无照片，点此准备")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(
                                Capsule()
                                    .fill(DesignTokens.accentIndigo)
                            )
                    }
                    .buttonStyle(.plain)

                    if selectedCategory != .photos {
                        Button {
                            selectedCategory = .photos
                            drawNewBatch(category: .photos)
                        } label: {
                            Text("查看全部离线照片")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(DesignTokens.accentBlue)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        drawNewBatch(category: selectedCategory)
                    } label: {
                        Text("重新加载")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 12)
                            .background(
                                Capsule()
                                    .fill(DesignTokens.accentIndigo)
                            )
                    }
                    .buttonStyle(.plain)

                    if photoService.authorizationState == .limited {
                        Button {
                            presentLimitedLibraryPicker()
                        } label: {
                            Text("管理可访问照片")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(DesignTokens.accentBlue)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(DesignTokens.surface.opacity(0.9))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(DesignTokens.glassBorder, lineWidth: 0.9)
                )
        )
        .padding(.horizontal, 8)
    }

    private func immersionOverlay(for item: MediaItem) -> some View {
        let dragFade = max(0.0, 1.0 - Double(immersionDismissOffset / 320.0))
        let dragScale = max(0.86, 1.0 - immersionDismissOffset / 1600.0)

        return ZStack {
            Color.black
                .opacity(dragFade)
                .ignoresSafeArea()

            if let displayImage = immersionImage ?? activePreviewImage {
                ZoomableImageView(
                    image: displayImage,
                    imageID: item.id,
                    onSingleTap: {
                        exitImmersion()
                    },
                    onDismissDragChanged: { offset in
                        if offset == 0 {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                immersionDismissOffset = 0
                            }
                        } else {
                            immersionDismissOffset = offset
                        }
                    },
                    onDismiss: {
                        exitImmersion()
                    }
                )
                .scaleEffect(dragScale)
                .offset(y: immersionDismissOffset)
                .ignoresSafeArea()
            } else if immersionLoadFailed {
                let blockedByDataSaver = settingsStore.featureFlags.dataSaverMode && !immersionAllowOneTimeNetwork && !flightPackService.isFlightModeActive
                VStack(spacing: 14) {
                    Image(systemName: blockedByDataSaver ? "icloud.and.arrow.down" : "icloud.slash")
                        .font(.system(size: 40, weight: .light))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text(blockedByDataSaver ? "省流量模式 · 未自动下载" : "高清图加载失败，轻点重试")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    if blockedByDataSaver {
                        Text("轻点仅下载此高清原图")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(DesignTokens.accentBlue)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    if blockedByDataSaver {
                        immersionAllowOneTimeNetwork = true
                    }
                    immersionLoadFailed = false
                    immersionRetryToken &+= 1
                }
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(1.1)
            }

            VStack {
                HStack {
                    Spacer()
                    Button {
                        exitImmersion()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .glassCircle(size: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("退出沉浸预览")
                    .padding(.trailing, 16)
                    .padding(.top, 10)
                }
                Spacer()
            }
            .opacity(dragFade)
        }
        .task(id: "\(item.id)-\(immersionRetryToken)") {
            await loadHighResolutionImmersionImage(for: item)
        }
    }

    // MARK: - Batch Management

    private func handleFilterRuleChanged() {
        guard hasLoadedInitialBatch else { return }
        if currentIndex == 0 || isBatchCompleted || batch.isEmpty {
            drawNewBatch(category: selectedCategory)
        } else {
            showToast("筛选规则已更新，下次抽取生效")
        }
    }

    private func drawNewBatch(category: MediaCategory, autoAdvance: Bool = false) {
        stopAllCaching()
        completionTask?.cancel()
        autoAdvanceTask?.cancel()
        batchLoadTask?.cancel()
        batchLoadGeneration &+= 1
        let generation = batchLoadGeneration
        isLoadingBatch = true

        if flightPackService.isFlightModeActive {
            var offlineItems = flightPackService.photoItems(in: photoService, excluding: trashStore.idSet)
            if settingsStore.featureFlags.excludeFavorites {
                offlineItems = offlineItems.filter { !$0.isFavorite }
            }
            if category != .photos {
                offlineItems = offlineItems.filter {
                    $0.category == category || (category == .livePhotos && $0.isLivePhoto)
                }
            }
            applyNewBatch(offlineItems, autoAdvance: autoAdvance)
            return
        }

        let batchSize = settingsStore.photoBatchSize
        let scope = settingsStore.photoReviewScope
        let sortMode = settingsStore.photoSortMode
        let excludeFavorites = settingsStore.featureFlags.excludeFavorites
        let excludeOrganized = settingsStore.featureFlags.excludeAlbumOrganized
        let excludedAlbumIDs = settingsStore.excludedAlbumIDs

        if !excludeOrganized && excludedAlbumIDs.isEmpty {
            let sampled = photoService.sampleBatch(
                category: category,
                size: batchSize,
                seenIDs: seenStore.seenIDs,
                prioritizeUnseen: settingsStore.prioritizeUnseen,
                excluding: trashStore.idSet,
                scope: scope,
                sortMode: sortMode,
                excludeFavorites: excludeFavorites,
                excludedAssetIDs: []
            )
            applyNewBatch(sampled, autoAdvance: autoAdvance)
            return
        }

        batchLoadTask = Task { @MainActor in
            let excludedAssetIDs = await Task.detached(priority: .userInitiated) { () -> Set<String> in
                var excluded: Set<String> = []
                if excludeOrganized {
                    excluded.formUnion(AlbumService.fetchAllOrganizedAssetIDs())
                }
                if !excludedAlbumIDs.isEmpty {
                    excluded.formUnion(AlbumService.fetchAssetIDs(inAlbumIDs: excludedAlbumIDs))
                }
                return excluded
            }.value

            guard !Task.isCancelled, batchLoadGeneration == generation else { return }

            let sampled = photoService.sampleBatch(
                category: category,
                size: batchSize,
                seenIDs: seenStore.seenIDs,
                prioritizeUnseen: settingsStore.prioritizeUnseen,
                excluding: trashStore.idSet,
                scope: scope,
                sortMode: sortMode,
                excludeFavorites: excludeFavorites,
                excludedAssetIDs: excludedAssetIDs
            )
            applyNewBatch(sampled, autoAdvance: autoAdvance)
        }
    }

    private func applyNewBatch(_ sampled: [MediaItem], autoAdvance: Bool) {
        batch = sampled
        batchID = UUID()
        currentIndex = 0
        undoStack.removeAll()
        batchViewedIDs.removeAll()
        batchFavoritedIDs.removeAll()
        batchDeletedIDs.removeAll()
        dominantColorCache.removeAll()
        activePreviewImage = nil
        ambientColors = Self.defaultAmbientColors
        undoEvent = nil
        completionTask?.cancel()
        autoAdvanceTask?.cancel()
        showCompletionOverlay = false
        hasLoadedInitialBatch = true
        isLoadingBatch = false

        if !sampled.isEmpty {
            updateCachingWindow()
            handleActiveCardChanged()
            persistSessionIfNeeded()
            if autoAdvance {
                showToast("已自动抽取下一组")
            }
        } else if !flightPackService.isFlightModeActive {
            resumeStore.clearPhotoSession()
        }
    }

    private func tryRestorePersistedSession() -> Bool {
        guard let session = resumeStore.loadPhotoSession(), !session.assetIDs.isEmpty else {
            return false
        }

        let candidateCategory = MediaCategory(rawValue: session.categoryRaw) ?? .photos
        let restoredCategory = MediaCategory.photoMenuCategories.contains(candidateCategory)
            ? candidateCategory
            : .photos
        let restoredSort = PhotoSortMode(rawValue: session.sortModeRaw) ?? .random

        let fetched = photoService.fetchMediaItems(byLocalIdentifiers: session.assetIDs)
        let fetchedByID = Dictionary(
            fetched.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let trashedIDs = trashStore.idSet

        var restoredBatch: [MediaItem] = []
        var removedBefore = 0
        for (idx, id) in session.assetIDs.enumerated() {
            if let item = fetchedByID[id], !trashedIDs.contains(id) {
                let merged = MediaItem(
                    id: item.id,
                    asset: item.asset,
                    category: restoredCategory,
                    creationDate: item.creationDate,
                    pixelWidth: item.pixelWidth,
                    pixelHeight: item.pixelHeight,
                    duration: item.duration,
                    isLivePhoto: item.isLivePhoto,
                    isVideo: item.isVideo,
                    isFavorite: item.isFavorite,
                    estimatedBytes: item.estimatedBytes
                )
                restoredBatch.append(merged)
            } else if idx < session.currentIndex {
                removedBefore += 1
            }
        }

        let adjustedIndex = max(0, session.currentIndex - removedBefore)
        guard !restoredBatch.isEmpty, adjustedIndex < restoredBatch.count else {
            resumeStore.clearPhotoSession()
            return false
        }

        selectedCategory = restoredCategory
        settingsStore.photoReviewScope = session.scope
        settingsStore.photoSortMode = restoredSort
        batch = restoredBatch
        batchID = UUID()
        currentIndex = adjustedIndex
        undoStack.removeAll()
        batchViewedIDs.removeAll()
        batchFavoritedIDs.removeAll()
        batchDeletedIDs.removeAll()
        dominantColorCache.removeAll()
        activePreviewImage = nil
        ambientColors = Self.defaultAmbientColors
        undoEvent = nil
        showCompletionOverlay = false
        hasLoadedInitialBatch = true
        isLoadingBatch = false

        updateCachingWindow()
        handleActiveCardChanged()
        persistSessionIfNeeded()
        showToast("已恢复上次进度")
        return true
    }

    private func persistSessionIfNeeded() {
        guard !flightPackService.isFlightModeActive else { return }
        guard settingsStore.featureFlags.resumeProgressEnabled else {
            resumeStore.clearPhotoSession()
            return
        }
        guard hasLoadedInitialBatch else { return }

        if !batch.isEmpty && currentIndex < batch.count {
            resumeStore.savePhotoSession(
                PersistedDeckSession(
                    categoryRaw: selectedCategory.rawValue,
                    scope: settingsStore.photoReviewScope,
                    sortModeRaw: settingsStore.photoSortMode.rawValue,
                    videoFilterRaw: nil,
                    assetIDs: batch.map(\.id),
                    currentIndex: currentIndex,
                    savedAt: Date()
                )
            )
        } else {
            resumeStore.clearPhotoSession()
        }
    }

    private func handleActiveCardChanged() {
        updateCachingWindow()
        activePreviewImage = nil

        guard let item = currentItem else {
            completionTask?.cancel()
            autoAdvanceTask?.cancel()
            if isBatchCompleted {
                if !flightPackService.isFlightModeActive {
                    resumeStore.clearPhotoSession()
                }
                if settingsStore.featureFlags.continuousReviewMode && !flightPackService.isFlightModeActive {
                    autoAdvanceTask = Task {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            if isActiveTab && isBatchCompleted && settingsStore.featureFlags.continuousReviewMode && !flightPackService.isFlightModeActive {
                                drawNewBatch(category: selectedCategory, autoAdvance: true)
                            }
                        }
                    }
                } else {
                    completionTask = Task {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            if isBatchCompleted {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                                    showCompletionOverlay = true
                                }
                            }
                        }
                    }
                }
            }
            return
        }

        completionTask?.cancel()
        autoAdvanceTask?.cancel()
        showCompletionOverlay = false

        if !batchViewedIDs.contains(item.id) {
            batchViewedIDs.insert(item.id)
            statsStore.recordViewed(bucket: item.category.statBucket)
            seenStore.markSeen(item.id)
        }

        if let cachedColors = dominantColorCache[item.id] ?? flightPackService.cachedDominantColors(for: item.id) {
            ambientColors = cachedColors
        }

        if item.estimatedBytes == 0 && !flightPackService.isFlightModeActive {
            estimateAndStoreSize(for: item)
        }
    }

    private func handleLibraryRevisionChanged() {
        guard !flightPackService.isFlightModeActive else { return }
        guard hasLoadedInitialBatch else {
            if photoService.authorizationState.canReadAssets {
                drawNewBatch(category: selectedCategory)
            }
            return
        }

        guard !batch.isEmpty else {
            if isActiveTab && photoService.authorizationState.canReadAssets {
                drawNewBatch(category: selectedCategory)
            }
            return
        }

        let currentIDs = batch.map(\.id)
        let refreshed = photoService.fetchMediaItems(byLocalIdentifiers: currentIDs)
        let refreshedByID = Dictionary(
            refreshed.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let previousActiveID = currentItem?.id
        let previousCount = batch.count

        var newBatch: [MediaItem] = []
        var removedBeforeCurrent = 0

        for (index, oldItem) in batch.enumerated() {
            if let updated = refreshedByID[oldItem.id] {
                let effectiveFavorite = favoriteInFlightIDs.contains(oldItem.id)
                    ? oldItem.isFavorite
                    : updated.isFavorite
                let merged = MediaItem(
                    id: updated.id,
                    asset: updated.asset,
                    category: oldItem.category,
                    creationDate: updated.creationDate,
                    pixelWidth: updated.pixelWidth,
                    pixelHeight: updated.pixelHeight,
                    duration: updated.duration,
                    isLivePhoto: updated.isLivePhoto,
                    isVideo: updated.isVideo,
                    isFavorite: effectiveFavorite,
                    estimatedBytes: oldItem.estimatedBytes > 0 ? oldItem.estimatedBytes : updated.estimatedBytes
                )
                newBatch.append(merged)
            } else if index < currentIndex {
                removedBeforeCurrent += 1
            }
        }

        let validIDs = Set(newBatch.map(\.id))
        undoStack.removeAll { !validIDs.contains($0.item.id) }

        if newBatch.count != previousCount {
            batch = newBatch
            let adjustedIndex = max(0, currentIndex - removedBeforeCurrent)
            currentIndex = min(adjustedIndex, newBatch.count)
            let newActiveID = currentItem?.id
            if newActiveID != previousActiveID {
                handleActiveCardChanged()
            } else {
                updateCachingWindow()
            }
        } else {
            batch = newBatch
        }

        if let activeImmersion = immersionItem, !validIDs.contains(activeImmersion.id) {
            exitImmersion()
        }
    }

    private func handleImageLoaded(id: String, image: UIImage) {
        guard id == currentItem?.id else { return }
        activePreviewImage = image

        if let cached = dominantColorCache[id] ?? flightPackService.cachedDominantColors(for: id) {
            dominantColorCache[id] = cached
            ambientColors = cached
            return
        }

        Task {
            let colors = await DominantColorExtractor.extractColors(from: image)
            await MainActor.run {
                guard !colors.isEmpty else { return }
                dominantColorCache[id] = colors
                if currentItem?.id == id {
                    ambientColors = colors
                }
            }
        }
    }

    private func estimateAndStoreSize(for item: MediaItem) {
        let itemID = item.id
        let asset = item.asset
        Task {
            let bytes = await photoService.estimateFileSize(for: asset)
            await MainActor.run {
                guard bytes > 0 else { return }
                if let idx = batch.firstIndex(where: { $0.id == itemID }) {
                    batch[idx] = batch[idx].withEstimatedBytes(bytes)
                }
                if trashStore.contains(itemID) {
                    trashStore.updateEstimatedBytes(for: itemID, bytes: bytes)
                }
            }
        }
    }

    private func updateCachingWindow() {
        guard !flightPackService.isFlightModeActive else {
            stopAllCaching()
            return
        }

        let screenSize = UIScreen.main.bounds.size
        let scale = UIScreen.main.scale
        let targetSize = CGSize(
            width: min(max(screenSize.width * scale, 640), 1600),
            height: min(max(screenSize.height * scale * 0.78, 800), 1800)
        )

        let start = max(0, currentIndex - 1)
        let end = min(batch.count, currentIndex + 6)
        let rawWindowAssets = start < end ? batch[start..<end].map(\.asset) : []
        let windowAssets: [PHAsset]
        if settingsStore.featureFlags.dataSaverMode {
            windowAssets = rawWindowAssets.filter { !photoService.isAssetInCloudOnly($0) }
        } else {
            windowAssets = rawWindowAssets
        }

        let newIDs = Set(windowAssets.map(\.localIdentifier))
        let toStop = cachedAssets.filter { !newIDs.contains($0.localIdentifier) }
        if !toStop.isEmpty {
            photoService.stopCaching(assets: toStop, targetSize: cachedTargetSize)
        }

        let oldIDs = Set(cachedAssets.map(\.localIdentifier))
        let toStart = windowAssets.filter { !oldIDs.contains($0.localIdentifier) }
        if !toStart.isEmpty {
            photoService.startCaching(assets: toStart, targetSize: targetSize)
        }

        cachedAssets = windowAssets
        cachedTargetSize = targetSize
    }

    private func stopAllCaching() {
        guard !cachedAssets.isEmpty else { return }
        photoService.stopCaching(assets: cachedAssets, targetSize: cachedTargetSize)
        cachedAssets.removeAll()
    }

    // MARK: - Actions

    private func handleDeleteCurrent() {
        guard let item = currentItem else { return }
        if trashStore.contains(item.id) {
            currentIndex += 1
            showToast("已在待删列表")
            return
        }

        let previousIndex = currentIndex

        let estimated: Int64? = item.estimatedBytes > 0 ? item.estimatedBytes : nil
        trashStore.enqueue(item: item, estimatedBytes: estimated)
        if estimated == nil {
            estimateAndStoreSize(for: item)
        }

        batchDeletedIDs.insert(item.id)
        undoStack.append(UndoRecord(item: item, previousIndex: previousIndex, action: .deleted))

        currentIndex += 1
        showToast("已加入待删")
    }

    private func handleSkipNext() {
        guard let item = currentItem else { return }
        let previousIndex = currentIndex
        undoStack.append(UndoRecord(item: item, previousIndex: previousIndex, action: .skipped))
        currentIndex += 1
    }

    private func handleGoPrevious() {
        guard currentIndex > 0 else { return }
        let targetIndex = currentIndex - 1
        if batch.indices.contains(targetIndex) {
            let targetID = batch[targetIndex].id
            undoStack.removeAll { $0.item.id == targetID }
        }
        currentIndex = targetIndex
    }

    private func undoLastAction() {
        guard let record = undoStack.popLast() else { return }
        guard let targetIndex = batch.firstIndex(where: { $0.id == record.item.id }) else {
            return
        }

        if record.action == .deleted {
            trashStore.remove(id: record.item.id)
            batchDeletedIDs.remove(record.item.id)
            showToast("已撤销删除")
        } else {
            showToast("已回到上一张")
        }

        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        completionTask?.cancel()
        autoAdvanceTask?.cancel()
        showCompletionOverlay = false
        let direction: CardUndoDirection = record.action == .deleted ? .fromTop : .fromLeft
        currentIndex = targetIndex
        undoEvent = CardUndoEvent(id: UUID(), direction: direction)
    }

    private func convertLiveToStill(item: MediaItem) {
        guard !flightPackService.isFlightModeActive, convertingLiveToStillID == nil, item.isLivePhoto else { return }
        convertingLiveToStillID = item.id
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        showToast("正在安全转为静态…")

        Task { @MainActor in
            defer {
                convertingLiveToStillID = nil
            }
            do {
                let result = try await LiveToStillService.convertToStill(item: item)
                let savedBytes: Int64? = result.estimatedSavedBytes > 0 ? result.estimatedSavedBytes : nil
                trashStore.enqueue(item: item, estimatedBytes: savedBytes)
                batchDeletedIDs.insert(item.id)
                HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
                showToast("已生成静态副本，原实况图已入待删")
            } catch {
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
                showToast("转换失败，请稍后重试")
            }
        }
    }

    private func toggleFavorite(item: MediaItem) {
        guard !favoriteInFlightIDs.contains(item.id),
              let idx = batch.firstIndex(where: { $0.id == item.id }) else { return }
        let newFavorite = !batch[idx].isFavorite
        let oldItem = batch[idx]
        favoriteInFlightIDs.insert(item.id)
        batch[idx] = oldItem.withFavorite(newFavorite)

        if newFavorite {
            batchFavoritedIDs.insert(item.id)
            heartBurstTrigger = UUID()
            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
        } else {
            batchFavoritedIDs.remove(item.id)
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
        }

        let asset = oldItem.asset
        let requestBatchID = batchID
        Task { @MainActor in
            defer {
                favoriteInFlightIDs.remove(item.id)
            }
            do {
                try await photoService.setFavorite(newFavorite, for: asset)
            } catch {
                guard batchID == requestBatchID else { return }
                if let currentIdx = batch.firstIndex(where: { $0.id == item.id }) {
                    batch[currentIdx] = batch[currentIdx].withFavorite(oldItem.isFavorite)
                }
                if oldItem.isFavorite {
                    batchFavoritedIDs.insert(item.id)
                } else {
                    batchFavoritedIDs.remove(item.id)
                }
                HapticService.notification(.error, enabled: settingsStore.hapticsEnabled)
                showToast("收藏状态更新失败")
            }
        }
    }

    private func toggleBookmark(item: MediaItem) {
        let wasBookmarked = bookmarkStore.contains(item.id)
        bookmarkStore.toggle(item.id)
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        showToast(wasBookmarked ? "已取消待定" : "已加入待定清单")
    }

    private func prepareShareCurrentItem() {
        guard let item = currentItem, !isPreparingShare else { return }
        isPreparingShare = true
        let privacyStrip = settingsStore.featureFlags.privacyShareEnabled
        HapticService.selection(enabled: settingsStore.hapticsEnabled)

        Task {
            if flightPackService.isFlightModeActive || flightPackService.containsEntry(id: item.id),
               let localImage = await flightPackService.loadLocalImage(for: item.id) {
                await MainActor.run {
                    isPreparingShare = false
                    sharePayload = SharePayload(items: [localImage])
                    if privacyStrip {
                        showToast("已无痕导出（无定位/EXIF）")
                    }
                }
                return
            }

            let items = await photoService.requestShareItems(for: item.asset, privacyStrip: privacyStrip)
            await MainActor.run {
                isPreparingShare = false
                if items.isEmpty {
                    showToast("暂时无法导出该照片")
                } else {
                    sharePayload = SharePayload(items: items)
                    if privacyStrip {
                        showToast("已移除定位与 EXIF 信息")
                    }
                }
            }
        }
    }

    private func enterImmersion(for item: MediaItem) {
        liveStopSignal = UUID()
        immersionItem = item
        immersionImage = activePreviewImage
        immersionDismissOffset = 0
        immersionLoadFailed = false
        immersionAllowOneTimeNetwork = false
        immersionRetryToken = 0
        if settingsStore.featureFlags.landscapeViewerEnabled {
            OrientationManager.shared.setLandscapeAllowed(true)
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) {
            isImmersionActive = true
        }
        onImmersionChanged(true)
    }

    private func exitImmersion() {
        OrientationManager.shared.setLandscapeAllowed(false)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            isImmersionActive = false
            immersionDismissOffset = 0
        }
        onImmersionChanged(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            if !isImmersionActive {
                immersionItem = nil
                immersionImage = nil
                immersionLoadFailed = false
                immersionAllowOneTimeNetwork = false
            }
        }
    }

    private func loadHighResolutionImmersionImage(for item: MediaItem) async {
        if flightPackService.isFlightModeActive || flightPackService.containsEntry(id: item.id),
           let localImage = await flightPackService.loadLocalImage(for: item.id) {
            guard !Task.isCancelled, immersionItem?.id == item.id else { return }
            immersionImage = localImage
            immersionLoadFailed = false
            return
        }

        let screen = UIScreen.main.bounds.size
        let scale = UIScreen.main.scale
        let target = CGSize(
            width: min(max(screen.width * scale * 2.0, 1600), 2800),
            height: min(max(screen.height * scale * 2.0, 1600), 2800)
        )
        let allowNetwork = !flightPackService.isFlightModeActive && (!settingsStore.featureFlags.dataSaverMode || immersionAllowOneTimeNetwork)
        let highRes = await photoService.requestImage(
            for: item.asset,
            targetSize: target,
            contentMode: .aspectFit,
            allowNetwork: allowNetwork
        )
        guard !Task.isCancelled, immersionItem?.id == item.id else { return }
        if let highRes {
            if allowNetwork {
                photoService.markAssetLocallyAvailable(item.id)
            }
            immersionImage = highRes
            immersionLoadFailed = false
        } else if immersionImage == nil && activePreviewImage == nil {
            immersionLoadFailed = true
        }
    }

    private func presentLimitedLibraryPicker() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeWindows = scenes
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
        let allWindows = scenes.flatMap(\.windows)
        let targetWindow = activeWindows.first(where: \.isKeyWindow)
            ?? activeWindows.first(where: { $0.rootViewController != nil })
            ?? allWindows.first(where: \.isKeyWindow)
            ?? allWindows.first(where: { $0.rootViewController != nil })
        guard var topController = targetWindow?.rootViewController else {
            return
        }
        while let presented = topController.presentedViewController {
            topController = presented
        }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: topController)
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_550_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) {
                    toastMessage = nil
                }
            }
        }
    }
}
