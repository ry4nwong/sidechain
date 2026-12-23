import XCTest

@testable import SidechainCore
@testable import SidechainEngine
@testable import SidechainTempo

final class SoundReadingTests: XCTestCase {
    func testMeterRunsFromMinusThirtyDecibelsToFullScale() {
        XCTAssertEqual(SoundReading.level(decibels: -30), 0, accuracy: 1e-9)
        XCTAssertEqual(SoundReading.level(decibels: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(SoundReading.level(decibels: -6), 0.8, accuracy: 1e-9)
        XCTAssertEqual(SoundReading.level(decibels: -15), 0.5, accuracy: 1e-9)
    }

    func testMeterIsLimitedAndSurvivesBadNumbers() {
        XCTAssertEqual(SoundReading.level(decibels: -120), 0)
        XCTAssertEqual(SoundReading.level(decibels: 6), 1)
        XCTAssertEqual(SoundReading.level(decibels: .nan), 0)
        XCTAssertEqual(SoundReading.level(decibels: -.infinity), 0)
        XCTAssertEqual(SoundReading.none.level, 0)
    }

    func testDecibelsIsTheInverseOfLevel() {
        for db in stride(from: -30.0, through: 0, by: 1.5) {
            XCTAssertEqual(SoundReading.decibels(level: SoundReading.level(decibels: db)), db, accuracy: 1e-9)
        }
        XCTAssertEqual(SoundReading.decibels(level: .nan), -30)
        XCTAssertEqual(SoundReading.decibels(level: 2), 0, accuracy: 1e-9)
    }

    func testBassIsPresentWithinEightDecibelsOfTheLoudness() {
        XCTAssertTrue(SoundReading(loudness: -5, bass: -8, silent: false).bassPresent(wasPresent: false))
        XCTAssertTrue(SoundReading(loudness: -5, bass: -13, silent: false).bassPresent(wasPresent: false))
        XCTAssertFalse(SoundReading(loudness: -5, bass: -13.5, silent: false).bassPresent(wasPresent: false))
        // A build without bass: loud, but the bass is far under it.
        XCTAssertFalse(SoundReading(loudness: -9, bass: -30, silent: false).bassPresent(wasPresent: false))
    }

    func testBassThatWasPresentStaysDownToElevenDecibels() {
        XCTAssertTrue(SoundReading(loudness: -5, bass: -15.5, silent: false).bassPresent(wasPresent: true))
        XCTAssertFalse(SoundReading(loudness: -5, bass: -16.5, silent: false).bassPresent(wasPresent: true))
    }

    func testBassIsNeverPresentInSilence() {
        XCTAssertFalse(SoundReading.none.bassPresent(wasPresent: false))
        XCTAssertFalse(SoundReading.none.bassPresent(wasPresent: true))
        XCTAssertFalse(SoundReading(loudness: -5, bass: -8, silent: true).bassPresent(wasPresent: true))
    }

    func testBassIsNeverPresentForBadNumbers() {
        XCTAssertFalse(SoundReading(loudness: .nan, bass: -5, silent: false).bassPresent(wasPresent: true))
        XCTAssertFalse(SoundReading(loudness: -5, bass: .nan, silent: false).bassPresent(wasPresent: true))
    }

    func testStatusWithoutTheNewValuesReadsAsNoSound() {
        let status = AudioAnalysisStatus(bpm: nil, locked: false, level: 0, energy: 0)
        XCTAssertEqual(status.loudness, AudioAnalysisStatus.noSound)
        XCTAssertEqual(status.bass, AudioAnalysisStatus.noSound)
        XCTAssertTrue(status.silent)
    }

    /// Breakdown, Build, Drop, Drop 2: the fourth pad is slot 4 (`chase`), shown after Drop.
    func testHouseShowsSixPadsAndTheEDMBankFour() {
        XCTAssertEqual(SceneBankInfo.house.pads, SceneID.allCases)
        XCTAssertEqual(SceneBankInfo.club.pads, [.ambra, .aurora, .respiro, .chase])
        XCTAssertEqual(SceneBank.pads(origin: .club), [.ambra, .aurora, .respiro, .chase])
        let user = SceneBankInfo(id: .user(), name: "Mine", origin: .club)
        XCTAssertEqual(user.pads, [.ambra, .aurora, .respiro, .chase])
    }

    func testSlotsTheEDMBankDoesNotShowPlayTheirStandIn() {
        let bank = SceneBankInfo.club
        XCTAssertEqual(SceneID.allCases.map { bank.pad(for: $0) }, [.ambra, .ambra, .aurora, .chase, .aurora, .respiro])
        XCTAssertEqual(bank.pad(for: .chase), .chase, "Drop 2 plays itself")
        XCTAssertEqual(bank.pad(for: .sunset), .ambra)
        XCTAssertEqual(bank.pad(for: .pulse), .aurora)
        for slot in SceneID.allCases {
            XCTAssertTrue(bank.pads.contains(bank.pad(for: slot)))
            XCTAssertEqual(SceneBankInfo.house.pad(for: slot), slot)
        }
    }
}
