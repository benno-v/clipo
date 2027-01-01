import CoreGraphics
import Foundation

/// Where everything sits in the picture at one moment, for both shapes of video. Points of the
/// finished frame, with (0, 0) at the top left. Between two shots the picture glides from one
/// arrangement to the next, so your face moves into the corner instead of jumping there.
struct Stage: Sendable, Equatable {
    /// The part of the frame that the screen is seen through.
    var pane: CGRect
    /// Room around the whole screen inside the pane.
    var margin = 0.0
    /// Moves the whole screen down in the pane, where there is room for that.
    var lower = 0.0
    var face: CGRect
    /// How round the corners of your picture are.
    var round = 0.0
    /// 1 when your face is there, 0 when it isn't.
    var shown = 1.0
    /// The middle of the captions: clear of your face and of what you are showing.
    var caption: CGPoint
    /// The widest that captions can be here.
    var captionWidth: Double

    /// How long a glide takes.
    static let glide = 0.5

    static func of(_ shot: RenderShot, in format: VideoFormat) -> Stage {
        var stage = format == .wide ? wide(shot) : tall(shot)
        // A drawn picture that fills the frame keeps the same place free, whatever is behind it.
        if shot.graphic != nil, !shot.isBeside {
            stage.caption = format == .wide ? CGPoint(x: 960, y: 982) : CGPoint(x: 540, y: 1480)
            stage.captionWidth = format == .wide ? 1300 : 900
        }
        return stage
    }

    /// Your face moves over to make room for the title that a video opens with.
    static func card(_ format: VideoFormat) -> Stage {
        format == .wide
            ? Stage(pane: CGRect(x: 0, y: 0, width: 1920, height: 1080), margin: 32, face: CGRect(x: 820, y: 0, width: 1100, height: 1080),
                    caption: CGPoint(x: 1370, y: 982), captionWidth: 900)
            : Stage(pane: CGRect(x: 0, y: -1152, width: 1080, height: 1152), margin: 24, lower: 60, face: CGRect(x: 0, y: 720, width: 1080, height: 1200),
                    caption: CGPoint(x: 540, y: 724), captionWidth: 900)
    }

    private static func wide(_ shot: RenderShot) -> Stage {
        let all = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let box = CGRect(x: shot.boxOnLeft ? 40 : 1472, y: 732, width: 408, height: 308)
        var stage = Stage(pane: all, margin: 32, face: box, round: 24, shown: 0, caption: CGPoint(x: 960, y: 982), captionWidth: 960)
        if shot.isCovered {
            stage.margin = 0
            stage.captionWidth = 1300
            return stage
        }
        guard shot.hasFace else { return stage }
        switch shot.layout {
        case .alone: break
        case .screen: stage.shown = 1
        case .face:
            stage = Stage(pane: all, margin: 32, face: all, round: 0, caption: CGPoint(x: 960, y: 982), captionWidth: 1300)
        case .split:
            stage = Stage(pane: CGRect(x: 0, y: 0, width: 1236, height: 1080), margin: 48, face: CGRect(x: 1236, y: 48, width: 636, height: 984),
                          round: 28, caption: CGPoint(x: 618, y: 982), captionWidth: 1020)
        }
        return stage
    }

    /// Nothing that matters goes at the very top or bottom, where YouTube puts its own buttons.
    private static func tall(_ shot: RenderShot) -> Stage {
        let all = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let box = CGRect(x: 330, y: 1432, width: 420, height: 340)
        if shot.isCovered {
            return Stage(pane: all, face: box, round: 44, shown: 0, caption: CGPoint(x: 540, y: 1480), captionWidth: 900)
        }
        let alone = Stage(pane: CGRect(x: 0, y: 300, width: 1080, height: 1140), margin: 24, face: box, round: 44, shown: 0,
                          caption: CGPoint(x: 540, y: 1540), captionWidth: 900)
        guard shot.hasFace else { return alone }
        switch shot.layout {
        case .alone: return alone
        case .screen:
            return Stage(pane: CGRect(x: 0, y: 110, width: 1080, height: 1140), margin: 24, face: box, round: 44,
                         caption: CGPoint(x: 540, y: 1342), captionWidth: 900)
        case .face:
            // The screen waits just above the picture, so it can slide in.
            return Stage(pane: CGRect(x: 0, y: -1152, width: 1080, height: 1152), margin: 24, lower: 60, face: all,
                         caption: CGPoint(x: 540, y: 1480), captionWidth: 900)
        case .split:
            // The title sits above the screen, and the caption on the line below it.
            return Stage(pane: CGRect(x: 0, y: 0, width: 1080, height: 1152), margin: 24, lower: 60,
                         face: CGRect(x: 0, y: 1156, width: 1080, height: 764), caption: CGPoint(x: 540, y: 1152), captionWidth: 900)
        }
    }

    /// Part of the way from one arrangement to another.
    static func between(_ a: Stage, _ b: Stage, _ p: Double) -> Stage {
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * p }
        func mix(_ x: CGRect, _ y: CGRect) -> CGRect {
            CGRect(x: mix(x.minX, y.minX), y: mix(x.minY, y.minY), width: mix(x.width, y.width), height: mix(x.height, y.height))
        }
        // A face that comes or goes does so in its place.
        let from = a.shown == 0 ? b : a, to = b.shown == 0 ? a : b
        return Stage(pane: mix(a.pane, b.pane), margin: mix(a.margin, b.margin), lower: mix(a.lower, b.lower),
                     face: mix(from.face, to.face), round: mix(from.round, to.round), shown: mix(a.shown, b.shown),
                     caption: CGPoint(x: mix(a.caption.x, b.caption.x), y: mix(a.caption.y, b.caption.y)),
                     captionWidth: min(a.captionWidth, b.captionWidth))
    }
}

/// Which part of the screen is in view. Pure maths, in the screen video's pixels (top-left origin).
enum Framing {
    /// The view leaves a place alone when it is this close to the view's middle, as a share of the view.
    static let calm = 0.28

    static func ease(_ p: Double) -> Double {
        let x = min(max(p, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Zoomed in, each of the Mac's points is this many pixels of the finished video. Small text can
    /// then be read, on a phone too, and you still see what is around the click.
    static func closeness(_ format: VideoFormat, layout: ShotLayout, closeUp: Bool) -> Double {
        switch format {
        case .tall: closeUp ? 2 : 1.5
        case .wide: closeUp ? 3 : (layout == .split ? 1.7 : 2)
        }
    }

    /// The whole screen inside a pane of this shape, with room around it. The view reaches past the
    /// screen's edges. `lower` moves the screen down in the pane, where there is room for that.
    static func whole(screen: CGSize, pane: CGSize, margin: Double = 0, lower: Double = 0) -> CGRect {
        let scale = max(screen.width / max(pane.width - margin * 2, 1), screen.height / max(pane.height - margin * 2, 1))
        let w = pane.width * scale, h = pane.height * scale
        let spare = (h - screen.height) / 2
        return CGRect(x: (screen.width - w) / 2, y: -spare - min(lower * scale, spare), width: w, height: h)
    }

    /// The size of a close view of this many points, as a share of the screen's width and height.
    static func closeSize(points: Double, across: Double, screen: CGSize, pane: CGSize) -> CGSize {
        let share = min(max(points / max(across, 1), 0.2), 0.7)
        let high = share * screen.width * pane.height / pane.width / screen.height
        return high > 1 ? CGSize(width: share / high, height: 1) : CGSize(width: share, height: high)
    }

    /// The middle of a close view (0 to 1). It starts near the middle of the screen and only goes
    /// as far as it must to have each place well inside the view, gliding there just before it is
    /// needed. So clicks close together don't make the picture swim.
    static func middle(on places: [TakeClick], size: CGSize, at t: Double) -> CGPoint {
        func toward(_ x: Double, from old: Double, _ size: Double) -> Double {
            let new = min(max(old, x - size * calm), x + size * calm)
            return min(max(new, size / 2), 1 - size / 2)
        }
        var goal = CGPoint(x: 0.5, y: 0.5), at = goal
        for (i, place) in places.enumerated() {
            let next = CGPoint(x: toward(place.x, from: goal.x, size.width), y: toward(place.y, from: goal.y, size.height))
            let p = i == 0 ? 1 : ease((t - (place.t - 0.6)) / 0.5)
            at = CGPoint(x: at.x + (next.x - at.x) * p, y: at.y + (next.y - at.y) * p)
            goal = next
        }
        return at
    }

    /// The part of the screen that is seen through the stage's pane. `across` is the width of the
    /// recorded screen in points.
    static func view(for shot: RenderShot, on stage: Stage, format: VideoFormat, screen: CGSize, across: Double, at takeTime: Double) -> CGRect {
        let closeUp = shot.broll?.kind == .closeup, pane = stage.pane.size
        let wide = whole(screen: screen, pane: pane, margin: stage.margin, lower: stage.lower)
        let size = closeSize(points: pane.width / closeness(format, layout: shot.layout, closeUp: closeUp), across: across, screen: screen, pane: pane)
        func tight(on places: [TakeClick]) -> CGRect {
            let spot = middle(on: places, size: size, at: takeTime)
            return CGRect(x: (spot.x - size.width / 2) * screen.width, y: (spot.y - size.height / 2) * screen.height,
                          width: size.width * screen.width, height: size.height * screen.height)
        }
        func between(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
            CGRect(x: a.minX + (b.minX - a.minX) * p, y: a.minY + (b.minY - a.minY) * p,
                   width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p)
        }
        if closeUp { return tight(on: shot.line.places) }
        guard shot.zoom else {
            // Back out from where the shot before this one had gone in.
            return shot.leaving.isEmpty ? wide : between(tight(on: shot.leaving), wide, ease((takeTime - shot.line.start) / 0.6))
        }
        let close = tight(on: shot.earlier + shot.line.places)
        guard shot.earlier.isEmpty else { return close }
        let begin = max(shot.line.start + 0.15, (shot.line.places.first?.t ?? shot.line.start) - 1.2)
        return between(wide, close, ease((takeTime - begin) / 0.6))
    }

    /// A place on the screen (0 to 1) as a point of the finished frame.
    static func onFrame(_ place: CGPoint, view: CGRect, pane: CGRect, screen: CGSize) -> CGPoint {
        let scale = pane.width / max(view.width, 0.001)
        return CGPoint(x: pane.minX + (place.x * screen.width - view.minX) * scale, y: pane.minY + (place.y * screen.height - view.minY) * scale)
    }
}
