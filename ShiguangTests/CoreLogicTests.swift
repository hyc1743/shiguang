import CoreLocation
import Foundation
import ImageIO
import XCTest
@testable import Shiguang

final class CoreLogicTests: XCTestCase {
    private var testSuiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        testSuiteName = "io.github.hyc1743.shiguang.tests.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: testSuiteName)
    }

    override func tearDown() {
        if let suiteName = testSuiteName {
            testDefaults?.removePersistentDomain(forName: suiteName)
        }
        testDefaults = nil
        testSuiteName = nil
        super.tearDown()
    }

    // MARK: - Formatters

    func testFormatBytes() {
        XCTAssertEqual(Formatters.formatBytes(0), "0 MB")
        XCTAssertEqual(Formatters.formatBytes(-1024), "0 MB")
        XCTAssertEqual(Formatters.formatBytes(512), "512 B")
        XCTAssertEqual(Formatters.formatBytes(45_000), "45 KB")
        XCTAssertEqual(Formatters.formatBytes(999_800), "1.0 MB")
        XCTAssertEqual(Formatters.formatBytes(1_300_000), "1.3 MB")
        XCTAssertEqual(Formatters.formatBytes(999_800_000), "1.00 GB")
        XCTAssertEqual(Formatters.formatBytes(17_840_000_000), "17.84 GB")
    }

    func testFormatRelativeDate() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        XCTAssertEqual(Formatters.formatRelativeDate(nil, now: now), "未知时间")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(30), now: now), "刚刚")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-10), now: now), "刚刚")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-5 * 60), now: now), "5 分钟前")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-3 * 3_600), now: now), "3 小时前")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-86_400), now: now), "昨天")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-22 * 86_400), now: now), "22 天前")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-120 * 86_400), now: now), "4 个月前")
        XCTAssertEqual(Formatters.formatRelativeDate(now.addingTimeInterval(-5 * 365 * 86_400), now: now), "5 年前")
    }

    func testFormatFullDateAndDayHeader() {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = .current
        components.year = 2020
        components.month = 11
        components.day = 2
        components.hour = 15
        components.minute = 23

        guard let date = components.date else {
            XCTFail("Failed to construct test date")
            return
        }

        let full = Formatters.formatFullDate(date)
        XCTAssertEqual(full, "2020年11月2日 星期一 15:23")

        let header = Formatters.formatDayHeader(date)
        XCTAssertEqual(header, "2020年11月2日 星期一")
        XCTAssertEqual(Formatters.formatFullDate(nil), "未知日期")
    }

    func testFormatDuration() {
        XCTAssertEqual(Formatters.formatDuration(0), "0:00")
        XCTAssertEqual(Formatters.formatDuration(-5), "0:00")
        XCTAssertEqual(Formatters.formatDuration(42.9), "0:42")
        XCTAssertEqual(Formatters.formatDuration(12 * 60 + 5), "12:05")
        XCTAssertEqual(Formatters.formatDuration(3_661), "1:01:01")
    }

    func testFormatCameraMetrics() {
        XCTAssertEqual(Formatters.formatShutterSpeed(1.0 / 714.0), "1/714 s")
        XCTAssertEqual(Formatters.formatShutterSpeed(0.001), "1/1000 s")
        XCTAssertEqual(Formatters.formatShutterSpeed(2.0), "2.0 s")
        XCTAssertEqual(Formatters.formatShutterSpeed(0), "--")

        XCTAssertEqual(Formatters.formatAperture(1.8), "f1.8")
        XCTAssertEqual(Formatters.formatAperture(2.8), "f2.8")
        XCTAssertEqual(Formatters.formatAperture(4.0), "f4")
        XCTAssertEqual(Formatters.formatAperture(0), "--")

        XCTAssertEqual(Formatters.formatFocalLength(28.0), "28 mm")
        XCTAssertEqual(Formatters.formatFocalLength(24.4), "24 mm")
        XCTAssertEqual(Formatters.formatFocalLength(-1), "--")

        XCTAssertEqual(Formatters.formatISO(20), "ISO 20")
        XCTAssertEqual(Formatters.formatISO(3200), "ISO 3200")
        XCTAssertEqual(Formatters.formatISO(-10), "ISO 0")
    }

    // MARK: - Models & Stats

    func testMediaCategoryMappings() {
        XCTAssertEqual(MediaCategory.photoMenuCategories, [.photos, .screenshots, .selfies, .livePhotos, .animated])
        XCTAssertFalse(MediaCategory.photos.isVideo)
        XCTAssertTrue(MediaCategory.videos.isVideo)
        XCTAssertEqual(MediaCategory.photos.statBucket, .photo)
        XCTAssertEqual(MediaCategory.selfies.statBucket, .photo)
        XCTAssertEqual(MediaCategory.livePhotos.statBucket, .photo)
        XCTAssertEqual(MediaCategory.animated.statBucket, .photo)
        XCTAssertEqual(MediaCategory.screenshots.statBucket, .screenshot)
        XCTAssertEqual(MediaCategory.videos.statBucket, .video)
    }

    func testCleanupStatsAndFractions() throws {
        var stats = CleanupStats()
        XCTAssertEqual(stats.totalFreedBytes, 0)
        XCTAssertEqual(stats.totalDeletedCount, 0)
        XCTAssertEqual(stats.totalViewedCount, 0)
        XCTAssertEqual(stats.fraction(of: .photo), 0)
        XCTAssertEqual(stats.fraction(of: .screenshot), 0)
        XCTAssertEqual(stats.fraction(of: .video), 0)

        stats[.photo] = CategoryStats(viewedCount: 10, deletedCount: 2, freedBytes: 100)
        stats[.screenshot] = CategoryStats(viewedCount: 5, deletedCount: 1, freedBytes: 100)
        stats[.video] = CategoryStats(viewedCount: 3, deletedCount: 1, freedBytes: 200)

        XCTAssertEqual(stats.totalViewedCount, 18)
        XCTAssertEqual(stats.totalDeletedCount, 4)
        XCTAssertEqual(stats.totalFreedBytes, 400)
        XCTAssertEqual(stats.fraction(of: .photo), 0.25, accuracy: 0.0001)
        XCTAssertEqual(stats.fraction(of: .screenshot), 0.25, accuracy: 0.0001)
        XCTAssertEqual(stats.fraction(of: .video), 0.50, accuracy: 0.0001)

        let data = try JSONEncoder().encode(stats)
        let decoded = try JSONDecoder().decode(CleanupStats.self, from: data)
        XCTAssertEqual(decoded, stats)
    }

    func testPhotoMetadataEquatableIncludesCoordinate() {
        let base = PhotoMetadata(
            localIdentifier: "id-1",
            creationDate: nil,
            relativeDateText: "未知时间",
            fullDateText: "未知日期",
            deviceModel: "Apple iPhone 15 Pro",
            aperture: "f1.8",
            shutterSpeed: "1/714 s",
            iso: "ISO 20",
            focalLength: "28 mm",
            fileName: "IMG_0001.HEIC",
            resolutionText: "4032 × 3024",
            fileSizeBytes: 2_400_000,
            fileSizeText: "2.4 MB",
            duration: nil,
            coordinate: CLLocationCoordinate2D(latitude: 25.5, longitude: 119.7),
            altitudeMeters: 12.0,
            isVideo: false
        )

        let same = PhotoMetadata(
            localIdentifier: "id-1",
            creationDate: nil,
            relativeDateText: "未知时间",
            fullDateText: "未知日期",
            deviceModel: "Apple iPhone 15 Pro",
            aperture: "f1.8",
            shutterSpeed: "1/714 s",
            iso: "ISO 20",
            focalLength: "28 mm",
            fileName: "IMG_0001.HEIC",
            resolutionText: "4032 × 3024",
            fileSizeBytes: 2_400_000,
            fileSizeText: "2.4 MB",
            duration: nil,
            coordinate: CLLocationCoordinate2D(latitude: 25.5, longitude: 119.7),
            altitudeMeters: 12.0,
            isVideo: false
        )

        let differentCoord = PhotoMetadata(
            localIdentifier: "id-1",
            creationDate: nil,
            relativeDateText: "未知时间",
            fullDateText: "未知日期",
            deviceModel: "Apple iPhone 15 Pro",
            aperture: "f1.8",
            shutterSpeed: "1/714 s",
            iso: "ISO 20",
            focalLength: "28 mm",
            fileName: "IMG_0001.HEIC",
            resolutionText: "4032 × 3024",
            fileSizeBytes: 2_400_000,
            fileSizeText: "2.4 MB",
            duration: nil,
            coordinate: CLLocationCoordinate2D(latitude: 26.0, longitude: 119.7),
            altitudeMeters: 12.0,
            isVideo: false
        )

        let nilCoord = PhotoMetadata(
            localIdentifier: "id-1",
            creationDate: nil,
            relativeDateText: "未知时间",
            fullDateText: "未知日期",
            deviceModel: "Apple iPhone 15 Pro",
            aperture: "f1.8",
            shutterSpeed: "1/714 s",
            iso: "ISO 20",
            focalLength: "28 mm",
            fileName: "IMG_0001.HEIC",
            resolutionText: "4032 × 3024",
            fileSizeBytes: 2_400_000,
            fileSizeText: "2.4 MB",
            duration: nil,
            coordinate: nil,
            altitudeMeters: 12.0,
            isVideo: false
        )

        XCTAssertEqual(base, same)
        XCTAssertNotEqual(base, differentCoord)
        XCTAssertNotEqual(base, nilCoord)
    }

    // MARK: - PhotoLibraryService Pure Helpers

    func testSelectRandomSamplePrioritizesUnseenAndDeduplicates() {
        let items = ["a", "b", "c", "d", "e", "b", "c"]
        let seen: Set<String> = ["a", "b"]

        let unseenOnly = PhotoLibraryService.selectRandomSample(
            from: items,
            id: { $0 },
            size: 3,
            seenIDs: seen,
            prioritizeUnseen: true
        )
        XCTAssertEqual(Set(unseenOnly), Set(["c", "d", "e"]))
        XCTAssertEqual(unseenOnly.count, 3)

        let toppedUp = PhotoLibraryService.selectRandomSample(
            from: items,
            id: { $0 },
            size: 4,
            seenIDs: seen,
            prioritizeUnseen: true
        )
        XCTAssertEqual(toppedUp.count, 4)
        XCTAssertEqual(Set(toppedUp.prefix(3)), Set(["c", "d", "e"]))
        XCTAssertTrue(seen.contains(toppedUp[3]))

        let oversampled = PhotoLibraryService.selectRandomSample(
            from: items,
            id: { $0 },
            size: 20,
            seenIDs: seen,
            prioritizeUnseen: true
        )
        XCTAssertEqual(oversampled.count, 5)
        XCTAssertEqual(Set(oversampled), Set(["a", "b", "c", "d", "e"]))

        XCTAssertTrue(
            PhotoLibraryService.selectRandomSample(
                from: [],
                id: { $0 },
                size: 5,
                seenIDs: [],
                prioritizeUnseen: true
            ).isEmpty
        )
        XCTAssertTrue(
            PhotoLibraryService.selectRandomSample(
                from: items,
                id: { $0 },
                size: 0,
                seenIDs: [],
                prioritizeUnseen: false
            ).isEmpty
        )

        let nonPrioritized = PhotoLibraryService.selectRandomSample(
            from: items,
            id: { $0 },
            size: 3,
            seenIDs: seen,
            prioritizeUnseen: false
        )
        XCTAssertEqual(nonPrioritized.count, 3)
        XCTAssertEqual(Set(nonPrioritized).count, 3)
        XCTAssertTrue(Set(nonPrioritized).isSubset(of: Set(items)))
    }

    func testDayIntervalBounds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        var comps = DateComponents(year: 2024, month: 12, day: 31, hour: 23, minute: 59, second: 59)
        comps.calendar = calendar
        let yearEnd = comps.date!

        let interval = PhotoLibraryService.dayInterval(for: yearEnd, calendar: calendar)
        XCTAssertEqual(
            interval.start,
            DateComponents(calendar: calendar, year: 2024, month: 12, day: 31, hour: 0, minute: 0, second: 0).date!
        )
        XCTAssertEqual(
            interval.end,
            DateComponents(calendar: calendar, year: 2025, month: 1, day: 1, hour: 0, minute: 0, second: 0).date!
        )

        let midnight = interval.start
        let midnightInterval = PhotoLibraryService.dayInterval(for: midnight, calendar: calendar)
        XCTAssertEqual(midnightInterval.start, midnight)
        XCTAssertEqual(midnightInterval.end, interval.end)
    }

    // MARK: - Stores

    @MainActor
    func testPendingTrashStoreLifecycleAndPersistence() {
        let store = PendingTrashStore(defaults: testDefaults)
        store.enqueue(id: "p1", statBucket: .photo, estimatedBytes: 1_000_000)
        store.enqueue(id: "v1", statBucket: .video, estimatedBytes: 0)
        // Duplicate should not reorder or duplicate.
        store.enqueue(id: "p1", statBucket: .photo, estimatedBytes: 9_999_999)
        // Duplicate with previously zero bytes updates estimatedBytes in place.
        store.enqueue(id: "v1", statBucket: .video, estimatedBytes: 5_000_000)

        XCTAssertEqual(store.count, 2)
        XCTAssertEqual(store.entries.map(\.id), ["p1", "v1"])
        XCTAssertEqual(store.totalEstimatedBytes, 6_000_000)
        XCTAssertTrue(store.contains("p1"))
        XCTAssertEqual(store.idSet, Set(["p1", "v1"]))

        store.updateEstimatedBytes(for: "p1", bytes: 2_500_000)
        XCTAssertEqual(store.totalEstimatedBytes, 7_500_000)

        let reloaded = PendingTrashStore(defaults: testDefaults)
        XCTAssertEqual(reloaded.entries.map(\.id), ["p1", "v1"])
        XCTAssertEqual(reloaded.totalEstimatedBytes, 7_500_000)

        reloaded.remove(id: "p1")
        XCTAssertEqual(reloaded.entries.map(\.id), ["v1"])

        reloaded.enqueue(id: "s1", statBucket: .screenshot, estimatedBytes: 500_000)
        reloaded.enqueue(id: "p2", statBucket: .photo, estimatedBytes: 300_000)
        reloaded.removeAll(ids: ["v1", "p2"])
        XCTAssertEqual(reloaded.entries.map(\.id), ["s1"])

        reloaded.clear()
        XCTAssertEqual(reloaded.count, 0)
        XCTAssertEqual(reloaded.totalEstimatedBytes, 0)

        let reloadedAfterClear = PendingTrashStore(defaults: testDefaults)
        XCTAssertTrue(reloadedAfterClear.entries.isEmpty)
    }

    @MainActor
    func testSettingsStatsAndSeenStoresPersistence() {
        let settings = SettingsStore(defaults: testDefaults)
        XCTAssertEqual(settings.photoBatchSize, 30)
        XCTAssertEqual(settings.videoBatchSize, 15)
        XCTAssertTrue(settings.hapticsEnabled)
        XCTAssertFalse(settings.videoStartsMuted)
        XCTAssertTrue(settings.prioritizeUnseen)
        XCTAssertTrue(settings.showGestureHints)

        settings.photoBatchSize = 50
        settings.videoBatchSize = 20
        settings.hapticsEnabled = false
        settings.videoStartsMuted = true
        settings.prioritizeUnseen = false
        settings.showGestureHints = false

        let reloadedSettings = SettingsStore(defaults: testDefaults)
        XCTAssertEqual(reloadedSettings.photoBatchSize, 50)
        XCTAssertEqual(reloadedSettings.videoBatchSize, 20)
        XCTAssertFalse(reloadedSettings.hapticsEnabled)
        XCTAssertTrue(reloadedSettings.videoStartsMuted)
        XCTAssertFalse(reloadedSettings.prioritizeUnseen)
        XCTAssertFalse(reloadedSettings.showGestureHints)

        reloadedSettings.resetDefaults()
        XCTAssertEqual(reloadedSettings.photoBatchSize, 30)
        XCTAssertTrue(reloadedSettings.hapticsEnabled)

        let statsStore = StatsStore(defaults: testDefaults)
        statsStore.recordViewed(bucket: .photo, count: 4)
        statsStore.recordDeleted(bucket: .screenshot, bytes: 1_200_000, count: 2)
        statsStore.recordBatchDeleted(entries: [
            PendingTrashEntry(id: "a", statBucket: .photo, estimatedBytes: 2_000_000, addedAt: Date()),
            PendingTrashEntry(id: "b", statBucket: .video, estimatedBytes: 8_000_000, addedAt: Date())
        ])

        let reloadedStats = StatsStore(defaults: testDefaults)
        XCTAssertEqual(reloadedStats.stats.photo.viewedCount, 4)
        XCTAssertEqual(reloadedStats.stats.photo.deletedCount, 1)
        XCTAssertEqual(reloadedStats.stats.photo.freedBytes, 2_000_000)
        XCTAssertEqual(reloadedStats.stats.screenshot.deletedCount, 2)
        XCTAssertEqual(reloadedStats.stats.screenshot.freedBytes, 1_200_000)
        XCTAssertEqual(reloadedStats.stats.video.deletedCount, 1)
        XCTAssertEqual(reloadedStats.stats.video.freedBytes, 8_000_000)
        XCTAssertEqual(reloadedStats.stats.totalFreedBytes, 11_200_000)

        reloadedStats.reset()
        XCTAssertEqual(reloadedStats.stats, CleanupStats())

        let seenStore = SeenHistoryStore(defaults: testDefaults)
        seenStore.markSeen("x1")
        seenStore.markSeen(["x1", "x2", "x3", ""])
        XCTAssertEqual(seenStore.count, 3)

        let reloadedSeen = SeenHistoryStore(defaults: testDefaults)
        XCTAssertEqual(reloadedSeen.seenIDs, Set(["x1", "x2", "x3"]))

        reloadedSeen.reset()
        XCTAssertEqual(reloadedSeen.count, 0)
    }

    func testBackCardIndicesEndOfBatchSafety() {
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 0, count: 0), [])
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 0, count: 1), [])
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 0, count: 15), [2, 1])
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 13, count: 15), [14])
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 14, count: 15), [])
        // Regression test: completing a 15-photo batch sets currentIndex == count (15).
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 15, count: 15), [])
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: 20, count: 15), [])
        XCTAssertEqual(CardStackView.backCardIndices(currentIndex: -2, count: 5), [0])
    }

    // MARK: - Extreme Input & Persistence Regressions

    func testFormattersExtremeValuesDoNotTrap() {
        XCTAssertEqual(Formatters.formatShutterSpeed(1e-300), "< 1/1000000 s")
        XCTAssertEqual(Formatters.formatShutterSpeed(0), "--")
        XCTAssertEqual(Formatters.formatShutterSpeed(.nan), "--")
        XCTAssertEqual(Formatters.formatShutterSpeed(.infinity), "--")

        let hugeDuration = Formatters.formatDuration(1e20)
        XCTAssertFalse(hugeDuration.isEmpty)
        XCTAssertEqual(Formatters.formatDuration(.infinity), "0:00")
        XCTAssertEqual(Formatters.formatDuration(.nan), "0:00")

        let now = Date(timeIntervalSince1970: 1_750_000_000)
        XCTAssertEqual(Formatters.formatRelativeDate(Date.distantFuture, now: now), "刚刚")
        XCTAssertFalse(Formatters.formatRelativeDate(Date.distantPast, now: now).isEmpty)
        XCTAssertEqual(
            Formatters.formatRelativeDate(Date(timeIntervalSince1970: -1e30), now: now),
            "很久以前"
        )
    }

    func testCleanupStatsSaturatingTotalsAndFiniteFractions() {
        var huge = CleanupStats()
        huge.photo = CategoryStats(viewedCount: Int.max, deletedCount: Int.max, freedBytes: Int64.max)
        huge.screenshot = CategoryStats(viewedCount: 5, deletedCount: 5, freedBytes: 1_000)
        huge.video = CategoryStats(viewedCount: -10, deletedCount: -3, freedBytes: -500)

        XCTAssertEqual(huge.totalFreedBytes, Int64.max)
        XCTAssertEqual(huge.totalDeletedCount, Int.max)
        XCTAssertEqual(huge.totalViewedCount, Int.max)

        for bucket in StatBucket.allCases {
            let f = huge.fraction(of: bucket)
            XCTAssertTrue(f.isFinite)
            XCTAssertGreaterThanOrEqual(f, 0.0)
            XCTAssertLessThanOrEqual(f, 1.0)
        }
        XCTAssertEqual(huge.fraction(of: .video), 0.0)
    }

    @MainActor
    func testSeenHistoryStoreFlushPendingPersistence() {
        let store = SeenHistoryStore(defaults: testDefaults)
        store.markSeen("id-1")
        store.markSeen(["id-2", "id-3"])
        store.flushPendingPersistence()

        let reloaded = SeenHistoryStore(defaults: testDefaults)
        XCTAssertEqual(reloaded.seenIDs, Set(["id-1", "id-2", "id-3"]))
    }

    // MARK: - v2.0.0 Tests

    func testFeatureFlagsBackwardCompatibleDecoding() throws {
        let emptyData = Data("{}".utf8)
        let decodedEmpty = try JSONDecoder().decode(FeatureFlags.self, from: emptyData)
        XCTAssertEqual(decodedEmpty, FeatureFlags())
        XCTAssertEqual(decodedEmpty.enabledToolsCount, 9)
        XCTAssertTrue(decodedEmpty.mediaCompressionEnabled)
        XCTAssertFalse(decodedEmpty.privacyShareEnabled)
        XCTAssertTrue(decodedEmpty.screenshotSmartScanEnabled)
        XCTAssertTrue(decodedEmpty.footprintMapEnabled)
        XCTAssertTrue(decodedEmpty.bookmarkEnabled)
        XCTAssertTrue(decodedEmpty.landscapeViewerEnabled)

        let partialData = Data(#"{"dataSaverMode": true, "blurDetectionEnabled": false, "liveToStillEnabled": false}"#.utf8)
        let decodedPartial = try JSONDecoder().decode(FeatureFlags.self, from: partialData)
        XCTAssertTrue(decodedPartial.dataSaverMode)
        XCTAssertFalse(decodedPartial.blurDetectionEnabled)
        XCTAssertFalse(decodedPartial.liveToStillEnabled)
        XCTAssertTrue(decodedPartial.similarCleanupEnabled)
        XCTAssertTrue(decodedPartial.quickAlbumArchiveEnabled)
        XCTAssertTrue(decodedPartial.resumeProgressEnabled)
        XCTAssertFalse(decodedPartial.excludeFavorites)
        XCTAssertEqual(decodedPartial.enabledToolsCount, 7)
    }

    func testBatchSizeOptionIncludesLargeBatches() {
        let values = BatchSizeOption.allCases.map(\.rawValue)
        XCTAssertTrue(values.contains(200))
        XCTAssertTrue(values.contains(500))
        XCTAssertEqual(values, [15, 20, 30, 50, 100, 200, 500])
    }

    func testReviewScopeCodableAndDisplay() throws {
        let scopes: [ReviewScope] = [
            .all,
            .month(year: 2026, month: 12),
            .album(id: "ALBUM-1", title: "旅行")
        ]

        XCTAssertTrue(scopes[0].isAll)
        XCTAssertEqual(scopes[0].displayName, "全部随机")
        XCTAssertFalse(scopes[1].isAll)
        XCTAssertEqual(scopes[1].displayName, "2026年12月")
        XCTAssertFalse(scopes[2].isAll)
        XCTAssertEqual(scopes[2].displayName, "旅行")

        let data = try JSONEncoder().encode(scopes)
        let decoded = try JSONDecoder().decode([ReviewScope].self, from: data)
        XCTAssertEqual(decoded, scopes)
    }

    func testIsLikelyScreenRecording() {
        XCTAssertTrue(
            PhotoLibraryService.isLikelyScreenRecording(
                filename: "RPReplay_Final1700000000.MP4",
                pixelWidth: 886,
                pixelHeight: 1920,
                hasLensMetadata: false
            )
        )
        XCTAssertTrue(
            PhotoLibraryService.isLikelyScreenRecording(
                filename: "ScreenRecording_12-24-2026.MP4",
                pixelWidth: 1170,
                pixelHeight: 2532,
                hasLensMetadata: true
            )
        )
        XCTAssertTrue(
            PhotoLibraryService.isLikelyScreenRecording(
                filename: "屏幕录制 2026.mov",
                pixelWidth: 1080,
                pixelHeight: 1920,
                hasLensMetadata: false
            )
        )
        // Tall modern iPhone aspect ratio without lens metadata
        XCTAssertTrue(
            PhotoLibraryService.isLikelyScreenRecording(
                filename: "CLIP_001.MP4",
                pixelWidth: 1170,
                pixelHeight: 2532,
                hasLensMetadata: false
            )
        )
        // Normal camera video
        XCTAssertFalse(
            PhotoLibraryService.isLikelyScreenRecording(
                filename: "IMG_1234.MOV",
                pixelWidth: 1920,
                pixelHeight: 1080,
                hasLensMetadata: true
            )
        )
        XCTAssertFalse(
            PhotoLibraryService.isLikelyScreenRecording(
                filename: "IMG_5678.MOV",
                pixelWidth: 1920,
                pixelHeight: 1080,
                hasLensMetadata: false
            )
        )
    }

    func testAnalysisServiceSharpnessLuminanceAndQuality() {
        let width = 12
        let height = 12
        let flat = [UInt8](repeating: 128, count: width * height)
        var checkerboard = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                checkerboard[y * width + x] = ((x + y) % 2 == 0) ? 0 : 255
            }
        }

        let flatSharpness = AnalysisService.computeLaplacianVariance(grayscale: flat, width: width, height: height)
        let checkSharpness = AnalysisService.computeLaplacianVariance(grayscale: checkerboard, width: width, height: height)
        XCTAssertEqual(flatSharpness, 0, accuracy: 0.0001)
        XCTAssertGreaterThan(checkSharpness, 1000)

        let black = [UInt8](repeating: 0, count: width * height)
        let white = [UInt8](repeating: 255, count: width * height)
        XCTAssertEqual(AnalysisService.computeMeanLuminance(grayscale: black, width: width, height: height), 0.0, accuracy: 0.0001)
        XCTAssertEqual(AnalysisService.computeMeanLuminance(grayscale: flat, width: width, height: height), 128.0 / 255.0, accuracy: 0.001)
        XCTAssertEqual(AnalysisService.computeMeanLuminance(grayscale: white, width: width, height: height), 1.0, accuracy: 0.0001)

        XCTAssertEqual(AnalysisService.classifyQuality(sharpness: 200, luminance: 0.05, sensitivity: .strict), .dark)
        XCTAssertEqual(AnalysisService.classifyQuality(sharpness: 200, luminance: 0.96, sensitivity: .strict), .bright)
        XCTAssertEqual(AnalysisService.classifyQuality(sharpness: 50, luminance: 0.5, sensitivity: .strict), nil)
        XCTAssertEqual(AnalysisService.classifyQuality(sharpness: 50, luminance: 0.5, sensitivity: .balanced), .blurry)
        XCTAssertEqual(AnalysisService.classifyQuality(sharpness: 120, luminance: 0.5, sensitivity: .loose), .blurry)
        XCTAssertNil(AnalysisService.classifyQuality(sharpness: 300, luminance: 0.5, sensitivity: .loose))
    }

    func testAnalysisServiceClusterByDistance() {
        let ids = ["a", "b", "c", "d", "e"]
        // a-b close (0.2), b-c close (0.3) -> transitive cluster [0, 1, 2]
        // d-e far (0.9) -> unclustered
        let pairs: [String: Float] = [
            "0-1": 0.2,
            "1-2": 0.3,
            "3-4": 0.9
        ]
        let clusters = AnalysisService.clusterByDistance(
            ids: ids,
            distances: { i, j in pairs["\(i)-\(j)"] },
            maxDistance: 0.5
        )
        XCTAssertEqual(clusters, [[0, 1, 2]])

        XCTAssertTrue(
            AnalysisService.clusterByDistance(
                ids: ["only"],
                distances: { _, _ in 0.1 },
                maxDistance: 0.5
            ).isEmpty
        )
        XCTAssertTrue(
            AnalysisService.clusterByDistance(
                ids: ids,
                distances: { i, j in pairs["\(i)-\(j)"] },
                maxDistance: .nan
            ).isEmpty
        )
    }

    @MainActor
    func testResumeSessionStoreAndSettingsV2Persistence() {
        let resume = ResumeSessionStore(defaults: testDefaults)
        XCTAssertNil(resume.loadPhotoSession())
        XCTAssertNil(resume.loadVideoSession())

        let photoSession = PersistedDeckSession(
            categoryRaw: MediaCategory.photos.rawValue,
            scope: .month(year: 2025, month: 8),
            sortModeRaw: PhotoSortMode.largest.rawValue,
            videoFilterRaw: nil,
            assetIDs: ["p1", "p2", "p3"],
            currentIndex: 1,
            savedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )
        let videoSession = PersistedDeckSession(
            categoryRaw: MediaCategory.videos.rawValue,
            scope: .album(id: "alb-1", title: "出行"),
            sortModeRaw: VideoSortMode.longest.rawValue,
            videoFilterRaw: VideoFilterMode.longVideo.rawValue,
            assetIDs: ["v1", "v2"],
            currentIndex: 0,
            savedAt: Date(timeIntervalSince1970: 1_750_000_100)
        )

        resume.savePhotoSession(photoSession)
        resume.saveVideoSession(videoSession)
        resume.flushPendingPersistence()

        let reloadedResume = ResumeSessionStore(defaults: testDefaults)
        XCTAssertEqual(reloadedResume.loadPhotoSession(), photoSession)
        XCTAssertEqual(reloadedResume.loadVideoSession(), videoSession)

        reloadedResume.clearPhotoSession()
        let reloadedAfterClear = ResumeSessionStore(defaults: testDefaults)
        XCTAssertNil(reloadedAfterClear.loadPhotoSession())
        XCTAssertEqual(reloadedAfterClear.loadVideoSession(), videoSession)

        let settings = SettingsStore(defaults: testDefaults)
        settings.excludedAlbumIDs = Set(["ex-1", "ex-2"])
        settings.markAlbumUsed("a1")
        settings.markAlbumUsed("a2")
        settings.markAlbumUsed("a3")
        settings.markAlbumUsed("a2")
        settings.markAlbumUsed("a4")
        XCTAssertEqual(settings.recentAlbumIDs, ["a4", "a2", "a3"])

        settings.reminderHour = 25
        settings.reminderMinute = -3
        XCTAssertEqual(settings.reminderHour, 23)
        XCTAssertEqual(settings.reminderMinute, 0)

        settings.featureFlags.dataSaverMode = true
        settings.photoReviewScope = .month(year: 2024, month: 5)
        settings.photoSortMode = .oldest
        settings.videoFilterMode = .screenRecording
        settings.videoSortMode = .largest

        let reloadedSettings = SettingsStore(defaults: testDefaults)
        XCTAssertEqual(reloadedSettings.excludedAlbumIDs, Set(["ex-1", "ex-2"]))
        XCTAssertEqual(reloadedSettings.recentAlbumIDs, ["a4", "a2", "a3"])
        XCTAssertTrue(reloadedSettings.featureFlags.dataSaverMode)
        XCTAssertEqual(reloadedSettings.photoReviewScope, .month(year: 2024, month: 5))
        XCTAssertEqual(reloadedSettings.photoSortMode, .oldest)
        XCTAssertEqual(reloadedSettings.videoFilterMode, .screenRecording)
        XCTAssertEqual(reloadedSettings.videoSortMode, .largest)

        reloadedSettings.resetDefaults()
        XCTAssertEqual(reloadedSettings.featureFlags, FeatureFlags())
        XCTAssertEqual(reloadedSettings.photoReviewScope, .all)
        XCTAssertEqual(reloadedSettings.photoSortMode, .random)
        XCTAssertEqual(reloadedSettings.videoFilterMode, .all)
        XCTAssertEqual(reloadedSettings.videoSortMode, .random)
        // excludedAlbumIDs stays intact across resetDefaults per contract
        XCTAssertEqual(reloadedSettings.excludedAlbumIDs, Set(["ex-1", "ex-2"]))
    }

    // MARK: - v2.1.0 Flight Mode Tests

    func testFeatureFlagsFlightModeBackwardCompatibility() throws {
        let legacyJSON = Data(#"{"dataSaverMode": true}"#.utf8)
        let legacyFlags = try JSONDecoder().decode(FeatureFlags.self, from: legacyJSON)
        XCTAssertTrue(legacyFlags.flightModeEnabled)
        XCTAssertTrue(legacyFlags.dataSaverMode)
        XCTAssertEqual(legacyFlags.enabledToolsCount, 9)

        let disabledJSON = Data(#"{"flightModeEnabled": false}"#.utf8)
        let disabledFlags = try JSONDecoder().decode(FeatureFlags.self, from: disabledJSON)
        XCTAssertFalse(disabledFlags.flightModeEnabled)
    }

    func testFlightPackConfigManifestAndEntryCodable() throws {
        let config = FlightPackConfig(
            scope: .month(year: 2026, month: 8),
            prioritizeUnseen: false,
            photoCount: 300,
            photoQuality: .hd,
            includeVideos: true,
            videoCount: 20,
            videoQuality: .originalUnder100MB,
            includeLiveVideos: true,
            storageBudget: .gb2
        )

        let photoEntry = FlightPackEntry(
            id: "p1",
            categoryRaw: MediaCategory.photos.rawValue,
            isVideo: false,
            isLivePhoto: true,
            creationDate: Date(timeIntervalSince1970: 1_750_000_000),
            pixelWidth: 4032,
            pixelHeight: 3024,
            duration: 0,
            isFavorite: true,
            originalBytes: 3_200_000,
            cachedBytes: 650_000,
            photoFileName: "img_p1.jpg",
            videoFileName: nil,
            liveVideoFileName: "live_p1.mov",
            metadata: FlightPackMetadataDTO(
                localIdentifier: "p1",
                creationDate: Date(timeIntervalSince1970: 1_750_000_000),
                relativeDateText: "1 天前",
                fullDateText: "2026年12月23日 星期三 10:00",
                deviceModel: "Apple iPhone 16 Pro",
                aperture: "f1.8",
                shutterSpeed: "1/500 s",
                iso: "ISO 50",
                focalLength: "24 mm",
                fileName: "IMG_1001.HEIC",
                resolutionText: "4032 × 3024",
                fileSizeBytes: 3_200_000,
                fileSizeText: "3.2 MB",
                duration: nil,
                latitude: 31.2304,
                longitude: 121.4737,
                altitudeMeters: 15.5,
                isVideo: false
            ),
            resolvedLocation: FlightPackLocationDTO(
                from: ResolvedLocation(shortText: "上海市黄浦区", landmarkText: "外滩", regionText: "上海市黄浦区")
            ),
            dominantColors: [FlightPackRGB(red: 0.1, green: 0.2, blue: 0.3)],
            cachedAt: Date(timeIntervalSince1970: 1_750_000_050)
        )

        let videoEntry = FlightPackEntry(
            id: "v1",
            categoryRaw: MediaCategory.videos.rawValue,
            isVideo: true,
            isLivePhoto: false,
            creationDate: Date(timeIntervalSince1970: 1_750_000_010),
            pixelWidth: 1080,
            pixelHeight: 1920,
            duration: 45,
            isFavorite: false,
            originalBytes: 42_000_000,
            cachedBytes: 18_500_000,
            photoFileName: "img_v1.jpg",
            videoFileName: "vid_v1.mp4",
            liveVideoFileName: nil,
            metadata: nil,
            resolvedLocation: nil,
            dominantColors: nil,
            cachedAt: Date(timeIntervalSince1970: 1_750_000_060)
        )

        let manifest = FlightPackManifest(
            config: config,
            entries: [photoEntry, videoEntry],
            plannedPhotoIDs: ["p1", "p2"],
            plannedVideoIDs: ["v1"],
            isComplete: false,
            updatedAt: Date(timeIntervalSince1970: 1_750_000_070)
        )

        let data = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(FlightPackManifest.self, from: data)
        XCTAssertEqual(decoded, manifest)
        XCTAssertEqual(decoded.photoEntries.map(\.id), ["p1"])
        XCTAssertEqual(decoded.videoEntries.map(\.id), ["v1"])
        XCTAssertEqual(decoded.totalCachedBytes, 19_150_000)

        let backConfig = try JSONDecoder().decode(FlightPackConfig.self, from: Data("{}".utf8))
        XCTAssertEqual(backConfig, FlightPackConfig())
    }

    func testFlightPackMetadataDTOSanitizesInvalidCoordinateAndAltitude() {
        let invalidMeta = PhotoMetadata(
            localIdentifier: "bad-gps",
            creationDate: nil,
            relativeDateText: "未知时间",
            fullDateText: "未知日期",
            deviceModel: nil,
            aperture: nil,
            shutterSpeed: nil,
            iso: nil,
            focalLength: nil,
            fileName: nil,
            resolutionText: "100 × 100",
            fileSizeBytes: 500,
            fileSizeText: "500 B",
            duration: .infinity,
            coordinate: CLLocationCoordinate2D(latitude: 120.0, longitude: -200.0),
            altitudeMeters: .nan,
            isVideo: false
        )

        let dto = FlightPackMetadataDTO(from: invalidMeta)
        XCTAssertNil(dto.latitude)
        XCTAssertNil(dto.longitude)
        XCTAssertNil(dto.altitudeMeters)
        XCTAssertNil(dto.duration)

        let roundTripped = dto.toPhotoMetadata()
        XCTAssertNil(roundTripped.coordinate)
        XCTAssertNil(roundTripped.altitudeMeters)
        XCTAssertNil(roundTripped.duration)

        let badAltDTO = FlightPackMetadataDTO(
            localIdentifier: "bad-alt",
            creationDate: nil,
            relativeDateText: "未知时间",
            fullDateText: "未知日期",
            deviceModel: nil,
            aperture: nil,
            shutterSpeed: nil,
            iso: nil,
            focalLength: nil,
            fileName: nil,
            resolutionText: "100 × 100",
            fileSizeBytes: 500,
            fileSizeText: "500 B",
            duration: nil,
            latitude: 31.2,
            longitude: 121.4,
            altitudeMeters: .infinity,
            isVideo: false
        )
        XCTAssertNotNil(badAltDTO.toPhotoMetadata().coordinate)
        XCTAssertNil(badAltDTO.toPhotoMetadata().altitudeMeters)
    }

    func testFlightPackServiceDiskAndBudgetHelpers() {
        var config = FlightPackConfig()
        config.photoCount = 200
        config.photoQuality = .smooth
        config.includeVideos = false
        config.includeLiveVideos = false
        XCTAssertEqual(FlightPackService.estimatedBytes(for: config), 60_000_000)

        config.includeVideos = true
        config.videoCount = 10
        config.videoQuality = .compressed720p
        XCTAssertEqual(FlightPackService.estimatedBytes(for: config), 240_000_000)

        config.includeLiveVideos = true
        XCTAssertEqual(FlightPackService.estimatedBytes(for: config), 480_000_000)

        XCTAssertFalse(
            FlightPackService.hasSufficientDiskSpace(
                availableBytes: 1_900_000_000,
                requiredBytes: 100_000_000,
                budgetBytes: 500_000_000
            )
        )
        XCTAssertFalse(
            FlightPackService.hasSufficientDiskSpace(
                availableBytes: 2_300_000_000,
                requiredBytes: 500_000_000,
                budgetBytes: 1_000_000_000
            )
        )
        XCTAssertTrue(
            FlightPackService.hasSufficientDiskSpace(
                availableBytes: 3_000_000_000,
                requiredBytes: 500_000_000,
                budgetBytes: 1_000_000_000
            )
        )
        // Required capped to budgetBytes
        XCTAssertTrue(
            FlightPackService.hasSufficientDiskSpace(
                availableBytes: 2_600_000_000,
                requiredBytes: 9_000_000_000,
                budgetBytes: 500_000_000
            )
        )

        XCTAssertEqual(
            FlightPackService.remainingBudgetBytes(budgetBytes: 1_000_000_000, currentBytes: 350_000_000),
            650_000_000
        )
        XCTAssertEqual(
            FlightPackService.remainingBudgetBytes(budgetBytes: 500_000_000, currentBytes: 750_000_000),
            0
        )
    }

    // MARK: - v2.2.0 Market-Gap Suite Tests

    @MainActor
    func testBookmarkStoreLifecycleAndPersistence() {
        let store = BookmarkStore(defaults: testDefaults)
        XCTAssertEqual(store.count, 0)

        store.add("b1")
        store.add(["b1", "b2", "b3", ""])
        XCTAssertEqual(store.count, 3)
        XCTAssertTrue(store.contains("b2"))

        store.toggle("b2")
        XCTAssertFalse(store.contains("b2"))
        store.toggle("b4")
        XCTAssertTrue(store.contains("b4"))

        let reloaded = BookmarkStore(defaults: testDefaults)
        XCTAssertEqual(reloaded.bookmarkedIDs, Set(["b1", "b3", "b4"]))

        reloaded.remove("b1")
        XCTAssertEqual(reloaded.count, 2)

        reloaded.clear()
        XCTAssertEqual(reloaded.count, 0)
        XCTAssertTrue(BookmarkStore(defaults: testDefaults).bookmarkedIDs.isEmpty)
    }

    func testScreenshotClassifierServiceClassify() {
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "普通文字", hasBarcode: true), .qrCode)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "请使用微信扫一扫二维码", hasBarcode: false), .qrCode)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "实付 ¥128.50 订单已完成", hasBarcode: false), .receipt)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "微信群聊：晚上吃饭吗", hasBarcode: false), .chat)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "https://example.com/article", hasBarcode: false), .document)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: String(repeating: "文", count: 130), hasBarcode: false), .document)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "天气晴朗", hasBarcode: false), .other)
        XCTAssertEqual(ScreenshotClassifierService.classify(recognizedText: "", hasBarcode: false), .other)
    }

    func testFootprintServiceClusterLocations() {
        let points: [(id: String, lat: Double, lon: Double)] = [
            ("a1", 31.23, 121.47),
            ("a2", 31.24, 121.48),
            ("b1", 39.90, 116.40),
            ("bad1", .nan, 116.40),
            ("bad2", 120.0, 200.0),
            ("", 39.90, 116.40)
        ]

        let clusters = FootprintService.clusterLocations(points: points, cellDegrees: 0.25)
        XCTAssertEqual(clusters.count, 2)
        XCTAssertEqual(clusters[0].count, 2)
        XCTAssertEqual(Set(clusters[0].assetIDs), Set(["a1", "a2"]))
        XCTAssertEqual(clusters[1].count, 1)
        XCTAssertEqual(clusters[1].assetIDs, ["b1"])

        XCTAssertTrue(FootprintService.clusterLocations(points: points, cellDegrees: 0).isEmpty)
        XCTAssertTrue(FootprintService.clusterLocations(points: points, cellDegrees: .nan).isEmpty)
    }

    func testComputeMonthlyProgress() {
        let buckets = [
            MonthBucket(year: 2026, month: 12, count: 3),
            MonthBucket(year: 2026, month: 11, count: 2),
            MonthBucket(year: 2026, month: 10, count: 0)
        ]
        let byMonth: [String: [String]] = [
            "2026-12": ["p1", "p2", "p3"],
            "2026-11": ["p4", "p5"],
            "2026-10": []
        ]
        let seen: Set<String> = ["p1", "p4", "p5"]

        let progress = PhotoLibraryService.computeMonthlyProgress(
            monthBuckets: buckets,
            assetIDsByMonth: byMonth,
            seenIDs: seen
        )
        XCTAssertEqual(progress.count, 3)

        XCTAssertEqual(progress[0].id, "2026-12")
        XCTAssertEqual(progress[0].reviewedCount, 1)
        XCTAssertEqual(progress[0].fraction, 1.0 / 3.0, accuracy: 0.0001)
        XCTAssertFalse(progress[0].isComplete)

        XCTAssertEqual(progress[1].id, "2026-11")
        XCTAssertEqual(progress[1].reviewedCount, 2)
        XCTAssertEqual(progress[1].fraction, 1.0, accuracy: 0.0001)
        XCTAssertTrue(progress[1].isComplete)

        XCTAssertEqual(progress[2].id, "2026-10")
        XCTAssertEqual(progress[2].fraction, 0.0, accuracy: 0.0001)
        XCTAssertFalse(progress[2].isComplete)
    }

    func testPrivacyShareStrippedImageProperties() {
        let raw: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyDPIWidth: 72,
            kCGImagePropertyDPIHeight: 72,
            kCGImagePropertyColorModel: "RGB",
            kCGImagePropertyProfileName: "Display P3",
            kCGImagePropertyPixelWidth: 4032,
            kCGImagePropertyPixelHeight: 3024,
            kCGImagePropertyGPSDictionary: ["Latitude": 31.23],
            kCGImagePropertyTIFFDictionary: ["Model": "iPhone 16 Pro"],
            kCGImagePropertyExifDictionary: ["DateTimeOriginal": "2026:12:24 10:00:00"],
            kCGImagePropertyIPTCDictionary: ["Caption/Abstract": "secret"],
            kCGImagePropertyMakerAppleDictionary: ["1": 42]
        ]

        let stripped = PrivacyShareService.strippedImageProperties(from: raw)
        XCTAssertEqual(stripped[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertEqual(stripped[kCGImagePropertyPixelWidth] as? Int, 4032)
        XCTAssertEqual(stripped[kCGImagePropertyColorModel] as? String, "RGB")
        XCTAssertNil(stripped[kCGImagePropertyGPSDictionary])
        XCTAssertNil(stripped[kCGImagePropertyTIFFDictionary])
        XCTAssertNil(stripped[kCGImagePropertyExifDictionary])
        XCTAssertNil(stripped[kCGImagePropertyIPTCDictionary])
        XCTAssertNil(stripped[kCGImagePropertyMakerAppleDictionary])
    }

    func testMediaCompressionPresetMetadata() {
        for preset in MediaCompressionPreset.allCases {
            XCTAssertGreaterThan(preset.estimatedRatio, 0)
            XCTAssertLessThan(preset.estimatedRatio, 1)
            XCTAssertFalse(preset.displayName.isEmpty)
        }
        XCTAssertTrue(MediaCompressionPreset.videoHEVC1080p.isVideo)
        XCTAssertFalse(MediaCompressionPreset.photo2048.isVideo)

        let res = MediaCompressionResult(originalID: "a", createdID: "b", originalBytes: 1000, compressedBytes: 320)
        XCTAssertEqual(res.savedBytes, 680)
        let clamped = MediaCompressionResult(originalID: "a", createdID: "b", originalBytes: 300, compressedBytes: 500)
        XCTAssertEqual(clamped.savedBytes, 0)
    }

    // MARK: - v2.5.0 Onboarding Tests

    @MainActor
    func testSettingsStoreOnboardingPersistenceAndReset() {
        let store = SettingsStore(defaults: testDefaults)
        XCTAssertFalse(store.hasCompletedOnboarding)

        store.completeOnboarding()
        XCTAssertTrue(store.hasCompletedOnboarding)
        XCTAssertTrue(SettingsStore(defaults: testDefaults).hasCompletedOnboarding)

        // resetDefaults must NOT clear hasCompletedOnboarding.
        store.resetDefaults()
        XCTAssertTrue(store.hasCompletedOnboarding)
        XCTAssertTrue(SettingsStore(defaults: testDefaults).hasCompletedOnboarding)

        store.resetOnboarding()
        XCTAssertFalse(store.hasCompletedOnboarding)
        XCTAssertFalse(SettingsStore(defaults: testDefaults).hasCompletedOnboarding)
    }
}
