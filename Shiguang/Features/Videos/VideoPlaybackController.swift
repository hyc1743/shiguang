import AVFoundation
import Combine
import CoreGraphics
import Foundation
import Photos

/// Manages a single active AVPlayer with deterministic teardown, seamless looping,
/// coalesced seeking, ambient audio configuration, interruption handling, and stale-request protection.
@MainActor
final class VideoPlaybackController: ObservableObject {
    @Published private(set) var activeAssetID: String?
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var loadFailed: Bool = false
    @Published private(set) var loadedWithoutNetwork: Bool = false
    @Published private(set) var isReadyToPlay: Bool = false
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isPausedByUser: Bool = false
    @Published private(set) var isMuted: Bool = false
    @Published private(set) var isScrubbing: Bool = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var activeDisplayAspectRatio: CGFloat? = nil

    private var generation: UInt64 = 0
    private var prefetchGeneration: UInt64 = 0
    private var activeLocalURL: URL? = nil
    private var prefetchedAssetID: String?
    private var prefetchedPlayerItem: AVPlayerItem?
    private var prefetchedAllowNetwork: Bool = true

    private nonisolated let cleanup = PlaybackCleanupBox()

    private var canAutoPlay: Bool = false
    private var isInterruptedByAudioSession: Bool = false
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
            isInterruptedByAudioSession = false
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

    /// Cancels an interrupted scrub gesture cleanly so playback state never freezes.
    func cancelScrubbing() {
        guard isScrubbing || wasPlayingBeforeScrub else { return }
        isScrubbing = false
        wasPlayingBeforeScrub = false
        pendingSeekTime = nil
    }

    /// Loads and plays the given video item (using `localURL` directly when provided for zero-network offline playback).
    func loadAndPlay(
        item: MediaItem,
        using photoService: PhotoLibraryService,
        localURL: URL? = nil,
        allowNetwork: Bool = true,
        forceReload: Bool = false
    ) {
        if !forceReload, activeAssetID == item.id, activeLocalURL == localURL, player != nil, !loadFailed {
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
        activeLocalURL = localURL
        activeDisplayAspectRatio = nil
        isLoading = true
        isBuffering = false
        loadFailed = false
        loadedWithoutNetwork = !allowNetwork
        isReadyToPlay = false
        isPlaying = false
        isPausedByUser = false
        isInterruptedByAudioSession = false
        isScrubbing = false
        wasPlayingBeforeScrub = false
        progress = 0
        currentTime = 0
        duration = Self.sanitizedSeconds(item.duration)
        isSeekInFlight = false
        pendingSeekTime = nil

        AudioSessionService.configureAmbient()

        // Fast offline path for Flight Mode local MP4/MOV files (zero PhotoKit/network call).
        if let localURL {
            guard FileManager.default.fileExists(atPath: localURL.path) else {
                isLoading = false
                isBuffering = false
                isReadyToPlay = false
                loadFailed = true
                loadedWithoutNetwork = false
                return
            }
            loadedWithoutNetwork = false
            let localItem = AVPlayerItem(url: localURL)
            installPlayer(with: localItem, expectedGeneration: currentGeneration, fallbackDuration: item.duration)
            return
        }

        // Consume prefetched AVPlayerItem if it matches this asset (never attach one item to two players).
        if !forceReload,
           prefetchedAssetID == item.id,
           let cachedItem = prefetchedPlayerItem,
           (prefetchedAllowNetwork == allowNetwork || !allowNetwork) {
            prefetchedAssetID = nil
            prefetchedPlayerItem = nil
            loadedWithoutNetwork = false
            installPlayer(with: cachedItem, expectedGeneration: currentGeneration, fallbackDuration: item.duration)
            return
        }

        let newLoadTask = Task { [weak self] in
            let fetchedItem = await photoService.requestPlayerItem(for: item.asset, allowNetwork: allowNetwork)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.generation == currentGeneration else { return }
                guard let fetchedItem else {
                    self.isLoading = false
                    self.isBuffering = false
                    self.isReadyToPlay = false
                    self.loadFailed = true
                    self.loadedWithoutNetwork = !allowNetwork
                    return
                }
                self.loadedWithoutNetwork = false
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
    func prefetchNext(
        item: MediaItem?,
        using photoService: PhotoLibraryService,
        localURL: URL? = nil,
        allowNetwork: Bool = true
    ) {
        prefetchGeneration &+= 1
        let currentPrefetchGen = prefetchGeneration
        cleanup.cancelPrefetchTask()

        guard let item, localURL == nil else {
            prefetchedAssetID = nil
            prefetchedPlayerItem = nil
            return
        }

        if prefetchedAssetID == item.id && prefetchedPlayerItem != nil && prefetchedAllowNetwork == allowNetwork {
            return
        }
        if activeAssetID == item.id {
            return
        }

        prefetchedAssetID = nil
        prefetchedPlayerItem = nil

        let newPrefetchTask = Task { [weak self] in
            let fetchedItem = await photoService.requestPlayerItem(for: item.asset, allowNetwork: allowNetwork)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.prefetchGeneration == currentPrefetchGen else { return }
                guard self.activeAssetID != item.id else { return }
                self.prefetchedAssetID = item.id
                self.prefetchedPlayerItem = fetchedItem
                self.prefetchedAllowNetwork = allowNetwork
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
        activeLocalURL = nil
        activeDisplayAspectRatio = nil
        isLoading = false
        isBuffering = false
        loadFailed = false
        loadedWithoutNetwork = false
        isReadyToPlay = false
        isPlaying = false
        isPausedByUser = false
        isInterruptedByAudioSession = false
        isScrubbing = false
        wasPlayingBeforeScrub = false
        progress = 0
        currentTime = 0
        duration = 0
        isSeekInFlight = false
        pendingSeekTime = nil
    }

    // MARK: - Scrubbing

    func beginScrubbing() {
        guard player != nil, !loadFailed, duration.isFinite, duration > 0 else { return }
        if !isScrubbing {
            wasPlayingBeforeScrub = canAutoPlay && !isPausedByUser && !isInterruptedByAudioSession
            isScrubbing = true
            pausePlayerOnly()
        }
    }

    func updateScrubbing(progress newProgress: Double) {
        guard player != nil, !loadFailed, duration.isFinite, duration > 0, newProgress.isFinite else { return }
        let clamped = min(max(newProgress, 0), 1)
        let seconds = clamped * duration
        guard seconds.isFinite, seconds >= 0 else { return }
        progress = clamped
        currentTime = seconds
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        guard target.isNumeric else { return }
        enqueueSeek(to: target, resumeOnFinish: false)
    }

    func endScrubbing(finalProgress: Double) {
        guard duration.isFinite, duration > 0 else {
            isScrubbing = false
            wasPlayingBeforeScrub = false
            pendingSeekTime = nil
            return
        }
        let safeInput = finalProgress.isFinite ? finalProgress : (progress.isFinite ? progress : 0)
        let clamped = min(max(safeInput, 0), 1)
        let seconds = clamped * duration
        guard seconds.isFinite, seconds >= 0 else {
            isScrubbing = false
            wasPlayingBeforeScrub = false
            pendingSeekTime = nil
            return
        }

        progress = clamped
        currentTime = seconds
        let shouldResume = wasPlayingBeforeScrub
        isScrubbing = false
        wasPlayingBeforeScrub = false

        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        pendingSeekTime = nil
        guard target.isNumeric, let player, !loadFailed else { return }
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
                if shouldResume && finished && self.canAutoPlay && !self.isPausedByUser && !self.isInterruptedByAudioSession && !self.isScrubbing && !self.loadFailed {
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

        let validFallback = Self.sanitizedSeconds(fallbackDuration)
        if validFallback > 0 {
            duration = validFallback
        }

        // Observe item status (readyToPlay / failed).
        let statusObservation = playerItem.observe(\.status, options: [.initial, .new]) { [weak self, weak newPlayer] item, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      self.player === newPlayer else { return }

                switch item.status {
                case .readyToPlay:
                    if let seconds = Self.sanitizedDuration(from: item.duration) {
                        self.duration = seconds
                    }
                    self.isReadyToPlay = true
                    self.isLoading = false
                    self.loadFailed = false
                    self.resolveDisplayAspectRatio(for: item, expectedGeneration: expectedGeneration)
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
                    self.isBuffering = self.canAutoPlay && !self.isPausedByUser && !self.isInterruptedByAudioSession && !self.isScrubbing
                case .paused:
                    self.isBuffering = false
                    self.isPlaying = false
                @unknown default:
                    break
                }
            }
        }

        // Observe end-of-item for seamless looping (guarded against corrupt/0s clips and scrub seeks).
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
                      !self.isInterruptedByAudioSession,
                      !self.isScrubbing,
                      !self.loadFailed else { return }

                let itemDuration = Self.sanitizedDuration(from: currentPlayer.currentItem?.duration ?? .invalid) ?? self.duration
                guard itemDuration.isFinite, itemDuration >= 0.1 else {
                    self.isPlaying = false
                    return
                }

                self.pendingSeekTime = nil
                self.seekGeneration &+= 1
                let loopSeekGen = self.seekGeneration
                self.isSeekInFlight = true

                currentPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                    Task { @MainActor [weak self] in
                        guard let self,
                              self.generation == expectedGeneration,
                              self.seekGeneration == loopSeekGen else { return }
                        self.isSeekInFlight = false
                        guard finished,
                              self.canAutoPlay,
                              !self.isPausedByUser,
                              !self.isInterruptedByAudioSession,
                              !self.isScrubbing,
                              !self.loadFailed else { return }
                        AudioSessionService.configureAmbient()
                        self.player?.isMuted = self.isMuted
                        self.player?.play()
                        self.isPlaying = true
                    }
                }
            }
        }

        // Observe mid-stream playback failure (e.g. cellular drop on iCloud stream).
        let itemFailedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self, weak newPlayer] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      self.player === newPlayer else { return }
                self.isLoading = false
                self.isBuffering = false
                self.isPlaying = false
                self.loadFailed = true
            }
        }

        // Observe audio session interruptions (phone call, alarm, Siri).
        let audioInterruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self, weak newPlayer] notification in
            let userInfo = notification.userInfo
            let rawType = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt

            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == expectedGeneration,
                      self.player === newPlayer,
                      let rawType,
                      let interruptionType = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

                switch interruptionType {
                case .began:
                    self.isInterruptedByAudioSession = true
                    self.pausePlayerOnly()
                case .ended:
                    self.isInterruptedByAudioSession = false
                    let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions ?? 0)
                    if options.contains(.shouldResume) {
                        self.resumeIfAppropriate()
                    }
                @unknown default:
                    break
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
                      !self.isSeekInFlight,
                      time.isNumeric else { return }

                let seconds = time.seconds
                guard seconds.isFinite && seconds >= 0 else { return }
                self.currentTime = seconds

                if let itemTime = newPlayer?.currentItem?.duration,
                   let itemSeconds = Self.sanitizedDuration(from: itemTime) {
                    self.duration = itemSeconds
                }
                if self.duration.isFinite && self.duration > 0 {
                    let ratio = seconds / self.duration
                    if ratio.isFinite {
                        self.progress = min(max(ratio, 0), 1)
                    }
                }
            }
        }

        cleanup.storePlayerResources(
            player: newPlayer,
            timeObserverToken: periodicToken,
            endObserver: itemEndObserver,
            failedToEndObserver: itemFailedObserver,
            interruptionObserver: audioInterruptionObserver,
            itemStatusObservation: statusObservation,
            timeControlObservation: controlObservation
        )

        if canAutoPlay && !isPausedByUser && !isInterruptedByAudioSession && !isScrubbing {
            AudioSessionService.configureAmbient()
            newPlayer.isMuted = isMuted
            newPlayer.play()
        }
    }

    private func resolveDisplayAspectRatio(for item: AVPlayerItem, expectedGeneration: UInt64) {
        let asset = item.asset
        let aspectTask = Task { [weak self] in
            guard let tracks = try? await asset.loadTracks(withMediaType: .video),
                  let track = tracks.first,
                  let naturalSize = try? await track.load(.naturalSize),
                  let transform = try? await track.load(.preferredTransform),
                  !Task.isCancelled else { return }

            let transformed = naturalSize.applying(transform)
            let w = abs(transformed.width)
            let h = abs(transformed.height)
            guard w.isFinite, h.isFinite, w > 0, h > 0 else { return }
            let ratio = w / h
            guard ratio.isFinite, ratio > 0 else { return }

            await MainActor.run {
                guard let self, self.generation == expectedGeneration else { return }
                self.activeDisplayAspectRatio = ratio
            }
        }
        cleanup.setAspectTask(aspectTask)
    }

    private func resumeIfAppropriate() {
        guard canAutoPlay, !isPausedByUser, !isInterruptedByAudioSession, !isScrubbing, !loadFailed, let player else { return }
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
        guard target.isNumeric, let player, !loadFailed else { return }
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
                } else if resumeOnFinish && self.canAutoPlay && !self.isPausedByUser && !self.isInterruptedByAudioSession && !self.isScrubbing && !self.loadFailed {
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

    private static func sanitizedSeconds(_ value: TimeInterval) -> TimeInterval {
        guard value.isFinite, value > 0 else { return 0 }
        return value
    }

    private static func sanitizedDuration(from time: CMTime) -> TimeInterval? {
        guard time.isNumeric else { return nil }
        let seconds = time.seconds
        guard seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }
}

/// Non-isolated lock-protected box so `VideoPlaybackController.deinit` can release
/// tasks, observers, and the player without reading `@MainActor`-isolated properties.
private final class PlaybackCleanupBox {
    private let lock = NSLock()
    private var loadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var aspectTask: Task<Void, Never>?
    private var timeObserverToken: Any?
    private weak var observedPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var failedToEndObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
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

    func setAspectTask(_ task: Task<Void, Never>?) {
        lock.lock()
        let previous = aspectTask
        aspectTask = task
        lock.unlock()
        previous?.cancel()
    }

    func storePlayerResources(
        player: AVPlayer,
        timeObserverToken: Any,
        endObserver: NSObjectProtocol,
        failedToEndObserver: NSObjectProtocol,
        interruptionObserver: NSObjectProtocol,
        itemStatusObservation: NSKeyValueObservation,
        timeControlObservation: NSKeyValueObservation
    ) {
        lock.lock()
        let oldStatus = self.itemStatusObservation
        let oldControl = self.timeControlObservation
        let oldEnd = self.endObserver
        let oldFailed = self.failedToEndObserver
        let oldInterruption = self.interruptionObserver
        let oldPlayer = self.observedPlayer
        let oldToken = self.timeObserverToken

        self.observedPlayer = player
        self.timeObserverToken = timeObserverToken
        self.endObserver = endObserver
        self.failedToEndObserver = failedToEndObserver
        self.interruptionObserver = interruptionObserver
        self.itemStatusObservation = itemStatusObservation
        self.timeControlObservation = timeControlObservation
        lock.unlock()

        Self.releaseResources(
            status: oldStatus,
            control: oldControl,
            endObserver: oldEnd,
            failedToEndObserver: oldFailed,
            interruptionObserver: oldInterruption,
            player: oldPlayer,
            token: oldToken
        )
    }

    func teardownActivePlayer() {
        lock.lock()
        let oldAspect = aspectTask
        let oldStatus = itemStatusObservation
        let oldControl = timeControlObservation
        let oldEnd = endObserver
        let oldFailed = failedToEndObserver
        let oldInterruption = interruptionObserver
        let oldPlayer = observedPlayer
        let oldToken = timeObserverToken

        aspectTask = nil
        itemStatusObservation = nil
        timeControlObservation = nil
        endObserver = nil
        failedToEndObserver = nil
        interruptionObserver = nil
        observedPlayer = nil
        timeObserverToken = nil
        lock.unlock()

        oldAspect?.cancel()
        Self.releaseResources(
            status: oldStatus,
            control: oldControl,
            endObserver: oldEnd,
            failedToEndObserver: oldFailed,
            interruptionObserver: oldInterruption,
            player: oldPlayer,
            token: oldToken
        )
    }

    func teardownAll() {
        lock.lock()
        let oldLoad = loadTask
        let oldPrefetch = prefetchTask
        let oldAspect = aspectTask
        let oldStatus = itemStatusObservation
        let oldControl = timeControlObservation
        let oldEnd = endObserver
        let oldFailed = failedToEndObserver
        let oldInterruption = interruptionObserver
        let oldPlayer = observedPlayer
        let oldToken = timeObserverToken

        loadTask = nil
        prefetchTask = nil
        aspectTask = nil
        itemStatusObservation = nil
        timeControlObservation = nil
        endObserver = nil
        failedToEndObserver = nil
        interruptionObserver = nil
        observedPlayer = nil
        timeObserverToken = nil
        lock.unlock()

        oldLoad?.cancel()
        oldPrefetch?.cancel()
        oldAspect?.cancel()
        Self.releaseResources(
            status: oldStatus,
            control: oldControl,
            endObserver: oldEnd,
            failedToEndObserver: oldFailed,
            interruptionObserver: oldInterruption,
            player: oldPlayer,
            token: oldToken
        )
    }

    private static func releaseResources(
        status: NSKeyValueObservation?,
        control: NSKeyValueObservation?,
        endObserver: NSObjectProtocol?,
        failedToEndObserver: NSObjectProtocol?,
        interruptionObserver: NSObjectProtocol?,
        player: AVPlayer?,
        token: Any?
    ) {
        status?.invalidate()
        control?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let failedToEndObserver {
            NotificationCenter.default.removeObserver(failedToEndObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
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
