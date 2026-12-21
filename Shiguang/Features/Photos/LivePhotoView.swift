import PhotosUI
import SwiftUI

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
