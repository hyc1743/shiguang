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
        onThisDayWidgetEnabled: Bool = true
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
    }

    var enabledToolsCount: Int {
        var count = 0
        if similarCleanupEnabled { count += 1 }
        if blurDetectionEnabled { count += 1 }
        if liveToStillEnabled { count += 1 }
        if quickAlbumArchiveEnabled { count += 1 }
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
