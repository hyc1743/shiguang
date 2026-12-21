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
    }

    func resetDefaults() {
        isRestoring = true
        photoBatchSize = 30
        videoBatchSize = 15
        hapticsEnabled = true
        videoStartsMuted = false
        prioritizeUnseen = true
        showGestureHints = true
        isRestoring = false

        defaults.set(photoBatchSize, forKey: Keys.photoBatchSize)
        defaults.set(videoBatchSize, forKey: Keys.videoBatchSize)
        defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        defaults.set(videoStartsMuted, forKey: Keys.videoStartsMuted)
        defaults.set(prioritizeUnseen, forKey: Keys.prioritizeUnseen)
        defaults.set(showGestureHints, forKey: Keys.showGestureHints)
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
        let targetDefaults = defaults
        let generation = generationBox.next()
        let box = generationBox
        persistenceQueue.async {
            guard box.isLatest(generation),
                  let data = try? JSONEncoder().encode(snapshot) else {
                return
            }
            if box.isLatest(generation) {
                targetDefaults.set(data, forKey: Self.storageKey)
            }
        }
    }

    private func persistSynchronously() {
        let snapshot = Array(seenIDs)
        let targetDefaults = defaults
        let generation = generationBox.next()
        let box = generationBox
        persistenceQueue.sync {
            guard let data = try? JSONEncoder().encode(snapshot),
                  box.isLatest(generation) else {
                return
            }
            targetDefaults.set(data, forKey: Self.storageKey)
        }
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
