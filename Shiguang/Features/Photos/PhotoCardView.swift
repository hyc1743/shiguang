import Photos
import SwiftUI
import UIKit

enum CardDragDirection {
    case none
    case up
    case down
    case left
    case right
}

struct CardDragFeedback: Equatable {
    var direction: CardDragDirection = .none
    var progress: CGFloat = 0

    static let idle = CardDragFeedback()
}

/// Pure, ultra-lightweight edge-to-edge full-screen photo slot.
/// Zero buttons, zero metadata clutter, zero live blur, zero per-drag GeometryReader.
struct PhotoCardView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var flightPackService: FlightPackService
    @EnvironmentObject private var settingsStore: SettingsStore

    let item: MediaItem
    let cached: PhotoDeckImageCache.CachedPhoto?
    let isFailed: Bool
    let isDataSaverBlocked: Bool
    let isTopCard: Bool
    let stageSize: CGSize
    let displayScale: CGFloat
    let isLivePlaybackAllowed: Bool
    let liveStopSignal: UUID?
    let heartBurstTrigger: UUID?
    let onRetry: (Bool) -> Void
    let onLivePhotoUnavailable: (Bool) -> Void
    let onFlightLiveUnavailable: () -> Void

    @State private var livePhoto: PHLivePhoto?
    @State private var localLiveVideoURL: URL?
    @State private var isLoadingLivePhoto: Bool = false
    @State private var activePlayToken: UUID?
    @State private var isShowingLiveOverlay: Bool = false
    @State private var liveTask: Task<Void, Never>?

    @GestureState private var isLiveLongPressing: Bool = false
    @State private var suppressTapAfterLiveLongPress: Bool = false
    @State private var tapSuppressResetTask: Task<Void, Never>?

    var onSingleTapImage: () -> Void = {}
    var onDoubleTapImage: () -> Void = {}

    private var prefersContainedDisplay: Bool {
        if item.category == .screenshots {
            return true
        }
        if let cached {
            return cached.isLandscapeOrSquare
        }
        return item.aspectRatio > 0.85
    }

    var body: some View {
        ZStack {
            Color.black

            if let cached {
                if prefersContainedDisplay {
                    if let backdrop = cached.backdrop {
                        Image(uiImage: backdrop)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(width: stageSize.width, height: stageSize.height)
                            .clipped()
                    }

                    Image(uiImage: cached.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: stageSize.width, height: stageSize.height)
                } else {
                    Image(uiImage: cached.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: stageSize.width, height: stageSize.height)
                        .clipped()
                }
            } else if isFailed {
                VStack(spacing: 12) {
                    Image(systemName: isDataSaverBlocked ? "icloud.and.arrow.down" : "icloud.slash")
                        .font(.system(size: 36, weight: .light))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text(isDataSaverBlocked ? "省流量模式 · 未自动下载" : "加载失败，轻点重试")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    if isDataSaverBlocked {
                        Text("轻点仅下载此原图")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(DesignTokens.accentBlue)
                    }
                }
                .frame(width: stageSize.width, height: stageSize.height)
                .contentShape(Rectangle())
                .onTapGesture {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    onRetry(isDataSaverBlocked)
                }
            } else if isTopCard {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white.opacity(0.5)))
            }

            if isTopCard && isShowingLiveOverlay, let playToken = activePlayToken {
                if let localLiveVideoURL {
                    LocalLiveVideoView(
                        videoURL: localLiveVideoURL,
                        playToken: playToken,
                        useFillGravity: !prefersContainedDisplay,
                        onPlaybackEnded: { endedToken in
                            guard activePlayToken == endedToken else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                isShowingLiveOverlay = false
                                activePlayToken = nil
                            }
                        }
                    )
                    .id(playToken)
                    .frame(width: stageSize.width, height: stageSize.height)
                    .transition(.opacity)
                } else if let livePhoto {
                    LivePhotoView(
                        livePhoto: livePhoto,
                        playToken: playToken,
                        onPlaybackEnded: { endedToken in
                            guard activePlayToken == endedToken else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                isShowingLiveOverlay = false
                                activePlayToken = nil
                            }
                        }
                    )
                    .id(playToken)
                    .frame(width: stageSize.width, height: stageSize.height)
                    .transition(.opacity)
                }
            }

            if isTopCard && isLoadingLivePhoto {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(0.85)
                    .allowsHitTesting(false)
            }

            if isTopCard {
                HeartBurstOverlay(triggerID: heartBurstTrigger)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: stageSize.width, height: stageSize.height)
        .clipped()
        .contentShape(Rectangle())
        .photoCardTapAndLiveGestures(
            enabled: isTopCard && cached != nil,
            liveEnabled: isTopCard && item.isLivePhoto && isLivePlaybackAllowed && cached != nil,
            isPressing: $isLiveLongPressing,
            onDoubleTap: {
                suppressTapAfterLiveLongPress = false
                onDoubleTapImage()
            },
            onSingleTap: {
                if suppressTapAfterLiveLongPress {
                    suppressTapAfterLiveLongPress = false
                    return
                }
                onSingleTapImage()
            }
        )
        .onChange(of: isLiveLongPressing) { pressing in
            guard isTopCard && item.isLivePhoto else { return }
            if pressing {
                guard isLivePlaybackAllowed else { return }
                tapSuppressResetTask?.cancel()
                suppressTapAfterLiveLongPress = true
                HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                startLivePhotoPlayback()
            } else if suppressTapAfterLiveLongPress {
                tapSuppressResetTask?.cancel()
                tapSuppressResetTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard !Task.isCancelled else { return }
                    suppressTapAfterLiveLongPress = false
                }
            }
        }
        .onChange(of: isLivePlaybackAllowed) { allowed in
            if !allowed {
                stopLivePhotoPlayback()
            }
        }
        .onChange(of: liveStopSignal) { _ in
            stopLivePhotoPlayback()
        }
        .onChange(of: item.id) { _ in
            stopLivePhotoPlayback()
            livePhoto = nil
            localLiveVideoURL = nil
        }
        .onDisappear {
            stopLivePhotoPlayback()
        }
    }

    private func startLivePhotoPlayback() {
        guard isTopCard, item.isLivePhoto, isLivePlaybackAllowed else { return }
        liveTask?.cancel()
        let currentID = item.id
        let asset = item.asset

        if flightPackService.isFlightModeActive || flightPackService.hasCachedLiveVideo(for: currentID) {
            if let cachedURL = flightPackService.localLiveVideoURL(for: currentID) {
                localLiveVideoURL = cachedURL
                withAnimation(.easeIn(duration: 0.14)) {
                    isShowingLiveOverlay = true
                }
                activePlayToken = UUID()
                return
            }
            if flightPackService.isFlightModeActive {
                onFlightLiveUnavailable()
                return
            }
        }

        if livePhoto != nil {
            localLiveVideoURL = nil
            withAnimation(.easeIn(duration: 0.14)) {
                isShowingLiveOverlay = true
            }
            activePlayToken = UUID()
            return
        }

        isLoadingLivePhoto = true
        let allowNetwork = !flightPackService.isFlightModeActive && !settingsStore.featureFlags.dataSaverMode
        let safeScale = (displayScale.isFinite && displayScale > 0) ? displayScale : 3.0
        let safeHeight = (stageSize.height.isFinite && stageSize.height > 0) ? stageSize.height : 844
        let maxDim = min(max(safeHeight * safeScale * 0.72, 720), 1600)

        liveTask = Task { @MainActor in
            let fetched = await photoService.requestLivePhoto(
                for: asset,
                targetSize: CGSize(width: maxDim, height: maxDim),
                allowNetwork: allowNetwork
            )
            guard !Task.isCancelled, item.id == currentID, isTopCard, isLivePlaybackAllowed else {
                if item.id == currentID {
                    isLoadingLivePhoto = false
                }
                return
            }
            isLoadingLivePhoto = false
            guard let fetched else {
                onLivePhotoUnavailable(!allowNetwork)
                return
            }
            localLiveVideoURL = nil
            livePhoto = fetched
            withAnimation(.easeIn(duration: 0.14)) {
                isShowingLiveOverlay = true
            }
            activePlayToken = UUID()
        }
    }

    private func stopLivePhotoPlayback() {
        liveTask?.cancel()
        liveTask = nil
        tapSuppressResetTask?.cancel()
        tapSuppressResetTask = nil
        suppressTapAfterLiveLongPress = false
        isLoadingLivePhoto = false
        activePlayToken = nil
        isShowingLiveOverlay = false
    }
}

private extension View {
    @ViewBuilder
    func photoCardTapAndLiveGestures(
        enabled: Bool,
        liveEnabled: Bool,
        isPressing: GestureState<Bool>,
        onDoubleTap: @escaping () -> Void,
        onSingleTap: @escaping () -> Void
    ) -> some View {
        if enabled {
            self
                .gesture(
                    TapGesture(count: 2)
                        .exclusively(before: TapGesture(count: 1))
                        .onEnded { result in
                            switch result {
                            case .first:
                                onDoubleTap()
                            case .second:
                                onSingleTap()
                            }
                        }
                )
                .livePhotoLongPressModifier(enabled: liveEnabled, isPressing: isPressing)
        } else {
            self
        }
    }

    @ViewBuilder
    func livePhotoLongPressModifier(
        enabled: Bool,
        isPressing: GestureState<Bool>
    ) -> some View {
        if enabled {
            self.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.32, maximumDistance: 14)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                    .updating(isPressing) { value, state, _ in
                        if case .second(true, _) = value {
                            state = true
                        }
                    }
            )
        } else {
            self
        }
    }
}
