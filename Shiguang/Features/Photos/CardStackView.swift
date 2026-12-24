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

/// High-frequency 120Hz 3-slot full-screen photo pager (`prev`, `curr`, `next`).
/// All 3 slots remain mounted with pre-decoded UIImages from `PhotoDeckImageCache`
/// so horizontal swipes track 1:1 and vertical delete reveals the next photo instantly.
struct CardStackView: View {
    @ObservedObject var imageCache: PhotoDeckImageCache

    let items: [MediaItem]
    let currentIndex: Int
    let batchID: UUID
    let stageSize: CGSize
    let displayScale: CGFloat
    let isLivePlaybackAllowed: Bool
    let liveStopSignal: UUID?
    let heartBurstTrigger: UUID?
    let hapticsEnabled: Bool
    let undoEvent: CardUndoEvent?

    let onDeleteCurrent: () -> Void
    let onSkipNext: () -> Void
    let onGoPrevious: () -> Void
    let onToggleFavorite: (MediaItem) -> Void
    let onOpenDetail: (MediaItem) -> Void
    let onToggleZenMode: () -> Void
    let onEnterZoom: (MediaItem) -> Void
    let onRetryItem: (MediaItem, Bool) -> Void
    let onLivePhotoUnavailable: (Bool) -> Void
    let onFlightLiveUnavailable: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var lockedAxis: Axis? = nil
    @State private var restoreOffset: CGSize = .zero
    @State private var lastHandledUndoID: UUID? = nil
    @State private var transitionTask: Task<Void, Never>? = nil
    @State private var pendingCommit: PendingTransition? = nil
    @State private var hasTriggeredPinchZoom: Bool = false

    private let deleteThreshold: CGFloat = -95
    private let swipeLeftThreshold: CGFloat = -80
    private let swipeRightThreshold: CGFloat = 80
    private let detailThreshold: CGFloat = 90

    private enum PendingTransition {
        case delete
        case skipNext
        case goPrevious
    }

    /// Preserved pure helper covered by `ShiguangTests/CoreLogicTests.swift`.
    nonisolated static func backCardIndices(currentIndex: Int, count: Int, maxDepth: Int = 2) -> [Int] {
        guard count > 0, maxDepth > 0 else { return [] }
        let start = max(0, currentIndex + 1)
        let end = min(count, currentIndex + 1 + maxDepth)
        guard start < end else { return [] }
        return Array((start..<end).reversed())
    }

    var body: some View {
        let safeWidth = max(stageSize.width, 1)
        let safeHeight = max(stageSize.height, 1)
        let prevItem: MediaItem? = items.indices.contains(currentIndex - 1) ? items[currentIndex - 1] : nil
        let currItem: MediaItem? = items.indices.contains(currentIndex) ? items[currentIndex] : nil
        let nextItem: MediaItem? = items.indices.contains(currentIndex + 1) ? items[currentIndex + 1] : nil
        let canGoBack = prevItem != nil
        let isVerticalDeleteDrag = lockedAxis == .vertical && dragOffset.height < 0
        let deleteProgress = isVerticalDeleteDrag ? min(1, max(0, abs(dragOffset.height) / abs(deleteThreshold))) : 0
        let detailProgress = (lockedAxis == .vertical && dragOffset.height > 0)
            ? min(1, max(0, dragOffset.height / detailThreshold))
            : 0

        ZStack {
            Color.black

            // Next photo slot: sits directly underneath during vertical delete,
            // or slides in 1:1 from the right during horizontal swipe-left.
            if let nextItem {
                PhotoCardView(
                    item: nextItem,
                    cached: imageCache.cached(for: nextItem.id),
                    isFailed: imageCache.isFailed(nextItem.id),
                    isDataSaverBlocked: imageCache.isDataSaverBlocked(nextItem.id),
                    isTopCard: false,
                    stageSize: stageSize,
                    displayScale: displayScale,
                    isLivePlaybackAllowed: false,
                    liveStopSignal: liveStopSignal,
                    heartBurstTrigger: nil,
                    onRetry: { overrideDataSaver in
                        onRetryItem(nextItem, overrideDataSaver)
                    },
                    onLivePhotoUnavailable: { _ in },
                    onFlightLiveUnavailable: {}
                )
                .id(nextItem.id)
                .scaleEffect(isVerticalDeleteDrag ? (0.95 + 0.05 * deleteProgress) : 1.0)
                .opacity(isVerticalDeleteDrag ? (0.78 + 0.22 * deleteProgress) : (dragOffset.width < 0 ? 1.0 : 0.0))
                .offset(
                    x: isVerticalDeleteDrag ? 0 : (safeWidth + min(0, dragOffset.width)),
                    y: 0
                )
                .allowsHitTesting(false)
                .zIndex(2)
            }

            // Previous photo slot: tracks finger 1:1 from the left on swipe-right.
            if let prevItem {
                PhotoCardView(
                    item: prevItem,
                    cached: imageCache.cached(for: prevItem.id),
                    isFailed: imageCache.isFailed(prevItem.id),
                    isDataSaverBlocked: imageCache.isDataSaverBlocked(prevItem.id),
                    isTopCard: false,
                    stageSize: stageSize,
                    displayScale: displayScale,
                    isLivePlaybackAllowed: false,
                    liveStopSignal: liveStopSignal,
                    heartBurstTrigger: nil,
                    onRetry: { overrideDataSaver in
                        onRetryItem(prevItem, overrideDataSaver)
                    },
                    onLivePhotoUnavailable: { _ in },
                    onFlightLiveUnavailable: {}
                )
                .id(prevItem.id)
                .opacity(dragOffset.width > 0 ? 1.0 : 0.0)
                .offset(x: -safeWidth + max(0, dragOffset.width), y: 0)
                .allowsHitTesting(false)
                .zIndex(3)
            }

            // Current active photo slot.
            if let currItem {
                PhotoCardView(
                    item: currItem,
                    cached: imageCache.cached(for: currItem.id),
                    isFailed: imageCache.isFailed(currItem.id),
                    isDataSaverBlocked: imageCache.isDataSaverBlocked(currItem.id),
                    isTopCard: true,
                    stageSize: stageSize,
                    displayScale: displayScale,
                    isLivePlaybackAllowed: isLivePlaybackAllowed,
                    liveStopSignal: liveStopSignal,
                    heartBurstTrigger: heartBurstTrigger,
                    onRetry: { overrideDataSaver in
                        onRetryItem(currItem, overrideDataSaver)
                    },
                    onLivePhotoUnavailable: onLivePhotoUnavailable,
                    onFlightLiveUnavailable: onFlightLiveUnavailable,
                    onSingleTapImage: {
                        onToggleZenMode()
                    },
                    onDoubleTapImage: {
                        onToggleFavorite(currItem)
                    }
                )
                .id(currItem.id)
                .offset(
                    x: dragOffset.width + restoreOffset.width,
                    y: dragOffset.height + restoreOffset.height
                )
                .overlay(
                    ZStack {
                        if deleteProgress > 0.08 {
                            DesignTokens.destructiveRed
                                .opacity(0.24 * deleteProgress)
                                .allowsHitTesting(false)

                            VStack {
                                Spacer()
                                HStack(spacing: 6) {
                                    Image(systemName: "trash.fill")
                                        .font(.system(size: 14, weight: .bold))
                                    Text(deleteProgress >= 0.9 ? "松手删除" : "上滑删除")
                                        .font(.system(size: 14, weight: .bold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(Capsule().fill(DesignTokens.destructiveRed.opacity(0.92)))
                                .scaleEffect(0.9 + 0.1 * deleteProgress)
                                .opacity(deleteProgress)
                                .padding(.bottom, 128)
                            }
                            .allowsHitTesting(false)
                        } else if detailProgress > 0.12 {
                            VStack {
                                HStack(spacing: 6) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(detailProgress >= 0.9 ? "松手查看详情" : "下滑查看详情")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.black.opacity(0.68)))
                                .opacity(detailProgress)
                                .padding(.top, 96)
                                Spacer()
                            }
                            .allowsHitTesting(false)
                        }
                    }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            guard value > 1.08,
                                  !hasTriggeredPinchZoom,
                                  pendingCommit == nil,
                                  imageCache.image(for: currItem.id) != nil else {
                                return
                            }
                            hasTriggeredPinchZoom = true
                            dragOffset = .zero
                            lockedAxis = nil
                            onEnterZoom(currItem)
                        }
                        .onEnded { _ in
                            hasTriggeredPinchZoom = false
                        }
                )
                .gesture(
                    makeDragGesture(
                        currItem: currItem,
                        canGoBack: canGoBack,
                        safeWidth: safeWidth,
                        safeHeight: safeHeight
                    )
                )
                .zIndex(10)
            }
        }
        .frame(width: safeWidth, height: safeHeight)
        .clipped()
        .onAppear {
            if let event = undoEvent, lastHandledUndoID != event.id {
                lastHandledUndoID = event.id
                playUndoEntrance(direction: event.direction, safeWidth: safeWidth, safeHeight: safeHeight)
            }
        }
        .onChange(of: batchID) { _ in
            cancelPendingTransition()
            dragOffset = .zero
            restoreOffset = .zero
            lockedAxis = nil
            hasTriggeredPinchZoom = false
            lastHandledUndoID = nil
        }
        .onChange(of: currentIndex) { _ in
            hasTriggeredPinchZoom = false
        }
        .onChange(of: undoEvent) { event in
            guard let event, lastHandledUndoID != event.id else { return }
            cancelPendingTransition()
            lastHandledUndoID = event.id
            playUndoEntrance(direction: event.direction, safeWidth: safeWidth, safeHeight: safeHeight)
        }
        .onDisappear {
            cancelPendingTransition()
        }
    }

    private func makeDragGesture(
        currItem: MediaItem,
        canGoBack: Bool,
        safeWidth: CGFloat,
        safeHeight: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .onChanged { value in
                guard !hasTriggeredPinchZoom else {
                    dragOffset = .zero
                    lockedAxis = nil
                    return
                }
                if pendingCommit != nil {
                    flushPendingTransition()
                }

                let dx = value.translation.width
                let dy = value.translation.height

                if lockedAxis == nil && (abs(dx) > 8 || abs(dy) > 8) {
                    lockedAxis = abs(dy) >= abs(dx) ? .vertical : .horizontal
                }

                switch lockedAxis {
                case .vertical:
                    let dampenedY: CGFloat = dy > 0 ? dy * 0.55 : dy
                    dragOffset = CGSize(width: 0, height: dampenedY)
                case .horizontal:
                    let dampenedX: CGFloat = (dx > 0 && !canGoBack) ? dx * 0.22 : dx
                    dragOffset = CGSize(width: dampenedX, height: 0)
                case .none:
                    dragOffset = value.translation
                }
            }
            .onEnded { value in
                if hasTriggeredPinchZoom {
                    lockedAxis = nil
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                        dragOffset = .zero
                    }
                    return
                }
                let dx = value.translation.width
                let dy = value.translation.height
                let predictedX = value.predictedEndTranslation.width
                let predictedY = value.predictedEndTranslation.height
                let axis = lockedAxis

                if axis == .vertical {
                    if dy < deleteThreshold || predictedY < -240 {
                        HapticService.impact(.medium, enabled: hapticsEnabled)
                        scheduleCommit(
                            .delete,
                            targetOffset: CGSize(width: 0, height: -safeHeight - 80)
                        )
                        return
                    }

                    if dy > detailThreshold || predictedY > 240 {
                        lockedAxis = nil
                        HapticService.impact(.light, enabled: hapticsEnabled)
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            dragOffset = .zero
                        }
                        onOpenDetail(currItem)
                        return
                    }
                } else if axis == .horizontal {
                    if dx < swipeLeftThreshold || predictedX < -220 {
                        HapticService.impact(.light, enabled: hapticsEnabled)
                        scheduleCommit(
                            .skipNext,
                            targetOffset: CGSize(width: -safeWidth, height: 0)
                        )
                        return
                    }

                    if canGoBack && (dx > swipeRightThreshold || predictedX > 220) {
                        HapticService.impact(.light, enabled: hapticsEnabled)
                        scheduleCommit(
                            .goPrevious,
                            targetOffset: CGSize(width: safeWidth, height: 0)
                        )
                        return
                    }
                }

                lockedAxis = nil
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    dragOffset = .zero
                }
            }
    }

    private func scheduleCommit(_ transition: PendingTransition, targetOffset: CGSize) {
        transitionTask?.cancel()
        pendingCommit = transition
        let expectedBatchID = batchID

        withAnimation(.spring(response: 0.26, dampingFraction: 0.90)) {
            dragOffset = targetOffset
        }

        transitionTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 210_000_000)
            guard !Task.isCancelled, batchID == expectedBatchID else { return }
            flushPendingTransition()
        }
    }

    private func flushPendingTransition() {
        transitionTask?.cancel()
        transitionTask = nil
        guard let transition = pendingCommit else { return }
        pendingCommit = nil

        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dragOffset = .zero
            lockedAxis = nil
            switch transition {
            case .delete:
                onDeleteCurrent()
            case .skipNext:
                onSkipNext()
            case .goPrevious:
                onGoPrevious()
            }
        }
    }

    private func cancelPendingTransition() {
        transitionTask?.cancel()
        transitionTask = nil
        pendingCommit = nil
    }

    private func playUndoEntrance(direction: CardUndoDirection, safeWidth: CGFloat, safeHeight: CGFloat) {
        var reset = Transaction(animation: nil)
        reset.disablesAnimations = true
        withTransaction(reset) {
            switch direction {
            case .fromTop:
                restoreOffset = CGSize(width: 0, height: -safeHeight * 0.45)
            case .fromLeft:
                restoreOffset = CGSize(width: -safeWidth * 0.65, height: 0)
            }
        }
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            restoreOffset = .zero
        }
    }
}
