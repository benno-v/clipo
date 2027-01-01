import SwiftUI

/// How the app looks: black, thin lines and plain type, like the screens of a spacecraft. Blue only
/// marks what is active. Red is for recording, green for ready and amber for a warning.
enum Theme {
    static let void = Color(red: 0.02, green: 0.024, blue: 0.031)
    static let deck = Color(red: 0.043, green: 0.051, blue: 0.067)
    static let raised = Color(red: 0.08, green: 0.092, blue: 0.116)
    static let white = Color(red: 0.941, green: 0.941, blue: 0.98)
    static let soft = Color(red: 0.62, green: 0.655, blue: 0.71)
    static let dim = Color(red: 0.43, green: 0.465, blue: 0.525)
    static let line = Color(red: 0.941, green: 0.941, blue: 0.98).opacity(0.13)
    static let edge = Color(red: 0.941, green: 0.941, blue: 0.98).opacity(0.26)
    static let ice = Color(red: 0.49, green: 0.78, blue: 1)
    static let red = Color(red: 1, green: 0.294, blue: 0.267)
    /// Dark enough for white words on it.
    static let redFill = Color(red: 0.84, green: 0.18, blue: 0.16)
    static let green = Color(red: 0.373, green: 0.878, blue: 0.627)
    static let amber = Color(red: 1, green: 0.722, blue: 0.302)

    /// Small and square, like the rest.
    static let corner: CGFloat = 4

    /// Numbers that matter, such as the time.
    static func digits(_ size: CGFloat) -> Font { .custom("DINAlternate-Bold", fixedSize: size) }
}

/// A thin line, across or down.
struct Hairline: View {
    var isUpright = false

    var body: some View {
        Rectangle().fill(Theme.line).frame(width: isUpright ? 1 : nil, height: isUpright ? nil : 1).accessibilityHidden(true)
    }
}

/// Small spaced capitals: the name of a group, or a state.
struct Caps: View {
    private let text: String
    private let colour: Color

    init(_ text: String, _ colour: Color = Theme.soft) {
        self.text = text
        self.colour = colour
    }

    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).tracking(1.6).textCase(.uppercase).foregroundStyle(colour).lineLimit(1)
    }
}

/// A light that says whether something is ready.
struct StatusLight: View {
    enum State { case ready, off, attention, recording }

    let name: String
    let state: State

    private var colour: Color {
        switch state {
        case .ready: Theme.green
        case .off: Theme.dim
        case .attention: Theme.amber
        case .recording: Theme.red
        }
    }

    private var words: String {
        switch state {
        case .ready: "ready"
        case .off: "off"
        case .attention: "needs you"
        case .recording: "recording"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(colour).frame(width: 6, height: 6).shadow(color: state == .off ? .clear : colour.opacity(0.8), radius: 3)
            Caps(name, state == .off ? Theme.dim : Theme.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(words)")
        .help("\(name): \(words)")
    }
}

/// A group in the side panel: its name, what belongs to it, and a thin line under it.
struct Block<Extra: View, Content: View>: View {
    private let title: String
    private let extra: Extra
    private let content: Content

    init(_ title: String, @ViewBuilder extra: () -> Extra, @ViewBuilder content: () -> Content) {
        self.title = title
        self.extra = extra()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Caps(title).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    extra
                }
                .frame(minHeight: 18)
                content
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            Hairline()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Block where Extra == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(title, extra: { EmptyView() }, content: content) }
}

/// One step of a short guide: words, or the button that does it.
struct GuideStep<Content: View>: View {
    private let number: Int
    private let content: Content

    init(_ number: Int, @ViewBuilder content: () -> Content) {
        self.number = number
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(Theme.digits(13)).foregroundStyle(Theme.ice)
                .frame(width: 22, height: 22).overlay(Circle().strokeBorder(Theme.ice.opacity(0.6)))
            content.fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension GuideStep where Content == Text {
    init(_ number: Int, _ text: String) { self.init(number) { Text(text) } }
}

/// Little corner marks around a picture, like the edges of a viewfinder.
struct CornerMarks: Shape {
    var length: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1, 1), (rect.minX, rect.maxY, 1, -1), (rect.maxX, rect.maxY, -1, -1)] {
            path.move(to: CGPoint(x: x + dx * length, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + dy * length))
        }
        return path
    }
}

extension View {
    /// The dark box with a thin edge that you type in or choose from.
    func field(isActive: Bool = false) -> some View {
        background(Theme.void, in: RoundedRectangle(cornerRadius: Theme.corner))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(isActive ? Theme.ice : Theme.edge))
    }

    /// Smaller words that explain something.
    func small(_ colour: Color = Theme.soft) -> some View { font(.system(size: 12)).foregroundStyle(colour).fixedSize(horizontal: false, vertical: true) }

    /// A menu that looks like whatever its label is.
    func plainMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden) }
}

/// Minutes and seconds, or hours too when it is that long. A broken file can say that it lasts for ever.
func clock(_ seconds: Double) -> String {
    let s = Int(min(max(0, seconds), 359_999).rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
