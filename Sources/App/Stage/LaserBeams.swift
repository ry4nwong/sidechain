import AppKit
import SidechainCore
import SidechainEngine

/// The lasers of the stage preview, seen from the audience: for each layer that is on, the light that
/// draws its figure leaves the aperture as sheets, opens towards the viewer and runs out of the picture
/// over their head. The layer's state is read back from the fixture's composed DMX bytes
/// (`LaserMap.states(bytes:)`); the pattern number picks the figure, the colour channel its colour (one
/// colour per part of the figure for "original colour"), and the zoom, rotation and move channels open,
/// turn and tilt the fan at their speed. It shows that the laser does something different now, not what
/// the unit's patterns really look like.
///
/// A laser whose group has a rotation hint (`RigGroup.rotation`, in `LaserSlot.aim`) is seen from the side
/// instead: the same fan, turned about the aperture, crossing the whole stage on its way out of the picture.
///
/// What is painted, with light adding up over whatever is behind:
/// - per colour, the haze, as one fill: for every line of the figure the wedge its sheet of light covers,
///   from the aperture out of the picture;
/// - per colour, the rays, as one fill: a thin band of constant width for every point of every line, and a
///   wider one (the glow of a crease) for every corner, for the two sides of every curved sheet and for
///   every single beam. The bands run together near the aperture and where a sheet is seen edge-on, and
///   part into streaks further out: bright at the source and along the sides of a tube, fading as the
///   light spreads, without a gradient;
/// - per layer, the cores of the creases, nearly white, as one fill.
///
/// CoreGraphics takes about as long for one of these fills as for filling the box around the fan, however
/// little of it is lit, so the number of fills is what costs: three per layer for a fixed colour, two per
/// colour plus one for a multicolour one. No images, paths or colour objects are made per frame.
///
/// The geometry is `LaserFigure`, `LaserPlacement`, `LaserSlot` and `LaserBeam` in SidechainCore; this class
/// keeps the animation running between frames and paints. Main thread only, like the view that owns it.
final class LaserBeams {
    /// The last draw showed something that changes with time, so the next engine frame needs a redraw
    /// even when the fixtures' bytes are the same.
    private(set) var isAnimating = false

    private typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)

    /// What a profile's laser map gives the preview (nil: the profile has none), so a frame never searches the library.
    private struct Known {
        var map: LaserMap
        /// The colours a multicolour layer gives the parts of its figure, in the order it hands them out.
        var palette: [RGB]
    }

    private var known: [String: Known?] = [:]
    /// Animation progress per fixture id, one entry per layer.
    private var motions: [String: [LaserMotion]] = [:]
    /// The 40 figures, built when first shown. Key: kind × 4 + variant.
    private var figures: [Int: LaserFigure] = [:]
    private var lastDraw: CFTimeInterval?
    /// Where the rays of the current figure's points point (`LaserBeam.angle`), in the order of its
    /// strokes; reused every frame.
    private var rays: [Double?] = []
    /// The bands of light of the colour being painted: where each points (radians from straight up) and
    /// half its width in points. Reused every frame.
    private var fan: [(angle: Double, half: CGFloat)] = []

    /// The profiles may have changed (new library): look the maps up again.
    func forgetProfiles() { known.removeAll(keepingCapacity: true) }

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
                let laser = laser(of: fixture.profileID, in: library)
            else { continue }
            lasers += 1
            let states = laser.map.states(bytes: fixture.channels)
            // Taken out and put back, so advancing it does not copy the array.
            var motion = motions.removeValue(forKey: fixture.id) ?? []
            if motion.count != states.count { motion = Array(repeating: LaserMotion(), count: states.count) }
            for layer in states.indices {
                motion[layer].advance(states[layer], by: elapsed)
                if LaserMotion.isAnimated(states[layer]) { animating = true }
            }
            motions[fixture.id] = motion
            guard states.contains(where: \.on), let slot = layout.laserSlot(at: index) else { continue }
            drawLaser(ctx, states: states, motion: motion, slot: slot, housing: layout.fixtures[index], palette: laser.palette)
        }
        if motions.count > lasers { forgetMissing(fixtures) }
        isAnimating = animating
    }

    private func laser(of profileID: String?, in library: ProfileLibrary?) -> Known? {
        guard let profileID else { return nil }
        if let found = known[profileID] { return found }
        let profile = library?.profile(id: profileID) ?? ProfileLibrary.builtIn.first { $0.id == profileID }
        let made = profile?.laser.map { map -> Known in
            let colors = map.colors.isEmpty ? Self.fallbackPalette : map.colors.map { Self.rgb(LightColor($0.r, $0.g, $0.b)) }
            // Every second colour of the table, so neighbouring parts differ clearly: red, green, blue first
            // for a table in rainbow order. An even table is taken in its own order.
            let step = colors.count % 2 == 1 ? 2 : 1
            return Known(map: map, palette: colors.indices.map { colors[($0 * step) % colors.count] })
        }
        known[profileID] = .some(made)
        return made
    }

    /// Red, yellow, green, cyan, blue, pink, white: for a laser whose profile lists no colours.
    private static let fallbackPalette: [RGB] = [(1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 1, 1), (0, 0, 1), (1, 0, 1), (1, 1, 1)]

    /// Drops the animation progress of fixtures that are gone or no longer send laser bytes.
    private func forgetMissing(_ fixtures: [FixtureVisual]) {
        let present = Set(fixtures.lazy.filter { !$0.channels.isEmpty }.map(\.id))
        motions = motions.filter { present.contains($0.key) }
    }

    private func figure(_ state: LaserLayerState) -> LaserFigure {
        let kind = LaserFigureKind(pattern: state.pattern)
        let variant = LaserFigure.variant(group: state.group)
        let key = kind.rawValue * LaserFigure.variants + variant
        if let found = figures[key] { return found }
        let made = LaserFigure(kind: kind, variant: variant)
        figures[key] = made
        return made
    }

    // MARK: Drawing

    /// Opacity of the haze: the sheet itself, wherever it is.
    private static let hazeAlpha: CGFloat = 0.2
    /// Opacity of the rays, and of the glow around the creases, painted over it.
    private static let rayAlpha: CGFloat = 0.34
    /// Opacity of the core of a crease, and how much white is mixed into it: the middle of a laser beam
    /// looks nearly white.
    private static let coreAlpha: CGFloat = 0.85
    private static let coreWhite: CGFloat = 0.6
    /// A layer whose figure has more points than this shows every other ray.
    private static let mostRays = 72
    /// Widths in points (times the line weight): a ray, the glow around a crease, the core of a crease.
    private static let rayWidth: CGFloat = 0.9
    private static let glowWidth: CGFloat = 3.6
    private static let coreWidth: CGFloat = 1.2
    /// The lit aperture: a halo and a bright middle, as multiples of the lens radius.
    private static let apertureDiscs: [(grow: CGFloat, alpha: CGFloat)] = [(1.6, 0.16), (0.6, 0.9)]

    private func drawLaser(
        _ ctx: CGContext, states: [LaserLayerState], motion: [LaserMotion], slot: LaserSlot, housing: StageLayout.Fixture,
        palette: [RGB]
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Light adds up: where beams cross, and over whatever is behind them.
        ctx.setBlendMode(.plusLighter)
        ctx.setLineCap(.butt)

        // The aperture lights up in the colour of the first lit layer (white for a multicolour one).
        let lens: CGFloat = min(housing.width, housing.height) * 0.3
        if let first = states.first(where: \.on) {
            let c: RGB = first.color.map(Self.rgb) ?? (1, 1, 1)
            for disc in Self.apertureDiscs {
                let r: CGFloat = lens * disc.grow
                ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: disc.alpha)
                ctx.fillEllipse(in: CGRect(x: slot.aperture.x - r, y: slot.aperture.y - r, width: 2 * r, height: 2 * r))
            }
        }

        ctx.clip(to: slot.rect)
        // Thinner lines on a small stage.
        let weight: CGFloat = min(1.25, max(0.7, slot.rect.height / 200))
        for layer in states.indices where states[layer].on {
            let state = states[layer]
            let beam = LaserBeam(slot, LaserPlacement(state: state, motion: motion[layer], layer: layer))
            guard beam.fade > 0.01 else { continue }
            let figure = figure(state)
            rays.removeAll(keepingCapacity: true)
            for stroke in figure.strokes {
                for p in stroke.points { rays.append(beam.angle(of: p)) }
            }
            var tint: RGB = (1, 1, 1)
            if let color = state.color {
                tint = Self.rgb(color)
                paint(ctx, figure, beam, tint, only: nil, weight: weight)
            } else {
                // One colour of the laser per part of the figure. Patterns that share a figure (0, 10, 20…)
                // start from a different colour.
                let shift = abs(state.pattern) / LaserFigureKind.allCases.count
                for part in 0..<min(palette.count, figure.colors) {
                    paint(ctx, figure, beam, palette[(part + shift) % palette.count], only: (part, palette.count), weight: weight)
                }
            }
            // The cores of all the creases of the layer, nearly white, in one fill.
            gather(figure, beam, only: nil, ray: nil, crease: Self.coreWidth * weight / 2)
            guard !fan.isEmpty else { continue }
            addFan(ctx, beam, core: false)
            let w = Self.coreWhite
            ctx.setFillColor(
                red: tint.r + (1 - tint.r) * w, green: tint.g + (1 - tint.g) * w, blue: tint.b + (1 - tint.b) * w,
                alpha: Self.coreAlpha * CGFloat(beam.fade))
            ctx.fillPath()
        }
    }

    /// Paints the strokes of `figure` in one colour: all of them, or with `only` those whose colour index
    /// is `part` modulo `of`. `rays` holds the rays of the figure's points.
    private func paint(_ ctx: CGContext, _ figure: LaserFigure, _ beam: LaserBeam, _ c: RGB, only: (part: Int, of: Int)?, weight: CGFloat) {
        let fade = CGFloat(beam.fade)

        // The haze: for every stroke the wedge its sheet covers, in one fill.
        var start = 0
        for stroke in figure.strokes {
            let count = stroke.points.count
            defer { start += count }
            if let only, stroke.color % only.of != only.part { continue }
            guard count > 1 else { continue }
            var low = Double.infinity, high = -Double.infinity
            for i in 0..<count {
                guard let angle = rays[start + i] else { continue }
                low = min(low, angle)
                high = max(high, angle)
            }
            guard high - low > 1e-4 else { continue }
            ctx.move(to: beam.aperture)
            // Rounded off far out, so a wide wedge does not cut the corner near the aperture.
            let steps = Int((high - low) / 0.4) + 1
            for k in 0...steps { ctx.addLine(to: beam.point(at: low + (high - low) * Double(k) / Double(steps), distance: beam.reach)) }
            ctx.closePath()
        }
        if !ctx.isPathEmpty {
            // Without smoothing of its edges: a third of the time, and the edges of a wedge are faint, and
            // mostly under the glow of a crease anyway.
            ctx.setShouldAntialias(false)
            ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: Self.hazeAlpha * fade)
            ctx.fillPath()
            ctx.setShouldAntialias(true)
        }

        // The rays, and the glow of the creases: a thin band of light for every point of every line, a wider
        // one where the sheet has a crease.
        gather(figure, beam, only: only, ray: Self.rayWidth * weight / 2, crease: Self.glowWidth * weight / 2)
        guard !fan.isEmpty else { return }
        addFan(ctx, beam, core: true)
        ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: Self.rayAlpha * fade)
        ctx.fillPath()
    }

    /// Fills `fan` with the bands of the strokes of `figure` (all, or those of one colour as in `paint`):
    /// half-width `crease` where a sheet has a crease and for single beams, `ray` for the other points of
    /// a line (nil: none).
    private func gather(_ figure: LaserFigure, _ beam: LaserBeam, only: (part: Int, of: Int)?, ray thin: CGFloat?, crease wide: CGFloat) {
        fan.removeAll(keepingCapacity: true)
        // A figure of many points (rings inside each other, a grid) shows every other ray: fewer edges for
        // CoreGraphics, and still plenty of streaks.
        let every = rays.count > Self.mostRays ? 2 : 1
        var start = 0
        for stroke in figure.strokes {
            let count = stroke.points.count
            defer { start += count }
            if let only, stroke.color % only.of != only.part { continue }
            let smooth = stroke.corners.isEmpty
            // Where the curve carries on beyond this stroke.
            let before = smooth ? stroke.before.flatMap(beam.angle(of:)) : nil
            let after = smooth ? stroke.after.flatMap(beam.angle(of:)) : nil
            for i in 0..<count {
                guard let angle = rays[start + i] else { continue }
                let crease: Bool
                if smooth {
                    // A curved sheet has a crease where it folds over: the sides of a tube.
                    crease = LaserBeam.isFold(i > 0 ? rays[start + i - 1] : before, angle, i < count - 1 ? rays[start + i + 1] : after)
                } else {
                    crease = stroke.corners.contains(i)
                }
                if count == 1 {
                    // A single beam is a crease on its own, and a bolder one.
                    fan.append((angle, wide * 1.5))
                } else if crease {
                    fan.append((angle, wide))
                } else if let thin, i % every == 0 {
                    fan.append((angle, thin))
                }
            }
        }
    }

    /// The bands of `fan` as one shape to fill. Bands of a constant width all leave from one point, so close
    /// to the aperture they lie on top of each other, and CoreGraphics takes time with the square of their
    /// number to sort that out. So each band is added only from where it comes free of its neighbours, and
    /// with `core` the part where they overlap as one polygon: the bright heart of the fan.
    private func addFan(_ ctx: CGContext, _ beam: LaserBeam, core: Bool) {
        guard !fan.isEmpty else { return }
        fan.sort { $0.angle < $1.angle }
        let reach = Double(beam.reach)
        // Rays on top of each other count once, with the wider band.
        var kept = 0
        for i in 1..<fan.count {
            if fan[i].angle - fan[kept].angle < 1e-4 {
                fan[kept].half = max(fan[kept].half, fan[i].half)
            } else {
                kept += 1
                fan[kept] = fan[i]
            }
        }
        let count = kept + 1
        /// How far out the bands `i` and `i + 1` overlap.
        func parting(_ i: Int) -> Double {
            min(reach, Double(fan[i].half + fan[i + 1].half) / (fan[i + 1].angle - fan[i].angle))
        }
        if core, count > 1 {
            ctx.move(to: beam.aperture)
            for i in 0..<count - 1 {
                ctx.addLine(to: beam.point(at: (fan[i].angle + fan[i + 1].angle) / 2, distance: CGFloat(parting(i))))
            }
            ctx.closePath()
        }
        for i in 0..<count {
            // The two outermost bands start at the aperture: nothing covers their outer half.
            var from = 0.0
            if i > 0, i < count - 1 { from = 0.9 * min(parting(i - 1), parting(i)) }
            guard from < reach * 0.98 else { continue }
            let angle = fan[i].angle, half = fan[i].half
            let dx: CGFloat = CGFloat(cos(angle)) * half, dy: CGFloat = CGFloat(sin(angle)) * half
            let a = beam.point(at: angle, distance: CGFloat(from)), e = beam.point(at: angle, distance: beam.reach)
            ctx.move(to: CGPoint(x: a.x - dx, y: a.y - dy))
            ctx.addLine(to: CGPoint(x: e.x - dx, y: e.y - dy))
            ctx.addLine(to: CGPoint(x: e.x + dx, y: e.y + dy))
            ctx.addLine(to: CGPoint(x: a.x + dx, y: a.y + dy))
            ctx.closePath()
        }
    }

    private static func rgb(_ color: LightColor) -> RGB {
        let p = color.previewRGB
        return (CGFloat(p.r), CGFloat(p.g), CGFloat(p.b))
    }
}
