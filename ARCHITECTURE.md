# 拾光 (Shiguang) — Shared Architecture Contract

Target: **iOS 16.0+**, Swift **5.9**, `SWIFT_STRICT_CONCURRENCY: minimal`, zero third-party dependencies.
Root directory: `c:\Users\hyc\Documents\projects\photo`

## Strict iOS 16 Compatibility Rules (Every Worker MUST Follow)
1. **NO iOS 17+ APIs without `#available(iOS 17.0, *)`**:
   - Use `.onChange(of: val) { newValue in }` (1-param), NOT 0-param or 2-param.
   - Use `Map(coordinateRegion: $region, annotationItems: items) { ... }` (iOS 16 MapKit), NOT `Map(initialPosition:)`.
   - Use `ObservableObject`, `@Published`, `@StateObject`, `@EnvironmentObject`, NOT `@Observable`.
   - NO `ContentUnavailableView`, NO `.symbolEffect`, NO `.sensoryFeedback`, NO `.scrollTargetBehavior`, NO `.containerRelativeFrame`, NO `.phaseAnimator`.
   - `.presentationDetents` and `.presentationDragIndicator` are iOS 16.0 safe. Avoid `.presentationBackground` (iOS 16.4+) or guard with `if #available(iOS 16.4, *)`.
2. **All UI strings in Simplified Chinese**.
3. **Pure Apple frameworks**: `SwiftUI`, `UIKit`, `Photos`, `PhotosUI`, `AVFoundation`, `AVKit`, `MapKit`, `CoreLocation`, `ImageIO`, `UniformTypeIdentifiers`.
4. **Audio safety**: Always keep `AVAudioSession` configured as `.ambient` with `.mixWithOthers` so background music is never interrupted.
5. **PhotoKit safety**: Always dispatch `@Published` mutations on `@MainActor`; never crash when `PHAsset` is deleted externally or when iCloud fails to download an asset.

---

## Folder Ownership (Disjoint — Do Not Edit Outside Your Assigned Scope)
- `core-services`: `Shiguang/Models/**`, `Shiguang/Services/**`, `ShiguangTests/**`
- `photo-deck-ui`: `Shiguang/Features/Photos/**`
- `video-feed-ui`: `Shiguang/Features/Videos/**`
- `details-stats-ui`: `Shiguang/Features/Shared/**`, `Shiguang/Features/Details/**`, `Shiguang/Features/Stats/**`

---

## Exact Public API Contract

### 1. Models (`Shiguang/Models/MediaModels.swift`)

```swift
enum MediaCategory: String, CaseIterable, Identifiable, Codable {
    case photos
    case screenshots
    case selfies
    case livePhotos
    case animated
    case videos

    var id: String { rawValue }
    var displayName: String // "照片", "截屏", "自拍", "实况", "动图", "视频"
    var sfSymbol: String    // e.g. "photo", "camera.viewfinder", "person.crop.square", "livephoto", "square.stack.3d.down.right", "play.rectangle"
    var isVideo: Bool       // self == .videos
    var statBucket: StatBucket // photos/selfies/livePhotos/animated -> .photo, screenshots -> .screenshot, videos -> .video
    static var photoMenuCategories: [MediaCategory] // [.photos, .screenshots, .selfies, .livePhotos, .animated]
}

enum StatBucket: String, CaseIterable, Codable {
    case photo
    case screenshot
    case video
    var displayName: String // "照片", "截屏", "视频"
}

enum BatchSizeOption: Int, CaseIterable, Identifiable {
    case fifteen = 15
    case twenty = 20
    case thirty = 30
    case fifty = 50
    case hundred = 100
    var id: Int { rawValue }
}

enum PhotoAuthorizationState: Equatable {
    case notDetermined
    case denied
    case restricted
    case limited
    case authorized
    var canReadAssets: Bool // self == .authorized || self == .limited
}

struct MediaItem: Identifiable, Equatable {
    let id: String // asset.localIdentifier
    let asset: PHAsset
    let category: MediaCategory
    let creationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: TimeInterval
    let isLivePhoto: Bool
    let isVideo: Bool
    let isFavorite: Bool
    let estimatedBytes: Int64 // populated lazily or from cache, defaults to 0
    // Provide helper init(asset: PHAsset, category: MediaCategory, estimatedBytes: Int64 = 0)
    // Equatable compares id & isFavorite & estimatedBytes
    // Helper: var relativeDateText: String (e.g. "22 天前", "5 年前", "刚刚", "昨天")
    // Helper: var formattedDuration: String (e.g. "01:24")
    // Helper: var aspectRatio: CGFloat (pixelWidth / max(1, pixelHeight))
    // Helper: func withFavorite(_ value: Bool) -> MediaItem
    // Helper: func withEstimatedBytes(_ bytes: Int64) -> MediaItem
}

struct PhotoMetadata: Equatable {
    let localIdentifier: String
    let creationDate: Date?
    let relativeDateText: String
    let fullDateText: String      // e.g. "2020年11月2日 星期一 15:23"
    let deviceModel: String?      // e.g. "Apple iPhone 15 Pro"
    let aperture: String?         // e.g. "f1.8"
    let shutterSpeed: String?     // e.g. "1/714 s"
    let iso: String?              // e.g. "ISO 20"
    let focalLength: String?      // e.g. "28 mm"
    let fileName: String?         // e.g. "IMG_5812.HEIC"
    let resolutionText: String    // e.g. "2028 × 2704"
    let fileSizeBytes: Int64
    let fileSizeText: String      // formatted MB/GB
    let duration: TimeInterval?
    let coordinate: CLLocationCoordinate2D? // provide Equatable manually comparing lat/lon
    let altitudeMeters: Double?
    let isVideo: Bool
    // Equatable implementation comparing all fields including coordinate lat/lon
}

struct ResolvedLocation: Equatable {
    let shortText: String   // e.g. "福建省福州市平潭县"
    let landmarkText: String? // e.g. "九层楼"
    let regionText: String? // e.g. "甘肃省酒泉市敦煌市"
}

struct PendingTrashEntry: Identifiable, Codable, Equatable {
    let id: String // localIdentifier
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
    subscript(bucket: StatBucket) -> CategoryStats { get set }
    var totalFreedBytes: Int64 { get }
    var totalDeletedCount: Int { get }
    var totalViewedCount: Int { get }
    func fraction(of bucket: StatBucket) -> Double
}

struct Formatters {
    static func formatBytes(_ bytes: Int64) -> String // e.g. "1.3 MB", "17.84 GB", "0 MB"
    static func formatRelativeDate(_ date: Date?, now: Date = Date()) -> String // "刚刚", "5 分钟前", "3 小时前", "昨天", "22 天前", "4 个月前", "5 年前"
    static func formatFullDate(_ date: Date?) -> String // "2020年11月2日 星期一 15:23"
    static func formatDayHeader(_ date: Date) -> String // "2020年11月2日 星期一"
    static func formatDuration(_ seconds: TimeInterval) -> String // "0:42" or "12:05"
    static func formatShutterSpeed(_ value: Double) -> String // e.g. "1/714 s" or "2.0 s"
    static func formatAperture(_ value: Double) -> String // e.g. "f1.8"
    static func formatFocalLength(_ value: Double) -> String // e.g. "28 mm"
    static func formatISO(_ value: Int) -> String // e.g. "ISO 20"
}
```

### 2. Services (`Shiguang/Services/**`)

- **`PhotoLibraryService: ObservableObject`** (`@MainActor` for published state & UI-facing methods):
  - `@Published private(set) var authorizationState: PhotoAuthorizationState`
  - `@Published private(set) var libraryRevision: Int` (incremented on `PHPhotoLibraryChangeObserver` events)
  - `func refreshAuthorizationStatus()`
  - `func requestAuthorization() async -> PhotoAuthorizationState`
  - `func fetchAssets(in category: MediaCategory) -> [PHAsset]`
  - `func sampleBatch(category: MediaCategory, size: Int, seenIDs: Set<String>, prioritizeUnseen: Bool, excluding: Set<String> = []) -> [MediaItem]`
  - `func fetchMediaItems(byLocalIdentifiers ids: [String]) -> [MediaItem]`
  - `func fetchAssetsOnSameDay(as date: Date) -> [MediaItem]`
  - `func countAssets(in category: MediaCategory) -> Int`
  - `func startCaching(assets: [PHAsset], targetSize: CGSize)`
  - `func stopCaching(assets: [PHAsset], targetSize: CGSize)`
  - `func requestImage(for asset: PHAsset, targetSize: CGSize, contentMode: PHImageContentMode = .aspectFit, allowNetwork: Bool = true) async -> UIImage?`
  - `func requestLivePhoto(for asset: PHAsset, targetSize: CGSize) async -> PHLivePhoto?`
  - `func requestPlayerItem(for asset: PHAsset) async -> AVPlayerItem?`
  - `func requestShareItems(for asset: PHAsset) async -> [Any]` (returns `[UIImage]` or `[URL]` for video/image sharing)
  - `func estimateFileSize(for asset: PHAsset) async -> Int64` (cached in memory!)
  - `func loadMetadata(for item: MediaItem) async -> PhotoMetadata`
  - `func setFavorite(_ isFavorite: Bool, for asset: PHAsset) async throws`
  - `func deleteAssets(localIdentifiers: [String]) async throws -> (deletedIDs: [String], failedCount: Int)`
  - Static pure helper for unit tests: `static func selectRandomSample<T>(from items: [T], id: (T) -> String, size: Int, seenIDs: Set<String>, prioritizeUnseen: Bool) -> [T]`
  - Static pure helper for unit tests: `static func dayInterval(for date: Date, calendar: Calendar = .current) -> (start: Date, end: Date)`

- **`SettingsStore: ObservableObject`**:
  - `@Published var photoBatchSize: Int` (default 30)
  - `@Published var videoBatchSize: Int` (default 15)
  - `@Published var hapticsEnabled: Bool` (default true)
  - `@Published var videoStartsMuted: Bool` (default false)
  - `@Published var prioritizeUnseen: Bool` (default true)
  - `@Published var showGestureHints: Bool` (default true)
  - `func resetDefaults()`

- **`StatsStore: ObservableObject`**:
  - `@Published private(set) var stats: CleanupStats`
  - `func recordViewed(bucket: StatBucket, count: Int = 1)`
  - `func recordDeleted(bucket: StatBucket, bytes: Int64, count: Int = 1)`
  - `func recordBatchDeleted(entries: [PendingTrashEntry])`
  - `func reset()`

- **`SeenHistoryStore: ObservableObject`**:
  - `@Published private(set) var seenIDs: Set<String>`
  - `func markSeen(_ id: String)`
  - `func markSeen(_ ids: [String])`
  - `func reset()`
  - `var count: Int`

- **`PendingTrashStore: ObservableObject`**:
  - `@Published private(set) var entries: [PendingTrashEntry]`
  - `var count: Int`
  - `var totalEstimatedBytes: Int64`
  - `var idSet: Set<String>`
  - `func contains(_ id: String) -> Bool`
  - `func enqueue(item: MediaItem, estimatedBytes: Int64? = nil)`
  - `func updateEstimatedBytes(for id: String, bytes: Int64)`
  - `func remove(id: String)`
  - `func removeAll(ids: [String])`
  - `func clear()`

- **`LocationGeocoderService`** (singleton `LocationGeocoderService.shared`):
  - `func resolve(location: CLLocation?) async -> ResolvedLocation?` (cached by rounded lat/lon key, gracefully handles rate limits)

- **`DominantColorExtractor`**:
  - `static func extractColors(from image: UIImage) async -> [Color]` (returns 2-3 ambient background `Color` values for gradients, fast off-main-thread downsampling)

- **`HapticService`**:
  - `static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle, enabled: Bool)`
  - `static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType, enabled: Bool)`
  - `static func selection(enabled: Bool)`

- **`AudioSessionService`**:
  - `static func configureAmbient()`

### 3. Shared UI (`Shiguang/Features/Shared/**`)

- **`DesignTokens`** enum (`DesignSystem.swift`):
  - `canvasBackground: Color` (`#0B0B0F`)
  - `surface: Color` (`#15151B`)
  - `surfaceElevated: Color` (`#1E1E27`)
  - `glassFill: Color` (`Color.white.opacity(0.11)`)
  - `glassBorder: Color` (`Color.white.opacity(0.16)`)
  - `accentIndigo: Color` (`#5B6EF5`)
  - `accentBlue: Color` (`#5A8DEE`)
  - `destructiveRed: Color` (`#F2555A`)
  - `favoriteRed: Color` (`#FF3B4E`)
  - `freedLime: Color` (`#A6E246`)
  - `textPrimary: Color` (`.white`)
  - `textSecondary: Color` (`Color.white.opacity(0.68)`)
  - `textTertiary: Color` (`Color.white.opacity(0.45)`)
  - View modifiers: `.glassCapsule()`, `.glassCircle(size:)`
- **`ShareSheet: UIViewControllerRepresentable`** (`ShareSheet.swift`): wraps `UIActivityViewController(activityItems: items, applicationActivities: nil)`
- **`FloatingTabBar: View`**: `init(selectedTab: Binding<AppTab>, pendingTrashCount: Int)`
- **`PermissionView: View`**: `init(state: PhotoAuthorizationState, onRequestPermission: @escaping () -> Void)`
- **`BatchSizeSheet: View`**: reads `@EnvironmentObject var settingsStore: SettingsStore` (uses `BatchSizeOption.allCases`, dark glass styling matching 去留)
- **`BatchSummaryView: View`**: `init(title: String, onConfirmSuccess: @escaping () -> Void, onDismiss: @escaping () -> Void)` — reads `photoService`, `statsStore`, `trashStore`, `settingsStore` from environment. Displays count, total estimated space, 3-col thumbnail grid where tapping a tile removes/rescues it from trash queue, "确认删除 N 项" button calling `photoService.deleteAssets(localIdentifiers:)` and updating `statsStore` + `trashStore`, and "清空待删列表" secondary action.
- **`HeartBurstOverlay: View`**: `init(triggerID: UUID?)` (plays juicy multi-heart burst animation whenever `triggerID` changes to non-nil!)

### 4. Feature Views

- **`PhotoDetailSheet: View`** (`Shiguang/Features/Details/PhotoDetailSheet.swift`):
  - `init(item: MediaItem, onOpenSameDay: ((Date) -> Void)? = nil)`
  - Reads `photoService` from environment; loads `PhotoMetadata` and `ResolvedLocation`; renders relative age, full date, camera info chips (aperture/shutter/ISO/focal), filename/resolution/size(/duration), MapKit map with green dot & altitude pill, bottom dismiss chevron pill + "回到那天" button (presents `SameDayView` internally if `onOpenSameDay` is nil, or invokes callback!).
- **`SameDayView: View`** (`Shiguang/Features/Details/SameDayView.swift`):
  - `init(date: Date)` — reads `photoService`, `statsStore`, `trashStore`, `settingsStore`. Displays 3-column grid of all items on that calendar day with fullscreen preview/favorite/share/delete/detail!
- **`PhotosDeckView: View`** (`Shiguang/Features/Photos/PhotosDeckView.swift`):
  - `init(isActiveTab: Bool, onImmersionChanged: @escaping (Bool) -> Void, onOpenBatchSize: @escaping () -> Void, onOpenTrashSummary: @escaping (String) -> Void)`
- **`VideoFeedView: View`** (`Shiguang/Features/Videos/VideoFeedView.swift`):
  - `init(isActiveTab: Bool, onOpenBatchSize: @escaping () -> Void, onOpenTrashSummary: @escaping (String) -> Void)`
- **`StatsView: View`** (`Shiguang/Features/Stats/StatsView.swift`):
  - `init(onOpenTrashSummary: @escaping () -> Void, onOpenBatchSize: @escaping () -> Void)`
- **`SettingsSheet: View`** (`Shiguang/Features/Stats/SettingsSheet.swift`):
  - reads `settingsStore`, `statsStore`, `seenStore`, `photoService` from environment.
