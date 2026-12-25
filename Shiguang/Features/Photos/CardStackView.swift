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

/// Thin SwiftUI host wrapping the native UIKit `UICollectionView` 120Hz pager
/// plus the non-interactive `HeartBurstOverlay`.
struct CardStackView: View {
    let imageCache: PhotoDeckImageCache
    let photoService: PhotoLibraryService
    let flightPackService: FlightPackService
    let items: [MediaItem]
    let currentIndex: Int
    let batchID: UUID
    let categoryDisplayName: String
    let pendingTrashCount: Int
    let isContinuousAutoAdvancing: Bool
    let displayScale: CGFloat
    let dataSaverMode: Bool
    let hapticsEnabled: Bool
    let isLivePlaybackAllowed: Bool
    let livePlayRequestSignal: UUID?
    let liveStopSignal: UUID?
    let zoomRequestSignal: UUID?
    let heartBurstTrigger: UUID?
    let undoEvent: CardUndoEvent?

    let onIndexChanged: (Int) -> Void
    let onStageSizeChanged: (CGSize) -> Void
    let onDeleteCurrent: () -> Void
    let onOpenTrashSummary: () -> Void
    let onDrawNextBatch: () -> Void
    let onToggleFavorite: (MediaItem) -> Void
    let onOpenDetail: (MediaItem) -> Void
    let onToggleZenMode: () -> Void
    let onZoomActiveChanged: (Bool) -> Void
    let onLivePlaybackStateChanged: (Bool) -> Void
    let onLivePhotoUnavailable: (Bool) -> Void
    let onFlightLiveUnavailable: () -> Void

    /// Preserved pure helper covered by `ShiguangTests/CoreLogicTests.swift`.
    nonisolated static func backCardIndices(currentIndex: Int, count: Int, maxDepth: Int = 2) -> [Int] {
        guard count > 0, maxDepth > 0 else { return [] }
        let start = max(0, currentIndex + 1)
        let end = min(count, currentIndex + 1 + maxDepth)
        guard start < end else { return [] }
        return Array((start..<end).reversed())
    }

    var body: some View {
        ZStack {
            NativePhotoPagerView(
                imageCache: imageCache,
                photoService: photoService,
                flightPackService: flightPackService,
                items: items,
                currentIndex: currentIndex,
                batchID: batchID,
                categoryDisplayName: categoryDisplayName,
                pendingTrashCount: pendingTrashCount,
                isContinuousAutoAdvancing: isContinuousAutoAdvancing,
                displayScale: displayScale,
                dataSaverMode: dataSaverMode,
                hapticsEnabled: hapticsEnabled,
                isLivePlaybackAllowed: isLivePlaybackAllowed,
                livePlayRequestSignal: livePlayRequestSignal,
                liveStopSignal: liveStopSignal,
                zoomRequestSignal: zoomRequestSignal,
                undoEvent: undoEvent,
                onIndexChanged: onIndexChanged,
                onStageSizeChanged: onStageSizeChanged,
                onDeleteCurrent: onDeleteCurrent,
                onOpenTrashSummary: onOpenTrashSummary,
                onDrawNextBatch: onDrawNextBatch,
                onToggleFavorite: onToggleFavorite,
                onOpenDetail: onOpenDetail,
                onToggleZenMode: onToggleZenMode,
                onZoomActiveChanged: onZoomActiveChanged,
                onLivePlaybackStateChanged: onLivePlaybackStateChanged,
                onLivePhotoUnavailable: onLivePhotoUnavailable,
                onFlightLiveUnavailable: onFlightLiveUnavailable
            )
            .ignoresSafeArea()

            HeartBurstOverlay(triggerID: heartBurstTrigger)
                .allowsHitTesting(false)
        }
    }
}
