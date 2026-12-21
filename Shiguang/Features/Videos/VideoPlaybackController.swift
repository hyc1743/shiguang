import AVFoundation
import Combine
import Foundation
import Photos

/// Manages a single active AVPlayer with deterministic teardown, seamless looping,
/// coalesced seeking, ambient audio configuration, and stale-request protection.
@MainActor
final class VideoPlaybackController: ObservableObject {
    @Published private(set) var activeAssetID: String?
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var loadFailed: Bool = false
    @Published private(set) var isReadyToPlay: Bool = false
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isPausedByUser: Bool = false
    @Published private(set) var isMuted: Bool = false
    @Published private(set) var isScrubbing: Bool = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0

    private var generation: UInt64 = 0
    private var prefetchGeneration: UInt64 = 0
    private var prefetchedAssetID: String?
    private var prefetchedPlayerItem: AVPlayerItem?

    private nonisolated let cleanup = PlaybackCleanupBox()

    private var canAutoPlay: Bool = false
    private var wasPlayingBeforeScrub: Bool = false
    private var isSeekInFlight: Bool = false
    private var seekGeneration: UInt64 = 0
    private var pendingSeekTime: CMTime?

    deinit {
        cleanup.teardownAll()
    }

    // MARK: - Public Controls

    func setCanAutoPlay(_ allowed: Bool) {
        guard canAutoPlay != allowed else { return }
        canAutoPlay = allowed

        if allowed {
            resumeIfAppropriate()
        } else {
            pausePlayerOnly()
        }
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        player?.isMuted = muted
    }

    func toggleMute() {
        setMuted(!isMuted)
    }

    func togglePlayPause() {
        guard player != nil, !loadFailed else { return }
        if isPausedByUser {
            isPausedByUser = false
            resumeIfAppropriate()
        } else {
            isPausedByUser = true
            pausePlayerOnly()
        }
    }

    /// Immediately pauses current playback while a page transition animation plays.
    func pauseForTransition() {
        pausePlayerOnly()
    }

    /// Loads and plays the given video item, cancelling and releasing any previous player immediately.
    func loadAndPlay(
        item: MediaItem,
        using photoService: PhotoLibraryService,
        forceReload: Bool = false
    ) {
        if !forceReload, activeAssetID == item.id, player != nil, !loadFailed {
            if canAutoPlay && !isPausedByUser && !isScrubbing {
                resumeIfAppropriate()
            }
            return
        }

        generation &+= 1
        let currentGeneration = generation

        cleanup.cancelLoadTask()
        teardownActivePlayer()

        activeAssetID = item.id
        isLoading = true
        isBuffering = false
        loadFailed = false
        isReadyToPlay = false
        isPlaying = false
        isPausedByUser = false
        isScrubbing = false
        progress = 0
        currentTime = 0
        duration = max(0, item.duration)
        isSeekInFlight = false
        pendingSeekTime = nil

        AudioSessionService.configureAmbient()

        // Consume prefetched AVPlayerItem if it matches this asset (never attach one item to two players).
        if !forceReload, prefetchedAssetID == item.id, let cachedItem = prefetchedPlayerItem {
            prefetchedAssetID = nil
            prefetchedPlayerItem = nil
            installPlayer(with: cachedItem, expectedGeneration: currentGeneration, fallbackDuration: item.duration)
            return
        }

        let newLoadTask = Task { [weak self] in
            let fetchedItem = await photoService.requestPlayerItem(for: item.asset)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.generation == currentGeneration else { return }
                guard let fetchedItem else {
                    self.isLoading = false
                    self.isBuffering = false
                    self.isReadyToPlay = false
                    self.loadFailed = true
                    return
                }
                self.installPlayer(
                    with: fetchedItem,
                    expectedGeneration: currentGeneration,
                    fallbackDuration: item.duration
                )
            }
        }
        cleanup.setLoadTask(newLoadTask)
    }

    /// Optionally prefetches the next AVPlayerItem in memory without attaching it to an AVPlayer.
    func prefetchNext(item: MediaItem?, using photoService: PhotoLibraryService) {
        prefetchGeneration &+= 1
        let currentPrefetchGen = prefetchGeneration
        cleanup.cancelPrefetchTask()

        guard let item else {
            prefetchedAssetID = nil
            prefetchedPlayerItem = nil
            return
        }

        if prefetchedAssetID == item.id && prefetchedPlayerItem != nil {
            return
        }
        if activeAssetID == item.id {
            return
        }

        prefetchedAssetID = nil
        prefetchedPlayerItem = nil

        let newPrefetchTask = Task { [weak self] in
            let fetchedItem = await photoService.requestPlayerItem(for: item.asset)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.prefetchGeneration == currentPrefetchGen else { return }
                guard self.activeAssetID != item.id else { return }
                self.prefetchedAssetID = item.id
                self.prefetchedPlayerItem = fetchedItem
            }
        }
        cleanup.setPrefetchTask(newPrefetchTask)
    }

    /// Stops playback and releases player, observers, and prefetched item immediately.
    func stopAndRelease() {
        generation &+= 1
        prefetchGeneration &+= 1
        seekGeneration &+= 1
        cleanup.teardownAll()
        prefetchedAssetID = nil
        prefetchedPlayerItem = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        activeAssetID = nil
        isLoading = false
        isBuffering = false
        loadFailed = false
        isReadyToPlay = false
        isPlaying = false
        isPausedByUser = false
        isScrubbing = false
        progress = 0
        currentTime = 0
        duration = 0
        isSeekInFlight = false
        pendingSeekTime = nil
    }

    // MARK: - Scrubbing

    func beginScrubbing() {
        guard player != nil, duration > 0 else { return }
        if !isScrubbing {
            wasPlayingBeforeScrub = canAutoPlay && !isPausedByUser
            isScrubbing = true
            pausePlayerOnly()
        }
    }

    func updateScrubbing(progress newProgress: Double) {
        guard duration > 0 else { return }
        let clamped = min(max(newProgress, 0), 1)
        progress = clamped
        let seconds = clamped * duration
        currentTime = seconds
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        enqueueSeek(to: target, resumeOnFinish: false)
    }

    func endScrubbing(finalProgress: Double) {
        guard duration > 0 else {
            isScrubbing = false
            return
        }
        let clamped = min(max(finalProgress, 0), 1)
        progress = clamped
        let seconds = clamped * duration
        currentTime = seconds
        let shouldResume = wasPlayingBeforeScrub
        isScrubbing = false
        wasPlayingBeforeScrub = false

        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        pendingSeekTime = nil
        guard let player else { return }
        seekGeneration &+= 1
        let currentSeekGen = seekGeneration
        isSeekInFlight = true
        let activeGen = generation
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == activeGen,
                      self.seekGeneration == currentSeekGen else { return }
                self.isSeekInFlight = false
                if let pending = self.pendingSeekTime {
                    self.pendingSeekTime = nil
                    self.enqueueSeek(to: pending, resumeOnFinish: shouldResume && finished)
                    return
                }
                if shouldResume && finished && self.canAutoPlay && !self.isPausedByUser && !self.isScrubbing {
                    AudioSessionService.configureAmbient()
                    self.player?.isMuted = self.isMuted
                    self.player?.play()
                    self.isPlaying = true
                }
            }
        }
    }

    // MARK: - Private Helpers

    private func installPlayer(
        with playerItem: AVPlayerItem,
        expectedGeneration: UInt64,
        fallbackDuration: TimeInterval
    ) {
        guard generation == expectedGeneration else { return }

        let newPlayer = AVPlayer(playerItem: playerItem)
        newPlayer.isMuted = isMuted
        newPlayer.actionAtItemEnd = .none
        newPlayer.automaticallyWaitsToMinimizeStalling = true

        player = newPlayer

        if fallbackDuration > 0 {
            duration = fallbackDuration
        }

        // Observe item status (readyToPlay / failed).
        let statusObservation = playerItem.observe(\.status, options: [.initial, .new]) { [weak self, weak newPlayer] item, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      self.player === newPlayer else { return }

                switch item.status {
                case .readyToPlay:
                    let seconds = item.duration.seconds
                    if seconds.isFinite && seconds > 0 {
                        self.duration = seconds
                    }
                    self.isReadyToPlay = true
                    self.isLoading = false
                    self.loadFailed = false
                    self.resumeIfAppropriate()
                case .failed:
                    self.isLoading = false
                    self.isBuffering = false
                    self.isReadyToPlay = false
                    self.isPlaying = false
                    self.loadFailed = true
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        // Observe buffering state.
        let controlObservation = newPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self, weak newPlayer] observed, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      self.player === newPlayer else { return }

                switch observed.timeControlStatus {
                case .playing:
                    self.isBuffering = false
                    self.isPlaying = true
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = self.canAutoPlay && !self.isPausedByUser && !self.isScrubbing
                case .paused:
                    self.isBuffering = false
                    self.isPlaying = false
                @unknown default:
                    break
                }
            }
        }

        // Observe end-of-item for seamless looping.
        let itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self, weak newPlayer] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      let currentPlayer = self.player,
                      currentPlayer === newPlayer,
                      self.canAutoPlay,
                      !self.isPausedByUser,
                      !self.isScrubbing else { return }

                currentPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                    Task { @MainActor [weak self] in
                        guard let self,
                              finished,
                              self.generation == expectedGeneration,
                              self.canAutoPlay,
                              !self.isPausedByUser,
                              !self.isScrubbing else { return }
                        AudioSessionService.configureAmbient()
                        self.player?.isMuted = self.isMuted
                        self.player?.play()
                        self.isPlaying = true
                    }
                }
            }
        }

        // Periodic time observer (~16 Hz) for smooth scrub bar updates.
        let interval = CMTime(seconds: 0.06, preferredTimescale: 600)
        let periodicToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak newPlayer] time in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      self.player === newPlayer,
                      !self.isScrubbing,
                      !self.isSeekInFlight else { return }

                let seconds = time.seconds
                guard seconds.isFinite && seconds >= 0 else { return }
                self.currentTime = seconds

                if let itemSeconds = newPlayer?.currentItem?.duration.seconds,
                   itemSeconds.isFinite && itemSeconds > 0 {
                    self.duration = itemSeconds
                }
                if self.duration > 0 {
                    self.progress = min(max(seconds / self.duration, 0), 1)
                }
            }
        }

        cleanup.storePlayerResources(
            player: newPlayer,
            timeObserverToken: periodicToken,
            endObserver: itemEndObserver,
            itemStatusObservation: statusObservation,
            timeControlObservation: controlObservation
        )

        if canAutoPlay && !isPausedByUser && !isScrubbing {
            AudioSessionService.configureAmbient()
            newPlayer.isMuted = isMuted
            newPlayer.play()
        }
    }

    private func resumeIfAppropriate() {
        guard canAutoPlay, !isPausedByUser, !isScrubbing, !loadFailed, let player else { return }
        AudioSessionService.configureAmbient()
        player.isMuted = isMuted
        player.play()
        if isReadyToPlay {
            isPlaying = true
        }
    }

    private func pausePlayerOnly() {
        player?.pause()
        isPlaying = false
        isBuffering = false
    }

    private func enqueueSeek(to target: CMTime, resumeOnFinish: Bool) {
        guard let player else { return }
        if isSeekInFlight {
            pendingSeekTime = target
            return
        }
        seekGeneration &+= 1
        let currentSeekGen = seekGeneration
        isSeekInFlight = true
        let activeGen = generation
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == activeGen,
                      self.seekGeneration == currentSeekGen else { return }
                self.isSeekInFlight = false
                if let pending = self.pendingSeekTime {
                    self.pendingSeekTime = nil
                    self.enqueueSeek(to: pending, resumeOnFinish: resumeOnFinish)
                } else if resumeOnFinish && self.canAutoPlay && !self.isPausedByUser && !self.isScrubbing {
                    AudioSessionService.configureAmbient()
                    self.player?.isMuted = self.isMuted
                    self.player?.play()
                    self.isPlaying = true
                }
            }
        }
    }

    private func teardownActivePlayer() {
        seekGeneration &+= 1
        cleanup.teardownActivePlayer()

        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

/// Non-isolated lock-protected box so `VideoPlaybackController.deinit` can release
/// tasks, observers, and the player without reading `@MainActor`-isolated properties.
private final class PlaybackCleanupBox {
    private let lock = NSLock()
    private var loadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var timeObserverToken: Any?
    private weak var observedPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?

    func setLoadTask(_ task: Task<Void, Never>?) {
        lock.lock()
        let previous = loadTask
        loadTask = task
        lock.unlock()
        previous?.cancel()
    }

    func cancelLoadTask() {
        setLoadTask(nil)
    }

    func setPrefetchTask(_ task: Task<Void, Never>?) {
        lock.lock()
        let previous = prefetchTask
        prefetchTask = task
        lock.unlock()
        previous?.cancel()
    }

    func cancelPrefetchTask() {
        setPrefetchTask(nil)
    }

    func storePlayerResources(
        player: AVPlayer,
        timeObserverToken: Any,
        endObserver: NSObjectProtocol,
        itemStatusObservation: NSKeyValueObservation,
        timeControlObservation: NSKeyValueObservation
    ) {
        lock.lock()
        let oldStatus = self.itemStatusObservation
        let oldControl = self.timeControlObservation
        let oldEnd = self.endObserver
        let oldPlayer = self.observedPlayer
        let oldToken = self.timeObserverToken

        self.observedPlayer = player
        self.timeObserverToken = timeObserverToken
        self.endObserver = endObserver
        self.itemStatusObservation = itemStatusObservation
        self.timeControlObservation = timeControlObservation
        lock.unlock()

        Self.releaseResources(
            status: oldStatus,
            control: oldControl,
            endObserver: oldEnd,
            player: oldPlayer,
            token: oldToken
        )
    }

    func teardownActivePlayer() {
        lock.lock()
        let oldStatus = itemStatusObservation
        let oldControl = timeControlObservation
        let oldEnd = endObserver
        let oldPlayer = observedPlayer
        let oldToken = timeObserverToken

        itemStatusObservation = nil
        timeControlObservation = nil
        endObserver = nil
        observedPlayer = nil
        timeObserverToken = nil
        lock.unlock()

        Self.releaseResources(
            status: oldStatus,
            control: oldControl,
            endObserver: oldEnd,
            player: oldPlayer,
            token: oldToken
        )
    }

    func teardownAll() {
        lock.lock()
        let oldLoad = loadTask
        let oldPrefetch = prefetchTask
        let oldStatus = itemStatusObservation
        let oldControl = timeControlObservation
        let oldEnd = endObserver
        let oldPlayer = observedPlayer
        let oldToken = timeObserverToken

        loadTask = nil
        prefetchTask = nil
        itemStatusObservation = nil
        timeControlObservation = nil
        endObserver = nil
        observedPlayer = nil
        timeObserverToken = nil
        lock.unlock()

        oldLoad?.cancel()
        oldPrefetch?.cancel()
        Self.releaseResources(
            status: oldStatus,
            control: oldControl,
            endObserver: oldEnd,
            player: oldPlayer,
            token: oldToken
        )
    }

    private static func releaseResources(
        status: NSKeyValueObservation?,
        control: NSKeyValueObservation?,
        endObserver: NSObjectProtocol?,
        player: AVPlayer?,
        token: Any?
    ) {
        status?.invalidate()
        control?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        guard let player else { return }
        let cleanupBlock = {
            if let token {
                player.removeTimeObserver(token)
            }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        if Thread.isMainThread {
            cleanupBlock()
        } else {
            DispatchQueue.main.async(execute: cleanupBlock)
        }
    }
}
