import AppKit
import RaysCore
import RaysEngine

/// The lasers of the stage preview: over each laser's housing, one stand-in figure per layer that is on,
/// read back from the fixture's composed DMX bytes (`LaserMap.states(bytes:)`). The figure is picked by
/// the pattern number, drawn in the layer's colour (a rainbow for "original colour") and sized, turned
/// and moved by the zoom, rotation and move channels at their speed. It shows that the laser does
/// something different now, not what the unit's patterns really look like.
///
/// The geometry is `LaserFigure`, `LaserPlacement` and `LaserSlot` in RaysCore; this class keeps the
/// animation running between frames and strokes the lines. Main thread only, like the view that owns it.
///
/// Cost per frame and layer: at most 174 points transformed, one faint stroke of up to 13 rays and three
/// coats of the figure. A fixed colour paints each coat in one operation; a rainbow paints it stroke by
/// stroke (at most 12 strokes, or 36 dots of a few pixels each). No images, paths or colour objects.
final class LaserBeams {
    /// The last draw showed something that changes with time, so the next engine frame needs a redraw
    /// even when the fixtures' bytes are the same.
    private(set) var isAnimating = false

    /// Laser map per profile id (nil: the profile has none), so a frame never searches the library.
    private var maps: [String: LaserMap?] = [:]
    /// Animation progress per fixture id, one entry per layer.
    private var motions: [String: [LaserMotion]] = [:]
    /// The 24 figures, built when first shown. Key: kind × 4 + variant.
    private var figures: [Int: LaserFigure] = [:]
    private var lastDraw: CFTimeInterval?
    /// The current figure's points in view coordinates, reused every frame.
    private var points: [CGPoint] = []

    /// The profiles may have changed (new library): look the maps up again.
    func forgetProfiles() { maps.removeAll(keepingCapacity: true) }

    /// Draws the beams of every lit laser of `fixtures` over the stage. `now` is the time of this frame
    /// in seconds on any steady clock; the animations move on by the time since the previous call.
    func draw(
        _ ctx: CGContext, fixtures: [FixtureVisual], layout: StageLayout, library: ProfileLibrary?,
        now: CFTimeInterval = CACurrentMediaTime()
    ) {
        let elapsed = lastDraw.map { now - $0 } ?? 0
        lastDraw = now
        var animating = false
        var lasers = 0
        for (index, fixture) in fixtures.enumerated() where index < layout.fixtures.count {
            guard !fixture.channels.isEmpty, layout.fixtures[index].kind == .laser,
                let map = map(of: fixture.profileID, in: library)
            else { continue }
            lasers += 1
            let states = map.states(bytes: fixture.channels)
            // Taken out and put back, so advancing it does not copy the array.
            var motion = motions.removeValue(forKey: fixture.id) ?? []
            if motion.count != states.count { motion = Array(repeating: LaserMotion(), count: states.count) }
            for layer in states.indices {
                motion[layer].advance(states[layer], by: elapsed)
                if LaserMotion.isAnimated(states[layer]) { animating = true }
            }
            motions[fixture.id] = motion
            guard states.contains(where: \.on), let slot = layout.laserSlot(at: index) else { continue }
            drawLaser(ctx, states: states, motion: motion, slot: slot, housing: layout.fixtures[index])
        }
        if motions.count > lasers { forgetMissing(fixtures) }
        isAnimating = animating
    }

    private func map(of profileID: String?, in library: ProfileLibrary?) -> LaserMap? {
        guard let profileID else { return nil }
        if let known = maps[profileID] { return known }
        let profile = library?.profile(id: profileID) ?? ProfileLibrary.builtIn.first { $0.id == profileID }
        let map = profile?.laser
        maps[profileID] = .some(map)
        return map
    }

    /// Drops the animation progress of fixtures that are gone or no longer send laser bytes.
    private func forgetMissing(_ fixtures: [FixtureVisual]) {
        let present = Set(fixtures.lazy.filter { !$0.channels.isEmpty }.map(\.id))
        motions = motions.filter { present.contains($0.key) }
    }

    private func figure(_ state: LaserLayerState) -> LaserFigure {
        let kind = LaserFigureKind(pattern: state.pattern)
        let variant = LaserFigure.variant(group: state.group)
        let key = kind.rawValue * LaserFigure.variants + variant
        if let known = figures[key] { return known }
        let made = LaserFigure(kind: kind, variant: variant)
        figures[key] = made
        return made
    }

    // MARK: Drawing

    /// One coat of a line: wide and faint for the glow, thin and bright for the beam itself.
    private struct Coat {
        var width: CGFloat
        var alpha: CGFloat
        /// How much white is mixed into the colour (the core of a laser line looks nearly white).
        var white: CGFloat
    }

    private static let coats = [
        Coat(width: 7, alpha: 0.1, white: 0), Coat(width: 3, alpha: 0.28, white: 0), Coat(width: 1.25, alpha: 1, white: 0.3),
    ]

    private func drawLaser(
        _ ctx: CGContext, states: [LaserLayerState], motion: [LaserMotion], slot: LaserSlot, housing: StageLayout.Fixture
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Light adds up: where beams cross, and over whatever is behind them.
        ctx.setBlendMode(.plusLighter)
        ctx.setLineCap(.butt)
        ctx.setLineJoin(.round)

        // The aperture lights up in the colour of the first lit layer (white for a multicolour one).
        let lens: CGFloat = min(housing.width, housing.height) * 0.3
        if let first = states.first(where: \.on) {
            let c = Self.plain(first.color)
            for (grow, alpha) in [(CGFloat(1.5), CGFloat(0.16)), (0.6, 0.9)] {
                let r: CGFloat = lens * grow
                ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: alpha)
                ctx.fillEllipse(in: CGRect(x: slot.aperture.x - r, y: slot.aperture.y - r, width: 2 * r, height: 2 * r))
            }
        }

        ctx.clip(to: slot.rect)
        // Thinner lines on a small stage, so a small figure does not clog.
        let weight: CGFloat = min(1.25, max(0.7, slot.radius / 70))
        for layer in states.indices where states[layer].on {
            let placement = LaserPlacement(state: states[layer], motion: motion[layer], layer: layer)
            drawLayer(ctx, figure: figure(states[layer]), color: states[layer].color, placement: placement, slot: slot, weight: weight)
        }
    }

    private func drawLayer(
        _ ctx: CGContext, figure: LaserFigure, color: LightColor?, placement: LaserPlacement, slot: LaserSlot, weight: CGFloat
    ) {
        let transform = LaserSlot.Transform(slot, placement)
        points.removeAll(keepingCapacity: true)
        for stroke in figure.strokes {
            for p in stroke.points { points.append(transform.apply(p)) }
        }
        // Long enough to leave the slot from anywhere inside it.
        let reach: CGFloat = slot.rect.width + slot.rect.height
        let dots = figure.kind == .dots

        // Faint rays from the aperture to the figure: the light on its way through the haze
        // (white for a multicolour layer).
        if figure.kind != .fan {
            let step = max(1, points.count / 12)
            var i = 0
            while i < points.count {
                ctx.move(to: slot.aperture)
                ctx.addLine(to: points[i])
                i += step
            }
            let c = Self.plain(color)
            ctx.setStrokeColor(red: c.r, green: c.g, blue: c.b, alpha: color == nil ? 0.05 : 0.09)
            ctx.setLineWidth(weight)
            ctx.strokePath()
        }

        for coat in Self.coats {
            let width: CGFloat = coat.width * weight
            ctx.setLineWidth(width)
            var start = 0
            for stroke in figure.strokes {
                let count = stroke.points.count
                defer { start += count }
                if dots {
                    let r: CGFloat = width * 0.8 + 1
                    let p = points[start]
                    ctx.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                } else if figure.kind == .fan {
                    // A beam from the aperture through its end point and on, out of the slot.
                    let p = points[start]
                    let dx: CGFloat = p.x - slot.aperture.x, dy: CGFloat = p.y - slot.aperture.y
                    let length: CGFloat = hypot(dx, dy)
                    guard length > 0.5 else { continue }
                    let k: CGFloat = reach / length
                    ctx.move(to: slot.aperture)
                    ctx.addLine(to: CGPoint(x: slot.aperture.x + dx * k, y: slot.aperture.y + dy * k))
                } else {
                    ctx.move(to: points[start])
                    for i in 1..<count { ctx.addLine(to: points[start + i]) }
                }
                // A rainbow paints stroke by stroke; a fixed colour paints the whole figure at once below.
                if color == nil { paint(ctx, Self.rgb(nil, hue: stroke.hue + placement.hue), coat, fill: dots) }
            }
            if color != nil { paint(ctx, Self.rgb(color, hue: 0), coat, fill: dots) }
        }
    }

    private func paint(_ ctx: CGContext, _ c: (r: CGFloat, g: CGFloat, b: CGFloat), _ coat: Coat, fill: Bool) {
        guard !ctx.isPathEmpty else { return }
        let w = coat.white
        let r: CGFloat = c.r + (1 - c.r) * w, g: CGFloat = c.g + (1 - c.g) * w, b: CGFloat = c.b + (1 - c.b) * w
        if fill {
            ctx.setFillColor(red: r, green: g, blue: b, alpha: coat.alpha)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(red: r, green: g, blue: b, alpha: coat.alpha)
            ctx.strokePath()
        }
    }

    /// The layer's fixed colour, or white without one.
    private static func plain(_ color: LightColor?) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        color == nil ? (1, 1, 1) : rgb(color, hue: 0)
    }

    /// The layer's fixed colour, or the rainbow colour at `hue` (any number; one turn per 1) without one.
    private static func rgb(_ color: LightColor?, hue: Double) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        if let color {
            let p = color.previewRGB
            return (CGFloat(p.r), CGFloat(p.g), CGFloat(p.b))
        }
        let turn = hue - hue.rounded(.down)
        let h: Double = (turn.isFinite ? turn : 0) * 6
        func channel(_ offset: Double) -> CGFloat {
            let k: Double = (offset + h).truncatingRemainder(dividingBy: 6)
            return CGFloat(1 - max(0, min(k, 4 - k, 1)))
        }
        return (channel(5), channel(3), channel(1))
    }
}
