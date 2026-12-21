import AVFoundation
import Photos
import SwiftUI
import UIKit

struct VideoFeedView: View {
    let isActiveTab: Bool
    let onOpenBatchSize: () -> Void
    let onOpenTrashSummary: (String) -> Void

    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var statsStore: StatsStore
    @EnvironmentObject private var seenStore: SeenHistoryStore
    @EnvironmentObject private var trashStore: PendingTrashStore
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var playback = VideoPlaybackController()

    @State private var items: [MediaItem] = []
    @State private var currentIndex: Int = 0
    @State private var hasLoadedBatch: Bool = false
    @State private var batchStartedWithItems: Bool = false
    @State private var dragOffsetY: CGFloat = 0
    @State private var isTransitioningPage: Bool = false
    @State private var isDeletingTransition: Bool = false

    @State private var thumbnails: [String: UIImage] = [:]
    @State private var resolvedLocations: [String: ResolvedLocation] = [:]
    @State private var locationLookupInFlight: Set<String> = []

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
        onOpenBatchSize: @escaping () -> Void,
        onOpenTrashSummary: @escaping (String) -> Void
    ) {
        self.isActiveTab = isActiveTab
        self.onOpenBatchSize = onOpenBatchSize
        self.onOpenTrashSummary = onOpenTrashSummary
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

    private var shouldPlayActiveVideo: Bool {
        isActiveTab
            && scenePhase == .active
            && detailItem == nil
            && sharePayload == nil
            && currentItem != nil
    }

    var body: some View {
        ZStack {
            DesignTokens.canvasBackground
                .ignoresSafeArea()

            if isShowingEmptyLibrary {
                emptyLibraryView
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
            if isActiveTab {
                if !hasLoadedBatch {
                    loadNewBatch()
                } else {
                    syncPlaybackAllowance()
                    activateCurrentIndexIfNeeded()
                }
            } else {
                playback.setCanAutoPlay(false)
            }
        }
        .onDisappear {
            playIndicatorTask?.cancel()
            toastTask?.cancel()
            playback.stopAndRelease()
        }
        .onChange(of: isActiveTab) { active in
            if active {
                AudioSessionService.configureAmbient()
                if !hasLoadedBatch {
                    loadNewBatch()
                } else {
                    syncPlaybackAllowance()
                    activateCurrentIndexIfNeeded()
                }
            } else {
                playback.setCanAutoPlay(false)
                playback.pauseForTransition()
            }
        }
        .onChange(of: scenePhase) { _ in
            syncPlaybackAllowance()
        }
        .onChange(of: detailItem != nil) { _ in
            syncPlaybackAllowance()
        }
        .onChange(of: sharePayload != nil) { _ in
            syncPlaybackAllowance()
        }
        .onChange(of: settingsStore.videoStartsMuted) { muted in
            playback.setMuted(muted)
        }
        .onChange(of: settingsStore.videoBatchSize) { newSize in
            guard hasLoadedBatch else { return }
            if isShowingEmptyLibrary || isShowingCompletion || (currentIndex == 0 && viewedIDsInBatch.count <= 1) {
                loadNewBatch()
            } else {
                showToast("下次抽取将使用每组 \(newSize) 个视频")
            }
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
                    completionCardView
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
                    completionCardView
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
        let gravity = VideoPlayerLayerView.preferredGravity(for: item)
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

            // Single active AVPlayerLayer rendered ONLY on the current slot (zero ghost audio).
            if isCurrent {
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
        .task(id: "\(item.id)-\(Int(pageSize.width))") {
            await loadThumbnailIfNeeded(for: item, viewSize: pageSize)
        }
    }

    private func retryOverlay(for item: MediaItem) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(.white.opacity(0.9))

            Text("视频暂无法播放，请检查网络或稍后重试")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)

            Button {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                playback.loadAndPlay(item: item, using: photoService, forceReload: true)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                    Text("重新加载")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(DesignTokens.accentIndigo)
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background(Color.black.opacity(0.58))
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

    private var topBar: some View {
        HStack(spacing: 12) {
            // Left: batch menu button
            Menu {
                Button {
                    HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                    loadNewBatch()
                } label: {
                    Label("重新抽取一批", systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    onOpenBatchSize()
                } label: {
                    Label("调整每组数量", systemImage: "slider.horizontal.3")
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

            // Right: pending trash pill when non-empty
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
            } else {
                // Keep center progress bar balanced.
                Color.clear
                    .frame(width: 40, height: 40)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: trashStore.count)
    }

    private func metadataOverlay(for item: MediaItem) -> some View {
        let displayDuration = playback.activeAssetID == item.id && playback.duration > 0
            ? playback.duration
            : item.duration
        let locationText = resolvedLocations[item.id]?.shortText

        return Button {
            HapticService.selection(enabled: settingsStore.hapticsEnabled)
            detailItem = item
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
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

            // Share
            Button {
                shareVideo(item: item)
            } label: {
                VStack(spacing: 4) {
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

                    Text("分享")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.88))
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                }
            }
            .buttonStyle(.plain)
            .disabled(isExportingShare)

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
        let totalDuration = playback.activeAssetID == item.id && playback.duration > 0
            ? playback.duration
            : max(item.duration, 0)
        let shownProgress = isScrubDragging
            ? scrubPreviewProgress
            : (playback.activeAssetID == item.id ? playback.progress : 0)
        let shownElapsed = shownProgress * totalDuration

        return VStack(spacing: 8) {
            if isScrubDragging && totalDuration > 0 && playback.player != nil && playback.activeAssetID == item.id {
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
                let width = max(barProxy.size.width, 1)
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
                            guard totalDuration > 0,
                                  playback.activeAssetID == item.id,
                                  playback.player != nil else { return }
                            let fraction = min(max(Double(value.location.x / width), 0), 1)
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
                            let fraction = min(max(Double(value.location.x / width), 0), 1)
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
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(DesignTokens.glassFill)
                    .frame(width: 78, height: 78)
                    .overlay(Circle().stroke(DesignTokens.glassBorder, lineWidth: 1))
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(DesignTokens.textSecondary)
            }

            VStack(spacing: 6) {
                Text("相册里还没有视频")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(DesignTokens.textPrimary)
                Text("录制或导入视频后，即可在这里像刷短视频一样轻松回顾与清理。")
                    .font(.system(size: 14))
                    .foregroundColor(DesignTokens.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            Button {
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                loadNewBatch()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                    Text("重新检查")
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(DesignTokens.accentIndigo)
                .clipShape(Capsule())
            }
        }
        .padding(28)
        .padding(.bottom, tabBarClearance)
    }

    private var completionCardView: some View {
        ZStack {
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

            VStack(spacing: 24) {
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
                        loadNewBatch()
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
            .padding(.bottom, tabBarClearance + 16)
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
        isTransitioningPage = true
        playback.pauseForTransition()

        withAnimation(.easeOut(duration: 0.2)) {
            dragOffsetY = direction * pageHeight
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                currentIndex = targetIndex
                dragOffsetY = 0
                isTransitioningPage = false
            }
            activateCurrentIndexIfNeeded()
        }
    }

    // MARK: - Feed Lifecycle & Actions

    private func loadNewBatch() {
        playback.stopAndRelease()
        let batch = photoService.sampleBatch(
            category: .videos,
            size: settingsStore.videoBatchSize,
            seenIDs: seenStore.seenIDs,
            prioritizeUnseen: settingsStore.prioritizeUnseen,
            excluding: trashStore.idSet
        )

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            items = batch
            currentIndex = 0
            dragOffsetY = 0
            isTransitioningPage = false
            isDeletingTransition = false
            undoStack.removeAll()
            viewedIDsInBatch.removeAll()
            favoritedIDsInBatch.removeAll()
            deletedIDsInBatch.removeAll()
            thumbnails.removeAll()
            batchStartedWithItems = !batch.isEmpty
            hasLoadedBatch = true
        }

        if isActiveTab {
            activateCurrentIndexIfNeeded()
        }
    }

    private func activateCurrentIndexIfNeeded() {
        syncPlaybackAllowance()
        trimThumbnailCache()

        guard let item = currentItem else {
            playback.stopAndRelease()
            return
        }

        guard isActiveTab else {
            playback.setCanAutoPlay(false)
            return
        }

        playback.loadAndPlay(item: item, using: photoService)
        let nextItem = (currentIndex + 1 < items.count) ? items[currentIndex + 1] : nil
        playback.prefetchNext(item: nextItem, using: photoService)

        if !viewedIDsInBatch.contains(item.id) {
            viewedIDsInBatch.insert(item.id)
            statsStore.recordViewed(bucket: .video)
            seenStore.markSeen(item.id)
        }

        resolveLocationIfNeeded(for: item)
    }

    private func syncPlaybackAllowance() {
        playback.setCanAutoPlay(shouldPlayActiveVideo)
    }

    private func handleSingleTapPlayPause(item: MediaItem) {
        guard playback.activeAssetID == item.id else { return }
        if playback.loadFailed {
            playback.loadAndPlay(item: item, using: photoService, forceReload: true)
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
        updateItemFavoriteState(id: item.id, isFavorite: targetFavorite)

        Task {
            do {
                try await photoService.setFavorite(targetFavorite, for: item.asset)
            } catch {
                await MainActor.run {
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
        isExportingShare = true

        Task {
            let exported = await photoService.requestShareItems(for: item.asset)
            await MainActor.run {
                isExportingShare = false
                if exported.isEmpty {
                    showToast("视频导出失败，请稍后重试")
                } else {
                    sharePayload = SharePayload(items: exported)
                }
            }
        }
    }

    private func deleteCurrentVideo() {
        guard let item = currentItem, !isDeletingTransition, !isTransitioningPage else { return }
        isDeletingTransition = true
        HapticService.impact(.medium, enabled: settingsStore.hapticsEnabled)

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

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if deletedIndex < items.count && items[deletedIndex].id == item.id {
                    items.remove(at: deletedIndex)
                } else if let idx = items.firstIndex(where: { $0.id == item.id }) {
                    items.remove(at: idx)
                }
                if currentIndex > items.count {
                    currentIndex = items.count
                }
                dragOffsetY = 0
                isDeletingTransition = false
            }
            activateCurrentIndexIfNeeded()
        }
    }

    private func undoLastDelete() {
        guard let entry = undoStack.popLast(), !isTransitioningPage, !isDeletingTransition else { return }
        HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)

        trashStore.remove(id: entry.item.id)
        deletedIDsInBatch.remove(entry.item.id)

        let refreshedItem = photoService.fetchMediaItems(byLocalIdentifiers: [entry.item.id]).first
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
            if !batchStartedWithItems && isActiveTab && photoService.countAssets(in: .videos) > 0 {
                loadNewBatch()
            }
            return
        }

        let ids = items.map(\.id)
        let existingItems = photoService.fetchMediaItems(byLocalIdentifiers: ids)
        let existingByID = Dictionary(uniqueKeysWithValues: existingItems.map { ($0.id, $0) })
        let previousActiveID = currentItem?.id

        var updated: [MediaItem] = []
        updated.reserveCapacity(items.count)
        for item in items {
            if let fresh = existingByID[item.id] {
                if favoriteInFlightIDs.contains(item.id) {
                    updated.append(fresh.withFavorite(item.isFavorite))
                } else {
                    updated.append(fresh)
                }
            }
        }

        let didRemoveActive = previousActiveID.map { existingByID[$0] == nil } ?? false
        if updated.count != items.count {
            items = updated
            if currentIndex > items.count {
                currentIndex = items.count
            }
            let undoIDs = undoStack.map(\.item.id)
            let validUndoIDs = Set(photoService.fetchMediaItems(byLocalIdentifiers: undoIDs).map(\.id))
            undoStack.removeAll { !validUndoIDs.contains($0.item.id) }

            if didRemoveActive {
                playback.stopAndRelease()
                activateCurrentIndexIfNeeded()
            }
        } else {
            items = updated
        }
    }

    // MARK: - Media Helpers

    private func loadThumbnailIfNeeded(for item: MediaItem, viewSize: CGSize) async {
        guard thumbnails[item.id] == nil else { return }
        let scale = UIScreen.main.scale
        let targetSize = CGSize(
            width: min(max(viewSize.width * scale, 540), 1290),
            height: min(max(viewSize.height * scale, 960), 2796)
        )
        guard !Task.isCancelled else { return }
        if let image = await photoService.requestImage(
            for: item.asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            allowNetwork: true
        ) {
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled,
                      items.contains(where: { $0.id == item.id }) else { return }
                thumbnails[item.id] = image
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
