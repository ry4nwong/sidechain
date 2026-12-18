import Foundation

// The stand-in a laser gets on the stage preview. The viewer is the audience: the laser throws its
// figure onto a surface above and behind them, so what shows is not the figure but the light on its way,
// sheets of it that leave the aperture, open towards the viewer and run out of the picture over their
// head. The figure decides how that fan is built: a circle is a cone, a square a cone with four creases,
// several circles a bundle of tubes, a wave a rippling sheet.
//
// The manual does not say what the unit's patterns look like, so the preview does not try to match
// them: it shows one of ten figures per pattern number, taken from product photos of the unit, in the
// layer's colour, opened, turned and tilted by the same channels as the unit and at their speed. Pure
// numbers here; the app paints them (`RaysApp/Stage/LaserBeams.swift`).

/// The ten stand-in figures, chosen by `pattern % 10`.
public enum LaserFigureKind: Int, CaseIterable, Sendable {
    /// One large circle, or up to four circles inside each other.
    case rings
    /// A row of small circles: a bundle of tubes.
    case tubes
    /// A square, or up to four squares inside each other.
    case square
    /// Several small squares side by side.
    case boxes
    /// A five-pointed star, alone or with a second shape.
    case star
    /// A column of small stars.
    case stars
    /// One or two sine lines: a ribbon.
    case wave
    /// Spokes around a small hub.
    case burst
    /// A lattice of lines: a bundle of square tunnels.
    case grid
    /// A row of single thin beams.
    case beams

    /// Any pattern number picks a figure, negative ones included.
    public init(pattern: Int) {
        let count = Self.allCases.count
        let index = ((pattern % count) + count) % count
        self = Self(rawValue: index) ?? .rings
    }
}

/// The geometry of one figure in its own unit space: x to the right, y up, everything inside the unit
/// circle around the origin. Built once per kind and variant, then only projected.
public struct LaserFigure: Equatable, Sendable {
    /// One line of the figure; the light on its way to it is one sheet. A stroke of a single point is a
    /// single thin beam.
    public struct Stroke: Equatable, Sendable {
        /// The line, sampled closely enough (a point about every eighth of the unit radius, also along
        /// straight edges) that the sheet can be painted piece by piece.
        public var points: [CGPoint]
        /// Indices of the points where the line has a corner or ends straight: the creases and edges of
        /// its sheet. Empty for a curve, whose sheet is smooth. A closed polygon lists its first corner once.
        public var corners: [Int]
        /// Which colour a multicolour layer gives this stroke: an index into the laser's colours, taken
        /// modulo their number. Usually 0, 1, 2… in the order of the strokes; the many lines of a grid and
        /// the spokes of a burst share a few.
        public var color: Int

        /// For a curve that carries on beyond this stroke: the point of the curve just before its first
        /// point and the one just after its last. A closed curve carries on into itself; a circle or a wave
        /// cut into pieces of different colours carries on into the next piece. nil at a real end, and for
        /// lines with corners. They tell whether the sheet folds over at the stroke's ends (`LaserBeam.isFold`).
        public var before: CGPoint?
        public var after: CGPoint?

        /// The line returns to where it started (its sheet is a tube or a prism).
        public var isClosed: Bool { points.count > 2 && points.first == points.last }

        /// A curve, as sampled by the caller.
        init(curve points: [CGPoint], color: Int) {
            self.points = points
            corners = []
            self.color = color
        }

        /// A line of straight edges through `vertices` (closed when the last one is the first), with points
        /// added along each edge about every `LaserFigure.spacing`.
        init(through vertices: [CGPoint], color: Int) {
            var points: [CGPoint] = []
            var corners: [Int] = []
            for (i, vertex) in vertices.enumerated() {
                if i > 0 {
                    let from = vertices[i - 1]
                    let length = Double(hypot(vertex.x - from.x, vertex.y - from.y))
                    let pieces = max(1, Int((length / LaserFigure.spacing).rounded()))
                    if pieces > 1 {
                        for k in 1..<pieces {
                            let t = CGFloat(k) / CGFloat(pieces)
                            points.append(CGPoint(x: from.x + (vertex.x - from.x) * t, y: from.y + (vertex.y - from.y) * t))
                        }
                    }
                }
                let closing = i == vertices.count - 1 && i > 1 && vertex == vertices[0]
                if !closing { corners.append(points.count) }
                points.append(vertex)
            }
            self.points = points
            self.corners = corners
            self.color = color
        }
    }

    /// Distance between the points added along a straight edge, in the figure's unit space.
    static let spacing = 0.125

    public var kind: LaserFigureKind
    public var strokes: [Stroke]

    /// How many colours a multicolour layer needs for this figure: its strokes' colour indices are
    /// 0 ..< `colors`. Never more than six.
    public var colors: Int { (strokes.map(\.color).max() ?? 0) + 1 }

    /// How many versions each figure has; the pattern group picks one.
    public static let variants = 4

    /// Groups 1, 5, 9… draw the first variant, 2, 6, 10… the second, and so on. Group 0 (the unit's last
    /// band, and a layer without a group channel) draws the first.
    public static func variant(group: Int) -> Int { group <= 0 ? 0 : (group - 1) % variants }

    /// The figure of a layer: `pattern % 10` picks the kind, the group one of its four variants.
    public init(pattern: Int, group: Int) {
        self.init(kind: LaserFigureKind(pattern: pattern), variant: Self.variant(group: group))
    }

    /// The variants, first to fourth:
    /// - rings: 1, 2, 3 or 4 circles inside each other. The single circle is three arcs, one colour each.
    /// - tubes: 3, 4, 5 or 6 small circles in a row.
    /// - square: 1, 2, 3 or 4 squares inside each other, every other one turned 45°. The single square
    ///   is four sides, one colour each.
    /// - boxes: 2 or 3 small squares in a row, 2×2, 3×2.
    /// - star: a star (five arms, one colour each); a star in a star; a star in a square; a star in a circle.
    /// - stars: a column of 2, 3, 4 or 5 small stars.
    /// - wave: one sine line of 2 cycles (four pieces, one colour each); two lines; one line of 3 cycles
    ///   (four pieces); two lines of 3 cycles.
    /// - burst: 6, 8, 10 or 12 spokes around a small hub, every other one shorter.
    /// - grid: a lattice of 2×2, 3×3, 4×4 or 5×5 cells; each line runs through its crossings.
    /// - beams: 3, 5, 7 or 9 single beams in a row.
    public init(kind: LaserFigureKind, variant: Int) {
        let v = ((variant % Self.variants) + Self.variants) % Self.variants
        self.kind = kind
        switch kind {
        case .rings: strokes = Self.rings(v + 1)
        case .tubes: strokes = Self.tubes(v + 3)
        case .square: strokes = Self.squares(v + 1)
        case .boxes: strokes = Self.boxes(columns: [2, 3, 2, 3][v], rows: v < 2 ? 1 : 2)
        case .star: strokes = Self.star(with: v)
        case .stars: strokes = Self.stars(v + 2)
        case .wave: strokes = Self.wave(lines: v % 2 + 1, cycles: v < 2 ? 2 : 3)
        case .burst: strokes = Self.burst(spokes: 6 + 2 * v)
        case .grid: strokes = Self.grid(cells: v + 2)
        case .beams: strokes = Self.beams(3 + 2 * v)
        }
        Self.join(&strokes)
    }

    /// Fills in `before` and `after` of the curves: from the curve itself when it is closed, else from the
    /// curve that ends where it starts or starts where it ends.
    private static func join(_ strokes: inout [Stroke]) {
        func same(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 }
        for i in strokes.indices where strokes[i].corners.isEmpty && strokes[i].points.count > 1 {
            let points = strokes[i].points
            if strokes[i].isClosed {
                strokes[i].before = points[points.count - 2]
                strokes[i].after = points[1]
                continue
            }
            for j in strokes.indices where j != i && strokes[j].corners.isEmpty && strokes[j].points.count > 1 {
                let other = strokes[j].points
                if same(other[other.count - 1], points[0]) { strokes[i].before = other[other.count - 2] }
                if same(other[0], points[points.count - 1]) { strokes[i].after = other[1] }
            }
        }
    }

    // MARK: Figures

    private static func rings(_ count: Int) -> [Stroke] {
        if count == 1 {
            // Three arcs of sixteen segments that share their end points, clockwise from the top.
            return (0..<3).map { arc in
                Stroke(curve: Self.arc(.zero, radius: 1, from: Double(arc) / 3, to: Double(arc + 1) / 3, segments: 16), color: arc)
            }
        }
        let segments = [48, 36, 28, 24]
        return (0..<count).map { ring in
            let radius = 1 - 0.62 * Double(ring) / Double(count - 1)
            return Stroke(curve: Self.circle(.zero, radius: radius, segments: segments[ring]), color: ring)
        }
    }

    private static func tubes(_ count: Int) -> [Stroke] {
        let radius = min(0.3, 0.9 / Double(count))
        return (0..<count).map { i in
            let x = (1 - radius) * (2 * Double(i) / Double(count - 1) - 1)
            return Stroke(curve: Self.circle(CGPoint(x: x, y: 0), radius: radius, segments: 16), color: i)
        }
    }

    private static func squares(_ count: Int) -> [Stroke] {
        if count == 1 {
            let corners = Self.polygon(.zero, radius: 1, sides: 4, turn: 0.125)
            return (0..<4).map { Stroke(through: [corners[$0], corners[$0 + 1]], color: $0) }
        }
        return (0..<count).map { i in
            let radius = pow(0.66, Double(i))
            return Stroke(through: Self.polygon(.zero, radius: radius, sides: 4, turn: i % 2 == 0 ? 0.125 : 0), color: i)
        }
    }

    private static func boxes(columns: Int, rows: Int) -> [Stroke] {
        // Half a side is 36 % of the pitch; the pitch is the largest that keeps every corner inside the unit circle.
        let halfX: Double = Double(columns - 1) / 2 + 0.36, halfY: Double = Double(rows - 1) / 2 + 0.36
        let pitch = 1 / hypot(halfX, halfY)
        let radius = 0.36 * pitch * 2.0.squareRoot()
        var strokes: [Stroke] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let x = (Double(column) - Double(columns - 1) / 2) * pitch
                let y = (Double(rows - 1) / 2 - Double(row)) * pitch
                let box = Self.polygon(CGPoint(x: x, y: y), radius: radius, sides: 4, turn: 0.125)
                strokes.append(Stroke(through: box, color: strokes.count))
            }
        }
        return strokes
    }

    private static func star(with extra: Int) -> [Stroke] {
        switch extra {
        case 0:
            // Five arms: inner corner, tip, inner corner.
            let outline = Self.starOutline(.zero, radius: 1)
            return (0..<5).map { arm in
                let tip = arm * 2
                let before = outline[(tip + 9) % 10]
                return Stroke(through: [before, outline[tip], outline[tip + 1]], color: arm)
            }
        case 1:
            return [
                Stroke(through: Self.starOutline(.zero, radius: 1), color: 0),
                Stroke(through: Self.starOutline(.zero, radius: 0.5), color: 1),
            ]
        case 2:
            return [
                Stroke(through: Self.polygon(.zero, radius: 1, sides: 4, turn: 0.125), color: 0),
                Stroke(through: Self.starOutline(.zero, radius: 0.62), color: 1),
            ]
        default:
            return [
                Stroke(curve: Self.circle(.zero, radius: 1, segments: 48), color: 0),
                Stroke(through: Self.starOutline(.zero, radius: 0.8), color: 1),
            ]
        }
    }

    private static func stars(_ count: Int) -> [Stroke] {
        let radius = min(0.42, 0.95 / Double(count))
        return (0..<count).map { i in
            let y = (1 - radius) * (1 - 2 * Double(i) / Double(count - 1))
            return Stroke(through: Self.starOutline(CGPoint(x: 0, y: y), radius: radius), color: i)
        }
    }

    private static func wave(lines: Int, cycles: Int) -> [Stroke] {
        let segments = 40
        func point(_ s: Int, reach: Double, height: Double, offset: Double, flip: Double) -> CGPoint {
            let t = Double(s) / Double(segments)
            let angle = 2 * Double.pi * Double(cycles) * t
            return CGPoint(x: -reach + 2 * reach * t, y: offset + flip * height * sin(angle))
        }
        if lines == 1 {
            // Four pieces of ten segments that share their end points.
            return (0..<4).map { piece in
                let points = (0...10).map { point(piece * 10 + $0, reach: 0.9, height: 0.42, offset: 0, flip: 1) }
                return Stroke(curve: points, color: piece)
            }
        }
        // Two lines, the lower one mirrored, so the ribbon between them swells and narrows.
        return (0..<2).map { line in
            let sign: Double = line == 0 ? 1 : -1
            let points = (0...segments).map { point($0, reach: 0.8, height: 0.25, offset: 0.3 * sign, flip: sign) }
            return Stroke(curve: points, color: line)
        }
    }

    private static func burst(spokes: Int) -> [Stroke] {
        let hub = 0.14
        var strokes = [Stroke(curve: Self.circle(.zero, radius: hub, segments: 12), color: 0)]
        for i in 0..<spokes {
            let angle = Double.pi / 2 - 2 * Double.pi * Double(i) / Double(spokes)
            let length = i % 2 == 0 ? 1.0 : 0.7
            let x = cos(angle), y = sin(angle)
            // The hub in one colour, the long spokes in a second, the short ones in a third.
            strokes.append(Stroke(through: [CGPoint(x: hub * x, y: hub * y), CGPoint(x: length * x, y: length * y)], color: 1 + i % 2))
        }
        return strokes
    }

    private static func grid(cells: Int) -> [Stroke] {
        let half = 0.7
        func at(_ k: Int) -> Double { -half + 2 * half * Double(k) / Double(cells) }
        var strokes: [Stroke] = []
        for row in 0...cells {
            strokes.append(Stroke(through: (0...cells).map { CGPoint(x: at($0), y: -at(row)) }, color: 0))
        }
        for column in 0...cells {
            strokes.append(Stroke(through: (0...cells).map { CGPoint(x: at(column), y: -at($0)) }, color: 1))
        }
        return strokes
    }

    private static func beams(_ count: Int) -> [Stroke] {
        (0..<count).map { i in
            Stroke(through: [CGPoint(x: -1 + 2 * Double(i) / Double(count - 1), y: 0)], color: i % 6)
        }
    }

    // MARK: Shapes

    /// Part of a circle, clockwise; `from` and `to` are turns from the top.
    private static func arc(_ center: CGPoint, radius: Double, from: Double, to: Double, segments: Int) -> [CGPoint] {
        (0...segments).map { s in
            let turn = from + (to - from) * Double(s) / Double(segments)
            let angle = Double.pi / 2 - turn * 2 * Double.pi
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }

    /// A closed circle: the last point is the first.
    private static func circle(_ center: CGPoint, radius: Double, segments: Int) -> [CGPoint] {
        var points = arc(center, radius: radius, from: 0, to: 1, segments: segments)
        points[segments] = points[0]
        return points
    }

    /// A closed regular polygon, clockwise, its first corner `turn` turns from the top.
    private static func polygon(_ center: CGPoint, radius: Double, sides: Int, turn: Double) -> [CGPoint] {
        var points = (0..<sides).map { i -> CGPoint in
            let angle = Double.pi / 2 - (turn + Double(i) / Double(sides)) * 2 * Double.pi
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
        points.append(points[0])
        return points
    }

    /// A closed five-pointed star, one tip up: tips at `radius`, inner corners at 42 % of it. Eleven points,
    /// the tips at the even indices.
    private static func starOutline(_ center: CGPoint, radius: Double) -> [CGPoint] {
        var points = (0..<10).map { i -> CGPoint in
            let angle = Double.pi / 2 - Double(i) / 10 * 2 * Double.pi
            let r = i % 2 == 0 ? radius : radius * 0.42
            return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
        }
        points.append(points[0])
        return points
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
    /// Movement (`driftX`, `driftY`): one cycle is one sweep through the picture.
    public var slideX = 0.0
    public var slideY = 0.0

    public init() {}

    /// Longest time one step counts for: after a pause (hidden window, idle engine) the figure carries on
    /// instead of leaping ahead.
    public static let longestStep = 0.1

    /// Turns per second for a `spin` of −1…1: 0 at rest, else from about a turn in 13 s up to 1.2 turns a second.
    public static func spinRate(_ spin: Double) -> Double { signed(spin, slowest: 0.06, fastest: 1.2) }

    /// Breaths per second for a `sizeSpeed` of 0…1: 0 at rest, else from about one in 5 s up to 2.2 a second.
    public static func breathRate(_ speed: Double) -> Double { max(0, signed(speed, slowest: 0.15, fastest: 2.2)) }

    /// Sweeps through the picture per second for a drift of −1…1: 0 at rest, else from one in about 22 s
    /// up to one in 2 s.
    public static func slideRate(_ drift: Double) -> Double { signed(drift, slowest: 0.03, fastest: 0.5) }

    /// 0 for 0 and for a broken number; otherwise a rate that rises in a straight line with the size of
    /// `value` from just above `slowest` to `fastest` at ±1, with the sign of `value`.
    private static func signed(_ value: Double, slowest: Double, fastest: Double) -> Double {
        guard value.isFinite, value != 0 else { return 0 }
        let size = min(1, abs(value))
        let rate = slowest + (fastest - slowest) * size
        return value < 0 ? -rate : rate
    }

    /// Whether the picture of this layer changes with time: it is on and something turns, breathes or
    /// moves. Without that the preview only needs a new frame when the bytes change.
    public static func isAnimated(_ state: LaserLayerState) -> Bool {
        guard state.on else { return false }
        return spinRate(state.spin) != 0 || breathRate(state.sizeSpeed) != 0 || slideRate(state.driftX) != 0
            || slideRate(state.driftY) != 0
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
    }

    private static func step(_ phase: Double, rate: Double, _ dt: Double) -> Double {
        rate == 0 ? 0 : pmod(phase + rate * dt, 1)
    }
}

/// How one layer's figure is thrown right now: the layer's state plus how far its animations have run.
/// `LaserBeam` turns it into rays on the stage.
public struct LaserPlacement: Equatable, Sendable {
    /// How far the fan of light opens, as a fraction of the widest, 0.15…1.
    public var scale: Double
    /// Radians the figure is turned about the beam's axis, clockwise as seen on the stage.
    public var rotation: Double
    /// Static aim, 0…1 (−1…1 for a profile that uses both sides). Positive x tilts the fan to the right,
    /// positive y lifts it higher over the viewer.
    public var x: Double
    public var y: Double
    /// Animated aim, −1…1: 0 is the static aim, ±1 has the fan out of the picture. A drift runs from 0 to
    /// 1, comes back in at −1 and carries on. Positive x = to the right, y = upwards.
    public var slideX: Double
    public var slideY: Double

    /// Layers after the first open this fraction as wide, so two layers with the same settings can be
    /// told apart.
    public static let laterLayerScale = 0.62

    /// - Size: `size` 0…1 gives a scale of 0.25…1. With `sizeSpeed` above 0 the fan breathes ±45 %
    ///   around its resting opening instead.
    /// - Rotation: `angle` 0…1 is one full turn; `motion.turn` adds the turns of the spin.
    /// - Aim: `x`, `y` as they are; a drift becomes a slide that starts at the static aim.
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
    }

    private static func unit(_ value: Double) -> Double { value.isFinite ? min(1, max(-1, value)) : 0 }

    /// Phase 0 is home, 0.5 the far edge and, at once, the near edge.
    private static func slide(_ phase: Double, moving: Bool) -> Double {
        moving ? pmod(phase + 0.5, 1) * 2 - 1 : 0
    }
}

/// The part of the stage preview a laser's light is drawn in. Coordinates are the layout's (top-left
/// origin, y down).
///
/// A laser that is not turned throws its light towards the viewer: the slot is everything above its
/// aperture, across the whole stage, because the beams pass over the other fixtures on their way. A laser
/// turned by its group's drawing hint (`RigGroup.rotation`) throws it across the stage instead: the slot
/// is the whole stage, and every ray is turned by `aim` about the aperture.
public struct LaserSlot: Equatable, Sendable {
    /// The beams are clipped to this: the stage from its top edge down to the aperture, or all of it for
    /// a laser that is turned.
    public var rect: CGRect
    /// Where the beams leave the housing: a point on the bottom edge of `rect`, or inside it for a laser
    /// that is turned.
    public var aperture: CGPoint
    /// Radians the whole fan is turned clockwise about the aperture; 0 opens it towards the viewer.
    public var aim: Double
    /// Length the rays are drawn at: from the aperture this leaves `rect` in every direction.
    public var reach: CGFloat { hypot(rect.width, rect.height) }

    public init(rect: CGRect, aperture: CGPoint, aim: Double = 0) {
        self.rect = rect
        self.aperture = aperture
        self.aim = aim
    }
}

extension StageLayout {
    /// The slot of fixture `index` when it is drawn as a laser; nil for other fixtures and when there is
    /// no room for the beams: above the housing, or on the whole stage for a laser that is turned.
    public func laserSlot(at index: Int) -> LaserSlot? {
        guard fixtures.indices.contains(index), fixtures[index].kind == .laser else { return nil }
        let aperture = fixtures[index].center
        let aim = specs.indices.contains(index) ? specs[index].aim : 0
        let height: CGFloat = aim == 0 ? aperture.y : size.height
        guard size.width.isFinite, height.isFinite, size.width >= 24, height >= 24 else { return nil }
        return LaserSlot(rect: CGRect(x: 0, y: 0, width: size.width, height: height), aperture: aperture, aim: aim)
    }
}

/// The projection of one layer: where the light that draws each point of its figure goes on the stage.
///
/// The viewer stands where the figure lands and looks back at the laser, a little below the beams. From
/// there the light for every point of the figure is a straight ray out of the aperture, and the rays of a
/// figure that passes overhead all lean upwards: a figure of radius `opening` whose centre is `lift`
/// above the line of sight (both in units of the distance at which it would be one unit across) sends the
/// ray of its point q in the direction (opening·q.x, lift + opening·q.y). A ray whose direction does not
/// point upwards ends on the floor in front of the viewer and is not drawn.
public struct LaserBeam: Equatable, Sendable {
    public var aperture: CGPoint
    public var reach: CGFloat
    /// Radius of the figure where its centre is `lift` above the line of sight: `fullOpening` × the
    /// placement's scale. Below `lift` the whole fan passes overhead; above it the viewer stands inside it.
    public var opening: Double
    /// Height of the figure's centre: 1 at rest, more with a positive `y` (the fan narrows, passing higher
    /// overhead), less with a negative one. A drift upwards raises it further; one downwards lowers it
    /// until the fan has sunk to the floor.
    public var lift: Double
    /// Radians the whole fan leans to the right: 55° for a full static `x`, 110° for a full slide.
    public var tilt: Double
    /// Brightness of the layer, 1 except near the two ends of a slide, where the fan fades out before it
    /// jumps to the other side.
    public var fade: Double
    /// Radians the whole fan is turned clockwise on the stage (`LaserSlot.aim`), on top of `tilt`.
    public var aim: Double
    var turnCosine: Double
    var turnSine: Double

    /// The opening at scale 1: the fan of a full-size circle is 58° to either side.
    public static let fullOpening = 0.85
    static let staticTilt = 55.0 / 180 * Double.pi
    static let slideTilt = 110.0 / 180 * Double.pi
    /// Share of a slide, at either end, over which the fan fades.
    static let fadeShare = 0.12

    public init(_ slot: LaserSlot, _ placement: LaserPlacement) {
        aperture = slot.aperture
        reach = slot.reach
        aim = slot.aim
        opening = Self.fullOpening * placement.scale
        let rest = 1 + 0.6 * placement.y
        let slide = placement.slideY
        lift = slide >= 0 ? rest + 2 * slide : rest + slide * (rest + opening)
        tilt = Self.staticTilt * placement.x + Self.slideTilt * placement.slideX
        let edge = max(abs(placement.slideX), abs(placement.slideY))
        fade = min(1, max(0, (1 - edge) / Self.fadeShare))
        turnCosine = cos(placement.rotation)
        turnSine = sin(placement.rotation)
    }

    /// Where the ray that draws the figure's point `unit` (x right, y up) points: radians from straight up,
    /// clockwise. Within a quarter turn of `tilt` plus `aim`. nil when the ray does not rise out of the
    /// laser as it stands before it is turned.
    public func angle(of unit: CGPoint) -> Double? {
        // The figure turned clockwise.
        let qx: Double = Double(unit.x) * turnCosine + Double(unit.y) * turnSine
        let qy: Double = Double(unit.y) * turnCosine - Double(unit.x) * turnSine
        let across: Double = opening * qx, up: Double = lift + opening * qy
        guard up > 0.02 else { return nil }
        return atan2(across, up) + tilt + aim
    }

    /// Whether a curve's sheet folds over at a point, given where the rays of the point and of its two
    /// neighbours on the curve point: the ray is the leftmost or the rightmost of the three, so there the
    /// sheet is seen edge-on, like the side of a tube. False when a neighbour is missing (the curve ends,
    /// or goes below the line of sight): there the sheet just stops.
    public static func isFold(_ before: Double?, _ angle: Double, _ after: Double?) -> Bool {
        guard let before, let after else { return false }
        return (angle - before) * (after - angle) < 0
    }

    /// The point `distance` away from the aperture at `angle` (radians from straight up, clockwise).
    /// At `reach` it is outside the slot.
    public func point(at angle: Double, distance: CGFloat) -> CGPoint {
        CGPoint(x: aperture.x + distance * CGFloat(sin(angle)), y: aperture.y - distance * CGFloat(cos(angle)))
    }
}
