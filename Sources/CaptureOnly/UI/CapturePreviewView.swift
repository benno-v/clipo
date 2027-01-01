import AppKit
import SwiftUI

/// Shows the live screen picture from the capture engine's preview layer.
struct CapturePreviewView: NSViewRepresentable {
    let layer: CALayer

    func makeNSView(context: Context) -> PreviewHostView {
        PreviewHostView(displayLayer: layer)
    }

    func updateNSView(_ nsView: PreviewHostView, context: Context) {}
}

final class PreviewHostView: NSView {
    private let displayLayer: CALayer

    init(displayLayer: CALayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(Theme.deck).cgColor
        layer?.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}
