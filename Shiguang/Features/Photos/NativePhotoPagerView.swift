import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct NativePhotoPagerView: UIViewControllerRepresentable {
    let imageCache: PhotoDeckImageCache
    let photoService: PhotoLibraryService
    let flightPackService: FlightPackService
    let items: [MediaItem]
    let currentIndex: Int
    let batchID: UUID
    let displayScale: CGFloat
    let dataSaverMode: Bool
    let hapticsEnabled: Bool
    let isLivePlaybackAllowed: Bool
    let livePlayRequestSignal: UUID?
    let liveStopSignal: UUID?
    let zoomRequestSignal: UUID?
    let undoEvent: CardUndoEvent?

    let onIndexChanged: (Int) -> Void
    let onStageSizeChanged: (CGSize) -> Void
    let onDeleteCurrent: () -> Void
    let onReachedEndOfBatch: () -> Void
    let onToggleFavorite: (MediaItem) -> Void
    let onOpenDetail: (MediaItem) -> Void
    let onToggleZenMode: () -> Void
    let onZoomActiveChanged: (Bool) -> Void
    let onLivePlaybackStateChanged: (Bool) -> Void
    let onLivePhotoUnavailable: (Bool) -> Void
    let onFlightLiveUnavailable: () -> Void

    func makeUIViewController(context: Context) -> PhotoPagerViewController {
        let controller = PhotoPagerViewController(
            imageCache: imageCache,
            photoService: photoService,
            flightPackService: flightPackService
        )
        applyConfiguration(to: controller)
        return controller
    }

    func updateUIViewController(_ uiViewController: PhotoPagerViewController, context: Context) {
        applyConfiguration(to: uiViewController)
    }

    private func applyConfiguration(to controller: PhotoPagerViewController) {
        controller.onIndexChanged = onIndexChanged
        controller.onStageSizeChanged = onStageSizeChanged
        controller.onDeleteCurrent = onDeleteCurrent
        controller.onReachedEndOfBatch = onReachedEndOfBatch
        controller.onToggleFavorite = onToggleFavorite
        controller.onOpenDetail = onOpenDetail
        controller.onToggleZenMode = onToggleZenMode
        controller.onZoomActiveChanged = onZoomActiveChanged
        controller.onLivePlaybackStateChanged = onLivePlaybackStateChanged
        controller.onLivePhotoUnavailable = onLivePhotoUnavailable
        controller.onFlightLiveUnavailable = onFlightLiveUnavailable

        controller.syncState(
            items: items,
            currentIndex: currentIndex,
            batchID: batchID,
            displayScale: displayScale,
            dataSaverMode: dataSaverMode,
            hapticsEnabled: hapticsEnabled,
            isLivePlaybackAllowed: isLivePlaybackAllowed,
            livePlayRequestSignal: livePlayRequestSignal,
            liveStopSignal: liveStopSignal,
            zoomRequestSignal: zoomRequestSignal,
            undoEvent: undoEvent
        )
    }
}

// MARK: - View Controller (Native 120Hz Horizontal Paging Engine)

@MainActor
final class PhotoPagerViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    static let interPageSpacing: CGFloat = 16

    private let imageCache: PhotoDeckImageCache
    private let photoService: PhotoLibraryService
    private let flightPackService: FlightPackService

    private let flowLayout: UICollectionViewFlowLayout
    private let collectionView: UICollectionView
    private let underlayContainer = UIView()
    private let underlayBackdropImageView = UIImageView()
    private let underlayImageView = UIImageView()

    private var items: [MediaItem] = []
    private var itemIDs: [String] = []
    private var currentIndex: Int = 0
    private var batchID: UUID = UUID()
    private var hasPerformedInitialSync: Bool = false
    private var displayScale: CGFloat = 3.0
    private var dataSaverMode: Bool = false
    private var hapticsEnabled: Bool = true
    private var isLivePlaybackAllowed: Bool = true
    private var lastLivePlaySignal: UUID?
    private var lastLiveStopSignal: UUID?
    private var lastZoomRequestSignal: UUID?
    private var lastHandledUndoID: UUID?
    private var lastLayoutSize: CGSize = .zero
    private var isUserZoomedIn: Bool = false
    private var isVerticalCommitActive: Bool = false
    private var isPerformingInternalTransition: Bool = false
    private var isPlayingLiveAny: Bool = false

    var onIndexChanged: ((Int) -> Void)?
    var onStageSizeChanged: ((CGSize) -> Void)?
    var onDeleteCurrent: (() -> Void)?
    var onReachedEndOfBatch: (() -> Void)?
    var onToggleFavorite: ((MediaItem) -> Void)?
    var onOpenDetail: ((MediaItem) -> Void)?
    var onToggleZenMode: (() -> Void)?
    var onZoomActiveChanged: ((Bool) -> Void)?
    var onLivePlaybackStateChanged: ((Bool) -> Void)?
    var onLivePhotoUnavailable: ((Bool) -> Void)?
    var onFlightLiveUnavailable: (() -> Void)?

    init(
        imageCache: PhotoDeckImageCache,
        photoService: PhotoLibraryService,
        flightPackService: FlightPackService
    ) {
        self.imageCache = imageCache
        self.photoService = photoService
        self.flightPackService = flightPackService

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        self.flowLayout = layout

        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true

        underlayContainer.backgroundColor = .black
        underlayContainer.clipsToBounds = true
        underlayContainer.isHidden = true
        underlayContainer.isUserInteractionEnabled = false
        view.addSubview(underlayContainer)

        underlayBackdropImageView.contentMode = .scaleAspectFill
        underlayBackdropImageView.clipsToBounds = true
        underlayContainer.addSubview(underlayBackdropImageView)

        underlayImageView.contentMode = .scaleAspectFit
        underlayImageView.clipsToBounds = true
        underlayContainer.addSubview(underlayImageView)

        collectionView.backgroundColor = .clear
        collectionView.isPagingEnabled = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.bounces = true
        collectionView.alwaysBounceHorizontal = true
        collectionView.decelerationRate = .fast
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(PhotoPagerCell.self, forCellWithReuseIdentifier: PhotoPagerCell.reuseID)
        view.addSubview(collectionView)

        bindCacheCallbacks()
    }

    private func bindCacheCallbacks() {
        imageCache.onImageReady = { [weak self] id, cached in
            guard let self else { return }
            for cell in self.collectionView.visibleCells {
                if let pagerCell = cell as? PhotoPagerCell, pagerCell.currentItemID == id {
                    pagerCell.applyCachedPhoto(cached)
                }
            }
            if let nextItem = self.nextItemForUnderlay(), nextItem.id == id {
                self.configureUnderlay(item: nextItem, cached: cached)
            }
        }

        imageCache.onImageFailed = { [weak self] id, blocked in
            guard let self else { return }
            for cell in self.collectionView.visibleCells {
                if let pagerCell = cell as? PhotoPagerCell, pagerCell.currentItemID == id {
                    pagerCell.applyFailure(isDataSaverBlocked: blocked)
                }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return
        }

        guard size != lastLayoutSize else { return }
        lastLayoutSize = size

        let stride = size.width + Self.interPageSpacing
        underlayContainer.frame = CGRect(origin: .zero, size: size)
        underlayBackdropImageView.frame = underlayContainer.bounds
        underlayImageView.frame = underlayContainer.bounds

        collectionView.frame = CGRect(x: 0, y: 0, width: stride, height: size.height)
        flowLayout.itemSize = CGSize(width: stride, height: size.height)
        flowLayout.invalidateLayout()
        collectionView.layoutIfNeeded()

        if !items.isEmpty {
            let clamped = max(0, min(currentIndex, items.count - 1))
            let targetOffset = CGPoint(x: CGFloat(clamped) * stride, y: 0)
            collectionView.setContentOffset(targetOffset, animated: false)
        }

        for cell in collectionView.visibleCells {
            if let pagerCell = cell as? PhotoPagerCell {
                pagerCell.updateStageWidth(size.width, height: size.height)
            }
        }

        onStageSizeChanged?(size)
        updateCacheWindow(around: currentIndex)
    }

    func syncState(
        items newItems: [MediaItem],
        currentIndex newIndex: Int,
        batchID newBatchID: UUID,
        displayScale newScale: CGFloat,
        dataSaverMode newDataSaver: Bool,
        hapticsEnabled newHaptics: Bool,
        isLivePlaybackAllowed newLiveAllowed: Bool,
        livePlayRequestSignal: UUID?,
        liveStopSignal: UUID?,
        zoomRequestSignal: UUID?,
        undoEvent: CardUndoEvent?
    ) {
        self.displayScale = newScale
        self.dataSaverMode = newDataSaver
        self.hapticsEnabled = newHaptics
        self.isLivePlaybackAllowed = newLiveAllowed

        let newIDs = newItems.map(\.id)
        let batchChanged = !hasPerformedInitialSync || newBatchID != self.batchID
        let itemsChanged = newIDs != self.itemIDs
        let clampedNewIndex = newItems.isEmpty ? 0 : max(0, min(newIndex, newItems.count - 1))

        if batchChanged {
            hasPerformedInitialSync = true
            self.batchID = newBatchID
            self.items = newItems
            self.itemIDs = newIDs
            self.currentIndex = clampedNewIndex
            self.isVerticalCommitActive = false
            self.isPerformingInternalTransition = false
            self.lastHandledUndoID = nil
            resetZoomStateIfNeeded()
            collectionView.isScrollEnabled = true
            stopAllVisibleLivePlayback()
            hideUnderlay()

            if isViewLoaded {
                collectionView.reloadData()
                collectionView.layoutIfNeeded()
                scrollToIndexImmediately(clampedNewIndex)
                updateCacheWindow(around: clampedNewIndex)
            }
        } else if itemsChanged {
            self.items = newItems
            self.itemIDs = newIDs
            self.currentIndex = clampedNewIndex
            resetZoomStateIfNeeded()
            stopAllVisibleLivePlayback()

            if isViewLoaded {
                collectionView.reloadData()
                collectionView.layoutIfNeeded()
                scrollToIndexImmediately(clampedNewIndex)
                hideUnderlay()
                isVerticalCommitActive = false
                isPerformingInternalTransition = false
                collectionView.isScrollEnabled = true
                updateCacheWindow(around: clampedNewIndex)
            }
        } else {
            self.items = newItems

            if let event = undoEvent, event.id != lastHandledUndoID {
                lastHandledUndoID = event.id
                self.currentIndex = clampedNewIndex
                resetZoomStateIfNeeded()
                stopAllVisibleLivePlayback()
                hideUnderlay()
                isVerticalCommitActive = false
                isPerformingInternalTransition = false

                if isViewLoaded {
                    scrollToIndexImmediately(clampedNewIndex)
                    collectionView.layoutIfNeeded()
                    updateCacheWindow(around: clampedNewIndex)
                    playUndoEntrance(direction: event.direction, at: clampedNewIndex)
                }
            } else if newIndex != self.currentIndex,
                      isViewLoaded,
                      !collectionView.isDragging,
                      !collectionView.isDecelerating,
                      !isVerticalCommitActive,
                      !isPerformingInternalTransition {
                self.currentIndex = clampedNewIndex
                resetZoomStateIfNeeded()
                stopAllVisibleLivePlayback()
                scrollToIndexImmediately(clampedNewIndex)
                updateCacheWindow(around: clampedNewIndex)
            }
        }

        if let stopSignal = liveStopSignal, stopSignal != lastLiveStopSignal {
            lastLiveStopSignal = stopSignal
            stopAllVisibleLivePlayback()
        }

        if !newLiveAllowed {
            stopAllVisibleLivePlayback()
        }

        if let playSignal = livePlayRequestSignal, playSignal != lastLivePlaySignal {
            lastLivePlaySignal = playSignal
            if newLiveAllowed, let activeCell = activeVisibleCell() {
                activeCell.startLivePlayback()
            }
        }

        if let zoomSignal = zoomRequestSignal, zoomSignal != lastZoomRequestSignal {
            lastZoomRequestSignal = zoomSignal
            if let activeCell = activeVisibleCell() {
                activeCell.toggleProgrammaticZoom()
            }
        }
    }

    private func scrollToIndexImmediately(_ index: Int) {
        let width = view.bounds.width
        guard width.isFinite, width > 0 else { return }
        let stride = width + Self.interPageSpacing
        let targetX = CGFloat(max(0, index)) * stride
        collectionView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
    }

    private func updateCacheWindow(around index: Int) {
        guard !items.isEmpty else { return }
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        imageCache.updateWindow(
            items: items,
            currentIndex: index,
            stageSize: size,
            displayScale: displayScale,
            photoService: photoService,
            flightPackService: flightPackService,
            dataSaverMode: dataSaverMode
        )
    }

    private func activeVisibleCell() -> PhotoPagerCell? {
        guard items.indices.contains(currentIndex) else { return nil }
        return collectionView.cellForItem(at: IndexPath(item: currentIndex, section: 0)) as? PhotoPagerCell
    }

    private func stopAllVisibleLivePlayback() {
        for cell in collectionView.visibleCells {
            if let pagerCell = cell as? PhotoPagerCell {
                pagerCell.stopLivePlayback()
            }
        }
        updateLivePlayingState(false)
    }

    private func updateLivePlayingState(_ playing: Bool) {
        guard isPlayingLiveAny != playing else { return }
        isPlayingLiveAny = playing
        onLivePlaybackStateChanged?(playing)
    }

    private func resetZoomStateIfNeeded() {
        for cell in collectionView.visibleCells {
            if let pagerCell = cell as? PhotoPagerCell {
                pagerCell.resetZoom(animated: false)
            }
        }
        if isUserZoomedIn {
            isUserZoomedIn = false
            collectionView.isScrollEnabled = true
            onZoomActiveChanged?(false)
        }
    }

    private func nextItemForUnderlay() -> MediaItem? {
        let nextIndex = currentIndex + 1
        guard items.indices.contains(nextIndex) else { return nil }
        return items[nextIndex]
    }

    private func prepareUnderlayForVerticalDelete() {
        guard let nextItem = nextItemForUnderlay() else {
            underlayContainer.isHidden = true
            underlayImageView.image = nil
            underlayBackdropImageView.image = nil
            return
        }
        configureUnderlay(item: nextItem, cached: imageCache.cached(for: nextItem.id))
        underlayContainer.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        underlayContainer.alpha = 0.78
        underlayContainer.isHidden = false
    }

    private func configureUnderlay(item: MediaItem, cached: PhotoDeckImageCache.CachedPhoto?) {
        guard let cached else {
            underlayBackdropImageView.image = nil
            underlayImageView.image = nil
            return
        }
        let isContained = item.category == .screenshots || cached.isLandscapeOrSquare
        if isContained {
            underlayBackdropImageView.isHidden = false
            underlayBackdropImageView.image = cached.backdrop
            underlayImageView.contentMode = .scaleAspectFit
        } else {
            underlayBackdropImageView.isHidden = true
            underlayBackdropImageView.image = nil
            underlayImageView.contentMode = .scaleAspectFill
        }
        underlayImageView.image = cached.image
    }

    private func updateUnderlay(progress: CGFloat) {
        let p = max(0, min(1, progress))
        if p <= 0 {
            hideUnderlay()
            return
        }
        if underlayContainer.isHidden && nextItemForUnderlay() != nil {
            prepareUnderlayForVerticalDelete()
        }
        let scale = 0.95 + 0.05 * p
        underlayContainer.transform = CGAffineTransform(scaleX: scale, y: scale)
        underlayContainer.alpha = 0.78 + 0.22 * p
    }

    private func hideUnderlay() {
        underlayContainer.isHidden = true
        underlayContainer.transform = .identity
        underlayContainer.alpha = 1.0
        underlayImageView.image = nil
        underlayBackdropImageView.image = nil
    }

    private func playUndoEntrance(direction: CardUndoDirection, at index: Int) {
        guard let cell = collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? PhotoPagerCell else {
            return
        }
        let width = max(view.bounds.width, 320)
        let height = max(view.bounds.height, 480)
        cell.playUndoEntrance(
            from: direction == .fromTop
                ? CGPoint(x: 0, y: -height * 0.45)
                : CGPoint(x: -width * 0.65, y: 0)
        )
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PhotoPagerCell.reuseID,
            for: indexPath
        ) as? PhotoPagerCell else {
            return UICollectionViewCell()
        }

        let item = items[indexPath.item]
        let stageSize = view.bounds.size
        cell.configure(
            item: item,
            batchID: batchID,
            cached: imageCache.cached(for: item.id),
            isFailed: imageCache.isFailed(item.id),
            isDataSaverBlocked: imageCache.isDataSaverBlocked(item.id),
            stageSize: stageSize,
            displayScale: displayScale,
            photoService: photoService,
            flightPackService: flightPackService,
            dataSaverMode: dataSaverMode,
            hapticsEnabled: hapticsEnabled,
            isLivePlaybackAllowed: { [weak self] in
                guard let self else { return false }
                return self.isLivePlaybackAllowed && !self.isVerticalCommitActive && !self.collectionView.isDragging
            },
            canBeginVerticalDrag: { [weak self] in
                guard let self else { return false }
                return !self.isVerticalCommitActive && !self.isUserZoomedIn && !self.collectionView.isDragging && !self.collectionView.isDecelerating
            },
            onRetry: { [weak self] retryItem, overrideDataSaver in
                guard let self else { return }
                self.imageCache.retry(
                    item: retryItem,
                    overrideDataSaver: overrideDataSaver,
                    stageSize: self.view.bounds.size,
                    displayScale: self.displayScale,
                    photoService: self.photoService,
                    flightPackService: self.flightPackService,
                    dataSaverMode: self.dataSaverMode
                )
            },
            onToggleZenMode: { [weak self] in
                self?.onToggleZenMode?()
            },
            onDoubleTapFavorite: { [weak self] tappedItem in
                self?.onToggleFavorite?(tappedItem)
            },
            onOpenDetail: { [weak self] detailItem in
                self?.onOpenDetail?(detailItem)
            },
            onVerticalDragBegan: { [weak self] isUpward in
                guard let self else { return }
                self.stopAllVisibleLivePlayback()
                self.collectionView.isScrollEnabled = false
                if isUpward {
                    self.prepareUnderlayForVerticalDelete()
                }
            },
            onVerticalDragChanged: { [weak self] progress in
                self?.updateUnderlay(progress: progress)
            },
            onVerticalDragCancelled: { [weak self] in
                guard let self else { return }
                self.hideUnderlay()
                self.isVerticalCommitActive = false
                self.isPerformingInternalTransition = false
                if !self.isUserZoomedIn {
                    self.collectionView.isScrollEnabled = true
                }
            },
            onVerticalDeleteCommitStarted: { [weak self] in
                guard let self else { return }
                self.isVerticalCommitActive = true
                self.isPerformingInternalTransition = true
                self.collectionView.isScrollEnabled = false
            },
            onCommitVerticalDelete: { [weak self] deletedItem, expectedBatchID in
                guard let self else { return }
                self.handleCommittedVerticalDelete(item: deletedItem, expectedBatchID: expectedBatchID)
            },
            onZoomStateChanged: { [weak self] zoomed in
                guard let self else { return }
                guard self.isUserZoomedIn != zoomed else { return }
                self.isUserZoomedIn = zoomed
                self.collectionView.isScrollEnabled = !zoomed
                if zoomed {
                    self.stopAllVisibleLivePlayback()
                }
                self.onZoomActiveChanged?(zoomed)
            },
            onLivePlaybackStateChanged: { [weak self] playing in
                self?.updateLivePlayingState(playing)
            },
            onLivePhotoUnavailable: { [weak self] blocked in
                self?.onLivePhotoUnavailable?(blocked)
            },
            onFlightLiveUnavailable: { [weak self] in
                self?.onFlightLiveUnavailable?()
            }
        )
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if let pagerCell = cell as? PhotoPagerCell {
            pagerCell.stopLivePlayback()
            pagerCell.resetZoom(animated: false)
        }
    }

    private func handleCommittedVerticalDelete(item: MediaItem, expectedBatchID: UUID) {
        guard self.batchID == expectedBatchID,
              items.indices.contains(currentIndex),
              items[currentIndex].id == item.id else {
            hideUnderlay()
            isVerticalCommitActive = false
            isPerformingInternalTransition = false
            if !isUserZoomedIn {
                collectionView.isScrollEnabled = true
            }
            return
        }

        let deletedIndex = currentIndex
        let isLastItem = currentIndex >= items.count - 1
        if isLastItem {
            hideUnderlay()
            isVerticalCommitActive = false
            isPerformingInternalTransition = false
            collectionView.isScrollEnabled = true
            onDeleteCurrent?()
            return
        }

        let nextIndex = currentIndex + 1
        currentIndex = nextIndex
        scrollToIndexImmediately(nextIndex)
        collectionView.layoutIfNeeded()
        if let oldCell = collectionView.cellForItem(at: IndexPath(item: deletedIndex, section: 0)) as? PhotoPagerCell {
            oldCell.resetVerticalTransform()
        }
        if let nextCell = activeVisibleCell() {
            nextCell.resetVerticalTransform()
        }
        hideUnderlay()
        isVerticalCommitActive = false
        isPerformingInternalTransition = false
        collectionView.isScrollEnabled = true
        onDeleteCurrent?()
        updateCacheWindow(around: nextIndex)
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        stopAllVisibleLivePlayback()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, !items.isEmpty else { return }
        let stride = view.bounds.width + Self.interPageSpacing
        guard stride.isFinite, stride > 0 else { return }
        let rawPage = scrollView.contentOffset.x / stride
        guard rawPage.isFinite else { return }
        let livePage = max(0, min(items.count - 1, Int(rawPage.rounded())))
        updateCacheWindow(around: livePage)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === collectionView, !items.isEmpty else { return }

        // Detect deliberate swipe-left past the last photo to complete the batch cleanly.
        let stride = view.bounds.width + Self.interPageSpacing
        guard stride.isFinite, stride > 0 else { return }
        let maxOffsetX = CGFloat(max(0, items.count - 1)) * stride
        if currentIndex >= items.count - 1 && scrollView.contentOffset.x > maxOffsetX + 68 {
            HapticService.impact(.light, enabled: hapticsEnabled)
            onReachedEndOfBatch?()
            return
        }

        if !decelerate {
            settleCurrentPage(from: scrollView)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        settleCurrentPage(from: scrollView)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        settleCurrentPage(from: scrollView)
    }

    private func settleCurrentPage(from scrollView: UIScrollView) {
        guard !items.isEmpty else { return }
        let stride = view.bounds.width + Self.interPageSpacing
        guard stride.isFinite, stride > 0 else { return }
        let rawPage = scrollView.contentOffset.x / stride
        guard rawPage.isFinite else { return }
        let settled = max(0, min(items.count - 1, Int(rawPage.rounded())))

        updateCacheWindow(around: settled)
        guard settled != currentIndex else { return }
        stopAllVisibleLivePlayback()
        currentIndex = settled
        onIndexChanged?(settled)
    }
}

// MARK: - Native Cell (Zero SwiftUI Hosting, Inline Zoom + Live Photo + Vertical Delete)

@MainActor
private final class PhotoPagerCell: UICollectionViewCell, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    static let reuseID = "PhotoPagerCell"

    private let verticalContainer = UIView()
    private let backdropImageView = UIImageView()
    private let zoomScrollView = UIScrollView()
    private let zoomContentView = UIView()
    private let imageView = UIImageView()
    private let liveOverlayContainer = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    private let retryContainer = UIView()
    private let retryIconView = UIImageView()
    private let retryTitleLabel = UILabel()
    private let retrySubtitleLabel = UILabel()

    private let dragTintView = UIView()
    private let dragPill = UIView()
    private let dragPillIcon = UIImageView()
    private let dragPillLabel = UILabel()

    private var verticalPanGesture: UIPanGestureRecognizer?
    private var liveLongPressGesture: UILongPressGestureRecognizer?
    private var singleTapGesture: UITapGestureRecognizer?
    private var doubleTapGesture: UITapGestureRecognizer?

    private var item: MediaItem?
    private(set) var currentItemID: String?
    private var configuredBatchID: UUID?
    private var deleteCommitGeneration: UInt64 = 0
    private var isDeleteAnimating: Bool = false
    private var isRelayoutingZoom: Bool = false
    private var lastLayoutInnerSize: CGSize = .zero
    private var cachedPhoto: PhotoDeckImageCache.CachedPhoto?
    private var stageSize: CGSize = .zero
    private var displayScale: CGFloat = 3.0
    private var dataSaverMode: Bool = false
    private var hapticsEnabled: Bool = true
    private var isDataSaverBlocked: Bool = false
    private var isVerticalDraggingUp: Bool = false
    private var isHighResLoaded: Bool = false
    private var highResTask: Task<Void, Never>?

    private weak var photoService: PhotoLibraryService?
    private weak var flightPackService: FlightPackService?
    private nonisolated let liveCleanup = LivePlaybackCleanupBox()
    private var activeLiveToken: UUID?

    private var isLivePlaybackAllowed: (() -> Bool)?
    private var canBeginVerticalDrag: (() -> Bool)?
    private var onRetry: ((MediaItem, Bool) -> Void)?
    private var onToggleZenMode: (() -> Void)?
    private var onDoubleTapFavorite: ((MediaItem) -> Void)?
    private var onOpenDetail: ((MediaItem) -> Void)?
    private var onVerticalDragBegan: ((Bool) -> Void)?
    private var onVerticalDragChanged: ((CGFloat) -> Void)?
    private var onVerticalDragCancelled: (() -> Void)?
    private var onVerticalDeleteCommitStarted: (() -> Void)?
    private var onCommitVerticalDelete: ((MediaItem, UUID) -> Void)?
    private var onZoomStateChanged: ((Bool) -> Void)?
    private var onLivePlaybackStateChanged: ((Bool) -> Void)?
    private var onLivePhotoUnavailable: ((Bool) -> Void)?
    private var onFlightLiveUnavailable: (() -> Void)?

    private let deleteThreshold: CGFloat = -100
    private let deleteVelocityThreshold: CGFloat = -650
    private let detailThreshold: CGFloat = 95
    private let detailVelocityThreshold: CGFloat = 650

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        setupGestures()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        liveCleanup.teardownAll()
    }

    private func setupHierarchy() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = false

        verticalContainer.backgroundColor = .black
        verticalContainer.clipsToBounds = true
        contentView.addSubview(verticalContainer)

        backdropImageView.contentMode = .scaleAspectFill
        backdropImageView.clipsToBounds = true
        backdropImageView.isHidden = true
        verticalContainer.addSubview(backdropImageView)

        zoomScrollView.delegate = self
        zoomScrollView.minimumZoomScale = 1.0
        zoomScrollView.maximumZoomScale = 5.0
        zoomScrollView.bouncesZoom = true
        zoomScrollView.showsHorizontalScrollIndicator = false
        zoomScrollView.showsVerticalScrollIndicator = false
        zoomScrollView.contentInsetAdjustmentBehavior = .never
        zoomScrollView.decelerationRate = .fast
        zoomScrollView.backgroundColor = .clear
        verticalContainer.addSubview(zoomScrollView)

        zoomContentView.backgroundColor = .clear
        zoomScrollView.addSubview(zoomContentView)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        zoomContentView.addSubview(imageView)

        liveOverlayContainer.backgroundColor = .clear
        liveOverlayContainer.isHidden = true
        liveOverlayContainer.isUserInteractionEnabled = false
        zoomContentView.addSubview(liveOverlayContainer)

        spinner.color = UIColor.white.withAlphaComponent(0.65)
        spinner.hidesWhenStopped = true
        verticalContainer.addSubview(spinner)

        retryContainer.isHidden = true
        retryContainer.backgroundColor = .clear
        verticalContainer.addSubview(retryContainer)

        retryIconView.tintColor = UIColor.white.withAlphaComponent(0.72)
        retryIconView.contentMode = .scaleAspectFit
        retryContainer.addSubview(retryIconView)

        retryTitleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        retryTitleLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        retryTitleLabel.textAlignment = .center
        retryContainer.addSubview(retryTitleLabel)

        retrySubtitleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        retrySubtitleLabel.textColor = UIColor(red: 0.35, green: 0.55, blue: 0.93, alpha: 1.0)
        retrySubtitleLabel.textAlignment = .center
        retryContainer.addSubview(retrySubtitleLabel)

        dragTintView.backgroundColor = UIColor(red: 0.95, green: 0.33, blue: 0.35, alpha: 1.0)
        dragTintView.alpha = 0
        dragTintView.isUserInteractionEnabled = false
        verticalContainer.addSubview(dragTintView)

        dragPill.layer.cornerRadius = 18
        dragPill.clipsToBounds = true
        dragPill.alpha = 0
        dragPill.isUserInteractionEnabled = false
        verticalContainer.addSubview(dragPill)

        dragPillIcon.tintColor = .white
        dragPillIcon.contentMode = .scaleAspectFit
        dragPill.addSubview(dragPillIcon)

        dragPillLabel.font = .systemFont(ofSize: 13.5, weight: .bold)
        dragPillLabel.textColor = .white
        dragPill.addSubview(dragPillLabel)
    }

    private func setupGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        verticalContainer.addGestureRecognizer(doubleTap)
        self.doubleTapGesture = doubleTap

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = self
        verticalContainer.addGestureRecognizer(singleTap)
        self.singleTapGesture = singleTap

        let verticalPan = UIPanGestureRecognizer(target: self, action: #selector(handleVerticalPan(_:)))
        verticalPan.delegate = self
        verticalContainer.addGestureRecognizer(verticalPan)
        self.verticalPanGesture = verticalPan

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLiveLongPress(_:)))
        longPress.minimumPressDuration = 0.28
        longPress.delegate = self
        longPress.isEnabled = false
        verticalContainer.addGestureRecognizer(longPress)
        self.liveLongPressGesture = longPress

        let retryTap = UITapGestureRecognizer(target: self, action: #selector(handleRetryTap))
        retryContainer.addGestureRecognizer(retryTap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let innerWidth = max(0, contentView.bounds.width - PhotoPagerViewController.interPageSpacing)
        let innerHeight = contentView.bounds.height
        let innerSize = CGSize(width: innerWidth, height: innerHeight)
        let sizeChanged = innerSize != lastLayoutInnerSize

        let savedTransform = verticalContainer.transform
        verticalContainer.transform = .identity
        verticalContainer.frame = CGRect(origin: .zero, size: innerSize)
        backdropImageView.frame = verticalContainer.bounds
        zoomScrollView.frame = verticalContainer.bounds

        if innerSize.width > 0 && innerSize.height > 0 {
            if zoomScrollView.zoomScale <= 1.01 {
                zoomContentView.frame = CGRect(origin: .zero, size: innerSize)
                zoomScrollView.contentSize = innerSize
                zoomScrollView.contentInset = .zero
                imageView.frame = zoomContentView.bounds
                liveOverlayContainer.frame = zoomContentView.bounds
            } else if sizeChanged {
                let preservedScale = min(zoomScrollView.zoomScale, zoomScrollView.maximumZoomScale)
                let oldSize = zoomContentView.frame.size
                let centerRatioX: CGFloat
                let centerRatioY: CGFloat
                if oldSize.width > 0 && oldSize.height > 0 {
                    let visibleMidX = zoomScrollView.contentOffset.x + zoomScrollView.bounds.width * 0.5
                    let visibleMidY = zoomScrollView.contentOffset.y + zoomScrollView.bounds.height * 0.5
                    centerRatioX = max(0, min(1, visibleMidX / oldSize.width))
                    centerRatioY = max(0, min(1, visibleMidY / oldSize.height))
                } else {
                    centerRatioX = 0.5
                    centerRatioY = 0.5
                }

                isRelayoutingZoom = true
                zoomScrollView.setZoomScale(1.0, animated: false)
                zoomContentView.frame = CGRect(origin: .zero, size: innerSize)
                imageView.frame = zoomContentView.bounds
                liveOverlayContainer.frame = zoomContentView.bounds
                zoomScrollView.contentSize = innerSize
                zoomScrollView.contentInset = .zero
                zoomScrollView.setZoomScale(preservedScale, animated: false)

                let contentFrame = zoomContentView.frame
                let offsetX = max((innerSize.width - contentFrame.width) * 0.5, 0)
                let offsetY = max((innerSize.height - contentFrame.height) * 0.5, 0)
                zoomScrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: offsetY, right: offsetX)

                let maxOffsetX = max(-offsetX, contentFrame.width - innerSize.width + offsetX)
                let maxOffsetY = max(-offsetY, contentFrame.height - innerSize.height + offsetY)
                let targetOffsetX = min(maxOffsetX, max(-offsetX, contentFrame.width * centerRatioX - innerSize.width * 0.5))
                let targetOffsetY = min(maxOffsetY, max(-offsetY, contentFrame.height * centerRatioY - innerSize.height * 0.5))
                zoomScrollView.contentOffset = CGPoint(x: targetOffsetX, y: targetOffsetY)
                isRelayoutingZoom = false
            }
            lastLayoutInnerSize = innerSize
        }

        spinner.center = CGPoint(x: innerWidth * 0.5, y: innerHeight * 0.5)
        layoutRetryContainer(in: innerSize)
        dragTintView.frame = verticalContainer.bounds
        verticalContainer.transform = savedTransform
    }

    private func layoutRetryContainer(in size: CGSize) {
        retryContainer.frame = CGRect(origin: .zero, size: size)
        let centerX = size.width * 0.5
        let centerY = size.height * 0.5
        retryIconView.frame = CGRect(x: centerX - 20, y: centerY - 46, width: 40, height: 36)
        retryTitleLabel.frame = CGRect(x: 24, y: centerY + 2, width: max(0, size.width - 48), height: 22)
        retrySubtitleLabel.frame = CGRect(x: 24, y: centerY + 28, width: max(0, size.width - 48), height: 20)
    }

    func updateStageWidth(_ width: CGFloat, height: CGFloat) {
        stageSize = CGSize(width: width, height: height)
        setNeedsLayout()
        layoutIfNeeded()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        deleteCommitGeneration &+= 1
        isDeleteAnimating = false
        verticalPanGesture?.isEnabled = true
        configuredBatchID = nil
        highResTask?.cancel()
        highResTask = nil
        isHighResLoaded = false
        stopLivePlayback()
        resetZoom(animated: false)
        resetVerticalTransform()
        item = nil
        currentItemID = nil
        cachedPhoto = nil
        backdropImageView.image = nil
        backdropImageView.isHidden = true
        imageView.image = nil
        retryContainer.isHidden = true
        spinner.stopAnimating()
    }

    func configure(
        item: MediaItem,
        batchID: UUID,
        cached: PhotoDeckImageCache.CachedPhoto?,
        isFailed: Bool,
        isDataSaverBlocked: Bool,
        stageSize: CGSize,
        displayScale: CGFloat,
        photoService: PhotoLibraryService,
        flightPackService: FlightPackService,
        dataSaverMode: Bool,
        hapticsEnabled: Bool,
        isLivePlaybackAllowed: @escaping () -> Bool,
        canBeginVerticalDrag: @escaping () -> Bool,
        onRetry: @escaping (MediaItem, Bool) -> Void,
        onToggleZenMode: @escaping () -> Void,
        onDoubleTapFavorite: @escaping (MediaItem) -> Void,
        onOpenDetail: @escaping (MediaItem) -> Void,
        onVerticalDragBegan: @escaping (Bool) -> Void,
        onVerticalDragChanged: @escaping (CGFloat) -> Void,
        onVerticalDragCancelled: @escaping () -> Void,
        onVerticalDeleteCommitStarted: @escaping () -> Void,
        onCommitVerticalDelete: @escaping (MediaItem, UUID) -> Void,
        onZoomStateChanged: @escaping (Bool) -> Void,
        onLivePlaybackStateChanged: @escaping (Bool) -> Void,
        onLivePhotoUnavailable: @escaping (Bool) -> Void,
        onFlightLiveUnavailable: @escaping () -> Void
    ) {
        self.deleteCommitGeneration &+= 1
        self.isDeleteAnimating = false
        self.verticalPanGesture?.isEnabled = true
        self.configuredBatchID = batchID
        self.item = item
        self.currentItemID = item.id
        self.stageSize = stageSize
        self.displayScale = displayScale
        self.photoService = photoService
        self.flightPackService = flightPackService
        self.dataSaverMode = dataSaverMode
        self.hapticsEnabled = hapticsEnabled
        self.isLivePlaybackAllowed = isLivePlaybackAllowed
        self.canBeginVerticalDrag = canBeginVerticalDrag
        self.onRetry = onRetry
        self.onToggleZenMode = onToggleZenMode
        self.onDoubleTapFavorite = onDoubleTapFavorite
        self.onOpenDetail = onOpenDetail
        self.onVerticalDragBegan = onVerticalDragBegan
        self.onVerticalDragChanged = onVerticalDragChanged
        self.onVerticalDragCancelled = onVerticalDragCancelled
        self.onVerticalDeleteCommitStarted = onVerticalDeleteCommitStarted
        self.onCommitVerticalDelete = onCommitVerticalDelete
        self.onZoomStateChanged = onZoomStateChanged
        self.onLivePlaybackStateChanged = onLivePlaybackStateChanged
        self.onLivePhotoUnavailable = onLivePhotoUnavailable
        self.onFlightLiveUnavailable = onFlightLiveUnavailable

        liveLongPressGesture?.isEnabled = item.isLivePhoto

        if let cached {
            applyCachedPhoto(cached)
        } else if isFailed {
            applyFailure(isDataSaverBlocked: isDataSaverBlocked)
        } else {
            cachedPhoto = nil
            imageView.image = nil
            backdropImageView.image = nil
            backdropImageView.isHidden = true
            retryContainer.isHidden = true
            spinner.startAnimating()
        }
    }

    func applyCachedPhoto(_ cached: PhotoDeckImageCache.CachedPhoto) {
        guard let item else { return }
        self.cachedPhoto = cached
        self.isDataSaverBlocked = false
        spinner.stopAnimating()
        retryContainer.isHidden = true

        let isContained = item.category == .screenshots || cached.isLandscapeOrSquare
        if isContained {
            backdropImageView.isHidden = false
            backdropImageView.image = cached.backdrop
            imageView.contentMode = .scaleAspectFit
        } else {
            backdropImageView.isHidden = true
            backdropImageView.image = nil
            imageView.contentMode = .scaleAspectFill
        }

        if !isHighResLoaded {
            imageView.image = cached.image
        }
    }

    func applyFailure(isDataSaverBlocked: Bool) {
        self.isDataSaverBlocked = isDataSaverBlocked
        spinner.stopAnimating()
        imageView.image = nil
        backdropImageView.image = nil
        backdropImageView.isHidden = true
        retryContainer.isHidden = false

        let symbol = isDataSaverBlocked ? "icloud.and.arrow.down" : "icloud.slash"
        retryIconView.image = UIImage(systemName: symbol)
        retryTitleLabel.text = isDataSaverBlocked ? "省流量模式 · 未自动下载" : "加载失败，轻点重试"
        retrySubtitleLabel.text = isDataSaverBlocked ? "轻点仅下载此原图" : nil
    }

    func resetVerticalTransform() {
        verticalContainer.transform = .identity
        dragTintView.alpha = 0
        dragPill.alpha = 0
        isVerticalDraggingUp = false
    }

    func playUndoEntrance(from offset: CGPoint) {
        verticalContainer.transform = CGAffineTransform(translationX: offset.x, y: offset.y)
        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.3,
            options: [.allowUserInteraction]
        ) {
            self.verticalContainer.transform = .identity
        }
    }

    func resetZoom(animated: Bool) {
        highResTask?.cancel()
        highResTask = nil
        if zoomScrollView.zoomScale > 1.01 {
            zoomScrollView.setZoomScale(1.0, animated: animated)
            zoomScrollView.contentInset = .zero
            zoomScrollView.contentOffset = .zero
            setNeedsLayout()
        }
    }

    func toggleProgrammaticZoom() {
        guard cachedPhoto != nil else { return }
        if zoomScrollView.zoomScale > 1.05 {
            zoomScrollView.setZoomScale(1.0, animated: true)
        } else {
            let targetScale: CGFloat = 2.5
            let bounds = zoomScrollView.bounds
            let width = bounds.width / targetScale
            let height = bounds.height / targetScale
            let rect = CGRect(
                x: (bounds.width - width) * 0.5,
                y: (bounds.height - height) * 0.5,
                width: width,
                height: height
            )
            zoomScrollView.zoom(to: rect, animated: true)
        }
    }

    // MARK: - UIScrollViewDelegate (Inline Zoom)

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        guard scrollView === zoomScrollView, cachedPhoto != nil else { return nil }
        return zoomContentView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard scrollView === zoomScrollView, !isRelayoutingZoom else { return }
        let boundsSize = scrollView.bounds.size
        let contentFrame = zoomContentView.frame
        let offsetX = max((boundsSize.width - contentFrame.width) * 0.5, 0)
        let offsetY = max((boundsSize.height - contentFrame.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: offsetY, right: offsetX)

        let zoomed = scrollView.zoomScale > 1.02
        if zoomed && !isHighResLoaded {
            loadHighResolutionUpgradeIfNeeded()
        }
        onZoomStateChanged?(zoomed)
    }

    private func loadHighResolutionUpgradeIfNeeded() {
        guard highResTask == nil,
              let item,
              let photoService,
              let flightPackService else {
            return
        }
        let targetID = item.id
        let asset = item.asset
        let isFlight = flightPackService.isFlightModeActive
        let preferOffline = isFlight || flightPackService.containsEntry(id: targetID)
        let allowNetwork = !isFlight && !dataSaverMode
        let safeScale = (displayScale.isFinite && displayScale > 0) ? displayScale : 3.0
        let safeW = (stageSize.width.isFinite && stageSize.width > 0) ? stageSize.width : 390
        let safeH = (stageSize.height.isFinite && stageSize.height > 0) ? stageSize.height : 844
        let target = CGSize(
            width: min(max(safeW * safeScale * 2.0, 1600), 2800),
            height: min(max(safeH * safeScale * 2.0, 1600), 2800)
        )

        highResTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.currentItemID == targetID {
                    self.highResTask = nil
                }
            }

            if preferOffline, let localImage = await flightPackService.loadLocalImage(for: targetID) {
                guard let self, !Task.isCancelled, self.currentItemID == targetID else { return }
                let decoded = await Task.detached(priority: .userInitiated) {
                    localImage.preparingForDisplay() ?? localImage
                }.value
                guard !Task.isCancelled, self.currentItemID == targetID else { return }
                self.isHighResLoaded = true
                self.imageView.image = decoded
                return
            }

            let highRes = await photoService.requestImage(
                for: asset,
                targetSize: target,
                contentMode: .aspectFit,
                allowNetwork: allowNetwork
            )
            guard let self, !Task.isCancelled, self.currentItemID == targetID, let highRes else { return }
            if allowNetwork {
                photoService.markAssetLocallyAvailable(targetID)
            }
            let decoded = await Task.detached(priority: .userInitiated) {
                highRes.preparingForDisplay() ?? highRes
            }.value
            guard !Task.isCancelled, self.currentItemID == targetID else { return }
            self.isHighResLoaded = true
            self.imageView.image = decoded
        }
    }

    // MARK: - Gestures

    @objc private func handleSingleTap() {
        guard cachedPhoto != nil, zoomScrollView.zoomScale <= 1.02 else { return }
        onToggleZenMode?()
    }

    @objc private func handleDoubleTap() {
        guard let item, cachedPhoto != nil else { return }
        if zoomScrollView.zoomScale > 1.05 {
            zoomScrollView.setZoomScale(1.0, animated: true)
        } else {
            onDoubleTapFavorite?(item)
        }
    }

    @objc private func handleRetryTap() {
        guard let item else { return }
        HapticService.selection(enabled: hapticsEnabled)
        retryContainer.isHidden = true
        spinner.startAnimating()
        onRetry?(item, isDataSaverBlocked)
    }

    @objc private func handleLiveLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            HapticService.impact(.light, enabled: hapticsEnabled)
            startLivePlayback()
        }
    }

    @objc private func handleVerticalPan(_ gesture: UIPanGestureRecognizer) {
        guard let item else { return }
        let translation = gesture.translation(in: contentView)
        let velocity = gesture.velocity(in: contentView)

        switch gesture.state {
        case .began:
            isVerticalDraggingUp = velocity.y < 0 || translation.y < 0
            onVerticalDragBegan?(isVerticalDraggingUp)

        case .changed:
            let ty = translation.y
            if ty < 0 {
                let p = min(1, max(0, abs(ty) / abs(deleteThreshold)))
                verticalContainer.transform = CGAffineTransform(translationX: 0, y: ty)
                updateDragCue(
                    isDelete: true,
                    progress: p,
                    text: p >= 0.9 ? "松手删除" : "上滑删除"
                )
                onVerticalDragChanged?(p)
            } else {
                let p = min(1, max(0, ty / detailThreshold))
                verticalContainer.transform = CGAffineTransform(translationX: 0, y: ty * 0.55)
                updateDragCue(
                    isDelete: false,
                    progress: p,
                    text: p >= 0.9 ? "松手查看详情" : "下滑查看详情"
                )
                onVerticalDragChanged?(0)
            }

        case .ended:
            let ty = translation.y
            let vy = velocity.y

            if ty < deleteThreshold || vy < deleteVelocityThreshold {
                guard !isDeleteAnimating, let expectedBatchID = configuredBatchID else { return }
                let expectedItemID = item.id
                let expectedGeneration = deleteCommitGeneration
                isDeleteAnimating = true
                verticalPanGesture?.isEnabled = false
                liveLongPressGesture?.isEnabled = false
                onVerticalDeleteCommitStarted?()

                HapticService.impact(.medium, enabled: hapticsEnabled)
                let flyY = -(verticalContainer.bounds.height + 80)
                UIView.animate(
                    withDuration: 0.18,
                    delay: 0,
                    options: [.curveEaseOut]
                ) {
                    self.verticalContainer.transform = CGAffineTransform(translationX: 0, y: flyY)
                    self.onVerticalDragChanged?(1.0)
                } completion: { [weak self] _ in
                    guard let self else { return }
                    self.verticalPanGesture?.isEnabled = true
                    self.liveLongPressGesture?.isEnabled = self.item?.isLivePhoto ?? false
                    guard self.deleteCommitGeneration == expectedGeneration,
                          self.isDeleteAnimating,
                          self.currentItemID == expectedItemID,
                          self.configuredBatchID == expectedBatchID else {
                        self.isDeleteAnimating = false
                        return
                    }
                    self.isDeleteAnimating = false
                    self.onCommitVerticalDelete?(item, expectedBatchID)
                }
                return
            }

            if ty > detailThreshold || vy > detailVelocityThreshold {
                HapticService.impact(.light, enabled: hapticsEnabled)
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    usingSpringWithDamping: 0.86,
                    initialSpringVelocity: 0.3
                ) {
                    self.resetVerticalTransform()
                }
                onVerticalDragCancelled?()
                onOpenDetail?(item)
                return
            }

            UIView.animate(
                withDuration: 0.26,
                delay: 0,
                usingSpringWithDamping: 0.86,
                initialSpringVelocity: 0.3,
                options: [.allowUserInteraction]
            ) {
                self.resetVerticalTransform()
                self.onVerticalDragChanged?(0)
            } completion: { [weak self] _ in
                self?.onVerticalDragCancelled?()
            }

        case .cancelled, .failed:
            UIView.animate(withDuration: 0.22) {
                self.resetVerticalTransform()
            }
            onVerticalDragCancelled?()

        default:
            break
        }
    }

    private func updateDragCue(isDelete: Bool, progress: CGFloat, text: String) {
        let p = max(0, min(1, progress))
        let width = verticalContainer.bounds.width
        let height = verticalContainer.bounds.height

        if isDelete {
            dragTintView.alpha = 0.24 * p
            dragPill.backgroundColor = UIColor(red: 0.95, green: 0.33, blue: 0.35, alpha: 0.92)
            dragPillIcon.image = UIImage(systemName: "trash.fill")
        } else {
            dragTintView.alpha = 0
            dragPill.backgroundColor = UIColor.black.withAlphaComponent(0.68)
            dragPillIcon.image = UIImage(systemName: "info.circle.fill")
        }

        dragPillLabel.text = text
        let pillFont: UIFont = dragPillLabel.font ?? .systemFont(ofSize: 13.5, weight: .bold)
        let textWidth = (text as NSString).size(withAttributes: [.font: pillFont]).width
        let pillWidth = textWidth + 52
        let pillHeight: CGFloat = 36
        let pillY = isDelete ? max(96, height - 164) : 96
        dragPill.frame = CGRect(x: (width - pillWidth) * 0.5, y: pillY, width: pillWidth, height: pillHeight)
        dragPillIcon.frame = CGRect(x: 15, y: 10, width: 16, height: 16)
        dragPillLabel.frame = CGRect(x: 37, y: 0, width: textWidth + 4, height: pillHeight)
        dragPill.alpha = p > 0.08 ? p : 0
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === verticalPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            guard !isDeleteAnimating,
                  zoomScrollView.zoomScale <= 1.01,
                  (canBeginVerticalDrag?() ?? true) else {
                return false
            }
            let velocity = pan.velocity(in: contentView)
            return abs(velocity.y) > abs(velocity.x) * 1.15 && abs(velocity.y) > 20
        }

        if gestureRecognizer === liveLongPressGesture {
            return !isDeleteAnimating
                && (item?.isLivePhoto ?? false)
                && zoomScrollView.zoomScale <= 1.02
                && (isLivePlaybackAllowed?() ?? false)
        }

        if gestureRecognizer === singleTapGesture || gestureRecognizer === doubleTapGesture {
            return cachedPhoto != nil
        }

        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        return false
    }

    // MARK: - Live Photo Playback (Library PHLivePhotoView & Flight Pack AVPlayerLayer)

    func startLivePlayback() {
        guard let item,
              item.isLivePhoto,
              let photoService,
              let flightPackService,
              (isLivePlaybackAllowed?() ?? false) else {
            return
        }

        stopLivePlayback(notifyState: false)
        let token = UUID()
        let targetID = item.id
        activeLiveToken = token
        onLivePlaybackStateChanged?(true)

        if flightPackService.isFlightModeActive || flightPackService.hasCachedLiveVideo(for: targetID) {
            if let localURL = flightPackService.localLiveVideoURL(for: targetID) {
                playLocalLiveVideo(url: localURL, token: token)
                return
            }
            if flightPackService.isFlightModeActive {
                activeLiveToken = nil
                onLivePlaybackStateChanged?(false)
                onFlightLiveUnavailable?()
                return
            }
        }

        let allowNetwork = !flightPackService.isFlightModeActive && !dataSaverMode
        let safeScale = (displayScale.isFinite && displayScale > 0) ? displayScale : 3.0
        let safeHeight = (stageSize.height.isFinite && stageSize.height > 0) ? stageSize.height : 844
        let maxDim = min(max(safeHeight * safeScale * 0.72, 720), 1600)
        let asset = item.asset

        let task = Task { @MainActor [weak self] in
            let livePhoto = await photoService.requestLivePhoto(
                for: asset,
                targetSize: CGSize(width: maxDim, height: maxDim),
                allowNetwork: allowNetwork
            )
            guard let self,
                  !Task.isCancelled,
                  self.currentItemID == targetID,
                  self.activeLiveToken == token,
                  (self.isLivePlaybackAllowed?() ?? false) else {
                return
            }

            guard let livePhoto else {
                self.activeLiveToken = nil
                self.onLivePlaybackStateChanged?(false)
                self.onLivePhotoUnavailable?(!allowNetwork)
                return
            }

            self.presentPHLivePhoto(livePhoto, token: token)
        }
        liveCleanup.setTask(task)
    }

    private func playLocalLiveVideo(url: URL, token: UUID) {
        AudioSessionService.configureAmbient()
        liveOverlayContainer.subviews.forEach { $0.removeFromSuperview() }
        liveOverlayContainer.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        liveOverlayContainer.frame = zoomContentView.bounds
        liveOverlayContainer.isHidden = false

        let playerItem = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: playerItem)
        player.isMuted = false

        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.frame = liveOverlayContainer.bounds
        let isContained = (item?.category == .screenshots) || (cachedPhoto?.isLandscapeOrSquare ?? false)
        playerLayer.videoGravity = isContained ? .resizeAspect : .resizeAspectFill
        liveOverlayContainer.layer.addSublayer(playerLayer)

        let observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeLiveToken == token else { return }
                self.stopLivePlayback()
            }
        }

        liveCleanup.setPlayer(player, layer: playerLayer, endObserver: observer)
        player.play()
    }

    private func presentPHLivePhoto(_ livePhoto: PHLivePhoto, token: UUID) {
        liveOverlayContainer.subviews.forEach { $0.removeFromSuperview() }
        liveOverlayContainer.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        liveOverlayContainer.frame = zoomContentView.bounds
        liveOverlayContainer.isHidden = false

        let liveView = PHLivePhotoView(frame: liveOverlayContainer.bounds)
        liveView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let isContained = (item?.category == .screenshots) || (cachedPhoto?.isLandscapeOrSquare ?? false)
        liveView.contentMode = isContained ? .scaleAspectFit : .scaleAspectFill
        liveView.backgroundColor = .clear
        liveView.isMuted = false
        liveView.livePhoto = livePhoto

        let delegateProxy = LivePhotoDelegateProxy { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.activeLiveToken == token else { return }
                self.stopLivePlayback()
            }
        }
        liveView.delegate = delegateProxy
        liveOverlayContainer.addSubview(liveView)
        liveCleanup.setLivePhotoView(liveView, delegate: delegateProxy)
        liveView.startPlayback(with: .full)
    }

    func stopLivePlayback(notifyState: Bool = true) {
        let wasActive = activeLiveToken != nil
        activeLiveToken = nil
        liveCleanup.teardownAll()
        liveOverlayContainer.subviews.forEach { $0.removeFromSuperview() }
        liveOverlayContainer.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        liveOverlayContainer.isHidden = true
        if notifyState && wasActive {
            onLivePlaybackStateChanged?(false)
        }
    }
}

private final class LivePhotoDelegateProxy: NSObject, PHLivePhotoViewDelegate {
    private let onEnded: () -> Void

    init(onEnded: @escaping () -> Void) {
        self.onEnded = onEnded
    }

    func livePhotoView(
        _ livePhotoView: PHLivePhotoView,
        didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle
    ) {
        onEnded()
    }
}

private final class LivePlaybackCleanupBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var player: AVPlayer?
    private weak var playerLayer: AVPlayerLayer?
    private var endObserver: NSObjectProtocol?
    private weak var livePhotoView: PHLivePhotoView?
    private var delegateProxy: LivePhotoDelegateProxy?

    func setTask(_ newTask: Task<Void, Never>) {
        lock.lock()
        let old = task
        task = newTask
        lock.unlock()
        old?.cancel()
    }

    func setPlayer(_ newPlayer: AVPlayer, layer: AVPlayerLayer, endObserver observer: NSObjectProtocol) {
        lock.lock()
        player = newPlayer
        playerLayer = layer
        endObserver = observer
        lock.unlock()
    }

    func setLivePhotoView(_ view: PHLivePhotoView, delegate: LivePhotoDelegateProxy) {
        lock.lock()
        livePhotoView = view
        delegateProxy = delegate
        lock.unlock()
    }

    func teardownAll() {
        lock.lock()
        let activeTask = task
        let activePlayer = player
        let activeLayer = playerLayer
        let activeObserver = endObserver
        let activeLiveView = livePhotoView
        task = nil
        player = nil
        playerLayer = nil
        endObserver = nil
        livePhotoView = nil
        delegateProxy = nil
        lock.unlock()

        activeTask?.cancel()
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
        activePlayer?.pause()
        activeLayer?.player = nil
        activeLayer?.removeFromSuperlayer()
        activeLiveView?.delegate = nil
        activeLiveView?.stopPlayback()
        activeLiveView?.livePhoto = nil
    }
}
