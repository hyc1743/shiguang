import AVFoundation
import Combine
import CoreLocation
import Foundation
import ImageIO
import Photos
import UIKit

@MainActor
final class PhotoLibraryService: ObservableObject {
    @Published private(set) var authorizationState: PhotoAuthorizationState
    @Published private(set) var libraryRevision: Int = 0

    private let imageManager = PHCachingImageManager()
    private let fileSizeCache = FileSizeCache()
    private nonisolated let changeObserverProxy = PhotoLibraryChangeProxy()
    private var isObservingChanges = false
    private var revisionDebounceTask: Task<Void, Never>?

    init() {
        let initialStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        self.authorizationState = Self.mapAuthorizationStatus(initialStatus)
        changeObserverProxy.onChange = { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleLibraryRevisionIncrement()
            }
        }
        registerChangeObserverIfNeeded()
    }

    private func scheduleLibraryRevisionIncrement() {
        guard revisionDebounceTask == nil else { return }
        revisionDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, !Task.isCancelled else { return }
            self.revisionDebounceTask = nil
            self.libraryRevision += 1
        }
    }

    deinit {
        if changeObserverProxy.markUnregisteredIfNeeded() {
            PHPhotoLibrary.shared().unregisterChangeObserver(changeObserverProxy)
        }
    }

    // MARK: - Authorization

    func refreshAuthorizationStatus() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let mapped = Self.mapAuthorizationStatus(status)
        if mapped != authorizationState {
            authorizationState = mapped
        }
        registerChangeObserverIfNeeded()
    }

    func requestAuthorization() async -> PhotoAuthorizationState {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        let mapped = Self.mapAuthorizationStatus(status)
        authorizationState = mapped
        registerChangeObserverIfNeeded()
        return mapped
    }

    private func registerChangeObserverIfNeeded() {
        guard authorizationState.canReadAssets, !isObservingChanges else { return }
        PHPhotoLibrary.shared().register(changeObserverProxy)
        changeObserverProxy.markRegistered()
        isObservingChanges = true
    }

    private static func mapAuthorizationStatus(_ status: PHAuthorizationStatus) -> PhotoAuthorizationState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .limited:
            return .limited
        case .authorized:
            return .authorized
        @unknown default:
            return .denied
        }
    }

    // MARK: - Pure Static Helpers (Unit-Testable)

    nonisolated static func selectRandomSample<T>(
        from items: [T],
        id: (T) -> String,
        size: Int,
        seenIDs: Set<String>,
        prioritizeUnseen: Bool
    ) -> [T] {
        guard size > 0, !items.isEmpty else { return [] }

        var uniqueItems: [T] = []
        uniqueItems.reserveCapacity(items.count)
        var seenLocal = Set<String>()
        for item in items {
            let itemID = id(item)
            if seenLocal.insert(itemID).inserted {
                uniqueItems.append(item)
            }
        }

        if !prioritizeUnseen {
            return Array(uniqueItems.shuffled().prefix(size))
        }

        var unseen: [T] = []
        var seen: [T] = []
        unseen.reserveCapacity(uniqueItems.count)
        for item in uniqueItems {
            if seenIDs.contains(id(item)) {
                seen.append(item)
            } else {
                unseen.append(item)
            }
        }

        unseen.shuffle()
        if unseen.count >= size {
            return Array(unseen.prefix(size))
        }

        seen.shuffle()
        let combined = unseen + seen
        return Array(combined.prefix(size))
    }

    nonisolated static func dayInterval(for date: Date, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return (start, end)
    }

    // MARK: - Fetching

    func fetchAssets(in category: MediaCategory) -> [PHAsset] {
        guard authorizationState.canReadAssets,
              let result = fetchResult(for: category) else {
            return []
        }

        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        return assets
    }

    func countAssets(in category: MediaCategory) -> Int {
        guard authorizationState.canReadAssets,
              let result = fetchResult(for: category) else {
            return 0
        }
        return result.count
    }

    func sampleBatch(
        category: MediaCategory,
        size: Int,
        seenIDs: Set<String>,
        prioritizeUnseen: Bool,
        excluding: Set<String> = []
    ) -> [MediaItem] {
        guard size > 0 else { return [] }
        let rawAssets = fetchAssets(in: category)
        let candidateAssets: [PHAsset]
        if excluding.isEmpty {
            candidateAssets = rawAssets
        } else {
            candidateAssets = rawAssets.filter { !excluding.contains($0.localIdentifier) }
        }

        let sampled = Self.selectRandomSample(
            from: candidateAssets,
            id: { $0.localIdentifier },
            size: size,
            seenIDs: seenIDs,
            prioritizeUnseen: prioritizeUnseen
        )

        return sampled.map { asset in
            MediaItem(
                asset: asset,
                category: category,
                estimatedBytes: fileSizeCache.value(for: asset.localIdentifier) ?? 0
            )
        }
    }

    func fetchMediaItems(byLocalIdentifiers ids: [String]) -> [MediaItem] {
        guard authorizationState.canReadAssets, !ids.isEmpty else { return [] }

        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byID: [String: PHAsset] = [:]
        byID.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            byID[asset.localIdentifier] = asset
        }

        var ordered: [MediaItem] = []
        ordered.reserveCapacity(byID.count)
        var visited = Set<String>()
        for id in ids {
            guard visited.insert(id).inserted, let asset = byID[id] else { continue }
            ordered.append(
                MediaItem(
                    asset: asset,
                    category: Self.inferCategory(for: asset),
                    estimatedBytes: fileSizeCache.value(for: id) ?? 0
                )
            )
        }
        return ordered
    }

    func fetchAssetsOnSameDay(as date: Date) -> [MediaItem] {
        guard authorizationState.canReadAssets else { return [] }

        let interval = Self.dayInterval(for: date)
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
            interval.start as NSDate,
            interval.end as NSDate,
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        let result = PHAsset.fetchAssets(with: options)
        var items: [MediaItem] = []
        items.reserveCapacity(result.count)
        let cache = fileSizeCache
        result.enumerateObjects { asset, _, _ in
            items.append(
                MediaItem(
                    asset: asset,
                    category: Self.inferCategory(for: asset),
                    estimatedBytes: cache.value(for: asset.localIdentifier) ?? 0
                )
            )
        }
        return items
    }

    private func fetchResult(for category: MediaCategory) -> PHFetchResult<PHAsset>? {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        switch category {
        case .photos:
            options.predicate = NSPredicate(
                format: "(mediaSubtypes & %d) == 0",
                Int(PHAssetMediaSubtype.photoScreenshot.rawValue)
            )
            return PHAsset.fetchAssets(with: .image, options: options)

        case .screenshots:
            return fetchSmartAlbumAssets(subtype: .smartAlbumScreenshots, options: options)

        case .selfies:
            return fetchSmartAlbumAssets(subtype: .smartAlbumSelfPortraits, options: options)

        case .livePhotos:
            return fetchSmartAlbumAssets(subtype: .smartAlbumLivePhotos, options: options)

        case .animated:
            return fetchSmartAlbumAssets(subtype: .smartAlbumAnimated, options: options)

        case .videos:
            return PHAsset.fetchAssets(with: .video, options: options)
        }
    }

    private func fetchSmartAlbumAssets(
        subtype: PHAssetCollectionSubtype,
        options: PHFetchOptions
    ) -> PHFetchResult<PHAsset>? {
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum,
            subtype: subtype,
            options: nil
        )
        guard let collection = collections.firstObject else { return nil }
        return PHAsset.fetchAssets(in: collection, options: options)
    }

    private static func inferCategory(for asset: PHAsset) -> MediaCategory {
        if asset.mediaType == .video {
            return .videos
        }
        if asset.mediaSubtypes.contains(.photoScreenshot) {
            return .screenshots
        }
        if asset.mediaSubtypes.contains(.photoLive) {
            return .livePhotos
        }
        return .photos
    }

    // MARK: - Caching

    func startCaching(assets: [PHAsset], targetSize: CGSize) {
        guard authorizationState.canReadAssets, !assets.isEmpty else { return }
        let safeSize = Self.sanitizedTargetSize(targetSize)
        let options = makeImageOptions(targetSize: safeSize, allowNetwork: true)
        imageManager.startCachingImages(
            for: assets,
            targetSize: safeSize,
            contentMode: .aspectFit,
            options: options
        )
    }

    func stopCaching(assets: [PHAsset], targetSize: CGSize) {
        guard !assets.isEmpty else { return }
        let safeSize = Self.sanitizedTargetSize(targetSize)
        let options = makeImageOptions(targetSize: safeSize, allowNetwork: true)
        imageManager.stopCachingImages(
            for: assets,
            targetSize: safeSize,
            contentMode: .aspectFit,
            options: options
        )
    }

    private func makeImageOptions(targetSize: CGSize, allowNetwork: Bool) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.resizeMode = (targetSize == PHImageManagerMaximumSize) ? .none : .fast
        return options
    }

    private static func sanitizedTargetSize(_ size: CGSize) -> CGSize {
        if size == PHImageManagerMaximumSize {
            return size
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return CGSize(width: 1024, height: 1024)
        }
        return size
    }

    // MARK: - Media Requests

    func requestImage(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFit,
        allowNetwork: Bool = true
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let safeSize = Self.sanitizedTargetSize(targetSize)
        let options = makeImageOptions(targetSize: safeSize, allowNetwork: allowNetwork)
        let manager = imageManager
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<UIImage?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestImage(
                    for: asset,
                    targetSize: safeSize,
                    contentMode: contentMode,
                    options: options
                ) { image, info in
                    let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    let hasError = info?[PHImageErrorKey] != nil

                    if isDegraded && !isCancelled && !hasError {
                        return
                    }
                    once.resume(returning: isCancelled ? nil : image)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    func requestLivePhoto(for asset: PHAsset, targetSize: CGSize) async -> PHLivePhoto? {
        guard !Task.isCancelled, asset.mediaSubtypes.contains(.photoLive) else { return nil }
        let safeSize = Self.sanitizedTargetSize(targetSize)
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let manager = imageManager
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<PHLivePhoto?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestLivePhoto(
                    for: asset,
                    targetSize: safeSize,
                    contentMode: .aspectFit,
                    options: options
                ) { livePhoto, info in
                    let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    let hasError = info?[PHImageErrorKey] != nil

                    if isDegraded && !isCancelled && !hasError {
                        return
                    }
                    once.resume(returning: isCancelled ? nil : livePhoto)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    func requestPlayerItem(for asset: PHAsset) async -> AVPlayerItem? {
        guard !Task.isCancelled, asset.mediaType == .video else { return nil }
        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.version = .current
        options.isNetworkAccessAllowed = true
        let manager = imageManager
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<AVPlayerItem?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestPlayerItem(forVideo: asset, options: options) { playerItem, info in
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    once.resume(returning: isCancelled ? nil : playerItem)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    func requestShareItems(for asset: PHAsset) async -> [Any] {
        guard !Task.isCancelled else { return [] }

        let resources = await Task.detached(priority: .utility) { () -> [PHAssetResource] in
            let shareRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("ShiguangShare", isDirectory: true)
            Self.cleanupStaleShareFiles(in: shareRoot, olderThan: 600)
            return PHAssetResource.assetResources(for: asset)
        }.value

        guard !Task.isCancelled else { return [] }

        if asset.mediaType == .video {
            let candidates: [PHAssetResource] = [
                resources.first(where: { $0.type == .fullSizeVideo }),
                resources.first(where: { $0.type == .video })
            ].compactMap { $0 }

            for resource in candidates {
                guard !Task.isCancelled else { return [] }
                if let exportedURL = await exportResourceToTemporaryURL(resource: resource, fallbackName: "video.mov") {
                    return [exportedURL]
                }
            }

            if !Task.isCancelled, let avURL = await requestVideoAssetURL(for: asset) {
                return [avURL]
            }
            return []
        }

        let imageCandidates: [PHAssetResource] = [
            resources.first(where: { $0.type == .fullSizePhoto }),
            resources.first(where: { $0.type == .photo }),
            resources.first(where: { $0.type == .alternatePhoto })
        ].compactMap { $0 }

        for resource in imageCandidates {
            guard !Task.isCancelled else { return [] }
            if let exportedURL = await exportResourceToTemporaryURL(resource: resource, fallbackName: "photo.jpg") {
                return [exportedURL]
            }
        }

        guard !Task.isCancelled else { return [] }
        // Bounded fallback avoids decoding 48MP/ProRAW bitmaps into memory on low-RAM devices.
        if let image = await requestImage(
            for: asset,
            targetSize: CGSize(width: 2_048, height: 2_048),
            contentMode: .aspectFit,
            allowNetwork: true
        ) {
            return [image]
        }
        return []
    }

    private func exportResourceToTemporaryURL(
        resource: PHAssetResource,
        fallbackName: String
    ) async -> URL? {
        guard !Task.isCancelled else { return nil }

        let shareRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShiguangShare", isDirectory: true)
        let dirURL = shareRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)

        let rawName = resource.originalFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = rawName.isEmpty ? fallbackName : (rawName as NSString).lastPathComponent
        let safeName = (baseName.isEmpty || baseName == "." || baseName == "..") ? fallbackName : baseName
        let fileURL = dirURL.appendingPathComponent(safeName)

        let fileHandle: FileHandle? = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                guard fm.createFile(atPath: fileURL.path, contents: nil) else {
                    try? fm.removeItem(at: dirURL)
                    return nil
                }
                return try FileHandle(forWritingTo: fileURL)
            } catch {
                try? fm.removeItem(at: dirURL)
                return nil
            }
        }.value

        guard let fileHandle else { return nil }
        guard !Task.isCancelled else {
            try? fileHandle.close()
            try? FileManager.default.removeItem(at: dirURL)
            return nil
        }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let cancellation = AssetResourceCancellation()
        let writer = StreamingFileWriter(handle: fileHandle)
        let once = ResumeOnce<URL?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    writer.closeAndDelete(directory: dirURL)
                    once.resume(returning: nil)
                    return
                }
                let requestID = PHAssetResourceManager.default().requestData(
                    for: resource,
                    options: options,
                    dataReceivedHandler: { chunk in
                        writer.append(chunk)
                    },
                    completionHandler: { error in
                        let didWriteCleanly = writer.finish(succeeded: error == nil)
                        if didWriteCleanly && !Task.isCancelled {
                            if !once.resume(returning: fileURL) {
                                try? FileManager.default.removeItem(at: dirURL)
                            }
                        } else {
                            try? FileManager.default.removeItem(at: dirURL)
                            once.resume(returning: nil)
                        }
                    }
                )
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            if once.resume(returning: nil) {
                writer.closeAndDelete(directory: dirURL)
            }
        }
    }

    private nonisolated static func cleanupStaleShareFiles(in rootURL: URL, olderThan maxAge: TimeInterval) {
        let fileManager = FileManager.default
        guard let children = try? fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for child in children {
            let modified = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff {
                try? fileManager.removeItem(at: child)
            }
        }
    }

    private func requestVideoAssetURL(for asset: PHAsset) async -> URL? {
        guard !Task.isCancelled else { return nil }
        let options = PHVideoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let manager = imageManager
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<URL?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    guard !isCancelled, let urlAsset = avAsset as? AVURLAsset else {
                        once.resume(returning: nil)
                        return
                    }
                    once.resume(returning: urlAsset.url)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    // MARK: - File Size & Metadata

    func estimateFileSize(for asset: PHAsset) async -> Int64 {
        let id = asset.localIdentifier
        if let cached = fileSizeCache.value(for: id) {
            return cached
        }

        let computed = await Task.detached(priority: .utility) { () -> Int64 in
            let resources = PHAssetResource.assetResources(for: asset)
            return Self.computeEstimatedBytes(from: resources, isVideo: asset.mediaType == .video)
        }.value

        if computed > 0 {
            fileSizeCache.setValue(computed, for: id)
        }
        return computed
    }

    private nonisolated static func computeEstimatedBytes(
        from resources: [PHAssetResource],
        isVideo: Bool
    ) -> Int64 {
        func bytes(for resource: PHAssetResource) -> Int64 {
            let selector = NSSelectorFromString("fileSize")
            guard resource.responds(to: selector),
                  let rawValue = resource.value(forKey: "fileSize") else {
                return 0
            }
            if let int64Value = rawValue as? Int64 {
                return max(0, int64Value)
            }
            if let number = rawValue as? NSNumber {
                return max(0, number.int64Value)
            }
            return 0
        }

        if isVideo {
            if let full = resources.first(where: { $0.type == .fullSizeVideo }) {
                let size = bytes(for: full)
                if size > 0 { return size }
            }
            if let original = resources.first(where: { $0.type == .video }) {
                let size = bytes(for: original)
                if size > 0 { return size }
            }
        } else {
            var total: Int64 = 0
            if let fullPhoto = resources.first(where: { $0.type == .fullSizePhoto }) {
                total += bytes(for: fullPhoto)
                if let fullPaired = resources.first(where: { $0.type == .fullSizePairedVideo }) {
                    total += bytes(for: fullPaired)
                }
            } else if let photo = resources.first(where: { $0.type == .photo })
                        ?? resources.first(where: { $0.type == .alternatePhoto }) {
                total += bytes(for: photo)
                if let paired = resources.first(where: { $0.type == .pairedVideo }) {
                    total += bytes(for: paired)
                }
            }
            if total > 0 { return total }
        }

        return resources.lazy.map(bytes(for:)).first(where: { $0 > 0 }) ?? 0
    }

    func loadMetadata(for item: MediaItem) async -> PhotoMetadata {
        let asset = item.asset
        async let sizeTask = estimateFileSize(for: asset)
        async let fileNameTask = Self.resolveOriginalFilename(for: asset)

        let exif: ExtractedExif
        if item.isVideo {
            exif = .empty
        } else {
            let data = await requestImageData(for: asset)
            exif = await Task.detached(priority: .utility) {
                Self.extractExif(from: data)
            }.value
        }

        let fileSizeBytes = await sizeTask
        let fileName = await fileNameTask
        let location = asset.location
        let validCoordinate: CLLocationCoordinate2D?
        if let location, CLLocationCoordinate2DIsValid(location.coordinate) {
            validCoordinate = location.coordinate
        } else {
            validCoordinate = nil
        }
        let altitudeMeters: Double?
        if let location, validCoordinate != nil, location.verticalAccuracy >= 0, location.altitude.isFinite {
            altitudeMeters = location.altitude
        } else {
            altitudeMeters = nil
        }

        return PhotoMetadata(
            localIdentifier: item.id,
            creationDate: item.creationDate,
            relativeDateText: Formatters.formatRelativeDate(item.creationDate),
            fullDateText: Formatters.formatFullDate(item.creationDate),
            deviceModel: exif.deviceModel,
            aperture: exif.aperture,
            shutterSpeed: exif.shutterSpeed,
            iso: exif.iso,
            focalLength: exif.focalLength,
            fileName: fileName,
            resolutionText: "\(item.pixelWidth) × \(item.pixelHeight)",
            fileSizeBytes: fileSizeBytes,
            fileSizeText: Formatters.formatBytes(fileSizeBytes),
            duration: item.isVideo ? item.duration : nil,
            coordinate: validCoordinate,
            altitudeMeters: altitudeMeters,
            isVideo: item.isVideo
        )
    }

    private func requestImageData(for asset: PHAsset) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let manager = imageManager
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<Data?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    once.resume(returning: isCancelled ? nil : data)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    private nonisolated static func resolveOriginalFilename(for asset: PHAsset) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            let resources = PHAssetResource.assetResources(for: asset)
            let preferred: PHAssetResource?
            if asset.mediaType == .video {
                preferred = resources.first(where: { $0.type == .fullSizeVideo })
                    ?? resources.first(where: { $0.type == .video })
                    ?? resources.first
            } else {
                preferred = resources.first(where: { $0.type == .fullSizePhoto })
                    ?? resources.first(where: { $0.type == .photo })
                    ?? resources.first
            }
            let name = preferred?.originalFilename.trimmingCharacters(in: .whitespacesAndNewlines)
            return (name?.isEmpty == false) ? name : nil
        }.value
    }

    private nonisolated static func extractExif(from data: Data?) -> ExtractedExif {
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return .empty
        }

        let tiffDict = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exifDict = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]

        let rawMake = (tiffDict?[kCGImagePropertyTIFFMake] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawModel = (tiffDict?[kCGImagePropertyTIFFModel] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceModel: String?
        switch (rawMake, rawModel) {
        case let (make?, model?) where !make.isEmpty && !model.isEmpty:
            if model.lowercased().hasPrefix(make.lowercased()) {
                deviceModel = model
            } else {
                deviceModel = "\(make) \(model)"
            }
        case let (_, model?) where !model.isEmpty:
            deviceModel = model
        case let (make?, _) where !make.isEmpty:
            deviceModel = make
        default:
            deviceModel = nil
        }

        let fNumber = (exifDict?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
        let aperture = fNumber.flatMap { $0 > 0 ? Formatters.formatAperture($0) : nil }

        let exposureTime = (exifDict?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
        let shutterSpeed = exposureTime.flatMap { $0 > 0 ? Formatters.formatShutterSpeed($0) : nil }

        let isoValue: Int?
        if let isoArray = exifDict?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber],
           let first = isoArray.first {
            isoValue = first.intValue
        } else if let isoNumber = exifDict?[kCGImagePropertyExifISOSpeedRatings] as? NSNumber {
            isoValue = isoNumber.intValue
        } else {
            isoValue = nil
        }
        let iso = isoValue.flatMap { $0 > 0 ? Formatters.formatISO($0) : nil }

        let focal35 = (exifDict?[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue
        let focalRaw = (exifDict?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
        let chosenFocal = (focal35 ?? 0) > 0 ? focal35 : focalRaw
        let focalLength = chosenFocal.flatMap { $0 > 0 ? Formatters.formatFocalLength($0) : nil }

        return ExtractedExif(
            deviceModel: deviceModel,
            aperture: aperture,
            shutterSpeed: shutterSpeed,
            iso: iso,
            focalLength: focalLength
        )
    }

    // MARK: - Mutations

    func setFavorite(_ isFavorite: Bool, for asset: PHAsset) async throws {
        guard asset.canPerform(.properties) else {
            throw NSError(
                domain: "io.github.hyc1743.shiguang.photo",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "此项目为只读资源，无法修改收藏状态"]
            )
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest(for: asset)
            request.isFavorite = isFavorite
        }
    }

    func deleteAssets(localIdentifiers: [String]) async throws -> (deletedIDs: [String], failedCount: Int) {
        guard !localIdentifiers.isEmpty else { return ([], 0) }

        var uniqueIDs: [String] = []
        uniqueIDs.reserveCapacity(localIdentifiers.count)
        var seen = Set<String>()
        for id in localIdentifiers where seen.insert(id).inserted {
            uniqueIDs.append(id)
        }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: uniqueIDs, options: nil)
        var deletableAssets: [PHAsset] = []
        var deletableIDs: [String] = []
        var nonDeletableCount = 0
        deletableAssets.reserveCapacity(fetchResult.count)
        deletableIDs.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in
            if asset.canPerform(.delete) {
                deletableAssets.append(asset)
                deletableIDs.append(asset.localIdentifier)
            } else {
                nonDeletableCount += 1
            }
        }

        // Missing (already-deleted) IDs are not treated as delete failures.
        guard !deletableAssets.isEmpty else {
            return ([], nonDeletableCount)
        }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(deletableAssets as NSArray)
        }

        fileSizeCache.removeValues(for: deletableIDs)
        return (deletedIDs: deletableIDs, failedCount: nonDeletableCount)
    }
}

// MARK: - Private Helpers

private struct ExtractedExif: Sendable {
    let deviceModel: String?
    let aperture: String?
    let shutterSpeed: String?
    let iso: String?
    let focalLength: String?

    static let empty = ExtractedExif(
        deviceModel: nil,
        aperture: nil,
        shutterSpeed: nil,
        iso: nil,
        focalLength: nil
    )
}

private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var hasPendingResult = false
    private var pendingResult: T?

    func attach(_ continuation: CheckedContinuation<T, Never>) {
        lock.lock()
        if hasPendingResult, let value = pendingResult {
            hasPendingResult = false
            pendingResult = nil
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    @discardableResult
    func resume(returning value: T) -> Bool {
        lock.lock()
        if let pending = continuation {
            continuation = nil
            lock.unlock()
            pending.resume(returning: value)
            return true
        }
        guard !hasPendingResult else {
            lock.unlock()
            return false
        }
        hasPendingResult = true
        pendingResult = value
        lock.unlock()
        return true
    }
}

private final class ImageRequestCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private weak var manager: PHImageManager?
    private var requestID: PHImageRequestID?
    private var isCancelled = false

    init(manager: PHImageManager) {
        self.manager = manager
    }

    func setRequestID(_ id: PHImageRequestID) {
        lock.lock()
        if isCancelled {
            let mgr = manager
            lock.unlock()
            mgr?.cancelImageRequest(id)
            return
        }
        requestID = id
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let id = requestID
        requestID = nil
        let mgr = manager
        lock.unlock()
        if let id {
            mgr?.cancelImageRequest(id)
        }
    }
}

private final class AssetResourceCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var requestID: PHAssetResourceDataRequestID?
    private var isCancelled = false

    func setRequestID(_ id: PHAssetResourceDataRequestID) {
        lock.lock()
        if isCancelled {
            lock.unlock()
            PHAssetResourceManager.default().cancelDataRequest(id)
            return
        }
        requestID = id
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let id = requestID
        requestID = nil
        lock.unlock()
        if let id {
            PHAssetResourceManager.default().cancelDataRequest(id)
        }
    }
}

private final class StreamingFileWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: FileHandle?
    private var hasWriteError = false
    private var didClose = false

    init(handle: FileHandle) {
        self.handle = handle
    }

    func append(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !didClose, !hasWriteError, let handle else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            hasWriteError = true
        }
    }

    func finish(succeeded: Bool) -> Bool {
        lock.lock()
        guard !didClose else {
            let ok = succeeded && !hasWriteError
            lock.unlock()
            return ok
        }
        didClose = true
        let currentHandle = handle
        handle = nil
        let ok = succeeded && !hasWriteError
        lock.unlock()
        try? currentHandle?.close()
        return ok
    }

    func closeAndDelete(directory: URL) {
        lock.lock()
        let currentHandle = handle
        handle = nil
        didClose = true
        hasWriteError = true
        lock.unlock()
        try? currentHandle?.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class FileSizeCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Int64] = [:]

    func value(for key: String) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    func setValue(_ value: Int64, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = value
    }

    func removeValues(for keys: [String]) {
        lock.lock()
        defer { lock.unlock() }
        for key in keys {
            storage.removeValue(forKey: key)
        }
    }
}

private final class PhotoLibraryChangeProxy: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var isRegistered = false
    var onChange: (() -> Void)?

    func markRegistered() {
        lock.lock()
        isRegistered = true
        lock.unlock()
    }

    func markUnregisteredIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard isRegistered else { return false }
        isRegistered = false
        return true
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        onChange?()
    }
}
