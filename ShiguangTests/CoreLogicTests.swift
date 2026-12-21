import CoreLocation
import Foundation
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
}
