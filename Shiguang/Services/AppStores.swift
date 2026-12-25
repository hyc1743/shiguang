import Combine
import Foundation

// MARK: - Settings Store

@MainActor
final class SettingsStore: ObservableObject {
    private enum Keys {
        static let photoBatchSize = "shiguang.settings.photoBatchSize"
        static let videoBatchSize = "shiguang.settings.videoBatchSize"
        static let hapticsEnabled = "shiguang.settings.hapticsEnabled"
        static let videoStartsMuted = "shiguang.settings.videoStartsMuted"
        static let prioritizeUnseen = "shiguang.settings.prioritizeUnseen"
        static let showGestureHints = "shiguang.settings.showGestureHints"
        static let featureFlags = "shiguang.settings.featureFlags"
        static let excludedAlbumIDs = "shiguang.settings.excludedAlbumIDs"
        static let recentAlbumIDs = "shiguang.settings.recentAlbumIDs"
        static let reminderHour = "shiguang.settings.reminderHour"
        static let reminderMinute = "shiguang.settings.reminderMinute"
        static let photoReviewScope = "shiguang.settings.photoReviewScope"
        static let photoSortMode = "shiguang.settings.photoSortMode"
        static let videoReviewScope = "shiguang.settings.videoReviewScope"
        static let videoFilterMode = "shiguang.settings.videoFilterMode"
        static let videoSortMode = "shiguang.settings.videoSortMode"
        static let suppressPostDeletePhotosPrompt = "shiguang.settings.suppressPostDeletePhotosPrompt"
        static let hasCompletedOnboarding = "shiguang.settings.hasCompletedOnboarding"
    }

    private let defaults: UserDefaults
    private var isRestoring = false

    @Published var photoBatchSize: Int {
        didSet {
            guard !isRestoring else { return }
            let sanitized = max(1, photoBatchSize)
            if sanitized != photoBatchSize {
                photoBatchSize = sanitized
                return
            }
            defaults.set(sanitized, forKey: Keys.photoBatchSize)
        }
    }

    @Published var videoBatchSize: Int {
        didSet {
            guard !isRestoring else { return }
            let sanitized = max(1, videoBatchSize)
            if sanitized != videoBatchSize {
                videoBatchSize = sanitized
                return
            }
            defaults.set(sanitized, forKey: Keys.videoBatchSize)
        }
    }

    @Published var hapticsEnabled: Bool {
        didSet {
            guard !isRestoring else { return }
            defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        }
    }

    @Published var videoStartsMuted: Bool {
        didSet {
            guard !isRestoring else { return }
            defaults.set(videoStartsMuted, forKey: Keys.videoStartsMuted)
        }
    }

    @Published var prioritizeUnseen: Bool {
        didSet {
            guard !isRestoring else { return }
            defaults.set(prioritizeUnseen, forKey: Keys.prioritizeUnseen)
        }
    }

    @Published var showGestureHints: Bool {
        didSet {
            guard !isRestoring else { return }
            defaults.set(showGestureHints, forKey: Keys.showGestureHints)
        }
    }

    @Published var featureFlags: FeatureFlags {
        didSet {
            guard !isRestoring else { return }
            saveJSON(featureFlags, forKey: Keys.featureFlags)
        }
    }

    @Published var excludedAlbumIDs: Set<String> {
        didSet {
            guard !isRestoring else { return }
            saveJSON(Array(excludedAlbumIDs), forKey: Keys.excludedAlbumIDs)
        }
    }

    @Published var recentAlbumIDs: [String] {
        didSet {
            guard !isRestoring else { return }
            saveJSON(recentAlbumIDs, forKey: Keys.recentAlbumIDs)
        }
    }

    @Published var reminderHour: Int {
        didSet {
            guard !isRestoring else { return }
            let sanitized = min(23, max(0, reminderHour))
            if sanitized != reminderHour {
                reminderHour = sanitized
                return
            }
            defaults.set(sanitized, forKey: Keys.reminderHour)
        }
    }

    @Published var reminderMinute: Int {
        didSet {
            guard !isRestoring else { return }
            let sanitized = min(59, max(0, reminderMinute))
            if sanitized != reminderMinute {
                reminderMinute = sanitized
                return
            }
            defaults.set(sanitized, forKey: Keys.reminderMinute)
        }
    }

    @Published var photoReviewScope: ReviewScope {
        didSet {
            guard !isRestoring else { return }
            saveJSON(photoReviewScope, forKey: Keys.photoReviewScope)
        }
    }

    @Published var photoSortMode: PhotoSortMode {
        didSet {
            guard !isRestoring else { return }
            defaults.set(photoSortMode.rawValue, forKey: Keys.photoSortMode)
        }
    }

    @Published var videoReviewScope: ReviewScope {
        didSet {
            guard !isRestoring else { return }
            saveJSON(videoReviewScope, forKey: Keys.videoReviewScope)
        }
    }

    @Published var videoFilterMode: VideoFilterMode {
        didSet {
            guard !isRestoring else { return }
            defaults.set(videoFilterMode.rawValue, forKey: Keys.videoFilterMode)
        }
    }

    @Published var videoSortMode: VideoSortMode {
        didSet {
            guard !isRestoring else { return }
            defaults.set(videoSortMode.rawValue, forKey: Keys.videoSortMode)
        }
    }

    @Published var suppressPostDeletePhotosPrompt: Bool {
        didSet {
            guard !isRestoring else { return }
            defaults.set(suppressPostDeletePhotosPrompt, forKey: Keys.suppressPostDeletePhotosPrompt)
        }
    }

    @Published var hasCompletedOnboarding: Bool {
        didSet {
            guard !isRestoring else { return }
            defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let storedPhotoBatch = defaults.object(forKey: Keys.photoBatchSize) as? Int
        self.photoBatchSize = (storedPhotoBatch ?? 30) > 0 ? (storedPhotoBatch ?? 30) : 30

        let storedVideoBatch = defaults.object(forKey: Keys.videoBatchSize) as? Int
        self.videoBatchSize = (storedVideoBatch ?? 15) > 0 ? (storedVideoBatch ?? 15) : 15

        self.hapticsEnabled = (defaults.object(forKey: Keys.hapticsEnabled) as? Bool) ?? true
        self.videoStartsMuted = (defaults.object(forKey: Keys.videoStartsMuted) as? Bool) ?? false
        self.prioritizeUnseen = (defaults.object(forKey: Keys.prioritizeUnseen) as? Bool) ?? true
        self.showGestureHints = (defaults.object(forKey: Keys.showGestureHints) as? Bool) ?? true

        if let data = defaults.data(forKey: Keys.featureFlags),
           let decoded = try? JSONDecoder().decode(FeatureFlags.self, from: data) {
            self.featureFlags = decoded
        } else {
            self.featureFlags = FeatureFlags()
        }

        if let data = defaults.data(forKey: Keys.excludedAlbumIDs),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.excludedAlbumIDs = Set(decoded.filter { !$0.isEmpty })
        } else {
            self.excludedAlbumIDs = []
        }

        if let data = defaults.data(forKey: Keys.recentAlbumIDs),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            var unique: [String] = []
            var seen = Set<String>()
            for id in decoded where !id.isEmpty && seen.insert(id).inserted {
                unique.append(id)
                if unique.count == 3 { break }
            }
            self.recentAlbumIDs = unique
        } else {
            self.recentAlbumIDs = []
        }

        let storedHour = (defaults.object(forKey: Keys.reminderHour) as? Int) ?? 20
        self.reminderHour = min(23, max(0, storedHour))

        let storedMinute = (defaults.object(forKey: Keys.reminderMinute) as? Int) ?? 30
        self.reminderMinute = min(59, max(0, storedMinute))

        if let data = defaults.data(forKey: Keys.photoReviewScope),
           let decoded = try? JSONDecoder().decode(ReviewScope.self, from: data) {
            self.photoReviewScope = decoded
        } else {
            self.photoReviewScope = .all
        }

        if let raw = defaults.string(forKey: Keys.photoSortMode),
           let decoded = PhotoSortMode(rawValue: raw) {
            self.photoSortMode = decoded
        } else {
            self.photoSortMode = .random
        }

        if let data = defaults.data(forKey: Keys.videoReviewScope),
           let decoded = try? JSONDecoder().decode(ReviewScope.self, from: data) {
            self.videoReviewScope = decoded
        } else {
            self.videoReviewScope = .all
        }

        if let raw = defaults.string(forKey: Keys.videoFilterMode),
           let decoded = VideoFilterMode(rawValue: raw) {
            self.videoFilterMode = decoded
        } else {
            self.videoFilterMode = .all
        }

        if let raw = defaults.string(forKey: Keys.videoSortMode),
           let decoded = VideoSortMode(rawValue: raw) {
            self.videoSortMode = decoded
        } else {
            self.videoSortMode = .random
        }

        self.suppressPostDeletePhotosPrompt = (defaults.object(forKey: Keys.suppressPostDeletePhotosPrompt) as? Bool) ?? false
        self.hasCompletedOnboarding = (defaults.object(forKey: Keys.hasCompletedOnboarding) as? Bool) ?? false
    }

    func completeOnboarding() {
        hasCompletedOnboarding = true
    }

    func resetOnboarding() {
        hasCompletedOnboarding = false
    }

    func markAlbumUsed(_ id: String) {
        guard !id.isEmpty else { return }
        var updated = recentAlbumIDs.filter { $0 != id }
        updated.insert(id, at: 0)
        if updated.count > 3 {
            updated = Array(updated.prefix(3))
        }
        recentAlbumIDs = updated
    }

    func resetDefaults() {
        isRestoring = true
        photoBatchSize = 30
        videoBatchSize = 15
        hapticsEnabled = true
        videoStartsMuted = false
        prioritizeUnseen = true
        showGestureHints = true
        featureFlags = FeatureFlags()
        reminderHour = 20
        reminderMinute = 30
        photoReviewScope = .all
        photoSortMode = .random
        videoReviewScope = .all
        videoFilterMode = .all
        videoSortMode = .random
        suppressPostDeletePhotosPrompt = false
        isRestoring = false

        defaults.set(photoBatchSize, forKey: Keys.photoBatchSize)
        defaults.set(videoBatchSize, forKey: Keys.videoBatchSize)
        defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        defaults.set(videoStartsMuted, forKey: Keys.videoStartsMuted)
        defaults.set(prioritizeUnseen, forKey: Keys.prioritizeUnseen)
        defaults.set(showGestureHints, forKey: Keys.showGestureHints)
        saveJSON(featureFlags, forKey: Keys.featureFlags)
        defaults.set(reminderHour, forKey: Keys.reminderHour)
        defaults.set(reminderMinute, forKey: Keys.reminderMinute)
        saveJSON(photoReviewScope, forKey: Keys.photoReviewScope)
        defaults.set(photoSortMode.rawValue, forKey: Keys.photoSortMode)
        saveJSON(videoReviewScope, forKey: Keys.videoReviewScope)
        defaults.set(videoFilterMode.rawValue, forKey: Keys.videoFilterMode)
        defaults.set(videoSortMode.rawValue, forKey: Keys.videoSortMode)
        defaults.set(suppressPostDeletePhotosPrompt, forKey: Keys.suppressPostDeletePhotosPrompt)
    }

    private func saveJSON<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - Stats Store

@MainActor
final class StatsStore: ObservableObject {
    private static let storageKey = "shiguang.stats.cleanup"

    @Published private(set) var stats: CleanupStats

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(CleanupStats.self, from: data) {
            self.stats = decoded
        } else {
            self.stats = CleanupStats()
        }
    }

    func recordViewed(bucket: StatBucket, count: Int = 1) {
        guard count > 0 else { return }
        var updated = stats
        updated[bucket].viewedCount += count
        stats = updated
        persist()
    }

    func recordDeleted(bucket: StatBucket, bytes: Int64, count: Int = 1) {
        guard count > 0 else { return }
        var updated = stats
        updated[bucket].deletedCount += count
        updated[bucket].freedBytes += max(0, bytes)
        stats = updated
        persist()
    }

    func recordBatchDeleted(entries: [PendingTrashEntry]) {
        guard !entries.isEmpty else { return }
        var updated = stats
        for entry in entries {
            updated[entry.statBucket].deletedCount += 1
            updated[entry.statBucket].freedBytes += max(0, entry.estimatedBytes)
        }
        stats = updated
        persist()
    }

    func reset() {
        stats = CleanupStats()
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(stats) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Seen History Store

@MainActor
final class SeenHistoryStore: ObservableObject {
    private static let storageKey = "shiguang.seen.ids"

    @Published private(set) var seenIDs: Set<String>

    private let defaults: UserDefaults
    private let persistenceQueue = DispatchQueue(
        label: "io.github.hyc1743.shiguang.seenHistory.persistence",
        qos: .utility
    )
    private let generationBox = PersistenceGenerationBox()
    private var pendingPersistTask: Task<Void, Never>?
    private var hasPendingPersist = false

    private var shouldDebouncePersistence: Bool {
        defaults === UserDefaults.standard
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.seenIDs = Set(decoded)
        } else {
            self.seenIDs = []
        }
    }

    var count: Int {
        seenIDs.count
    }

    func markSeen(_ id: String) {
        guard !id.isEmpty else { return }
        if seenIDs.insert(id).inserted {
            requestPersist()
        }
    }

    func markSeen(_ ids: [String]) {
        var didChange = false
        for id in ids where !id.isEmpty {
            if seenIDs.insert(id).inserted {
                didChange = true
            }
        }
        if didChange {
            requestPersist()
        }
    }

    func flushPendingPersistence() {
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        guard hasPendingPersist else { return }
        hasPendingPersist = false
        persistSynchronously()
    }

    func reset() {
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        hasPendingPersist = false
        seenIDs = []
        persistSynchronously()
    }

    private func requestPersist() {
        guard shouldDebouncePersistence else {
            persistSynchronously()
            return
        }
        hasPendingPersist = true
        guard pendingPersistTask == nil else { return }
        pendingPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled else { return }
            self.pendingPersistTask = nil
            guard self.hasPendingPersist else { return }
            self.hasPendingPersist = false
            self.persistAsynchronously()
        }
    }

    private func persistAsynchronously() {
        let snapshot = Array(seenIDs)
        let defaultsBox = UserDefaultsBox(defaults)
        let storageKey = Self.storageKey
        let generation = generationBox.next()
        let box = generationBox
        persistenceQueue.async {
            guard box.isLatest(generation),
                  let data = try? JSONEncoder().encode(snapshot) else {
                return
            }
            if box.isLatest(generation) {
                defaultsBox.defaults.set(data, forKey: storageKey)
            }
        }
    }

    private func persistSynchronously() {
        let snapshot = Array(seenIDs)
        let defaultsBox = UserDefaultsBox(defaults)
        let storageKey = Self.storageKey
        let generation = generationBox.next()
        let box = generationBox
        persistenceQueue.sync {
            guard let data = try? JSONEncoder().encode(snapshot),
                  box.isLatest(generation) else {
                return
            }
            defaultsBox.defaults.set(data, forKey: storageKey)
        }
    }
}

private final class UserDefaultsBox: @unchecked Sendable {
    let defaults: UserDefaults

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
    }
}

private final class PersistenceGenerationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current: UInt64 = 0

    func next() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        current &+= 1
        return current
    }

    func isLatest(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return current == generation
    }
}

// MARK: - Pending Trash Store

@MainActor
final class PendingTrashStore: ObservableObject {
    private static let storageKey = "shiguang.trash.entries"

    @Published private(set) var entries: [PendingTrashEntry]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([PendingTrashEntry].self, from: data) {
            var unique: [PendingTrashEntry] = []
            unique.reserveCapacity(decoded.count)
            var seen = Set<String>()
            for entry in decoded where seen.insert(entry.id).inserted {
                unique.append(entry)
            }
            self.entries = unique
        } else {
            self.entries = []
        }
    }

    var count: Int {
        entries.count
    }

    var totalEstimatedBytes: Int64 {
        entries.reduce(0) { $0 + max(0, $1.estimatedBytes) }
    }

    var idSet: Set<String> {
        Set(entries.map(\.id))
    }

    func contains(_ id: String) -> Bool {
        entries.contains { $0.id == id }
    }

    func enqueue(item: MediaItem, estimatedBytes: Int64? = nil) {
        enqueue(
            id: item.id,
            statBucket: item.category.statBucket,
            estimatedBytes: estimatedBytes ?? item.estimatedBytes
        )
    }

    func enqueue(
        id: String,
        statBucket: StatBucket,
        estimatedBytes: Int64,
        addedAt: Date = Date()
    ) {
        guard !id.isEmpty else { return }
        let clampedBytes = max(0, estimatedBytes)

        if let index = entries.firstIndex(where: { $0.id == id }) {
            let existing = entries[index]
            if existing.estimatedBytes <= 0 && clampedBytes > 0 {
                entries[index] = PendingTrashEntry(
                    id: existing.id,
                    statBucket: existing.statBucket,
                    estimatedBytes: clampedBytes,
                    addedAt: existing.addedAt
                )
                persist()
            }
            return
        }

        let entry = PendingTrashEntry(
            id: id,
            statBucket: statBucket,
            estimatedBytes: clampedBytes,
            addedAt: addedAt
        )
        entries.append(entry)
        persist()
    }

    func updateEstimatedBytes(for id: String, bytes: Int64) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, bytes)
        let existing = entries[index]
        guard existing.estimatedBytes != clamped else { return }
        entries[index] = PendingTrashEntry(
            id: existing.id,
            statBucket: existing.statBucket,
            estimatedBytes: clamped,
            addedAt: existing.addedAt
        )
        persist()
    }

    func remove(id: String) {
        let originalCount = entries.count
        entries.removeAll { $0.id == id }
        if entries.count != originalCount {
            persist()
        }
    }

    func removeAll(ids: [String]) {
        guard !ids.isEmpty else { return }
        let removalSet = Set(ids)
        let originalCount = entries.count
        entries.removeAll { removalSet.contains($0.id) }
        if entries.count != originalCount {
            persist()
        }
    }

    func clear() {
        guard !entries.isEmpty else { return }
        entries = []
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Resume Session Store

@MainActor
final class ResumeSessionStore: ObservableObject {
    private static let photoKey = "shiguang.resume.photoSession"
    private static let videoKey = "shiguang.resume.videoSession"

    private let defaults: UserDefaults
    private let persistenceQueue = DispatchQueue(
        label: "io.github.hyc1743.shiguang.resumeSession.persistence",
        qos: .utility
    )
    private let photoGenBox = PersistenceGenerationBox()
    private let videoGenBox = PersistenceGenerationBox()

    private var cachedPhotoSession: PersistedDeckSession?
    private var cachedVideoSession: PersistedDeckSession?
    private var photoPersistTask: Task<Void, Never>?
    private var videoPersistTask: Task<Void, Never>?
    private var hasPendingPhotoPersist = false
    private var hasPendingVideoPersist = false

    private var shouldDebouncePersistence: Bool {
        defaults === UserDefaults.standard
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.photoKey),
           let decoded = try? JSONDecoder().decode(PersistedDeckSession.self, from: data) {
            self.cachedPhotoSession = decoded
        }
        if let data = defaults.data(forKey: Self.videoKey),
           let decoded = try? JSONDecoder().decode(PersistedDeckSession.self, from: data) {
            self.cachedVideoSession = decoded
        }
    }

    func savePhotoSession(_ session: PersistedDeckSession) {
        cachedPhotoSession = session
        guard shouldDebouncePersistence else {
            persistSync(session, key: Self.photoKey, genBox: photoGenBox)
            return
        }
        hasPendingPhotoPersist = true
        guard photoPersistTask == nil else { return }
        photoPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            self.photoPersistTask = nil
            guard self.hasPendingPhotoPersist else { return }
            self.hasPendingPhotoPersist = false
            self.persistAsync(self.cachedPhotoSession, key: Self.photoKey, genBox: self.photoGenBox)
        }
    }

    func loadPhotoSession() -> PersistedDeckSession? {
        cachedPhotoSession
    }

    func clearPhotoSession() {
        photoPersistTask?.cancel()
        photoPersistTask = nil
        hasPendingPhotoPersist = false
        cachedPhotoSession = nil
        persistSync(nil, key: Self.photoKey, genBox: photoGenBox)
    }

    func saveVideoSession(_ session: PersistedDeckSession) {
        cachedVideoSession = session
        guard shouldDebouncePersistence else {
            persistSync(session, key: Self.videoKey, genBox: videoGenBox)
            return
        }
        hasPendingVideoPersist = true
        guard videoPersistTask == nil else { return }
        videoPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            self.videoPersistTask = nil
            guard self.hasPendingVideoPersist else { return }
            self.hasPendingVideoPersist = false
            self.persistAsync(self.cachedVideoSession, key: Self.videoKey, genBox: self.videoGenBox)
        }
    }

    func loadVideoSession() -> PersistedDeckSession? {
        cachedVideoSession
    }

    func clearVideoSession() {
        videoPersistTask?.cancel()
        videoPersistTask = nil
        hasPendingVideoPersist = false
        cachedVideoSession = nil
        persistSync(nil, key: Self.videoKey, genBox: videoGenBox)
    }

    func flushPendingPersistence() {
        photoPersistTask?.cancel()
        photoPersistTask = nil
        if hasPendingPhotoPersist {
            hasPendingPhotoPersist = false
            persistSync(cachedPhotoSession, key: Self.photoKey, genBox: photoGenBox)
        }

        videoPersistTask?.cancel()
        videoPersistTask = nil
        if hasPendingVideoPersist {
            hasPendingVideoPersist = false
            persistSync(cachedVideoSession, key: Self.videoKey, genBox: videoGenBox)
        }
    }

    private func persistAsync(_ session: PersistedDeckSession?, key: String, genBox: PersistenceGenerationBox) {
        let defaultsBox = UserDefaultsBox(defaults)
        let generation = genBox.next()
        persistenceQueue.async {
            guard genBox.isLatest(generation) else { return }
            if let session {
                guard let data = try? JSONEncoder().encode(session),
                      genBox.isLatest(generation) else { return }
                defaultsBox.defaults.set(data, forKey: key)
            } else {
                defaultsBox.defaults.removeObject(forKey: key)
            }
        }
    }

    private func persistSync(_ session: PersistedDeckSession?, key: String, genBox: PersistenceGenerationBox) {
        let defaultsBox = UserDefaultsBox(defaults)
        let generation = genBox.next()
        persistenceQueue.sync {
            guard genBox.isLatest(generation) else { return }
            if let session {
                guard let data = try? JSONEncoder().encode(session),
                      genBox.isLatest(generation) else { return }
                defaultsBox.defaults.set(data, forKey: key)
            } else {
                defaultsBox.defaults.removeObject(forKey: key)
            }
        }
    }
}

// MARK: - Bookmark Store

@MainActor
final class BookmarkStore: ObservableObject {
    private static let storageKey = "shiguang.bookmarks.ids"

    @Published private(set) var bookmarkedIDs: Set<String>

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.bookmarkedIDs = Set(decoded.filter { !$0.isEmpty })
        } else {
            self.bookmarkedIDs = []
        }
    }

    var count: Int {
        bookmarkedIDs.count
    }

    func contains(_ id: String) -> Bool {
        bookmarkedIDs.contains(id)
    }

    func add(_ id: String) {
        guard !id.isEmpty else { return }
        if bookmarkedIDs.insert(id).inserted {
            persist()
        }
    }

    func add(_ ids: [String]) {
        var didChange = false
        for id in ids where !id.isEmpty {
            if bookmarkedIDs.insert(id).inserted {
                didChange = true
            }
        }
        if didChange {
            persist()
        }
    }

    func remove(_ id: String) {
        if bookmarkedIDs.remove(id) != nil {
            persist()
        }
    }

    func toggle(_ id: String) {
        guard !id.isEmpty else { return }
        if bookmarkedIDs.contains(id) {
            bookmarkedIDs.remove(id)
        } else {
            bookmarkedIDs.insert(id)
        }
        persist()
    }

    func clear() {
        guard !bookmarkedIDs.isEmpty else { return }
        bookmarkedIDs = []
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(Array(bookmarkedIDs)) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
