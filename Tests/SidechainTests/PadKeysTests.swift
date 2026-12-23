import XCTest

@testable import SidechainCore

/// Number keys and the numbers on the pad cards follow the pads a bank shows.
final class PadKeysTests: XCTestCase {
    private let userEDM = SceneBankInfo(id: .user(), name: "Mine", origin: .club)
    private let userHouse = SceneBankInfo(id: .user(), name: "Mine too", origin: .house)

    func testHouseKeysOneToSixPlayItsSixPads() {
        for bank in [SceneBankInfo.house, userHouse] {
            XCTAssertEqual((1...6).map { bank.pad(key: $0) }, SceneID.allCases.map(Optional.some), bank.name)
            XCTAssertEqual(bank.keyRange, "1–6", bank.name)
        }
    }

    func testEDMKeysOneToFourPlayBreakdownBuildDropAndDropTwo() {
        for bank in [SceneBankInfo.club, userEDM] {
            XCTAssertEqual((1...4).map { bank.pad(key: $0) }, [.ambra, .aurora, .respiro, .chase], bank.name)
            XCTAssertEqual(bank.keyRange, "1–4", bank.name)
        }
    }

    func testAKeyWithoutAPadPlaysNothing() {
        XCTAssertNil(SceneBankInfo.club.pad(key: 5))
        XCTAssertNil(SceneBankInfo.club.pad(key: 6))
        XCTAssertNil(SceneBankInfo.house.pad(key: 7))
        for bank in [SceneBankInfo.house, .club] {
            XCTAssertNil(bank.pad(key: 0), bank.name)
            XCTAssertNil(bank.pad(key: -1), bank.name)
            XCTAssertNil(bank.pad(key: .max), bank.name)
            XCTAssertNil(bank.pad(key: .min), bank.name)
        }
    }

    func testEveryPadShownHasTheKeyOfItsPlaceOnScreen() {
        for bank in [SceneBankInfo.house, .club, userEDM, userHouse] {
            for (index, pad) in bank.pads.enumerated() {
                XCTAssertEqual(bank.key(for: pad), index + 1, "\(bank.name) \(pad)")
                XCTAssertEqual(bank.pad(key: bank.key(for: pad)), pad, "\(bank.name) \(pad)")
            }
        }
    }

    /// A slot the EDM bank does not show has the key of the pad that stands in for it, so an edit of
    /// that pad opened from an old slot is still titled with the key that plays it.
    func testASlotThatIsNotShownHasTheKeyOfThePadThatStandsIn() {
        XCTAssertEqual(SceneID.allCases.map { SceneBankInfo.club.key(for: $0) }, [1, 1, 2, 4, 2, 3])
        XCTAssertEqual(SceneID.allCases.map { SceneBankInfo.house.key(for: $0) }, [1, 2, 3, 4, 5, 6])
    }
}
