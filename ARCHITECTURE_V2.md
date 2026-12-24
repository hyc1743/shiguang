# 拾光 Shiguang v2.0.0 — Modular Feature Suite Contract

Target: **iOS 16.0+**, Swift **5.9**, `SWIFT_STRICT_CONCURRENCY: minimal`, zero third-party dependencies.
Principle: **Every unsolved market pain point is solved natively on-device, and EVERY feature is independently toggleable so the default UI stays minimal and serene.**

## Strict Rules
- Strictly **iOS 16.0+** (no unguarded iOS 17+ APIs, only 1-param `.onChange(of:)`, `ObservableObject`, `Map(coordinateRegion:)`, no `ContentUnavailableView`, no `sensoryFeedback`, no `symbolEffect`, no `AppIntents` in widget — use `StaticConfiguration`).
- Simplified Chinese UI everywhere.
- **Zero Swift 5 `Sendable` / unused-result warnings**!
- Never auto-select or auto-delete photos from Vision similarity or blur scanning — always human-in-the-loop + `PendingTrashStore` / system Recently Deleted.
- Never silently download iCloud originals when `dataSaverMode == true`.
- Guard all `Range`, array subscripts, `Int(...)`, `isFinite`, `CMTime.isNumeric`, `CLLocationCoordinate2DIsValid`.
- All `withCheckedContinuation` must be guarded by `ResumeOnce<T>` + `withTaskCancellationHandler`.

---

## Folder Ownership
- **Coordinator**: `ARCHITECTURE_V2.md`, `project.yml`, `Shiguang/Info.plist`, `Shiguang/Shiguang.entitlements`, `Shiguang/ShiguangApp.swift`, `Shiguang/RootView.swift`, `ShiguangWidget/**`, `.github/workflows/build-ipa.yml`, `README.md`
- **`core-services`**: `Shiguang/Models/**`, `Shiguang/Services/**`, `ShiguangTests/**`
- **`photo-deck-ui`**: `Shiguang/Features/Photos/**`
- **`video-feed-ui`**: `Shiguang/Features/Videos/**`
- **`tools-ui`**: `Shiguang/Features/Tools/**`
- **`details-stats-ui`**: `Shiguang/Features/Shared/**`, `Shiguang/Features/Details/**`, `Shiguang/Features/Stats/**`

---

## New & Extended Models (`Shiguang/Models/MediaModels.swift`)

### `BatchSizeOption` (extended)
`case fifteen = 15, twenty = 20, thirty = 30, fifty = 50, hundred = 100, twoHundred = 200, fiveHundred = 500`

### `FeatureFlags: Codable, Equatable`
All properties have defaults for safe backward-compatible decoding (implement custom `init(from:)` using `decodeIfPresent` for EVERY key!):
- `excludeFavorites: Bool = false` — 跳过已收藏
- `excludeAlbumOrganized: Bool = false` — 跳过已加入自定义相册的照片
- `dataSaverMode: Bool = false` — 省流量模式（不自动下载 iCloud 原图/原视频）
- `showICloudBadge: Bool = true` — 显示 iCloud 云端角标
- `showFileSizeBadge: Bool = true` — 显示文件大小角标
- `quickAlbumArchiveEnabled: Bool = true` — 快捷「加入相册」归档
- `liveToStillEnabled: Bool = true` — 实况转静态安全瘦身
- `similarCleanupEnabled: Bool = true` — 相似照片 / 连拍本地分组
- `blurDetectionEnabled: Bool = true` — 模糊废片本地筛查
- `onThisDayReminderEnabled: Bool = false` — 「那年今日」本地温和提醒
- `continuousReviewMode: Bool = false` — 连续无限流模式（刷完自动接下一组）
- `resumeProgressEnabled: Bool = true` — 断点续看（重启保留当前批次与位置）
- `onThisDayWidgetEnabled: Bool = true` — 同步预览图到桌面「那年今日」小组件

Helper: `var enabledToolsCount: Int` (counts `similarCleanupEnabled`, `blurDetectionEnabled`, `liveToStillEnabled`, `quickAlbumArchiveEnabled`).

### `ReviewScope: Codable, Equatable, Hashable`
```swift
enum ReviewScope: Codable, Equatable, Hashable {
    case all
    case month(year: Int, month: Int)
    case album(id: String, title: String)
    var displayName: String // "全部随机" / "2026年12月" / album title
    var isAll: Bool
}
```

### `PhotoSortMode: String, CaseIterable, Identifiable, Codable`
- `case random` ("随机盲盒")
- `case newest` ("最新优先")
- `case oldest` ("最旧优先")
- `case largest` ("大文件优先")
Each has `var id: String`, `var displayName: String`, `var sfSymbol: String`.

### `VideoFilterMode: String, CaseIterable, Identifiable, Codable`
- `case all` ("全部视频")
- `case screenRecording` ("屏幕录制")
- `case longVideo` ("长视频 >1分钟")
Each has `var id: String`, `var displayName: String`, `var sfSymbol: String`.

### `VideoSortMode: String, CaseIterable, Identifiable, Codable`
- `case random` ("随机盲盒")
- `case largest` ("最大优先")
- `case longest` ("最长优先")
- `case newest` ("最新优先")
Each has `var id: String`, `var displayName: String`, `var sfSymbol: String`.

### `MonthBucket: Identifiable, Equatable, Hashable`
```swift
struct MonthBucket: Identifiable, Equatable, Hashable {
    let year: Int
    let month: Int
    let count: Int
    var id: String { String(format: "%04d-%02d", year, month) }
    var displayTitle: String // e.g. "2026年12月"
}
```

### `AlbumSummary: Identifiable, Equatable`
```swift
struct AlbumSummary: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
    let isEditable: Bool
    let collection: PHAssetCollection
    static func == (lhs: AlbumSummary, rhs: AlbumSummary) -> Bool // id, title, count, isEditable
}
```

### `PersistedDeckSession: Codable, Equatable`
```swift
struct PersistedDeckSession: Codable, Equatable {
    let categoryRaw: String
    let scope: ReviewScope
    let sortModeRaw: String
    let videoFilterRaw: String?
    let assetIDs: [String]
    let currentIndex: Int
    let savedAt: Date
}
```

### Analysis & Tool Models
```swift
enum SimilarityThreshold: String, CaseIterable, Identifiable {
    case strict  // distance <= 0.35
    case balanced // distance <= 0.52
    case loose   // distance <= 0.68
    var id: String
    var displayName: String // "严格" / "适中" / "宽松"
    var maxDistance: Float
}

struct SimilarityGroup: Identifiable, Equatable {
    let id: String
    let reason: String // "连拍" or "相似照片"
    let items: [MediaItem]
    let bestPickID: String
    let sharpnessScores: [String: Double]
}

enum BlurSensitivity: String, CaseIterable, Identifiable {
    case strict   // stricter threshold, fewer hits
    case balanced
    case loose    // more candidates
    var id: String
    var displayName: String // "严格" / "适中" / "宽松"
}

enum ImageQualityIssue: String, Codable, Equatable {
    case blurry   // "疑似模糊"
    case dark     // "画面过暗"
    case bright   // "画面过曝"
    var displayName: String
}

struct BlurCandidate: Identifiable, Equatable {
    let id: String // item.id
    let item: MediaItem
    let sharpnessScore: Double
    let meanLuminance: Double
    let issue: ImageQualityIssue
}

struct LiveToStillCandidate: Identifiable, Equatable {
    let id: String
    let item: MediaItem
    let photoBytes: Int64
    let pairedVideoBytes: Int64 // estimated savings!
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
```

---

## Services (`Shiguang/Services/**`)

### `SettingsStore` (extended, `@MainActor ObservableObject`)
Add published persisted properties:
- `@Published var featureFlags: FeatureFlags` (default `FeatureFlags()`)
- `@Published var excludedAlbumIDs: Set<String>` (default `[]`)
- `@Published var recentAlbumIDs: [String]` (max 3, most recent first, helper `func markAlbumUsed(_ id: String)`)
- `@Published var reminderHour: Int` (default `20`)
- `@Published var reminderMinute: Int` (default `30`)
- `@Published var photoReviewScope: ReviewScope` (default `.all`)
- `@Published var photoSortMode: PhotoSortMode` (default `.random`)
- `@Published var videoReviewScope: ReviewScope` (default `.all`)
- `@Published var videoFilterMode: VideoFilterMode` (default `.all`)
- `@Published var videoSortMode: VideoSortMode` (default `.random`)
- Update `resetDefaults()` to reset flags cleanly (keeping `excludedAlbumIDs` untouched OR clearing? Better: provide `resetDefaults()` resetting preferences & flags, keep `excludedAlbumIDs` intact unless explicitly cleared).

### `ResumeSessionStore` (`@MainActor ObservableObject` in `AppStores.swift`)
- `init(defaults: UserDefaults = .standard)`
- `func savePhotoSession(_ session: PersistedDeckSession)`
- `func loadPhotoSession() -> PersistedDeckSession?`
- `func clearPhotoSession()`
- `func saveVideoSession(_ session: PersistedDeckSession)`
- `func loadVideoSession() -> PersistedDeckSession?`
- `func clearVideoSession()`
- `func flushPendingPersistence()`
(Also fix the 2 Swift 5 `Sendable` warnings in `SeenHistoryStore` by capturing `let storageKey = Self.storageKey` and `nonisolated` wrapper box!)

### `PhotoLibraryService` (extended, backwards compatible defaults!)
Keep all existing method signatures working, adding optional defaulted params / new methods:
- `func sampleBatch(category: MediaCategory, size: Int, seenIDs: Set<String>, prioritizeUnseen: Bool, excluding: Set<String> = [], scope: ReviewScope = .all, sortMode: PhotoSortMode = .random, excludeFavorites: Bool = false, excludedAssetIDs: Set<String> = []) -> [MediaItem]`
- `func sampleVideoBatch(size: Int, seenIDs: Set<String>, prioritizeUnseen: Bool, excluding: Set<String> = [], scope: ReviewScope = .all, filterMode: VideoFilterMode = .all, sortMode: VideoSortMode = .random, excludeFavorites: Bool = false, excludedAssetIDs: Set<String> = []) -> [MediaItem]`
- `func fetchAvailableMonths(isVideo: Bool) -> [MonthBucket]` (newest first)
- `func fetchAssets(inScope scope: ReviewScope, isVideo: Bool, limit: Int? = nil) -> [MediaItem]`
- `func fetchOnThisDayHistory(referenceDate: Date = Date()) -> [MediaItem]` (same month & day from **prior years**, newest year first!)
- `func fetchLivePhotoCandidates(scope: ReviewScope = .all, excludedAssetIDs: Set<String> = []) -> [MediaItem]`
- `func estimateLivePhotoSavings(for asset: PHAsset) async -> (photoBytes: Int64, videoBytes: Int64)`
- `func isAssetInCloudOnly(_ asset: PHAsset) -> Bool` (checks `PHAssetResource.assetResources` KVC `"locallyAvailable"` safely — lightweight! Only cache in memory, guard `responds(to:)`).
- `nonisolated static func isLikelyScreenRecording(filename: String?, pixelWidth: Int, pixelHeight: Int, hasLensMetadata: Bool) -> Bool` (pure testable helper!)
- `func isScreenRecording(_ asset: PHAsset) -> Bool`
- Ensure `requestImage(..., allowNetwork: true)`, `requestLivePhoto(..., allowNetwork: Bool = true)`, `requestPlayerItem(..., allowNetwork: Bool = true)`, `loadMetadata(..., allowNetwork: Bool = true)` respect `allowNetwork` for `dataSaverMode`!

### `AlbumService` (`@MainActor` or static helpers in `Shiguang/Services/AlbumService.swift`)
- `static func fetchUserAlbums(onlyEditable: Bool = false) -> [AlbumSummary]`
- `static func fetchAssetIDs(inAlbumIDs albumIDs: Set<String>) -> Set<String>` (fast background-safe fetch of all asset localIdentifiers in excluded albums!)
- `static func fetchAllOrganizedAssetIDs() -> Set<String>` (all asset IDs belonging to ANY user custom album!)
- `static func addAssets(localIdentifiers: [String], toAlbumID albumID: String) async throws`
- `static func createAlbum(title: String, addingAssetIDs ids: [String]) async throws -> AlbumSummary`
- `static func fetchAlbumCover(collection: PHAssetCollection, targetSize: CGSize) async -> UIImage?`

### `AnalysisService` (`Shiguang/Services/AnalysisService.swift`)
- Pure testable static helpers (`nonisolated`):
  - `static func computeLaplacianVariance(grayscale: [UInt8], width: Int, height: Int) -> Double`
  - `static func computeMeanLuminance(grayscale: [UInt8], width: Int, height: Int) -> Double`
  - `static func classifyQuality(sharpness: Double, luminance: Double, sensitivity: BlurSensitivity) -> ImageQualityIssue?`
  - `static func clusterByDistance(ids: [String], distances: (Int, Int) -> Float?, maxDistance: Float) -> [[Int]]` (union-find clustering!)
- Async local-only analysis (strictly `isNetworkAccessAllowed = false` to NEVER burn iCloud data!):
  - `static func scanSimilarPhotos(items: [MediaItem], threshold: SimilarityThreshold, photoService: PhotoLibraryService, onProgress: @escaping @MainActor (Int, Int) -> Void) async -> [SimilarityGroup]` (combines `PHAsset.burstIdentifier` native groups + Vision `VNGenerateImageFeaturePrintRequest`!)
  - `static func scanBlurryPhotos(items: [MediaItem], sensitivity: BlurSensitivity, photoService: PhotoLibraryService, onProgress: @escaping @MainActor (Int, Int) -> Void) async -> [BlurCandidate]`

### `LiveToStillService` (`Shiguang/Services/LiveToStillService.swift`)
- `static func convertToStill(item: MediaItem) async throws -> LiveToStillResult`
  1. Finds primary `.fullSizePhoto` (fallback `.photo`) resource, reads raw bytes via `PHAssetResourceManager.requestData` (respects task cancellation!).
  2. Finds all user custom album `PHAssetCollection`s currently containing `item.asset`.
  3. Inside `PHPhotoLibrary.shared().performChanges`: creates new still asset (`PHAssetCreationRequest.forAsset().addResource(with: .photo, data: photoData, options: options)`), copies `creationDate`, `location`, `isFavorite`, adds the placeholder to every matching custom album!
  4. **Never deletes the original Live Photo** — caller adds `item` to `PendingTrashStore` so the user safely reviews/deletes it via system Recently Deleted (30-day safety net)!

### `ReminderService` (`Shiguang/Services/ReminderService.swift`)
- `@MainActor static func authorizationStatus() async -> UNAuthorizationStatus`
- `@MainActor static func requestAndScheduleDaily(hour: Int, minute: Int) async -> Bool`
- `static func scheduleDailyReminder(hour: Int, minute: Int) async throws`
- `static func cancelDailyReminder()`
Uses identifier `"shiguang.onthisday.daily"` and `userInfo: ["deepLink": "shiguang://onthisday"]`.

### `WidgetBridgeService` (`Shiguang/Services/WidgetBridgeService.swift`)
- `static let appGroupID = "group.io.github.hyc1743.shiguang"`
- `static let snapshotFilename = "widget_snapshot.json"`
- `static let imageFilename = "widget_photo.jpg"`
- `static func updateSnapshot(using photoService: PhotoLibraryService, enabled: Bool) async`
  - If `!enabled`, clears snapshot files (if container accessible).
  - Else picks an "On This Day" photo (falling back to a random photo), requests a small `<= 600px` image (`isNetworkAccessAllowed = false`), writes JPEG + `WidgetSnapshotPayload` JSON atomically into App Group container, calls `WidgetCenter.shared.reloadAllTimelines()`. Safe no-op if App Group container is nil!

---

## Feature Views Contract

### `Shiguang/Features/Tools/` (`tools-ui`)
- `FeatureCenterView: View` — `init()` (reads `settingsStore`, `photoService`)
- `ExcludedAlbumsSheet: View` — `init()` (reads `settingsStore`)
- `ScopeFilterSheet: View` — `init(isVideo: Bool, scope: Binding<ReviewScope>, photoSortMode: Binding<PhotoSortMode>, videoFilterMode: Binding<VideoFilterMode>, videoSortMode: Binding<VideoSortMode>, onApply: @escaping () -> Void)`
- `AlbumPickerSheet: View` — `init(assetIDs: [String], onCompleted: ((String) -> Void)? = nil)` (reads `settingsStore`)
- `SimilarPhotosView: View` — `init()` (reads `photoService`, `settingsStore`, `trashStore`, `statsStore`)
- `BlurryPhotosView: View` — `init()` (reads `photoService`, `settingsStore`, `trashStore`, `statsStore`)
- `LiveToStillView: View` — `init()` (reads `photoService`, `settingsStore`, `trashStore`, `statsStore`)

### `Shiguang/Features/Details/SameDayView.swift` (`details-stats-ui`)
- `init(date: Date)` (existing, kept!)
- `init(isOnThisDayMode: Bool)` (new convenience init for cross-year「那年今日」!)

### `Shiguang/RootView.swift` (Coordinator)
- Handles `.onOpenURL` for `shiguang://onthisday` -> presents `SameDayView(isOnThisDayMode: true)`!
- Handles notification tap via `NotificationCenter` / delegate (`ShiguangApp.swift`) -> opens `SameDayView(isOnThisDayMode: true)`!
- Calls `WidgetBridgeService.updateSnapshot(...)` lazily on background / launch when `featureFlags.onThisDayWidgetEnabled`!
- Passes `ResumeSessionStore` as `@EnvironmentObject`!
