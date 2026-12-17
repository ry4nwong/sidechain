import Foundation

// The stand-in a laser gets on the stage preview. The manual does not say what the unit's patterns
// look like, so the preview does not try to: it shows one of six simple figures per pattern number, in
// the layer's colour, sized, turned and moved by the same channels as the unit and at their speed. Pure
// numbers here; the app strokes them (`RaysApp/Stage/LaserBeams.swift`).

/// The six stand-in figures, chosen by `pattern % 6`.
public enum LaserFigureKind: Int, CaseIterable, Sendable {
    /// Beams spreading from the aperture.
    case fan
    /// A ring of one to four arcs.
    case circle
    /// Rings shrinking towards a point.
    case tunnel
    /// A sine line.
    case wave
    /// A square grid of dots.
    case dots
    /// Lines through the centre: a cross or a star.
    case cross

    /// Any pattern number picks a figure, negative ones included.
    public init(pattern: Int) {
        let count = Self.allCases.count
        let index = ((pattern % count) + count) % count
        self = Self(rawValue: index) ?? .fan
    }
}

/// The geometry of one figure in its own unit space: x to the right, y up, everything inside the unit
/// circle around the origin. Built once per kind and variant, then only transformed.
public struct LaserFigure: Equatable, Sendable {
    /// One line of the figure. A stroke of a single point is a beam end (`fan`) or a dot (`dots`).
    public struct Stroke: Equatable, Sendable {
        public var points: [CGPoint]
        /// Where this stroke sits in the rainbow of a multicolour layer, 0 ..< 1.
        public var hue: Double
    }

    public var kind: LaserFigureKind
    public var strokes: [Stroke]

    /// How many versions each figure has; the pattern group picks one.
    public static let variants = 4

    /// Groups 1, 5, 9… draw the first variant, 2, 6, 10… the second, and so on. Group 0 (the unit's last
    /// band, and a layer without a group channel) draws the first.
    public static func variant(group: Int) -> Int { group <= 0 ? 0 : (group - 1) % variants }

    /// The figure of a layer: `pattern % 6` picks the kind, the group one of its four variants.
    public init(pattern: Int, group: Int) {
        self.init(kind: LaserFigureKind(pattern: pattern), variant: Self.variant(group: group))
    }

    /// - fan: 5, 7, 9 or 11 beam ends on a horizontal line from −1 to 1.
    /// - circle: the unit circle as 1, 2, 3 or 4 arcs with a small gap between them (so a turn shows).
    /// - tunnel: 3, 4, 5 or 6 rings from radius 1 down to 0.25, their centres on a small spiral.
    /// - wave: a sine line of 2, 3, 4 or 5 cycles from x −0.9 to 0.9.
    /// - dots: a grid of 3×3, 4×4, 5×5 or 6×6 dots.
    /// - cross: 2, 3, 4 or 5 lines through the centre ("+", then stars of 6, 8 and 10 points).
    public init(kind: LaserFigureKind, variant: Int) {
        let v = ((variant % Self.variants) + Self.variants) % Self.variants
        self.kind = kind
        switch kind {
        case .fan: strokes = Self.fan(beams: 5 + 2 * v)
        case .circle: strokes = Self.circle(arcs: 1 + v)
        case .tunnel: strokes = Self.tunnel(rings: 3 + v)
        case .wave: strokes = Self.wave(cycles: 2 + v)
        case .dots: strokes = Self.dots(side: 3 + v)
        case .cross: strokes = Self.cross(lines: 2 + v)
        }
    }

    private static func fan(beams: Int) -> [Stroke] {
        (0..<beams).map { i in
            let x = -1 + 2 * Double(i) / Double(beams - 1)
            return Stroke(points: [CGPoint(x: x, y: 0)], hue: Double(i) / Double(beams))
        }
    }

    /// Twelve pieces of four segments, shared out between the arcs; the first arc starts just right of the top
    /// and they run clockwise.
    private static func circle(arcs: Int) -> [Stroke] {
        let pieces = 12, segments = 4
        let gap = 0.05
        let perArc = pieces / arcs
        let arcSpan = 1 / Double(arcs) - gap
        let pieceSpan = arcSpan / Double(perArc)
        var strokes: [Stroke] = []
        for arc in 0..<arcs {
            let arcStart = Double(arc) / Double(arcs) + gap / 2
            for piece in 0..<perArc {
                let start = arcStart + Double(piece) * pieceSpan
                let points = (0...segments).map { s -> CGPoint in
                    let turn = start + pieceSpan * Double(s) / Double(segments)
                    let angle = Double.pi / 2 - turn * 2 * Double.pi
                    return CGPoint(x: cos(angle), y: sin(angle))
                }
                strokes.append(Stroke(points: points, hue: Double(strokes.count) / Double(pieces)))
            }
        }
        return strokes
    }

    /// Closed rings of 28 segments. Ring 0 is the unit circle; the smaller ones are pushed off centre, each
    /// in its own direction, so the tunnel has a depth and a turn of it shows.
    private static func tunnel(rings: Int) -> [Stroke] {
        let sides = 28
        return (0..<rings).map { ring in
            let radius = 1 - 0.75 * Double(ring) / Double(rings - 1)
            let push = 0.3 * (1 - radius)
            let direction = 1.1 * Double(ring)
            let cx = push * cos(direction), cy = push * sin(direction)
            var points = (0..<sides).map { s -> CGPoint in
                let angle = Double(s) / Double(sides) * 2 * Double.pi
                return CGPoint(x: cx + radius * cos(angle), y: cy + radius * sin(angle))
            }
            points.append(points[0])
            return Stroke(points: points, hue: Double(ring) / Double(rings))
        }
    }

    /// Eight pieces of eight segments that share their end points.
    private static func wave(cycles: Int) -> [Stroke] {
        let pieces = 8, segments = 8
        let total = Double(pieces * segments)
        return (0..<pieces).map { piece in
            let points = (0...segments).map { s -> CGPoint in
                let t = Double(piece * segments + s) / total
                let angle = 2 * Double.pi * Double(cycles) * t
                return CGPoint(x: -0.9 + 1.8 * t, y: 0.42 * sin(angle))
            }
            return Stroke(points: points, hue: Double(piece) / Double(pieces))
        }
    }

    /// Row by row from the top; the hue runs along the diagonal.
    private static func dots(side: Int) -> [Stroke] {
        var strokes: [Stroke] = []
        for row in 0..<side {
            for column in 0..<side {
                let x = -0.7 + 1.4 * Double(column) / Double(side - 1)
                let y = 0.7 - 1.4 * Double(row) / Double(side - 1)
                let hue = Double(row + column) / Double(2 * side - 1)
                strokes.append(Stroke(points: [CGPoint(x: x, y: y)], hue: hue))
            }
        }
        return strokes
    }

    private static func cross(lines: Int) -> [Stroke] {
        (0..<lines).map { i in
            let angle = Double.pi * Double(i) / Double(lines)
            let x = cos(angle), y = sin(angle)
            return Stroke(points: [CGPoint(x: -x, y: -y), CGPoint(x: x, y: y)], hue: Double(i) / Double(lines))
        }
    }
}

/// How far one layer's animations have run. The preview keeps one per layer and advances it by the time
/// between two draws, so a change of speed carries on from where the figure is instead of jumping.
/// Every value is a fraction of a cycle, 0 ..< 1.
public struct LaserMotion: Equatable, Sendable {
    /// Rotation from `spin`, in turns; clockwise counts up.
    public var turn = 0.0
    /// Zoom animation (`sizeSpeed`).
    public var breath = 0.0
    /// Movement (`driftX`, `driftY`): one cycle is one trip across the slot.
    public var slideX = 0.0
    public var slideY = 0.0
    /// The rainbow of a multicolour layer.
    public var hue = 0.0

    public init() {}

    /// Longest time one step counts for: after a pause (hidden window, idle engine) the figure carries on
    /// instead of leaping ahead.
    public static let longestStep = 0.1
    /// Turns of the rainbow per second.
    public static let hueRate = 0.1

    /// Turns per second for a `spin` of −1…1: 0 at rest, else from about a turn in 13 s up to 1.2 turns a second.
    public static func spinRate(_ spin: Double) -> Double { signed(spin, slowest: 0.06, fastest: 1.2) }

    /// Breaths per second for a `sizeSpeed` of 0…1: 0 at rest, else from about one in 5 s up to 2.2 a second.
    public static func breathRate(_ speed: Double) -> Double { max(0, signed(speed, slowest: 0.15, fastest: 2.2)) }

    /// Trips across the slot per second for a drift of −1…1: 0 at rest, else from one in about 22 s up to
    /// one in 2 s.
    public static func slideRate(_ drift: Double) -> Double { signed(drift, slowest: 0.03, fastest: 0.5) }

    /// 0 for 0 and for a broken number; otherwise a rate that rises in a straight line with the size of
    /// `value` from just above `slowest` to `fastest` at ±1, with the sign of `value`.
    private static func signed(_ value: Double, slowest: Double, fastest: Double) -> Double {
        guard value.isFinite, value != 0 else { return 0 }
        let size = min(1, abs(value))
        let rate = slowest + (fastest - slowest) * size
        return value < 0 ? -rate : rate
    }

    /// Whether the picture of this layer changes with time: it is on and something turns, breathes, moves
    /// or cycles its colours. Without that the preview only needs a new frame when the bytes change.
    public static func isAnimated(_ state: LaserLayerState) -> Bool {
        guard state.on else { return false }
        return spinRate(state.spin) != 0 || breathRate(state.sizeSpeed) != 0 || slideRate(state.driftX) != 0
            || slideRate(state.driftY) != 0 || state.color == nil
    }

    /// Moves every animation on by `seconds` at the speeds `state` asks for. An animation that is switched
    /// off goes back to its start, so its channel's static value applies again. A step that is not a
    /// positive, finite time changes nothing; one longer than `longestStep` counts as that.
    public mutating func advance(_ state: LaserLayerState, by seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        let dt = min(seconds, Self.longestStep)
        turn = Self.step(turn, rate: Self.spinRate(state.spin), dt)
        breath = Self.step(breath, rate: Self.breathRate(state.sizeSpeed), dt)
        slideX = Self.step(slideX, rate: Self.slideRate(state.driftX), dt)
        slideY = Self.step(slideY, rate: Self.slideRate(state.driftY), dt)
        hue = Self.step(hue, rate: state.color == nil ? Self.hueRate : 0, dt)
    }

    private static func step(_ phase: Double, rate: Double, _ dt: Double) -> Double {
        rate == 0 ? 0 : pmod(phase + rate * dt, 1)
    }
}

/// Where and how one layer's figure is drawn right now: the layer's state plus how far its animations
/// have run. The app turns it into view coordinates.
public struct LaserPlacement: Equatable, Sendable {
    /// Radius of the figure as a fraction of the largest one that fits the slot, 0.15…1.
    public var scale: Double
    /// Radians, clockwise as seen on the stage.
    public var rotation: Double
    /// Static offset of the centre from its home, 0…1 (−1…1 for a profile that uses both sides): the
    /// fraction of the way to where the figure touches the edge of the slot. Positive x = right, y = up.
    public var x: Double
    public var y: Double
    /// Animated offset, −1…1: 0 is home, ±1 has the figure just outside the slot. A drift runs from 0 to
    /// 1, comes back in at −1 and carries on. Positive x = right, y = up.
    public var slideX: Double
    public var slideY: Double
    /// Shift of the rainbow, 0 ..< 1; 0 for a layer with a fixed colour.
    public var hue: Double

    /// Layers after the first are drawn at this fraction of the size, so two layers with the same
    /// settings can be told apart.
    public static let laterLayerScale = 0.62

    /// - Size: `size` 0…1 gives a scale of 0.25…1. With `sizeSpeed` above 0 the figure breathes ±45 %
    ///   around its resting size instead.
    /// - Rotation: `angle` 0…1 is one full turn; `motion.turn` adds the turns of the spin.
    /// - Offsets: `x`, `y` as they are; a drift becomes a slide that starts at home.
    /// - `layer` is the index in the profile's layers (0 = A).
    public init(state: LaserLayerState, motion: LaserMotion, layer: Int) {
        let base = 0.25 + 0.75 * clamp01(state.size)
        let layerScale = layer <= 0 ? 1 : Self.laterLayerScale
        let breathing = LaserMotion.breathRate(state.sizeSpeed) != 0
        let swell = breathing ? 1 + 0.45 * sin(2 * Double.pi * motion.breath) : 1
        scale = min(1, max(0.15, base * layerScale * swell))
        let turns = clamp01(state.angle) + pmod(motion.turn, 1)
        rotation = pmod(turns, 1) * 2 * Double.pi
        x = Self.unit(state.x)
        y = Self.unit(state.y)
        slideX = Self.slide(motion.slideX, moving: LaserMotion.slideRate(state.driftX) != 0)
        slideY = Self.slide(motion.slideY, moving: LaserMotion.slideRate(state.driftY) != 0)
        hue = state.color == nil ? pmod(motion.hue, 1) : 0
    }

    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(-1, value)) : 0 }

    /// Phase 0 is home, 0.5 the far edge and, at once, the near edge.
    private static func slide(_ phase: Double, moving: Bool) -> Double {
        moving ? pmod(phase + 0.5, 1) * 2 - 1 : 0
    }
}

/// The part of the stage preview a laser's figures are drawn in: the space above its housing, as wide
/// as the fixture's share of the stage. Coordinates are the layout's (top-left origin, y down).
public struct LaserSlot: Equatable, Sendable {
    /// The beams are clipped to this: from the top of the stage down to the aperture.
    public var rect: CGRect
    /// Where the beams leave the housing.
    public var aperture: CGPoint
    /// Centre of a figure without offsets.
    public var home: CGPoint
    /// Radius of a figure at scale 1.
    public var radius: CGFloat

    /// Radius of the figure of `placement`, in points.
    public func radius(_ placement: LaserPlacement) -> CGFloat { radius * CGFloat(placement.scale) }

    /// Centre of the figure of `placement`. Its static offsets move it as far as the figure still fits the
    /// slot (to the nearer side wall, the top and the aperture); a slide of ±1 takes it wholly outside.
    public func center(_ placement: LaserPlacement) -> CGPoint {
        let r = radius(placement)
        let left: CGFloat = home.x - rect.minX, right: CGFloat = rect.maxX - home.x
        let up: CGFloat = home.y - rect.minY, down: CGFloat = rect.maxY - home.y
        let travelX: CGFloat = max(0, min(left, right) - r)
        let travelY: CGFloat = max(0, min(up, down) - r)
        let slideX: CGFloat = max(left, right) + r
        let slideY: CGFloat = max(up, down) + r
        let dx: CGFloat = CGFloat(placement.x) * travelX + CGFloat(placement.slideX) * slideX
        let dy: CGFloat = CGFloat(placement.y) * travelY + CGFloat(placement.slideY) * slideY
        return CGPoint(x: home.x + dx, y: home.y - dy)
    }

    /// A point of a figure's unit space (x right, y up) in layout coordinates, for the figure of `placement`.
    public func point(_ unit: CGPoint, _ placement: LaserPlacement) -> CGPoint {
        Transform(self, placement).apply(unit)
    }

    /// `center`, `radius` and the rotation of one placement, worked out once for all the points of a figure.
    public struct Transform: Equatable, Sendable {
        public var center: CGPoint
        public var radius: CGFloat
        var cosine: CGFloat
        var sine: CGFloat

        public init(_ slot: LaserSlot, _ placement: LaserPlacement) {
            center = slot.center(placement)
            radius = slot.radius(placement)
            cosine = CGFloat(cos(placement.rotation))
            sine = CGFloat(sin(placement.rotation))
        }

        /// Turned clockwise as seen on the stage, scaled, and flipped to y down.
        public func apply(_ unit: CGPoint) -> CGPoint {
            let x: CGFloat = unit.x * cosine + unit.y * sine
            let y: CGFloat = unit.y * cosine - unit.x * sine
            return CGPoint(x: center.x + radius * x, y: center.y - radius * y)
        }
    }
}

extension StageLayout {
    /// The slot of fixture `index` when it is drawn as a laser; nil for other fixtures and when there is
    /// no room above the housing. Sideways it reaches halfway to the nearest other fixture (at least the
    /// width of the housing each way) or, for a laser alone on the stage, to the edges of the stage.
    public func laserSlot(at index: Int) -> LaserSlot? {
        guard fixtures.indices.contains(index), fixtures[index].kind == .laser else { return nil }
        let fixture = fixtures[index]
        let aperture = fixture.center
        var nearest = CGFloat.infinity
        for (other, f) in fixtures.enumerated() where other != index {
            nearest = min(nearest, abs(f.center.x - aperture.x))
        }
        let reach: CGFloat = nearest.isFinite ? max(nearest / 2, fixture.width) : .infinity
        let edge: CGFloat = 4
        let minX: CGFloat = max(edge, aperture.x - reach), maxX: CGFloat = min(size.width - edge, aperture.x + reach)
        let top: CGFloat = 6
        let height: CGFloat = aperture.y - top
        let half: CGFloat = min(aperture.x - minX, maxX - aperture.x)
        guard half.isFinite, height.isFinite, half >= 12, height >= 24 else { return nil }
        return LaserSlot(
            rect: CGRect(x: minX, y: top, width: maxX - minX, height: height), aperture: aperture,
            home: CGPoint(x: aperture.x, y: top + height * 0.46), radius: min(half * 0.95, height * 0.44))
    }
}
