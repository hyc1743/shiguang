# 拾光 Shiguang v2.2.0 — Complete Market-Gap Suite Contract

Target: **iOS 16.0+**, Swift **5.9**, `SWIFT_STRICT_CONCURRENCY: minimal`, zero third-party dependencies, **ZERO Swift compiler warnings**.

## Ownership (Disjoint)
- Coordinator: `ARCHITECTURE_V22.md`, `project.yml`, `Shiguang/Info.plist`, `Shiguang/ShiguangApp.swift`, `Shiguang/RootView.swift`, `README.md`, `.github/workflows/build-ipa.yml`
- `core-services`: `Shiguang/Models/**`, `Shiguang/Services/**`, `ShiguangTests/**`
- `tools-ui`: `Shiguang/Features/Tools/**`
- `photo-deck-ui`: `Shiguang/Features/Photos/**`
- `video-feed-ui`: `Shiguang/Features/Videos/**`
- `details-stats-ui`: `Shiguang/Features/Shared/**`, `Shiguang/Features/Details/**`, `Shiguang/Features/Stats/**`

---

## Models (`Shiguang/Models/MediaModels.swift`)

### `FeatureFlags` additions (all `decodeIfPresent` backward-compatible!)
- `mediaCompressionEnabled: Bool = true`
- `privacyShareEnabled: Bool = false`
- `screenshotSmartScanEnabled: Bool = true`
- `footprintMapEnabled: Bool = true`
- `bookmarkEnabled: Bool = true`
- `landscapeViewerEnabled: Bool = true`

Update `enabledToolsCount` to count core toolbox tools (keep positive & intuitive, e.g. `similarCleanupEnabled`, `blurDetectionEnabled`, `liveToStillEnabled`, `quickAlbumArchiveEnabled`, `flightModeEnabled`, `mediaCompressionEnabled`, `screenshotSmartScanEnabled`, `footprintMapEnabled`, `bookmarkEnabled`).

### New v2.2 Types
```swift
enum MediaCompressionPreset: String, CaseIterable, Identifiable, Codable {
    case videoHEVC1080p
    case video1080p
    case video720p
    case photo2048
    case photo1600
    var id: String { rawValue }
    var displayName: String // "HEVC 1080p（推荐）" / "H.264 1080p" / "720p 省空间" / "高清 2048px" / "轻巧 1600px"
    var isVideo: Bool
    var estimatedRatio: Double // e.g. 0.32, 0.55, 0.25, 0.45, 0.28
}

struct MediaCompressionResult: Equatable {
    let originalID: String
    let createdID: String
    let originalBytes: Int64
    let compressedBytes: Int64
    var savedBytes: Int64 { max(0, originalBytes - compressedBytes) }
}

enum ScreenshotCategory: String, CaseIterable, Identifiable, Codable {
    case qrCode     // "二维码"
    case receipt    // "收据账单"
    case chat       // "聊天记录"
    case document   // "文档网页"
    case other      // "其他"
    var id: String { rawValue }
    var displayName: String
    var sfSymbol: String
}

struct ScreenshotScanItem: Identifiable, Equatable {
    let id: String
    let item: MediaItem
    let category: ScreenshotCategory
    let recognizedText: String
    let hasBarcode: Bool
}

struct FootprintCluster: Identifiable, Equatable {
    let id: String // grid cell key e.g. "39.9,116.4"
    let latitude: Double
    let longitude: Double
    let assetIDs: [String]
    let representativeID: String
    var count: Int { assetIDs.count }
}

struct MonthlyProgress: Identifiable, Equatable {
    let year: Int
    let month: Int
    let totalCount: Int
    let reviewedCount: Int
    var id: String { String(format: "%04d-%02d", year, month) }
    var fraction: Double // finite 0...1
    var isComplete: Bool // totalCount > 0 && reviewedCount >= totalCount
}
```

---

## Services (`Shiguang/Services/**`)

1. **`BookmarkStore`** (`AppStores.swift`, `@MainActor final class BookmarkStore: ObservableObject`):
   - `@Published private(set) var bookmarkedIDs: Set<String>`
   - `var count: Int`
   - `init(defaults: UserDefaults = .standard)`
   - `func contains(_ id: String) -> Bool`
   - `func add(_ id: String)` / `func add(_ ids: [String])`
   - `func remove(_ id: String)`
   - `func toggle(_ id: String)`
   - `func clear()`

2. **`OrientationManager`** (`OrientationManager.swift`, `@MainActor final class OrientationManager: ObservableObject`):
   - `static let shared = OrientationManager()`
   - `@Published private(set) var allowedOrientations: UIInterfaceOrientationMask = .portrait`
   - `func setLandscapeAllowed(_ allowed: Bool)` (sets `.allButUpsideDown` vs `.portrait`, calls `UIWindowScene.requestGeometryUpdate(.iOS(interfaceOrientations:))` when returning to `.portrait` on iOS 16+!)

3. **`CompressionService`** (`CompressionService.swift`):
   - `static func compress(item: MediaItem, preset: MediaCompressionPreset) async throws -> MediaCompressionResult`
   - Video: uses `AVAssetExportSession` with `determineCompatibility(ofExportPreset:with:outputFileType:)` (NO deprecated `exportPresets`!), exports to temp MP4, reads size, writes via `PHAssetCreationRequest` preserving `creationDate`, `location`, `isFavorite`, and custom editable album memberships! NEVER deletes original!
   - Photo: loads original resource bytes (preserving ImageIO properties), resizes/re-encodes JPEG (or HEIC) with `CGImageDestination` preserving EXIF/TIFF/GPS/Orientation, creates new `PHAsset` preserving `creationDate`, `location`, `isFavorite`, and custom editable album memberships! NEVER deletes original!

4. **`PrivacyShareService`** (`PrivacyShareService.swift`):
   - `static func strippedImageProperties(from source: [CFString: Any]) -> [CFString: Any]` (`nonisolated` pure helper, strips GPS, TIFF, Exif, IPTC, XMP, Makernote, keeps Orientation/DPI/ColorModel/PixelWidth/PixelHeight!)
   - `static func exportCleanShareItems(for asset: PHAsset) async -> [Any]` (writes cleaned temp JPEG or metadata-stripped MP4 copy to `temporaryDirectory/ShiguangPrivacyShare/`, auto-cleans files older than 600s, NEVER modifies original or adds duplicate to Photos!).

5. **`ScreenshotClassifierService`** (`ScreenshotClassifierService.swift`):
   - `nonisolated static func classify(recognizedText: String, hasBarcode: Bool) -> ScreenshotCategory` (pure testable!)
   - `static func scanScreenshots(items: [MediaItem], photoService: PhotoLibraryService, onProgress: @escaping @MainActor (Int, Int) -> Void) async -> [ScreenshotScanItem]` (strictly `allowNetwork: false`, caches OCR text + category + hasBarcode in `Library/Application Support/Shiguang/ocr_index.json` with `isExcludedFromBackup = true`!).

6. **`FootprintService`** (`FootprintService.swift`):
   - `nonisolated static func clusterLocations(points: [(id: String, lat: Double, lon: Double)], cellDegrees: Double = 0.25) -> [FootprintCluster]` (pure testable, validates `CLLocationCoordinate2DIsValid` & finite values!)
   - `static func fetchClusters(excludedAssetIDs: Set<String> = [], excludeFavorites: Bool = false) async -> [FootprintCluster]` (runs off `@MainActor`!)

7. **`PhotoLibraryService`** additions (backwards-compatible!):
   - `func requestShareItems(for asset: PHAsset, privacyStrip: Bool = false) async -> [Any]` (default `false` preserves existing callers; when `true`, delegates to `PrivacyShareService.exportCleanShareItems`!)
   - `func markAssetLocallyAvailable(_ id: String)` (clears stale `isInCloudOnly` cache entry!)
   - `func fetchAvailableDeviceModels(limit: Int = 400) async -> [String]` (quick background scan of unique camera models if desired — or safe local helper)
   - `nonisolated static func computeMonthlyProgress(monthBuckets: [MonthBucket], assetIDsByMonth: [String: [String]], seenIDs: Set<String>) -> [MonthlyProgress]`
   - `func fetchMonthlyProgress(isVideo: Bool, seenIDs: Set<String>) async -> [MonthlyProgress]` (runs off `@MainActor`!)
   - `func fetchCompressionCandidates(isVideo: Bool, excludedAssetIDs: Set<String> = [], limit: Int = 200) async -> [MediaItem]` (sorted largest-first off `@MainActor`!)
   - `func fetchOnThisDayHistoryAsync(referenceDate: Date = Date()) async -> [MediaItem]` (runs off `@MainActor`!)

8. **`FlightPackService.swift` warning cleanup**:
   - `private nonisolated static let manifestFilename = "manifest.json"`
   - Replace `AVAssetExportSession.exportPresets(compatibleWith:)` with `await AVAssetExportSession.determineCompatibility(ofExportPreset:with:outputFileType:)`
   - Wrap `AVAssetExportSession` inside `ExportSessionBox` (`@unchecked Sendable` with lock) so `exportAsynchronously` closure never warns!

---

## Views (`Shiguang/Features/Tools/**`)
- `MediaCompressorView: View` — `init()`
- `ScreenshotOrganizerView: View` — `init()`
- `FootprintMapView: View` — `init()`
- `BookmarksView: View` — `init()`
- `FeatureCenterView: View` — updated with all 6 new v2.2 flags & links
- `ScopeFilterSheet: View` — shows `MonthlyProgress` bar + `✓ 已整理` badge per month (reads `seenStore`)!
- `SimilarPhotosView: View` — adds explicit `"整组保留"` button per group!

All presenters of `PhotoDetailSheet` / `FeatureCenterView` / `BookmarksView` / `SameDayView` must also have `bookmarkStore` (inherited from `ShiguangApp` root AND forwarded explicitly on `.sheet`s!).
