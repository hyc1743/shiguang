# 拾光 Shiguang v2.1.0 — Flight Mode (`飞行模式`) Contract

Target: **iOS 16.0+**, Swift **5.9**, `SWIFT_STRICT_CONCURRENCY: minimal`, zero third-party dependencies.

## Design Goals
1. **Bounded, resumable offline Flight Pack** stored in `Library/Application Support/Shiguang/FlightPack/` with `isExcludedFromBackup = true` (NEVER `Caches/`, NEVER duplicate copies in system `PHPhotoLibrary`).
2. **Zero network in Flight Mode**: force `allowNetwork = false`, skip `CLGeocoder`, serve pre-cached JPEG / MP4 / poster / `PhotoMetadata` / `ResolvedLocation` / dominant colors directly from disk!
3. **Landing wrap-up**: `NWPathMonitor` detects return to connectivity while Flight Mode is active and surfaces a gentle non-blocking banner (Confirm Pending Trash / Manage or Clear Cache).
4. **Zero regressions**: keep all v2.0.0 safety checks, 1-param `.onChange(of:)`, iOS 16 APIs, zero Swift 5 warnings!

---

## Models (`Shiguang/Models/MediaModels.swift`)

Add `var flightModeEnabled: Bool = true` to `FeatureFlags` (with backward-compatible `decodeIfPresent`!).

```swift
enum NetworkConnectionState: Equatable {
    case wifi
    case cellular
    case offline
    case unknown
    var displayName: String // "Wi-Fi", "蜂窝网络", "无网络", "检测中"
}

enum FlightPhotoQuality: String, CaseIterable, Identifiable, Codable {
    case smooth // maxLongEdge: 1280, jpegQuality: 0.78, estBytes: 300_000
    case hd     // maxLongEdge: 2048, jpegQuality: 0.86, estBytes: 700_000
    var id: String { rawValue }
    var displayName: String // "流畅 (1280px)" / "高清 (2048px)"
    var maxLongEdge: CGFloat
    var jpegQuality: CGFloat
    var estimatedBytesPerPhoto: Int64
}

enum FlightVideoQuality: String, CaseIterable, Identifiable, Codable {
    case compressed720p // AVAssetExportPreset1280x720, estBytes: 18_000_000
    case originalUnder100MB // original resource <= 100 MB, estBytes: 35_000_000
    var id: String { rawValue }
    var displayName: String // "720p 压缩" / "原片 ≤100 MB"
    var estimatedBytesPerVideo: Int64
    var maxOriginalBytes: Int64 // e.g. 100_000_000 for originalUnder100MB, 250_000_000 for compressed input
}

enum FlightStorageBudget: Int64, CaseIterable, Identifiable, Codable {
    case mb500 = 500_000_000
    case gb1   = 1_000_000_000
    case gb2   = 2_000_000_000
    var id: Int64 { rawValue }
    var displayName: String // "500 MB" / "1 GB" / "2 GB"
}

struct FlightPackConfig: Codable, Equatable {
    var scope: ReviewScope = .all
    var prioritizeUnseen: Bool = true
    var photoCount: Int = 200          // 100, 200, 300, 500
    var photoQuality: FlightPhotoQuality = .smooth
    var includeVideos: Bool = false
    var videoCount: Int = 10           // 10, 20, 30
    var videoQuality: FlightVideoQuality = .compressed720p
    var includeLiveVideos: Bool = false
    var storageBudget: FlightStorageBudget = .gb1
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
    // helpers: init(from: PhotoMetadata), func toPhotoMetadata() -> PhotoMetadata
}

struct FlightPackLocationDTO: Codable, Equatable {
    let shortText: String
    let landmarkText: String?
    let regionText: String?
    // helpers: init(from: ResolvedLocation), func toResolvedLocation() -> ResolvedLocation
}

struct FlightPackRGB: Codable, Equatable {
    let red: Double
    let green: Double
    let blue: Double
}

struct FlightPackEntry: Identifiable, Codable, Equatable {
    let id: String // PHAsset localIdentifier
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
    let photoFileName: String?      // JPEG for photos or poster for videos
    let videoFileName: String?      // MP4/MOV for offline videos
    let liveVideoFileName: String?  // optional paired MOV for Live Photos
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
    // helpers: photoEntries, videoEntries, totalCachedBytes
}

struct FlightPackProgress: Equatable {
    var completedCount: Int = 0
    var totalCount: Int = 0
    var currentPhase: String = "" // e.g. "正在离线照片" / "正在压缩视频" / "正在解析拍摄地点"
    var bytesWritten: Int64 = 0
    var skippedCount: Int = 0
    var failedCount: Int = 0
    var fraction: Double // finite 0...1
}
```

Note: Make `PhotoMetadata` coordinate/altitude safe (`CLLocationCoordinate2DIsValid`, `altitude.isFinite`) when converting DTO ↔ `PhotoMetadata`!

---

## Service (`Shiguang/Services/FlightPackService.swift`)

`@MainActor final class FlightPackService: ObservableObject`:
- Published state:
  - `@Published private(set) var manifest: FlightPackManifest?`
  - `@Published var config: FlightPackConfig` (persisted in `UserDefaults`)
  - `@Published private(set) var isFlightModeActive: Bool` (persisted in `UserDefaults`)
  - `@Published private(set) var isPacking: Bool = false`
  - `@Published private(set) var progress: FlightPackProgress = FlightPackProgress()`
  - `@Published private(set) var lastErrorMessage: String?`
  - `@Published private(set) var networkState: NetworkConnectionState = .unknown`
  - `@Published private(set) var availableDiskBytes: Int64 = 0`
  - `@Published private(set) var showLandingPrompt: Bool = false`
- Computed helpers:
  - `var hasPack: Bool` (`!(manifest?.entries.isEmpty ?? true)`)
  - `var cachedPhotoCount: Int`
  - `var cachedVideoCount: Int`
  - `var totalCachedBytes: Int64`
  - `var isPackIncomplete: Bool` (planned IDs remain uncached!)
  - `var estimatedPackBytes: Int64`
  - `func containsEntry(id: String) -> Bool`
- Pure testable `nonisolated static` helpers:
  - `static let minimumFreeHeadroomBytes: Int64 = 2_000_000_000` (2 GB)
  - `static func estimatedBytes(for config: FlightPackConfig) -> Int64`
  - `static func hasSufficientDiskSpace(availableBytes: Int64, requiredBytes: Int64, budgetBytes: Int64) -> Bool`
  - `static func remainingBudgetBytes(budgetBytes: Int64, currentBytes: Int64) -> Int64`
- Offline pack lifecycle:
  - `func refreshDiskSpace()`
  - `func startPacking(using photoService: PhotoLibraryService, settingsStore: SettingsStore, seenStore: SeenHistoryStore, trashStore: PendingTrashStore, resumeExisting: Bool = false)`
  - `func pauseOrCancelPacking()`
  - `func clearPack()` (deletes `Application Support/Shiguang/FlightPack/`, resets `isFlightModeActive = false`, `showLandingPrompt = false`, preserves system Photos!)
  - `func activateFlightMode()` / `func deactivateFlightMode()`
  - `func dismissLandingPrompt()`
- Offline data readers (ZERO network calls!):
  - `func photoItems(in photoService: PhotoLibraryService, excluding: Set<String> = []) -> [MediaItem]`
  - `func videoItems(in photoService: PhotoLibraryService, excluding: Set<String> = []) -> [MediaItem]`
  - `func loadLocalImage(for id: String) async -> UIImage?` (reads cached JPEG off `@MainActor`)
  - `func localImageURL(for id: String) -> URL?`
  - `func localVideoURL(for id: String) -> URL?`
  - `func localLiveVideoURL(for id: String) -> URL?`
  - `func cachedMetadata(for id: String) -> PhotoMetadata?`
  - `func cachedLocation(for id: String) -> ResolvedLocation?`
  - `func cachedDominantColors(for id: String) -> [Color]?`
  - `func cachedOriginalBytes(for id: String) -> Int64?`
  - `func hasCachedLiveVideo(for id: String) -> Bool`

---

## View Wiring
- **`FlightModeView`** (`Shiguang/Features/Tools/FlightModeView.swift`):
  - `init(onOpenTrashSummary: (() -> Void)? = nil)`
  - Reads `flightPackService`, `photoService`, `settingsStore`, `seenStore`, `trashStore`, `statsStore`.
- **`PhotosDeckView`**: optional `onOpenFlightMode: (() -> Void)? = nil` (default `nil`), reads `@EnvironmentObject private var flightPackService: FlightPackService`.
- **`VideoFeedView`**: optional `onOpenFlightMode: (() -> Void)? = nil` (default `nil`), reads `@EnvironmentObject private var flightPackService: FlightPackService`.
- **`PhotoDetailSheet`**: reads `@EnvironmentObject private var flightPackService: FlightPackService` (make sure EVERY presenter of `PhotoDetailSheet` forwards `flightPackService`!).
- **`RootView`**: owns `@StateObject`? No — `ShiguangApp` owns `@StateObject private var flightPackService = FlightPackService()` and injects `.environmentObject(flightPackService)` at the root `WindowGroup`, so sheets inherit cleanly AND we still pass explicitly on `.sheet`s!
- **Landing banner in `RootView`**: when `flightPackService.showLandingPrompt == true`, displays sleek dismissible top/bottom capsule banner: `"已恢复联网 · 飞行模式整理完成"` with `"待删确认"` (if `trashStore.count > 0`) and `"管理/清缓存"` (opens `FlightModeView`) buttons!
