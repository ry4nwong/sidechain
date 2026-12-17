import CoreGraphics
import XCTest
@testable import RaysCore

/// The stand-in laser figures of the stage preview: their geometry, and how a layer's state and the
/// elapsed time place them (`LaserFigure`, `LaserMotion`, `LaserPlacement`).
final class LaserFigureTests: XCTestCase {
    private func state(
        on: Bool = true, group: Int = 1, pattern: Int = 0, color: LightColor? = LightColor(0, 1, 0), size: Double = 0.5,
        sizeSpeed: Double = 0, angle: Double = 0, spin: Double = 0, x: Double = 0, y: Double = 0, driftX: Double = 0,
        driftY: Double = 0
    ) -> LaserLayerState {
        LaserLayerState(
            on: on, group: group, pattern: pattern, color: color, size: size, sizeSpeed: sizeSpeed, angle: angle, spin: spin,
            x: x, y: y, driftX: driftX, driftY: driftY)
    }

    private func segments(_ figure: LaserFigure) -> Int { figure.strokes.map { max(0, $0.points.count - 1) }.reduce(0, +) }
    private func points(_ figure: LaserFigure) -> [CGPoint] { figure.strokes.flatMap(\.points) }

    // MARK: Figures

    func testPatternPicksOneOfSixFigures() {
        XCTAssertEqual(LaserFigureKind.allCases, [.fan, .circle, .tunnel, .wave, .dots, .cross])
        XCTAssertEqual((0..<6).map { LaserFigureKind(pattern: $0) }, [.fan, .circle, .tunnel, .wave, .dots, .cross])
        XCTAssertEqual(LaserFigureKind(pattern: 6), .fan)
        XCTAssertEqual(LaserFigureKind(pattern: 255), .wave, "255 % 6 = 3")
        XCTAssertEqual(LaserFigureKind(pattern: -1), .cross, "negative numbers still pick a figure")
    }

    func testGroupPicksOneOfFourVariants() {
        XCTAssertEqual((0...9).map(LaserFigure.variant(group:)), [0, 0, 1, 2, 3, 0, 1, 2, 3, 0])
        XCTAssertEqual(LaserFigure.variant(group: -3), 0)
        XCTAssertEqual(LaserFigure(pattern: 7, group: 3), LaserFigure(kind: .circle, variant: 2))
        XCTAssertEqual(LaserFigure(kind: .wave, variant: 9), LaserFigure(kind: .wave, variant: 1), "variants wrap")
    }

    func testEveryFigureStaysInsideTheUnitDiscAndIsSmall() {
        for kind in LaserFigureKind.allCases {
            for variant in 0..<LaserFigure.variants {
                let figure = LaserFigure(kind: kind, variant: variant)
                let name = "\(kind) \(variant)"
                XCTAssertEqual(figure.kind, kind)
                XCTAssertFalse(figure.strokes.isEmpty, name)
                XCTAssertLessThanOrEqual(figure.strokes.count, 40, name)
                XCTAssertLessThanOrEqual(segments(figure), 200, name)
                for stroke in figure.strokes {
                    XCTAssertFalse(stroke.points.isEmpty, name)
                    XCTAssertTrue(stroke.hue >= 0 && stroke.hue < 1, name)
                    for p in stroke.points {
                        XCTAssertTrue(p.x.isFinite && p.y.isFinite, name)
                        XCTAssertLessThanOrEqual(hypot(p.x, p.y), 1.0001, name)
                    }
                }
                // Big enough to be seen: it reaches at least 60 % of the radius somewhere.
                XCTAssertGreaterThanOrEqual(points(figure).map { hypot($0.x, $0.y) }.max() ?? 0, 0.6, name)
            }
        }
    }

    func testFiguresAndVariantsAllDiffer() {
        var seen: [LaserFigure] = []
        for kind in LaserFigureKind.allCases {
            for variant in 0..<LaserFigure.variants {
                let figure = LaserFigure(kind: kind, variant: variant)
                XCTAssertFalse(seen.contains(figure), "\(kind) \(variant) repeats another figure")
                seen.append(figure)
            }
        }
        XCTAssertEqual(seen.count, 24)
    }

    func testFanAndDotsArePointsTheOthersAreLines() {
        for variant in 0..<LaserFigure.variants {
            let fan = LaserFigure(kind: .fan, variant: variant)
            XCTAssertEqual(fan.strokes.count, 5 + 2 * variant, "beams")
            XCTAssertTrue(fan.strokes.allSatisfy { $0.points.count == 1 && $0.points[0].y == 0 }, "beam ends on a line")
            XCTAssertEqual(fan.strokes.first?.points[0].x, -1)
            XCTAssertEqual(fan.strokes.last?.points[0].x, 1)

            let dots = LaserFigure(kind: .dots, variant: variant)
            let side = 3 + variant
            XCTAssertEqual(dots.strokes.count, side * side)
            XCTAssertTrue(dots.strokes.allSatisfy { $0.points.count == 1 })

            for kind in [LaserFigureKind.circle, .tunnel, .wave, .cross] {
                XCTAssertTrue(LaserFigure(kind: kind, variant: variant).strokes.allSatisfy { $0.points.count >= 2 }, "\(kind)")
            }
        }
    }

    func testCircleIsARingOfArcsOnTheUnitCircle() {
        for variant in 0..<LaserFigure.variants {
            let circle = LaserFigure(kind: .circle, variant: variant)
            XCTAssertEqual(circle.strokes.count, 12, "twelve pieces, one hue each")
            XCTAssertEqual(Set(circle.strokes.map(\.hue)).count, 12)
            for p in points(circle) { XCTAssertEqual(hypot(p.x, p.y), 1, accuracy: 1e-9) }
            // Pieces that do not continue the one before start a new arc: one arc per variant step.
            var arcs = 0
            for (i, stroke) in circle.strokes.enumerated() {
                let previous = circle.strokes[(i + 11) % 12]
                let gap = hypot(stroke.points[0].x - previous.points.last!.x, stroke.points[0].y - previous.points.last!.y)
                if gap > 1e-6 { arcs += 1 }
            }
            XCTAssertEqual(arcs, variant + 1)
        }
    }

    func testTunnelIsClosedRingsThatShrink() {
        for variant in 0..<LaserFigure.variants {
            let tunnel = LaserFigure(kind: .tunnel, variant: variant)
            XCTAssertEqual(tunnel.strokes.count, 3 + variant)
            var lastRadius = Double.infinity
            for ring in tunnel.strokes {
                XCTAssertEqual(ring.points.first!.x, ring.points.last!.x, accuracy: 1e-9)
                XCTAssertEqual(ring.points.first!.y, ring.points.last!.y, accuracy: 1e-9)
                let xs = ring.points.map(\.x)
                let radius = Double(xs.max()! - xs.min()!) / 2
                XCTAssertLessThan(radius, lastRadius)
                lastRadius = radius
            }
            XCTAssertEqual(lastRadius, 0.25, accuracy: 0.01, "innermost ring")
        }
    }

    func testWaveHasOneCrestPerCycleAndMoreWithAHigherGroup() {
        /// The wave as one polyline: the pieces share their end points.
        func line(_ figure: LaserFigure) -> [CGPoint] {
            var out: [CGPoint] = []
            for p in points(figure) where out.last != p { out.append(p) }
            return out
        }
        for variant in 0..<LaserFigure.variants {
            let wave = LaserFigure(kind: .wave, variant: variant)
            XCTAssertEqual(wave.strokes.count, 8, "eight pieces, one hue each")
            let all = line(wave)
            XCTAssertEqual(all.count, 65, "the pieces join into one line")
            let ys = all.map(\.y)
            let crests = (1..<ys.count - 1).filter { ys[$0] > ys[$0 - 1] && ys[$0] > ys[$0 + 1] }.count
            XCTAssertEqual(crests, 2 + variant)
            XCTAssertGreaterThanOrEqual(ys.max() ?? 0, 0.35)
            XCTAssertLessThanOrEqual(ys.min() ?? 0, -0.35)
            XCTAssertEqual(Double(all.first!.x), -0.9, accuracy: 1e-9)
            XCTAssertEqual(Double(all.last!.x), 0.9, accuracy: 1e-9)
            for i in 1..<all.count { XCTAssertGreaterThan(all[i].x, all[i - 1].x, "left to right") }
        }
    }

    func testCrossIsLinesThroughTheCentre() {
        for variant in 0..<LaserFigure.variants {
            let cross = LaserFigure(kind: .cross, variant: variant)
            XCTAssertEqual(cross.strokes.count, 2 + variant)
            for line in cross.strokes {
                XCTAssertEqual(line.points.count, 2)
                XCTAssertEqual(line.points[0].x, -line.points[1].x, accuracy: 1e-9)
                XCTAssertEqual(line.points[0].y, -line.points[1].y, accuracy: 1e-9)
                XCTAssertEqual(hypot(line.points[0].x, line.points[0].y), 1, accuracy: 1e-9)
            }
        }
        // Group 1 is a plain "+": one horizontal and one vertical line.
        let plus = LaserFigure(kind: .cross, variant: 0)
        XCTAssertEqual(plus.strokes[0].points[1].x, 1, accuracy: 1e-9)
        XCTAssertEqual(plus.strokes[1].points[1].y, 1, accuracy: 1e-9)
    }

    // MARK: Motion

    func testStillLayerDoesNotMove() {
        var motion = LaserMotion()
        for _ in 0..<100 { motion.advance(state(), by: 1.0 / 30) }
        XCTAssertEqual(motion, LaserMotion())
        XCTAssertFalse(LaserMotion.isAnimated(state()))
        XCTAssertFalse(LaserMotion.isAnimated(state(on: false, color: nil, spin: 1)), "an off layer shows nothing")
        XCTAssertTrue(LaserMotion.isAnimated(state(spin: 0.1)))
        XCTAssertTrue(LaserMotion.isAnimated(state(sizeSpeed: 0.1)))
        XCTAssertTrue(LaserMotion.isAnimated(state(driftX: -0.1)))
        XCTAssertTrue(LaserMotion.isAnimated(state(driftY: 0.1)))
        XCTAssertTrue(LaserMotion.isAnimated(state(color: nil)), "the rainbow moves")
    }

    func testSpinTurnsClockwiseOrCounterClockwiseAndFasterWithTheValue() {
        func turned(_ spin: Double) -> Double {
            var motion = LaserMotion()
            for _ in 0..<3 { motion.advance(state(spin: spin), by: 1.0 / 30) }
            return LaserPlacement(state: state(spin: spin), motion: motion, layer: 0).rotation
        }
        XCTAssertGreaterThan(turned(1.0 / 32), 0, "clockwise")
        XCTAssertGreaterThan(turned(0.5), turned(1.0 / 32) * 4, "clearly faster")
        XCTAssertGreaterThan(turned(1), turned(0.5) * 1.5)
        XCTAssertEqual(turned(1), LaserMotion.spinRate(1) * 0.1 * 2 * .pi, accuracy: 1e-9)
        // The other way: the same angle, backwards (wrapped into one turn).
        XCTAssertEqual(turned(-0.5), 2 * .pi - turned(0.5), accuracy: 1e-9)
        // The slowest setting still turns visibly: a turn in under 20 s; the fastest stays smooth at 30 Hz.
        XCTAssertGreaterThanOrEqual(LaserMotion.spinRate(1.0 / 64), 0.05)
        XCTAssertLessThanOrEqual(LaserMotion.spinRate(1), 1.5)
        XCTAssertEqual(LaserMotion.spinRate(0), 0)
        XCTAssertEqual(LaserMotion.spinRate(-1), -LaserMotion.spinRate(1))
    }

    func testChangingTheSpeedDoesNotJump() {
        var motion = LaserMotion()
        for _ in 0..<45 { motion.advance(state(spin: 0.2, driftX: 0.2), by: 1.0 / 30) }
        let before = LaserPlacement(state: state(spin: 0.2, driftX: 0.2), motion: motion, layer: 0)
        // The channel jumps to full speed: the very next frame is one frame of the new speed further, not elsewhere.
        let fast = state(spin: 1, driftX: 1)
        motion.advance(fast, by: 1.0 / 30)
        let after = LaserPlacement(state: fast, motion: motion, layer: 0)
        XCTAssertEqual(after.rotation - before.rotation, LaserMotion.spinRate(1) / 30 * 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(after.slideX - before.slideX, LaserMotion.slideRate(1) / 30 * 2, accuracy: 1e-9)
    }

    func testStoppingAnAnimationReturnsToTheStaticValue() {
        var motion = LaserMotion()
        let moving = state(color: nil, sizeSpeed: 0.5, spin: 0.5, driftX: 0.5, driftY: -0.5)
        for _ in 0..<20 { motion.advance(moving, by: 1.0 / 30) }
        XCTAssertNotEqual(motion, LaserMotion())
        motion.advance(state(angle: 0.25), by: 1.0 / 30)
        XCTAssertEqual(motion, LaserMotion())
        let placement = LaserPlacement(state: state(angle: 0.25), motion: motion, layer: 0)
        XCTAssertEqual(placement.rotation, .pi / 2, accuracy: 1e-9, "a quarter of the static range is a quarter turn")
        XCTAssertEqual(placement.slideX, 0)
        XCTAssertEqual(placement.slideY, 0)
    }

    func testBadTimeStepsAreIgnored() {
        var motion = LaserMotion()
        let moving = state(spin: 0.5)
        motion.advance(moving, by: 0.1)
        let reference = motion
        for dt in [0, -1, Double.nan, Double.infinity] { motion.advance(moving, by: dt) }
        XCTAssertEqual(motion, reference)
        // A long gap (the view was hidden) counts as a short one.
        var late = LaserMotion()
        late.advance(moving, by: 30)
        var capped = LaserMotion()
        capped.advance(moving, by: LaserMotion.longestStep)
        XCTAssertEqual(late, capped)
    }

    // MARK: Placement

    func testSizeScalesTheFigureAndLayerBIsSmaller() {
        func scale(_ size: Double, layer: Int = 0) -> Double {
            LaserPlacement(state: state(size: size), motion: LaserMotion(), layer: layer).scale
        }
        XCTAssertEqual(scale(0), 0.25, accuracy: 1e-9)
        XCTAssertEqual(scale(1), 1, accuracy: 1e-9)
        XCTAssertLessThan(scale(0.25), scale(0.5))
        XCTAssertLessThan(scale(0.5), scale(0.75))
        XCTAssertEqual(scale(0.5, layer: 1), scale(0.5) * LaserPlacement.laterLayerScale, accuracy: 1e-9)
        XCTAssertEqual(scale(0.5, layer: 1), scale(0.5, layer: 3))
        XCTAssertLessThan(LaserPlacement.laterLayerScale, 0.8)
    }

    func testAnimatedSizeBreathesFasterWithTheValue() {
        func scales(_ speed: Double) -> [Double] {
            var motion = LaserMotion()
            let s = state(sizeSpeed: speed)
            return (0..<90).map { _ in
                motion.advance(s, by: 1.0 / 30)
                return LaserPlacement(state: s, motion: motion, layer: 0).scale
            }
        }
        func reversals(_ values: [Double]) -> Int {
            var count = 0
            for i in 1..<values.count - 1 {
                let before: Double = values[i] - values[i - 1]
                let after: Double = values[i + 1] - values[i]
                if before * after < 0 { count += 1 }
            }
            return count
        }
        let slow = scales(1.0 / 32), fast = scales(1)
        XCTAssertGreaterThan(fast.max()! - fast.min()!, 0.3, "a breath that is easy to see")
        XCTAssertLessThanOrEqual(fast.max()!, 1)
        XCTAssertGreaterThanOrEqual(fast.min()!, 0.2)
        XCTAssertGreaterThanOrEqual(reversals(slow), 1, "even the slowest breath turns within three seconds")
        XCTAssertGreaterThan(reversals(fast), reversals(slow) * 4)
        // It starts from the resting size: switching the zoom animation on does not jump.
        XCTAssertEqual(fast[0], LaserPlacement(state: state(), motion: LaserMotion(), layer: 0).scale, accuracy: 0.2)
    }

    func testStaticOffsetsMoveRightAndUp() {
        let placement = LaserPlacement(state: state(x: 1, y: 0.5), motion: LaserMotion(), layer: 0)
        XCTAssertEqual(placement.x, 1)
        XCTAssertEqual(placement.y, 0.5)
        XCTAssertEqual(placement.slideX, 0)
        XCTAssertEqual(placement.slideY, 0)
        let home = LaserPlacement(state: state(), motion: LaserMotion(), layer: 0)
        XCTAssertEqual([home.x, home.y, home.rotation, home.hue], [0, 0, 0, 0])
    }

    func testDriftSlidesAcrossTheSlotAndComesBack() {
        func slides(_ driftX: Double, _ driftY: Double = 0, frames: Int) -> [LaserPlacement] {
            var motion = LaserMotion()
            let s = state(driftX: driftX, driftY: driftY)
            return (0..<frames).map { _ in
                motion.advance(s, by: 1.0 / 30)
                return LaserPlacement(state: s, motion: motion, layer: 0)
            }
        }
        // Right: starts at home, grows, leaves at +1 and comes back in from −1.
        let right = slides(1, frames: 80).map(\.slideX)
        XCTAssertEqual(right[0], LaserMotion.slideRate(1) / 30 * 2, accuracy: 1e-9)
        XCTAssertTrue(right.allSatisfy { $0 >= -1 && $0 <= 1 })
        XCTAssertTrue(right.contains { $0 < -0.5 }, "wrapped around within three seconds")
        var wraps = 0
        for i in 1..<right.count {
            if right[i] < right[i - 1] { wraps += 1 } else { XCTAssertGreaterThan(right[i], right[i - 1]) }
        }
        XCTAssertEqual(wraps, 1)
        // Left and down are the mirror image; the other axis rests.
        let left = slides(-1, frames: 10)
        for (l, r) in zip(left, right) { XCTAssertEqual(l.slideX, -r, accuracy: 1e-9) }
        XCTAssertTrue(left.allSatisfy { $0.slideY == 0 })
        let down = slides(0, -0.5, frames: 10)
        XCTAssertTrue(down.allSatisfy { $0.slideY < 0 && $0.slideX == 0 })
        // Faster values cover clearly more ground.
        XCTAssertGreaterThan(slides(1, frames: 5)[4].slideX, slides(1.0 / 32, frames: 5)[4].slideX * 5)
        XCTAssertGreaterThanOrEqual(LaserMotion.slideRate(1.0 / 32), 0.03, "the slowest drift crosses the slot in about half a minute")
    }

    func testRainbowMovesOnlyWithoutAFixedColour() {
        var motion = LaserMotion()
        let rainbow = state(color: nil)
        motion.advance(rainbow, by: 0.5)
        let moved = LaserPlacement(state: rainbow, motion: motion, layer: 0).hue
        XCTAssertGreaterThan(moved, 0)
        XCTAssertLessThan(moved, 0.2, "slow: the colours drift, they do not flash")
        XCTAssertEqual(LaserPlacement(state: state(), motion: motion, layer: 0).hue, 0)
    }

    func testPlacementSurvivesBrokenNumbers() {
        let broken = state(
            size: .nan, sizeSpeed: .infinity, angle: .nan, spin: .nan, x: .infinity, y: -.infinity, driftX: .nan, driftY: .nan)
        var motion = LaserMotion()
        motion.advance(broken, by: 1.0 / 30)
        let placement = LaserPlacement(state: broken, motion: motion, layer: 0)
        for value in [placement.scale, placement.rotation, placement.x, placement.y, placement.slideX, placement.slideY, placement.hue] {
            XCTAssertTrue(value.isFinite)
        }
        XCTAssertTrue(placement.scale > 0 && placement.scale <= 1)
    }

    // MARK: Slot

    private func spec(_ kind: FixtureShape, zones: Int = 0) -> StageFixtureSpec {
        StageFixtureSpec(appearance: FixtureAppearance(kind: kind), zones: zones, cobs: 0)
    }

    private func placement(
        size: Double = 0.5, angle: Double = 0, x: Double = 0, y: Double = 0, slideX: Double = 0, slideY: Double = 0
    ) -> LaserPlacement {
        var p = LaserPlacement(state: state(size: size, angle: angle, x: x, y: y), motion: LaserMotion(), layer: 0)
        p.slideX = slideX
        p.slideY = slideY
        return p
    }

    func testLaserAloneGetsTheWholeStageAboveItsHousing() throws {
        let layout = StageLayout(size: CGSize(width: 900, height: 300), specs: [spec(.laser)])
        let slot = try XCTUnwrap(layout.laserSlot(at: 0))
        let housing = layout.fixtures[0]
        XCTAssertEqual(slot.aperture, housing.center)
        XCTAssertEqual(Double(slot.aperture.x), 450, accuracy: 1e-6, "centred")
        XCTAssertEqual(Double(slot.home.x), 450, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(slot.rect.minX, 10, "reaches the edges of the stage")
        XCTAssertGreaterThanOrEqual(slot.rect.maxX, 890)
        XCTAssertLessThanOrEqual(slot.rect.minY, 10)
        XCTAssertEqual(slot.rect.maxY, slot.aperture.y, "the beams come out of the aperture, not through the housing")
        XCTAssertTrue(CGRect(origin: .zero, size: layout.size).contains(slot.rect))
        XCTAssertGreaterThanOrEqual(slot.radius, slot.rect.height * 0.4, "the figure uses the height it has")
        XCTAssertLessThan(slot.home.y, slot.aperture.y - slot.radius, "a full-size figure clears the aperture")
        XCTAssertGreaterThanOrEqual(slot.home.y - slot.radius, slot.rect.minY)
    }

    func testOnlyLasersHaveASlotAndItStaysBetweenTheNeighbours() throws {
        let layout = StageLayout(size: CGSize(width: 900, height: 300), specs: [spec(.par, zones: 1), spec(.laser), spec(.par, zones: 1)])
        XCTAssertNil(layout.laserSlot(at: 0))
        XCTAssertNil(layout.laserSlot(at: 2))
        XCTAssertNil(layout.laserSlot(at: 3))
        XCTAssertNil(layout.laserSlot(at: -1))
        let slot = try XCTUnwrap(layout.laserSlot(at: 1))
        let between = layout.fixtures[2].center.x - layout.fixtures[1].center.x
        XCTAssertEqual(Double(slot.rect.width), Double(between), accuracy: 1e-6, "halfway to each neighbour")
        XCTAssertEqual(Double(slot.rect.midX), Double(layout.fixtures[1].center.x), accuracy: 1e-6)
        XCTAssertLessThanOrEqual(slot.radius, slot.rect.width / 2)
        // Too small a stage: nothing to draw in.
        XCTAssertNil(StageLayout(size: CGSize(width: 40, height: 20), specs: [spec(.laser)]).laserSlot(at: 0))
        XCTAssertNil(StageLayout(size: .zero, specs: [spec(.laser)]).laserSlot(at: 0))
    }

    func testStaticPlacementsStayInsideTheSlotAndSlidesLeaveIt() throws {
        for size in [CGSize(width: 900, height: 300), CGSize(width: 320, height: 420), CGSize(width: 1400, height: 180)] {
            let slot = try XCTUnwrap(StageLayout(size: size, specs: [spec(.laser)]).laserSlot(at: 0))
            for scale in [0.0, 0.5, 1.0] {
                for (x, y) in [(0.0, 0.0), (1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0), (1.0, 1.0)] {
                    let p = placement(size: scale, x: x, y: y)
                    let c = slot.center(p), r = slot.radius(p)
                    let box = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
                    XCTAssertTrue(slot.rect.insetBy(dx: -0.001, dy: -0.001).contains(box), "\(size) \(scale) \(x) \(y)")
                }
                let home = slot.center(placement(size: scale))
                XCTAssertEqual(home, slot.home)
                XCTAssertGreaterThan(slot.center(placement(size: scale, x: 1)).x, home.x - 1e-9, "positive x is right")
                XCTAssertLessThan(slot.center(placement(size: scale, y: 1)).y, home.y + 1e-9, "positive y is up")
                let r = slot.radius(placement(size: scale))
                XCTAssertGreaterThanOrEqual(slot.center(placement(size: scale, slideX: 1)).x - r, slot.rect.maxX - 0.001)
                XCTAssertLessThanOrEqual(slot.center(placement(size: scale, slideX: -1)).x + r, slot.rect.minX + 0.001)
                XCTAssertLessThanOrEqual(slot.center(placement(size: scale, slideY: 1)).y + r, slot.rect.minY + 0.001)
                XCTAssertGreaterThanOrEqual(slot.center(placement(size: scale, slideY: -1)).y - r, slot.rect.maxY - 0.001)
            }
            // On a wide stage a static offset is a real move, not a nudge.
            if size.width >= 900 {
                let moved = slot.center(placement(x: 1)).x - slot.home.x
                XCTAssertGreaterThan(moved, slot.radius)
            }
        }
    }

    func testPointsTurnClockwiseAndScaleAboutTheCentre() throws {
        let slot = try XCTUnwrap(StageLayout(size: CGSize(width: 900, height: 300), specs: [spec(.laser)]).laserSlot(at: 0))
        let still = placement(size: 1)
        XCTAssertEqual(slot.point(.zero, still), slot.home)
        let right = slot.point(CGPoint(x: 1, y: 0), still)
        XCTAssertEqual(Double(right.x), Double(slot.home.x + slot.radius), accuracy: 1e-9)
        XCTAssertEqual(Double(right.y), Double(slot.home.y), accuracy: 1e-9)
        let up = slot.point(CGPoint(x: 0, y: 1), still)
        XCTAssertEqual(Double(up.y), Double(slot.home.y - slot.radius), accuracy: 1e-9, "unit y is up, the stage's y is down")
        // A quarter turn clockwise takes the top of the figure to the right.
        let turned = slot.point(CGPoint(x: 0, y: 1), placement(size: 1, angle: 0.25))
        XCTAssertEqual(Double(turned.x), Double(slot.home.x + slot.radius), accuracy: 1e-9)
        XCTAssertEqual(Double(turned.y), Double(slot.home.y), accuracy: 1e-9)
        // Half the scale, half the distance.
        let small = placement(size: 1.0 / 3)
        XCTAssertEqual(small.scale, 0.5, accuracy: 1e-9)
        XCTAssertEqual(Double(slot.point(CGPoint(x: 1, y: 0), small).x), Double(slot.home.x + slot.radius / 2), accuracy: 1e-9)
        XCTAssertEqual(LaserSlot.Transform(slot, small).radius, slot.radius(small))
        XCTAssertEqual(LaserSlot.Transform(slot, small).center, slot.center(small))
    }
}
