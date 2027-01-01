import SwiftUI

/// The one main action on a screen: solid white. Red for recording.
struct CommandButton: ButtonStyle {
    var fill = Theme.white
    var ink = Theme.void

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, fill: fill, ink: ink) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let fill: Color
        let ink: Color
        @Environment(\.isEnabled) private var isEnabled
        @State private var isUnderPointer = false

        var body: some View {
            configuration.label
                .font(.system(size: 11.5, weight: .bold)).tracking(0.8).textCase(.uppercase).lineLimit(1)
                .foregroundStyle(isEnabled ? ink : Theme.dim)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(isEnabled ? fill.opacity(configuration.isPressed ? 0.7 : (isUnderPointer ? 0.86 : 1)) : Theme.raised,
                            in: RoundedRectangle(cornerRadius: Theme.corner))
                .contentShape(Rectangle())
                .fixedSize()
                .onHover { isUnderPointer = $0 }
        }
    }
}

/// Every other action: a thin outline.
struct LineButton: ButtonStyle {
    var ink = Theme.white
    /// As wide as it is high, for a sign instead of words.
    var isSquare = false
    var isWide = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, ink: ink, isSquare: isSquare, isWide: isWide) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let ink: Color
        let isSquare: Bool
        let isWide: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isUnderPointer = false

        var body: some View {
            configuration.label
                .font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                .foregroundStyle(ink)
                .padding(.horizontal, isSquare ? 0 : 11)
                .frame(maxWidth: isWide ? .infinity : nil)
                .frame(width: isSquare ? 28 : nil, height: 28)
                .background(Theme.white.opacity(configuration.isPressed ? 0.2 : (isUnderPointer && isEnabled ? 0.12 : 0.04)), in: RoundedRectangle(cornerRadius: Theme.corner))
                .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(ink == Theme.white ? Theme.edge : ink.opacity(0.5)))
                .opacity(isEnabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { isUnderPointer = $0 }
        }
    }
}

/// White when it is the one to press next, an outline when it isn't.
struct NextButton: View {
    private let name: String
    private let isNext: Bool
    private let action: () -> Void

    init(_ name: String, isNext: Bool, action: @escaping () -> Void) {
        self.name = name
        self.isNext = isNext
        self.action = action
    }

    var body: some View {
        if isNext { Button(name, action: action).buttonStyle(CommandButton()) } else { Button(name, action: action).buttonStyle(LineButton()) }
    }
}

/// An on/off switch at the end of its row. Blue when it is on. macOS 26 leaves the app's colour out of its own.
struct LineSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(configuration.isOn ? Theme.ice : Theme.white.opacity(0.18))
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? Theme.void : Theme.white).padding(2.5)
                    }
                    .frame(width: 34, height: 19)
                    .animation(.easeOut(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// How far something is. macOS 26 leaves the app's colour out of its own.
struct LineProgress: View {
    let done: Double

    var body: some View {
        Rectangle().fill(Theme.edge)
            .overlay(alignment: .leading) {
                GeometryReader { bar in Rectangle().fill(Theme.ice).frame(width: bar.size.width * min(max(done, 0), 1)) }
            }
            .frame(height: 3)
            .animation(.linear(duration: 0.2), value: done)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue("\(Int(done * 100))%")
    }
}

/// A thin slider. The new value counts once you let go.
struct Fader: View {
    let name: String
    let value: Double
    let range: ClosedRange<Double>
    let set: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        GeometryReader { bar in
            let share = ((dragged ?? value) - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.edge).frame(height: 2)
                Rectangle().fill(Theme.ice).frame(width: bar.size.width * share, height: 2)
                RoundedRectangle(cornerRadius: 1).fill(Theme.white).frame(width: 4, height: 15).offset(x: (bar.size.width - 4) * share)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragged = value(at: $0.location.x, of: bar.size.width) }
                .onEnded {
                    set(value(at: $0.location.x, of: bar.size.width))
                    dragged = nil
                })
        }
        .frame(height: 22)
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: { set($0) }), in: range) { Text(name) } }
        .help(name)
    }

    private func value(at x: CGFloat, of width: CGFloat) -> Double {
        range.lowerBound + min(max(x / max(width, 1), 0), 1) * (range.upperBound - range.lowerBound)
    }
}

/// A choice between a few things, next to each other.
struct Choices<Value: Hashable>: View {
    struct Option: Identifiable {
        var id: Value
        var name: String
    }

    private let name: String
    private let options: [Option]
    private let now: Value
    private let pick: (Value) -> Void

    init(_ name: String, _ options: [(Value, String)], now: Value, pick: @escaping (Value) -> Void) {
        self.name = name
        self.options = options.map { Option(id: $0.0, name: $0.1) }
        self.now = now
        self.pick = pick
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isOn = option.id == now
                Button { pick(option.id) } label: {
                    Text(option.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(isOn ? Theme.ice : Theme.soft)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(isOn ? Theme.ice.opacity(0.15) : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                if option.id != options.last?.id { Hairline(isUpright: true) }
            }
        }
        .frame(height: 28)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Names next to each other, with a line under the one you are on.
struct Tabs<Value: Hashable>: View {
    private let all: [Value]
    private let now: Value
    private let name: (Value) -> String
    private let go: (Value) -> Void

    init(_ all: [Value], now: Value, name: @escaping (Value) -> String, go: @escaping (Value) -> Void) {
        self.all = all
        self.now = now
        self.name = name
        self.go = go
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.self) { item in
                Button { go(item) } label: {
                    Caps(name(item), item == now ? Theme.white : Theme.soft)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .bottom) { if item == now { Rectangle().fill(Theme.ice).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == now ? .isSelected : [])
            }
        }
        .frame(height: 40)
    }
}

/// The colours that your words can have, as dots.
struct AccentDots: View {
    let now: Look.Accent
    let pick: (Look.Accent) -> Void

    var body: some View {
        HStack(spacing: 16) {
            ForEach(Look.Accent.allCases) { accent in
                let isOn = accent == now, rgb = accent.rgb
                Button { pick(accent) } label: {
                    Circle().fill(Color(red: rgb.0, green: rgb.1, blue: rgb.2)).frame(width: 20, height: 20)
                        .padding(4)
                        .overlay { if isOn { Circle().strokeBorder(Theme.white, lineWidth: 1.5) } }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(accent.name).accessibilityLabel(accent.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// What a menu looks like while it is closed: the choice, in a field.
struct MenuFace: View {
    let text: String
    var height: CGFloat = 32

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.soft)
        }
        .padding(.horizontal, 11)
        .frame(height: height)
        .field()
        .contentShape(Rectangle())
    }
}

/// A text field that saves by itself: when you stop typing, press Return or go somewhere else.
struct SavingField: View {
    private let prompt: String
    private let text: String
    private let lines: Int
    private let save: (String) -> Void
    @State private var draft: String
    @FocusState private var isActive: Bool

    init(_ prompt: String, text: String, lines: Int = 1, save: @escaping (String) -> Void) {
        self.prompt = prompt
        self.text = text
        self.lines = lines
        self.save = save
        _draft = State(initialValue: text)
    }

    var body: some View {
        TextField(prompt, text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...max(lines, 1))
            .focused($isActive)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .field(isActive: isActive)
            .onSubmit(done)
            .onChange(of: isActive) { _, now in if !now { done() } }
            .onChange(of: text) { _, new in if !isActive { draft = new } }
            .onDisappear(perform: done)
            .task(id: draft) {
                try? await Task.sleep(for: .milliseconds(800))
                if !Task.isCancelled { done() }
            }
            .accessibilityLabel(prompt)
    }

    private func done() { if draft != text { save(draft) } }
}

/// Something to tell you, with a way to close it.
struct ProblemNote: View {
    let text: String
    var action: (name: String, run: () -> Void)?
    var close: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 12, weight: .semibold)).padding(.top, 2)
            VStack(alignment: .leading, spacing: 9) {
                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let action { Button(action.name, action: action.run).buttonStyle(LineButton()) }
            }
            Spacer(minLength: 0)
            if let close {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).padding(4).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close this message")
            }
        }
        .foregroundStyle(Theme.amber)
        .padding(12)
        .background(Theme.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.corner))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.amber.opacity(0.4)))
    }
}

/// Lays views out in a row and goes on to the next line when the row is full, so none is cut off.
struct WrappingRow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let spots = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var at = CGPoint.zero
        var rowHeight: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            // Half a point of room, because the width can come back rounded.
            if at.x > 0, at.x + size.width > width + 0.5 {
                at = CGPoint(x: 0, y: at.y + rowHeight + spacing)
                rowHeight = 0
            }
            defer {
                at.x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return CGRect(origin: at, size: size)
        }
    }
}
