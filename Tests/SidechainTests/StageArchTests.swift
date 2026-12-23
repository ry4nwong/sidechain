import CoreGraphics
import XCTest
@testable import SidechainCore

/// The stage preview beyond the row on the floor: a rope laid as an arch, lights hung on the back wall,
/// and the size hint of a group.
final class StageArchTests: XCTestCase {
    /// Stage sizes the app really shows (the compact live stage, lower and taller ones, the scene editor's,
    /// a large window) and some far smaller ones.
    private let stageSizes = [
        CGSize(width: 1296, height: 370), CGSize(width: 1296, height: 240), CGSize(width: 1296, height: 460),
        CGSize(width: 760, height: 330), CGSize(width: 1700, height: 700), CGSize(width: 900, height: 600),
    ]
    private let smallSizes = [CGSize(width: 420, height: 160), CGSize(width: 200, height: 120), CGSize(width: 90, height: 300)]

    private func spec(_ kind: FixtureShape, zones: Int = 1, at position: StagePoint? = nil, scale: Double = 1) -> StageFixtureSpec {
        StageFixtureSpec(appearance: FixtureAppearance(kind: kind), zones: zones, cobs: 0, position: position, scale: scale)
    }

    private func box(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Distance from `p` to the nearest point of the open line through `points`.
    private func distance(_ p: CGPoint, toLine points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).map { a, b -> CGFloat in
            let dx = b.x - a.x, dy = b.y - a.y
            let length = dx * dx + dy * dy
            let t = length > 0 ? min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) : 0
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
        }.min() ?? .infinity
    }

    // MARK: The arch

    func testAnArchIsAWallHighUpsideDownUStandingOnTheFloorLine() throws {
        for size in stageSizes + smallSizes {
            let layout = StageLayout(size: size, specs: [spec(.arch)])
            let arch = try XCTUnwrap(layout.fixtures.first)
            XCTAssertEqual(arch.kind, .arch)
            let bounds = box(arch.outline)
            XCTAssertEqual(bounds.width, arch.width, accuracy: 1e-6, "\(size)")
            XCTAssertEqual(bounds.height, arch.height, accuracy: 1e-6, "\(size)")
            XCTAssertEqual(bounds.maxY, layout.floor, accuracy: 1e-6, "it stands on the floor line at \(size)")
            XCTAssertEqual(bounds.midX, size.width / 2, accuracy: 1e-6, "centred at \(size)")
            // About as wide as it is high, like a rope run around the wall behind a booth.
            XCTAssertEqual(arch.width / arch.height, 1, accuracy: 0.05, "\(size)")
            // Inside the picture: never higher than a light may be, which leaves 7 % of the height above
            // it, and room below for its label.
            XCTAssertGreaterThanOrEqual(bounds.minX, 0, "\(size)")
            XCTAssertLessThanOrEqual(bounds.maxX, size.width, "\(size)")
            XCTAssertLessThanOrEqual(arch.height, size.height * 0.72 + 1e-9, "\(size)")
            XCTAssertGreaterThanOrEqual(bounds.minY, size.height * 0.07 - 1e-9, "\(size)")
            XCTAssertLessThan(bounds.maxY, size.height, "\(size)")
            XCTAssertEqual(arch.labelCenter, CGPoint(x: size.width / 2, y: layout.floor + 23), "its label is under it at \(size)")
        }
    }

    /// An arch is the wall behind the booth: alone, it is as large as the stage allows.
    func testAnArchIsAsLargeAsTheStageAllows() throws {
        func arch(_ size: CGSize) -> StageLayout.Fixture { StageLayout(size: size, specs: [spec(.arch)]).fixtures[0] }
        // On a stage wider than it is high the arch is the same share of the height, whatever the width:
        // right under the 72 % a light may have, so its top is close to the top of the picture.
        for size in stageSizes + [smallSizes[0], smallSizes[1]] {
            XCTAssertEqual(arch(size).height / size.height, 0.79 * 0.91, accuracy: 1e-9, "\(size)")
            XCTAssertGreaterThanOrEqual(arch(size).height, size.height * 0.7, "at least 70 % of the stage high at \(size)")
            XCTAssertLessThan(arch(size).top.y, size.height * 0.08, "close to the top of the picture at \(size)")
            XCTAssertEqual(arch(size).width, arch(size).height, accuracy: 1e-9, "as wide as it is high at \(size)")
        }
        XCTAssertEqual(arch(CGSize(width: 1296, height: 740)).height, 2 * arch(CGSize(width: 1296, height: 370)).height, accuracy: 1e-9)
        XCTAssertEqual(arch(CGSize(width: 2000, height: 370)), arch(CGSize(width: 2000, height: 370)), "deterministic")
        // A stage too narrow for that: the arch takes most of the width and keeps its proportions.
        let narrow = arch(CGSize(width: 90, height: 300))
        XCTAssertLessThan(narrow.width, 90)
        XCTAssertGreaterThanOrEqual(narrow.width, 90 * 0.7)
        XCTAssertEqual(narrow.width, 90 * 0.82 * 0.91, accuracy: 1e-9)
        XCTAssertEqual(narrow.width / narrow.height, 1, accuracy: 1e-9)
        // A square stage: bound by the height again, and inside the width.
        let square = arch(CGSize(width: 300, height: 300))
        XCTAssertEqual(square.height, 300 * 0.79 * 0.91, accuracy: 1e-9)
    }

    /// The other kinds have the size in their slot they always had: only the arch grew.
    func testTheOtherKindsKeepTheirSize() {
        let size = CGSize(width: 1296, height: 370)
        let slot = size.height * 0.79
        let sizes: [(FixtureShape, CGFloat, CGFloat)] = [
            (.par, 0.5, 0.5 * 1.12), (.spot, 0.5, 0.5 * 1.3), (.movingHead, 0.5, 0.5 * 1.3), (.bar, 0.95, 0.95 * 0.13),
            (.strip, 0.95, 0.95 * 0.055), (.wash, 0.62, 0.62 * 0.72), (.laser, 0.4, 0.4 * 0.55), (.generic, 0.42, 0.42),
            (.triangle, 0.65, 0.65 * 0.866),
        ]
        for (kind, width, height) in sizes {
            let light = StageLayout(size: size, specs: [spec(kind)]).fixtures[0]
            XCTAssertEqual(light.width, slot * width, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(light.height, slot * height, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(light.center.x, size.width / 2, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(light.labelCenter, CGPoint(x: size.width / 2, y: slot + 23), "\(kind)")
        }
        XCTAssertEqual(sizes.count + 2, FixtureShape.allCases.count, "every kind but the arch and the blinder, whose size is its cells'")
    }

    func testTheRopeIsOneThinTubeInOneZone() throws {
        for size in stageSizes + smallSizes {
            let arch = StageLayout(size: size, specs: [spec(.arch)]).fixtures[0]
            XCTAssertEqual(arch.facets.count, 1, "one piece of rope at \(size)")
            XCTAssertEqual(arch.facets.map(\.segment), [0], "one colour along its whole length")
            XCTAssertNil(arch.facets[0].cob)
            XCTAssertEqual(arch.facets[0].points, arch.outline)
            XCTAssertTrue(arch.strips.isEmpty && arch.hardware.isEmpty)
            let tube = arch.tubeWidth
            XCTAssertGreaterThanOrEqual(tube, 2.5, "never too thin to see at \(size)")
            XCTAssertLessThan(tube, arch.width * 0.15, "thin at \(size)")

            // The middle of the rope: from the left foot over the top to the right foot, both on the floor line.
            let line = arch.tube
            let first = try XCTUnwrap(line.first), last = try XCTUnwrap(line.last)
            XCTAssertEqual(first.y, arch.left.y, accuracy: 1e-6)
            XCTAssertEqual(last.y, arch.right.y, accuracy: 1e-6)
            XCTAssertEqual(first.x, arch.left.x + tube / 2, accuracy: 1e-6)
            XCTAssertEqual(last.x, arch.right.x - tube / 2, accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(line.map(\.y).min()), arch.top.y + tube / 2, accuracy: 1e-6, "across the top at \(size)")
            // Left to right without turning back (but for rounding), and the same on both sides.
            for (a, b) in zip(line, line.dropFirst()) { XCTAssertGreaterThanOrEqual(b.x, a.x - 1e-9, "\(size)") }
            for (a, b) in zip(line, line.reversed()) {
                XCTAssertEqual(a.x - arch.center.x, arch.center.x - b.x, accuracy: 1e-6)
                XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
            }
            // Rounded corners: the rope never comes near the corners of its box.
            let corner = CGPoint(x: arch.left.x, y: arch.top.y)
            XCTAssertGreaterThan(distance(corner, toLine: line), tube, "\(size)")
            // The outline is that line, as thick as the rope.
            for point in arch.outline {
                XCTAssertEqual(distance(point, toLine: line), tube / 2, accuracy: 0.05 + tube * 0.02, "\(size)")
            }
        }
    }

    /// The rope and its label select the light; the wall inside the arch does not, so a light that stands
    /// there can be clicked.
    func testClickingTheRopeOrItsLabelSelectsTheArch() throws {
        for size in stageSizes {
            let layout = StageLayout(size: size, specs: [spec(.arch)])
            let arch = layout.fixtures[0]
            for point in [arch.tube[0], arch.tube[arch.tube.count / 2], try XCTUnwrap(arch.tube.last)] {
                XCTAssertEqual(layout.fixtureIndex(at: point), 0, "\(size)")
                XCTAssertEqual(layout.fixtureIndex(at: CGPoint(x: point.x + 5, y: point.y)), 0, "within the margin at \(size)")
            }
            XCTAssertEqual(layout.fixtureIndex(at: arch.labelCenter), 0)
            XCTAssertNil(layout.fixtureIndex(at: arch.center), "inside the arch at \(size)")
            XCTAssertNil(layout.fixtureIndex(at: CGPoint(x: 2, y: 2)))
        }
    }

    func testAnArchWithSeveralZonesStillShowsOneRope() {
        let arch = StageLayout(size: stageSizes[0], specs: [spec(.arch, zones: 4)]).fixtures[0]
        XCTAssertEqual(arch.facets.map(\.segment), [0])
        XCTAssertEqual(arch.outline, StageLayout(size: stageSizes[0], specs: [spec(.arch)]).fixtures[0].outline)
    }

    func testAnArchInARowTakesItsSlotLikeAnyOtherLight() {
        let size = CGSize(width: 1400, height: 460)
        let layout = StageLayout(size: size, specs: [spec(.par), spec(.arch), spec(.laser)])
        XCTAssertEqual(layout.fixtures.map(\.kind), [.par, .arch, .laser])
        let arch = layout.fixtures[1]
        XCTAssertEqual(arch.center.x, size.width / 2, accuracy: 1e-9)
        XCTAssertEqual(box(arch.outline).maxY, layout.floor, accuracy: 1e-9)
        XCTAssertLessThan(layout.fixtures[0].right.x, arch.left.x)
        XCTAssertGreaterThan(layout.fixtures[2].left.x, arch.right.x)
        XCTAssertEqual(layout.fixtureIndex(at: layout.fixtures[0].center), 0)
        XCTAssertEqual(layout.fixtureIndex(at: layout.fixtures[2].center), 2)
    }

    // MARK: The kind in saved files and profiles

    func testTheArchKindIsReadAndWrittenByItsName() throws {
        XCTAssertTrue(FixtureShape.allCases.contains(.arch))
        XCTAssertEqual(FixtureShape.arch.rawValue, "arch")
        let look = try JSONDecoder().decode(FixtureAppearance.self, from: Data(#"{ "kind" : "arch" }"#.utf8))
        XCTAssertEqual(look, FixtureAppearance(kind: .arch))
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(look)) as? [String: Any])
        XCTAssertEqual(written["kind"] as? String, "arch")
        XCTAssertEqual(Set(written.keys), ["kind"])

        // A group saved with the shape, and the shapes saved before it existed.
        let group = RigGroup(id: RigGroupID("rope"), name: "Rope", shape: .arch)
        XCTAssertEqual(try JSONDecoder().decode(RigGroup.self, from: JSONEncoder().encode(group)), group)
        for old in ["triangle", "par", "bar", "wash", "spot", "movingHead", "strip", "blinder", "generic", "laser"] {
            let decoded = try JSONDecoder().decode(RigGroup.self, from: Data(#"{ "id" : "g", "shape" : "\#(old)" }"#.utf8))
            XCTAssertEqual(decoded.shape?.rawValue, old)
        }
        let unknown = try JSONDecoder().decode(RigGroup.self, from: Data(#"{ "id" : "g", "shape" : "hologram" }"#.utf8))
        XCTAssertEqual(unknown.shape, .generic, "a kind from a newer version still decodes")
    }

    func testAnEmptyArchGroupGetsAOneColourPlaceholder() {
        let profile = PatchRig.placeholder(for: .arch)
        XCTAssertEqual(profile.appearance, FixtureAppearance(kind: .arch))
        XCTAssertEqual(profile.channels.map(\.kind), [.red, .green, .blue])
        XCTAssertFalse(profile.hasControls)
        XCTAssertEqual(profile.problems, [])
    }

    // MARK: Lights hung on the back wall

    /// A position behind the back of the stage hangs the light on the wall: out of the row, placed in
    /// slots from the middle of the picture and from the floor line of the back of the stage.
    func testALightBehindTheBackOfTheStageHangsOnTheWall() throws {
        for size in stageSizes {
            let slot = min(size.width * 0.82, size.height * 0.79)
            let back = size.height * (0.79 - 0.08)
            let standing = spec(.arch, at: StagePoint(x: 0.5, y: 0.5))
            let alone = StageLayout(size: size, specs: [standing]).fixtures[0]

            let hung = spec(.laser, at: StagePoint(x: 0.5 - 0.3, y: -0.5))
            let layout = StageLayout(size: size, specs: [hung, standing])
            XCTAssertEqual(layout.fixtures[1], alone, "the row is laid out as if the hung light were not there at \(size)")
            let laser = layout.fixtures[0]
            XCTAssertEqual(laser.center.x, size.width / 2 - 0.3 * slot, accuracy: 1e-9, "\(size)")
            XCTAssertEqual(box(laser.outline).maxY, back - 0.5 * slot, accuracy: 1e-9, "\(size)")
            XCTAssertEqual(laser.labelCenter.y, back - 0.5 * slot + 23, accuracy: 1e-9, "its label hangs under it at \(size)")
            // The same light, the same size as when it stands on the floor.
            let onTheFloor = StageLayout(size: size, specs: [spec(.laser, at: StagePoint(x: 0.5, y: 0.5))]).fixtures[0]
            XCTAssertEqual(laser.width, onTheFloor.width, accuracy: 1e-9)
            XCTAssertEqual(laser.height, onTheFloor.height, accuracy: 1e-9)

            // Twice as far behind: twice as high. In the middle: over the middle.
            let higher = StageLayout(size: size, specs: [spec(.laser, at: StagePoint(x: 0.5, y: -1)), standing]).fixtures[0]
            XCTAssertEqual(box(higher.outline).maxY, back - slot, accuracy: 1e-9)
            XCTAssertEqual(higher.center.x, size.width / 2, accuracy: 1e-9)
        }
    }

    func testTheWallStartsWhereTheFloorEnds() {
        let size = stageSizes[0]
        func line(_ y: Double) -> CGFloat {
            StageLayout(size: size, specs: [spec(.par, at: StagePoint(x: 0.5, y: y))]).fixtures[0].labelCenter.y - 23
        }
        XCTAssertEqual(line(0), size.height * 0.71, accuracy: 1e-9, "the back of the stage")
        XCTAssertEqual(line(-0.001), line(0), accuracy: 0.5, "no jump at the foot of the wall")
        XCTAssertLessThan(line(-0.2), line(-0.1))
        // Rounding in a group position plus an offset does not lift a light off the floor.
        XCTAssertEqual(line(-1e-12), line(0))
        XCTAssertEqual(line(0.3 - 0.1 - 0.2), line(0))
    }

    func testOnlyHungLightsAndBrokenPositions() {
        let size = stageSizes[0]
        let slot = size.height * 0.79
        // Nothing stands on the floor: the hung lights still have the slot of a single light.
        let two = StageLayout(
            size: size, specs: [spec(.laser, at: StagePoint(x: 0.3, y: -0.4)), spec(.par, at: StagePoint(x: 0.7, y: -0.4))])
        XCTAssertEqual(two.fixtures[0].center.x, size.width / 2 - 0.2 * slot, accuracy: 1e-9)
        XCTAssertEqual(two.fixtures[1].center.x, size.width / 2 + 0.2 * slot, accuracy: 1e-9)
        // A position that is not a number: the middle of the picture across, the middle of the stage in depth.
        let broken = StageLayout(size: size, specs: [spec(.laser, at: StagePoint(x: .nan, y: -0.4))]).fixtures[0]
        XCTAssertEqual(broken.center.x, size.width / 2, accuracy: 1e-9)
        let noDepth = StageLayout(size: size, specs: [spec(.par, at: StagePoint(x: 0.5, y: .nan))]).fixtures[0]
        XCTAssertEqual(noDepth.labelCenter.y - 23, size.height * 0.79, accuracy: 1e-9)
    }

    /// The stage positions every earlier rig could have (0…1) are drawn exactly as before: the row's
    /// extent across the width, 16 % of the height from back to front.
    func testPositionsOnTheFloorAreDrawnAsBefore() {
        let size = CGSize(width: 990, height: 460)
        let positions = [StagePoint(x: 0.2, y: 0), StagePoint(x: 0.5, y: 0.5), StagePoint(x: 0.9, y: 1), StagePoint(x: 0.6, y: 0.76)]
        let layout = StageLayout(size: size, specs: positions.map { spec(.par, at: $0) })
        let floor = size.height * 0.79
        for (fixture, p) in zip(layout.fixtures, positions) {
            let t = CGFloat((p.x - 0.2) / (0.9 - 0.2))
            XCTAssertEqual(fixture.center.x, size.width * (0.125 + t * 0.75), accuracy: 1e-9)
            XCTAssertEqual(fixture.labelCenter.y - 23, floor + (CGFloat(p.y) - 0.5) * size.height * 0.16, accuracy: 1e-9)
            XCTAssertEqual(fixture.width, min(size.width / 4 * 0.82, floor) * 0.5, accuracy: 1e-9)
        }
    }

    // MARK: The size hint

    func testTheScaleHintSizesALightAroundItsPlaceOnTheFloor() {
        let size = CGSize(width: 1400, height: 460)
        for kind in FixtureShape.allCases {
            let full = StageLayout(size: size, specs: [spec(kind)]).fixtures[0]
            let half = StageLayout(size: size, specs: [spec(kind, scale: 0.5)]).fixtures[0]
            XCTAssertEqual(half.width, full.width / 2, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(half.height, full.height / 2, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(half.center.x, full.center.x, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(half.left.y, full.left.y, accuracy: 1e-9, "\(kind) stands on the same line")
            XCTAssertEqual(half.right.y, full.right.y, accuracy: 1e-9, "\(kind)")
            XCTAssertEqual(half.labelCenter, full.labelCenter, "\(kind)")
            XCTAssertEqual(half.facets.count, full.facets.count, "\(kind)")
        }
        let mirror = StageLayout(size: size, specs: [StageFixtureSpec.triangle(large: true)]).fixtures[0]
        var small = StageFixtureSpec.triangle(large: true)
        small.scale = 0.5
        XCTAssertEqual(StageLayout(size: size, specs: [small]).fixtures[0].width, mirror.width / 2, accuracy: 1e-9)
    }

    func testAScaleOfOneOrNonsenseChangesNothing() {
        let size = CGSize(width: 1400, height: 460)
        for kind in FixtureShape.allCases {
            let plain = StageLayout(size: size, specs: [StageFixtureSpec(appearance: FixtureAppearance(kind: kind), zones: 1, cobs: 0)])
            XCTAssertEqual(StageLayout(size: size, specs: [spec(kind, scale: 1)]).fixtures, plain.fixtures, "\(kind)")
            for nonsense in [0, -2, Double.nan, .infinity] {
                XCTAssertEqual(StageLayout(size: size, specs: [spec(kind, scale: nonsense)]).fixtures, plain.fixtures, "\(kind)")
            }
        }
        // Kept within a quarter and four times the size; a light never grows out of the stage.
        let par = StageLayout(size: size, specs: [spec(.par)]).fixtures[0]
        XCTAssertEqual(StageLayout(size: size, specs: [spec(.par, scale: 0.01)]).fixtures[0].width, par.width / 4, accuracy: 1e-9)
        let huge = StageLayout(size: size, specs: [spec(.par, scale: 100)]).fixtures[0]
        XCTAssertEqual(huge.height, size.height * 0.72, accuracy: 1e-9)
        XCTAssertEqual(huge.width / huge.height, par.width / par.height, accuracy: 1e-9)
    }
}
