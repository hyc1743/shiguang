import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto?
    let playToken: UUID?
    let onPlaybackEnded: (UUID) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPlaybackEnded: onPlaybackEnded)
    }

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.backgroundColor = .clear
        view.isMuted = false
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        context.coordinator.onPlaybackEnded = onPlaybackEnded

        if uiView.livePhoto !== livePhoto {
            // Detach delegate before stopping so programmatic stop never fires a stale end callback.
            uiView.delegate = nil
            uiView.stopPlayback()
            uiView.livePhoto = livePhoto
            context.coordinator.activeToken = nil
            uiView.delegate = context.coordinator
        }

        if let token = playToken,
           livePhoto != nil,
           context.coordinator.activeToken != token {
            uiView.delegate = nil
            uiView.stopPlayback()
            context.coordinator.activeToken = token
            uiView.delegate = context.coordinator
            uiView.startPlayback(with: .full)
        } else if playToken == nil && context.coordinator.activeToken != nil {
            uiView.delegate = nil
            uiView.stopPlayback()
            context.coordinator.activeToken = nil
            uiView.delegate = context.coordinator
        }
    }

    static func dismantleUIView(_ uiView: PHLivePhotoView, coordinator: Coordinator) {
        uiView.delegate = nil
        uiView.stopPlayback()
        uiView.livePhoto = nil
        coordinator.activeToken = nil
    }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var onPlaybackEnded: (UUID) -> Void
        var activeToken: UUID?

        init(onPlaybackEnded: @escaping (UUID) -> Void) {
            self.onPlaybackEnded = onPlaybackEnded
        }

        func livePhotoView(
            _ livePhotoView: PHLivePhotoView,
            didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle
        ) {
            guard let endedToken = activeToken else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeToken == endedToken else { return }
                self.activeToken = nil
                self.onPlaybackEnded(endedToken)
            }
        }
    }
}

struct LocalLiveVideoView: UIViewRepresentable {
    let videoURL: URL
    let playToken: UUID
    let useFillGravity: Bool
    let onPlaybackEnded: (UUID) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPlaybackEnded: onPlaybackEnded)
    }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = useFillGravity ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        context.coordinator.onPlaybackEnded = onPlaybackEnded
        uiView.playerLayer.videoGravity = useFillGravity ? .resizeAspectFill : .resizeAspect

        guard context.coordinator.activeToken != playToken || context.coordinator.activeURL != videoURL else {
            return
        }

        context.coordinator.cleanup()
        context.coordinator.activeToken = playToken
        context.coordinator.activeURL = videoURL

        AudioSessionService.configureAmbient()
        let item = AVPlayerItem(url: videoURL)
        let player = AVPlayer(playerItem: item)
        player.isMuted = false
        context.coordinator.player = player
        uiView.playerLayer.player = player

        let expectedToken = playToken
        context.coordinator.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak coordinator = context.coordinator] _ in
            guard let coordinator, coordinator.activeToken == expectedToken else { return }
            coordinator.cleanup()
            coordinator.onPlaybackEnded(expectedToken)
        }

        player.play()
    }

    static func dismantleUIView(_ uiView: PlayerLayerView, coordinator: Coordinator) {
        uiView.playerLayer.player = nil
        coordinator.cleanup()
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass {
            AVPlayerLayer.self
        }

        var playerLayer: AVPlayerLayer {
            guard let layer = self.layer as? AVPlayerLayer else {
                preconditionFailure("Expected AVPlayerLayer backing layer")
            }
            return layer
        }
    }

    final class Coordinator {
        var onPlaybackEnded: (UUID) -> Void
        var activeToken: UUID?
        var activeURL: URL?
        var player: AVPlayer?
        var endObserver: NSObjectProtocol?

        init(onPlaybackEnded: @escaping (UUID) -> Void) {
            self.onPlaybackEnded = onPlaybackEnded
        }

        func cleanup() {
            if let observer = endObserver {
                NotificationCenter.default.removeObserver(observer)
                endObserver = nil
            }
            player?.pause()
            player = nil
            activeToken = nil
            activeURL = nil
        }

        deinit {
            cleanup()
        }
    }
}
