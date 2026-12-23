import CoreGraphics
import XCTest
@testable import SidechainCore

/// The tidy stage of the Stage panel: a row in left-to-right order, lasers straight up, ropes as a line
/// on the floor. Not the room.
final class StageTidyTests: XCTestCase {
    /// Stage sizes the app really shows, and some far smaller ones.
    private let sizes = [
        CGSize(width: 1296, height: 370), CGSize(width: 1296, height: 240), CGSize(width: 760, height: 330),
        CGSize(width: 1700, height: 700), CGSize(width: 900, height: 600), CGSize(width: 420, height: 160),
        CGSize(width: 200, height: 120),
    ]

    private func spec(
        _ kind: FixtureShape, at position: StagePoint? = nil, rotation: Double = 0, scale: Double = 1
    ) -> StageFixtureSpec {
        StageFixtureSpec(
            appearance: FixtureAppearance(kind: kind), zones: 1, cobs: 0, position: position, rotation: rotation, scale: scale)
    }

    /// The laser and the rope as the "Laser + rope" preset has them: the laser hung in the arch's corner,
    /// turned and small.
    private var room: [StageFixtureSpec] {
        [
            spec(
                .laser, at: StagePoint(x: 0.5 + RopeRig.laserOffset.x, y: 0.5 + RopeRig.laserOffset.y),
                rotation: RopeRig.laserAim, scale: RopeRig.laserScale),
            spec(.arch, at: StagePoint(x: 0.5, y: 0.5)),
        ]
    }

    // MARK: Laser and rope

    func testTheLaserStandsInTheMiddleAndThrowsItsLightStraightUp() throws {
        for size in sizes {
            let tidy = StageLayout.tidy(size: size, specs: room)
            let alone = StageLayout(size: size, specs: [spec(.laser)])
            XCTAssertEqual(tidy.fixtures.count, 2)
            XCTAssertEqual(tidy.fixtures[0], alone.fixtures[0], "drawn as the laser alone at \(size)")
            XCTAssertEqual(tidy.fixtures[0].center.x, size.width / 2, accuracy: 1e-6)
            XCTAssertEqual(tidy.specs.map(\.rotation), [0, 0])
            XCTAssertEqual(tidy.specs.map(\.scale), [1, 1])
            XCTAssertEqual(tidy.specs.map(\.position), [nil, nil])
            if let slot = tidy.laserSlot(at: 0) {
                XCTAssertEqual(slot.aim, 0, "straight up at \(size)")
                XCTAssertEqual(slot.rect.maxY, tidy.fixtures[0].center.y, accuracy: 1e-6, "the beams stay above the laser")
            } else {
                XCTAssertLessThan(tidy.fixtures[0].center.y, 24, "only a stage too low for beams has none: \(size)")
            }
            XCTAssertNil(tidy.laserSlot(at: 1), "the rope throws no beams")
        }
    }

    func testTheRopeIsAStraightLineAlongTheFloor() throws {
        for size in sizes {
            let tidy = StageLayout.tidy(size: size, specs: room)
            let rope = tidy.fixtures[1]
            XCTAssertEqual(rope.kind, .arch, "the renderer draws it as a rope")
            XCTAssertEqual(rope.tube.count, 2)
            let thickness = max(2.5, size.height * 0.012)
            XCTAssertEqual(rope.tubeWidth, thickness, accuracy: 1e-9)
            XCTAssertEqual(rope.haloWidth, size.height * 0.2, accuracy: 1e-9)
            XCTAssertEqual(rope.tube[0].x, size.width * 0.08, accuracy: 1e-6, "\(size)")
            XCTAssertEqual(rope.tube[1].x, size.width * 0.92, accuracy: 1e-6, "\(size)")
            XCTAssertEqual(rope.tube[0].y, rope.tube[1].y, "level")
            XCTAssertEqual(rope.tube[0].y, tidy.floor + thickness / 2, accuracy: 1e-6, "its top is the floor line")
            XCTAssertLessThan(rope.tube[0].y + thickness / 2, size.height, "inside the picture at \(size)")
            XCTAssertEqual(rope.facets.count, 1, "one zone, one color")
            XCTAssertEqual(rope.width, size.width * 0.84, accuracy: 1e-6)
        }
    }

    func testTheTwoLabelsDoNotMeet() {
        for size in sizes where size.width >= 420 {
            let tidy = StageLayout.tidy(size: size, specs: room)
            let laser = tidy.fixtures[0].labelCenter, rope = tidy.fixtures[1].labelCenter
            XCTAssertEqual(laser.y, rope.y, "both under the floor line")
            XCTAssertGreaterThan(laser.x - rope.x, 90, "room for both texts at \(size)")
            XCTAssertGreaterThan(rope.x, 20, "the rope's label is inside the picture")
        }
    }

    func testClickingTheLineOrItsLabelPicksTheRope() {
        let size = CGSize(width: 1296, height: 370)
        let tidy = StageLayout.tidy(size: size, specs: room)
        let rope = tidy.fixtures[1]
        XCTAssertEqual(tidy.fixtureIndex(at: CGPoint(x: size.width * 0.2, y: rope.tube[0].y)), 1)
        XCTAssertEqual(tidy.fixtureIndex(at: CGPoint(x: size.width * 0.85, y: rope.tube[0].y + 5)), 1)
        XCTAssertEqual(tidy.fixtureIndex(at: rope.labelCenter), 1)
        XCTAssertEqual(tidy.fixtureIndex(at: tidy.fixtures[0].center), 0, "the laser's housing is the laser")
        XCTAssertNil(tidy.fixtureIndex(at: CGPoint(x: size.width * 0.2, y: 40)))
    }

    // MARK: Other rigs

    func testTheRopeAloneIsTheSameLine() {
        let size = CGSize(width: 1296, height: 370)
        let alone = StageLayout.tidy(size: size, specs: [spec(.arch, at: StagePoint(x: 0.5, y: 0.5))])
        XCTAssertEqual(alone.fixtures.count, 1)
        XCTAssertEqual(alone.fixtures[0], StageLayout.tidy(size: size, specs: room).fixtures[1])
    }

    func testTwoRopesShareTheLineFromLeftToRight() {
        let size = CGSize(width: 1000, height: 400)
        let tidy = StageLayout.tidy(
            size: size, specs: [spec(.arch, at: StagePoint(x: 0.8, y: 0.5)), spec(.arch, at: StagePoint(x: 0.2, y: 0.5))])
        let right = tidy.fixtures[0], left = tidy.fixtures[1]
        XCTAssertEqual(left.tube[0].x, 80, accuracy: 1e-6)
        XCTAssertEqual(left.tube[1].x, 490, accuracy: 1e-6)
        XCTAssertEqual(right.tube[0].x, 510, accuracy: 1e-6)
        XCTAssertEqual(right.tube[1].x, 920, accuracy: 1e-6)
    }

    func testARigWithoutRopesOrPositionsIsTheRowAsBefore() {
        for size in sizes {
            let specs = [StageFixtureSpec.triangle(large: false), .triangle(large: true), .triangle(large: false)]
            let tidy = StageLayout.tidy(size: size, specs: specs)
            XCTAssertEqual(tidy.fixtures, StageLayout(size: size, specs: specs).fixtures, "\(size)")
            XCTAssertEqual(tidy.specs, specs)
            XCTAssertEqual(tidy.floor, StageLayout(size: size, specs: specs).floor)
        }
    }

    func testLightsStandInTheOrderOfTheirPositionsAndKeepTheirIndex() {
        let size = CGSize(width: 1200, height: 400)
        // Patch order: right PAR, rope, left PAR, a laser hung somewhere in the middle.
        let specs = [
            spec(.par, at: StagePoint(x: 0.9, y: 0.2)), spec(.arch, at: StagePoint(x: 0.5, y: 0.5)),
            spec(.par, at: StagePoint(x: 0.1, y: 0.8)), spec(.laser, at: StagePoint(x: 0.5, y: -0.6), rotation: 30, scale: 2),
        ]
        let tidy = StageLayout.tidy(size: size, specs: specs)
        XCTAssertEqual(tidy.fixtures.map(\.kind), [.par, .arch, .par, .laser], "the order of the patch")
        XCTAssertEqual(tidy.fixtures[2].center.x, 200, accuracy: 1e-6, "left")
        XCTAssertEqual(tidy.fixtures[3].center.x, 600, accuracy: 1e-6, "middle")
        XCTAssertEqual(tidy.fixtures[0].center.x, 1000, accuracy: 1e-6, "right")
        // One floor for all of them: no depth, nothing on the wall.
        XCTAssertEqual(tidy.fixtures[0].left.y, tidy.floor, accuracy: 1e-6)
        XCTAssertEqual(tidy.fixtures[2].left.y, tidy.floor, accuracy: 1e-6)
        XCTAssertEqual(tidy.fixtures[3].left.y, tidy.floor, accuracy: 1e-6)
        XCTAssertEqual(tidy.fixtures[3], StageLayout(size: size, specs: [spec(.par), spec(.laser), spec(.par)]).fixtures[1])
    }

    func testNothingAndNonsenseDoNotCrash() {
        XCTAssertTrue(StageLayout.tidy(size: CGSize(width: 800, height: 300), specs: []).fixtures.isEmpty)
        let odd = StageLayout.tidy(
            size: CGSize(width: 0, height: 0), specs: [spec(.arch, at: StagePoint(x: .nan, y: .infinity)), spec(.laser, scale: .nan)])
        XCTAssertEqual(odd.fixtures.count, 2)
    }

    func testAnArchKeepsItsOwnThicknessAndHalo() {
        let arch = StageLayout(size: CGSize(width: 900, height: 600), specs: [spec(.arch)]).fixtures[0]
        XCTAssertNil(arch.tubeThickness)
        XCTAssertEqual(arch.tubeWidth, max(2.5, arch.width * 0.022), accuracy: 1e-9)
        XCTAssertEqual(arch.haloWidth, arch.width * 0.16, accuracy: 1e-9)
    }
}
