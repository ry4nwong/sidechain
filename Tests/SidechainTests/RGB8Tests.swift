import XCTest
@testable import SidechainOutput

final class RGB8Tests: XCTestCase {
    func testLevelsRoundToTheNearestByte() {
        XCTAssertEqual(RGB8(red: 1, green: 0, blue: 0.5), RGB8(r: 255, g: 0, b: 128))
        XCTAssertEqual(RGB8(red: 0.001, green: 0.002, blue: 0.999), RGB8(r: 0, g: 1, b: 255))
    }

    func testLevelsOutsideTheRangeAreClampedAndNonFiniteIsDark() {
        XCTAssertEqual(RGB8(red: -1, green: 2, blue: .infinity), RGB8(r: 0, g: 255, b: 0))
        XCTAssertEqual(RGB8(red: .nan, green: -.infinity, blue: 0), .black)
    }
}
