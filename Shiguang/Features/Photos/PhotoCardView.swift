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

struct PhotoCardView: View {
    @EnvironmentObject private var photoService: PhotoLibraryService
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var flightPackService: FlightPackService

    let item: MediaItem
    let isTopCard: Bool
    let isNearTop: Bool
    let canGoBack: Bool
    let canUndo: Bool
    let isQueuedForDelete: Bool
    let isBookmarked: Bool
    let showBookmarkAction: Bool
    let isLivePlaybackAllowed: Bool
    let liveStopSignal: UUID?
    let showICloudBadge: Bool
    let showFileSizeBadge: Bool
    let dataSaverMode: Bool
    let showQuickAlbumArchive: Bool
    let showLiveToStillAction: Bool
    let isConvertingLiveToStill: Bool
    let dragFeedback: CardDragFeedback
    let heartBurstTrigger: UUID?
    let onImageLoaded: (String, UIImage) -> Void
    let onToggleFavorite: () -> Void
    let onToggleBookmark: () -> Void
    let onTapArchiveAlbum: () -> Void
    let onTapConvertLiveToStill: () -> Void
    let onTapDelete: () -> Void
    let onTapUndo: () -> Void
    let onOpenDetail: () -> Void
    let onSingleTapImage: () -> Void
    let onDoubleTapImage: () -> Void
    let onLivePhotoUnavailable: (Bool) -> Void
    var onFlightLiveUnavailable: () -> Void = {}

    @State private var loadedImage: UIImage?
    @State private var loadFailed: Bool = false
    @State private var failedUnderDataSaver: Bool = false
    @State private var allowOneTimeNetwork: Bool = false
    @State private var isInCloudOnly: Bool = false
    @State private var retryToken: Int = 0
    @State private var resolvedLocation: ResolvedLocation?
    @State private var livePhoto: PHLivePhoto?
    @State private var localLiveVideoURL: URL?
    @State private var isLoadingLivePhoto: Bool = false
    @State private var activePlayToken: UUID?
    @State private var isShowingLiveOverlay: Bool = false
    @State private var heartBounce: Bool = false
    @State private var liveTask: Task<Void, Never>?
    @GestureState private var isLiveLongPressing: Bool = false
    @State private var suppressTapAfterLiveLongPress: Bool = false
    @State private var tapSuppressResetTask: Task<Void, Never>?

    private let cardCornerRadius: CGFloat = 28

    private var isOfflineEntry: Bool {
        flightPackService.isFlightModeActive || flightPackService.containsEntry(id: item.id)
    }

    private var effectiveEstimatedBytes: Int64 {
        if let cached = flightPackService.cachedOriginalBytes(for: item.id), cached > 0 {
            return cached
        }
        return item.estimatedBytes
    }

    private var prefersContainedDisplay: Bool {
        let ratio: CGFloat
        if let image = loadedImage, image.size.height > 0, image.size.width > 0 {
            ratio = image.size.width / image.size.height
        } else {
            ratio = item.aspectRatio
        }
        return item.category == .screenshots || ratio > 1.18 || ratio < 0.48
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let targetPixelSize = computeTargetPixelSize(for: size)

            ZStack {
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .fill(DesignTokens.surface)

                cardMediaContent(size: size)

                if isTopCard && isShowingLiveOverlay, let playToken = activePlayToken {
                    if let localLiveVideoURL {
                        LocalLiveVideoView(
                            videoURL: localLiveVideoURL,
                            playToken: playToken,
                            useFillGravity: !prefersContainedDisplay,
                            onPlaybackEnded: { endedToken in
                                guard activePlayToken == endedToken else { return }
                                withAnimation(.easeOut(duration: 0.22)) {
                                    isShowingLiveOverlay = false
                                    activePlayToken = nil
                                }
                            }
                        )
                        .id(playToken)
                        .frame(width: size.width, height: size.height)
                        .background(Color.black.opacity(0.28))
                        .transition(.opacity)
                    } else if let livePhoto {
                        LivePhotoView(
                            livePhoto: livePhoto,
                            playToken: playToken,
                            onPlaybackEnded: { endedToken in
                                guard activePlayToken == endedToken else { return }
                                withAnimation(.easeOut(duration: 0.22)) {
                                    isShowingLiveOverlay = false
                                    activePlayToken = nil
                                }
                            }
                        )
                        .id(playToken)
                        .frame(width: size.width, height: size.height)
                        .background(Color.black.opacity(0.28))
                        .transition(.opacity)
                    }
                }

                // Subtle top & bottom gradient scrims for crisp readability.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.24), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 80)

                    Spacer(minLength: 0)

                    LinearGradient(
                        colors: [
                            Color.clear,
                            Color.black.opacity(0.22),
                            Color.black.opacity(0.68)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 175)
                }
                .allowsHitTesting(false)

                if isTopCard {
                    dragStatusOverlay
                        .allowsHitTesting(false)
                }

                let shouldShowCloudBadge = showICloudBadge && isInCloudOnly && !isOfflineEntry
                let shouldShowSizeBadge = showFileSizeBadge && effectiveEstimatedBytes > 0
                if isTopCard && (isQueuedForDelete || shouldShowCloudBadge || shouldShowSizeBadge) {
                    VStack {
                        HStack(spacing: 6) {
                            if isQueuedForDelete {
                                HStack(spacing: 4) {
                                    Image(systemName: "trash.fill")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("待删")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .fill(DesignTokens.destructiveRed.opacity(0.88))
                                        .overlay(
                                            Capsule()
                                                .stroke(Color.white.opacity(0.28), lineWidth: 0.7)
                                        )
                                )
                            }

                            if shouldShowCloudBadge {
                                HStack(spacing: 3) {
                                    Image(systemName: "icloud")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("iCloud")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundColor(.white.opacity(0.92))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .glassCapsule()
                            }

                            if shouldShowSizeBadge {
                                Text(Formatters.formatBytes(effectiveEstimatedBytes))
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundColor(.white.opacity(0.92))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .glassCapsule()
                            }

                            Spacer()
                        }
                        .padding(.top, 14)
                        .padding(.horizontal, 14)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                if isTopCard && isLoadingLivePhoto {
                    VStack {
                        HStack(spacing: 6) {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                .scaleEffect(0.75)
                            Text("正在加载实况")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassCapsule()
                        .padding(.top, 16)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                } else if isTopCard && isShowingLiveOverlay {
                    VStack {
                        HStack(spacing: 5) {
                            Image(systemName: "livephoto")
                                .font(.system(size: 12, weight: .semibold))
                            Text("实况播放中")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.5))
                                .overlay(
                                    Capsule()
                                        .stroke(Color.white.opacity(0.32), lineWidth: 0.75)
                                )
                        )
                        .padding(.top, 16)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Bottom metadata & right-side thumb actions.
                if isTopCard || isNearTop {
                    cardFooterOverlay
                        .opacity(isTopCard ? 1 : 0.72)
                        .allowsHitTesting(isTopCard)
                }

                if isTopCard {
                    HeartBurstOverlay(triggerID: heartBurstTrigger)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .stroke(DesignTokens.glassBorder.opacity(isTopCard ? 0.9 : 0.45), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(isTopCard ? 0.48 : 0.28), radius: isTopCard ? 26 : 14, x: 0, y: isTopCard ? 16 : 8)
            .task(id: "\(item.id)-\(retryToken)-\(dataSaverMode)-\(flightPackService.isFlightModeActive)") {
                await loadCardImage(targetPixelSize: targetPixelSize)
            }
            .task(id: "\(item.id)-\(isTopCard || isNearTop)-\(showICloudBadge || dataSaverMode)-\(flightPackService.isFlightModeActive)") {
                guard isTopCard || isNearTop else { return }
                if !isOfflineEntry && (showICloudBadge || dataSaverMode) {
                    isInCloudOnly = photoService.isAssetInCloudOnly(item.asset)
                } else {
                    isInCloudOnly = false
                }
                await loadLocation()
            }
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
                loadedImage = nil
                retryToken = 0
                livePhoto = nil
                localLiveVideoURL = nil
                resolvedLocation = nil
                loadFailed = false
                failedUnderDataSaver = false
                allowOneTimeNetwork = false
                isInCloudOnly = false
            }
            .onDisappear {
                stopLivePhotoPlayback()
            }
        }
    }

    @ViewBuilder
    private func cardMediaContent(size: CGSize) -> some View {
        ZStack {
            if let image = loadedImage {
                ZStack {
                    if prefersContainedDisplay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .blur(radius: 26)
                            .opacity(0.45)
                            .scaleEffect(1.12)
                            .clipped()

                        Color.black.opacity(0.24)

                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: size.width, height: size.height)
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .clipped()
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    TapGesture(count: 2)
                        .exclusively(before: TapGesture(count: 1))
                        .onEnded { result in
                            guard isTopCard else { return }
                            switch result {
                            case .first:
                                suppressTapAfterLiveLongPress = false
                                onDoubleTapImage()
                            case .second:
                                if suppressTapAfterLiveLongPress {
                                    suppressTapAfterLiveLongPress = false
                                    return
                                }
                                onSingleTapImage()
                            }
                        }
                )
                .livePhotoMediaLongPress(
                    enabled: isTopCard && item.isLivePhoto && isLivePlaybackAllowed,
                    isPressing: $isLiveLongPressing
                )
            } else if loadFailed {
                VStack(spacing: 12) {
                    Image(systemName: failedUnderDataSaver ? "icloud.and.arrow.down" : "icloud.slash")
                        .font(.system(size: 38, weight: .light))
                        .foregroundColor(DesignTokens.textSecondary)
                    Text(failedUnderDataSaver ? "省流量模式 · 未自动下载" : "加载失败，轻点重试")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(DesignTokens.textSecondary)
                    if failedUnderDataSaver {
                        Text("轻点仅下载此原图")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(DesignTokens.accentBlue)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    HapticService.selection(enabled: settingsStore.hapticsEnabled)
                    if failedUnderDataSaver {
                        allowOneTimeNetwork = true
                    }
                    failedUnderDataSaver = false
                    loadFailed = false
                    retryToken &+= 1
                }
            } else {
                ZStack {
                    LinearGradient(
                        colors: [DesignTokens.surfaceElevated, DesignTokens.surface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white.opacity(0.6)))
                }
            }
        }
    }

    private var cardFooterOverlay: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.relativeDateText)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(DesignTokens.textPrimary)
                        .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onOpenDetail()
                        }

                    if item.isLivePhoto {
                        Button {
                            guard isTopCard, isLivePlaybackAllowed else { return }
                            HapticService.impact(.light, enabled: settingsStore.hapticsEnabled)
                            startLivePhotoPlayback()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "livephoto")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("实况")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("播放实况照片")

                        if isTopCard && showLiveToStillAction && !isQueuedForDelete {
                            Button {
                                onTapConvertLiveToStill()
                            } label: {
                                HStack(spacing: 3) {
                                    if isConvertingLiveToStill {
                                        ProgressView()
                                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                            .scaleEffect(0.55)
                                    } else {
                                        Image(systemName: "photo")
                                            .font(.system(size: 9, weight: .semibold))
                                    }
                                    Text("转静态")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundColor(.white.opacity(0.95))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(DesignTokens.accentIndigo.opacity(0.55)))
                                .overlay(Capsule().stroke(Color.white.opacity(0.26), lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                            .disabled(isConvertingLiveToStill)
                            .accessibilityLabel("将此实况照片安全转为静态")
                        }
                    } else if item.category == .animated {
                        Text("动图")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.45)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.6))
                    }
                }

                Button {
                    onOpenDetail()
                } label: {
                    HStack(spacing: 4) {
                        if let locationText = resolvedLocation?.shortText, !locationText.isEmpty {
                            Image(systemName: "location.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(DesignTokens.textSecondary)
                            Text(locationText)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(DesignTokens.textSecondary)
                                .lineLimit(1)
                        } else {
                            Text("查看拍摄详情")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(DesignTokens.textSecondary)
                        }
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(DesignTokens.textSecondary)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看照片详情，\(item.relativeDateText)")
            }

            Spacer(minLength: 8)

            VStack(spacing: 12) {
                Button {
                    triggerHeartBounce()
                    onToggleFavorite()
                } label: {
                    Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(item.isFavorite ? DesignTokens.favoriteRed : .white)
                        .scaleEffect(heartBounce ? 1.24 : 1.0)
                        .glassCircle(size: 42)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏照片")

                if showBookmarkAction {
                    Button {
                        onToggleBookmark()
                    } label: {
                        Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(isBookmarked ? Color(hex: 0xFFB84D) : .white)
                            .glassCircle(size: 42)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isBookmarked ? "取消待定标记" : "标记为待定")
                }

                if showQuickAlbumArchive {
                    Button {
                        onTapArchiveAlbum()
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                            .glassCircle(size: 42)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("加入相册归档")
                }

                Button {
                    onTapDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .glassCircle(size: 42)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("加入待删")

                Button {
                    onTapUndo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white.opacity(canUndo ? 1.0 : 0.35))
                        .glassCircle(size: 42)
                }
                .buttonStyle(.plain)
                .disabled(!canUndo)
                .accessibilityLabel("撤销上一步")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var dragStatusOverlay: some View {
        let p = min(1, max(0, dragFeedback.progress))

        ZStack {
            switch dragFeedback.direction {
            case .up:
                DesignTokens.destructiveRed
                    .opacity(0.28 * p)
                    .ignoresSafeArea()

                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text(p >= 0.9 ? "松手删除" : "继续上滑删除")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(
                        Capsule()
                            .fill(DesignTokens.destructiveRed.opacity(0.92))
                    )
                    .shadow(color: DesignTokens.destructiveRed.opacity(0.5), radius: 16, x: 0, y: 6)
                    .scaleEffect(0.88 + 0.14 * p)
                    .opacity(p)
                    .padding(.bottom, 96)
                }

            case .down:
                VStack {
                    HStack(spacing: 7) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text(p >= 0.9 ? "松手查看详情" : "下滑查看详情")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.65))
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.28), lineWidth: 0.8)
                            )
                    )
                    .scaleEffect(0.9 + 0.1 * p)
                    .opacity(p)
                    .padding(.top, 28)
                    Spacer()
                }

            case .left:
                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text("保留")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.6))
                                .overlay(
                                    Capsule()
                                        .stroke(DesignTokens.freedLime.opacity(0.65), lineWidth: 1)
                                )
                        )
                        .opacity(p)
                        .padding(.top, 24)
                        .padding(.trailing, 20)
                    }
                    Spacer()
                }

            case .right:
                if canGoBack {
                    VStack {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.left.circle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                Text("上一张")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(Color.black.opacity(0.6))
                                    .overlay(
                                        Capsule()
                                            .stroke(DesignTokens.accentBlue.opacity(0.75), lineWidth: 1)
                                    )
                            )
                            .opacity(p)
                            .padding(.top, 24)
                            .padding(.leading, 20)
                            Spacer()
                        }
                        Spacer()
                    }
                }

            case .none:
                EmptyView()
            }
        }
    }

    private func computeTargetPixelSize(for size: CGSize) -> CGSize {
        let scale = UIScreen.main.scale
        let width = min(max(size.width * scale, 480), 1600)
        let height = min(max(size.height * scale, 640), 1800)
        return CGSize(width: width, height: height)
    }

    private func loadCardImage(targetPixelSize: CGSize) async {
        let currentID = item.id

        // Prefer offline Flight Pack cache when available or active (zero network calls).
        if isOfflineEntry, let cachedImage = await flightPackService.loadLocalImage(for: currentID) {
            guard !Task.isCancelled, item.id == currentID else { return }
            loadedImage = cachedImage
            loadFailed = false
            failedUnderDataSaver = false
            onImageLoaded(currentID, cachedImage)
            return
        }

        let allowNetwork = !flightPackService.isFlightModeActive && (!dataSaverMode || allowOneTimeNetwork)
        let image = await photoService.requestImage(
            for: item.asset,
            targetSize: targetPixelSize,
            contentMode: .aspectFit,
            allowNetwork: allowNetwork
        )

        guard !Task.isCancelled, item.id == currentID else { return }

        if let image {
            if allowNetwork && isInCloudOnly {
                photoService.markAssetLocallyAvailable(currentID)
                isInCloudOnly = false
            }
            loadedImage = image
            loadFailed = false
            failedUnderDataSaver = false
            onImageLoaded(currentID, image)
        } else {
            failedUnderDataSaver = !flightPackService.isFlightModeActive && !allowNetwork
            loadFailed = true
        }
    }

    private func loadLocation() async {
        guard resolvedLocation == nil else { return }
        let currentID = item.id

        if let cached = flightPackService.cachedLocation(for: currentID) {
            resolvedLocation = cached
            return
        }

        guard !flightPackService.isFlightModeActive, let location = item.asset.location else { return }
        let resolved = await LocationGeocoderService.shared.resolve(location: location)
        guard !Task.isCancelled, item.id == currentID else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            resolvedLocation = resolved
        }
    }

    private func triggerHeartBounce() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.48)) {
            heartBounce = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                heartBounce = false
            }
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
                withAnimation(.easeIn(duration: 0.15)) {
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
            withAnimation(.easeIn(duration: 0.15)) {
                isShowingLiveOverlay = true
            }
            activePlayToken = UUID()
            return
        }

        isLoadingLivePhoto = true
        let allowNetwork = !dataSaverMode || allowOneTimeNetwork
        liveTask = Task { @MainActor in
            let maxDim = min(max(UIScreen.main.bounds.height * UIScreen.main.scale * 0.72, 720), 1600)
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
            withAnimation(.easeIn(duration: 0.15)) {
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
    func livePhotoMediaLongPress(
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
