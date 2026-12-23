import CoreGraphics
import XCTest
@testable import SidechainCore

/// Where a laser's fan of light points on the stage: towards the viewer, or turned across the stage by
/// the drawing hint of its group (`RigGroup.rotation`, carried by `StageFixtureSpec.rotation`).
final class LaserAimTests: XCTestCase {
    private let size = CGSize(width: 900, height: 300)

    private func layout(rotation: Double?, size: CGSize? = nil, at position: StagePoint? = nil) -> StageLayout {
        var spec = StageFixtureSpec(appearance: FixtureAppearance(kind: .laser), zones: 1, cobs: 0, position: position)
        if let rotation { spec.rotation = rotation }
        return StageLayout(size: size ?? self.size, specs: [spec])
    }

    private func placement(size: Double = 1, angle: Double = 0, x: Double = 0, y: Double = 0) -> LaserPlacement {
        let state = LaserLayerState(
            on: true, group: 0, pattern: 0, color: nil, size: size, sizeSpeed: 0, angle: angle, spin: 0, x: x, y: y, driftX: 0,
            driftY: 0)
        return LaserPlacement(state: state, motion: LaserMotion(), layer: 0)
    }

    /// Points of a figure: its centre, a circle of its full size and a square's corners.
    private let figure: [CGPoint] =
        [.zero, CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 1), CGPoint(x: 1, y: -1), CGPoint(x: -1, y: -1)]
        + (0..<24).map { i in CGPoint(x: cos(Double(i) / 24 * 2 * .pi), y: sin(Double(i) / 24 * 2 * .pi)) }

    private let placements: [(size: Double, angle: Double, x: Double, y: Double)] = [
        (1, 0, 0, 0), (0.5, 0, 0, 0), (0, 0.125, 0, 0), (1, 0.25, 1, 0), (0.7, 0, -1, 0.5), (0.3, 0.6, 0.4, -1),
    ]

    // MARK: Not turned

    /// Without the hint, and with a hint of 0, the slot and every ray are exactly what they always were:
    /// the stage above the aperture, the fan opening towards the viewer.
    func testARotationOfZeroKeepsTheSlotAndEveryRay() throws {
        let plain = try XCTUnwrap(layout(rotation: nil).laserSlot(at: 0))
        let zero = try XCTUnwrap(layout(rotation: 0).laserSlot(at: 0))
        XCTAssertEqual(zero, plain)
        let aperture = layout(rotation: nil).fixtures[0].center
        XCTAssertEqual(plain.aperture, aperture)
        XCTAssertEqual(plain.rect, CGRect(x: 0, y: 0, width: size.width, height: aperture.y), "clipped to the stage above the aperture")
        XCTAssertEqual(plain.aim, 0)
        XCTAssertEqual(plain.reach, hypot(size.width, aperture.y))
        XCTAssertEqual(LaserSlot(rect: plain.rect, aperture: plain.aperture), plain, "a slot made without an aim is not turned")

        for p in placements {
            let placed = placement(size: p.size, angle: p.angle, x: p.x, y: p.y)
            let beam = LaserBeam(zero, placed)
            XCTAssertEqual(beam, LaserBeam(plain, placed))
            XCTAssertEqual(beam.aim, 0)
            let turn = placed.rotation
            for q in figure {
                // The projection as it was before lasers could be aimed.
                let qx = Double(q.x) * cos(turn) + Double(q.y) * sin(turn)
                let qy = Double(q.y) * cos(turn) - Double(q.x) * sin(turn)
                let up = beam.lift + beam.opening * qy
                let expected: Double? = up > 0.02 ? atan2(beam.opening * qx, up) + beam.tilt : nil
                XCTAssertEqual(beam.angle(of: q), expected, "\(p) \(q)")
            }
        }
    }

    func testWholeTurnsAndBrokenHintsCountAsNotTurned() throws {
        let plain = try XCTUnwrap(layout(rotation: nil).laserSlot(at: 0))
        for rotation in [360, -360, 720, Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(try XCTUnwrap(layout(rotation: rotation).laserSlot(at: 0)), plain, "\(rotation)")
        }
    }

    // MARK: Turned

    func testARotationTurnsEveryRayByThatAngle() throws {
        let plain = try XCTUnwrap(layout(rotation: nil).laserSlot(at: 0))
        for degrees in [55.0, 90, -30, 180, 1, 415] {
            let slot = try XCTUnwrap(layout(rotation: degrees).laserSlot(at: 0))
            let radians = degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
            XCTAssertEqual(slot.aim, radians, accuracy: 1e-12, "\(degrees)°")
            XCTAssertEqual(slot.aperture, plain.aperture, "the fan turns about the aperture")
            for p in placements {
                let placed = placement(size: p.size, angle: p.angle, x: p.x, y: p.y)
                let still = LaserBeam(plain, placed), turned = LaserBeam(slot, placed)
                XCTAssertEqual(turned.aim, radians, accuracy: 1e-12)
                XCTAssertEqual(turned.aperture, still.aperture)
                XCTAssertEqual(turned.opening, still.opening)
                XCTAssertEqual(turned.lift, still.lift)
                XCTAssertEqual(turned.tilt, still.tilt, "the figure's own lean is untouched")
                XCTAssertEqual(turned.fade, still.fade)
                for q in figure {
                    guard let before = still.angle(of: q) else {
                        XCTAssertNil(turned.angle(of: q), "a ray that is not thrown stays unthrown")
                        continue
                    }
                    XCTAssertEqual(try XCTUnwrap(turned.angle(of: q)), before + radians, accuracy: 1e-12, "\(degrees)° \(p) \(q)")
                }
            }
        }
    }

    /// Positive is clockwise on the picture: 90° throws the middle of the fan to the right, −90° to the
    /// left, 180° at the floor.
    func testTheRotationIsClockwiseOnThePicture() throws {
        func middle(_ degrees: Double) throws -> CGPoint {
            let beam = LaserBeam(try XCTUnwrap(layout(rotation: degrees).laserSlot(at: 0)), placement())
            let end = beam.point(at: try XCTUnwrap(beam.angle(of: .zero)), distance: 100)
            return CGPoint(x: end.x - beam.aperture.x, y: end.y - beam.aperture.y)
        }
        let up = try middle(0)
        XCTAssertEqual(up.x, 0, accuracy: 1e-9)
        XCTAssertEqual(up.y, -100, accuracy: 1e-9, "up the picture: towards the viewer")
        let right = try middle(90)
        XCTAssertEqual(right.x, 100, accuracy: 1e-9)
        XCTAssertEqual(right.y, 0, accuracy: 1e-9)
        let left = try middle(-90)
        XCTAssertEqual(left.x, -100, accuracy: 1e-9)
        let down = try middle(180)
        XCTAssertEqual(down.y, 100, accuracy: 1e-9)
        let upperRight = try middle(55)
        XCTAssertGreaterThan(upperRight.x, 0)
        XCTAssertLessThan(upperRight.y, 0)
    }

    /// A laser that is turned throws its light across the stage: its beams are clipped to the whole
    /// stage, not to the band above its housing, and are long enough to leave it whichever way they go.
    func testATurnedLasersBeamsCrossTheWholeStage() throws {
        for size in [CGSize(width: 900, height: 300), CGSize(width: 1296, height: 370), CGSize(width: 420, height: 160)] {
            for position in [nil, StagePoint(x: 0.1, y: -0.6), StagePoint(x: 0.5, y: 1)] {
                let stage = layout(rotation: 55, size: size, at: position)
                let slot = try XCTUnwrap(stage.laserSlot(at: 0))
                XCTAssertEqual(slot.rect, CGRect(origin: .zero, size: size), "\(size)")
                XCTAssertEqual(slot.aperture, stage.fixtures[0].center)
                XCTAssertTrue(slot.rect.contains(slot.aperture))
                for corner in [
                    CGPoint(x: slot.rect.minX, y: slot.rect.minY), CGPoint(x: slot.rect.maxX, y: slot.rect.minY),
                    CGPoint(x: slot.rect.minX, y: slot.rect.maxY), CGPoint(x: slot.rect.maxX, y: slot.rect.maxY),
                ] {
                    XCTAssertGreaterThanOrEqual(slot.reach, hypot(corner.x - slot.aperture.x, corner.y - slot.aperture.y))
                }
            }
        }
    }

    func testOnlyLasersHaveASlotAndOnlyOnAStageWithRoom() {
        var par = StageFixtureSpec(appearance: FixtureAppearance(kind: .par), zones: 1, cobs: 0)
        par.rotation = 55
        XCTAssertNil(StageLayout(size: size, specs: [par]).laserSlot(at: 0), "the hint aims lasers only")
        XCTAssertNil(layout(rotation: 55, size: CGSize(width: 40, height: 20)).laserSlot(at: 0))
        XCTAssertNil(layout(rotation: 55, size: .zero).laserSlot(at: 0))
        XCTAssertNil(layout(rotation: 55).laserSlot(at: 1))
        // The housing itself is not moved or sized by the hint.
        XCTAssertEqual(layout(rotation: 55).fixtures, layout(rotation: nil).fixtures)
    }
}
