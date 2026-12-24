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
    private let cloudAvailabilityCache = CloudAvailabilityCache()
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
            self.cloudAvailabilityCache.removeAll()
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

    nonisolated static func isLikelyScreenRecording(
        filename: String?,
        pixelWidth: Int,
        pixelHeight: Int,
        hasLensMetadata: Bool
    ) -> Bool {
        if let rawName = filename?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawName.isEmpty {
            let keywords = [
                "rpreplay_",
                "replaykit",
                "screenrecording",
                "screen_recording",
                "screen record",
                "屏幕录制",
                "录屏"
            ]
            if keywords.contains(where: { rawName.contains($0) }) {
                return true
            }
        }

        if !hasLensMetadata && pixelWidth > 0 && pixelHeight > 0 {
            let longSide = Double(max(pixelWidth, pixelHeight))
            let shortSide = Double(min(pixelWidth, pixelHeight))
            let ratio = longSide / shortSide
            if ratio.isFinite, ratio >= 2.08, ratio <= 2.22, shortSide >= 700, shortSide <= 1_400 {
                return true
            }
        }
        return false
    }

    func isScreenRecording(_ asset: PHAsset) -> Bool {
        guard asset.mediaType == .video else { return false }
        let resources = PHAssetResource.assetResources(for: asset)
        let videoResource = resources.first(where: { $0.type == .fullSizeVideo })
            ?? resources.first(where: { $0.type == .video })
        return Self.isLikelyScreenRecording(
            filename: videoResource?.originalFilename,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            hasLensMetadata: false
        )
    }

    func isAssetInCloudOnly(_ asset: PHAsset) -> Bool {
        let id = asset.localIdentifier
        if let cached = cloudAvailabilityCache.value(for: id) {
            return cached
        }

        let resources = PHAssetResource.assetResources(for: asset)
        let primary: PHAssetResource?
        if asset.mediaType == .video {
            primary = resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video })
                ?? resources.first
        } else {
            primary = resources.first(where: { $0.type == .fullSizePhoto })
                ?? resources.first(where: { $0.type == .photo })
                ?? resources.first
        }

        let selector = NSSelectorFromString("locallyAvailable")
        var isCloudOnly = false
        if let primary, primary.responds(to: selector),
           let rawValue = primary.value(forKey: "locallyAvailable") {
            if let boolValue = rawValue as? Bool {
                isCloudOnly = !boolValue
            } else if let number = rawValue as? NSNumber {
                isCloudOnly = !number.boolValue
            }
        }

        cloudAvailabilityCache.setValue(isCloudOnly, for: id)
        return isCloudOnly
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
        excluding: Set<String> = [],
        scope: ReviewScope = .all,
        sortMode: PhotoSortMode = .random,
        excludeFavorites: Bool = false,
        excludedAssetIDs: Set<String> = []
    ) -> [MediaItem] {
        guard size > 0, authorizationState.canReadAssets else { return [] }

        let rawAssets: [PHAsset]
        if scope.isAll {
            rawAssets = fetchAssets(in: category)
        } else {
            rawAssets = fetchRawAssets(inScope: scope, category: category)
        }

        let filtered = rawAssets.filter { asset in
            let id = asset.localIdentifier
            if !excluding.isEmpty && excluding.contains(id) { return false }
            if !excludedAssetIDs.isEmpty && excludedAssetIDs.contains(id) { return false }
            if excludeFavorites && asset.isFavorite { return false }
            return true
        }

        let sampled: [PHAsset]
        switch sortMode {
        case .random:
            sampled = Self.selectRandomSample(
                from: filtered,
                id: { $0.localIdentifier },
                size: size,
                seenIDs: seenIDs,
                prioritizeUnseen: prioritizeUnseen
            )
        case .newest:
            let sorted = filtered.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            sampled = Self.takeOrdered(from: sorted, size: size, seenIDs: seenIDs, prioritizeUnseen: prioritizeUnseen)
        case .oldest:
            let sorted = filtered.sorted { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
            sampled = Self.takeOrdered(from: sorted, size: size, seenIDs: seenIDs, prioritizeUnseen: prioritizeUnseen)
        case .largest:
            // Bound synchronous size inspection to the newest 600 candidates to avoid UI hitches on huge libraries.
            let pool = Array(
                filtered
                    .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
                    .prefix(600)
            )
            let sized = pool.map { asset -> (PHAsset, Int64) in
                let bytes = cachedOrSyncEstimatedBytes(for: asset)
                return (asset, bytes)
            }
            let sorted = sized.sorted { $0.1 > $1.1 }.map(\.0)
            sampled = Self.takeOrdered(from: sorted, size: size, seenIDs: seenIDs, prioritizeUnseen: prioritizeUnseen)
        }

        return sampled.map { asset in
            MediaItem(
                asset: asset,
                category: category,
                estimatedBytes: fileSizeCache.value(for: asset.localIdentifier) ?? 0
            )
        }
    }

    func sampleVideoBatch(
        size: Int,
        seenIDs: Set<String>,
        prioritizeUnseen: Bool,
        excluding: Set<String> = [],
        scope: ReviewScope = .all,
        filterMode: VideoFilterMode = .all,
        sortMode: VideoSortMode = .random,
        excludeFavorites: Bool = false,
        excludedAssetIDs: Set<String> = []
    ) -> [MediaItem] {
        guard size > 0, authorizationState.canReadAssets else { return [] }

        let rawAssets: [PHAsset]
        if scope.isAll {
            rawAssets = fetchAssets(in: .videos)
        } else {
            rawAssets = fetchRawAssets(inScope: scope, category: .videos)
        }

        let filtered = rawAssets.filter { asset in
            let id = asset.localIdentifier
            if !excluding.isEmpty && excluding.contains(id) { return false }
            if !excludedAssetIDs.isEmpty && excludedAssetIDs.contains(id) { return false }
            if excludeFavorites && asset.isFavorite { return false }

            switch filterMode {
            case .all:
                return true
            case .screenRecording:
                return isScreenRecording(asset)
            case .longVideo:
                return asset.duration.isFinite && asset.duration >= 60
            }
        }

        let sampled: [PHAsset]
        switch sortMode {
        case .random:
            sampled = Self.selectRandomSample(
                from: filtered,
                id: { $0.localIdentifier },
                size: size,
                seenIDs: seenIDs,
                prioritizeUnseen: prioritizeUnseen
            )
        case .newest:
            let sorted = filtered.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            sampled = Self.takeOrdered(from: sorted, size: size, seenIDs: seenIDs, prioritizeUnseen: prioritizeUnseen)
        case .longest:
            let sorted = filtered.sorted { lhs, rhs in
                let left = lhs.duration.isFinite ? lhs.duration : 0
                let right = rhs.duration.isFinite ? rhs.duration : 0
                return left > right
            }
            sampled = Self.takeOrdered(from: sorted, size: size, seenIDs: seenIDs, prioritizeUnseen: prioritizeUnseen)
        case .largest:
            let pool = Array(
                filtered
                    .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
                    .prefix(600)
            )
            let sized = pool.map { asset -> (PHAsset, Int64) in
                let bytes = cachedOrSyncEstimatedBytes(for: asset)
                return (asset, bytes)
            }
            let sorted = sized.sorted { $0.1 > $1.1 }.map(\.0)
            sampled = Self.takeOrdered(from: sorted, size: size, seenIDs: seenIDs, prioritizeUnseen: prioritizeUnseen)
        }

        return sampled.map { asset in
            MediaItem(
                asset: asset,
                category: .videos,
                estimatedBytes: fileSizeCache.value(for: asset.localIdentifier) ?? 0
            )
        }
    }

    func fetchAvailableMonths(isVideo: Bool) -> [MonthBucket] {
        guard authorizationState.canReadAssets else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate != nil")
        let result = PHAsset.fetchAssets(with: isVideo ? .video : .image, options: options)

        let calendar = Calendar.current
        var counts: [Int: Int] = [:]
        result.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            let comps = calendar.dateComponents([.year, .month], from: date)
            guard let year = comps.year, let month = comps.month, (1...12).contains(month) else { return }
            let key = year * 100 + month
            counts[key, default: 0] += 1
        }

        return counts.keys.sorted(by: >).compactMap { key in
            guard let count = counts[key] else { return nil }
            let year = key / 100
            let month = key % 100
            return MonthBucket(year: year, month: month, count: count)
        }
    }

    func fetchAssets(inScope scope: ReviewScope, isVideo: Bool, limit: Int? = nil) -> [MediaItem] {
        guard authorizationState.canReadAssets else { return [] }
        let category: MediaCategory = isVideo ? .videos : .photos
        var assets = fetchRawAssets(inScope: scope, category: category, includeScreenshotsForPhotos: !isVideo, fetchLimit: limit)
        if let limit, limit > 0, assets.count > limit {
            assets = Array(assets.prefix(limit))
        }
        let cache = fileSizeCache
        return assets.map { asset in
            MediaItem(
                asset: asset,
                category: Self.inferCategory(for: asset),
                estimatedBytes: cache.value(for: asset.localIdentifier) ?? 0
            )
        }
    }

    func markAssetLocallyAvailable(_ id: String) {
        guard !id.isEmpty else { return }
        cloudAvailabilityCache.setValue(false, for: id)
    }

    nonisolated static func computeMonthlyProgress(
        monthBuckets: [MonthBucket],
        assetIDsByMonth: [String: [String]],
        seenIDs: Set<String>
    ) -> [MonthlyProgress] {
        monthBuckets.map { bucket in
            let ids = assetIDsByMonth[bucket.id] ?? []
            let total = ids.isEmpty ? max(0, bucket.count) : ids.count
            let reviewedRaw = ids.reduce(0) { $0 + (seenIDs.contains($1) ? 1 : 0) }
            let reviewed = min(max(0, reviewedRaw), total)
            return MonthlyProgress(
                year: bucket.year,
                month: bucket.month,
                totalCount: total,
                reviewedCount: reviewed
            )
        }
    }

    func fetchMonthlyProgress(isVideo: Bool, seenIDs: Set<String>) async -> [MonthlyProgress] {
        guard authorizationState.canReadAssets else { return [] }
        let capturedSeen = seenIDs

        return await Task.detached(priority: .userInitiated) { () -> [MonthlyProgress] in
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "creationDate != nil")
            let result = PHAsset.fetchAssets(with: isVideo ? .video : .image, options: options)

            let calendar = Calendar.current
            let posix = Locale(identifier: "en_US_POSIX")
            var bucketsByKey: [Int: (year: Int, month: Int, ids: [String])] = [:]

            result.enumerateObjects { asset, _, _ in
                guard let date = asset.creationDate else { return }
                let comps = calendar.dateComponents([.year, .month], from: date)
                guard let year = comps.year, let month = comps.month, (1...12).contains(month) else { return }
                let key = year * 100 + month
                var entry = bucketsByKey[key] ?? (year, month, [])
                entry.ids.append(asset.localIdentifier)
                bucketsByKey[key] = entry
            }

            let sortedKeys = bucketsByKey.keys.sorted(by: >)
            var monthBuckets: [MonthBucket] = []
            var idsByMonth: [String: [String]] = [:]
            monthBuckets.reserveCapacity(sortedKeys.count)
            idsByMonth.reserveCapacity(sortedKeys.count)

            for key in sortedKeys {
                guard let entry = bucketsByKey[key] else { continue }
                let monthKey = String(format: "%04d-%02d", locale: posix, entry.year, entry.month)
                monthBuckets.append(MonthBucket(year: entry.year, month: entry.month, count: entry.ids.count))
                idsByMonth[monthKey] = entry.ids
            }

            return Self.computeMonthlyProgress(
                monthBuckets: monthBuckets,
                assetIDsByMonth: idsByMonth,
                seenIDs: capturedSeen
            )
        }.value
    }

    func fetchCompressionCandidates(
        isVideo: Bool,
        excludedAssetIDs: Set<String> = [],
        limit: Int = 200
    ) async -> [MediaItem] {
        guard authorizationState.canReadAssets, limit > 0 else { return [] }
        let cache = fileSizeCache

        return await Task.detached(priority: .userInitiated) { () -> [MediaItem] in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 600
            let result = PHAsset.fetchAssets(with: isVideo ? .video : .image, options: options)

            var sized: [(asset: PHAsset, bytes: Int64)] = []
            result.enumerateObjects { asset, _, _ in
                let id = asset.localIdentifier
                if !excludedAssetIDs.isEmpty && excludedAssetIDs.contains(id) {
                    return
                }
                if !isVideo && (asset.mediaSubtypes.contains(.photoScreenshot) || asset.mediaSubtypes.contains(.photoLive)) {
                    return
                }

                let bytes: Int64
                if let cached = cache.value(for: id) {
                    bytes = cached
                } else {
                    let resources = PHAssetResource.assetResources(for: asset)
                    let computed = Self.computeEstimatedBytes(from: resources, isVideo: isVideo)
                    if computed > 0 {
                        cache.setValue(computed, for: id)
                    }
                    bytes = computed
                }

                if bytes > 0 {
                    sized.append((asset: asset, bytes: bytes))
                }
            }

            sized.sort { $0.bytes > $1.bytes }
            return sized.prefix(limit).map { pair in
                MediaItem(
                    asset: pair.asset,
                    category: isVideo ? .videos : Self.inferCategory(for: pair.asset),
                    estimatedBytes: pair.bytes
                )
            }
        }.value
    }

    func fetchOnThisDayHistoryAsync(referenceDate: Date = Date()) async -> [MediaItem] {
        guard authorizationState.canReadAssets else { return [] }
        let cache = fileSizeCache

        return await Task.detached(priority: .userInitiated) { () -> [MediaItem] in
            Self.collectOnThisDayItems(referenceDate: referenceDate, cache: cache)
        }.value
    }

    func fetchAvailableDeviceModels(limit: Int = 400) async -> [String] {
        guard authorizationState.canReadAssets, limit > 0 else { return [] }
        let assets = await Task.detached(priority: .utility) { () -> [PHAsset] in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = limit
            let result = PHAsset.fetchAssets(with: .image, options: options)
            var list: [PHAsset] = []
            list.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in
                if !asset.mediaSubtypes.contains(.photoScreenshot) {
                    list.append(asset)
                }
            }
            return list
        }.value

        var models = Set<String>()
        for asset in assets {
            if Task.isCancelled { break }
            if let data = await requestImageData(for: asset, allowNetwork: false) {
                let exif = Self.extractExif(from: data)
                if let model = exif.deviceModel, !model.isEmpty {
                    models.insert(model)
                }
            }
        }
        return models.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func fetchOnThisDayHistory(referenceDate: Date = Date()) -> [MediaItem] {
        guard authorizationState.canReadAssets else { return [] }
        return Self.collectOnThisDayItems(referenceDate: referenceDate, cache: fileSizeCache)
    }

    private nonisolated static func collectOnThisDayItems(
        referenceDate: Date,
        cache: FileSizeCache
    ) -> [MediaItem] {
        let calendar = Calendar.current
        let refComps = calendar.dateComponents([.year, .month, .day], from: referenceDate)
        guard let refYear = refComps.year,
              let refMonth = refComps.month,
              let refDay = refComps.day else {
            return []
        }

        var startOfYearComps = DateComponents()
        startOfYearComps.year = refYear
        startOfYearComps.month = 1
        startOfYearComps.day = 1
        guard let startOfCurrentYear = calendar.date(from: startOfYearComps) else { return [] }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate < %@ AND (mediaType == %d OR mediaType == %d)",
            startOfCurrentYear as NSDate,
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let result = PHAsset.fetchAssets(with: options)
        var matches: [(year: Int, date: Date, asset: PHAsset)] = []
        result.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            let comps = calendar.dateComponents([.year, .month, .day], from: date)
            if let year = comps.year, year < refYear, comps.month == refMonth, comps.day == refDay {
                matches.append((year, date, asset))
            }
        }

        matches.sort { lhs, rhs in
            if lhs.year != rhs.year {
                return lhs.year > rhs.year
            }
            return lhs.date < rhs.date
        }

        return matches.map { entry in
            MediaItem(
                asset: entry.asset,
                category: Self.inferCategory(for: entry.asset),
                estimatedBytes: cache.value(for: entry.asset.localIdentifier) ?? 0
            )
        }
    }

    func fetchLivePhotoCandidates(
        scope: ReviewScope = .all,
        excludedAssetIDs: Set<String> = []
    ) -> [MediaItem] {
        guard authorizationState.canReadAssets else { return [] }
        let rawAssets: [PHAsset]
        if scope.isAll {
            rawAssets = fetchAssets(in: .livePhotos)
        } else {
            rawAssets = fetchRawAssets(inScope: scope, category: .livePhotos)
        }

        let cache = fileSizeCache
        return rawAssets.compactMap { asset in
            guard asset.mediaSubtypes.contains(.photoLive) else { return nil }
            if !excludedAssetIDs.isEmpty && excludedAssetIDs.contains(asset.localIdentifier) {
                return nil
            }
            return MediaItem(
                asset: asset,
                category: .livePhotos,
                estimatedBytes: cache.value(for: asset.localIdentifier) ?? 0
            )
        }
    }

    func estimateLivePhotoSavings(for asset: PHAsset) async -> (photoBytes: Int64, videoBytes: Int64) {
        let id = asset.localIdentifier
        let pair = await Task.detached(priority: .utility) { () -> (Int64, Int64) in
            let resources = PHAssetResource.assetResources(for: asset)
            return Self.computeLivePhotoResourceBytes(from: resources)
        }.value

        let combined = pair.0 + pair.1
        if combined > 0 {
            fileSizeCache.setValue(combined, for: id)
        }
        return pair
    }

    private func cachedOrSyncEstimatedBytes(for asset: PHAsset) -> Int64 {
        let id = asset.localIdentifier
        if let cached = fileSizeCache.value(for: id) {
            return cached
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let bytes = Self.computeEstimatedBytes(from: resources, isVideo: asset.mediaType == .video)
        if bytes > 0 {
            fileSizeCache.setValue(bytes, for: id)
        }
        return bytes
    }

    private static func takeOrdered(
        from sorted: [PHAsset],
        size: Int,
        seenIDs: Set<String>,
        prioritizeUnseen: Bool
    ) -> [PHAsset] {
        guard size > 0, !sorted.isEmpty else { return [] }
        if !prioritizeUnseen || seenIDs.isEmpty {
            return Array(sorted.prefix(size))
        }
        var unseen: [PHAsset] = []
        var seen: [PHAsset] = []
        unseen.reserveCapacity(sorted.count)
        for asset in sorted {
            if seenIDs.contains(asset.localIdentifier) {
                seen.append(asset)
            } else {
                unseen.append(asset)
            }
        }
        return Array((unseen + seen).prefix(size))
    }

    private func fetchRawAssets(
        inScope scope: ReviewScope,
        category: MediaCategory,
        includeScreenshotsForPhotos: Bool = false,
        fetchLimit: Int? = nil
    ) -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if let fetchLimit, fetchLimit > 0 {
            options.fetchLimit = fetchLimit
        }

        let targetMediaType: PHAssetMediaType = category.isVideo ? .video : .image

        let result: PHFetchResult<PHAsset>
        switch scope {
        case .all:
            options.predicate = NSPredicate(format: "mediaType == %d", targetMediaType.rawValue)
            result = PHAsset.fetchAssets(with: targetMediaType, options: options)

        case let .month(year, month):
            guard (1...12).contains(month) else { return [] }
            let calendar = Calendar.current
            var startComps = DateComponents()
            startComps.year = year
            startComps.month = month
            startComps.day = 1
            guard let startDate = calendar.date(from: startComps),
                  let endDate = calendar.date(byAdding: .month, value: 1, to: startDate) else {
                return []
            }
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate < %@ AND mediaType == %d",
                startDate as NSDate,
                endDate as NSDate,
                targetMediaType.rawValue
            )
            result = PHAsset.fetchAssets(with: targetMediaType, options: options)

        case let .album(id, _):
            guard let collection = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [id],
                options: nil
            ).firstObject else {
                return []
            }
            options.predicate = NSPredicate(format: "mediaType == %d", targetMediaType.rawValue)
            result = PHAsset.fetchAssets(in: collection, options: options)
        }

        let animatedIDs: Set<String>
        if category == .animated {
            animatedIDs = Set(fetchAssets(in: .animated).map(\.localIdentifier))
        } else {
            animatedIDs = []
        }

        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            switch category {
            case .photos:
                if includeScreenshotsForPhotos || !asset.mediaSubtypes.contains(.photoScreenshot) {
                    assets.append(asset)
                }
            case .screenshots:
                if asset.mediaSubtypes.contains(.photoScreenshot) {
                    assets.append(asset)
                }
            case .livePhotos:
                if asset.mediaSubtypes.contains(.photoLive) {
                    assets.append(asset)
                }
            case .selfies:
                if !asset.mediaSubtypes.contains(.photoScreenshot) {
                    assets.append(asset)
                }
            case .animated:
                if animatedIDs.contains(asset.localIdentifier) {
                    assets.append(asset)
                }
            case .videos:
                assets.append(asset)
            }
        }

        // For selfies within a scoped album/month, intersect with smartAlbumSelfPortraits when possible.
        if category == .selfies && !assets.isEmpty {
            let selfieIDs = Set(fetchAssets(in: .selfies).map(\.localIdentifier))
            assets = assets.filter { selfieIDs.contains($0.localIdentifier) }
        }
        return assets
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

    private nonisolated static func inferCategory(for asset: PHAsset) -> MediaCategory {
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

    func requestLivePhoto(
        for asset: PHAsset,
        targetSize: CGSize,
        allowNetwork: Bool = true
    ) async -> PHLivePhoto? {
        guard !Task.isCancelled, asset.mediaSubtypes.contains(.photoLive) else { return nil }
        let safeSize = Self.sanitizedTargetSize(targetSize)
        let options = PHLivePhotoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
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

    func requestPlayerItem(for asset: PHAsset, allowNetwork: Bool = true) async -> AVPlayerItem? {
        guard !Task.isCancelled, asset.mediaType == .video else { return nil }
        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.version = .current
        options.isNetworkAccessAllowed = allowNetwork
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

    func requestShareItems(for asset: PHAsset, privacyStrip: Bool = false) async -> [Any] {
        guard !Task.isCancelled else { return [] }
        if privacyStrip {
            return await PrivacyShareService.exportCleanShareItems(for: asset)
        }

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

    private nonisolated static func computeLivePhotoResourceBytes(
        from resources: [PHAssetResource]
    ) -> (photoBytes: Int64, videoBytes: Int64) {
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

        let photoResource = resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first(where: { $0.type == .alternatePhoto })
        let videoResource = resources.first(where: { $0.type == .fullSizePairedVideo })
            ?? resources.first(where: { $0.type == .pairedVideo })

        let photoBytes = photoResource.map(bytes(for:)) ?? 0
        let videoBytes = videoResource.map(bytes(for:)) ?? 0
        return (photoBytes, videoBytes)
    }

    func loadMetadata(for item: MediaItem, allowNetwork: Bool = true) async -> PhotoMetadata {
        let asset = item.asset
        async let sizeTask = estimateFileSize(for: asset)
        async let fileNameTask = Self.resolveOriginalFilename(for: asset)

        let exif: ExtractedExif
        if item.isVideo {
            exif = .empty
        } else {
            let data = await requestImageData(for: asset, allowNetwork: allowNetwork)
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

    private func requestImageData(for asset: PHAsset, allowNetwork: Bool) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = allowNetwork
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

final class ResumeOnce<T>: @unchecked Sendable {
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

final class ImageRequestCancellation: @unchecked Sendable {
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

final class AssetResourceCancellation: @unchecked Sendable {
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

private final class CloudAvailabilityCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Bool] = [:]

    func value(for key: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    func setValue(_ value: Bool, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = value
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }
}

final class StreamingFileWriter: @unchecked Sendable {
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
