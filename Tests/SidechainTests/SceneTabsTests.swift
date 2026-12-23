import XCTest
@testable import SidechainCore
@testable import SidechainEngine

/// The Scenes panel's tabs: a bank's pads, or the user's own scenes.
final class SceneTabsTests: XCTestCase {
    func testMyScenesShowsOnlyWhileThereIsASceneOfOnesOwn() {
        XCTAssertEqual(SceneTab.shown(mineSelected: true, bank: .club, personalCount: 2), .mine)
        XCTAssertEqual(SceneTab.shown(mineSelected: true, bank: .club, personalCount: 0), .bank(.club), "the last one was deleted")
        XCTAssertEqual(SceneTab.shown(mineSelected: false, bank: .house, personalCount: 5), .bank(.house))
        XCTAssertEqual(SceneTab.shown(mineSelected: false, bank: .house, personalCount: 0), .bank(.house))
    }

    func testKeysOneToNinePlayTheOwnScenesInOrder() {
        XCTAssertEqual(SceneTab.personalIndex(forKey: 1, count: 3), 0)
        XCTAssertEqual(SceneTab.personalIndex(forKey: 3, count: 3), 2)
        XCTAssertNil(SceneTab.personalIndex(forKey: 4, count: 3), "a key without a scene")
        XCTAssertNil(SceneTab.personalIndex(forKey: 0, count: 3))
        XCTAssertNil(SceneTab.personalIndex(forKey: -1, count: 3))
        XCTAssertEqual(SceneTab.personalIndex(forKey: 9, count: 12), 8)
        XCTAssertNil(SceneTab.personalIndex(forKey: 10, count: 12), "there is no key 10")
        XCTAssertNil(SceneTab.personalIndex(forKey: 1, count: 0))
    }

    func testACardShowsTheKeyThatPlaysIt() {
        XCTAssertEqual(SceneTab.key(forPersonalIndex: 0), 1)
        XCTAssertEqual(SceneTab.key(forPersonalIndex: 8), 9)
        XCTAssertNil(SceneTab.key(forPersonalIndex: 9), "the tenth scene has no key")
        XCTAssertNil(SceneTab.key(forPersonalIndex: -1))
        for index in 0..<12 {
            guard let key = SceneTab.key(forPersonalIndex: index) else { continue }
            XCTAssertEqual(SceneTab.personalIndex(forKey: key, count: 12), index, "the key on the card is the key that plays it")
        }
    }
}
