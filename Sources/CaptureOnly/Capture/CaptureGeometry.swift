import CoreGraphics

/// Where the captured display is and how big the video is, so mouse positions
/// can be turned into positions on the video.
struct CaptureGeometry: Sendable {
    let displayID: CGDirectDisplayID
    /// The display's rectangle in global screen coordinates (points, origin at the
    /// top-left of the main display, y down). Same space as `CGEvent.location`.
    let displayFrame: CGRect
    /// Pixels per point (2 on Retina).
    let pointPixelScale: Double
    let videoWidth: Int
    let videoHeight: Int
}
