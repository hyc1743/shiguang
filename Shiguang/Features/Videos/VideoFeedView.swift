import AVFoundation
import Photos
import SwiftUI
import UIKit

struct VideoFeedView: View {
    let isActiveTab: Bool
    let isSuspendedByModal: Bool
    let onOpenBatchSize: () -> Void
    let onOpenTrashSummary: (String) -> Void
    let onOpenFlightMode: (() -> Void)?

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @EnvironmentObject private var resumeStore: ResumeSessionStore
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var bookmarkStore: BookmarkStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    @StateObject private var playback = VideoPlaybackController()

    @State private var items: [MediaItem] = []
    @State private var currentIndex: Int = 0
    @State private var batchID: UUID = UUID()
    @State private var hasLoadedBatch: Bool = false
    @State private var isPreparingBatch: Bool = false
    @State private var batchStartedWithItems: Bool = false
    @State private var didAttemptResumeRestore: Bool = false
    @State private var dragOffsetY: CGFloat = 0
    @State private var isTransitioningPage: Bool = false
    @State private var isDeletingTransition: Bool = false
    @State private var transitionTask: Task<Void, Never>? = nil
    @State private var deleteTask: Task<Void, Never>? = nil
    @State private var shareTask: Task<Void, Never>? = nil
    @State private var batchLoadTask: Task<Void, Never>? = nil
    @State private var autoAdvanceTask: Task<Void, Never>? = nil
    @State private var badgeTask: Task<Void, Never>? = nil

    @State private var thumbnails: [String: UIImage] = [:]
    @State private var resolvedLocations: [String: ResolvedLocation] = [:]
    @State private var locationLookupInFlight: Set<String> = []
    @State private var cloudOnlyMap: [String: Bool] = [:]
    @State private var forceAllowNetworkIDs: Set<String> = []

    @State private var viewedIDsInBatch: Set<String> = []
    @State private var favoritedIDsInBatch: Set<String> = []
    @State private var deletedIDsInBatch: Set<String> = []
    @State private var undoStack: [UndoEntry] = []

    @State private var heartBurstID: UUID? = nil
    @State private var showTransientPlayIndicator: Bool = false
    @State private var playIndicatorIcon: String = "pause.fill"
    @State private var playIndicatorTask: Task<Void, Never>? = nil

    @State private var isExportingShare: Bool = false
    @State private var sharePayload: SharePayload? = nil
    @State private var detailItem: MediaItem? = nil
    @State private var showScopeFilterSheet: Bool = false
    @State private var albumPickerTarget: AlbumPickerTarget? = nil
    @State private var isLandscapeFullscreen: Bool = false
    @State private var showLandscapeControls: Bool = true

    @State private var favoriteInFlightIDs: Set<String> = []
    @State private var isScrubDragging: Bool = false
    @State private var scrubPreviewProgress: Double = 0
    @State private var didInitializeMute: Bool = false
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    // Bottom clearance above safe area so scrub bar sits right above FloatingTabBar (~72pt total height).
    private let tabBarClearance: CGFloat = 82

    init(
        isActiveTab: Bool,
        isSuspendedByModal: Bool = false,
        onOpenBatchSize: @escaping () -> Void,
        onOpenTrashSummary: @escaping (String) -> Void,
        onOpenFlightMode: (() -> Void)? = nil
    ) {
        self.isActiveTab = isActiveTab
        self.isSuspendedByModal = isSuspendedByModal
        self.onOpenBatchSize = onOpenBatchSize
        self.onOpenTrashSummary = onOpenTrashSummary
        self.onOpenFlightMode = onOpenFlightMode
    }

    private var currentItem: MediaItem? {
        guard currentIndex >= 0, currentIndex < items.count else { return nil }
        return items[currentIndex]
    }

    private var isShowingCompletion: Bool {
        hasLoadedBatch && batchStartedWithItems && currentIndex >= items.count
    }

    private var isShowingEmptyLibrary: Bool {
        hasLoadedBatch && items.isEmpty && !batchStartedWithItems
    }

    private var hasActiveFilter: Bool {
        settingsStore.videoReviewScope != .all
            || settingsStore.videoFilterMode != .all
            || settingsStore.videoSortMode != .random
    }

    private var hasActiveExclusions: Bool {
        settingsStore.featureFlags.excludeFavorites
            || settingsStore.featureFlags.excludeAlbumOrganized
            || !settingsStore.excludedAlbumIDs.isEmpty
    }

    private var shouldPlayActiveVideo: Bool {
        isActiveTab
            && !isSuspendedByModal
            && scenePhase == .active
            && detailItem == nil
            && sharePayload == nil
            && !showScopeFilterSheet
            && albumPickerTarget == nil
            && currentItem != nil
    }

    private func allowNetwork(for item: MediaItem) -> Bool {
        if flightPackService.isFlightModeActive {
            return false
        }
        return !settingsStore.featureFlags.dataSaverMode || forceAllowNetworkIDs.contains(item.id)
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            if isShowingEmptyLibrary {
                emptyLibraryView
                chromeOverlay
            } else if hasLoadedBatch {
                feedStage
                chromeOverlay
            } else {
                loadingBatchView
            }

            // Transient toast pill near top center.
            if let toastMessage {
                VStack {
                    Text(toastMessage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(DesignTokens.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassCapsule()
                        .padding(.top, 64)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            if !didInitializeMute {
                playback.setMuted(settingsStore.videoStartsMuted)
                didInitializeMute = true
            }
            if isActiveTab && !isSuspendedByModal {
                if !hasLoadedBatch {
                    bootstrapInitialFeed()
                } else {
                    syncPlaybackAllowance()
                    activateCurrentIndexIfNeeded()
                }
            } else {
                playback.setCanAutoPlay(false)
            }
        }
        .onDisappear {
            exitLandscapeFullscreenIfNeeded()
            cancelPendingTasks()
            playIndicatorTask?.cancel()
            toastTask?.cancel()
            persistSessionIfNeeded()
            resumeStore.flushPendingPersistence()
            resetInteractionAndTransitionState(cancelScrub: true)
            isExportingShare = false
            playback.stopAndRelease()
        }
        .onChange(of: isActiveTab) { active in
            if active {
                AudioSessionService.configureAmbient()
                if !hasLoadedBatch {
                    bootstrapInitialFeed()
                } else {
                    syncPlaybackAllowance()
                    if !isSuspendedByModal {
                        activateCurrentIndexIfNeeded()
                    }
                }
            } else {
                exitLandscapeFullscreenIfNeeded()
                autoAdvanceTask?.cancel()
                autoAdvanceTask = nil
                resetInteractionState(cancelScrub: true)
                persistSessionIfNeeded()
                playback.setCanAutoPlay(false)
                playback.pauseForTransition()
            }
        }
        .onChange(of: isSuspendedByModal) { suspended in
            if suspended {
                exitLandscapeFullscreenIfNeeded()
                autoAdvanceTask?.cancel()
                autoAdvanceTask = nil
                resetInteractionState(cancelScrub: true)
                playback.setCanAutoPlay(false)
                playback.pauseForTransition()
            } else {
                syncPlaybackAllowance()
                if isActiveTab && hasLoadedBatch {
                    if flightPackService.isFlightModeActive {
                        let validIDs = Set(flightPackService.videoItems(in: photoService, excluding: trashStore.idSet).map(\.id))
                        if (items.isEmpty && !validIDs.isEmpty) || items.contains(where: { !validIDs.contains($0.id) }) {
                            loadNewBatch(clearSavedSession: false)
                            return
                        }
                    }
                    activateCurrentIndexIfNeeded()
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                exitLandscapeFullscreenIfNeeded()
                autoAdvanceTask?.cancel()
                autoAdvanceTask = nil
                resetInteractionState(cancelScrub: true)
                persistSessionIfNeeded()
                resumeStore.flushPendingPersistence()
            }
            syncPlaybackAllowance()
        }
        .onChange(of: settingsStore.featureFlags.landscapeViewerEnabled) { enabled in
            if !enabled {
                exitLandscapeFullscreenIfNeeded()
            }
        }
        .onChange(of: playback.isReadyToPlay) { ready in
            guard ready,
                  let activeID = playback.activeAssetID,
                  !flightPackService.isFlightModeActive,
                  let activeItem = items.first(where: { $0.id == activeID }),
                  allowNetwork(for: activeItem) else { return }
            photoService.markAssetLocallyAvailable(activeID)
            if cloudOnlyMap[activeID] == true {
                cloudOnlyMap[activeID] = false
            }
        }
        .onChange(of: detailItem != nil) { isPresented in
            if isPresented {
                resetInteractionState(cancelScrub: true)
            }
            syncPlaybackAllowance()
        }
        .onChange(of: sharePayload != nil) { isPresented in
            if isPresented {
                resetInteractionState(cancelScrub: true)
            }
            syncPlaybackAllowance()
        }
        .onChange(of: showScopeFilterSheet) { isPresented in
            if isPresented {
                resetInteractionState(cancelScrub: true)
            }
            syncPlaybackAllowance()
        }
        .onChange(of: albumPickerTarget != nil) { isPresented in
            if isPresented {
                resetInteractionState(cancelScrub: true)
            }
            syncPlaybackAllowance()
        }
        .onChange(of: settingsStore.featureFlags.resumeProgressEnabled) { enabled in
            if !enabled {
                resumeStore.clearVideoSession()
            } else {
                persistSessionIfNeeded()
            }
        }
        .onChange(of: trashStore.idSet) { trashIDs in
            let pruned = deletedIDsInBatch.intersection(trashIDs)
            if pruned != deletedIDsInBatch {
                deletedIDsInBatch = pruned
            }
        }
        .onChange(of: settingsStore.videoStartsMuted) { muted in
            playback.setMuted(muted)
        }
        .onChange(of: settingsStore.videoBatchSize) { newSize in
            guard hasLoadedBatch else { return }
            if isShowingEmptyLibrary || isShowingCompletion || (currentIndex == 0 && viewedIDsInBatch.count <= 1) {
                loadNewBatch(clearSavedSession: true)
            } else {
                showToast("下次抽取将使用每组 \(newSize) 个视频")
            }
        }
        .onChange(of: flightPackService.isFlightModeActive) { _ in
            guard hasLoadedBatch else { return }
            resolvedLocations.removeAll()
            cloudOnlyMap.removeAll()
            forceAllowNetworkIDs.removeAll()
            thumbnails.removeAll()
            loadNewBatch(clearSavedSession: false)
        }
        .onChange(of: photoService.libraryRevision) { _ in
            guard hasLoadedBatch else { return }
            reconcileWithPhotoLibrary()
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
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
        .sheet(isPresented: $showScopeFilterSheet) {
            ScopeFilterSheet(
                isVideo: true,
                scope: $settingsStore.videoReviewScope,
                photoSortMode: $settingsStore.photoSortMode,
                videoFilterMode: $settingsStore.videoFilterMode,
                videoSortMode: $settingsStore.videoSortMode,
                onApply: {
                    loadNewBatch(clearSavedSession: true)
                }
            )
            .environmentObject(photoService)
            .environmentObject(settingsStore)
            .environmentObject(seenStore)
        }
        .sheet(item: $albumPickerTarget) { target in
            AlbumPickerSheet(assetIDs: [target.id]) { albumTitle in
                showToast("已加入相册「\(albumTitle)」")
            }
            .environmentObject(settingsStore)
        }
        .fullScreenCover(
            isPresented: $isLandscapeFullscreen,
            onDismiss: {
                resetInteractionState(cancelScrub: true)
                OrientationManager.shared.setLandscapeAllowed(false)
            }
        ) {
            if let item = currentItem {
                landscapeFullscreenOverlay(for: item)
            } else {
                Color.black
                    .ignoresSafeArea()
                    .onAppear {
                        isLandscapeFullscreen = false
                    }
            }
        }
    }

    // MARK: - Feed Stage (3-Slot Vertical Paging Window)

    private var feedStage: some View {
        GeometryReader { proxy in
            let pageHeight = max(proxy.size.height, 1)

            ZStack {
                // Previous page poster (above viewport)
                if currentIndex - 1 >= 0, currentIndex - 1 < items.count {
                    let prevItem = items[currentIndex - 1]
                    posterPage(for: prevItem, isCurrent: false, pageSize: proxy.size)
                        .id("slot-\(prevItem.id)")
                        .offset(y: -pageHeight + dragOffsetY)
                }

                // Current active page (player or completion card)
                if let item = currentItem {
                    posterPage(for: item, isCurrent: true, pageSize: proxy.size)
                        .id("slot-\(item.id)")
                        .offset(y: dragOffsetY)
                } else {
                    let windowInsets = currentWindowSafeAreaInsets()
                    completionCardView(
                        topInset: max(proxy.safeAreaInsets.top, windowInsets.top),
                        bottomInset: max(proxy.safeAreaInsets.bottom, windowInsets.bottom)
                    )
                    .frame(width: proxy.size.width, height: pageHeight)
                    .id("slot-completion")
                    .offset(y: dragOffsetY)
                }

                // Next page preview (below viewport)
                if currentIndex + 1 < items.count {
                    let nextItem = items[currentIndex + 1]
                    posterPage(for: nextItem, isCurrent: false, pageSize: proxy.size)
                        .id("slot-\(nextItem.id)")
                        .offset(y: pageHeight + dragOffsetY)
                } else if currentIndex + 1 == items.count && !items.isEmpty {
                    let windowInsets = currentWindowSafeAreaInsets()
                    completionCardView(
                        topInset: max(proxy.safeAreaInsets.top, windowInsets.top),
                        bottomInset: max(proxy.safeAreaInsets.bottom, windowInsets.bottom)
                    )
                    .frame(width: proxy.size.width, height: pageHeight)
                    .id("slot-completion-preview")
                    .offset(y: pageHeight + dragOffsetY)
                }

                // Heart burst overlay (non-interactive)
                HeartBurstOverlay(triggerID: heartBurstID)
                    .allowsHitTesting(false)
            }
            .frame(width: proxy.size.width, height: pageHeight)
            .clipped()
            .contentShape(Rectangle())
            .gesture(verticalPagingGesture(pageHeight: pageHeight))
            .overlay(alignment: .center) {
                if currentItem != nil {
                    transientPlayPauseBadge
                }
            }
        }
        .ignoresSafeArea()
    }

    private func posterPage(for item: MediaItem, isCurrent: Bool, pageSize: CGSize) -> some View {
        let overrideRatio = (isCurrent && playback.activeAssetID == item.id) ? playback.activeDisplayAspectRatio : nil
        let gravity = VideoPlayerLayerView.preferredGravity(for: item, overrideAspectRatio: overrideRatio)
        let isFill = gravity == .resizeAspectFill

        return ZStack {
            Color.black

            // Poster thumbnail layer avoids black flash on swipe and while iCloud streams.
            if let image = thumbnails[item.id] {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: isFill ? .fill : .fit)
                    .frame(width: pageSize.width, height: pageSize.height)
                    .clipped()
            }

            // Single active AVPlayerLayer rendered ONLY on the current slot (detached while landscape overlay owns it).
            if isCurrent && !isLandscapeFullscreen {
                VideoPlayerLayerView(
                    player: playback.activeAssetID == item.id ? playback.player : nil,
                    videoGravity: gravity
                )
                .frame(width: pageSize.width, height: pageSize.height)
                .opacity(playback.activeAssetID == item.id && playback.isReadyToPlay ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: playback.isReadyToPlay)
            }

            // Subtle top & bottom vignettes so white overlay controls always stay crisp.
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.55), Color.black.opacity(0.18), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)

                Spacer()

                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.28), Color.black.opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 280)
            }
            .allowsHitTesting(false)

            // Loading / Buffering / Retry states for the active video.
            if isCurrent {
                if playback.activeAssetID == item.id && playback.loadFailed {
                    retryOverlay(for: item)
                } else if playback.activeAssetID == item.id && (playback.isLoading || playback.isBuffering) {
                    VStack(spacing: 10) {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(1.15)
                        if playback.isLoading {
                            Text("正在加载视频…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color.white.opacity(0.85))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(Color.black.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(width: pageSize.width, height: pageSize.height)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard isCurrent, !isTransitioningPage, !isScrubDragging else { return }
            handleDoubleTapFavorite(item: item)
        }
        .onTapGesture(count: 1) {
            guard isCurrent, !isTransitioningPage, !isScrubDragging else { return }
            handleSingleTapPlayPause(item: item)
        }
        .task(id: "\(item.id)-\(Int(pageSize.width))-\(allowNetwork(for: item))-\(flightPackService.isFlightModeActive)") {
            await loadThumbnailIfNeeded(for: item, viewSize: pageSize)
        }
    }

    private func retryOverlay(for item: MediaItem) -> some View {
        let inFlightMode = flightPackService.isFlightModeActive
        let blockedByDataSaver = !inFlightMode
            && settingsStore.featureFlags.dataSaverMode
            && !forceAllowNetworkIDs.contains(item.id)
            && playback.loadedWithoutNetwork

        return VStack(spacing: 12) {
            Image(systemName: inFlightMode ? "airplane" : (blockedByDataSaver ? "icloud.and.arrow.down" : "icloud.slash"))
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(.white.opacity(0.9))

            Text(
                inFlightMode
                    ? "离线视频文件不可用"
                    : (blockedByDataSaver ? "省流量模式：仅播放本地视频" : "视频暂无法播放，请检查网络或稍后重试")
            )
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.white.opacity(0.95))
            .multilineTextAlignment(.center)

            if inFlightMode {
                Text("可能已被清理或未完整缓存")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
            } else if blockedByDataSaver {
                Text("此视频位于 iCloud 云端，未自动下载")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
            }

            if inFlightMode {
                if let onOpenFlightMode {
                    Button {
                        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                        onOpenFlightMode()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "airplane")
                                .font(.system(size: 13, weight: .semibold))
                            Text("打开飞行模式")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(DesignTokens.accentIndigo)
                        .clipShape(Capsule())
                    }
                }
            } else {
                Button {
                    HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                    if blockedByDataSaver {
                        forceAllowNetworkIDs.insert(item.id)
                    }
                    playback.loadAndPlay(
                        item: item,
                        using: photoService,
                        localURL: nil,
                        allowNetwork: true,
                        forceReload: true
                    )
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: blockedByDataSaver ? "arrow.down.circle.fill" : "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                        Text(blockedByDataSaver ? "本次加载此视频" : "重新加载")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(DesignTokens.accentIndigo)
                    .clipShape(Capsule())
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background(Color.black.opacity(0.62))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(DesignTokens.glassBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 32)
    }

    private var transientPlayPauseBadge: some View {
        Group {
            if showTransientPlayIndicator {
                Image(systemName: playIndicatorIcon)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 72, height: 72)
                    .background(Color.black.opacity(0.42))
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .clipShape(Circle())
                    .transition(.scale(scale: 0.78).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Chrome Overlay (Top Bar, Metadata, Action Buttons, Scrub Bar)

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 8)

            if flightPackService.isFlightModeActive {
                flightModePill
                    .padding(.top, 8)
            } else if hasActiveFilter {
                activeFilterChip
                    .padding(.top, 8)
            }

            Spacer()

            if let item = currentItem {
                HStack(alignment: .bottom, spacing: 16) {
                    metadataOverlay(for: item)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    rightActionStack(for: item)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .opacity(isDeletingTransition ? 0.25 : 1)
                .offset(y: isDeletingTransition ? -18 : 0)

                scrubBarSection(for: item)
                    .padding(.horizontal, 16)
                    .padding(.bottom, tabBarClearance)
            }
        }
    }

    private var flightModePill: some View {
        Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            onOpenFlightMode?()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "airplane")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DesignTokens.accentBlue)
                Text("飞行模式 · 离线播放")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.95))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassCapsule()
        }
        .buttonStyle(.plain)
        .disabled(onOpenFlightMode == nil)
    }

    private var activeFilterChip: some View {
        var parts: [String] = []
        if settingsStore.videoReviewScope != .all {
            parts.append(settingsStore.videoReviewScope.displayName)
        }
        if settingsStore.videoFilterMode != .all {
            parts.append(settingsStore.videoFilterMode.displayName)
        }
        if settingsStore.videoSortMode != .random {
            parts.append(settingsStore.videoSortMode.displayName)
        }
        let summary = parts.joined(separator: " · ")

        return HStack(spacing: 8) {
            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                showScopeFilterSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DesignTokens.accentBlue)
                    Text(summary)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.95))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                resetVideoFiltersAndReload()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除筛选")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassCapsule()
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            // Left: batch menu button with scope/filter/sort controls
            Menu {
                Button {
                    showScopeFilterSheet = true
                } label: {
                    Label("筛选与排序…", systemImage: "line.3.horizontal.decrease.circle")
                }

                Menu("快速筛选") {
                    ForEach(VideoFilterMode.allCases) { mode in
                        Button {
                            guard settingsStore.videoFilterMode != mode else { return }
                            settingsStore.videoFilterMode = mode
                            loadNewBatch(clearSavedSession: true)
                        } label: {
                            if settingsStore.videoFilterMode == mode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Label(mode.displayName, systemImage: mode.sfSymbol)
                            }
                        }
                    }
                }

                Menu("排序方式") {
                    ForEach(VideoSortMode.allCases) { mode in
                        Button {
                            guard settingsStore.videoSortMode != mode else { return }
                            settingsStore.videoSortMode = mode
                            loadNewBatch(clearSavedSession: true)
                        } label: {
                            if settingsStore.videoSortMode == mode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Label(mode.displayName, systemImage: mode.sfSymbol)
                            }
                        }
                    }
                }

                Divider()

                Button {
                    HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                    loadNewBatch(clearSavedSession: true)
                } label: {
                    Label("重新抽取一批", systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    onOpenBatchSize()
                } label: {
                    Label("调整每组数量", systemImage: "slider.horizontal.3")
                }

                if settingsStore.featureFlags.flightModeEnabled, let onOpenFlightMode {
                    Divider()

                    Button {
                        onOpenFlightMode()
                    } label: {
                        Label(
                            flightPackService.isFlightModeActive ? "飞行模式（已开启）" : "飞行模式",
                            systemImage: "airplane"
                        )
                    }
                }

                Divider()

                Button {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    playback.toggleMute()
                } label: {
                    Label(
                        playback.isMuted ? "开启声音" : "静音播放",
                        systemImage: playback.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill"
                    )
                }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .glassCircle(size: 40)
            }
            .accessibilityLabel("视频菜单")

            // Center: subtle progress bar + compact index
            if !items.isEmpty && !isShowingCompletion {
                VStack(spacing: 5) {
                    GeometryReader { barProxy in
                        let total = max(items.count, 1)
                        let fraction = min(max(Double(currentIndex + 1) / Double(total), 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.24))
                            Capsule()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: barProxy.size.width * fraction)
                                .animation(.spring(response: 0.34, dampingFraction: 0.85), value: currentIndex)
                        }
                    }
                    .frame(height: 3)
                    .frame(maxWidth: 132)

                    Text("\(min(currentIndex + 1, items.count)) / \(items.count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundColor(.white.opacity(0.88))
                        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                }
                .frame(maxWidth: .infinity)
            } else {
                Spacer()
            }

            // Right: optional landscape fullscreen toggle + pending trash pill
            HStack(spacing: 8) {
                if settingsStore.featureFlags.landscapeViewerEnabled,
                   currentItem != nil,
                   !isShowingCompletion {
                    Button {
                        enterLandscapeFullscreen()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .glassCircle(size: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("横屏全屏播放")
                }

                if trashStore.count > 0 {
                    Button {
                        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                        onOpenTrashSummary("待确认删除")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(DesignTokens.destructiveRed)
                            Text("\(trashStore.count)")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .glassCapsule()
                    }
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityLabel("待确认删除 \(trashStore.count) 项")
                } else if !settingsStore.featureFlags.landscapeViewerEnabled || currentItem == nil || isShowingCompletion {
                    // Keep center progress bar balanced.
                    Color.clear
                        .frame(width: 40, height: 40)
                }
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: trashStore.count)
    }

    private func landscapeFullscreenOverlay(for item: MediaItem) -> some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VideoPlayerLayerView(
                player: playback.activeAssetID == item.id ? playback.player : nil,
                videoGravity: .resizeAspect
            )
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showLandscapeControls.toggle()
                }
            }

            if showLandscapeControls {
                VStack(spacing: 0) {
                    // Top bar
                    HStack(spacing: 12) {
                        Button {
                            exitLandscapeFullscreen()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 13, weight: .bold))
                                Text("退出全屏")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .glassCapsule()
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            HapticService.selection(enabled: settingsStore.hapticsEnabled)
                            playback.toggleMute()
                        } label: {
                            Image(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(playback.isMuted ? DesignTokens.destructiveRed : .white)
                                .glassCircle(size: 38)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(playback.isMuted ? "开启声音" : "静音")
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)

                    Spacer()

                    // Center play/pause button
                    Button {
                        handleSingleTapPlayPause(item: item)
                    } label: {
                        Image(systemName: playback.isPausedByUser ? "play.fill" : "pause.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(.white)
                            .glassCircle(size: 62)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    // Bottom scrub bar
                    scrubBarSection(for: item)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 22)
                }
                .background {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.black.opacity(0.6), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.65)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 130)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
    }

    private func enterLandscapeFullscreen() {
        guard settingsStore.featureFlags.landscapeViewerEnabled, currentItem != nil else { return }
        HapticService.selection(enabled: settingsStore.hapticsEnabled)
        resetInteractionState(cancelScrub: true)
        showLandscapeControls = true
        isLandscapeFullscreen = true
        OrientationManager.shared.setLandscapeAllowed(true)
    }

    private func exitLandscapeFullscreenIfNeeded() {
        guard isLandscapeFullscreen else { return }
        exitLandscapeFullscreen()
    }

    private func exitLandscapeFullscreen() {
        resetInteractionState(cancelScrub: true)
        isLandscapeFullscreen = false
        OrientationManager.shared.setLandscapeAllowed(false)
    }

    private func metadataOverlay(for item: MediaItem) -> some View {
        let displayDuration = playback.activeAssetID == item.id && playback.duration > 0
            ? playback.duration
            : item.duration
        let locationText = flightPackService.cachedLocation(for: item.id)?.shortText
            ?? resolvedLocations[item.id]?.shortText
        let displayBytes = item.estimatedBytes > 0
            ? item.estimatedBytes
            : (flightPackService.cachedOriginalBytes(for: item.id) ?? 0)
        let showSize = settingsStore.featureFlags.showFileSizeBadge && displayBytes > 0
        let showCloud = !flightPackService.isFlightModeActive
            && settingsStore.featureFlags.showICloudBadge
            && cloudOnlyMap[item.id] == true

        return Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            detailItem = item
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 6) {
                    Text(item.relativeDateText)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.6), radius: 6, y: 2)

                    if displayDuration > 0 {
                        Text(Formatters.formatDuration(displayDuration))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundColor(.white.opacity(0.95))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.42))
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                            )
                            .clipShape(Capsule())
                    }

                    if showSize {
                        Text(Formatters.formatBytes(displayBytes))
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(.white.opacity(0.92))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.42))
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                            )
                            .clipShape(Capsule())
                    }

                    if showCloud {
                        Image(systemName: "icloud")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(DesignTokens.accentBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.42))
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                            )
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 4) {
                    if let locationText, !locationText.isEmpty {
                        Image(systemName: "location.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.86))
                        Text(locationText)
                            .lineLimit(1)
                    } else {
                        Text("查看视频详情")
                    }

                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.88))
                .shadow(color: .black.opacity(0.6), radius: 5, y: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rightActionStack(for item: MediaItem) -> some View {
        VStack(spacing: 13) {
            // Favorite
            actionButton(
                systemImage: item.isFavorite ? "heart.fill" : "heart",
                tint: item.isFavorite ? DesignTokens.favoriteRed : .white,
                label: item.isFavorite ? "已收藏" : "收藏",
                disabled: favoriteInFlightIDs.contains(item.id)
            ) {
                toggleFavorite(for: item, alwaysBurstOnEnable: true)
            }

            // Share (honors privacyShareEnabled when online)
            Button {
                shareVideo(item: item)
            } label: {
                VStack(spacing: 4) {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if isExportingShare {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                    .scaleEffect(0.85)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(.white)
                                    .offset(y: -1)
                            }
                        }
                        .glassCircle(size: 46)

                        if settingsStore.featureFlags.privacyShareEnabled && !flightPackService.isFlightModeActive {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(DesignTokens.freedLime)
                                .background(Circle().fill(Color.black.opacity(0.75)))
                                .offset(x: 2, y: -2)
                        }
                    }

                    Text(
                        settingsStore.featureFlags.privacyShareEnabled && !flightPackService.isFlightModeActive
                            ? "无痕"
                            : "分享"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                }
            }
            .buttonStyle(.plain)
            .disabled(isExportingShare)

            // Pending bookmark ("待定") queue button
            if settingsStore.featureFlags.bookmarkEnabled {
                let isBookmarked = bookmarkStore.contains(item.id)
                actionButton(
                    systemImage: isBookmarked ? "bookmark.fill" : "bookmark",
                    tint: isBookmarked ? Color(hex: 0xFFB020) : .white,
                    label: isBookmarked ? "已待定" : "待定",
                    disabled: isTransitioningPage || isDeletingTransition
                ) {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    bookmarkStore.toggle(item.id)
                    showToast(bookmarkStore.contains(item.id) ? "已加入待定清单" : "已移出待定清单")
                }
            }

            // Quick archive to album (when enabled in Feature Center)
            if settingsStore.featureFlags.quickAlbumArchiveEnabled {
                actionButton(
                    systemImage: "folder.badge.plus",
                    tint: .white,
                    label: "归档",
                    disabled: isTransitioningPage || isDeletingTransition
                ) {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    albumPickerTarget = AlbumPickerTarget(id: item.id)
                }
            }

            // Delete (enqueue to pending trash)
            actionButton(
                systemImage: "trash.fill",
                tint: .white,
                label: "删除",
                disabled: isDeletingTransition || isTransitioningPage
            ) {
                deleteCurrentVideo()
            }

            // Undo last delete
            actionButton(
                systemImage: "arrow.uturn.backward",
                tint: .white,
                label: "撤销",
                disabled: undoStack.isEmpty || isTransitioningPage || isDeletingTransition,
                dimmedWhenDisabled: true
            ) {
                undoLastDelete()
            }

            // Compact mute toggle
            Button {
                HapticService.selection(enabled: settingsStore.hapticsEnabled)
                playback.toggleMute()
            } label: {
                Image(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(playback.isMuted ? DesignTokens.destructiveRed : .white)
                    .glassCircle(size: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.isMuted ? "开启声音" : "静音")
            .padding(.top, 2)
        }
    }

    private func actionButton(
        systemImage: String,
        tint: Color,
        label: String,
        disabled: Bool = false,
        dimmedWhenDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(tint)
                    .glassCircle(size: 46)

                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
            }
            .opacity(disabled && dimmedWhenDisabled ? 0.38 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - Interactive Playback Scrub Bar

    private func scrubBarSection(for item: MediaItem) -> some View {
        let rawDuration = playback.activeAssetID == item.id && playback.duration.isFinite && playback.duration > 0
            ? playback.duration
            : (item.duration.isFinite && item.duration > 0 ? item.duration : 0)
        let totalDuration = rawDuration.isFinite ? max(rawDuration, 0) : 0
        let rawProgress = isScrubDragging
            ? scrubPreviewProgress
            : (playback.activeAssetID == item.id ? playback.progress : 0)
        let shownProgress = rawProgress.isFinite ? min(max(rawProgress, 0), 1) : 0
        let shownElapsed = shownProgress * totalDuration
        let canScrub = totalDuration > 0
            && playback.activeAssetID == item.id
            && playback.player != nil
            && !playback.loadFailed

        return VStack(spacing: 8) {
            if isScrubDragging && canScrub {
                HStack(spacing: 6) {
                    Text(Formatters.formatDuration(shownElapsed))
                        .foregroundColor(.white)
                    Text("/")
                        .foregroundColor(.white.opacity(0.5))
                    Text(Formatters.formatDuration(totalDuration))
                        .foregroundColor(.white.opacity(0.75))
                }
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .glassCapsule()
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            GeometryReader { barProxy in
                let width = barProxy.size.width.isFinite ? max(barProxy.size.width, 1) : 1
                let trackHeight: CGFloat = isScrubDragging ? 6 : 3
                let fillWidth = max(0, min(width, width * shownProgress))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(isScrubDragging ? 0.34 : 0.25))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(Color.white.opacity(isScrubDragging ? 1.0 : 0.92))
                        .frame(width: fillWidth, height: trackHeight)

                    if isScrubDragging {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 12, height: 12)
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                            .offset(x: max(0, min(width - 12, fillWidth - 6)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard canScrub else { return }
                            let rawX = value.location.x
                            guard rawX.isFinite else { return }
                            let fraction = min(max(Double(rawX / width), 0), 1)
                            if !isScrubDragging {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    isScrubDragging = true
                                }
                                scrubPreviewProgress = fraction
                                playback.beginScrubbing()
                            } else {
                                scrubPreviewProgress = fraction
                            }
                            playback.updateScrubbing(progress: fraction)
                        }
                        .onEnded { value in
                            guard isScrubDragging else { return }
                            let rawX = value.location.x
                            let fraction = rawX.isFinite ? min(max(Double(rawX / width), 0), 1) : shownProgress
                            scrubPreviewProgress = fraction
                            playback.endScrubbing(finalProgress: fraction)
                            withAnimation(.easeOut(duration: 0.16)) {
                                isScrubDragging = false
                            }
                        }
                )
            }
            .frame(height: 28)
        }
        .animation(.easeOut(duration: 0.14), value: isScrubDragging)
    }

    // MARK: - Empty / Loading / Completion States

    private var loadingBatchView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                .scaleEffect(1.2)
            Text("正在抽取本组视频…")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
        }
    }

    private var emptyLibraryView: some View {
        let inFlightMode = flightPackService.isFlightModeActive
        let filtered = !inFlightMode && (hasActiveFilter || hasActiveExclusions)

        return VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(DesignTokens.glassFill)
                    .frame(width: 78, height: 78)
                    .overlay(Circle().stroke(DesignTokens.glassBorder, lineWidth: 1))
                Image(
                    systemName: inFlightMode
                        ? "airplane"
                        : (filtered ? "line.3.horizontal.decrease.circle" : "play.rectangle.on.rectangle")
                )
                .font(.system(size: 30, weight: .medium))
                .foregroundColor(inFlightMode ? DesignTokens.accentBlue : DesignTokens.textSecondary)
            }

            VStack(spacing: 6) {
                Text(
                    inFlightMode
                        ? "当前飞行包未包含视频"
                        : (filtered ? "当前筛选条件下没有视频" : "相册里还没有视频")
                )
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(DesignTokens.textPrimary)
                Text(
                    inFlightMode
                        ? "你可以在飞行模式中离线添加视频，没网也能流畅刷看。"
                        : (
                            filtered
                                ? "可以调整筛选范围、排序方式或排除规则后再试。"
                                : "录制或导入视频后，即可在这里像刷短视频一样轻松回顾与清理。"
                        )
                )
                .font(.system(size: 14))
                .foregroundColor(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            }

            VStack(spacing: 10) {
                if inFlightMode {
                    if let onOpenFlightMode {
                        Button {
                            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                            onOpenFlightMode()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "airplane")
                                Text("打开飞行模式添加")
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(DesignTokens.accentIndigo)
                            .clipShape(Capsule())
                        }
                    }
                } else {
                    if hasActiveFilter {
                        Button {
                            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                            resetVideoFiltersAndReload()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("重置筛选条件")
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(DesignTokens.accentIndigo)
                            .clipShape(Capsule())
                        }
                    }

                    Button {
                        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                        loadNewBatch(clearSavedSession: true)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                            Text("重新检查")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(hasActiveFilter ? DesignTokens.surfaceElevated : DesignTokens.accentIndigo)
                        .overlay(
                            Capsule()
                                .stroke(DesignTokens.glassBorder, lineWidth: hasActiveFilter ? 1 : 0)
                        )
                        .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(28)
        .padding(.bottom, tabBarClearance)
    }

    private func completionCardView(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        let safeTop = topInset.isFinite ? max(0, topInset) : 0
        let safeBottom = bottomInset.isFinite ? max(0, bottomInset) : 0

        return ZStack {
            LinearGradient(
                colors: [
                    DesignTokens.accentIndigo.opacity(0.28),
                    DesignTokens.canvasBackground,
                    DesignTokens.canvasBackground
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(DesignTokens.accentIndigo.opacity(0.22))
                        .frame(width: 82, height: 82)
                        .overlay(
                            Circle()
                                .stroke(DesignTokens.accentIndigo.opacity(0.45), lineWidth: 1)
                        )
                    Image(systemName: "checkmark")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.white)
                }

                VStack(spacing: 8) {
                    Text("本组视频已回顾完")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)

                    Text("轻松刷完这一组，随时再来发现更多回忆")
                        .font(.system(size: 14))
                        .foregroundColor(DesignTokens.textSecondary)
                }

                HStack(spacing: 12) {
                    summaryMetricPill(
                        icon: "eye.fill",
                        color: DesignTokens.accentBlue,
                        value: "\(viewedIDsInBatch.count)",
                        title: "已回顾"
                    )
                    summaryMetricPill(
                        icon: "heart.fill",
                        color: DesignTokens.favoriteRed,
                        value: "\(favoritedIDsInBatch.count)",
                        title: "已收藏"
                    )
                    summaryMetricPill(
                        icon: "trash.fill",
                        color: DesignTokens.destructiveRed,
                        value: "\(deletedIDsInBatch.count)",
                        title: "待删除"
                    )
                }
                .padding(.horizontal, 20)

                VStack(spacing: 12) {
                    if trashStore.count > 0 {
                        Button {
                            HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)
                            onOpenTrashSummary("本组完成")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "trash.fill")
                                Text("查看待删并确认（\(trashStore.count) 项）")
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(DesignTokens.destructiveRed)
                            .clipShape(Capsule())
                        }
                    }

                    Button {
                        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                        loadNewBatch(clearSavedSession: true)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                            Text("再来一组视频")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(DesignTokens.accentIndigo)
                        .clipShape(Capsule())
                    }

                    if !undoStack.isEmpty {
                        Button {
                            undoLastDelete()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("撤销上一个删除")
                            }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(DesignTokens.textSecondary)
                            .padding(.top, 4)
                        }
                    }
                }
                .padding(.horizontal, 28)
            }
            .padding(.top, safeTop + 56)
            .padding(.bottom, safeBottom + tabBarClearance + 16)
        }
    }

    private func summaryMetricPill(icon: String, color: Color, value: String, title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
            Text(value)
                .font(.system(size: 20, weight: .bold).monospacedDigit())
                .foregroundColor(DesignTokens.textPrimary)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DesignTokens.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(DesignTokens.surfaceElevated.opacity(0.88))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DesignTokens.glassBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Vertical Paging Gesture

    private func verticalPagingGesture(pageHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .local)
            .onChanged { value in
                guard !isScrubDragging, !isTransitioningPage, !isDeletingTransition, !items.isEmpty else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) * 1.6 && abs(dy) < 24 {
                    return
                }
                if (currentIndex == 0 && dy > 0) || (currentIndex >= items.count && dy < 0) {
                    dragOffsetY = dy * 0.24
                } else {
                    dragOffsetY = dy
                }
            }
            .onEnded { value in
                guard !isScrubDragging, !isTransitioningPage, !isDeletingTransition, !items.isEmpty else { return }
                let dy = value.translation.height
                let predicted = value.predictedEndTranslation.height
                let threshold = min(108, pageHeight * 0.16)

                if (dy < -threshold || predicted < -220) && currentIndex < items.count {
                    commitPageTransition(to: currentIndex + 1, direction: -1, pageHeight: pageHeight)
                } else if (dy > threshold || predicted > 220) && currentIndex > 0 {
                    commitPageTransition(to: currentIndex - 1, direction: 1, pageHeight: pageHeight)
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        dragOffsetY = 0
                    }
                }
            }
    }

    private func commitPageTransition(to targetIndex: Int, direction: CGFloat, pageHeight: CGFloat) {
        transitionTask?.cancel()
        isTransitioningPage = true
        resetInteractionState(cancelScrub: true)
        playback.pauseForTransition()

        withAnimation(.easeOut(duration: 0.2)) {
            dragOffsetY = direction * pageHeight
        }

        let requestBatchID = batchID
        transitionTask = Task {
            try? await Task.sleep(nanoseconds: 210_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled, self.batchID == requestBatchID else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    currentIndex = min(max(targetIndex, 0), items.count)
                    dragOffsetY = 0
                    isTransitioningPage = false
                    transitionTask = nil
                }
                activateCurrentIndexIfNeeded()
            }
        }
    }

    // MARK: - Feed Lifecycle & Actions

    private func bootstrapInitialFeed() {
        guard !didAttemptResumeRestore else {
            loadNewBatch(clearSavedSession: false)
            return
        }
        didAttemptResumeRestore = true

        if flightPackService.isFlightModeActive {
            loadNewBatch(clearSavedSession: false)
            return
        }

        if settingsStore.featureFlags.resumeProgressEnabled,
           let saved = resumeStore.loadVideoSession(),
           saved.categoryRaw == MediaCategory.videos.rawValue,
           saved.scope == settingsStore.videoReviewScope,
           saved.sortModeRaw == settingsStore.videoSortMode.rawValue,
           saved.videoFilterRaw == settingsStore.videoFilterMode.rawValue,
           !saved.assetIDs.isEmpty {
            let fetched = photoService.fetchMediaItems(byLocalIdentifiers: saved.assetIDs)
            let byID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let trashIDs = trashStore.idSet
            let restored = saved.assetIDs.compactMap { id -> MediaItem? in
                guard !trashIDs.contains(id) else { return nil }
                return byID[id]
            }
            if !restored.isEmpty {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    batchID = UUID()
                    items = restored
                    currentIndex = min(max(saved.currentIndex, 0), restored.count - 1)
                    resetInteractionAndTransitionState(cancelScrub: false)
                    isExportingShare = false
                    undoStack.removeAll()
                    viewedIDsInBatch.removeAll()
                    favoritedIDsInBatch.removeAll()
                    deletedIDsInBatch.removeAll()
                    thumbnails.removeAll()
                    cloudOnlyMap.removeAll()
                    forceAllowNetworkIDs.removeAll()
                    batchStartedWithItems = true
                    hasLoadedBatch = true
                }
                showToast("已恢复上次视频进度")
                if isActiveTab && !isSuspendedByModal {
                    activateCurrentIndexIfNeeded()
                }
                return
            }
        }

        loadNewBatch(clearSavedSession: false)
    }

    private func resetVideoFiltersAndReload() {
        settingsStore.videoReviewScope = .all
        settingsStore.videoFilterMode = .all
        settingsStore.videoSortMode = .random
        loadNewBatch(clearSavedSession: true)
    }

    private func loadNewBatch(clearSavedSession: Bool, showAutoAdvanceToast: Bool = false) {
        cancelPendingTasks()
        playback.stopAndRelease()

        if clearSavedSession && !flightPackService.isFlightModeActive {
            resumeStore.clearVideoSession()
        }

        let targetBatchID = UUID()
        batchID = targetBatchID

        if flightPackService.isFlightModeActive {
            let offlineBatch = flightPackService.videoItems(
                in: photoService,
                excluding: trashStore.idSet
            )
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isPreparingBatch = false
                batchLoadTask = nil
                items = offlineBatch
                currentIndex = 0
                resetInteractionAndTransitionState(cancelScrub: false)
                isExportingShare = false
                undoStack.removeAll()
                viewedIDsInBatch.removeAll()
                favoritedIDsInBatch.removeAll()
                deletedIDsInBatch.removeAll()
                thumbnails.removeAll()
                cloudOnlyMap.removeAll()
                forceAllowNetworkIDs.removeAll()
                batchStartedWithItems = !offlineBatch.isEmpty
                hasLoadedBatch = true
            }
            if showAutoAdvanceToast && !offlineBatch.isEmpty {
                showToast("已重新加载离线视频")
            }
            if isActiveTab && !isSuspendedByModal {
                activateCurrentIndexIfNeeded()
            }
            return
        }

        isPreparingBatch = true

        let targetSize = settingsStore.videoBatchSize
        let seenIDs = seenStore.seenIDs
        let prioritizeUnseen = settingsStore.prioritizeUnseen
        let trashIDs = trashStore.idSet
        let scope = settingsStore.videoReviewScope
        let filterMode = settingsStore.videoFilterMode
        let sortMode = settingsStore.videoSortMode
        let flags = settingsStore.featureFlags
        let excludedAlbums = settingsStore.excludedAlbumIDs

        batchLoadTask = Task {
            let excludedAssetIDs = await Self.computeExcludedAssetIDs(
                excludeAlbumOrganized: flags.excludeAlbumOrganized,
                excludedAlbumIDs: excludedAlbums
            )
            guard !Task.isCancelled else { return }

            let batch = await MainActor.run { () -> [MediaItem]? in
                guard self.batchID == targetBatchID else { return nil }
                return self.photoService.sampleVideoBatch(
                    size: targetSize,
                    seenIDs: seenIDs,
                    prioritizeUnseen: prioritizeUnseen,
                    excluding: trashIDs,
                    scope: scope,
                    filterMode: filterMode,
                    sortMode: sortMode,
                    excludeFavorites: flags.excludeFavorites,
                    excludedAssetIDs: excludedAssetIDs
                )
            }
            guard !Task.isCancelled, let batch else { return }

            await MainActor.run {
                guard self.batchID == targetBatchID else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isPreparingBatch = false
                    batchLoadTask = nil
                    items = batch
                    currentIndex = 0
                    resetInteractionAndTransitionState(cancelScrub: false)
                    isExportingShare = false
                    undoStack.removeAll()
                    viewedIDsInBatch.removeAll()
                    favoritedIDsInBatch.removeAll()
                    deletedIDsInBatch.removeAll()
                    thumbnails.removeAll()
                    cloudOnlyMap.removeAll()
                    forceAllowNetworkIDs.removeAll()
                    batchStartedWithItems = !batch.isEmpty
                    hasLoadedBatch = true
                }

                if showAutoAdvanceToast && !batch.isEmpty {
                    showToast("已自动抽取下一组")
                }

                persistSessionIfNeeded()

                if isActiveTab && !isSuspendedByModal {
                    activateCurrentIndexIfNeeded()
                }
            }
        }
    }

    private func activateCurrentIndexIfNeeded() {
        syncPlaybackAllowance()
        trimThumbnailCache()

        guard let item = currentItem else {
            exitLandscapeFullscreenIfNeeded()
            playback.stopAndRelease()
            if hasLoadedBatch && batchStartedWithItems {
                if settingsStore.featureFlags.continuousReviewMode && isActiveTab && !isSuspendedByModal && !isPreparingBatch {
                    scheduleContinuousAutoAdvance()
                } else {
                    resumeStore.clearVideoSession()
                }
            }
            return
        }

        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil

        guard isActiveTab && !isSuspendedByModal else {
            playback.setCanAutoPlay(false)
            return
        }

        let inFlightMode = flightPackService.isFlightModeActive
        let localURL = inFlightMode ? flightPackService.localVideoURL(for: item.id) : nil
        let permitNetwork = allowNetwork(for: item)
        playback.loadAndPlay(
            item: item,
            using: photoService,
            localURL: localURL,
            allowNetwork: permitNetwork
        )
        if let nextItem = (currentIndex + 1 < items.count) ? items[currentIndex + 1] : nil {
            let nextLocalURL = inFlightMode ? flightPackService.localVideoURL(for: nextItem.id) : nil
            playback.prefetchNext(
                item: nextItem,
                using: photoService,
                localURL: nextLocalURL,
                allowNetwork: allowNetwork(for: nextItem)
            )
        } else {
            playback.prefetchNext(item: nil, using: photoService, localURL: nil, allowNetwork: permitNetwork)
        }

        if !viewedIDsInBatch.contains(item.id) {
            viewedIDsInBatch.insert(item.id)
            statsStore.recordViewed(bucket: .video)
            seenStore.markSeen(item.id)
        }

        persistSessionIfNeeded()
        resolveLocationIfNeeded(for: item)
        loadBadgesIfNeeded(for: item)
    }

    private func scheduleContinuousAutoAdvance() {
        guard autoAdvanceTask == nil else { return }
        let expectedBatchID = batchID
        autoAdvanceTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.autoAdvanceTask = nil
                guard self.batchID == expectedBatchID,
                      self.settingsStore.featureFlags.continuousReviewMode,
                      self.isActiveTab,
                      !self.isSuspendedByModal,
                      !self.isPreparingBatch,
                      self.currentItem == nil else { return }
                self.loadNewBatch(clearSavedSession: true, showAutoAdvanceToast: true)
            }
        }
    }

    private func persistSessionIfNeeded() {
        guard !flightPackService.isFlightModeActive else { return }
        guard settingsStore.featureFlags.resumeProgressEnabled else { return }
        guard hasLoadedBatch, batchStartedWithItems, !items.isEmpty else { return }
        guard currentIndex < items.count else {
            resumeStore.clearVideoSession()
            return
        }
        let session = PersistedDeckSession(
            categoryRaw: MediaCategory.videos.rawValue,
            scope: settingsStore.videoReviewScope,
            sortModeRaw: settingsStore.videoSortMode.rawValue,
            videoFilterRaw: settingsStore.videoFilterMode.rawValue,
            assetIDs: items.map(\.id),
            currentIndex: currentIndex,
            savedAt: Date()
        )
        resumeStore.saveVideoSession(session)
    }

    private static func computeExcludedAssetIDs(
        excludeAlbumOrganized: Bool,
        excludedAlbumIDs: Set<String>
    ) async -> Set<String> {
        guard excludeAlbumOrganized || !excludedAlbumIDs.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) { () -> Set<String> in
            var result = Set<String>()
            if excludeAlbumOrganized {
                result.formUnion(AlbumService.fetchAllOrganizedAssetIDs())
            }
            if !excludedAlbumIDs.isEmpty {
                result.formUnion(AlbumService.fetchAssetIDs(inAlbumIDs: excludedAlbumIDs))
            }
            return result
        }.value
    }

    private func syncPlaybackAllowance() {
        playback.setCanAutoPlay(shouldPlayActiveVideo)
    }

    private func handleSingleTapPlayPause(item: MediaItem) {
        guard playback.activeAssetID == item.id else { return }
        if playback.loadFailed {
            if flightPackService.isFlightModeActive {
                if let onOpenFlightMode {
                    onOpenFlightMode()
                }
                return
            }
            let blockedByDataSaver = settingsStore.featureFlags.dataSaverMode
                && !forceAllowNetworkIDs.contains(item.id)
                && playback.loadedWithoutNetwork
            if !blockedByDataSaver {
                playback.loadAndPlay(
                    item: item,
                    using: photoService,
                    localURL: nil,
                    allowNetwork: allowNetwork(for: item),
                    forceReload: true
                )
            }
            return
        }
        playback.togglePlayPause()
        showPlayIndicator(icon: playback.isPausedByUser ? "pause.fill" : "play.fill")
    }

    private func handleDoubleTapFavorite(item: MediaItem) {
        heartBurstID = UUID()
        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
        if !item.isFavorite {
            toggleFavorite(for: item, alwaysBurstOnEnable: false)
        }
    }

    private func toggleFavorite(for item: MediaItem, alwaysBurstOnEnable: Bool) {
        guard !favoriteInFlightIDs.contains(item.id) else { return }
        let targetFavorite = !item.isFavorite
        favoriteInFlightIDs.insert(item.id)

        if targetFavorite {
            HapticService.notification(.success, enabled: settingsStore.hapticsEnabled)
            if alwaysBurstOnEnable {
                heartBurstID = UUID()
            }
            favoritedIDsInBatch.insert(item.id)
        } else {
            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
            favoritedIDsInBatch.remove(item.id)
        }

        // Optimistic UI update.
        let requestBatchID = batchID
        updateItemFavoriteState(id: item.id, isFavorite: targetFavorite)

        Task {
            do {
                try await photoService.setFavorite(targetFavorite, for: item.asset)
            } catch {
                await MainActor.run {
                    guard self.batchID == requestBatchID else { return }
                    updateItemFavoriteState(id: item.id, isFavorite: !targetFavorite)
                    if targetFavorite {
                        favoritedIDsInBatch.remove(item.id)
                    } else {
                        favoritedIDsInBatch.insert(item.id)
                    }
                    showToast("收藏状态更新失败")
                }
            }
            await MainActor.run {
                _ = favoriteInFlightIDs.remove(item.id)
            }
        }
    }

    private func updateItemFavoriteState(id: String, isFavorite: Bool) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx] = items[idx].withFavorite(isFavorite)
        }
        if detailItem?.id == id {
            detailItem = detailItem?.withFavorite(isFavorite)
        }
    }

    private func shareVideo(item: MediaItem) {
        guard !isExportingShare else { return }
        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)

        if flightPackService.isFlightModeActive {
            if let localURL = flightPackService.localVideoURL(for: item.id) {
                sharePayload = SharePayload(items: [localURL])
            } else {
                showToast("飞行模式下暂无法导出原视频")
            }
            return
        }

        isExportingShare = true
        let requestBatchID = batchID
        let targetID = item.id
        let stripPrivacy = settingsStore.featureFlags.privacyShareEnabled

        shareTask?.cancel()
        shareTask = Task {
            let exported = await photoService.requestShareItems(for: item.asset, privacyStrip: stripPrivacy)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.batchID == requestBatchID else { return }
                isExportingShare = false
                shareTask = nil
                guard isActiveTab,
                      !isSuspendedByModal,
                      scenePhase == .active,
                      currentItem?.id == targetID else { return }
                if exported.isEmpty {
                    showToast("视频导出失败，请稍后重试")
                } else {
                    if stripPrivacy {
                        showToast("已去除位置与拍摄信息")
                    }
                    sharePayload = SharePayload(items: exported)
                }
            }
        }
    }

    private func deleteCurrentVideo() {
        guard let item = currentItem, !isDeletingTransition, !isTransitioningPage else { return }
        isDeletingTransition = true
        resetInteractionState(cancelScrub: true)
        HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)

        let requestBatchID = batchID
        let deletedIndex = currentIndex
        undoStack.append(UndoEntry(item: item, index: deletedIndex))
        deletedIDsInBatch.insert(item.id)

        trashStore.enqueue(
            item: item,
            estimatedBytes: item.estimatedBytes > 0 ? item.estimatedBytes : nil
        )
        if item.estimatedBytes <= 0 {
            let itemID = item.id
            let asset = item.asset
            Task {
                let bytes = await photoService.estimateFileSize(for: asset)
                if bytes > 0 {
                    await MainActor.run {
                        trashStore.updateEstimatedBytes(for: itemID, bytes: bytes)
                    }
                }
            }
        }

        playback.stopAndRelease()

        withAnimation(.easeOut(duration: 0.18)) {
            dragOffsetY = -56
        }

        deleteTask?.cancel()
        deleteTask = Task {
            try? await Task.sleep(nanoseconds: 190_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled, self.batchID == requestBatchID else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    if deletedIndex < items.count && items[deletedIndex].id == item.id {
                        items.remove(at: deletedIndex)
                    } else if let idx = items.firstIndex(where: { $0.id == item.id }) {
                        items.remove(at: idx)
                    }
                    currentIndex = min(max(currentIndex, 0), items.count)
                    dragOffsetY = 0
                    isDeletingTransition = false
                    deleteTask = nil
                }
                activateCurrentIndexIfNeeded()
            }
        }
    }

    private func undoLastDelete() {
        guard !isTransitioningPage, !isDeletingTransition, let entry = undoStack.popLast() else { return }
        transitionTask?.cancel()
        deleteTask?.cancel()
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        resetInteractionState(cancelScrub: true)
        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)

        trashStore.remove(id: entry.item.id)
        deletedIDsInBatch.remove(entry.item.id)

        let refreshedItem: MediaItem?
        if flightPackService.isFlightModeActive {
            refreshedItem = flightPackService.videoItems(in: photoService).first(where: { $0.id == entry.item.id })
                ?? photoService.fetchMediaItems(byLocalIdentifiers: [entry.item.id]).first
        } else {
            refreshedItem = photoService.fetchMediaItems(byLocalIdentifiers: [entry.item.id]).first
        }
        guard let itemToRestore = refreshedItem else {
            showToast("该视频已不在相册中")
            return
        }

        playback.pauseForTransition()

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let existingIndex = items.firstIndex(where: { $0.id == itemToRestore.id }) {
                currentIndex = existingIndex
            } else {
                let targetIndex = min(max(entry.index, 0), items.count)
                items.insert(itemToRestore, at: targetIndex)
                currentIndex = targetIndex
            }
            dragOffsetY = 0
        }

        activateCurrentIndexIfNeeded()
        showToast("已撤销删除")
    }

    private func reconcileWithPhotoLibrary() {
        if items.isEmpty {
            if !flightPackService.isFlightModeActive
                && !batchStartedWithItems
                && !isPreparingBatch
                && isActiveTab
                && !isSuspendedByModal
                && !hasActiveFilter
                && !hasActiveExclusions
                && photoService.countAssets(in: .videos) > 0 {
                loadNewBatch(clearSavedSession: false)
            }
            return
        }

        let ids = items.map(\.id)
        let existingItems = photoService.fetchMediaItems(byLocalIdentifiers: ids)
        let existingByID = Dictionary(
            existingItems.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let previousActiveID = currentItem?.id

        var removedBeforeCurrent = 0
        var updated: [MediaItem] = []
        updated.reserveCapacity(items.count)
        for (idx, item) in items.enumerated() {
            if let fresh = existingByID[item.id] {
                if favoriteInFlightIDs.contains(item.id) {
                    updated.append(fresh.withFavorite(item.isFavorite))
                } else {
                    updated.append(fresh)
                }
            } else if idx < currentIndex {
                removedBeforeCurrent += 1
            }
        }

        if updated.count != items.count {
            transitionTask?.cancel()
            transitionTask = nil
            deleteTask?.cancel()
            deleteTask = nil
            resetInteractionAndTransitionState(cancelScrub: true)

            let nextIndex: Int
            if let previousActiveID, let relocated = updated.firstIndex(where: { $0.id == previousActiveID }) {
                nextIndex = relocated
            } else {
                nextIndex = min(max(currentIndex - removedBeforeCurrent, 0), updated.count)
            }

            items = updated
            currentIndex = nextIndex

            let undoIDs = undoStack.map(\.item.id)
            let validUndoIDs = Set(photoService.fetchMediaItems(byLocalIdentifiers: undoIDs).map(\.id))
            undoStack.removeAll { !validUndoIDs.contains($0.item.id) }
            deletedIDsInBatch = deletedIDsInBatch.intersection(trashStore.idSet)

            let newActiveID = currentItem?.id
            if newActiveID == nil || newActiveID != previousActiveID {
                playback.stopAndRelease()
                activateCurrentIndexIfNeeded()
            } else {
                trimThumbnailCache()
            }
        } else {
            items = updated
        }
    }

    private func cancelPendingTasks() {
        transitionTask?.cancel()
        transitionTask = nil
        deleteTask?.cancel()
        deleteTask = nil
        shareTask?.cancel()
        shareTask = nil
        batchLoadTask?.cancel()
        batchLoadTask = nil
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
        badgeTask?.cancel()
        badgeTask = nil
    }

    private func resetInteractionState(cancelScrub: Bool) {
        if isScrubDragging || scrubPreviewProgress != 0 {
            isScrubDragging = false
            scrubPreviewProgress = 0
        }
        if cancelScrub {
            playback.cancelScrubbing()
        }
    }

    private func currentWindowSafeAreaInsets() -> UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = activeScene?.windows.first(where: \.isKeyWindow) ?? activeScene?.windows.first
        return window?.safeAreaInsets ?? .zero
    }

    private func resetInteractionAndTransitionState(cancelScrub: Bool) {
        resetInteractionState(cancelScrub: cancelScrub)
        isTransitioningPage = false
        isDeletingTransition = false
        dragOffsetY = 0
    }

    // MARK: - Media Helpers

    private func loadThumbnailIfNeeded(for item: MediaItem, viewSize: CGSize) async {
        guard thumbnails[item.id] == nil else { return }

        if flightPackService.isFlightModeActive || flightPackService.containsEntry(id: item.id) {
            if let localImage = await flightPackService.loadLocalImage(for: item.id) {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard !Task.isCancelled,
                          items.contains(where: { $0.id == item.id }) else { return }
                    thumbnails[item.id] = localImage
                }
                return
            }
            if flightPackService.isFlightModeActive {
                return
            }
        }

        let scale = displayScale > 0 ? displayScale : 2.0
        let targetSize = CGSize(
            width: min(max(viewSize.width * scale, 540), 1290),
            height: min(max(viewSize.height * scale, 960), 2796)
        )
        guard !Task.isCancelled else { return }
        let permittedNetwork = allowNetwork(for: item)
        if let image = await photoService.requestImage(
            for: item.asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            allowNetwork: permittedNetwork
        ) {
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled,
                      items.contains(where: { $0.id == item.id }) else { return }
                if permittedNetwork && !flightPackService.isFlightModeActive {
                    photoService.markAssetLocallyAvailable(item.id)
                    cloudOnlyMap[item.id] = false
                }
                thumbnails[item.id] = image
            }
        }
    }

    private func loadBadgesIfNeeded(for item: MediaItem) {
        if flightPackService.isFlightModeActive {
            if item.estimatedBytes <= 0, let cachedBytes = flightPackService.cachedOriginalBytes(for: item.id), cachedBytes > 0 {
                if let idx = items.firstIndex(where: { $0.id == item.id }) {
                    items[idx] = items[idx].withEstimatedBytes(cachedBytes)
                }
            }
            return
        }

        let needsSize = settingsStore.featureFlags.showFileSizeBadge && item.estimatedBytes <= 0
        let needsCloud = settingsStore.featureFlags.showICloudBadge && cloudOnlyMap[item.id] == nil
        guard needsSize || needsCloud else { return }

        badgeTask?.cancel()
        let requestBatchID = batchID
        let targetID = item.id
        let asset = item.asset

        badgeTask = Task {
            if needsCloud {
                let cloudOnly = await MainActor.run { photoService.isAssetInCloudOnly(asset) }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.batchID == requestBatchID else { return }
                    self.cloudOnlyMap[targetID] = cloudOnly
                }
            }

            if needsSize {
                let bytes = await photoService.estimateFileSize(for: asset)
                guard !Task.isCancelled, bytes > 0 else { return }
                await MainActor.run {
                    guard self.batchID == requestBatchID else { return }
                    if let idx = self.items.firstIndex(where: { $0.id == targetID }) {
                        self.items[idx] = self.items[idx].withEstimatedBytes(bytes)
                    }
                    if self.detailItem?.id == targetID {
                        self.detailItem = self.detailItem?.withEstimatedBytes(bytes)
                    }
                }
            }
        }
    }

    private func trimThumbnailCache() {
        var keepIDs = Set<String>()
        for offset in -1...1 {
            let idx = currentIndex + offset
            if idx >= 0, idx < items.count {
                keepIDs.insert(items[idx].id)
            }
        }
        thumbnails = thumbnails.filter { keepIDs.contains($0.key) }
    }

    private func resolveLocationIfNeeded(for item: MediaItem) {
        if resolvedLocations[item.id] == nil, let cached = flightPackService.cachedLocation(for: item.id) {
            resolvedLocations[item.id] = cached
            return
        }
        guard !flightPackService.isFlightModeActive else { return }

        guard resolvedLocations[item.id] == nil,
              !locationLookupInFlight.contains(item.id),
              let location = item.asset.location else {
            return
        }

        locationLookupInFlight.insert(item.id)
        let itemID = item.id
        Task {
            let resolved = await LocationGeocoderService.shared.resolve(location: location)
            await MainActor.run {
                locationLookupInFlight.remove(itemID)
                if let resolved {
                    resolvedLocations[itemID] = resolved
                }
            }
        }
    }

    private func showPlayIndicator(icon: String) {
        playIndicatorTask?.cancel()
        playIndicatorIcon = icon
        withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
            showTransientPlayIndicator = true
        }
        playIndicatorTask = Task {
            try? await Task.sleep(nanoseconds: 680_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) {
                    showTransientPlayIndicator = false
                }
            }
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }
}

// MARK: - Private Types

private struct UndoEntry {
    let item: MediaItem
    let index: Int
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct AlbumPickerTarget: Identifiable {
    let id: String
}
