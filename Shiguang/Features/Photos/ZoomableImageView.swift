import SwiftUI
import UIKit

struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage?
    let imageID: String
    let onSingleTap: () -> Void
    let onDismissDragChanged: (CGFloat) -> Void
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onSingleTap: onSingleTap,
            onDismissDragChanged: onDismissDragChanged,
            onDismiss: onDismiss
        )
    }

    func makeUIView(context: Context) -> ZoomableScrollView {
        let scrollView = ZoomableScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 5.0
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        scrollView.backgroundColor = .clear

        let imageView = scrollView.zoomImageView
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .clear
        imageView.isUserInteractionEnabled = true

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleTap)
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        let dismissPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDismissPan(_:))
        )
        dismissPan.delegate = context.coordinator
        scrollView.addGestureRecognizer(dismissPan)
        context.coordinator.dismissPanGesture = dismissPan
        context.coordinator.scrollView = scrollView

        return scrollView
    }

    func updateUIView(_ uiView: ZoomableScrollView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDismissDragChanged = onDismissDragChanged
        context.coordinator.onDismiss = onDismiss

        let didChangeID = context.coordinator.currentImageID != imageID
        context.coordinator.currentImageID = imageID

        if uiView.zoomImageView.image !== image {
            uiView.zoomImageView.image = image
        }

        if didChangeID {
            uiView.setZoomScale(1.0, animated: false)
            uiView.contentOffset = .zero
            uiView.resetImageFrame()
        }
    }

    static func dismantleUIView(_ uiView: ZoomableScrollView, coordinator: Coordinator) {
        uiView.delegate = nil
        uiView.zoomImageView.image = nil
        coordinator.scrollView = nil
        coordinator.dismissPanGesture = nil
    }

    final class ZoomableScrollView: UIScrollView {
        let zoomImageView = UIImageView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(zoomImageView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if zoomScale <= 1.01 && zoomImageView.frame.size != bounds.size {
                resetImageFrame()
            }
        }

        func resetImageFrame() {
            contentInset = .zero
            zoomImageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var onSingleTap: () -> Void
        var onDismissDragChanged: (CGFloat) -> Void
        var onDismiss: () -> Void
        var currentImageID: String = ""
        weak var scrollView: ZoomableScrollView?
        weak var dismissPanGesture: UIPanGestureRecognizer?

        init(
            onSingleTap: @escaping () -> Void,
            onDismissDragChanged: @escaping (CGFloat) -> Void,
            onDismiss: @escaping () -> Void
        ) {
            self.onSingleTap = onSingleTap
            self.onDismissDragChanged = onDismissDragChanged
            self.onDismiss = onDismiss
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? ZoomableScrollView)?.zoomImageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let zoomScroll = scrollView as? ZoomableScrollView else { return }
            let boundsSize = zoomScroll.bounds.size
            let contentFrame = zoomScroll.zoomImageView.frame
            let offsetX = max((boundsSize.width - contentFrame.width) * 0.5, 0)
            let offsetY = max((boundsSize.height - contentFrame.height) * 0.5, 0)
            zoomScroll.contentInset = UIEdgeInsets(
                top: offsetY,
                left: offsetX,
                bottom: offsetY,
                right: offsetX
            )
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let targetScale: CGFloat = 2.5
                let point = gesture.location(in: scrollView.zoomImageView)
                let width = scrollView.bounds.width / targetScale
                let height = scrollView.bounds.height / targetScale
                let zoomRect = CGRect(
                    x: point.x - width * 0.5,
                    y: point.y - height * 0.5,
                    width: width,
                    height: height
                )
                scrollView.zoom(to: zoomRect, animated: true)
            }
        }

        @objc func handleDismissPan(_ gesture: UIPanGestureRecognizer) {
            let referenceView = gesture.view?.superview ?? gesture.view
            let translation = gesture.translation(in: referenceView)
            let velocity = gesture.velocity(in: referenceView)

            switch gesture.state {
            case .changed:
                let clamped = max(0, translation.y)
                onDismissDragChanged(clamped)
            case .ended:
                if translation.y > 110 || velocity.y > 700 {
                    onDismiss()
                } else {
                    onDismissDragChanged(0)
                }
            case .cancelled, .failed:
                onDismissDragChanged(0)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === dismissPanGesture,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let scrollView else {
                return true
            }
            guard scrollView.zoomScale <= 1.02 else { return false }
            let referenceView = scrollView.superview ?? scrollView
            let velocity = pan.velocity(in: referenceView)
            return velocity.y > 0 && abs(velocity.y) > abs(velocity.x) * 1.15
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === dismissPanGesture {
                return false
            }
            return false
        }
    }
}
