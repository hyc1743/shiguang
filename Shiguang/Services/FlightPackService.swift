import AVFoundation
import Combine
import CoreLocation
import CryptoKit
import Foundation
import Network
import Photos
import SwiftUI
import UIKit

@MainActor
final class FlightPackService: ObservableObject {
    private enum Keys {
        static let config = "shiguang.flight.config"
        static let isActive = "shiguang.flight.isActive"
    }

    private nonisolated static let manifestFilename = "manifest.json"

    @Published private(set) var manifest: FlightPackManifest?
    @Published var config: FlightPackConfig {
        didSet {
            if let data = try? JSONEncoder().encode(config) {
                defaults.set(data, forKey: Keys.config)
            }
        }
    }
    @Published private(set) var isFlightModeActive: Bool {
        didSet {
            defaults.set(isFlightModeActive, forKey: Keys.isActive)
        }
    }
    @Published private(set) var isPacking: Bool = false
    @Published private(set) var progress: FlightPackProgress = FlightPackProgress()
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var networkState: NetworkConnectionState = .unknown
    @Published private(set) var availableDiskBytes: Int64 = 0
    @Published private(set) var showLandingPrompt: Bool = false

    private let defaults: UserDefaults
    private let packDirectoryURL: URL
    private nonisolated let monitorBox = NetworkMonitorBox()
    private var entryIndexByID: [String: FlightPackEntry] = [:]
    private var packingTask: Task<Void, Never>?
    private var activeRunID: UUID?
    private var previousNetworkState: NetworkConnectionState = .unknown

    // MARK: - Pure Testable Helpers

    nonisolated static let minimumFreeHeadroomBytes: Int64 = 2_000_000_000

    nonisolated static func estimatedBytes(for config: FlightPackConfig) -> Int64 {
        let safePhotoCount = Int64(max(0, config.photoCount))
        let safeVideoCount = Int64(max(0, config.videoCount))
        let photoBytes = safePhotoCount * max(0, config.photoQuality.estimatedBytesPerPhoto)
        let videoBytes = config.includeVideos
            ? safeVideoCount * max(0, config.videoQuality.estimatedBytesPerVideo)
            : 0
        let liveBytes = config.includeLiveVideos ? safePhotoCount * 1_200_000 : 0

        let (sum1, o1) = photoBytes.addingReportingOverflow(videoBytes)
        if o1 { return Int64.max }
        let (sum2, o2) = sum1.addingReportingOverflow(liveBytes)
        return o2 ? Int64.max : max(0, sum2)
    }

    nonisolated static func hasSufficientDiskSpace(
        availableBytes: Int64,
        requiredBytes: Int64,
        budgetBytes: Int64
    ) -> Bool {
        guard availableBytes > minimumFreeHeadroomBytes else { return false }
        let safeBudget = max(0, budgetBytes)
        let cappedRequired = min(max(0, requiredBytes), safeBudget)
        return (availableBytes - minimumFreeHeadroomBytes) >= cappedRequired
    }

    nonisolated static func remainingBudgetBytes(budgetBytes: Int64, currentBytes: Int64) -> Int64 {
        max(0, max(0, budgetBytes) - max(0, currentBytes))
    }

    // MARK: - Computed Properties

    var hasPack: Bool {
        !(manifest?.entries.isEmpty ?? true)
    }

    var cachedPhotoCount: Int {
        manifest?.photoEntries.count ?? 0
    }

    var cachedVideoCount: Int {
        manifest?.videoEntries.count ?? 0
    }

    var totalCachedBytes: Int64 {
        manifest?.totalCachedBytes ?? 0
    }

    var isPackIncomplete: Bool {
        guard let manifest else { return false }
        let cachedIDs = Set(manifest.entries.map(\.id))
        let remainingPhotos = manifest.plannedPhotoIDs.contains { !cachedIDs.contains($0) }
        let remainingVideos = manifest.plannedVideoIDs.contains { !cachedIDs.contains($0) }
        return !manifest.isComplete && (remainingPhotos || remainingVideos)
    }

    var estimatedPackBytes: Int64 {
        Self.estimatedBytes(for: config)
    }

    func containsEntry(id: String) -> Bool {
        entryIndexByID[id] != nil
    }

    // MARK: - Lifecycle

    init(
        defaults: UserDefaults = .standard,
        baseDirectoryURL: URL? = nil,
        enableNetworkMonitor: Bool = true
    ) {
        self.defaults = defaults
        if let baseDirectoryURL {
            self.packDirectoryURL = baseDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.packDirectoryURL = appSupport.appendingPathComponent("Shiguang/FlightPack", isDirectory: true)
        }

        if let data = defaults.data(forKey: Keys.config),
           let decoded = try? JSONDecoder().decode(FlightPackConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = FlightPackConfig()
        }

        self.isFlightModeActive = defaults.bool(forKey: Keys.isActive)

        ensurePackDirectoryExists()
        Self.cleanupOrphanedStagingFiles(in: packDirectoryURL)
        let loadedManifest = Self.loadManifestFromDisk(in: packDirectoryURL)
        self.manifest = loadedManifest
        rebuildEntryIndex()
        if !hasPack && isFlightModeActive {
            self.isFlightModeActive = false
        }

        refreshDiskSpace()

        if enableNetworkMonitor {
            monitorBox.start { [weak self] newState in
                Task { @MainActor [weak self] in
                    self?.handleNetworkStateChange(newState)
                }
            }
        }
    }

    deinit {
        monitorBox.cancel()
    }

    private func handleNetworkStateChange(_ newState: NetworkConnectionState) {
        let oldState = previousNetworkState
        previousNetworkState = newState
        if networkState != newState {
            networkState = newState
        }

        if oldState == .offline && (newState == .wifi || newState == .cellular) && isFlightModeActive && hasPack {
            showLandingPrompt = true
        }
    }

    func refreshDiskSpace() {
        let probeURL: URL
        if FileManager.default.fileExists(atPath: packDirectoryURL.path) {
            probeURL = packDirectoryURL
        } else {
            probeURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }

        if let values = try? probeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = values.volumeAvailableCapacityForImportantUsage,
           important > 0 {
            availableDiskBytes = important
            return
        }

        if let values = try? probeURL.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let basic = values.volumeAvailableCapacity {
            availableDiskBytes = max(0, Int64(basic))
            return
        }

        availableDiskBytes = 0
    }

    func activateFlightMode() {
        guard hasPack else { return }
        isFlightModeActive = true
        showLandingPrompt = false
    }

    func deactivateFlightMode() {
        isFlightModeActive = false
        showLandingPrompt = false
    }

    func dismissLandingPrompt() {
        showLandingPrompt = false
    }

    func pauseOrCancelPacking() {
        packingTask?.cancel()
        packingTask = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func clearPack() {
        packingTask?.cancel()
        packingTask = nil
        activeRunID = nil
        isPacking = false
        UIApplication.shared.isIdleTimerDisabled = false

        try? FileManager.default.removeItem(at: packDirectoryURL)
        ensurePackDirectoryExists()

        manifest = nil
        entryIndexByID = [:]
        isFlightModeActive = false
        showLandingPrompt = false
        lastErrorMessage = nil
        progress = FlightPackProgress()
        refreshDiskSpace()
    }

    // MARK: - Resumable Offline Packing

    func startPacking(
        using photoService: PhotoLibraryService,
        settingsStore: SettingsStore,
        seenStore: SeenHistoryStore,
        trashStore: PendingTrashStore,
        resumeExisting: Bool = false
    ) {
        guard !isPacking else { return }
        guard photoService.authorizationState.canReadAssets else {
            lastErrorMessage = "请先授权访问相册"
            return
        }

        let runID = UUID()
        activeRunID = runID
        isPacking = true
        lastErrorMessage = nil
        UIApplication.shared.isIdleTimerDisabled = true

        let activeConfig = resumeExisting ? (manifest?.config ?? config) : config
        if resumeExisting, let existingConfig = manifest?.config {
            config = existingConfig
        }
        let packDir = packDirectoryURL
        let budgetBytes = activeConfig.storageBudget.rawValue

        packingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                if self.activeRunID == runID {
                    self.isPacking = false
                    self.packingTask = nil
                }
            }

            self.ensurePackDirectoryExists()
            self.refreshDiskSpace()

            var workingManifest: FlightPackManifest
            if resumeExisting, let existing = self.manifest {
                let validEntries = Self.pruneMissingFiles(from: existing.entries, in: packDir)
                workingManifest = FlightPackManifest(
                    config: existing.config,
                    entries: validEntries,
                    plannedPhotoIDs: existing.plannedPhotoIDs,
                    plannedVideoIDs: existing.plannedVideoIDs,
                    isComplete: false,
                    updatedAt: Date()
                )
            } else {
                // Clean old pack directory before starting a fresh plan.
                let freshDir = packDir
                await Task.detached(priority: .utility) {
                    try? FileManager.default.removeItem(at: freshDir)
                }.value
                self.ensurePackDirectoryExists()
                workingManifest = FlightPackManifest(
                    config: activeConfig,
                    entries: [],
                    plannedPhotoIDs: [],
                    plannedVideoIDs: [],
                    isComplete: false,
                    updatedAt: Date()
                )
                self.manifest = nil
                self.entryIndexByID = [:]
            }

            if workingManifest.plannedPhotoIDs.isEmpty && workingManifest.plannedVideoIDs.isEmpty {
                self.progress = FlightPackProgress(currentPhase: "正在挑选待离线内容")

                let excludedAlbumIDs = settingsStore.excludedAlbumIDs
                let excludeOrganized = settingsStore.featureFlags.excludeAlbumOrganized
                let excludeFavorites = settingsStore.featureFlags.excludeFavorites
                let excludedAssetIDs = await Task.detached(priority: .userInitiated) { () -> Set<String> in
                    var result = AlbumService.fetchAssetIDs(inAlbumIDs: excludedAlbumIDs)
                    if excludeOrganized {
                        result.formUnion(AlbumService.fetchAllOrganizedAssetIDs())
                    }
                    return result
                }.value

                guard !Task.isCancelled else { return }

                let sampledPhotos = photoService.sampleBatch(
                    category: .photos,
                    size: activeConfig.photoCount,
                    seenIDs: seenStore.seenIDs,
                    prioritizeUnseen: activeConfig.prioritizeUnseen,
                    excluding: trashStore.idSet,
                    scope: activeConfig.scope,
                    sortMode: .random,
                    excludeFavorites: excludeFavorites,
                    excludedAssetIDs: excludedAssetIDs
                )
                let sampledVideos: [MediaItem]
                if activeConfig.includeVideos && activeConfig.videoCount > 0 {
                    sampledVideos = photoService.sampleVideoBatch(
                        size: activeConfig.videoCount,
                        seenIDs: seenStore.seenIDs,
                        prioritizeUnseen: activeConfig.prioritizeUnseen,
                        excluding: trashStore.idSet,
                        scope: activeConfig.scope,
                        filterMode: .all,
                        sortMode: .random,
                        excludeFavorites: excludeFavorites,
                        excludedAssetIDs: excludedAssetIDs
                    )
                } else {
                    sampledVideos = []
                }

                workingManifest.plannedPhotoIDs = sampledPhotos.map(\.id)
                workingManifest.plannedVideoIDs = sampledVideos.map(\.id)
                workingManifest.updatedAt = Date()
                self.persistManifest(workingManifest)
            }

            let cachedIDs = Set(workingManifest.entries.map(\.id))
            let remainingPhotoIDs = workingManifest.plannedPhotoIDs.filter { !cachedIDs.contains($0) }
            let remainingVideoIDs = workingManifest.plannedVideoIDs.filter { !cachedIDs.contains($0) }
            let totalCount = workingManifest.plannedPhotoIDs.count + workingManifest.plannedVideoIDs.count
            var completedCount = workingManifest.entries.count
            var currentBytes = workingManifest.totalCachedBytes
            var skippedCount = 0
            var failedCount = 0

            guard totalCount > 0 else {
                self.lastErrorMessage = "当前筛选范围内没有可离线的内容"
                self.progress = FlightPackProgress()
                return
            }

            let remainingNeeded = max(0, Self.estimatedBytes(for: activeConfig) - currentBytes)
            if !Self.hasSufficientDiskSpace(
                availableBytes: self.availableDiskBytes,
                requiredBytes: remainingNeeded,
                budgetBytes: budgetBytes
            ) {
                self.lastErrorMessage = "可用空间不足（需预留至少 2 GB 安全空间）"
                self.progress = FlightPackProgress(
                    completedCount: completedCount,
                    totalCount: totalCount,
                    currentPhase: "空间不足",
                    bytesWritten: currentBytes
                )
                return
            }

            self.progress = FlightPackProgress(
                completedCount: completedCount,
                totalCount: totalCount,
                currentPhase: remainingPhotoIDs.isEmpty ? "正在离线视频" : "正在离线照片",
                bytesWritten: currentBytes
            )

            // Phase 1: Photos (bounded concurrency 3)
            var hitBudgetLimit = false
            if !remainingPhotoIDs.isEmpty {
                let photoAssetsMap = Self.fetchAssetsMap(for: remainingPhotoIDs)
                let photoChunks = stride(from: 0, to: remainingPhotoIDs.count, by: 3).map { start in
                    Array(remainingPhotoIDs[start..<min(start + 3, remainingPhotoIDs.count)])
                }

                for chunk in photoChunks {
                    guard !Task.isCancelled else { break }
                    let remainingBudget = Self.remainingBudgetBytes(budgetBytes: budgetBytes, currentBytes: currentBytes)
                    if remainingBudget <= 0 {
                        hitBudgetLimit = true
                        break
                    }

                    let batchAssets = chunk.compactMap { photoAssetsMap[$0] }
                    let missingInChunk = chunk.count - batchAssets.count
                    skippedCount += missingInChunk

                    let results = await withTaskGroup(of: PackItemOutcome.self) { group in
                        for asset in batchAssets {
                            group.addTask {
                                await Self.packSinglePhoto(
                                    asset: asset,
                                    config: activeConfig,
                                    packDir: packDir,
                                    photoService: photoService,
                                    allowLiveVideo: activeConfig.includeLiveVideos && remainingBudget > 5_000_000
                                )
                            }
                        }
                        var outcomes: [PackItemOutcome] = []
                        for await outcome in group {
                            outcomes.append(outcome)
                        }
                        return outcomes
                    }

                    for outcome in results {
                        switch outcome {
                        case let .success(entry):
                            let entryRemaining = Self.remainingBudgetBytes(budgetBytes: budgetBytes, currentBytes: currentBytes)
                            if entry.cachedBytes > entryRemaining && currentBytes > 0 {
                                Self.deleteFiles(for: entry, in: packDir)
                                skippedCount += 1
                                hitBudgetLimit = true
                            } else {
                                workingManifest.entries.append(entry)
                                currentBytes += max(0, entry.cachedBytes)
                                completedCount += 1
                            }
                        case .skipped:
                            skippedCount += 1
                        case .failed:
                            failedCount += 1
                        }
                    }

                    workingManifest.updatedAt = Date()
                    self.persistManifest(workingManifest)
                    self.progress = FlightPackProgress(
                        completedCount: completedCount,
                        totalCount: totalCount,
                        currentPhase: "正在离线照片",
                        bytesWritten: currentBytes,
                        skippedCount: skippedCount,
                        failedCount: failedCount
                    )

                    if hitBudgetLimit { break }
                }
            }

            // Phase 2: Videos (serially, 1 at a time)
            if !Task.isCancelled && !hitBudgetLimit && !remainingVideoIDs.isEmpty {
                let videoAssetsMap = Self.fetchAssetsMap(for: remainingVideoIDs)

                for videoID in remainingVideoIDs {
                    guard !Task.isCancelled else { break }
                    let remainingBudget = Self.remainingBudgetBytes(budgetBytes: budgetBytes, currentBytes: currentBytes)
                    if remainingBudget <= 0 {
                        hitBudgetLimit = true
                        break
                    }

                    guard let asset = videoAssetsMap[videoID] else {
                        skippedCount += 1
                        continue
                    }

                    self.progress = FlightPackProgress(
                        completedCount: completedCount,
                        totalCount: totalCount,
                        currentPhase: activeConfig.videoQuality == .compressed720p ? "正在压缩视频" : "正在离线视频",
                        bytesWritten: currentBytes,
                        skippedCount: skippedCount,
                        failedCount: failedCount
                    )

                    let outcome = await Self.packSingleVideo(
                        asset: asset,
                        config: activeConfig,
                        packDir: packDir,
                        photoService: photoService,
                        remainingBudget: remainingBudget
                    )

                    switch outcome {
                    case let .success(entry):
                        workingManifest.entries.append(entry)
                        currentBytes += max(0, entry.cachedBytes)
                        completedCount += 1
                    case .skipped:
                        skippedCount += 1
                    case .failed:
                        failedCount += 1
                    }

                    workingManifest.updatedAt = Date()
                    self.persistManifest(workingManifest)
                    self.progress = FlightPackProgress(
                        completedCount: completedCount,
                        totalCount: totalCount,
                        currentPhase: "正在离线视频",
                        bytesWritten: currentBytes,
                        skippedCount: skippedCount,
                        failedCount: failedCount
                    )
                }
            }

            let cancelled = Task.isCancelled
            workingManifest.isComplete = !cancelled
            workingManifest.updatedAt = Date()
            self.persistManifest(workingManifest)
            self.refreshDiskSpace()

            if hitBudgetLimit {
                self.lastErrorMessage = "已达到 \(activeConfig.storageBudget.displayName) 存储上限，已保存当前内容"
            } else if cancelled {
                self.progress.currentPhase = "已暂停，可随时继续打包"
            } else if workingManifest.entries.isEmpty {
                self.lastErrorMessage = "未能缓存任何内容，请检查网络或空间"
                self.progress.currentPhase = "打包未完成"
            } else {
                self.progress = FlightPackProgress(
                    completedCount: completedCount,
                    totalCount: totalCount,
                    currentPhase: "打包完成",
                    bytesWritten: currentBytes,
                    skippedCount: skippedCount,
                    failedCount: failedCount
                )
            }
        }
    }

    // MARK: - Offline Data Readers (ZERO network calls)

    func photoItems(in photoService: PhotoLibraryService, excluding: Set<String> = []) -> [MediaItem] {
        guard let entries = manifest?.photoEntries, !entries.isEmpty else { return [] }
        return buildMediaItems(from: entries, excluding: excluding, defaultCategory: .photos)
    }

    func videoItems(in photoService: PhotoLibraryService, excluding: Set<String> = []) -> [MediaItem] {
        guard let entries = manifest?.videoEntries, !entries.isEmpty else { return [] }
        return buildMediaItems(from: entries, excluding: excluding, defaultCategory: .videos)
    }

    private func buildMediaItems(
        from entries: [FlightPackEntry],
        excluding: Set<String>,
        defaultCategory: MediaCategory
    ) -> [MediaItem] {
        let filtered = entries.filter { !excluding.contains($0.id) }
        guard !filtered.isEmpty else { return [] }

        let ids = filtered.map(\.id)
        let assetsByID = Self.fetchAssetsMap(for: ids)

        return filtered.compactMap { entry in
            guard let asset = assetsByID[entry.id] else { return nil }
            let category = MediaCategory(rawValue: entry.categoryRaw) ?? defaultCategory
            let bytes = entry.originalBytes > 0 ? entry.originalBytes : entry.cachedBytes
            return MediaItem(
                id: entry.id,
                asset: asset,
                category: category,
                creationDate: entry.creationDate ?? asset.creationDate,
                pixelWidth: entry.pixelWidth > 0 ? entry.pixelWidth : asset.pixelWidth,
                pixelHeight: entry.pixelHeight > 0 ? entry.pixelHeight : asset.pixelHeight,
                duration: entry.duration > 0 ? entry.duration : asset.duration,
                isLivePhoto: entry.isLivePhoto,
                isVideo: entry.isVideo,
                isFavorite: asset.isFavorite,
                estimatedBytes: max(0, bytes)
            )
        }
    }

    func loadLocalImage(for id: String) async -> UIImage? {
        guard let url = localImageURL(for: id) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path)
        }.value
    }

    func localImageURL(for id: String) -> URL? {
        guard let fileName = entryIndexByID[id]?.photoFileName else { return nil }
        let url = packDirectoryURL.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localVideoURL(for id: String) -> URL? {
        guard let fileName = entryIndexByID[id]?.videoFileName else { return nil }
        let url = packDirectoryURL.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localLiveVideoURL(for id: String) -> URL? {
        guard let fileName = entryIndexByID[id]?.liveVideoFileName else { return nil }
        let url = packDirectoryURL.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func cachedMetadata(for id: String) -> PhotoMetadata? {
        entryIndexByID[id]?.metadata?.toPhotoMetadata()
    }

    func cachedLocation(for id: String) -> ResolvedLocation? {
        entryIndexByID[id]?.resolvedLocation?.toResolvedLocation()
    }

    func cachedDominantColors(for id: String) -> [Color]? {
        guard let rgbList = entryIndexByID[id]?.dominantColors, !rgbList.isEmpty else { return nil }
        return rgbList.map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
    }

    func cachedOriginalBytes(for id: String) -> Int64? {
        guard let bytes = entryIndexByID[id]?.originalBytes, bytes > 0 else { return nil }
        return bytes
    }

    func hasCachedLiveVideo(for id: String) -> Bool {
        localLiveVideoURL(for: id) != nil
    }

    // MARK: - Persistence Helpers

    private func ensurePackDirectoryExists() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: packDirectoryURL.path) {
            try? fm.createDirectory(at: packDirectoryURL, withIntermediateDirectories: true)
        }
        Self.cleanupStagingFiles(in: packDirectoryURL)
        var url = packDirectoryURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private nonisolated static func cleanupStagingFiles(in dirURL: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix(".tmp_") || name.hasPrefix(".exp_") {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func rebuildEntryIndex() {
        guard let entries = manifest?.entries else {
            entryIndexByID = [:]
            return
        }
        var map: [String: FlightPackEntry] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            map[entry.id] = entry
        }
        entryIndexByID = map
    }

    private func persistManifest(_ newManifest: FlightPackManifest) {
        self.manifest = newManifest
        rebuildEntryIndex()
        let url = packDirectoryURL.appendingPathComponent(Self.manifestFilename)
        let dir = packDirectoryURL
        if let data = try? JSONEncoder().encode(newManifest) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
        }
    }

    private nonisolated static func cleanupOrphanedStagingFiles(in dirURL: URL) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            return
        }
        for url in contents {
            let name = url.lastPathComponent
            if name.hasPrefix(".tmp_") || name.hasPrefix(".exp_") {
                try? fm.removeItem(at: url)
            }
        }
    }

    private nonisolated static func loadManifestFromDisk(in dirURL: URL) -> FlightPackManifest? {
        let url = dirURL.appendingPathComponent(manifestFilename)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(FlightPackManifest.self, from: data) else {
            return nil
        }
        return decoded
    }

    private nonisolated static func pruneMissingFiles(from entries: [FlightPackEntry], in dirURL: URL) -> [FlightPackEntry] {
        let fm = FileManager.default
        return entries.filter { entry in
            if entry.isVideo {
                guard let videoName = entry.videoFileName else { return false }
                return fm.fileExists(atPath: dirURL.appendingPathComponent(videoName).path)
            } else {
                guard let photoName = entry.photoFileName else { return false }
                return fm.fileExists(atPath: dirURL.appendingPathComponent(photoName).path)
            }
        }
    }

    private nonisolated static func deleteFiles(for entry: FlightPackEntry, in dirURL: URL) {
        let fm = FileManager.default
        for name in [entry.photoFileName, entry.videoFileName, entry.liveVideoFileName].compactMap({ $0 }) {
            try? fm.removeItem(at: dirURL.appendingPathComponent(name))
        }
    }

    private nonisolated static func fetchAssetsMap(for ids: [String]) -> [String: PHAsset] {
        guard !ids.isEmpty else { return [:] }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var map: [String: PHAsset] = [:]
        map.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            map[asset.localIdentifier] = asset
        }
        return map
    }

    private nonisolated static func fileStem(for id: String) -> String {
        let digest = SHA256.hash(data: Data(id.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Single Item Packing Workers

    private static func packSinglePhoto(
        asset: PHAsset,
        config: FlightPackConfig,
        packDir: URL,
        photoService: PhotoLibraryService,
        allowLiveVideo: Bool
    ) async -> PackItemOutcome {
        guard !Task.isCancelled else { return .skipped }

        let targetSize = CGSize(width: config.photoQuality.maxLongEdge, height: config.photoQuality.maxLongEdge)
        guard let image = await photoService.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFit,
            allowNetwork: true
        ) else {
            return .failed
        }

        guard !Task.isCancelled else { return .skipped }

        let stem = Self.fileStem(for: asset.localIdentifier)
        let photoFileName = "img_\(stem).jpg"
        let photoURL = packDir.appendingPathComponent(photoFileName)
        let jpegQuality = config.photoQuality.jpegQuality
        let maxLongEdge = config.photoQuality.maxLongEdge

        let wroteBytes = await Task.detached(priority: .utility) { () -> Int64 in
            let resized = Self.downscaleImage(image, maxLongEdge: maxLongEdge)
            guard let jpeg = resized.jpegData(compressionQuality: jpegQuality) else { return 0 }
            do {
                try jpeg.write(to: photoURL, options: [.atomic])
                return Int64(jpeg.count)
            } catch {
                return 0
            }
        }.value

        guard wroteBytes > 0 else { return .failed }

        var totalCachedBytes = wroteBytes
        var liveFileName: String?
        let isLive = asset.mediaSubtypes.contains(.photoLive)

        if allowLiveVideo && isLive && !Task.isCancelled {
            let liveCandidate = "live_\(stem).mov"
            let liveURL = packDir.appendingPathComponent(liveCandidate)
            let liveBytes = await Self.exportPairedLiveVideo(asset: asset, to: liveURL)
            if liveBytes > 0 {
                liveFileName = liveCandidate
                totalCachedBytes += liveBytes
            }
        }

        let item = MediaItem(asset: asset, category: isLive ? .livePhotos : .photos)
        let metadata = await photoService.loadMetadata(for: item, allowNetwork: true)
        let resolvedLocation: ResolvedLocation?
        if let location = asset.location, CLLocationCoordinate2DIsValid(location.coordinate) {
            resolvedLocation = await LocationGeocoderService.shared.resolve(location: location)
        } else {
            resolvedLocation = nil
        }

        let colors = await DominantColorExtractor.extractColors(from: image)
        let rgbList = Self.extractRGBList(from: colors)

        let entry = FlightPackEntry(
            id: asset.localIdentifier,
            categoryRaw: item.category.rawValue,
            isVideo: false,
            isLivePhoto: isLive,
            creationDate: asset.creationDate,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            duration: 0,
            isFavorite: asset.isFavorite,
            originalBytes: metadata.fileSizeBytes,
            cachedBytes: totalCachedBytes,
            photoFileName: photoFileName,
            videoFileName: nil,
            liveVideoFileName: liveFileName,
            metadata: FlightPackMetadataDTO(from: metadata),
            resolvedLocation: resolvedLocation.map { FlightPackLocationDTO(from: $0) },
            dominantColors: rgbList,
            cachedAt: Date()
        )
        return .success(entry)
    }

    private static func packSingleVideo(
        asset: PHAsset,
        config: FlightPackConfig,
        packDir: URL,
        photoService: PhotoLibraryService,
        remainingBudget: Int64
    ) async -> PackItemOutcome {
        guard !Task.isCancelled else { return .skipped }

        let originalBytes = await photoService.estimateFileSize(for: asset)
        if originalBytes > config.videoQuality.maxOriginalBytes {
            return .skipped
        }
        if config.videoQuality == .originalUnder100MB && originalBytes > remainingBudget {
            return .skipped
        }

        let stem = Self.fileStem(for: asset.localIdentifier)
        let posterFileName = "img_\(stem).jpg"
        let posterURL = packDir.appendingPathComponent(posterFileName)
        let videoFileName = config.videoQuality == .compressed720p ? "vid_\(stem).mp4" : "vid_\(stem).mov"
        let videoURL = packDir.appendingPathComponent(videoFileName)

        let videoBytes: Int64
        switch config.videoQuality {
        case .compressed720p:
            videoBytes = await Self.exportCompressed720pVideo(asset: asset, to: videoURL)
        case .originalUnder100MB:
            videoBytes = await Self.streamOriginalVideo(asset: asset, to: videoURL)
        }

        guard videoBytes > 0, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: videoURL)
            return Task.isCancelled ? .skipped : .failed
        }

        if videoBytes > remainingBudget + 5_000_000 {
            try? FileManager.default.removeItem(at: videoURL)
            return .skipped
        }

        var posterBytes: Int64 = 0
        var savedPosterName: String?
        var rgbList: [FlightPackRGB]?
        if let poster = await photoService.requestImage(
            for: asset,
            targetSize: CGSize(width: 960, height: 960),
            contentMode: .aspectFit,
            allowNetwork: true
        ) {
            let written = await Task.detached(priority: .utility) { () -> Int64 in
                let resized = Self.downscaleImage(poster, maxLongEdge: 960)
                guard let jpeg = resized.jpegData(compressionQuality: 0.78) else { return 0 }
                do {
                    try jpeg.write(to: posterURL, options: [.atomic])
                    return Int64(jpeg.count)
                } catch {
                    return 0
                }
            }.value
            if written > 0 {
                posterBytes = written
                savedPosterName = posterFileName
            }
            let colors = await DominantColorExtractor.extractColors(from: poster)
            rgbList = Self.extractRGBList(from: colors)
        }

        let item = MediaItem(asset: asset, category: .videos, estimatedBytes: originalBytes)
        let metadata = await photoService.loadMetadata(for: item, allowNetwork: true)
        let resolvedLocation: ResolvedLocation?
        if let location = asset.location, CLLocationCoordinate2DIsValid(location.coordinate) {
            resolvedLocation = await LocationGeocoderService.shared.resolve(location: location)
        } else {
            resolvedLocation = nil
        }

        let entry = FlightPackEntry(
            id: asset.localIdentifier,
            categoryRaw: MediaCategory.videos.rawValue,
            isVideo: true,
            isLivePhoto: false,
            creationDate: asset.creationDate,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            duration: asset.duration,
            isFavorite: asset.isFavorite,
            originalBytes: max(originalBytes, metadata.fileSizeBytes),
            cachedBytes: videoBytes + posterBytes,
            photoFileName: savedPosterName,
            videoFileName: videoFileName,
            liveVideoFileName: nil,
            metadata: FlightPackMetadataDTO(from: metadata),
            resolvedLocation: resolvedLocation.map { FlightPackLocationDTO(from: $0) },
            dominantColors: rgbList,
            cachedAt: Date()
        )
        return .success(entry)
    }

    private nonisolated static func exportPairedLiveVideo(asset: PHAsset, to destinationURL: URL) async -> Int64 {
        let resources = await Task.detached(priority: .utility) {
            PHAssetResource.assetResources(for: asset)
        }.value
        guard let liveResource = resources.first(where: { $0.type == .fullSizePairedVideo })
            ?? resources.first(where: { $0.type == .pairedVideo }) else {
            return 0
        }
        return await streamResource(liveResource, to: destinationURL)
    }

    private nonisolated static func streamOriginalVideo(asset: PHAsset, to destinationURL: URL) async -> Int64 {
        let resources = await Task.detached(priority: .utility) {
            PHAssetResource.assetResources(for: asset)
        }.value
        guard let videoResource = resources.first(where: { $0.type == .fullSizeVideo })
            ?? resources.first(where: { $0.type == .video }) else {
            return 0
        }
        return await streamResource(videoResource, to: destinationURL)
    }

    private nonisolated static func streamResource(_ resource: PHAssetResource, to fileURL: URL) async -> Int64 {
        guard !Task.isCancelled else { return 0 }
        let fm = FileManager.default
        let tempDir = fileURL.deletingLastPathComponent()
            .appendingPathComponent(".tmp_\(UUID().uuidString)", isDirectory: true)
        let tempFile = tempDir.appendingPathComponent(fileURL.lastPathComponent)

        let handle: FileHandle? = await Task.detached(priority: .utility) {
            do {
                try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                guard fm.createFile(atPath: tempFile.path, contents: nil) else {
                    try? fm.removeItem(at: tempDir)
                    return nil
                }
                return try FileHandle(forWritingTo: tempFile)
            } catch {
                try? fm.removeItem(at: tempDir)
                return nil
            }
        }.value

        guard let handle else { return 0 }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let cancellation = AssetResourceCancellation()
        let writer = StreamingFileWriter(handle: handle)
        let once = ResumeOnce<Bool>()

        let succeeded = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    writer.closeAndDelete(directory: tempDir)
                    once.resume(returning: false)
                    return
                }
                let requestID = PHAssetResourceManager.default().requestData(
                    for: resource,
                    options: options,
                    dataReceivedHandler: { chunk in
                        writer.append(chunk)
                    },
                    completionHandler: { error in
                        let ok = writer.finish(succeeded: error == nil)
                        if ok {
                            once.resume(returning: true)
                        } else {
                            try? fm.removeItem(at: tempDir)
                            once.resume(returning: false)
                        }
                    }
                )
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            if once.resume(returning: false) {
                writer.closeAndDelete(directory: tempDir)
            }
        }

        guard succeeded, !Task.isCancelled else {
            try? fm.removeItem(at: tempDir)
            return 0
        }

        do {
            if fm.fileExists(atPath: fileURL.path) {
                try fm.removeItem(at: fileURL)
            }
            try fm.moveItem(at: tempFile, to: fileURL)
            try? fm.removeItem(at: tempDir)
            let attrs = try fm.attributesOfItem(atPath: fileURL.path)
            return max(0, (attrs[.size] as? NSNumber)?.int64Value ?? 0)
        } catch {
            try? fm.removeItem(at: tempDir)
            return 0
        }
    }

    private nonisolated static func determineCompatibility(
        preset: String,
        asset: AVAsset,
        outputFileType: AVFileType
    ) async -> Bool {
        let once = ResumeOnce<Bool>()
        return await withCheckedContinuation { continuation in
            once.attach(continuation)
            AVAssetExportSession.determineCompatibility(
                ofExportPreset: preset,
                with: asset,
                outputFileType: outputFileType
            ) { compatible in
                once.resume(returning: compatible)
            }
        }
    }

    private nonisolated static func exportCompressed720pVideo(asset: PHAsset, to fileURL: URL) async -> Int64 {
        guard !Task.isCancelled else { return 0 }

        let avAsset = await requestAVAsset(for: asset)
        guard let avAsset, !Task.isCancelled else { return 0 }

        let is720pCompatible = await determineCompatibility(
            preset: AVAssetExportPreset1280x720,
            asset: avAsset,
            outputFileType: .mp4
        )
        let preset = is720pCompatible ? AVAssetExportPreset1280x720 : AVAssetExportPresetMediumQuality
        guard let session = AVAssetExportSession(asset: avAsset, presetName: preset) else {
            return 0
        }

        let fm = FileManager.default
        let tempURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent(".exp_\(UUID().uuidString).mp4")
        try? fm.removeItem(at: tempURL)

        session.outputURL = tempURL
        session.outputFileType = AVFileType.mp4
        session.shouldOptimizeForNetworkUse = true

        let exportBox = ExportSessionBox(session: session)
        let once = ResumeOnce<AVAssetExportSession.Status>()

        let status = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    exportBox.cancel()
                    once.resume(returning: .cancelled)
                    return
                }
                session.exportAsynchronously {
                    once.resume(returning: exportBox.status)
                }
            }
        } onCancel: {
            exportBox.cancel()
            once.resume(returning: .cancelled)
        }

        guard status == .completed, !Task.isCancelled else {
            try? fm.removeItem(at: tempURL)
            return 0
        }

        do {
            if fm.fileExists(atPath: fileURL.path) {
                try fm.removeItem(at: fileURL)
            }
            try fm.moveItem(at: tempURL, to: fileURL)
            let attrs = try fm.attributesOfItem(atPath: fileURL.path)
            return max(0, (attrs[.size] as? NSNumber)?.int64Value ?? 0)
        } catch {
            try? fm.removeItem(at: tempURL)
            return 0
        }
    }

    private nonisolated static func requestAVAsset(for asset: PHAsset) async -> AVAsset? {
        guard !Task.isCancelled else { return nil }
        let options = PHVideoRequestOptions()
        options.deliveryMode = .mediumQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let manager = PHImageManager.default()
        let cancellation = ImageRequestCancellation(manager: manager)
        let once = ResumeOnce<AVAsset?>()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.attach(continuation)
                if Task.isCancelled {
                    once.resume(returning: nil)
                    return
                }
                let requestID = manager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    once.resume(returning: isCancelled ? nil : avAsset)
                }
                cancellation.setRequestID(requestID)
            }
        } onCancel: {
            cancellation.cancel()
            once.resume(returning: nil)
        }
    }

    private nonisolated static func downscaleImage(_ image: UIImage, maxLongEdge: CGFloat) -> UIImage {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return image
        }
        let maxSide = max(size.width, size.height)
        guard maxSide > maxLongEdge else { return image }
        let ratio = maxLongEdge / maxSide
        let targetSize = CGSize(
            width: max(1, (size.width * ratio).rounded()),
            height: max(1, (size.height * ratio).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private nonisolated static func extractRGBList(from colors: [Color]) -> [FlightPackRGB] {
        colors.map { color in
            var r: CGFloat = 0.08
            var g: CGFloat = 0.09
            var b: CGFloat = 0.14
            var a: CGFloat = 1.0
            let uiColor = UIColor(color)
            if !uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
                r = 0.08
                g = 0.09
                b = 0.14
            }
            return FlightPackRGB(
                red: min(1.0, max(0.0, Double(r.isFinite ? r : 0.08))),
                green: min(1.0, max(0.0, Double(g.isFinite ? g : 0.09))),
                blue: min(1.0, max(0.0, Double(b.isFinite ? b : 0.14)))
            )
        }
    }
}

// MARK: - Private Helpers

private enum PackItemOutcome {
    case success(FlightPackEntry)
    case skipped
    case failed
}

private final class NetworkMonitorBox: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "io.github.hyc1743.shiguang.flight.network", qos: .utility)
    private var monitor: NWPathMonitor?

    func start(onUpdate: @escaping @Sendable (NetworkConnectionState) -> Void) {
        lock.lock()
        guard monitor == nil else {
            lock.unlock()
            return
        }
        let nwMonitor = NWPathMonitor()
        nwMonitor.pathUpdateHandler = { path in
            let state: NetworkConnectionState
            if path.status != .satisfied {
                state = .offline
            } else if path.usesInterfaceType(.wifi) {
                state = .wifi
            } else if path.usesInterfaceType(.cellular) {
                state = .cellular
            } else {
                state = .unknown
            }
            onUpdate(state)
        }
        monitor = nwMonitor
        lock.unlock()
        nwMonitor.start(queue: queue)
    }

    func cancel() {
        lock.lock()
        let active = monitor
        monitor = nil
        lock.unlock()
        active?.cancel()
    }
}

final class ExportSessionBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var session: AVAssetExportSession?

    init(session: AVAssetExportSession) {
        self.session = session
    }

    var status: AVAssetExportSession.Status {
        lock.lock()
        let active = session
        lock.unlock()
        return active?.status ?? .failed
    }

    func cancel() {
        lock.lock()
        let active = session
        lock.unlock()
        active?.cancelExport()
    }
}
