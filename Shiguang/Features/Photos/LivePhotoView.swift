import PhotosUI
import SwiftUI

struct LivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto?
    let playToken: UUID?
    let onPlaybackEnded: () -> Void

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
            uiView.stopPlayback()
            uiView.livePhoto = livePhoto
            context.coordinator.lastPlayToken = nil
        }

        if let token = playToken,
           livePhoto != nil,
           context.coordinator.lastPlayToken != token {
            context.coordinator.lastPlayToken = token
            uiView.stopPlayback()
            uiView.startPlayback(with: .full)
        } else if playToken == nil && context.coordinator.lastPlayToken != nil {
            context.coordinator.lastPlayToken = nil
            uiView.stopPlayback()
        }
    }

    static func dismantleUIView(_ uiView: PHLivePhotoView, coordinator: Coordinator) {
        uiView.stopPlayback()
        uiView.delegate = nil
        uiView.livePhoto = nil
        coordinator.lastPlayToken = nil
    }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var onPlaybackEnded: () -> Void
        var lastPlayToken: UUID?

        init(onPlaybackEnded: @escaping () -> Void) {
            self.onPlaybackEnded = onPlaybackEnded
        }

        func livePhotoView(
            _ livePhotoView: PHLivePhotoView,
            didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle
        ) {
            DispatchQueue.main.async { [weak self] in
                self?.lastPlayToken = nil
                self?.onPlaybackEnded()
            }
        }
    }
}
