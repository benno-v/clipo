import SwiftUI

/// A small picture of a recording: the screen, with your face in the corner.
struct RecordingPicture: View {
    let look: RecordingLook
    var width: CGFloat = 132

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let screen = look.screen { Image(decorative: screen, scale: 1).resizable().scaledToFill() } else { Theme.raised }
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            if let face = look.face {
                Image(decorative: face, scale: 1).resizable().scaledToFill()
                    .frame(width: width * 0.29, height: width * 0.21)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.void.opacity(0.6)))
                    .padding(width * 0.04)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small picture of a finished video, in its own shape. A short takes as much room as a wide one,
/// so the names in a list line up.
struct VideoPicture: View {
    let look: RecordingLook
    let format: VideoFormat

    var body: some View {
        Group {
            if let picture = look.screen { Image(decorative: picture, scale: 1).resizable().scaledToFill() } else { Theme.raised }
        }
        .frame(width: format == .wide ? 107 : 34, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .frame(width: 107)
        .background(Theme.deck, in: RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}
