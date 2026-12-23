import CoreGraphics
import XCTest
@testable import SidechainCore

/// The stand-in laser figures of the stage preview: their geometry, how a layer's state and the elapsed
/// time place them, and where their light goes on the stage (`LaserFigure`, `LaserMotion`,
/// `LaserPlacement`, `LaserSlot`, `LaserBeam`).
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

    private func points(_ figure: LaserFigure) -> [CGPoint] { figure.strokes.flatMap(\.points) }
    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double { Double(hypot(a.x - b.x, a.y - b.y)) }
    private func all(_ kind: LaserFigureKind) -> [LaserFigure] { (0..<LaserFigure.variants).map { LaserFigure(kind: kind, variant: $0) } }

    // MARK: Figures

    /// The points of a stroke where it has a corner.
    private func corners(_ stroke: LaserFigure.Stroke) -> [CGPoint] { stroke.corners.map { stroke.points[$0] } }
    private func radius(_ p: CGPoint) -> Double { Double(hypot(p.x, p.y)) }

    func testPatternPicksOneOfTenFigures() {
        let kinds: [LaserFigureKind] = [.rings, .tubes, .square, .boxes, .star, .stars, .wave, .burst, .grid, .beams]
        XCTAssertEqual(LaserFigureKind.allCases, kinds)
        XCTAssertEqual((0..<10).map { LaserFigureKind(pattern: $0) }, kinds)
        XCTAssertEqual(LaserFigureKind(pattern: 10), .rings)
        XCTAssertEqual(LaserFigureKind(pattern: 255), .stars, "255 % 10 = 5")
        XCTAssertEqual(LaserFigureKind(pattern: -1), .beams, "negative numbers still pick a figure")
    }

    func testGroupPicksOneOfFourVariants() {
        XCTAssertEqual((0...9).map(LaserFigure.variant(group:)), [0, 0, 1, 2, 3, 0, 1, 2, 3, 0])
        XCTAssertEqual(LaserFigure.variant(group: -3), 0)
        XCTAssertEqual(LaserFigure(pattern: 11, group: 3), LaserFigure(kind: .tubes, variant: 2))
        XCTAssertEqual(LaserFigure(kind: .wave, variant: 9), LaserFigure(kind: .wave, variant: 1), "variants wrap")
    }

    func testEveryFigureStaysInsideTheUnitCircleAndIsSmall() {
        for kind in LaserFigureKind.allCases {
            for (variant, figure) in all(kind).enumerated() {
                let name = "\(kind) \(variant)"
                XCTAssertEqual(figure.kind, kind)
                XCTAssertFalse(figure.strokes.isEmpty, name)
                XCTAssertLessThanOrEqual(figure.strokes.count, 13, name)
                XCTAssertLessThanOrEqual(points(figure).count, 160, "the points one layer projects every frame: \(name)")
                for stroke in figure.strokes {
                    XCTAssertFalse(stroke.points.isEmpty, name)
                    for p in stroke.points {
                        XCTAssertTrue(p.x.isFinite && p.y.isFinite, name)
                        XCTAssertLessThanOrEqual(hypot(p.x, p.y), 1.0001, name)
                    }
                    // Sampled closely, and no two points on top of each other.
                    for i in 1..<stroke.points.count {
                        let step = distance(stroke.points[i - 1], stroke.points[i])
                        XCTAssertGreaterThan(step, 0.01, name)
                        XCTAssertLessThan(step, 0.25, name)
                    }
                    // Corners are points of the line, in order, each once.
                    XCTAssertEqual(stroke.corners, Array(Set(stroke.corners)).sorted(), name)
                    XCTAssertTrue(stroke.corners.allSatisfy { stroke.points.indices.contains($0) }, name)
                }
                // It fills its space: somewhere it reaches at least 85 % of the radius.
                XCTAssertGreaterThanOrEqual(points(figure).map { hypot($0.x, $0.y) }.max() ?? 0, 0.85, name)
            }
        }
    }

    func testFiguresAndVariantsAllDiffer() {
        var seen: [LaserFigure] = []
        for kind in LaserFigureKind.allCases {
            for (variant, figure) in all(kind).enumerated() {
                XCTAssertFalse(seen.contains(figure), "\(kind) \(variant) repeats another figure")
                seen.append(figure)
            }
        }
        XCTAssertEqual(seen.count, 40)
    }

    func testPartsOfAFigureGetColoursOfTheirOwn() {
        for kind in LaserFigureKind.allCases {
            for (variant, figure) in all(kind).enumerated() {
                let name = "\(kind) \(variant)"
                let used = Set(figure.strokes.map(\.color))
                // 0, 1, 2… without a gap, and few enough that every colour of a laser with six is used once at most.
                XCTAssertEqual(used, Set(0..<figure.colors), name)
                XCTAssertLessThanOrEqual(figure.colors, 6, name)
                XCTAssertGreaterThanOrEqual(figure.colors, 2, "every figure has something to colour differently: \(name)")
                switch kind {
                case .grid: XCTAssertEqual(figure.colors, 2, "rows and columns")
                case .burst: XCTAssertEqual(figure.colors, 3, "hub, long spokes, short spokes")
                case .beams: XCTAssertEqual(figure.strokes.map(\.color), (0..<figure.strokes.count).map { $0 % 6 }, name)
                default: XCTAssertEqual(figure.strokes.map(\.color), Array(0..<figure.strokes.count), "one colour per part: \(name)")
                }
            }
        }
    }

    func testStraightLinesAreSampledAndKeepTheirCorners() {
        // One edge of length 1: eight pieces, both ends are corners.
        let edge = LaserFigure.Stroke(through: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], color: 3)
        XCTAssertEqual(edge.points.count, 9)
        XCTAssertEqual(edge.corners, [0, 8])
        XCTAssertEqual(edge.color, 3)
        XCTAssertFalse(edge.isClosed)
        for (i, p) in edge.points.enumerated() {
            XCTAssertEqual(Double(p.x), Double(i) / 8, accuracy: 1e-12)
            XCTAssertEqual(p.y, 0)
        }
        // A closed triangle: its first corner is listed once.
        let a = CGPoint(x: 0, y: 0), b = CGPoint(x: 0.5, y: 0), c = CGPoint(x: 0, y: 0.25)
        let triangle = LaserFigure.Stroke(through: [a, b, c, a], color: 0)
        XCTAssertTrue(triangle.isClosed)
        XCTAssertEqual(triangle.corners.count, 3)
        XCTAssertEqual(corners(triangle), [a, b, c])
        XCTAssertEqual(triangle.points.count, 4 + 4 + 2 + 1, "4, 4 and 2 pieces, and the closing point")
        // A short edge stays one piece; a single point is a corner on its own.
        XCTAssertEqual(LaserFigure.Stroke(through: [a, CGPoint(x: 0.05, y: 0)], color: 0).points.count, 2)
        let dot = LaserFigure.Stroke(through: [b], color: 0)
        XCTAssertEqual(dot.points, [b])
        XCTAssertEqual(dot.corners, [0])
        // A curve has no corners.
        XCTAssertEqual(LaserFigure.Stroke(curve: [a, b, c], color: 1).corners, [])
    }

    func testCurvesKnowHowTheyCarryOn() {
        // A closed curve carries on into itself.
        let ring = LaserFigure(kind: .rings, variant: 1).strokes[0]
        XCTAssertEqual(ring.before, ring.points[ring.points.count - 2])
        XCTAssertEqual(ring.after, ring.points[1])
        // A circle in three arcs: each arc carries on into the next, the last into the first.
        let arcs = LaserFigure(kind: .rings, variant: 0).strokes
        for (i, arc) in arcs.enumerated() {
            let previous = arcs[(i + 2) % 3], next = arcs[(i + 1) % 3]
            XCTAssertEqual(arc.before, previous.points[previous.points.count - 2])
            XCTAssertEqual(arc.after, next.points[1])
        }
        // A wave in four pieces: the two ends of the wave are real ends.
        let wave = LaserFigure(kind: .wave, variant: 0).strokes
        XCTAssertNil(wave[0].before)
        XCTAssertEqual(wave[0].after, wave[1].points[1])
        XCTAssertEqual(wave[2].before, wave[1].points[9])
        XCTAssertNil(wave[3].after)
        // Two separate lines do not carry on into each other; lines with corners never do.
        for line in LaserFigure(kind: .wave, variant: 1).strokes {
            XCTAssertNil(line.before)
            XCTAssertNil(line.after)
        }
        for kind in [LaserFigureKind.square, .boxes, .stars, .grid, .beams] {
            for figure in all(kind) {
                XCTAssertTrue(figure.strokes.allSatisfy { $0.before == nil && $0.after == nil }, "\(kind)")
            }
        }
        // The hub of a burst is a closed curve, its spokes are not curves.
        let burst = LaserFigure(kind: .burst, variant: 0).strokes
        XCTAssertNotNil(burst[0].before)
        XCTAssertNil(burst[1].before)
    }

    func testRingsAreCirclesInsideEachOther() {
        let figures = all(.rings)
        // One circle: three arcs that join into it, one colour each.
        XCTAssertEqual(figures[0].strokes.count, 3)
        for (i, arc) in figures[0].strokes.enumerated() {
            XCTAssertEqual(arc.corners, [], "smooth")
            XCTAssertFalse(arc.isClosed)
            XCTAssertEqual(arc.points.count, 17)
            for p in arc.points { XCTAssertEqual(radius(p), 1, accuracy: 1e-9) }
            let next = figures[0].strokes[(i + 1) % 3]
            XCTAssertEqual(distance(arc.points.last!, next.points[0]), 0, accuracy: 1e-9, "the arcs share their end points")
        }
        XCTAssertEqual(Double(figures[0].strokes[0].points[0].y), 1, accuracy: 1e-9, "it starts at the top")
        XCTAssertGreaterThan(figures[0].strokes[0].points[1].x, 0, "and runs clockwise")
        for count in 2...4 {
            let rings = figures[count - 1].strokes
            XCTAssertEqual(rings.count, count)
            var last = Double.infinity
            for ring in rings {
                XCTAssertTrue(ring.isClosed)
                XCTAssertEqual(ring.corners, [])
                let r = radius(ring.points[0])
                for p in ring.points { XCTAssertEqual(radius(p), r, accuracy: 1e-9) }
                XCTAssertLessThan(r, last - 0.15, "clearly apart")
                last = r
            }
            XCTAssertEqual(radius(rings[0].points[0]), 1, accuracy: 1e-9)
            XCTAssertEqual(last, 0.38, accuracy: 1e-9, "the innermost ring")
        }
    }

    func testTubesAreSmallCirclesInARowThatDoNotTouch() {
        for (variant, figure) in all(.tubes).enumerated() {
            XCTAssertEqual(figure.strokes.count, 3 + variant)
            var centres: [Double] = []
            var size = 0.0
            for tube in figure.strokes {
                XCTAssertTrue(tube.isClosed)
                XCTAssertEqual(tube.corners, [])
                XCTAssertEqual(tube.points.count, 17)
                let xs = tube.points.map { Double($0.x) }, ys = tube.points.map { Double($0.y) }
                centres.append((xs.max()! + xs.min()!) / 2)
                size = (xs.max()! - xs.min()!) / 2
                XCTAssertEqual((ys.max()! + ys.min()!) / 2, 0, accuracy: 1e-9, "on one line")
            }
            XCTAssertLessThanOrEqual(size, 0.3 + 1e-9)
            for i in 1..<centres.count { XCTAssertGreaterThan(centres[i] - centres[i - 1], 2 * size + 0.02, "a gap between the tubes") }
            XCTAssertEqual(centres.first!, -centres.last!, accuracy: 1e-9, "centred")
        }
    }

    func testSquaresAndBoxesHaveFourCorners() {
        let squares = all(.square)
        // One square: four sides, one colour each, that join at the corners.
        XCTAssertEqual(squares[0].strokes.count, 4)
        for (i, side) in squares[0].strokes.enumerated() {
            XCTAssertEqual(side.corners, [0, side.points.count - 1], "its two ends")
            let from = side.points[0], to = side.points.last!
            XCTAssertEqual(distance(to, squares[0].strokes[(i + 1) % 4].points[0]), 0, accuracy: 1e-9)
            XCTAssertEqual(distance(from, to), 2.0.squareRoot(), accuracy: 1e-9, "corners on the unit circle")
            XCTAssertTrue(abs(from.x - to.x) < 1e-9 || abs(from.y - to.y) < 1e-9, "upright")
            // The points in between lie on the side.
            for p in side.points { XCTAssertEqual(distance(from, p) + distance(p, to), distance(from, to), accuracy: 1e-9) }
        }
        for count in 2...4 {
            let nested = squares[count - 1].strokes
            XCTAssertEqual(nested.count, count)
            for (i, square) in nested.enumerated() {
                XCTAssertTrue(square.isClosed)
                let found = corners(square)
                XCTAssertEqual(found.count, 4)
                for p in found { XCTAssertEqual(radius(p), pow(0.66, Double(i)), accuracy: 1e-9) }
                // Every other one stands on a corner.
                XCTAssertEqual(abs(found[0].x) < 1e-9, i % 2 == 1)
            }
        }
        for (variant, figure) in all(.boxes).enumerated() {
            XCTAssertEqual(figure.strokes.count, [2, 3, 4, 6][variant])
            var boxes: [CGRect] = []
            for box in figure.strokes {
                XCTAssertTrue(box.isClosed)
                XCTAssertEqual(box.corners.count, 4)
                let xs = box.points.map(\.x), ys = box.points.map(\.y)
                let rect = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                XCTAssertEqual(Double(rect.width), Double(rect.height), accuracy: 1e-9, "square")
                for corner in corners(box) {
                    XCTAssertTrue(abs(corner.x - rect.minX) < 1e-9 || abs(corner.x - rect.maxX) < 1e-9)
                    XCTAssertTrue(abs(corner.y - rect.minY) < 1e-9 || abs(corner.y - rect.maxY) < 1e-9)
                }
                for other in boxes { XCTAssertFalse(rect.insetBy(dx: -0.02, dy: -0.02).intersects(other), "apart") }
                boxes.append(rect)
            }
        }
    }

    func testStarsHaveFiveTips() {
        /// Tips and inner corners of a closed star around `centre`: five each, at two radii.
        func check(_ star: LaserFigure.Stroke, centre: CGPoint, _ name: String) -> Double {
            XCTAssertTrue(star.isClosed, name)
            let found = corners(star).map { distance($0, centre) }
            XCTAssertEqual(found.count, 10, name)
            let tip = found.max() ?? 0
            for (i, r) in found.enumerated() { XCTAssertEqual(r, i % 2 == 0 ? tip : tip * 0.42, accuracy: 1e-9, name) }
            return tip
        }
        let figures = all(.star)
        // One star: five arms of two edges, one colour each, tips on the unit circle, one of them straight up.
        XCTAssertEqual(figures[0].strokes.count, 5)
        for (i, arm) in figures[0].strokes.enumerated() {
            let found = corners(arm)
            XCTAssertEqual(found.count, 3)
            XCTAssertEqual(arm.corners.first, 0)
            XCTAssertEqual(arm.corners.last, arm.points.count - 1)
            XCTAssertEqual(radius(found[1]), 1, accuracy: 1e-9, "the tip")
            XCTAssertEqual(radius(found[0]), 0.42, accuracy: 1e-9, "the inner corner")
            XCTAssertEqual(distance(found[2], figures[0].strokes[(i + 1) % 5].points[0]), 0, accuracy: 1e-9, "the arms join")
        }
        XCTAssertEqual(Double(corners(figures[0].strokes[0])[1].y), 1, accuracy: 1e-9)
        // With a second shape: the outer one first, the star inside it.
        XCTAssertEqual(check(figures[1].strokes[0], centre: .zero, "star in star"), 1, accuracy: 1e-9)
        XCTAssertEqual(check(figures[1].strokes[1], centre: .zero, "star in star"), 0.5, accuracy: 1e-9)
        XCTAssertEqual(figures[2].strokes[0].corners.count, 4, "a square")
        XCTAssertLessThan(check(figures[2].strokes[1], centre: .zero, "star in square"), 0.7, "inside the square")
        XCTAssertEqual(figures[3].strokes[0].corners, [], "a circle")
        XCTAssertTrue(figures[3].strokes[0].isClosed)
        XCTAssertLessThan(check(figures[3].strokes[1], centre: .zero, "star in circle"), 0.9, "inside the circle")
        for variant in 1...3 { XCTAssertEqual(figures[variant].strokes.count, 2) }

        for (variant, figure) in all(.stars).enumerated() {
            XCTAssertEqual(figure.strokes.count, 2 + variant)
            var lastY = Double.infinity
            for star in figure.strokes {
                let ys = star.points.map { Double($0.y) }
                // A star with one tip up reaches its radius above its centre and cos 36° of it below.
                let size = (ys.max()! - ys.min()!) / (1 + cos(Double.pi / 5))
                let tip = check(star, centre: CGPoint(x: 0, y: ys.max()! - size), "column \(variant)")
                XCTAssertEqual(tip, size, accuracy: 1e-9)
                XCTAssertGreaterThan(tip, 0.15)
                XCTAssertEqual(Double(star.points[0].x), 0, accuracy: 1e-9, "one above the other")
                XCTAssertLessThan(ys.max()!, lastY, "they do not overlap")
                lastY = ys.min()!
            }
        }
    }

    func testWaveHasOneCrestPerCycle() {
        func crests(_ ys: [Double]) -> Int { (1..<ys.count - 1).filter { ys[$0] > ys[$0 - 1] && ys[$0] > ys[$0 + 1] }.count }
        let figures = all(.wave)
        for variant in [0, 2] {
            // One line: four pieces that join, one colour each.
            let pieces = figures[variant].strokes
            XCTAssertEqual(pieces.count, 4)
            XCTAssertTrue(pieces.allSatisfy { $0.corners.isEmpty && !$0.isClosed && $0.points.count == 11 })
            var line: [CGPoint] = []
            for p in points(figures[variant]) where line.last != p { line.append(p) }
            XCTAssertEqual(line.count, 41, "the pieces share their end points")
            XCTAssertEqual(crests(line.map { Double($0.y) }), variant == 0 ? 2 : 3)
            XCTAssertEqual(Double(line.first!.x), -0.9, accuracy: 1e-9)
            XCTAssertEqual(Double(line.last!.x), 0.9, accuracy: 1e-9)
            for i in 1..<line.count { XCTAssertGreaterThan(line[i].x, line[i - 1].x, "left to right") }
        }
        for variant in [1, 3] {
            // Two lines, one above the other and mirrored: they never cross.
            let lines = figures[variant].strokes
            XCTAssertEqual(lines.count, 2)
            XCTAssertTrue(lines.allSatisfy { $0.corners.isEmpty && $0.points.count == 41 })
            XCTAssertEqual(crests(lines[0].points.map { Double($0.y) }), variant == 1 ? 2 : 3)
            for (upper, lower) in zip(lines[0].points, lines[1].points) {
                XCTAssertEqual(upper.x, lower.x)
                XCTAssertEqual(Double(upper.y), -Double(lower.y), accuracy: 1e-9)
                XCTAssertGreaterThan(upper.y, 0.04)
            }
        }
    }

    func testBurstIsSpokesAroundAHub() {
        for (variant, figure) in all(.burst).enumerated() {
            let spokes = 6 + 2 * variant
            XCTAssertEqual(figure.strokes.count, spokes + 1)
            let hub = figure.strokes[0]
            XCTAssertTrue(hub.isClosed)
            XCTAssertEqual(hub.corners, [])
            XCTAssertEqual(hub.color, 0)
            for p in hub.points { XCTAssertEqual(radius(p), 0.14, accuracy: 1e-9) }
            for (i, spoke) in figure.strokes.dropFirst().enumerated() {
                XCTAssertEqual(spoke.corners, [0, spoke.points.count - 1])
                let from = spoke.points[0], to = spoke.points.last!
                XCTAssertEqual(radius(from), 0.14, accuracy: 1e-9, "it starts on the hub")
                XCTAssertEqual(radius(to), i % 2 == 0 ? 1 : 0.7, accuracy: 1e-9)
                XCTAssertEqual(spoke.color, i % 2 == 0 ? 1 : 2, "long and short spokes differ")
                // Straight out from the centre.
                for p in spoke.points { XCTAssertEqual(Double(p.x * to.y - p.y * to.x), 0, accuracy: 1e-9) }
            }
            XCTAssertEqual(Double(figure.strokes[1].points.last!.y), 1, accuracy: 1e-9, "the first spoke points up")
        }
    }

    func testGridLinesHaveACornerAtEveryCrossing() {
        for (variant, figure) in all(.grid).enumerated() {
            let cells = 2 + variant
            XCTAssertEqual(figure.strokes.count, 2 * (cells + 1))
            var nodes: [String: Int] = [:]
            for (i, line) in figure.strokes.enumerated() {
                XCTAssertFalse(line.isClosed)
                let horizontal = i <= cells
                XCTAssertEqual(line.color, horizontal ? 0 : 1)
                let found = corners(line)
                XCTAssertEqual(found.count, cells + 1)
                for p in line.points {
                    XCTAssertEqual(Double(horizontal ? p.y : p.x), Double(horizontal ? found[0].y : found[0].x), accuracy: 1e-12)
                }
                for p in found {
                    // Rounded, so the same crossing reached along a row and along a column counts as one.
                    nodes["\(Int((p.x * 1000).rounded())) \(Int((p.y * 1000).rounded()))", default: 0] += 1
                }
            }
            XCTAssertEqual(nodes.count, (cells + 1) * (cells + 1))
            XCTAssertTrue(nodes.values.allSatisfy { $0 == 2 }, "every crossing is on one row and one column")
        }
    }

    func testBeamsAreSinglePointsInARow() {
        for (variant, figure) in all(.beams).enumerated() {
            XCTAssertEqual(figure.strokes.count, 3 + 2 * variant)
            XCTAssertTrue(figure.strokes.allSatisfy { $0.points.count == 1 && $0.points[0].y == 0 && !$0.isClosed && $0.corners == [0] })
            XCTAssertEqual(figure.strokes.first?.points[0].x, -1)
            XCTAssertEqual(figure.strokes.last?.points[0].x, 1)
            XCTAssertEqual(Double(figure.strokes[figure.strokes.count / 2].points[0].x), 0, accuracy: 1e-9, "one straight ahead")
        }
        // Only the beams are single points: every other figure is made of lines.
        for kind in LaserFigureKind.allCases where kind != .beams {
            for figure in all(kind) { XCTAssertTrue(figure.strokes.allSatisfy { $0.points.count >= 2 }, "\(kind)") }
        }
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
        XCTAssertFalse(LaserMotion.isAnimated(state(color: nil)), "the colours of a multicolour layer stand still")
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

    func testStaticOffsetsAreKeptAsTheyAre() {
        let placement = LaserPlacement(state: state(x: 1, y: 0.5), motion: LaserMotion(), layer: 0)
        XCTAssertEqual(placement.x, 1)
        XCTAssertEqual(placement.y, 0.5)
        XCTAssertEqual(placement.slideX, 0)
        XCTAssertEqual(placement.slideY, 0)
        let home = LaserPlacement(state: state(), motion: LaserMotion(), layer: 0)
        XCTAssertEqual([home.x, home.y, home.rotation], [0, 0, 0])
    }

    func testDriftSlidesThroughThePictureAndComesBack() {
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
        XCTAssertGreaterThanOrEqual(LaserMotion.slideRate(1.0 / 32), 0.03, "the slowest drift sweeps through in about half a minute")
    }

    func testPlacementSurvivesBrokenNumbers() {
        let broken = state(
            size: .nan, sizeSpeed: .infinity, angle: .nan, spin: .nan, x: .infinity, y: -.infinity, driftX: .nan, driftY: .nan)
        var motion = LaserMotion()
        motion.advance(broken, by: 1.0 / 30)
        let placement = LaserPlacement(state: broken, motion: motion, layer: 0)
        for value in [placement.scale, placement.rotation, placement.x, placement.y, placement.slideX, placement.slideY] {
            XCTAssertTrue(value.isFinite)
        }
        XCTAssertTrue(placement.scale > 0 && placement.scale <= 1)
    }

    // MARK: Slot and beam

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

    private func slot(_ size: CGSize = CGSize(width: 900, height: 300)) throws -> LaserSlot {
        try XCTUnwrap(StageLayout(size: size, specs: [spec(.laser)]).laserSlot(at: 0))
    }

    /// Angles (degrees from straight up, clockwise) of the rays of a circle of the figure's full size.
    private func circleAngles(_ beam: LaserBeam) -> [Double] {
        (0..<72).compactMap { i -> Double? in
            let a = Double(i) / 72 * 2 * .pi
            return beam.angle(of: CGPoint(x: cos(a), y: sin(a))).map { $0 * 180 / .pi }
        }
    }

    func testTheSlotIsTheStageAboveTheAperture() throws {
        let layout = StageLayout(size: CGSize(width: 900, height: 300), specs: [spec(.par, zones: 1), spec(.laser), spec(.par, zones: 1)])
        XCTAssertNil(layout.laserSlot(at: 0))
        XCTAssertNil(layout.laserSlot(at: 2))
        XCTAssertNil(layout.laserSlot(at: 3))
        XCTAssertNil(layout.laserSlot(at: -1))
        let slot = try XCTUnwrap(layout.laserSlot(at: 1))
        XCTAssertEqual(slot.aperture, layout.fixtures[1].center)
        XCTAssertEqual(slot.rect, CGRect(x: 0, y: 0, width: 900, height: slot.aperture.y), "the beams pass over the other lights")
        // From the aperture the rays leave the slot whichever way they point.
        for corner in [CGPoint(x: slot.rect.minX, y: slot.rect.minY), CGPoint(x: slot.rect.maxX, y: slot.rect.minY)] {
            XCTAssertGreaterThanOrEqual(Double(slot.reach), distance(corner, slot.aperture))
        }
        // Too small a stage: nothing to draw in.
        XCTAssertNil(StageLayout(size: CGSize(width: 40, height: 20), specs: [spec(.laser)]).laserSlot(at: 0))
        XCTAssertNil(StageLayout(size: .zero, specs: [spec(.laser)]).laserSlot(at: 0))
    }

    func testTheFanGoesUpAndOutOfThePicture() throws {
        for size in [CGSize(width: 900, height: 300), CGSize(width: 320, height: 420), CGSize(width: 1400, height: 180)] {
            let slot = try slot(size)
            for scale in [0.0, 0.5, 1.0] {
                let beam = LaserBeam(slot, placement(size: scale))
                XCTAssertEqual(beam.fade, 1)
                XCTAssertEqual(beam.aperture, slot.aperture)
                XCTAssertEqual(beam.reach, slot.reach)
                // The middle of the figure goes straight up.
                let middle = try XCTUnwrap(beam.angle(of: .zero))
                XCTAssertEqual(middle, 0, accuracy: 1e-12)
                let top = beam.point(at: middle, distance: beam.reach)
                XCTAssertEqual(Double(top.x), Double(slot.aperture.x), accuracy: 1e-6)
                XCTAssertLessThan(top.y, slot.rect.minY, "past the top edge")
                XCTAssertEqual(beam.point(at: middle, distance: 0), slot.aperture)
                // Every ray of the figure rises and ends outside the slot: the outline never shows.
                let angles = circleAngles(beam)
                XCTAssertEqual(angles.count, 72, "\(size) \(scale)")
                XCTAssertTrue(angles.allSatisfy { abs($0) < 90 })
                for i in 0..<72 {
                    let a = Double(i) / 72 * 2 * .pi
                    let angle = try XCTUnwrap(beam.angle(of: CGPoint(x: cos(a), y: sin(a))))
                    let end = beam.point(at: angle, distance: beam.reach)
                    XCTAssertFalse(slot.rect.insetBy(dx: 1, dy: 1).contains(end))
                    XCTAssertEqual(distance(end, slot.aperture), Double(slot.reach), accuracy: 1e-6)
                }
                // Left and right alike.
                XCTAssertEqual(angles.max()!, -angles.min()!, accuracy: 1e-6)
            }
        }
    }

    func testSizeOpensTheFan() throws {
        let slot = try slot()
        func halfAngle(_ size: Double) -> Double { circleAngles(LaserBeam(slot, placement(size: size))).max()! }
        XCTAssertEqual(halfAngle(0), asin(0.25 * LaserBeam.fullOpening) * 180 / .pi, accuracy: 0.5, "a tight bundle")
        XCTAssertLessThan(halfAngle(0), 15)
        XCTAssertGreaterThan(halfAngle(0.5), halfAngle(0) * 2)
        XCTAssertGreaterThan(halfAngle(1), 50, "a wide fan")
        XCTAssertLessThan(halfAngle(1), 65, "that still passes overhead: nothing points at the floor")
        XCTAssertEqual(LaserBeam(slot, placement(size: 1)).opening, LaserBeam.fullOpening)
    }

    func testRotationTurnsTheFigureAboutTheBeam() throws {
        let slot = try slot()
        let corner = CGPoint(x: 0, y: 1)
        let still = try XCTUnwrap(LaserBeam(slot, placement(size: 1)).angle(of: corner))
        XCTAssertEqual(still, 0, accuracy: 1e-12, "the top of the figure is straight up")
        // A quarter turn clockwise takes the top of the figure to the right-hand side of the fan.
        let turned = LaserBeam(slot, placement(size: 1, angle: 0.25))
        let quarter = try XCTUnwrap(turned.angle(of: corner))
        XCTAssertEqual(quarter, atan2(LaserBeam.fullOpening, 1), accuracy: 1e-9)
        XCTAssertGreaterThan(turned.point(at: quarter, distance: 100).x, slot.aperture.x)
        // Half a turn: it is the bottom now, still in the middle.
        let half = try XCTUnwrap(LaserBeam(slot, placement(size: 1, angle: 0.5)).angle(of: corner))
        XCTAssertEqual(half, 0, accuracy: 1e-9)
        // The fan of a circle looks the same however it is turned.
        let eighth = circleAngles(LaserBeam(slot, placement(size: 1, angle: 0.125)))
        XCTAssertEqual(eighth.max()!, circleAngles(LaserBeam(slot, placement(size: 1))).max()!, accuracy: 0.5)
    }

    func testStaticAimTiltsAndLiftsTheFan() throws {
        let slot = try slot()
        let home = LaserBeam(slot, placement())
        XCTAssertEqual(home.tilt, 0)
        XCTAssertEqual(home.lift, 1)
        // x: the whole fan leans, right for positive values, without changing its opening.
        let right = LaserBeam(slot, placement(x: 1))
        XCTAssertEqual(right.tilt * 180 / .pi, 55, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(right.angle(of: .zero)) * 180 / .pi, 55, accuracy: 1e-9)
        XCTAssertGreaterThan(right.point(at: right.tilt, distance: 100).x, slot.aperture.x)
        XCTAssertLessThan(right.point(at: right.tilt, distance: 100).y, slot.aperture.y, "still upwards")
        let a = circleAngles(right), b = circleAngles(home)
        XCTAssertEqual(a.max()! - a.min()!, b.max()! - b.min()!, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(LaserBeam(slot, placement(x: -1)).angle(of: .zero)) * 180 / .pi, -55, accuracy: 1e-9)
        // y: up passes higher overhead, so the fan narrows; down opens it.
        let up = circleAngles(LaserBeam(slot, placement(y: 1))), down = circleAngles(LaserBeam(slot, placement(y: -1)))
        XCTAssertLessThan(up.max()!, b.max()! - 5)
        XCTAssertGreaterThan(down.max()!, b.max()! + 5)
        XCTAssertEqual(up.max()!, -up.min()!, accuracy: 1e-6, "still upright")
    }

    func testSlidesSweepTheFanOutOfThePicture() throws {
        let slot = try slot()
        for size in [0.0, 0.5, 1.0] {
            // Sideways: it leans further and further and has faded out when it jumps to the other side.
            var last = -Double.infinity
            for step in -20...20 {
                let s = Double(step) / 20
                let beam = LaserBeam(slot, placement(size: size, slideX: s))
                XCTAssertGreaterThan(beam.tilt, last, "to the right all the way")
                last = beam.tilt
                XCTAssertEqual(beam.fade, abs(s) < 0.85 ? 1 : beam.fade)
                XCTAssertTrue(beam.fade >= 0 && beam.fade <= 1)
            }
            XCTAssertEqual(LaserBeam(slot, placement(size: size, slideX: 1)).fade, 0)
            XCTAssertEqual(LaserBeam(slot, placement(size: size, slideX: -1)).fade, 0)
            XCTAssertEqual(LaserBeam(slot, placement(size: size, slideX: 1)).tilt * 180 / .pi, 110, accuracy: 1e-9)
            // Upwards: from the floor (no ray rises), opening wide, then narrowing overhead until it fades.
            let floor = LaserBeam(slot, placement(size: size, slideY: -1))
            XCTAssertEqual(circleAngles(floor), [], "sunk to the floor")
            XCTAssertNil(floor.angle(of: .zero))
            var lift = -Double.infinity
            for step in -20...20 {
                let beam = LaserBeam(slot, placement(size: size, slideY: Double(step) / 20))
                XCTAssertGreaterThan(beam.lift, lift)
                lift = beam.lift
            }
            XCTAssertEqual(LaserBeam(slot, placement(size: size, slideY: 0)).lift, 1)
            XCTAssertEqual(LaserBeam(slot, placement(size: size, slideY: 1)).fade, 0)
            let high = circleAngles(LaserBeam(slot, placement(size: size, slideY: 0.8)))
            XCTAssertLessThan(high.max()!, circleAngles(LaserBeam(slot, placement(size: size))).max()! * 0.6)
        }
    }

    func testATubeFoldsOverAtItsTwoSides() throws {
        XCTAssertTrue(LaserBeam.isFold(0.1, 0.3, 0.2), "the rightmost of the three")
        XCTAssertTrue(LaserBeam.isFold(0.1, -0.3, 0.2), "the leftmost")
        XCTAssertFalse(LaserBeam.isFold(0.1, 0.2, 0.3), "passing through")
        XCTAssertFalse(LaserBeam.isFold(0.3, 0.2, 0.1))
        XCTAssertFalse(LaserBeam.isFold(nil, 0.2, 0.1), "the curve ends here")
        XCTAssertFalse(LaserBeam.isFold(0.3, 0.2, nil))
        XCTAssertFalse(LaserBeam.isFold(0.2, 0.2, 0.1), "level with a neighbour")

        // A circle, whole or in three arcs, at any size and turn: its sheet folds at exactly two points,
        // the leftmost and the rightmost ray of the fan.
        let slot = try slot()
        for figure in [LaserFigure(kind: .rings, variant: 0), LaserFigure(kind: .tubes, variant: 0)] {
            for size in [0.0, 0.5, 1.0] {
                for turn in [0.0, 0.1, 0.37] {
                    let beam = LaserBeam(slot, placement(size: size, angle: turn))
                    // Tubes are judged one by one; the three arcs of the circle together.
                    let groups = figure.kind == .tubes ? figure.strokes.map { [$0] } : [figure.strokes]
                    for group in groups {
                        var folds: [Double] = []
                        var all: [Double] = []
                        for stroke in group {
                            let angles = try stroke.points.map { try XCTUnwrap(beam.angle(of: $0)) }
                            all += angles
                            // A closed curve starts and ends on the same point: that one is looked at once.
                            for i in 0..<(stroke.isClosed ? angles.count - 1 : angles.count) {
                                let before = i > 0 ? angles[i - 1] : stroke.before.flatMap(beam.angle(of:))
                                let after = i < angles.count - 1 ? angles[i + 1] : stroke.after.flatMap(beam.angle(of:))
                                if LaserBeam.isFold(before, angles[i], after) { folds.append(angles[i]) }
                            }
                        }
                        let found = Set(folds.map { ($0 * 1e9).rounded() })
                        let sides: Set<Double> = [(all.min()! * 1e9).rounded(), (all.max()! * 1e9).rounded()]
                        XCTAssertEqual(found, sides, "\(figure.kind) \(size) \(turn)")
                    }
                }
            }
        }
    }

    func testRaysThatPointAtTheFloorAreNotDrawn() throws {
        let slot = try slot()
        // Aimed low, a wide fan surrounds the viewer: its lower part ends on the floor before reaching them.
        let low = LaserBeam(slot, placement(size: 1, y: -1))
        XCTAssertLessThan(low.lift, low.opening)
        XCTAssertNotNil(low.angle(of: CGPoint(x: 0, y: 1)))
        XCTAssertNil(low.angle(of: CGPoint(x: 0, y: -1)))
        let angles = circleAngles(low)
        XCTAssertLessThan(angles.count, 72)
        XCTAssertGreaterThan(angles.count, 36)
        XCTAssertTrue(angles.allSatisfy { abs($0) < 90 })
    }
}
