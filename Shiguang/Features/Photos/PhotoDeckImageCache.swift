import Combine
import CoreGraphics
import Foundation
import Photos
import UIKit

@MainActor
final class PhotoDeckImageCache: ObservableObject {
    struct CachedPhoto {
        let image: UIImage
        let backdrop: UIImage?
        let isLandscapeOrSquare: Bool
    }

    var onImageReady: ((String, CachedPhoto) -> Void)?
    var onImageFailed: ((String, Bool) -> Void)?

    private(set) var entries: [String: CachedPhoto] = [:]
    private(set) var failedIDs: Set<String> = []
    private(set) var dataSaverBlockedIDs: Set<String> = []

    private var inFlightTasks: [String: Task<Void, Never>] = [:]
    private var allowOneTimeNetworkIDs: Set<String> = []
    private var generation: UInt64 = 0
    private var lastCurrentID: String?
    private nonisolated let observerBox = MemoryWarningObserverBox()

    init() {
        observerBox.onWarning = { [weak self] in
            Task { @MainActor [weak self] in
                self?.trimForMemoryWarning()
            }
        }
        observerBox.start()
    }

    deinit {
        observerBox.stop()
    }

    func cached(for id: String) -> CachedPhoto? {
        entries[id]
    }

    func image(for id: String) -> UIImage? {
        entries[id]?.image
    }

    func isFailed(_ id: String) -> Bool {
        failedIDs.contains(id)
    }

    func isDataSaverBlocked(_ id: String) -> Bool {
        dataSaverBlockedIDs.contains(id)
    }

    func updateWindow(
        items: [MediaItem],
        currentIndex: Int,
        stageSize: CGSize,
        displayScale: CGFloat,
        photoService: PhotoLibraryService,
        flightPackService: FlightPackService,
        dataSaverMode: Bool
    ) {
        guard !items.isEmpty else {
            clearAll()
            return
        }

        let clampedIndex = max(0, min(currentIndex, items.count - 1))
        lastCurrentID = items[clampedIndex].id

        // Keep decoded memory bounded to [currentIndex - 3 ... currentIndex + 4].
        let retainStart = max(0, clampedIndex - 3)
        let retainEnd = min(items.count, clampedIndex + 5)
        let retainIDs = Set(items[retainStart..<retainEnd].map(\.id))

        entries = entries.filter { retainIDs.contains($0.key) }
        failedIDs = failedIDs.intersection(retainIDs)
        dataSaverBlockedIDs = dataSaverBlockedIDs.intersection(retainIDs)
        allowOneTimeNetworkIDs = allowOneTimeNetworkIDs.intersection(retainIDs)

        for (id, task) in inFlightTasks where !retainIDs.contains(id) {
            task.cancel()
            inFlightTasks.removeValue(forKey: id)
        }

        // Priority order: current, next, prev, next+2, next+3, prev-2.
        let priorityOffsets = [0, 1, -1, 2, 3, -2]
        let targetSize = Self.computeTargetPixelSize(stageSize: stageSize, displayScale: displayScale)

        for offset in priorityOffsets {
            let idx = clampedIndex + offset
            guard items.indices.contains(idx) else { continue }
            let item = items[idx]
            guard entries[item.id] == nil,
                  !failedIDs.contains(item.id),
                  inFlightTasks[item.id] == nil else {
                continue
            }
            startLoad(
                for: item,
                targetSize: targetSize,
                retainIDs: retainIDs,
                photoService: photoService,
                flightPackService: flightPackService,
                dataSaverMode: dataSaverMode
            )
        }
    }

    func retry(
        item: MediaItem,
        overrideDataSaver: Bool,
        stageSize: CGSize,
        displayScale: CGFloat,
        photoService: PhotoLibraryService,
        flightPackService: FlightPackService,
        dataSaverMode: Bool
    ) {
        let id = item.id
        failedIDs.remove(id)
        dataSaverBlockedIDs.remove(id)
        if overrideDataSaver {
            allowOneTimeNetworkIDs.insert(id)
        }
        inFlightTasks[id]?.cancel()
        inFlightTasks.removeValue(forKey: id)

        var allowed = Set(entries.keys)
        allowed.insert(id)
        let targetSize = Self.computeTargetPixelSize(stageSize: stageSize, displayScale: displayScale)
        startLoad(
            for: item,
            targetSize: targetSize,
            retainIDs: allowed,
            photoService: photoService,
            flightPackService: flightPackService,
            dataSaverMode: dataSaverMode
        )
    }

    func clearAll() {
        generation &+= 1
        for task in inFlightTasks.values {
            task.cancel()
        }
        inFlightTasks.removeAll()
        entries.removeAll()
        failedIDs.removeAll()
        dataSaverBlockedIDs.removeAll()
        allowOneTimeNetworkIDs.removeAll()
        lastCurrentID = nil
    }

    func trimForMemoryWarning() {
        if let keepID = lastCurrentID, let keepEntry = entries[keepID] {
            for (id, task) in inFlightTasks where id != keepID {
                task.cancel()
                inFlightTasks.removeValue(forKey: id)
            }
            entries = [keepID: keepEntry]
        } else {
            for task in inFlightTasks.values {
                task.cancel()
            }
            inFlightTasks.removeAll()
            entries.removeAll()
        }
    }

    private func startLoad(
        for item: MediaItem,
        targetSize: CGSize,
        retainIDs: Set<String>,
        photoService: PhotoLibraryService,
        flightPackService: FlightPackService,
        dataSaverMode: Bool
    ) {
        let itemID = item.id
        let asset = item.asset
        let fallbackRatio = item.aspectRatio
        let activeGen = generation
        let preferOffline = flightPackService.isFlightModeActive || flightPackService.containsEntry(id: itemID)
        let isFlightActive = flightPackService.isFlightModeActive
        let allowNetwork = !isFlightActive && (!dataSaverMode || allowOneTimeNetworkIDs.contains(itemID))

        let task = Task { @MainActor [weak self] in
            defer {
                if let self, self.generation == activeGen {
                    self.inFlightTasks.removeValue(forKey: itemID)
                }
            }

            var loadedImage: UIImage?
            if preferOffline {
                loadedImage = await flightPackService.loadLocalImage(for: itemID)
            }

            if loadedImage == nil && !Task.isCancelled {
                loadedImage = await photoService.requestImage(
                    for: asset,
                    targetSize: targetSize,
                    contentMode: .aspectFit,
                    allowNetwork: allowNetwork
                )
                if loadedImage != nil && allowNetwork && !isFlightActive {
                    photoService.markAssetLocallyAvailable(itemID)
                }
            }

            guard let self, !Task.isCancelled, self.generation == activeGen else { return }

            guard let rawImage = loadedImage else {
                let blocked = !isFlightActive && !allowNetwork
                self.failedIDs.insert(itemID)
                if blocked {
                    self.dataSaverBlockedIDs.insert(itemID)
                } else {
                    self.dataSaverBlockedIDs.remove(itemID)
                }
                self.onImageFailed?(itemID, blocked)
                return
            }

            let prepared = await Task.detached(priority: .userInitiated) { () -> CachedPhoto in
                let decoded = rawImage.preparingForDisplay() ?? rawImage
                let ratio: CGFloat
                if decoded.size.width > 0, decoded.size.height > 0 {
                    ratio = decoded.size.width / decoded.size.height
                } else {
                    ratio = fallbackRatio
                }
                let isWideOrSquare = ratio > 0.85
                let backdrop: UIImage? = isWideOrSquare ? Self.makeSoftBackdrop(from: decoded) : nil
                return CachedPhoto(
                    image: decoded,
                    backdrop: backdrop,
                    isLandscapeOrSquare: isWideOrSquare
                )
            }.value

            guard !Task.isCancelled,
                  self.generation == activeGen,
                  retainIDs.contains(itemID) || self.lastCurrentID == itemID else {
                return
            }

            self.failedIDs.remove(itemID)
            self.dataSaverBlockedIDs.remove(itemID)
            self.entries[itemID] = prepared
            self.onImageReady?(itemID, prepared)
        }

        inFlightTasks[itemID] = task
    }

    private nonisolated static func computeTargetPixelSize(
        stageSize: CGSize,
        displayScale: CGFloat
    ) -> CGSize {
        let safeScale = (displayScale.isFinite && displayScale > 0) ? displayScale : 3.0
        let safeWidth = (stageSize.width.isFinite && stageSize.width > 0) ? stageSize.width : 390
        let safeHeight = (stageSize.height.isFinite && stageSize.height > 0) ? stageSize.height : 844
        let pixelWidth = min(max(safeWidth * safeScale, 720), 1440)
        let pixelHeight = min(max(safeHeight * safeScale, 960), 1920)
        return CGSize(width: pixelWidth, height: pixelHeight)
    }

    /// Generates a tiny (~36px) pre-softened color-field backdrop off the main thread
    /// so wide/screenshot photos fill the screen edge-to-edge with zero live blur cost.
    private nonisolated static func makeSoftBackdrop(from image: UIImage) -> UIImage? {
        let microSize = CGSize(width: 10, height: 10)
        let outputSize = CGSize(width: 36, height: 36)

        let microFormat = UIGraphicsImageRendererFormat()
        microFormat.scale = 1.0
        microFormat.opaque = true
        let microRenderer = UIGraphicsImageRenderer(size: microSize, format: microFormat)
        let micro = microRenderer.image { ctx in
            ctx.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: microSize))
        }

        let outputFormat = UIGraphicsImageRendererFormat()
        outputFormat.scale = 1.0
        outputFormat.opaque = true
        let outputRenderer = UIGraphicsImageRenderer(size: outputSize, format: outputFormat)
        return outputRenderer.image { ctx in
            ctx.cgContext.interpolationQuality = .high
            micro.draw(in: CGRect(origin: .zero, size: outputSize))
            UIColor.black.withAlphaComponent(0.28).setFill()
            ctx.fill(CGRect(origin: .zero, size: outputSize))
        }
    }
}

private final class MemoryWarningObserverBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: NSObjectProtocol?
    var onWarning: (() -> Void)?

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onWarning?()
        }
    }

    func stop() {
        lock.lock()
        let activeToken = token
        token = nil
        lock.unlock()
        if let activeToken {
            NotificationCenter.default.removeObserver(activeToken)
        }
    }
}
