import XCTest
@testable import SidechainEngine

/// The app's `UserDefaults` values moved with its name: what was saved under the earlier bundle
/// identifier is taken over once, at the first launch under the new one.
final class EarlierDefaultsTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "sidechain-earlier-defaults-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testTheEarlierIdentifierIsTheOneTheAppHadAsRAYS() {
        XCTAssertEqual(EarlierDefaults.domains, ["io.github.gasparoff.rays"])
    }

    func testSavedValuesAreCopiedOnceAndOnlyTheAppsKeys() {
        let layout = Data(#"{"slots":[{"panel":"stage","span":12}]}"#.utf8)
        let saved: [String: Any] = [
            DefaultsKey.liveLayout: layout, DefaultsKey.internalBPM: 140.0, DefaultsKey.sceneBank: "club",
            DefaultsKey.automaticSetup: true, "NSWindow Frame main": "0 0 1320 840", "SomethingElse": 7,
        ]
        let copied = EarlierDefaults.adopt(saved, into: defaults)
        XCTAssertEqual(
            Set(copied), [DefaultsKey.liveLayout, DefaultsKey.internalBPM, DefaultsKey.sceneBank, DefaultsKey.automaticSetup])
        XCTAssertEqual(defaults.data(forKey: DefaultsKey.liveLayout), layout)
        XCTAssertEqual(defaults.double(forKey: DefaultsKey.internalBPM), 140)
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.sceneBank), "club")
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.automaticSetup), "the first-launch setup is not run a second time")
        XCTAssertNil(defaults.object(forKey: "SomethingElse"), "only the app's own keys")
        XCTAssertNil(defaults.object(forKey: "NSWindow Frame main"))
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.earlierDefaultsAdopted))

        // Once: a value changed or removed afterwards is not brought back.
        defaults.removeObject(forKey: DefaultsKey.sceneBank)
        defaults.set(128.0, forKey: DefaultsKey.internalBPM)
        XCTAssertEqual(EarlierDefaults.adopt(saved, into: defaults), [])
        XCTAssertNil(defaults.object(forKey: DefaultsKey.sceneBank))
        XCTAssertEqual(defaults.double(forKey: DefaultsKey.internalBPM), 128)
    }

    func testAValueAlreadySavedUnderTheNewNameIsKept() {
        defaults.set("house", forKey: DefaultsKey.sceneBank)
        let copied = EarlierDefaults.adopt([DefaultsKey.sceneBank: "club", DefaultsKey.internalBPM: 150.0], into: defaults)
        XCTAssertEqual(copied, [DefaultsKey.internalBPM])
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.sceneBank), "house")
    }

    func testAFreshMacCopiesNothingAndIsNotAskedAgain() {
        XCTAssertEqual(EarlierDefaults.adopt([:], into: defaults), [])
        XCTAssertTrue(defaults.bool(forKey: DefaultsKey.earlierDefaultsAdopted))
        XCTAssertEqual(EarlierDefaults.adopt([DefaultsKey.sceneBank: "club"], into: defaults), [])
        XCTAssertNil(defaults.object(forKey: DefaultsKey.sceneBank))
    }
}
