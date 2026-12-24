import Photos
import PhotosUI
import SwiftUI
import UIKit

struct PhotosDeckView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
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

    @StateObject private var imageCache = PhotoDeckImageCache()

    @State private var selectedCategory: MediaCategory = .photos
    @State private var batch: [MediaItem] = []
    @State private var batchID: UUID = UUID()
    @State private var currentIndex: Int = 0
    @State private var undoStack: [UndoRecord] = []
    @State private var batchViewedIDs: Set<String> = []
    @State private var favoriteInFlightIDs: Set<String> = []
    @State private var lastStageSize: CGSize = .zero

    @State private var isZenMode: Bool = false
    @State private var isZoomOverlayActive: Bool = false
    @State private var zoomItem: MediaItem? = nil
    @State private var zoomImage: UIImage? = nil
    @State private var zoomDismissOffset: CGFloat = 0
    @State private var zoomLoadFailed: Bool = false
    @State private var zoomRetryToken: Int = 0
    @State private var zoomAllowOneTimeNetwork: Bool = false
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

    @State private var isLoadingBatch: Bool = false
    @State private var hasLoadedInitialBatch: Bool = false
    @State private var undoEvent: CardUndoEvent? = nil
    @State private var showCompletionOverlay: Bool = false
    @State private var completionTask: Task<Void, Never>? = nil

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

    private var currentItem: MediaItem? {
        guard batch.indices.contains(currentIndex) else { return nil }
        return batch[currentIndex]
    }

    private var isBatchCompleted: Bool {
        hasLoadedInitialBatch && !batch.isEmpty && currentIndex >= batch.count
    }

    private var isLivePlaybackAllowed: Bool {
        isActiveTab &&
            !isSuspendedByModal &&
            !isZoomOverlayActive &&
            !showScopeSheet &&
            albumPickerTarget == nil &&
            scenePhase == .active &&
            detailItem == nil &&
            sharePayload == nil
    }

    private var progressFraction: Double {
        guard !batch.isEmpty else { return 0 }
        let displayed = min(currentIndex + 1, batch.count)
        return max(0, min(1, Double(displayed) / Double(batch.count)))
    }

    private var progressText: String {
        guard !batch.isEmpty else { return "0 / 0" }
        let displayed = min(currentIndex + 1, batch.count)
        return "\(displayed) / \(batch.count)"
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            // Full-bleed edge-to-edge photo stage covering the entire physical screen.
            GeometryReader { fullProxy in
                let fullSize = fullProxy.size
                deckStage(stageSize: fullSize)
                    .frame(width: fullSize.width, height: fullSize.height)
                    .onAppear {
                        if lastStageSize != fullSize {
                            lastStageSize = fullSize
                            refreshCacheWindow(stageSize: fullSize)
                        }
                    }
                    .onChange(of: fullSize) { newSize in
                        lastStageSize = newSize
                        refreshCacheWindow(stageSize: newSize)
                    }
            }
            .ignoresSafeArea()

            // Minimal top safe-area chrome (hidden completely in Zen Mode & Zoom overlay).
            if !isZenMode && !isZoomOverlayActive {
                VStack(spacing: 0) {
                    topChrome
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
                .zIndex(20)
            }

            if let toastMessage, !isZoomOverlayActive {
                VStack {
                    Spacer()
                    Text(toastMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.76))
                                .overlay(
                                    Capsule()
                                        .stroke(DesignTokens.glassBorder, lineWidth: 0.8)
                                )
                        )
                        .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
                        .padding(.bottom, isZenMode ? 36 : 92)
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(40)
            }

            if isZoomOverlayActive, let item = zoomItem {
                zoomOverlay(for: item)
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
            autoAdvanceTask?.cancel()
            completionTask?.cancel()
            batchLoadTask?.cancel()
            imageCache.clearAll()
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
                if isZoomOverlayActive {
                    exitZoomOverlay()
                }
                if isZenMode {
                    isZenMode = false
                    onImmersionChanged(false)
                }
                OrientationManager.shared.setLandscapeAllowed(false)
                autoAdvanceTask?.cancel()
                liveStopSignal = UUID()
                imageCache.clearAll()
            } else {
                if batch.isEmpty && !isLoadingBatch && photoService.authorizationState.canReadAssets {
                    drawNewBatch(category: selectedCategory)
                } else {
                    refreshCacheWindow()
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
            imageCache.clearAll()
            refreshCacheWindow()
        }
        .onDisappear {
            OrientationManager.shared.setLandscapeAllowed(false)
            imageCache.clearAll()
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

    private var topChrome: some View {
        VStack(spacing: 8) {
            // Whisper-thin 2pt translucent progress hairline.
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(height: 2)

                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: max(0, proxy.size.width * progressFraction), height: 2)
                        .animation(.easeOut(duration: 0.24), value: progressFraction)
                }
            }
            .frame(height: 2)
            .padding(.horizontal, 14)
            .padding(.top, 2)

            HStack(spacing: 8) {
                CategoryMenuButton(
                    selectedCategory: selectedCategory,
                    progressText: batch.isEmpty ? nil : progressText,
                    isFlightModeActive: flightPackService.isFlightModeActive,
                    canUndo: !undoStack.isEmpty,
                    hasCurrentItem: currentItem != nil,
                    isBookmarked: currentItem.map { bookmarkStore.contains($0.id) } ?? false,
                    showBookmarkAction: settingsStore.featureFlags.bookmarkEnabled,
                    showQuickAlbumArchive: settingsStore.featureFlags.quickAlbumArchiveEnabled,
                    canConvertLiveToStill: (currentItem?.isLivePhoto ?? false)
                        && settingsStore.featureFlags.liveToStillEnabled
                        && !flightPackService.isFlightModeActive
                        && !(currentItem.map { trashStore.contains($0.id) } ?? false),
                    isConvertingLiveToStill: currentItem.map { convertingLiveToStillID == $0.id } ?? false,
                    privacyShareEnabled: settingsStore.featureFlags.privacyShareEnabled,
                    showManageLimitedLibrary: !flightPackService.isFlightModeActive && photoService.authorizationState == .limited,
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
                    onOpenFlightMode: settingsStore.featureFlags.flightModeEnabled ? onOpenFlightMode : nil,
                    onUndo: { undoLastAction() },
                    onShare: { prepareShareCurrentItem() },
                    onArchiveAlbum: {
                        guard let item = currentItem else { return }
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        albumPickerTarget = AlbumPickerPayload(assetIDs: [item.id])
                    },
                    onToggleBookmark: {
                        guard let item = currentItem else { return }
                        toggleBookmark(item: item)
                    },
                    onConvertLiveToStill: {
                        guard let item = currentItem else { return }
                        convertLiveToStill(item: item)
                    },
                    onZoomCurrent: {
                        guard let item = currentItem else { return }
                        enterZoomOverlay(for: item)
                    },
                    onOpenDetail: {
                        guard let item = currentItem else { return }
                        detailItem = item
                    },
                    onManageLimitedLibrary: {
                        presentLimitedLibraryPicker()
                    }
                )

                Spacer(minLength: 4)

                // Whisper-small indicator only when swiped back onto an already queued item.
                if let item = currentItem, trashStore.contains(item.id) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(DesignTokens.destructiveRed.opacity(0.9)))
                        .accessibilityLabel("此照片已在待删列表")
                }

                Spacer(minLength: 4)

                if trashStore.count > 0 {
                    Button {
                        HapticService.selection(enabled: settingsStore.hapticsEnabled)
                        onOpenTrashSummary("待确认删除")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("\(trashStore.count)")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(DesignTokens.destructiveRed.opacity(0.86))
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
            }
            .padding(.horizontal, 14)
        }
    }

    @ViewBuilder
    private func deckStage(stageSize: CGSize) -> some View {
        if isLoadingBatch && batch.isEmpty {
            VStack(spacing: 14) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                Text("正在抽取\(selectedCategory.displayName)…")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if batch.isEmpty {
            emptyCategoryCard
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack {
                if !showCompletionOverlay {
                    CardStackView(
                        imageCache: imageCache,
                        items: batch,
                        currentIndex: currentIndex,
                        batchID: batchID,
                        stageSize: stageSize,
                        displayScale: displayScale,
                        isLivePlaybackAllowed: isLivePlaybackAllowed,
                        liveStopSignal: liveStopSignal,
                        heartBurstTrigger: heartBurstTrigger,
                        hapticsEnabled: settingsStore.hapticsEnabled,
                        undoEvent: undoEvent,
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
                        onOpenDetail: { item in
                            detailItem = item
                        },
                        onToggleZenMode: {
                            toggleZenMode()
                        },
                        onEnterZoom: { item in
                            enterZoomOverlay(for: item)
                        },
                        onRetryItem: { item, overrideDataSaver in
                            imageCache.retry(
                                item: item,
                                overrideDataSaver: overrideDataSaver,
                                stageSize: stageSize,
                                displayScale: displayScale,
                                photoService: photoService,
                                flightPackService: flightPackService,
                                dataSaverMode: settingsStore.featureFlags.dataSaverMode
                            )
                        },
                        onLivePhotoUnavailable: { blockedByDataSaver in
                            showToast(blockedByDataSaver ? "省流量模式下跳过云端实况" : "实况视频暂时无法加载")
                        },
                        onFlightLiveUnavailable: {
                            showToast("飞行模式未离线动态")
                        }
                    )
                }

                if isBatchCompleted && showCompletionOverlay {
                    batchCompletedCard
                        .padding(.horizontal, 28)
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .frame(width: stageSize.width, height: stageSize.height)
        }
    }

    private var batchCompletedCard: some View {
        let hasTrash = trashStore.count > 0

        return VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundColor(DesignTokens.freedLime)

                Text("本组完成")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)

                Text("\(selectedCategory.displayName) · 共 \(batch.count) 张")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
            }

            VStack(spacing: 12) {
                Button {
                    HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)
                    onOpenTrashSummary("本组完成")
                } label: {
                    Text(hasTrash ? "查看待删并确认 (\(trashStore.count))" : "查看待删并确认")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white.opacity(hasTrash ? 1.0 : 0.45))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(hasTrash ? DesignTokens.destructiveRed : Color.white.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!hasTrash)

                Button {
                    HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                    drawNewBatch(category: selectedCategory)
                } label: {
                    Text("抽取下一组")
                        .font(.system(size: 16, weight: .bold))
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
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(DesignTokens.surface.opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(DesignTokens.glassBorder, lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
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
                            .background(Capsule().fill(DesignTokens.accentIndigo))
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
                            .background(Capsule().fill(DesignTokens.accentIndigo))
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
                .fill(DesignTokens.surface.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(DesignTokens.glassBorder, lineWidth: 0.9)
                )
        )
    }

    private func zoomOverlay(for item: MediaItem) -> some View {
        let dragFade = max(0.0, 1.0 - Double(zoomDismissOffset / 320.0))
        let dragScale = max(0.86, 1.0 - zoomDismissOffset / 1600.0)

        return ZStack {
            Color.black
                .opacity(dragFade)
                .ignoresSafeArea()

            if let displayImage = zoomImage ?? imageCache.image(for: item.id) {
                ZoomableImageView(
                    image: displayImage,
                    imageID: item.id,
                    onSingleTap: {
                        exitZoomOverlay()
                    },
                    onDismissDragChanged: { offset in
                        if offset == 0 {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                zoomDismissOffset = 0
                            }
                        } else {
                            zoomDismissOffset = offset
                        }
                    },
                    onDismiss: {
                        exitZoomOverlay()
                    }
                )
                .scaleEffect(dragScale)
                .offset(y: zoomDismissOffset)
                .ignoresSafeArea()
            } else if zoomLoadFailed {
                let blockedByDataSaver = settingsStore.featureFlags.dataSaverMode && !zoomAllowOneTimeNetwork && !flightPackService.isFlightModeActive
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
                        zoomAllowOneTimeNetwork = true
                    }
                    zoomLoadFailed = false
                    zoomRetryToken &+= 1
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
                        exitZoomOverlay()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .glassCircle(size: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("退出放大预览")
                    .padding(.trailing, 16)
                    .padding(.top, 10)
                }
                Spacer()
            }
            .opacity(dragFade)
        }
        .task(id: "\(item.id)-\(zoomRetryToken)") {
            await loadHighResolutionZoomImage(for: item)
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
        imageCache.clearAll()
        batch = sampled
        batchID = UUID()
        currentIndex = 0
        undoStack.removeAll()
        batchViewedIDs.removeAll()
        undoEvent = nil
        completionTask?.cancel()
        autoAdvanceTask?.cancel()
        showCompletionOverlay = false
        hasLoadedInitialBatch = true
        isLoadingBatch = false

        if !sampled.isEmpty {
            refreshCacheWindow()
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

        imageCache.clearAll()
        selectedCategory = restoredCategory
        settingsStore.photoReviewScope = session.scope
        settingsStore.photoSortMode = restoredSort
        batch = restoredBatch
        batchID = UUID()
        currentIndex = adjustedIndex
        undoStack.removeAll()
        batchViewedIDs.removeAll()
        undoEvent = nil
        showCompletionOverlay = false
        hasLoadedInitialBatch = true
        isLoadingBatch = false

        refreshCacheWindow()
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

    private func refreshCacheWindow(stageSize: CGSize? = nil) {
        let size = stageSize ?? lastStageSize
        guard !batch.isEmpty, isActiveTab else { return }
        imageCache.updateWindow(
            items: batch,
            currentIndex: currentIndex,
            stageSize: size,
            displayScale: displayScale,
            photoService: photoService,
            flightPackService: flightPackService,
            dataSaverMode: settingsStore.featureFlags.dataSaverMode
        )
    }

    private func handleActiveCardChanged() {
        refreshCacheWindow()

        guard let item = currentItem else {
            completionTask?.cancel()
            autoAdvanceTask?.cancel()
            if isBatchCompleted {
                if !flightPackService.isFlightModeActive {
                    resumeStore.clearPhotoSession()
                }
                if settingsStore.featureFlags.continuousReviewMode && !flightPackService.isFlightModeActive {
                    autoAdvanceTask = Task {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            if isActiveTab && isBatchCompleted && settingsStore.featureFlags.continuousReviewMode && !flightPackService.isFlightModeActive {
                                drawNewBatch(category: selectedCategory, autoAdvance: true)
                            }
                        }
                    }
                } else {
                    completionTask = Task {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            if isBatchCompleted {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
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
                refreshCacheWindow()
            }
        } else {
            batch = newBatch
        }

        if let activeZoom = zoomItem, !validIDs.contains(activeZoom.id) {
            exitZoomOverlay()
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

    // MARK: - Actions

    private func toggleZenMode() {
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        withAnimation(.easeInOut(duration: 0.22)) {
            isZenMode.toggle()
        }
        onImmersionChanged(isZenMode)
    }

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

        undoStack.append(UndoRecord(item: item, previousIndex: previousIndex, action: .deleted))
        currentIndex += 1
        showToast("已加入待删")
    }

    private func handleSkipNext() {
        guard let item = currentItem else { return }
        undoStack.append(UndoRecord(item: item, previousIndex: currentIndex, action: .skipped))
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
        guard let record = undoStack.popLast(),
              let targetIndex = batch.firstIndex(where: { $0.id == record.item.id }) else {
            return
        }

        if record.action == .deleted {
            trashStore.remove(id: record.item.id)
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
            heartBurstTrigger = UUID()
            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
        } else {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            showToast("已取消收藏")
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

    private func enterZoomOverlay(for item: MediaItem) {
        liveStopSignal = UUID()
        zoomItem = item
        zoomImage = imageCache.image(for: item.id)
        zoomDismissOffset = 0
        zoomLoadFailed = false
        zoomAllowOneTimeNetwork = false
        zoomRetryToken = 0
        if settingsStore.featureFlags.landscapeViewerEnabled {
            OrientationManager.shared.setLandscapeAllowed(true)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            isZoomOverlayActive = true
        }
        onImmersionChanged(true)
    }

    private func exitZoomOverlay() {
        OrientationManager.shared.setLandscapeAllowed(false)
        withAnimation(.easeInOut(duration: 0.2)) {
            isZoomOverlayActive = false
            zoomDismissOffset = 0
        }
        onImmersionChanged(isZenMode)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            if !isZoomOverlayActive {
                zoomItem = nil
                zoomImage = nil
                zoomLoadFailed = false
                zoomAllowOneTimeNetwork = false
            }
        }
    }

    private func loadHighResolutionZoomImage(for item: MediaItem) async {
        if flightPackService.isFlightModeActive || flightPackService.containsEntry(id: item.id),
           let localImage = await flightPackService.loadLocalImage(for: item.id) {
            guard !Task.isCancelled, zoomItem?.id == item.id else { return }
            zoomImage = localImage
            zoomLoadFailed = false
            return
        }

        let safeScale = (displayScale.isFinite && displayScale > 0) ? displayScale : 3.0
        let safeW = (lastStageSize.width.isFinite && lastStageSize.width > 0) ? lastStageSize.width : 390
        let safeH = (lastStageSize.height.isFinite && lastStageSize.height > 0) ? lastStageSize.height : 844
        let target = CGSize(
            width: min(max(safeW * safeScale * 2.0, 1600), 2800),
            height: min(max(safeH * safeScale * 2.0, 1600), 2800)
        )
        let allowNetwork = !flightPackService.isFlightModeActive && (!settingsStore.featureFlags.dataSaverMode || zoomAllowOneTimeNetwork)
        let highRes = await photoService.requestImage(
            for: item.asset,
            targetSize: target,
            contentMode: .aspectFit,
            allowNetwork: allowNetwork
        )
        guard !Task.isCancelled, zoomItem?.id == item.id else { return }
        if let highRes {
            if allowNetwork {
                photoService.markAssetLocallyAvailable(item.id)
            }
            zoomImage = highRes
            zoomLoadFailed = false
        } else if zoomImage == nil && imageCache.image(for: item.id) == nil {
            zoomLoadFailed = true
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
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_450_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.20)) {
                    toastMessage = nil
                }
            }
        }
    }
}
