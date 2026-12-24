import SwiftUI
import UIKit

enum CardUndoDirection {
    case fromTop
    case fromLeft
}

struct CardUndoEvent: Equatable {
    let id: UUID
    let direction: CardUndoDirection
}

struct CardStackView: View {
    let items: [MediaItem]
    let currentIndex: Int
    let batchID: UUID
    let canUndo: Bool
    let queuedDeleteIDs: Set<String>
    let bookmarkedIDs: Set<String>
    let showBookmarkAction: Bool
    let isLivePlaybackAllowed: Bool
    let liveStopSignal: UUID?
    let showICloudBadge: Bool
    let showFileSizeBadge: Bool
    let dataSaverMode: Bool
    let showQuickAlbumArchive: Bool
    let showLiveToStillAction: Bool
    let convertingLiveToStillID: String?
    let heartBurstTrigger: UUID?
    let hapticsEnabled: Bool
    let undoEvent: CardUndoEvent?
    let onImageLoaded: (String, UIImage) -> Void
    let onDeleteCurrent: () -> Void
    let onSkipNext: () -> Void
    let onGoPrevious: () -> Void
    let onToggleFavorite: (MediaItem) -> Void
    let onToggleBookmark: (MediaItem) -> Void
    let onArchiveItem: (MediaItem) -> Void
    let onConvertLiveToStill: (MediaItem) -> Void
    let onTapUndo: () -> Void
    let onOpenDetail: (MediaItem) -> Void
    let onEnterImmersion: (MediaItem) -> Void
    let onLivePhotoUnavailable: (Bool) -> Void
    var onFlightLiveUnavailable: () -> Void = {}

    @State private var dragOffset: CGSize = .zero
    @State private var lockedAxis: Axis? = nil
    @State private var fanProgress: CGFloat = 0
    @State private var exitingCards: [ExitingCard] = []
    @State private var loadedImages: [String: UIImage] = [:]
    @State private var restoreOffset: CGSize = .zero
    @State private var restoreOpacity: Double = 1.0
    @State private var lastHandledUndoID: UUID? = nil

    private let deleteThreshold: CGFloat = -110
    private let swipeLeftThreshold: CGFloat = -95
    private let swipeRightThreshold: CGFloat = 95
    private let detailThreshold: CGFloat = 95

    private struct BackCardEntry: Identifiable {
        let index: Int
        let item: MediaItem
        var id: String { item.id }
    }

    private struct ExitingCard: Identifiable {
        let id: UUID
        let item: MediaItem
        let image: UIImage?
        var offset: CGSize
        var rotation: Double
        var scale: CGFloat
        var opacity: Double
    }

    nonisolated static func backCardIndices(currentIndex: Int, count: Int, maxDepth: Int = 2) -> [Int] {
        guard count > 0, maxDepth > 0 else { return [] }
        let start = max(0, currentIndex + 1)
        let end = min(count, currentIndex + 1 + maxDepth)
        guard start < end else { return [] }
        return Array((start..<end).reversed())
    }

    var body: some View {
        GeometryReader { proxy in
            let stageSize = proxy.size
            let topItem = items.indices.contains(currentIndex) ? items[currentIndex] : nil
            let backCardEntries: [BackCardEntry] = Self.backCardIndices(
                currentIndex: currentIndex,
                count: items.count,
                maxDepth: 2
            ).map { BackCardEntry(index: $0, item: items[$0]) }
            let canGoBack = currentIndex > 0 && items.indices.contains(currentIndex - 1)
            let feedback = computeDragFeedback()

            ZStack {
                // Previous card peeks from left when dragging right.
                if canGoBack && dragOffset.width > 6, items.indices.contains(currentIndex - 1) {
                    let prevItem = items[currentIndex - 1]
                    let peekProgress = min(1, dragOffset.width / 150)
                    PhotoCardView(
                        item: prevItem,
                        isTopCard: false,
                        isNearTop: true,
                        canGoBack: currentIndex - 1 > 0,
                        canUndo: canUndo,
                        isQueuedForDelete: queuedDeleteIDs.contains(prevItem.id),
                        isBookmarked: bookmarkedIDs.contains(prevItem.id),
                        showBookmarkAction: showBookmarkAction,
                        isLivePlaybackAllowed: false,
                        liveStopSignal: liveStopSignal,
                        showICloudBadge: showICloudBadge,
                        showFileSizeBadge: showFileSizeBadge,
                        dataSaverMode: dataSaverMode,
                        showQuickAlbumArchive: showQuickAlbumArchive,
                        showLiveToStillAction: false,
                        isConvertingLiveToStill: false,
                        dragFeedback: .idle,
                        heartBurstTrigger: nil,
                        onImageLoaded: { id, image in
                            cacheLoadedImage(id: id, image: image)
                        },
                        onToggleFavorite: {},
                        onToggleBookmark: {},
                        onTapArchiveAlbum: {},
                        onTapConvertLiveToStill: {},
                        onTapDelete: {},
                        onTapUndo: {},
                        onOpenDetail: {},
                        onSingleTapImage: {},
                        onDoubleTapImage: {},
                        onLivePhotoUnavailable: { _ in }
                    )
                    .scaleEffect(0.92 + 0.08 * peekProgress)
                    .offset(x: -stageSize.width * 0.42 * (1 - peekProgress))
                    .opacity(0.45 + 0.55 * peekProgress)
                    .allowsHitTesting(false)
                    .zIndex(5)
                }

                // Back stack cards (up to 2 behind active card), keyed by item.id to prevent stale flashes.
                ForEach(backCardEntries) { entry in
                    let index = entry.index
                    let depth = index - currentIndex
                    let item = entry.item
                    let promoteProgress = depthPromoteProgress(for: feedback)
                    let baseScale = depth == 1 ? 0.94 : 0.88
                    let scale = baseScale + (depth == 1 ? 0.06 : 0.06) * promoteProgress
                    let baseYOffset: CGFloat = depth == 1 ? 16 : 30
                    let yOffset = baseYOffset * (1 - promoteProgress)
                    let baseRotation: Double = depth == 1 ? -2.2 : 3.0
                    let fanRotation = baseRotation * Double(fanProgress) + (depth == 1 ? -4.5 : 5.5) * Double(1 - fanProgress)
                    let fanY = (1 - fanProgress) * CGFloat(depth * 26)
                    let fanOpacity = Double(depth == 1 ? 0.92 : 0.72) * Double(fanProgress)

                    PhotoCardView(
                        item: item,
                        isTopCard: false,
                        isNearTop: depth == 1,
                        canGoBack: canGoBack,
                        canUndo: canUndo,
                        isQueuedForDelete: queuedDeleteIDs.contains(item.id),
                        isBookmarked: bookmarkedIDs.contains(item.id),
                        showBookmarkAction: showBookmarkAction,
                        isLivePlaybackAllowed: false,
                        liveStopSignal: liveStopSignal,
                        showICloudBadge: showICloudBadge,
                        showFileSizeBadge: showFileSizeBadge,
                        dataSaverMode: dataSaverMode,
                        showQuickAlbumArchive: showQuickAlbumArchive,
                        showLiveToStillAction: false,
                        isConvertingLiveToStill: false,
                        dragFeedback: .idle,
                        heartBurstTrigger: nil,
                        onImageLoaded: { id, image in
                            cacheLoadedImage(id: id, image: image)
                        },
                        onToggleFavorite: {},
                        onToggleBookmark: {},
                        onTapArchiveAlbum: {},
                        onTapConvertLiveToStill: {},
                        onTapDelete: {},
                        onTapUndo: {},
                        onOpenDetail: {},
                        onSingleTapImage: {},
                        onDoubleTapImage: {},
                        onLivePhotoUnavailable: { _ in }
                    )
                    .scaleEffect(scale * (0.9 + 0.1 * fanProgress))
                    .rotationEffect(.degrees(fanRotation * (1 - Double(promoteProgress * 0.6))))
                    .offset(y: yOffset + fanY)
                    .opacity(fanOpacity)
                    .allowsHitTesting(false)
                    .zIndex(Double(10 - depth))
                }

                // Active top card.
                if let topItem {
                    let topRotation = computeTopRotation(width: stageSize.width)
                    let topScale = computeTopScale()

                    PhotoCardView(
                        item: topItem,
                        isTopCard: true,
                        isNearTop: false,
                        canGoBack: canGoBack,
                        canUndo: canUndo,
                        isQueuedForDelete: queuedDeleteIDs.contains(topItem.id),
                        isBookmarked: bookmarkedIDs.contains(topItem.id),
                        showBookmarkAction: showBookmarkAction,
                        isLivePlaybackAllowed: isLivePlaybackAllowed,
                        liveStopSignal: liveStopSignal,
                        showICloudBadge: showICloudBadge,
                        showFileSizeBadge: showFileSizeBadge,
                        dataSaverMode: dataSaverMode,
                        showQuickAlbumArchive: showQuickAlbumArchive,
                        showLiveToStillAction: showLiveToStillAction,
                        isConvertingLiveToStill: convertingLiveToStillID == topItem.id,
                        dragFeedback: feedback,
                        heartBurstTrigger: heartBurstTrigger,
                        onImageLoaded: { id, image in
                            cacheLoadedImage(id: id, image: image)
                            onImageLoaded(id, image)
                        },
                        onToggleFavorite: { onToggleFavorite(topItem) },
                        onToggleBookmark: { onToggleBookmark(topItem) },
                        onTapArchiveAlbum: { onArchiveItem(topItem) },
                        onTapConvertLiveToStill: { onConvertLiveToStill(topItem) },
                        onTapDelete: {
                            launchExitingCard(
                                item: topItem,
                                startOffset: .zero,
                                targetOffset: CGSize(width: 18, height: -stageSize.height - 200),
                                startRotation: 0,
                                targetRotation: -6,
                                targetScale: 0.86
                            )
                            onDeleteCurrent()
                        },
                        onTapUndo: onTapUndo,
                        onOpenDetail: { onOpenDetail(topItem) },
                        onSingleTapImage: {
                            onEnterImmersion(topItem)
                        },
                        onDoubleTapImage: {
                            onToggleFavorite(topItem)
                        },
                        onLivePhotoUnavailable: onLivePhotoUnavailable,
                        onFlightLiveUnavailable: onFlightLiveUnavailable
                    )
                    .id(topItem.id)
                    .scaleEffect(topScale * (0.86 + 0.14 * fanProgress))
                    .rotationEffect(.degrees(topRotation))
                    .offset(
                        x: dragOffset.width + restoreOffset.width,
                        y: dragOffset.height + restoreOffset.height + (1 - fanProgress) * 34
                    )
                    .opacity(Double(fanProgress) * restoreOpacity)
                    .gesture(makeDragGesture(topItem: topItem, canGoBack: canGoBack, stageSize: stageSize))
                    .zIndex(20)
                }

                // Flying exiting cards reuse cached UIImage so rapid swipes never flash spinners.
                ForEach(exitingCards) { card in
                    ExitingCardSnapshotView(item: card.item, image: card.image)
                        .scaleEffect(card.scale)
                        .rotationEffect(.degrees(card.rotation))
                        .offset(card.offset)
                        .opacity(card.opacity)
                        .allowsHitTesting(false)
                        .zIndex(30)
                }
            }
            .frame(width: stageSize.width, height: stageSize.height)
            .onAppear {
                if let event = undoEvent, lastHandledUndoID != event.id {
                    lastHandledUndoID = event.id
                    fanProgress = 1
                    playUndoEntrance(direction: event.direction, stageSize: stageSize)
                } else {
                    triggerFanOut()
                }
            }
            .onChange(of: batchID) { _ in
                dragOffset = .zero
                lockedAxis = nil
                exitingCards.removeAll()
                loadedImages.removeAll()
                lastHandledUndoID = nil
                triggerFanOut()
            }
            .onChange(of: currentIndex) { _ in
                pruneLoadedImages()
            }
            .onChange(of: undoEvent) { event in
                guard let event, lastHandledUndoID != event.id else { return }
                lastHandledUndoID = event.id
                playUndoEntrance(direction: event.direction, stageSize: stageSize)
            }
        }
    }

    private func makeDragGesture(topItem: MediaItem, canGoBack: Bool, stageSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if lockedAxis == nil && (abs(dx) > 10 || abs(dy) > 10) {
                    lockedAxis = abs(dy) >= abs(dx) ? .vertical : .horizontal
                }

                switch lockedAxis {
                case .vertical:
                    let dampenedY: CGFloat = dy > 0 ? dy * 0.72 : dy
                    dragOffset = CGSize(width: dx * 0.14, height: dampenedY)
                case .horizontal:
                    let dampenedX: CGFloat = (dx > 0 && !canGoBack) ? dx * 0.25 : dx
                    dragOffset = CGSize(width: dampenedX, height: dy * 0.1)
                case .none:
                    dragOffset = value.translation
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                let predictedX = value.predictedEndTranslation.width
                let predictedY = value.predictedEndTranslation.height
                let axis = lockedAxis

                lockedAxis = nil

                if axis == .vertical {
                    if dy < deleteThreshold || predictedY < -250 {
                        HapticService.impact(.medium, enabled: hapticsEnabled)
                        let currentDrag = dragOffset
                        dragOffset = .zero
                        launchExitingCard(
                            item: topItem,
                            startOffset: currentDrag,
                            targetOffset: CGSize(width: currentDrag.width * 1.3, height: -stageSize.height - 200),
                            startRotation: computeTopRotation(width: stageSize.width),
                            targetRotation: Double(currentDrag.width * 0.04) - 4,
                            targetScale: 0.86
                        )
                        onDeleteCurrent()
                        return
                    }

                    if dy > detailThreshold || predictedY > 240 {
                        HapticService.impact(.light, enabled: hapticsEnabled)
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                            dragOffset = .zero
                        }
                        onOpenDetail(topItem)
                        return
                    }
                } else if axis == .horizontal {
                    if dx < swipeLeftThreshold || predictedX < -230 {
                        HapticService.impact(.light, enabled: hapticsEnabled)
                        let currentDrag = dragOffset
                        dragOffset = .zero
                        launchExitingCard(
                            item: topItem,
                            startOffset: currentDrag,
                            targetOffset: CGSize(width: -stageSize.width - 180, height: currentDrag.height - 24),
                            startRotation: computeTopRotation(width: stageSize.width),
                            targetRotation: -14,
                            targetScale: 0.92
                        )
                        onSkipNext()
                        return
                    }

                    if canGoBack && (dx > swipeRightThreshold || predictedX > 230) {
                        HapticService.impact(.light, enabled: hapticsEnabled)
                        dragOffset = .zero
                        restoreOffset = CGSize(width: -stageSize.width * 0.25, height: 0)
                        restoreOpacity = 0.82
                        onGoPrevious()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            restoreOffset = .zero
                            restoreOpacity = 1.0
                        }
                        return
                    }
                }

                withAnimation(.spring(response: 0.35, dampingFraction: 0.76)) {
                    dragOffset = .zero
                }
            }
    }

    private func computeDragFeedback() -> CardDragFeedback {
        switch lockedAxis {
        case .vertical:
            if dragOffset.height < -14 {
                return CardDragFeedback(direction: .up, progress: min(1, abs(dragOffset.height) / abs(deleteThreshold)))
            } else if dragOffset.height > 14 {
                return CardDragFeedback(direction: .down, progress: min(1, dragOffset.height / detailThreshold))
            }
        case .horizontal:
            if dragOffset.width < -14 {
                return CardDragFeedback(direction: .left, progress: min(1, abs(dragOffset.width) / abs(swipeLeftThreshold)))
            } else if dragOffset.width > 14 {
                return CardDragFeedback(direction: .right, progress: min(1, dragOffset.width / swipeRightThreshold))
            }
        case .none:
            break
        }
        return .idle
    }

    private func depthPromoteProgress(for feedback: CardDragFeedback) -> CGFloat {
        switch feedback.direction {
        case .up, .left:
            return feedback.progress
        default:
            return 0
        }
    }

    private func computeTopRotation(width: CGFloat) -> Double {
        let safeWidth = max(width, 320)
        return Double(dragOffset.width / safeWidth) * 14.0
    }

    private func computeTopScale() -> CGFloat {
        if dragOffset.height < 0 {
            let p = min(1, abs(dragOffset.height) / 360)
            return 1.0 - 0.08 * p
        }
        return 1.0
    }

    private func triggerFanOut() {
        fanProgress = 0
        withAnimation(.spring(response: 0.56, dampingFraction: 0.76)) {
            fanProgress = 1
        }
    }

    private func launchExitingCard(
        item: MediaItem,
        startOffset: CGSize,
        targetOffset: CGSize,
        startRotation: Double,
        targetRotation: Double,
        targetScale: CGFloat
    ) {
        let exitID = UUID()
        let entry = ExitingCard(
            id: exitID,
            item: item,
            image: loadedImages[item.id],
            offset: startOffset,
            rotation: startRotation,
            scale: 1.0,
            opacity: 1.0
        )
        exitingCards.append(entry)

        DispatchQueue.main.async {
            withAnimation(.easeIn(duration: 0.24)) {
                if let idx = exitingCards.firstIndex(where: { $0.id == exitID }) {
                    exitingCards[idx].offset = targetOffset
                    exitingCards[idx].rotation = targetRotation
                    exitingCards[idx].scale = targetScale
                    exitingCards[idx].opacity = 0.0
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
            exitingCards.removeAll { $0.id == exitID }
            pruneLoadedImages()
        }
    }

    private func cacheLoadedImage(id: String, image: UIImage) {
        loadedImages[id] = image
        pruneLoadedImages()
    }

    private func pruneLoadedImages() {
        var keepIDs = Set(exitingCards.map(\.item.id))
        let start = max(0, currentIndex - 1)
        let end = min(items.count, currentIndex + 4)
        if start < end {
            for item in items[start..<end] {
                keepIDs.insert(item.id)
            }
        }
        loadedImages = loadedImages.filter { keepIDs.contains($0.key) }
    }

    private func playUndoEntrance(direction: CardUndoDirection, stageSize: CGSize) {
        switch direction {
        case .fromTop:
            restoreOffset = CGSize(width: 0, height: -stageSize.height * 0.55)
        case .fromLeft:
            restoreOffset = CGSize(width: -stageSize.width * 0.72, height: 0)
        }
        restoreOpacity = 0.65

        withAnimation(.spring(response: 0.38, dampingFraction: 0.80)) {
            restoreOffset = .zero
            restoreOpacity = 1.0
        }
    }
}

private struct ExitingCardSnapshotView: View {
    let item: MediaItem
    let image: UIImage?

    private let cardCornerRadius: CGFloat = 28

    private var prefersContainedDisplay: Bool {
        let ratio: CGFloat
        if let image, image.size.height > 0, image.size.width > 0 {
            ratio = image.size.width / image.size.height
        } else {
            ratio = item.aspectRatio
        }
        return item.category == .screenshots || ratio > 1.18 || ratio < 0.48
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size

            ZStack {
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .fill(DesignTokens.surface)

                if let image {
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
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .stroke(DesignTokens.glassBorder.opacity(0.9), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.48), radius: 26, x: 0, y: 16)
        }
    }
}
