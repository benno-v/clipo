import AppKit
import AVFoundation
import SwiftUI

/// Shows the live camera picture in the recorder, cut to the bubble shape, with a thin white
/// edge and a soft shadow. Only a preview of the bubble metadata: nothing here is recorded.
struct WebcamBubbleView: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer
    var shape: WebcamBubbleSettings.Shape = .circle
    /// Flip left-right. The camera's own preview mirroring is switched off in `WebcamCapture`,
    /// so this shows exactly what the `mirror` metadata means.
    var mirror = false

    func makeNSView(context: Context) -> WebcamBubbleHostView {
        let view = WebcamBubbleHostView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: WebcamBubbleHostView, context: Context) {
        update(nsView)
    }

    private func update(_ view: WebcamBubbleHostView) {
        view.setVideoLayer(layer)
        view.shape = shape
        view.mirror = mirror
    }
}

final class WebcamBubbleHostView: NSView {
    private let clipLayer = CALayer()
    private(set) var videoLayer: CALayer?

    var shape: WebcamBubbleSettings.Shape = .circle {
        didSet { if shape != oldValue { needsLayout = true } }
    }
    var mirror = false {
        didSet { if mirror != oldValue { needsLayout = true } }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.45
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        clipLayer.masksToBounds = true
        clipLayer.backgroundColor = NSColor.black.cgColor
        clipLayer.borderColor = NSColor(white: 1, alpha: 0.85).cgColor
        layer?.addSublayer(clipLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func setVideoLayer(_ newLayer: CALayer) {
        guard newLayer !== videoLayer else { return }
        videoLayer?.removeFromSuperlayer()
        videoLayer = newLayer
        clipLayer.insertSublayer(newLayer, at: 0)
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rect = bounds
        let radius = WebcamLayout.cornerRadius(for: rect, shape: shape)
        clipLayer.frame = rect
        clipLayer.cornerRadius = radius
        clipLayer.borderWidth = max(1, min(rect.width, rect.height) * 0.012)
        layer?.shadowPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if let videoLayer {
            // Set bounds + position (not frame), because the layer may be flipped.
            videoLayer.setAffineTransform(mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
            videoLayer.bounds = CGRect(origin: .zero, size: rect.size)
            videoLayer.position = CGPoint(x: rect.midX, y: rect.midY)
        }
        CATransaction.commit()
    }
}
