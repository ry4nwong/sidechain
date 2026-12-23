import XCTest
@testable import SidechainOutput

final class ELKBLEDOMTests: XCTestCase {
    func testColourFrameIsTheOneConfirmedOnTheRope() {
        XCTAssertEqual(ELKBLEDOM.color(RGB8(r: 0xff, g: 0x00, b: 0x8c)), [0x7e, 0x00, 0x05, 0x03, 0xff, 0x00, 0x8c, 0x00, 0xef])
        XCTAssertEqual(ELKBLEDOM.color(.black), [0x7e, 0x00, 0x05, 0x03, 0x00, 0x00, 0x00, 0x00, 0xef])
    }

    func testBrightnessIsAPercentageAndIsClamped() {
        XCTAssertEqual(ELKBLEDOM.brightness(percent: 100), [0x7e, 0x00, 0x01, 0x64, 0x00, 0x00, 0x00, 0x00, 0xef])
        XCTAssertEqual(ELKBLEDOM.brightness(percent: 10), [0x7e, 0x00, 0x01, 0x0a, 0x00, 0x00, 0x00, 0x00, 0xef])
        XCTAssertEqual(ELKBLEDOM.brightness(percent: 250), ELKBLEDOM.brightness(percent: 100))
        XCTAssertEqual(ELKBLEDOM.brightness(percent: -5)[3], 0)
        XCTAssertEqual(ELKBLEDOM.brightness(percent: .max)[3], 100)
        XCTAssertEqual(ELKBLEDOM.brightness(percent: .min)[3], 0)
    }

    func testPowerFrames() {
        XCTAssertEqual(ELKBLEDOM.power(on: true), [0x7e, 0x00, 0x04, 0xf0, 0x00, 0x01, 0xff, 0x00, 0xef])
        XCTAssertEqual(ELKBLEDOM.power(on: false), [0x7e, 0x00, 0x04, 0x00, 0x00, 0x00, 0xff, 0x00, 0xef])
    }

    func testEveryFrameIsNineBytesBetweenTheMarkers() {
        let frames = [
            ELKBLEDOM.color(RGB8(r: 1, g: 2, b: 3)),
            ELKBLEDOM.brightness(percent: 50),
            ELKBLEDOM.power(on: true),
            ELKBLEDOM.power(on: false),
        ]
        for f in frames {
            XCTAssertEqual(f.count, 9)
            XCTAssertEqual(f.first, 0x7e)
            XCTAssertEqual(f.last, 0xef)
        }
    }

    func testNamesOfTheFamilyAreRecognised() {
        for name in ["ELK-BLEDOM00", "ELK-BLEDOM   ", "elk-bledob", "ELK~LAMP", "MELK-OA10", "LEDBLE-02"] {
            XCTAssertTrue(ELKBLEDOM.isController(name: name), name)
        }
        for name in ["Dishwasher", "ihoment_H6181_185D", "", "ELK", "My ELK-BLEDOM"] {
            XCTAssertFalse(ELKBLEDOM.isController(name: name), name)
        }
        XCTAssertFalse(ELKBLEDOM.isController(name: nil))
    }

    func testIdentifiers() {
        XCTAssertEqual(ELKBLEDOM.serviceUUID, "FFF0")
        XCTAssertEqual(ELKBLEDOM.writeUUID, "FFF3")
        XCTAssertEqual(ELKBLEDOM.notifyUUID, "FFF4")
    }
}
