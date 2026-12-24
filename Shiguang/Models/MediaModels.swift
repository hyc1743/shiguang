import CoreGraphics
import CoreLocation
import Foundation
import Photos

// MARK: - Media Category & Buckets

enum MediaCategory: String, CaseIterable, Identifiable, Codable {
    case photos
    case screenshots
    case selfies
    case livePhotos
    case animated
    case videos

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .photos:
            return "照片"
        case .screenshots:
            return "截屏"
        case .selfies:
            return "自拍"
        case .livePhotos:
            return "实况"
        case .animated:
            return "动图"
        case .videos:
            return "视频"
        }
    }

    var sfSymbol: String {
        switch self {
        case .photos:
            return "photo"
        case .screenshots:
            return "camera.viewfinder"
        case .selfies:
            return "person.crop.square"
        case .livePhotos:
            return "livephoto"
        case .animated:
            return "square.stack.3d.down.right"
        case .videos:
            return "play.rectangle"
        }
    }

    var isVideo: Bool {
        self == .videos
    }

    var statBucket: StatBucket {
        switch self {
        case .photos, .selfies, .livePhotos, .animated:
            return .photo
        case .screenshots:
            return .screenshot
        case .videos:
            return .video
        }
    }

    static var photoMenuCategories: [MediaCategory] {
        [.photos, .screenshots, .selfies, .livePhotos, .animated]
    }
}

enum StatBucket: String, CaseIterable, Codable {
    case photo
    case screenshot
    case video

    var displayName: String {
        switch self {
        case .photo:
            return "照片"
        case .screenshot:
            return "截屏"
        case .video:
            return "视频"
        }
    }
}

enum BatchSizeOption: Int, CaseIterable, Identifiable {
    case fifteen = 15
    case twenty = 20
    case thirty = 30
    case fifty = 50
    case hundred = 100
    case twoHundred = 200
    case fiveHundred = 500

    var id: Int { rawValue }
}

// MARK: - v2 Feature Flags & Scopes

struct FeatureFlags: Codable, Equatable {
    var excludeFavorites: Bool = false
    var excludeAlbumOrganized: Bool = false
    var dataSaverMode: Bool = false
    var showICloudBadge: Bool = true
    var showFileSizeBadge: Bool = true
    var quickAlbumArchiveEnabled: Bool = true
    var liveToStillEnabled: Bool = true
    var similarCleanupEnabled: Bool = true
    var blurDetectionEnabled: Bool = true
    var onThisDayReminderEnabled: Bool = false
    var continuousReviewMode: Bool = false
    var resumeProgressEnabled: Bool = true
    var onThisDayWidgetEnabled: Bool = true
    var flightModeEnabled: Bool = true
    var mediaCompressionEnabled: Bool = true
    var privacyShareEnabled: Bool = false
    var screenshotSmartScanEnabled: Bool = true
    var footprintMapEnabled: Bool = true
    var bookmarkEnabled: Bool = true
    var landscapeViewerEnabled: Bool = true

    init(
        excludeFavorites: Bool = false,
        excludeAlbumOrganized: Bool = false,
        dataSaverMode: Bool = false,
        showICloudBadge: Bool = true,
        showFileSizeBadge: Bool = true,
        quickAlbumArchiveEnabled: Bool = true,
        liveToStillEnabled: Bool = true,
        similarCleanupEnabled: Bool = true,
        blurDetectionEnabled: Bool = true,
        onThisDayReminderEnabled: Bool = false,
        continuousReviewMode: Bool = false,
        resumeProgressEnabled: Bool = true,
        onThisDayWidgetEnabled: Bool = true,
        flightModeEnabled: Bool = true,
        mediaCompressionEnabled: Bool = true,
        privacyShareEnabled: Bool = false,
        screenshotSmartScanEnabled: Bool = true,
        footprintMapEnabled: Bool = true,
        bookmarkEnabled: Bool = true,
        landscapeViewerEnabled: Bool = true
    ) {
        self.excludeFavorites = excludeFavorites
        self.excludeAlbumOrganized = excludeAlbumOrganized
        self.dataSaverMode = dataSaverMode
        self.showICloudBadge = showICloudBadge
        self.showFileSizeBadge = showFileSizeBadge
        self.quickAlbumArchiveEnabled = quickAlbumArchiveEnabled
        self.liveToStillEnabled = liveToStillEnabled
        self.similarCleanupEnabled = similarCleanupEnabled
        self.blurDetectionEnabled = blurDetectionEnabled
        self.onThisDayReminderEnabled = onThisDayReminderEnabled
        self.continuousReviewMode = continuousReviewMode
        self.resumeProgressEnabled = resumeProgressEnabled
        self.onThisDayWidgetEnabled = onThisDayWidgetEnabled
        self.flightModeEnabled = flightModeEnabled
        self.mediaCompressionEnabled = mediaCompressionEnabled
        self.privacyShareEnabled = privacyShareEnabled
        self.screenshotSmartScanEnabled = screenshotSmartScanEnabled
        self.footprintMapEnabled = footprintMapEnabled
        self.bookmarkEnabled = bookmarkEnabled
        self.landscapeViewerEnabled = landscapeViewerEnabled
    }

    enum CodingKeys: String, CodingKey {
        case excludeFavorites
        case excludeAlbumOrganized
        case dataSaverMode
        case showICloudBadge
        case showFileSizeBadge
        case quickAlbumArchiveEnabled
        case liveToStillEnabled
        case similarCleanupEnabled
        case blurDetectionEnabled
        case onThisDayReminderEnabled
        case continuousReviewMode
        case resumeProgressEnabled
        case onThisDayWidgetEnabled
        case flightModeEnabled
        case mediaCompressionEnabled
        case privacyShareEnabled
        case screenshotSmartScanEnabled
        case footprintMapEnabled
        case bookmarkEnabled
        case landscapeViewerEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.excludeFavorites = try container.decodeIfPresent(Bool.self, forKey: .excludeFavorites) ?? false
        self.excludeAlbumOrganized = try container.decodeIfPresent(Bool.self, forKey: .excludeAlbumOrganized) ?? false
        self.dataSaverMode = try container.decodeIfPresent(Bool.self, forKey: .dataSaverMode) ?? false
        self.showICloudBadge = try container.decodeIfPresent(Bool.self, forKey: .showICloudBadge) ?? true
        self.showFileSizeBadge = try container.decodeIfPresent(Bool.self, forKey: .showFileSizeBadge) ?? true
        self.quickAlbumArchiveEnabled = try container.decodeIfPresent(Bool.self, forKey: .quickAlbumArchiveEnabled) ?? true
        self.liveToStillEnabled = try container.decodeIfPresent(Bool.self, forKey: .liveToStillEnabled) ?? true
        self.similarCleanupEnabled = try container.decodeIfPresent(Bool.self, forKey: .similarCleanupEnabled) ?? true
        self.blurDetectionEnabled = try container.decodeIfPresent(Bool.self, forKey: .blurDetectionEnabled) ?? true
        self.onThisDayReminderEnabled = try container.decodeIfPresent(Bool.self, forKey: .onThisDayReminderEnabled) ?? false
        self.continuousReviewMode = try container.decodeIfPresent(Bool.self, forKey: .continuousReviewMode) ?? false
        self.resumeProgressEnabled = try container.decodeIfPresent(Bool.self, forKey: .resumeProgressEnabled) ?? true
        self.onThisDayWidgetEnabled = try container.decodeIfPresent(Bool.self, forKey: .onThisDayWidgetEnabled) ?? true
        self.flightModeEnabled = try container.decodeIfPresent(Bool.self, forKey: .flightModeEnabled) ?? true
        self.mediaCompressionEnabled = try container.decodeIfPresent(Bool.self, forKey: .mediaCompressionEnabled) ?? true
        self.privacyShareEnabled = try container.decodeIfPresent(Bool.self, forKey: .privacyShareEnabled) ?? false
        self.screenshotSmartScanEnabled = try container.decodeIfPresent(Bool.self, forKey: .screenshotSmartScanEnabled) ?? true
        self.footprintMapEnabled = try container.decodeIfPresent(Bool.self, forKey: .footprintMapEnabled) ?? true
        self.bookmarkEnabled = try container.decodeIfPresent(Bool.self, forKey: .bookmarkEnabled) ?? true
        self.landscapeViewerEnabled = try container.decodeIfPresent(Bool.self, forKey: .landscapeViewerEnabled) ?? true
    }

    var enabledToolsCount: Int {
        var count = 0
        if similarCleanupEnabled { count += 1 }
        if blurDetectionEnabled { count += 1 }
        if liveToStillEnabled { count += 1 }
        if quickAlbumArchiveEnabled { count += 1 }
        if flightModeEnabled { count += 1 }
        if mediaCompressionEnabled { count += 1 }
        if screenshotSmartScanEnabled { count += 1 }
        if footprintMapEnabled { count += 1 }
        if bookmarkEnabled { count += 1 }
        return count
    }
}

enum ReviewScope: Codable, Equatable, Hashable {
    case all
    case month(year: Int, month: Int)
    case album(id: String, title: String)

    var displayName: String {
        switch self {
        case .all:
            return "全部随机"
        case let .month(year, month):
            return "\(year)年\(month)月"
        case let .album(_, title):
            return title
        }
    }

    var isAll: Bool {
        if case .all = self { return true }
        return false
    }
}

enum PhotoSortMode: String, CaseIterable, Identifiable, Codable {
    case random
    case newest
    case oldest
    case largest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .random:
            return "随机盲盒"
        case .newest:
            return "最新优先"
        case .oldest:
            return "最旧优先"
        case .largest:
            return "大文件优先"
        }
    }

    var sfSymbol: String {
        switch self {
        case .random:
            return "shuffle"
        case .newest:
            return "arrow.down.circle"
        case .oldest:
            return "arrow.up.circle"
        case .largest:
            return "internaldrive"
        }
    }
}

enum VideoFilterMode: String, CaseIterable, Identifiable, Codable {
    case all
    case screenRecording
    case longVideo

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:
            return "全部视频"
        case .screenRecording:
            return "屏幕录制"
        case .longVideo:
            return "长视频 >1分钟"
        }
    }

    var sfSymbol: String {
        switch self {
        case .all:
            return "film"
        case .screenRecording:
            return "record.circle"
        case .longVideo:
            return "clock"
        }
    }
}

enum VideoSortMode: String, CaseIterable, Identifiable, Codable {
    case random
    case largest
    case longest
    case newest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .random:
            return "随机盲盒"
        case .largest:
            return "最大优先"
        case .longest:
            return "最长优先"
        case .newest:
            return "最新优先"
        }
    }

    var sfSymbol: String {
        switch self {
        case .random:
            return "shuffle"
        case .largest:
            return "internaldrive"
        case .longest:
            return "timer"
        case .newest:
            return "arrow.down.circle"
        }
    }
}

struct MonthBucket: Identifiable, Equatable, Hashable {
    let year: Int
    let month: Int
    let count: Int

    var id: String {
        String(format: "%04d-%02d", locale: Locale(identifier: "en_US_POSIX"), year, month)
    }

    var displayTitle: String {
        "\(year)年\(month)月"
    }
}

struct AlbumSummary: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
    let isEditable: Bool
    let collection: PHAssetCollection

    static func == (lhs: AlbumSummary, rhs: AlbumSummary) -> Bool {
        lhs.id == rhs.id &&
            lhs.title == rhs.title &&
            lhs.count == rhs.count &&
            lhs.isEditable == rhs.isEditable
    }
}

struct PersistedDeckSession: Codable, Equatable {
    let categoryRaw: String
    let scope: ReviewScope
    let sortModeRaw: String
    let videoFilterRaw: String?
    let assetIDs: [String]
    let currentIndex: Int
    let savedAt: Date
}

// MARK: - Analysis & Tool Models

enum SimilarityThreshold: String, CaseIterable, Identifiable {
    case strict
    case balanced
    case loose

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .strict:
            return "严格"
        case .balanced:
            return "适中"
        case .loose:
            return "宽松"
        }
    }

    var maxDistance: Float {
        switch self {
        case .strict:
            return 0.35
        case .balanced:
            return 0.52
        case .loose:
            return 0.68
        }
    }
}

struct SimilarityGroup: Identifiable, Equatable {
    let id: String
    let reason: String
    let items: [MediaItem]
    let bestPickID: String
    let sharpnessScores: [String: Double]
}

enum BlurSensitivity: String, CaseIterable, Identifiable {
    case strict
    case balanced
    case loose

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .strict:
            return "严格"
        case .balanced:
            return "适中"
        case .loose:
            return "宽松"
        }
    }
}

enum ImageQualityIssue: String, Codable, Equatable {
    case blurry
    case dark
    case bright

    var displayName: String {
        switch self {
        case .blurry:
            return "疑似模糊"
        case .dark:
            return "画面过暗"
        case .bright:
            return "画面过曝"
        }
    }
}

struct BlurCandidate: Identifiable, Equatable {
    let id: String
    let item: MediaItem
    let sharpnessScore: Double
    let meanLuminance: Double
    let issue: ImageQualityIssue
}

struct LiveToStillCandidate: Identifiable, Equatable {
    let id: String
    let item: MediaItem
    let photoBytes: Int64
    let pairedVideoBytes: Int64
}

struct LiveToStillResult: Equatable {
    let originalID: String
    let createdStillID: String
    let estimatedSavedBytes: Int64
}

struct WidgetSnapshotPayload: Codable, Equatable {
    let assetID: String
    let dateText: String
    let relativeText: String
    let locationText: String?
    let isOnThisDay: Bool
    let updatedAt: Date
}

// MARK: - v2.1.0 Flight Mode Models

enum NetworkConnectionState: Equatable {
    case wifi
    case cellular
    case offline
    case unknown

    var displayName: String {
        switch self {
        case .wifi:
            return "Wi-Fi"
        case .cellular:
            return "蜂窝网络"
        case .offline:
            return "无网络"
        case .unknown:
            return "检测中"
        }
    }
}

enum FlightPhotoQuality: String, CaseIterable, Identifiable, Codable {
    case smooth
    case hd

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .smooth:
            return "流畅 (1280px)"
        case .hd:
            return "高清 (2048px)"
        }
    }

    var maxLongEdge: CGFloat {
        switch self {
        case .smooth:
            return 1_280
        case .hd:
            return 2_048
        }
    }

    var jpegQuality: CGFloat {
        switch self {
        case .smooth:
            return 0.78
        case .hd:
            return 0.86
        }
    }

    var estimatedBytesPerPhoto: Int64 {
        switch self {
        case .smooth:
            return 300_000
        case .hd:
            return 700_000
        }
    }
}

enum FlightVideoQuality: String, CaseIterable, Identifiable, Codable {
    case compressed720p
    case originalUnder100MB

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compressed720p:
            return "720p 压缩"
        case .originalUnder100MB:
            return "原片 ≤100 MB"
        }
    }

    var estimatedBytesPerVideo: Int64 {
        switch self {
        case .compressed720p:
            return 18_000_000
        case .originalUnder100MB:
            return 35_000_000
        }
    }

    var maxOriginalBytes: Int64 {
        switch self {
        case .compressed720p:
            return 250_000_000
        case .originalUnder100MB:
            return 100_000_000
        }
    }
}

enum FlightStorageBudget: Int64, CaseIterable, Identifiable, Codable {
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000
    case gb2 = 2_000_000_000

    var id: Int64 { rawValue }

    var displayName: String {
        switch self {
        case .mb500:
            return "500 MB"
        case .gb1:
            return "1 GB"
        case .gb2:
            return "2 GB"
        }
    }
}

struct FlightPackConfig: Codable, Equatable {
    var scope: ReviewScope = .all
    var prioritizeUnseen: Bool = true
    var photoCount: Int = 200
    var photoQuality: FlightPhotoQuality = .smooth
    var includeVideos: Bool = false
    var videoCount: Int = 10
    var videoQuality: FlightVideoQuality = .compressed720p
    var includeLiveVideos: Bool = false
    var storageBudget: FlightStorageBudget = .gb1

    init(
        scope: ReviewScope = .all,
        prioritizeUnseen: Bool = true,
        photoCount: Int = 200,
        photoQuality: FlightPhotoQuality = .smooth,
        includeVideos: Bool = false,
        videoCount: Int = 10,
        videoQuality: FlightVideoQuality = .compressed720p,
        includeLiveVideos: Bool = false,
        storageBudget: FlightStorageBudget = .gb1
    ) {
        self.scope = scope
        self.prioritizeUnseen = prioritizeUnseen
        self.photoCount = photoCount
        self.photoQuality = photoQuality
        self.includeVideos = includeVideos
        self.videoCount = videoCount
        self.videoQuality = videoQuality
        self.includeLiveVideos = includeLiveVideos
        self.storageBudget = storageBudget
    }

    enum CodingKeys: String, CodingKey {
        case scope
        case prioritizeUnseen
        case photoCount
        case photoQuality
        case includeVideos
        case videoCount
        case videoQuality
        case includeLiveVideos
        case storageBudget
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.scope = try container.decodeIfPresent(ReviewScope.self, forKey: .scope) ?? .all
        self.prioritizeUnseen = try container.decodeIfPresent(Bool.self, forKey: .prioritizeUnseen) ?? true
        let decodedPhotos = try container.decodeIfPresent(Int.self, forKey: .photoCount) ?? 200
        self.photoCount = max(0, decodedPhotos)
        self.photoQuality = try container.decodeIfPresent(FlightPhotoQuality.self, forKey: .photoQuality) ?? .smooth
        self.includeVideos = try container.decodeIfPresent(Bool.self, forKey: .includeVideos) ?? false
        let decodedVideos = try container.decodeIfPresent(Int.self, forKey: .videoCount) ?? 10
        self.videoCount = max(0, decodedVideos)
        self.videoQuality = try container.decodeIfPresent(FlightVideoQuality.self, forKey: .videoQuality) ?? .compressed720p
        self.includeLiveVideos = try container.decodeIfPresent(Bool.self, forKey: .includeLiveVideos) ?? false
        self.storageBudget = try container.decodeIfPresent(FlightStorageBudget.self, forKey: .storageBudget) ?? .gb1
    }
}

struct FlightPackMetadataDTO: Codable, Equatable {
    let localIdentifier: String
    let creationDate: Date?
    let relativeDateText: String
    let fullDateText: String
    let deviceModel: String?
    let aperture: String?
    let shutterSpeed: String?
    let iso: String?
    let focalLength: String?
    let fileName: String?
    let resolutionText: String
    let fileSizeBytes: Int64
    let fileSizeText: String
    let duration: TimeInterval?
    let latitude: Double?
    let longitude: Double?
    let altitudeMeters: Double?
    let isVideo: Bool

    init(
        localIdentifier: String,
        creationDate: Date?,
        relativeDateText: String,
        fullDateText: String,
        deviceModel: String?,
        aperture: String?,
        shutterSpeed: String?,
        iso: String?,
        focalLength: String?,
        fileName: String?,
        resolutionText: String,
        fileSizeBytes: Int64,
        fileSizeText: String,
        duration: TimeInterval?,
        latitude: Double?,
        longitude: Double?,
        altitudeMeters: Double?,
        isVideo: Bool
    ) {
        self.localIdentifier = localIdentifier
        self.creationDate = creationDate
        self.relativeDateText = relativeDateText
        self.fullDateText = fullDateText
        self.deviceModel = deviceModel
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.iso = iso
        self.focalLength = focalLength
        self.fileName = fileName
        self.resolutionText = resolutionText
        self.fileSizeBytes = max(0, fileSizeBytes)
        self.fileSizeText = fileSizeText
        self.duration = duration.flatMap { $0.isFinite ? $0 : nil }

        if let latitude, let longitude,
           latitude.isFinite, longitude.isFinite,
           CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) {
            self.latitude = latitude
            self.longitude = longitude
        } else {
            self.latitude = nil
            self.longitude = nil
        }

        if let altitudeMeters, altitudeMeters.isFinite, self.latitude != nil {
            self.altitudeMeters = altitudeMeters
        } else {
            self.altitudeMeters = nil
        }
        self.isVideo = isVideo
    }

    init(from metadata: PhotoMetadata) {
        self.init(
            localIdentifier: metadata.localIdentifier,
            creationDate: metadata.creationDate,
            relativeDateText: metadata.relativeDateText,
            fullDateText: metadata.fullDateText,
            deviceModel: metadata.deviceModel,
            aperture: metadata.aperture,
            shutterSpeed: metadata.shutterSpeed,
            iso: metadata.iso,
            focalLength: metadata.focalLength,
            fileName: metadata.fileName,
            resolutionText: metadata.resolutionText,
            fileSizeBytes: metadata.fileSizeBytes,
            fileSizeText: metadata.fileSizeText,
            duration: metadata.duration,
            latitude: metadata.coordinate?.latitude,
            longitude: metadata.coordinate?.longitude,
            altitudeMeters: metadata.altitudeMeters,
            isVideo: metadata.isVideo
        )
    }

    func toPhotoMetadata() -> PhotoMetadata {
        let validCoord: CLLocationCoordinate2D?
        if let latitude, let longitude,
           latitude.isFinite, longitude.isFinite {
            let candidate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            validCoord = CLLocationCoordinate2DIsValid(candidate) ? candidate : nil
        } else {
            validCoord = nil
        }

        let validAltitude: Double?
        if validCoord != nil, let altitudeMeters, altitudeMeters.isFinite {
            validAltitude = altitudeMeters
        } else {
            validAltitude = nil
        }

        return PhotoMetadata(
            localIdentifier: localIdentifier,
            creationDate: creationDate,
            relativeDateText: relativeDateText,
            fullDateText: fullDateText,
            deviceModel: deviceModel,
            aperture: aperture,
            shutterSpeed: shutterSpeed,
            iso: iso,
            focalLength: focalLength,
            fileName: fileName,
            resolutionText: resolutionText,
            fileSizeBytes: max(0, fileSizeBytes),
            fileSizeText: fileSizeText,
            duration: duration.flatMap { $0.isFinite ? $0 : nil },
            coordinate: validCoord,
            altitudeMeters: validAltitude,
            isVideo: isVideo
        )
    }
}

struct FlightPackLocationDTO: Codable, Equatable {
    let shortText: String
    let landmarkText: String?
    let regionText: String?

    init(from location: ResolvedLocation) {
        self.shortText = location.shortText
        self.landmarkText = location.landmarkText
        self.regionText = location.regionText
    }

    func toResolvedLocation() -> ResolvedLocation {
        ResolvedLocation(
            shortText: shortText,
            landmarkText: landmarkText,
            regionText: regionText
        )
    }
}

struct FlightPackRGB: Codable, Equatable {
    let red: Double
    let green: Double
    let blue: Double
}

struct FlightPackEntry: Identifiable, Codable, Equatable {
    let id: String
    let categoryRaw: String
    let isVideo: Bool
    let isLivePhoto: Bool
    let creationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: TimeInterval
    let isFavorite: Bool
    let originalBytes: Int64
    let cachedBytes: Int64
    let photoFileName: String?
    let videoFileName: String?
    let liveVideoFileName: String?
    let metadata: FlightPackMetadataDTO?
    let resolvedLocation: FlightPackLocationDTO?
    let dominantColors: [FlightPackRGB]?
    let cachedAt: Date
}

struct FlightPackManifest: Codable, Equatable {
    var config: FlightPackConfig
    var entries: [FlightPackEntry]
    var plannedPhotoIDs: [String]
    var plannedVideoIDs: [String]
    var isComplete: Bool
    var updatedAt: Date

    var photoEntries: [FlightPackEntry] {
        entries.filter { !$0.isVideo }
    }

    var videoEntries: [FlightPackEntry] {
        entries.filter(\.isVideo)
    }

    var totalCachedBytes: Int64 {
        entries.reduce(0) { partial, entry in
            let safe = max(0, entry.cachedBytes)
            let (sum, overflow) = partial.addingReportingOverflow(safe)
            return overflow ? Int64.max : sum
        }
    }
}

struct FlightPackProgress: Equatable {
    var completedCount: Int = 0
    var totalCount: Int = 0
    var currentPhase: String = ""
    var bytesWritten: Int64 = 0
    var skippedCount: Int = 0
    var failedCount: Int = 0

    var fraction: Double {
        guard totalCount > 0 else { return 0 }
        let ratio = Double(completedCount) / Double(totalCount)
        guard ratio.isFinite else { return 0 }
        return min(1.0, max(0.0, ratio))
    }
}

// MARK: - v2.2.0 Market-Gap Suite Models

enum MediaCompressionPreset: String, CaseIterable, Identifiable, Codable {
    case videoHEVC1080p
    case video1080p
    case video720p
    case photo2048
    case photo1600

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .videoHEVC1080p:
            return "HEVC 1080p（推荐）"
        case .video1080p:
            return "H.264 1080p"
        case .video720p:
            return "720p 省空间"
        case .photo2048:
            return "高清 2048px"
        case .photo1600:
            return "轻巧 1600px"
        }
    }

    var isVideo: Bool {
        switch self {
        case .videoHEVC1080p, .video1080p, .video720p:
            return true
        case .photo2048, .photo1600:
            return false
        }
    }

    var estimatedRatio: Double {
        switch self {
        case .videoHEVC1080p:
            return 0.32
        case .video1080p:
            return 0.55
        case .video720p:
            return 0.25
        case .photo2048:
            return 0.45
        case .photo1600:
            return 0.28
        }
    }
}

struct MediaCompressionResult: Equatable {
    let originalID: String
    let createdID: String
    let originalBytes: Int64
    let compressedBytes: Int64

    var savedBytes: Int64 {
        max(0, originalBytes - compressedBytes)
    }
}

enum ScreenshotCategory: String, CaseIterable, Identifiable, Codable {
    case qrCode
    case receipt
    case chat
    case document
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .qrCode:
            return "二维码"
        case .receipt:
            return "收据账单"
        case .chat:
            return "聊天记录"
        case .document:
            return "文档网页"
        case .other:
            return "其他"
        }
    }

    var sfSymbol: String {
        switch self {
        case .qrCode:
            return "qrcode"
        case .receipt:
            return "doc.text"
        case .chat:
            return "bubble.left.and.bubble.right"
        case .document:
            return "newspaper"
        case .other:
            return "photo"
        }
    }
}

struct ScreenshotScanItem: Identifiable, Equatable {
    let id: String
    let item: MediaItem
    let category: ScreenshotCategory
    let recognizedText: String
    let hasBarcode: Bool
}

struct FootprintCluster: Identifiable, Equatable {
    let id: String
    let latitude: Double
    let longitude: Double
    let assetIDs: [String]
    let representativeID: String

    var count: Int {
        assetIDs.count
    }
}

struct MonthlyProgress: Identifiable, Equatable {
    let year: Int
    let month: Int
    let totalCount: Int
    let reviewedCount: Int

    var id: String {
        String(format: "%04d-%02d", locale: Locale(identifier: "en_US_POSIX"), year, month)
    }

    var fraction: Double {
        guard totalCount > 0 else { return 0 }
        let ratio = Double(max(0, reviewedCount)) / Double(totalCount)
        guard ratio.isFinite else { return 0 }
        return min(1.0, max(0.0, ratio))
    }

    var isComplete: Bool {
        totalCount > 0 && reviewedCount >= totalCount
    }
}

enum PhotoAuthorizationState: Equatable {
    case notDetermined
    case denied
    case restricted
    case limited
    case authorized

    var canReadAssets: Bool {
        self == .authorized || self == .limited
    }
}

// MARK: - Media Item & Metadata

struct MediaItem: Identifiable, Equatable {
    let id: String
    let asset: PHAsset
    let category: MediaCategory
    let creationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: TimeInterval
    let isLivePhoto: Bool
    let isVideo: Bool
    let isFavorite: Bool
    let estimatedBytes: Int64

    init(
        id: String,
        asset: PHAsset,
        category: MediaCategory,
        creationDate: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        duration: TimeInterval,
        isLivePhoto: Bool,
        isVideo: Bool,
        isFavorite: Bool,
        estimatedBytes: Int64 = 0
    ) {
        self.id = id
        self.asset = asset
        self.category = category
        self.creationDate = creationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        self.isLivePhoto = isLivePhoto
        self.isVideo = isVideo
        self.isFavorite = isFavorite
        self.estimatedBytes = max(0, estimatedBytes)
    }

    init(asset: PHAsset, category: MediaCategory, estimatedBytes: Int64 = 0) {
        self.init(
            id: asset.localIdentifier,
            asset: asset,
            category: category,
            creationDate: asset.creationDate,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            duration: asset.duration,
            isLivePhoto: asset.mediaSubtypes.contains(.photoLive),
            isVideo: asset.mediaType == .video,
            isFavorite: asset.isFavorite,
            estimatedBytes: estimatedBytes
        )
    }

    static func == (lhs: MediaItem, rhs: MediaItem) -> Bool {
        lhs.id == rhs.id &&
            lhs.isFavorite == rhs.isFavorite &&
            lhs.estimatedBytes == rhs.estimatedBytes
    }

    var relativeDateText: String {
        Formatters.formatRelativeDate(creationDate)
    }

    var formattedDuration: String {
        Formatters.formatDuration(duration)
    }

    var aspectRatio: CGFloat {
        guard pixelWidth > 0 else { return 1 }
        return CGFloat(pixelWidth) / CGFloat(max(1, pixelHeight))
    }

    func withFavorite(_ value: Bool) -> MediaItem {
        MediaItem(
            id: id,
            asset: asset,
            category: category,
            creationDate: creationDate,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            duration: duration,
            isLivePhoto: isLivePhoto,
            isVideo: isVideo,
            isFavorite: value,
            estimatedBytes: estimatedBytes
        )
    }

    func withEstimatedBytes(_ bytes: Int64) -> MediaItem {
        MediaItem(
            id: id,
            asset: asset,
            category: category,
            creationDate: creationDate,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            duration: duration,
            isLivePhoto: isLivePhoto,
            isVideo: isVideo,
            isFavorite: isFavorite,
            estimatedBytes: bytes
        )
    }
}

struct PhotoMetadata: Equatable {
    let localIdentifier: String
    let creationDate: Date?
    let relativeDateText: String
    let fullDateText: String
    let deviceModel: String?
    let aperture: String?
    let shutterSpeed: String?
    let iso: String?
    let focalLength: String?
    let fileName: String?
    let resolutionText: String
    let fileSizeBytes: Int64
    let fileSizeText: String
    let duration: TimeInterval?
    let coordinate: CLLocationCoordinate2D?
    let altitudeMeters: Double?
    let isVideo: Bool

    static func == (lhs: PhotoMetadata, rhs: PhotoMetadata) -> Bool {
        let coordinatesEqual: Bool
        switch (lhs.coordinate, rhs.coordinate) {
        case (nil, nil):
            coordinatesEqual = true
        case let (left?, right?):
            coordinatesEqual = left.latitude == right.latitude && left.longitude == right.longitude
        default:
            coordinatesEqual = false
        }

        return lhs.localIdentifier == rhs.localIdentifier &&
            lhs.creationDate == rhs.creationDate &&
            lhs.relativeDateText == rhs.relativeDateText &&
            lhs.fullDateText == rhs.fullDateText &&
            lhs.deviceModel == rhs.deviceModel &&
            lhs.aperture == rhs.aperture &&
            lhs.shutterSpeed == rhs.shutterSpeed &&
            lhs.iso == rhs.iso &&
            lhs.focalLength == rhs.focalLength &&
            lhs.fileName == rhs.fileName &&
            lhs.resolutionText == rhs.resolutionText &&
            lhs.fileSizeBytes == rhs.fileSizeBytes &&
            lhs.fileSizeText == rhs.fileSizeText &&
            lhs.duration == rhs.duration &&
            coordinatesEqual &&
            lhs.altitudeMeters == rhs.altitudeMeters &&
            lhs.isVideo == rhs.isVideo
    }
}

struct ResolvedLocation: Equatable {
    let shortText: String
    let landmarkText: String?
    let regionText: String?
}

// MARK: - Trash & Stats Models

struct PendingTrashEntry: Identifiable, Codable, Equatable {
    let id: String
    let statBucket: StatBucket
    let estimatedBytes: Int64
    let addedAt: Date
}

struct CategoryStats: Codable, Equatable {
    var viewedCount: Int = 0
    var deletedCount: Int = 0
    var freedBytes: Int64 = 0
}

struct CleanupStats: Codable, Equatable {
    var photo: CategoryStats = CategoryStats()
    var screenshot: CategoryStats = CategoryStats()
    var video: CategoryStats = CategoryStats()

    subscript(bucket: StatBucket) -> CategoryStats {
        get {
            switch bucket {
            case .photo:
                return photo
            case .screenshot:
                return screenshot
            case .video:
                return video
            }
        }
        set {
            switch bucket {
            case .photo:
                photo = newValue
            case .screenshot:
                screenshot = newValue
            case .video:
                video = newValue
            }
        }
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }

    private static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int.max : sum
    }

    var totalFreedBytes: Int64 {
        let first = Self.saturatingAdd(max(0, photo.freedBytes), max(0, screenshot.freedBytes))
        return Self.saturatingAdd(first, max(0, video.freedBytes))
    }

    var totalDeletedCount: Int {
        let first = Self.saturatingAdd(max(0, photo.deletedCount), max(0, screenshot.deletedCount))
        return Self.saturatingAdd(first, max(0, video.deletedCount))
    }

    var totalViewedCount: Int {
        let first = Self.saturatingAdd(max(0, photo.viewedCount), max(0, screenshot.viewedCount))
        return Self.saturatingAdd(first, max(0, video.viewedCount))
    }

    func fraction(of bucket: StatBucket) -> Double {
        let total = totalFreedBytes
        guard total > 0 else { return 0 }
        let ratio = Double(max(0, self[bucket].freedBytes)) / Double(total)
        guard ratio.isFinite else { return 0 }
        return min(1, max(0, ratio))
    }
}

// MARK: - Formatters

struct Formatters {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let zhCNLocale = Locale(identifier: "zh_CN")
    private static let dateFormatterLock = NSLock()

    private static let fullDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhCNLocale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy年M月d日 EEEE HH:mm"
        return formatter
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = zhCNLocale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy年M月d日 EEEE"
        return formatter
    }()

    static func formatBytes(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        guard clamped > 0 else { return "0 MB" }

        if clamped < 1_000 {
            return "\(clamped) B"
        } else if clamped < 999_500 {
            let kb = Double(clamped) / 1_000.0
            return String(format: "%.0f KB", locale: posixLocale, kb)
        } else if clamped < 999_500_000 {
            let mb = Double(clamped) / 1_000_000.0
            return String(format: "%.1f MB", locale: posixLocale, mb)
        } else {
            let gb = Double(clamped) / 1_000_000_000.0
            return String(format: "%.2f GB", locale: posixLocale, gb)
        }
    }

    static func formatRelativeDate(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "未知时间" }
        let rawElapsed = now.timeIntervalSince(date)
        guard rawElapsed.isFinite else { return "未知时间" }
        let elapsed = max(0, rawElapsed)

        if elapsed < 60 {
            return "刚刚"
        }
        if elapsed < 3_600 {
            let minutes = Int(elapsed / 60)
            return "\(minutes) 分钟前"
        }
        if elapsed < 86_400 {
            let hours = Int(elapsed / 3_600)
            return "\(hours) 小时前"
        }

        let rawDays = elapsed / 86_400
        guard rawDays.isFinite, rawDays < Double(Int.max / 2) else {
            return "很久以前"
        }
        let days = Int(rawDays)
        if days == 1 {
            return "昨天"
        }
        if days < 30 {
            return "\(days) 天前"
        }
        if days < 365 {
            let months = max(1, days / 30)
            return "\(months) 个月前"
        }

        let years = max(1, days / 365)
        return "\(years) 年前"
    }

    static func formatFullDate(_ date: Date?) -> String {
        guard let date else { return "未知日期" }
        dateFormatterLock.lock()
        defer { dateFormatterLock.unlock() }
        return fullDateFormatter.string(from: date)
    }

    static func formatDayHeader(_ date: Date) -> String {
        dateFormatterLock.lock()
        defer { dateFormatterLock.unlock() }
        return dayHeaderFormatter.string(from: date)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let clamped = min(max(0, seconds), Double(Int.max / 2))
        let totalSeconds = Int(clamped.rounded(.down))
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let secs = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", locale: posixLocale, hours, minutes, secs)
        }
        return String(format: "%d:%02d", locale: posixLocale, minutes, secs)
    }

    static func formatShutterSpeed(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "--" }
        if value < 1.0 {
            let reciprocal = 1.0 / value
            if !reciprocal.isFinite || reciprocal > 1_000_000 {
                return "< 1/1000000 s"
            }
            let denominator = max(1, Int(reciprocal.rounded()))
            if denominator == 1 {
                return "1.0 s"
            }
            return "1/\(denominator) s"
        }
        return String(format: "%.1f s", locale: posixLocale, value)
    }

    static func formatAperture(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "--" }
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.05 {
            return String(format: "f%.0f", locale: posixLocale, rounded)
        }
        return String(format: "f%.1f", locale: posixLocale, rounded)
    }

    static func formatFocalLength(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "--" }
        return String(format: "%.0f mm", locale: posixLocale, value.rounded())
    }

    static func formatISO(_ value: Int) -> String {
        "ISO \(max(0, value))"
    }
}
