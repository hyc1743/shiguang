import AVFoundation
import SwiftUI
import UIKit

/// UIView backed directly by AVPlayerLayer to avoid SwiftUI layout lag during paging animations.
final class VideoPlayerContainerView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        // Guaranteed by `layerClass`.
        layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Renders an AVPlayer full-bleed or aspect-fitted based on video orientation.
struct VideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?
    let videoGravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> VideoPlayerContainerView {
        let view = VideoPlayerContainerView()
        view.playerLayer.videoGravity = videoGravity
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: VideoPlayerContainerView, context: Context) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }

        CATransaction.commit()
    }

    static func dismantleUIView(_ uiView: VideoPlayerContainerView, coordinator: ()) {
        uiView.playerLayer.player = nil
    }

    /// Uses full-screen fill for tall portrait videos (e.g. 9:16, 2:3) and aspect-fit for wider or landscape clips.
    static func preferredGravity(for item: MediaItem, overrideAspectRatio: CGFloat? = nil) -> AVLayerVideoGravity {
        let ratio: CGFloat
        if let overrideAspectRatio, overrideAspectRatio.isFinite, overrideAspectRatio > 0 {
            ratio = overrideAspectRatio
        } else if item.pixelWidth > 0, item.pixelHeight > 0 {
            ratio = item.aspectRatio
        } else {
            return .resizeAspect
        }

        if ratio.isFinite && ratio > 0 && ratio <= 0.68 {
            return .resizeAspectFill
        }
        return .resizeAspect
    }
}
