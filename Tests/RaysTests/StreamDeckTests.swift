import XCTest
import RaysCore
import RaysEngine
@testable import RaysControl

/// Stream Deck MK.2: packet framing, key reports, the fixed layout and what each key shows.
/// Pure code only; the HID device itself is driven by `StreamDeckService` in the app.
final class StreamDeckTests: XCTestCase {
    // MARK: Model

    func testModelConstants() {
        XCTAssertEqual(StreamDeckMK2.vendorID, 0x0FD9)
        XCTAssertEqual(StreamDeckMK2.productID, 0x0080)
        XCTAssertEqual(StreamDeckMK2.keyCount, 15)
        XCTAssertEqual(StreamDeckMK2.columns * StreamDeckMK2.rows, StreamDeckMK2.keyCount)
        XCTAssertEqual(StreamDeckMK2.keyPixels, 72)
        XCTAssertTrue(StreamDeckMK2.flipsImageHorizontally && StreamDeckMK2.flipsImageVertically)
        XCTAssertEqual(StreamDeckMK2.imageReportLength, 1024)
        XCTAssertEqual(StreamDeckMK2.imagePayloadLength, 1016)
        XCTAssertEqual(StreamDeckMK2.featureReportLength, 32)
        XCTAssertEqual(StreamDeckMK2.inputReportLength, 512)
    }

    // MARK: Image reports

    func testSmallImageIsOnePaddedReportMarkedLast() {
        let jpeg = (0..<700).map { UInt8($0 % 251) }
        let reports = StreamDeckMK2.imageReports(key: 7, jpeg: jpeg)
        XCTAssertEqual(reports.count, 1)
        let r = reports[0]
        XCTAssertEqual(r.count, 1024)
        // 02 07 key last lenLo lenHi pageLo pageHi
        XCTAssertEqual(Array(r[0..<8]), [0x02, 0x07, 7, 1, UInt8(700 & 0xFF), UInt8(700 >> 8), 0, 0])
        XCTAssertEqual(Array(r[8..<708]), jpeg)
        XCTAssertTrue(r[708...].allSatisfy { $0 == 0 }, "padded with zeros to the report length")
    }

    func testThreeThousandByteImageSplitsIntoThreePages() {
        let jpeg = (0..<3000).map { UInt8(($0 * 7) % 256) }
        let reports = StreamDeckMK2.imageReports(key: 14, jpeg: jpeg)
        XCTAssertEqual(reports.count, 3)
        XCTAssertTrue(reports.allSatisfy { $0.count == 1024 })
        let lengths = reports.map { Int($0[4]) | Int($0[5]) << 8 }
        XCTAssertEqual(lengths, [1016, 1016, 968], "each header carries the length of its own page")
        XCTAssertEqual(reports.map { Int($0[6]) | Int($0[7]) << 8 }, [0, 1, 2])
        XCTAssertEqual(reports.map { $0[3] }, [0, 0, 1], "only the final page is marked last")
        XCTAssertTrue(reports.allSatisfy { $0[0] == 0x02 && $0[1] == 0x07 && $0[2] == 14 })
        var joined: [UInt8] = []
        for (report, length) in zip(reports, lengths) { joined += report[8..<(8 + length)] }
        XCTAssertEqual(joined, jpeg, "the pages carry the image in order, nothing lost")
        XCTAssertTrue(reports[2][(8 + 968)...].allSatisfy { $0 == 0 })
    }

    func testImageThatFillsPagesExactlyHasNoEmptyPage() {
        let jpeg = [UInt8](repeating: 0xAB, count: 1016 * 2)
        let reports = StreamDeckMK2.imageReports(key: 0, jpeg: jpeg)
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports.map { $0[3] }, [0, 1])
    }

    func testPageNumberUsesBothBytes() {
        let jpeg = [UInt8](repeating: 1, count: 1016 * 257 + 5)
        let reports = StreamDeckMK2.imageReports(key: 3, jpeg: jpeg)
        XCTAssertEqual(reports.count, 258)
        XCTAssertEqual(Array(reports[256][6...7]), [0x00, 0x01])
        XCTAssertEqual(Array(reports[257][4...7]), [5, 0, 0x01, 0x01])
    }

    func testNoReportsForAnEmptyImageOrAKeyTheDeckDoesNotHave() {
        XCTAssertTrue(StreamDeckMK2.imageReports(key: 0, jpeg: []).isEmpty)
        XCTAssertTrue(StreamDeckMK2.imageReports(key: 15, jpeg: [1, 2, 3]).isEmpty)
        XCTAssertTrue(StreamDeckMK2.imageReports(key: -1, jpeg: [1, 2, 3]).isEmpty)
    }

    // MARK: Feature reports

    func testBrightnessReport() {
        let r = StreamDeckMK2.brightnessReport(percent: 70)
        XCTAssertEqual(r.count, 32)
        XCTAssertEqual(Array(r[0..<3]), [0x03, 0x08, 70])
        XCTAssertTrue(r[3...].allSatisfy { $0 == 0 })
        XCTAssertEqual(StreamDeckMK2.brightnessReport(percent: 250)[2], 100, "limited to 100 %")
        XCTAssertEqual(StreamDeckMK2.brightnessReport(percent: -4)[2], 0)
    }

    func testResetReport() {
        let r = StreamDeckMK2.resetReport
        XCTAssertEqual(r.count, 32)
        XCTAssertEqual(Array(r[0..<2]), [0x03, 0x02])
        XCTAssertTrue(r[2...].allSatisfy { $0 == 0 })
    }

    func testSerialNumberFromFeatureReport() {
        // 06 <length> then ASCII, zero padded to 32 bytes.
        var report: [UInt8] = [0x06, 0x0C] + Array("DL34K1A04623".utf8)
        report += [UInt8](repeating: 0, count: 32 - report.count)
        XCTAssertEqual(StreamDeckMK2.serialNumber(featureReport: report), "DL34K1A04623")
        XCTAssertNil(StreamDeckMK2.serialNumber(featureReport: [0x06, 0x00] + [UInt8](repeating: 0, count: 30)))
        XCTAssertNil(StreamDeckMK2.serialNumber(featureReport: [0x06]))
        XCTAssertNil(StreamDeckMK2.serialNumber(featureReport: [0x05, 0x0C] + Array("DL34K1A04623".utf8)), "another report")
    }

    func testFirmwareVersionFromFeatureReport() {
        // 05 <length> <4 checksum bytes> then ASCII, zero padded.
        var report: [UInt8] = [0x05, 0x0C, 0xDE, 0xAD, 0xBE, 0xEF] + Array("1.01.000".utf8)
        report += [UInt8](repeating: 0, count: 32 - report.count)
        XCTAssertEqual(StreamDeckMK2.firmwareVersion(featureReport: report), "1.01.000")
        XCTAssertNil(StreamDeckMK2.firmwareVersion(featureReport: [0x05, 0x04, 1, 2, 3, 4, 0, 0]))
    }

    func testTextStopsAtTheFirstZeroAndDropsBytesThatAreNotPrintable() {
        let report: [UInt8] = [0x06, 0x1E] + Array("AB12".utf8) + [0x00] + Array("junk".utf8) + [UInt8](repeating: 0, count: 21)
        XCTAssertEqual(StreamDeckMK2.serialNumber(featureReport: report), "AB12")
        let odd: [UInt8] = [0x06, 0x05, 0x41, 0x07, 0x42, 0xFF, 0x43] + [UInt8](repeating: 0, count: 25)
        XCTAssertEqual(StreamDeckMK2.serialNumber(featureReport: odd), "ABC")
    }

    // MARK: Key reports

    private func keyReport(_ down: Set<Int>, length: Int = 512) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: length)
        report[0] = 0x01
        report[2] = 0x0F
        for key in down { report[4 + key] = 1 }
        return report
    }

    func testKeyStatesFromInputReport() throws {
        let states = try XCTUnwrap(StreamDeckMK2.keyStates(inputReport: keyReport([0, 6, 14])))
        XCTAssertEqual(states.count, 15)
        XCTAssertEqual(states.enumerated().filter(\.element).map(\.offset), [0, 6, 14])
        XCTAssertNotNil(StreamDeckMK2.keyStates(inputReport: keyReport([2], length: 19)), "4 header bytes and 15 keys are enough")
    }

    func testOtherOrShortReportsAreNotKeyReports() {
        var other = keyReport([1])
        other[0] = 0x02
        XCTAssertNil(StreamDeckMK2.keyStates(inputReport: other))
        XCTAssertNil(StreamDeckMK2.keyStates(inputReport: keyReport([1], length: 18)))
        XCTAssertNil(StreamDeckMK2.keyStates(inputReport: []))
    }

    func testTrackerReportsPressAndReleaseEdgesOnce() {
        var tracker = StreamDeckKeyTracker()
        XCTAssertEqual(tracker.update(inputReport: keyReport([])), [])
        XCTAssertEqual(tracker.update(inputReport: keyReport([3])), [StreamDeckKeyEdge(key: 3, pressed: true)])
        XCTAssertEqual(tracker.update(inputReport: keyReport([3])), [], "a held key is not pressed again")
        XCTAssertEqual(
            tracker.update(inputReport: keyReport([3, 9])), [StreamDeckKeyEdge(key: 9, pressed: true)])
        XCTAssertEqual(
            tracker.update(inputReport: keyReport([])),
            [StreamDeckKeyEdge(key: 3, pressed: false), StreamDeckKeyEdge(key: 9, pressed: false)])
        XCTAssertEqual(tracker.update(inputReport: [0x02, 0, 0, 0]), [], "a report that is not a key report changes nothing")
    }

    func testTrackerCoversAllFifteenKeys() {
        var tracker = StreamDeckKeyTracker()
        let all = Set(0..<15)
        XCTAssertEqual(tracker.update(inputReport: keyReport(all)).map(\.key), Array(0..<15))
        XCTAssertEqual(tracker.held, [Bool](repeating: true, count: 15))
        XCTAssertEqual(tracker.releaseAll(), (0..<15).map { StreamDeckKeyEdge(key: $0, pressed: false) })
        XCTAssertEqual(tracker.releaseAll(), [])
    }

    // MARK: Key positions

    func testKeyIndexRunsLeftToRightTopToBottom() {
        XCTAssertEqual(StreamDeckMK2.keyIndex(row: 0, column: 0), 0)
        XCTAssertEqual(StreamDeckMK2.keyIndex(row: 0, column: 4), 4)
        XCTAssertEqual(StreamDeckMK2.keyIndex(row: 1, column: 0), 5)
        XCTAssertEqual(StreamDeckMK2.keyIndex(row: 2, column: 4), 14)
        XCTAssertNil(StreamDeckMK2.keyIndex(row: 3, column: 0))
        XCTAssertNil(StreamDeckMK2.keyIndex(row: 0, column: 5))
        XCTAssertNil(StreamDeckMK2.keyIndex(row: -1, column: 0))
        for key in 0..<15 {
            let p = StreamDeckMK2.position(key: key)
            XCTAssertEqual(p.flatMap { StreamDeckMK2.keyIndex(row: $0.row, column: $0.column) }, key)
        }
        XCTAssertNil(StreamDeckMK2.position(key: 15))
    }

    // MARK: Layout

    func testEveryKeyHasARoleAndEveryRoleOneKey() {
        XCTAssertEqual(StreamDeckLayout.roles.count, 15)
        XCTAssertEqual(Set(StreamDeckLayout.roles).count, 15, "no role is on two keys")
        for key in 0..<15 {
            let role = StreamDeckLayout.role(key: key)
            XCTAssertNotNil(role)
            XCTAssertEqual(role.flatMap(StreamDeckLayout.key(for:)), key)
        }
        XCTAssertNil(StreamDeckLayout.role(key: 15))
        XCTAssertNil(StreamDeckLayout.role(key: -1))
    }

    func testLayoutMatchesThePlan() {
        func role(_ row: Int, _ column: Int) -> StreamDeckRole? {
            StreamDeckMK2.keyIndex(row: row, column: column).flatMap(StreamDeckLayout.role(key:))
        }
        XCTAssertEqual((0..<5).map { role(0, $0) }, [.pad(0), .pad(1), .pad(2), .pad(3), .pad(4)])
        XCTAssertEqual((0..<5).map { role(1, $0) }, [.pad(5), .bank, .auto, .flash, .buildDrop])
        XCTAssertEqual((0..<5).map { role(2, $0) }, [.firstBeat, .playPause, .lights, .stop, .blackout])
    }

    private func press(_ role: StreamDeckRole) -> StreamDeckAction? {
        StreamDeckLayout.key(for: role).flatMap { StreamDeckLayout.action(for: StreamDeckKeyEdge(key: $0, pressed: true)) }
    }

    private func release(_ role: StreamDeckRole) -> StreamDeckAction? {
        StreamDeckLayout.key(for: role).flatMap { StreamDeckLayout.action(for: StreamDeckKeyEdge(key: $0, pressed: false)) }
    }

    func testPressesBecomeActions() {
        for pad in 0..<6 { XCTAssertEqual(press(.pad(pad)), .pad(pad)) }
        XCTAssertEqual(press(.bank), .nextBank)
        XCTAssertEqual(press(.auto), .toggleAuto)
        XCTAssertEqual(press(.firstBeat), .firstBeat)
        XCTAssertEqual(press(.playPause), .playPause)
        XCTAssertEqual(press(.lights), .toggleLights)
        XCTAssertEqual(press(.stop), .stop)
        XCTAssertEqual(press(.blackout), .toggleBlackout)
    }

    func testOnlyHoldKeysActOnRelease() {
        XCTAssertEqual(press(.flash), .flash(true))
        XCTAssertEqual(release(.flash), .flash(false))
        XCTAssertEqual(press(.buildDrop), .buildDrop(true))
        XCTAssertEqual(release(.buildDrop), .buildDrop(false))
        let others: [StreamDeckRole] = (0..<6).map(StreamDeckRole.pad) + [.bank, .auto, .firstBeat, .playPause, .lights, .stop, .blackout]
        for role in others { XCTAssertNil(release(role), "\(role) does nothing on release") }
        XCTAssertNil(StreamDeckLayout.action(for: StreamDeckKeyEdge(key: 99, pressed: true)))
    }

    func testAllFifteenKeysProduceAnActionWhenPressed() {
        for key in 0..<15 { XCTAssertNotNil(StreamDeckLayout.action(for: StreamDeckKeyEdge(key: key, pressed: true))) }
    }

    /// A deck unplugged with a hold key down must not leave Flash on, and must not turn the lost
    /// release of Build into a Drop: the show stops instead, as it does for a MIDI controller.
    func testLosingTheDeckWithHoldKeysDownEndsThemSafely() throws {
        var held = [Bool](repeating: false, count: 15)
        XCTAssertEqual(StreamDeckLayout.actionsWhenLost(held: held), [])
        held[try XCTUnwrap(StreamDeckLayout.key(for: .flash))] = true
        held[try XCTUnwrap(StreamDeckLayout.key(for: .pad(2)))] = true
        XCTAssertEqual(StreamDeckLayout.actionsWhenLost(held: held), [.flash(false)])
        held[try XCTUnwrap(StreamDeckLayout.key(for: .buildDrop))] = true
        XCTAssertEqual(StreamDeckLayout.actionsWhenLost(held: held), [.flash(false), .stop])
    }

    /// Same rule as MIDI controllers: behind an open scene editor nothing may replace the preview.
    func testActionsBlockedWhileTheSceneEditorIsOpen() {
        let blocked: [StreamDeckAction] = [.pad(0), .pad(5), .nextBank, .firstBeat, .playPause, .buildDrop(true)]
        for action in blocked { XCTAssertTrue(action.blockedWhileEditing, "\(action)") }
        // Auto may be switched: the session itself starts no pad behind the editor.
        let allowed: [StreamDeckAction] = [
            .toggleAuto, .flash(true), .flash(false), .buildDrop(false), .toggleLights, .stop, .toggleBlackout,
        ]
        for action in allowed { XCTAssertFalse(action.blockedWhileEditing, "\(action)") }
    }

    // MARK: Key faces

    private func state() -> StreamDeckShowState {
        var s = StreamDeckShowState()
        let names = ["Ambra", "Pulse", "Onda", "Fuoco", "Build", "Drop"]
        s.pads = names.enumerated().map { index, name in
            StreamDeckShowState.Pad(
                title: name,
                colors: [StreamDeckColor(1, Double(index) / 6, 0), StreamDeckColor(0, 0.2, 1)])
        }
        s.bankName = "Club"
        s.tempoText = "140.0"
        s.stopped = false
        return s
    }

    private func face(_ role: StreamDeckRole, _ s: StreamDeckShowState) throws -> StreamDeckKeyFace {
        let faces = StreamDeckFaces.faces(for: s)
        XCTAssertEqual(faces.count, 15)
        return faces[try XCTUnwrap(StreamDeckLayout.key(for: role))]
    }

    func testPadKeysShowThePadNameAndItsColours() throws {
        let s = state()
        for pad in 0..<6 {
            let f = try face(.pad(pad), s)
            XCTAssertEqual(f.title, s.pads[pad].title)
            XCTAssertEqual(f.background, s.pads[pad].colors)
            XCTAssertEqual(f.border, .none)
            XCTAssertTrue(f.dim, "a pad that is not playing is dim")
        }
    }

    func testPlayingPadIsLitWithASolidBorder() throws {
        var s = state()
        s.playingPad = 2
        let playing = try face(.pad(2), s)
        XCTAssertFalse(playing.dim)
        XCTAssertEqual(playing.border, .solid)
        XCTAssertTrue(try face(.pad(3), s).dim)
        XCTAssertEqual(try face(.pad(3), s).border, .none)
    }

    func testNoPadIsLitWhileTheShowIsStopped() throws {
        var s = state()
        s.playingPad = 2
        s.stopped = true
        XCTAssertTrue(try face(.pad(2), s).dim)
        XCTAssertEqual(try face(.pad(2), s).border, .none)
    }

    func testQueuedPadHasAPulsingBorder() throws {
        var s = state()
        s.playingPad = 0
        s.queuedPad = 4
        let queued = try face(.pad(4), s)
        XCTAssertEqual(queued.border, .pulsing)
        XCTAssertFalse(queued.dim)
        XCTAssertEqual(try face(.pad(0), s).border, .solid, "the playing pad stays lit until the queued one starts")
        XCTAssertTrue(StreamDeckFaces.needsPulse(StreamDeckFaces.faces(for: s)))
        s.queuedPad = nil
        XCTAssertFalse(StreamDeckFaces.needsPulse(StreamDeckFaces.faces(for: s)))
    }

    func testAPadWithoutColoursOrNameStillGetsAFace() throws {
        var s = state()
        s.pads = []
        let f = try face(.pad(5), s)
        XCTAssertEqual(f.title, "6")
        XCTAssertFalse(f.background.isEmpty)
    }

    func testAutoKeyIsGreyWhenOff() throws {
        let s = state()
        XCTAssertFalse(s.autoOn)
        let off = try face(.auto, s)
        XCTAssertEqual(off.title, "AUTO")
        XCTAssertEqual(off.subtitle, "OFF")
        XCTAssertTrue(off.dim)
        XCTAssertEqual(off.background, [StreamDeckKeyFace.neutral])
        XCTAssertEqual(off.border, .none)
    }

    func testAutoKeyIsGreenWithTheLevelWhileItFollowsTheMusic() throws {
        var s = state()
        s.auto = .following("Loud")
        XCTAssertTrue(s.autoOn)
        let loud = try face(.auto, s)
        XCTAssertEqual(loud.title, "AUTO")
        XCTAssertEqual(loud.subtitle, "LOUD", "the level the music is at, under the name")
        XCTAssertFalse(loud.dim)
        XCTAssertEqual(loud.background, [StreamDeckKeyFace.green])
        XCTAssertEqual(loud.border, .solid)
        s.auto = .following("Quiet")
        XCTAssertEqual(try face(.auto, s).subtitle, "QUIET")
        s.auto = .following("  ")
        XCTAssertEqual(try face(.auto, s).subtitle, "ON", "without a level word the key still says it is on")
    }

    /// On, but with nothing to follow: not green (it is not choosing scenes), amber lettering.
    func testAutoKeyIsAmberWhileItWaitsOrNeedsListen() throws {
        var s = state()
        s.auto = .waiting
        XCTAssertTrue(s.autoOn)
        let waiting = try face(.auto, s)
        XCTAssertEqual(waiting.title, "AUTO")
        XCTAssertEqual(waiting.subtitle, "WAITING")
        XCTAssertEqual(waiting.background, [StreamDeckKeyFace.neutral])
        XCTAssertEqual(waiting.text, StreamDeckKeyFace.amber)
        XCTAssertEqual(waiting.border, .none)
        XCTAssertFalse(waiting.dim, "it is on, so it is not drawn as an off key")

        s.auto = .needsListen
        let needsListen = try face(.auto, s)
        XCTAssertEqual(needsListen.subtitle, "NO LISTEN")
        XCTAssertEqual(needsListen.text, StreamDeckKeyFace.amber)
        XCTAssertEqual(needsListen.background, [StreamDeckKeyFace.neutral])
        XCTAssertNotEqual(needsListen, waiting)
    }

    func testOnlyTheAutoKeyIsRedrawnWhenTheLevelChanges() throws {
        var s = state()
        s.auto = .following("Quiet")
        let quiet = StreamDeckFaces.faces(for: s)
        s.auto = .following("Loud")
        let loud = StreamDeckFaces.faces(for: s)
        XCTAssertEqual(StreamDeckFaces.changedKeys(from: quiet, to: loud), [try XCTUnwrap(StreamDeckLayout.key(for: .auto))])
        XCTAssertEqual(StreamDeckFaces.changedKeys(from: loud, to: StreamDeckFaces.faces(for: s)), [])
    }

    func testBlackoutKeyIsRedWhenOn() throws {
        var s = state()
        let off = try face(.blackout, s)
        XCTAssertNotEqual(off.background, [StreamDeckKeyFace.red])
        XCTAssertEqual(off.text, StreamDeckKeyFace.red, "off: red lettering on a dark key")
        s.blackout = true
        let on = try face(.blackout, s)
        XCTAssertEqual(on.background, [StreamDeckKeyFace.red])
        XCTAssertEqual(on.border, .solid)
        XCTAssertFalse(on.dim)
    }

    func testLightsKeyShowsOnOrOff() throws {
        var s = state()
        let off = try face(.lights, s)
        XCTAssertEqual(off.subtitle, "OFF")
        XCTAssertTrue(off.dim)
        s.lightsOn = true
        let on = try face(.lights, s)
        XCTAssertEqual(on.subtitle, "ON")
        XCTAssertEqual(on.background, [StreamDeckKeyFace.green])
    }

    func testFirstBeatKeyShowsTheTempoAndTheListenMark() throws {
        var s = state()
        let plain = try face(.firstBeat, s)
        XCTAssertEqual(plain.title, "140.0")
        XCTAssertNil(plain.mark, "no mark unless Listen is the beat source")
        s.listen = .searching
        XCTAssertEqual(try face(.firstBeat, s).mark, .searching)
        s.listen = .locked
        XCTAssertEqual(try face(.firstBeat, s).mark, .locked)
    }

    func testPlayPauseKeyFollowsTheShow() throws {
        var s = state()
        XCTAssertEqual(try face(.playPause, s).title, "PAUSE")
        XCTAssertTrue(try face(.stop, s).dim == false)
        s.stopped = true
        XCTAssertEqual(try face(.playPause, s).title, "PLAY")
        XCTAssertFalse(try face(.playPause, s).dim, "Play is offered, so it is lit")
        XCTAssertTrue(try face(.stop, s).dim, "nothing to stop")
    }

    func testBankKeyShowsTheBankName() throws {
        let f = try face(.bank, state())
        XCTAssertEqual(f.title, "Club")
    }

    func testHoldKeysLightWhileTheyAct() throws {
        var s = state()
        XCTAssertTrue(try face(.flash, s).dim)
        XCTAssertTrue(try face(.buildDrop, s).dim)
        s.flashing = true
        s.building = true
        XCTAssertFalse(try face(.flash, s).dim)
        XCTAssertFalse(try face(.buildDrop, s).dim)
        XCTAssertEqual(try face(.buildDrop, s).border, .solid)
    }

    func testEveryFaceHasShortTextAndReadableContrast() {
        var s = state()
        s.auto = .following("Medium"); s.blackout = true; s.lightsOn = true; s.playingPad = 1; s.queuedPad = 3; s.listen = .locked
        var waiting = state()
        waiting.auto = .waiting
        var needsListen = state()
        needsListen.auto = .needsListen
        for variant in [state(), s, waiting, needsListen] {
            for (key, f) in StreamDeckFaces.faces(for: variant).enumerated() {
                XCTAssertFalse(f.title.isEmpty, "key \(key)")
                XCTAssertLessThanOrEqual(f.title.count, 9, "key \(key): \(f.title)")
                XCTAssertLessThanOrEqual(f.subtitle?.count ?? 0, 9, "key \(key)")
                XCTAssertFalse(f.background.isEmpty, "key \(key)")
                // Flat keys: the lettering must stand out from the key. Pad keys get a dark scrim
                // under white text from the renderer, whatever the scene's colours are.
                if f.background.count == 1 {
                    XCTAssertGreaterThan(abs(f.text.luminance - f.background[0].luminance), 0.3, "key \(key): \(f.title)")
                }
            }
        }
    }

    // MARK: Redraw only what changed

    func testOnlyChangedKeysAreRedrawn() throws {
        let before = state()
        let old = StreamDeckFaces.faces(for: before)
        XCTAssertEqual(StreamDeckFaces.changedKeys(from: old, to: old), [])
        XCTAssertEqual(StreamDeckFaces.changedKeys(from: nil, to: old), Array(0..<15), "a deck just connected gets every key")

        var after = before
        after.blackout = true
        XCTAssertEqual(
            StreamDeckFaces.changedKeys(from: old, to: StreamDeckFaces.faces(for: after)),
            [try XCTUnwrap(StreamDeckLayout.key(for: .blackout))])

        after = before
        after.playingPad = 1
        XCTAssertEqual(
            StreamDeckFaces.changedKeys(from: old, to: StreamDeckFaces.faces(for: after)),
            [try XCTUnwrap(StreamDeckLayout.key(for: .pad(1)))])

        after = before
        after.tempoText = "141.0"
        XCTAssertEqual(
            StreamDeckFaces.changedKeys(from: old, to: StreamDeckFaces.faces(for: after)),
            [try XCTUnwrap(StreamDeckLayout.key(for: .firstBeat))])

        after = before
        after.bankName = "House"
        after.pads[0].title = "Alba"
        let changed = StreamDeckFaces.changedKeys(from: old, to: StreamDeckFaces.faces(for: after))
        XCTAssertEqual(Set(changed), [try XCTUnwrap(StreamDeckLayout.key(for: .pad(0))), try XCTUnwrap(StreamDeckLayout.key(for: .bank))])
    }

    func testChangedKeysWithAListOfAnotherLengthRedrawsEverything() {
        let faces = StreamDeckFaces.faces(for: state())
        XCTAssertEqual(StreamDeckFaces.changedKeys(from: Array(faces.prefix(3)), to: faces), Array(0..<15))
    }

    // MARK: Tempo text

    func testTempoTextHasOneDecimalAndADashWithoutTempo() {
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: 140), "140.0")
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: 127.96), "128.0")
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: 99.94), "99.9")
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: nil), "—")
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: .nan), "—")
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: 140.04), StreamDeckShowState.tempoText(bpm: 139.96), "same text, no redraw")
        XCTAssertEqual(StreamDeckShowState.tempoTenths(bpm: 140.04), 1400)
        XCTAssertEqual(StreamDeckShowState.tempoTenths(bpm: 139.96), 1400)
        XCTAssertEqual(StreamDeckShowState.tempoTenths(bpm: 120.25), 1203)
        XCTAssertEqual(StreamDeckShowState.tempoText(bpm: 120.25), "120.3", "the text follows the tenths, so both change together")
        XCTAssertNil(StreamDeckShowState.tempoTenths(bpm: 0))
        XCTAssertNil(StreamDeckShowState.tempoTenths(bpm: .infinity))
    }

    func testColourFromALightColourFoldsWhiteIn() {
        let c = StreamDeckColor(LightColor(0.2, 0.4, 0.6, 0))
        XCTAssertEqual(c, StreamDeckColor(0.2, 0.4, 0.6))
        XCTAssertGreaterThan(StreamDeckColor(LightColor(0, 0, 0, 1)).luminance, 0.8, "a white channel shows as white")
        XCTAssertEqual(StreamDeckColor(2, -1, 0.5), StreamDeckColor(1, 0, 0.5), "components are limited to 0…1")
    }
}

/// The two Stream Deck preferences: saved only once they differ from the defaults, so
/// preferences written by earlier builds keep exactly the keys they had.
final class StreamDeckPreferencesTests: XCTestCase {
    func testDefaults() {
        let p = Preferences()
        XCTAssertTrue(p.streamDeckEnabled, "a connected deck is used unless the user turns it off")
        XCTAssertEqual(p.streamDeckBrightness, 70)
    }

    func testPreferencesFromBeforeTheStreamDeckDecodeAndGainNoKeys() throws {
        // preferences.json as written by the build before Stream Deck support.
        let old = #"""
            {"scene":"pulse","master":0.4,"energy":0.7,"subdivision":"one","startStopSync":false,"beatSource":"audio",
             "xdjDeck":0,"outputEnabled":false,"blackout":false,"audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1,
             "audioOffsetMs":-20,"audioEnergyAmount":0.6}
            """#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.beatSource, .audio)
        XCTAssertEqual(p.audioOffsetMs, -20)
        XCTAssertTrue(p.streamDeckEnabled)
        XCTAssertEqual(p.streamDeckBrightness, 70)

        let data = try JSONEncoder().encode(p)
        let keys = Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let expected: Set<String> = [
            "scene", "master", "energy", "subdivision", "startStopSync", "beatSource", "xdjDeck", "outputEnabled", "blackout",
            "output", "audioDeviceUID", "audioChannel", "audioOffsetMs", "audioEnergyAmount",
        ]
        XCTAssertEqual(keys, expected, "untouched Stream Deck settings are not written")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data), p)
    }

    func testChangedSettingsRoundTripAndDefaultsAreNotWritten() throws {
        var p = Preferences()
        p.streamDeckEnabled = false
        p.streamDeckBrightness = 35
        let data = try JSONEncoder().encode(p)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["streamDeckEnabled"] as? Bool, false)
        XCTAssertEqual(json["streamDeckBrightness"] as? Int, 35)
        let back = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(back, p)
        XCTAssertFalse(back.streamDeckEnabled)
        XCTAssertEqual(back.streamDeckBrightness, 35)

        p.streamDeckEnabled = true
        p.streamDeckBrightness = 70
        let reset = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(reset["streamDeckEnabled"], "back at the default: not written")
        XCTAssertNil(reset["streamDeckBrightness"], "back at the default: not written")
        XCTAssertEqual(p, Preferences())
    }

    func testBrightnessIsLimited() throws {
        var p = Preferences()
        p.streamDeckBrightness = 0
        XCTAssertEqual(p.streamDeckBrightness, 10, "never so dark that the keys cannot be read")
        p.streamDeckBrightness = 400
        XCTAssertEqual(p.streamDeckBrightness, 100)
        let high = try JSONDecoder().decode(Preferences.self, from: Data(#"{"streamDeckBrightness":900}"#.utf8))
        XCTAssertEqual(high.streamDeckBrightness, 100)
        let low = try JSONDecoder().decode(Preferences.self, from: Data(#"{"streamDeckBrightness":-3}"#.utf8))
        XCTAssertEqual(low.streamDeckBrightness, 10)
    }

    // MARK: The user's keys

    private func held(_ keys: Int...) -> [Bool] { (0..<StreamDeckMK2.keyCount).map(keys.contains) }

    func testTheKeysStartAsTheStandardLayout() {
        let keys = StreamDeckKeys()
        XCTAssertEqual(keys, .standard)
        XCTAssertEqual(keys.roles, StreamDeckLayout.roles.map { $0 })
        XCTAssertEqual(keys.roles.count, StreamDeckMK2.keyCount)
        XCTAssertEqual(StreamDeckRole.all.count, 15)
        XCTAssertEqual(Set(StreamDeckRole.all), Set(StreamDeckLayout.roles), "every role of the standard layout can be chosen")
        for key in 0..<StreamDeckMK2.keyCount {
            for pressed in [true, false] {
                let edge = StreamDeckKeyEdge(key: key, pressed: pressed)
                XCTAssertEqual(keys.action(for: edge, held: held()), StreamDeckLayout.action(for: edge))
            }
        }
    }

    func testAnyFunctionGoesOnAnyKeyAndAKeyCanBeEmpty() {
        var keys = StreamDeckKeys.standard
        keys.set(.blackout, key: 0)
        keys.set(nil, key: 4)
        keys.set(.stop, key: 99)
        XCTAssertEqual(keys.role(key: 0), .blackout)
        XCTAssertNil(keys.role(key: 4))
        XCTAssertNil(keys.role(key: 99))
        XCTAssertEqual(keys.keys(for: .blackout), [0, 14], "one function on two keys")
        XCTAssertEqual(keys.keys(for: .pad(0)), [])
        XCTAssertEqual(keys.action(for: StreamDeckKeyEdge(key: 0, pressed: true), held: held(0)), .toggleBlackout)
        XCTAssertEqual(keys.action(for: StreamDeckKeyEdge(key: 14, pressed: true), held: held(14)), .toggleBlackout)
        XCTAssertNil(keys.action(for: StreamDeckKeyEdge(key: 4, pressed: true), held: held(4)), "an empty key does nothing")
        XCTAssertNil(keys.action(for: StreamDeckKeyEdge(key: 4, pressed: false), held: held()))
        // Lists of another length: missing keys are empty, extra ones are dropped.
        XCTAssertEqual(StreamDeckKeys([.stop]).roles, [.stop] + [StreamDeckRole?](repeating: nil, count: 14))
        XCTAssertEqual(StreamDeckKeys([StreamDeckRole?](repeating: .stop, count: 40)).roles.count, 15)
    }

    func testAnEmptyKeyIsDarkAndTheOthersShowTheirFunction() {
        var keys = StreamDeckKeys.standard
        keys.set(nil, key: 5)
        keys.set(.blackout, key: 0)
        let state = StreamDeckShowState()
        let faces = StreamDeckFaces.faces(for: state, keys: keys)
        XCTAssertEqual(faces.count, 15)
        XCTAssertEqual(faces[5], StreamDeckFaces.empty)
        XCTAssertEqual(faces[5].title, "")
        XCTAssertEqual(faces[0], StreamDeckFaces.face(for: .blackout, state: state))
        XCTAssertEqual(faces[0], faces[14], "the same function looks the same on both keys")
        XCTAssertEqual(StreamDeckFaces.faces(for: state), StreamDeckFaces.faces(for: state, keys: .standard))
        XCTAssertFalse(StreamDeckFaces.needsPulse([StreamDeckFaces.empty]))
    }

    /// Flash on two keys acts as one Flash: on with the first key down, off with the last one up.
    func testAHeldFunctionOnTwoKeysActsAsOne() {
        var keys = StreamDeckKeys.standard
        keys.set(.flash, key: 0)
        let flash = keys.keys(for: .flash)
        XCTAssertEqual(flash, [0, 8])
        XCTAssertEqual(keys.action(for: StreamDeckKeyEdge(key: 0, pressed: true), held: held(0)), .flash(true))
        XCTAssertNil(keys.action(for: StreamDeckKeyEdge(key: 8, pressed: true), held: held(0, 8)), "already on")
        XCTAssertNil(keys.action(for: StreamDeckKeyEdge(key: 0, pressed: false), held: held(8)), "the other key still holds it")
        XCTAssertEqual(keys.action(for: StreamDeckKeyEdge(key: 8, pressed: false), held: held()), .flash(false))
        XCTAssertEqual(keys.actionsWhenLost(held: held(0)), [.flash(false)])
        XCTAssertEqual(keys.actionsWhenLost(held: held(0, 8)), [.flash(false)], "once, however many keys held it")
        XCTAssertEqual(keys.actionsWhenLost(held: held(1)), [])
    }

    /// A function moved away from a key that is being held would never see its release.
    func testMovingAHeldFlashOrBuildEndsIt() {
        let keys = StreamDeckKeys.standard
        let flash = keys.keys(for: .flash)[0], build = keys.keys(for: .buildDrop)[0]
        var moved = keys
        moved.set(.stop, key: flash)
        moved.set(nil, key: build)
        XCTAssertEqual(keys.actionsWhenChanged(to: moved, held: held()), [], "nothing held: nothing to end")
        XCTAssertEqual(keys.actionsWhenChanged(to: moved, held: held(flash)), [.flash(false)])
        XCTAssertEqual(keys.actionsWhenChanged(to: moved, held: held(build)), [.stop], "a held Build is stopped, not dropped")
        XCTAssertEqual(keys.actionsWhenChanged(to: moved, held: held(flash, build)), [.flash(false), .stop])
        XCTAssertEqual(keys.actionsWhenChanged(to: keys, held: held(flash, build)), [], "the same layout: still held")
        // Another key changes: a held Flash stays held.
        var other = keys
        other.set(nil, key: 0)
        XCTAssertEqual(keys.actionsWhenChanged(to: other, held: held(flash)), [])
    }

    func testTheKeysAreSavedAsFifteenNamesAndOnlyOnceChanged() throws {
        var p = Preferences()
        XCTAssertEqual(p.streamDeckKeys, .standard)
        let untouched = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(untouched["streamDeckKeys"], "the standard layout is not written")

        var keys = StreamDeckKeys.standard
        keys.set(nil, key: 4)
        keys.set(.blackout, key: 5)
        p.streamDeckKeys = keys
        let data = try JSONEncoder().encode(p)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(
            written["streamDeckKeys"] as? [String],
            [
                "pad1", "pad2", "pad3", "pad4", "", "blackout", "bank", "auto", "flash", "buildDrop", "firstBeat", "playPause", "lights",
                "stop", "blackout",
            ])
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: data).streamDeckKeys, keys)

        p.streamDeckKeys = .standard
        let reset = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        XCTAssertNil(reset["streamDeckKeys"], "back at the standard layout: not written")
        for role in StreamDeckRole.all { XCTAssertEqual(StreamDeckRole(savedName: role.savedName), role) }
    }

    func testPreferencesSavedBeforeTheKeysCouldBeMovedLoadTheStandardLayout() throws {
        // preferences.json as written by the build with the fixed Stream Deck layout.
        let old = #"{"scene":"respiro","master":0.8,"beatSource":"audio","streamDeckEnabled":false,"streamDeckBrightness":40}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(p.streamDeckKeys, .standard)
        XCTAssertEqual(p.scene, .respiro)
        XCTAssertFalse(p.streamDeckEnabled)
        XCTAssertEqual(p.streamDeckBrightness, 40)
    }

    func testOddSavedKeysStillLoad() throws {
        func keys(_ json: String) throws -> StreamDeckKeys {
            try JSONDecoder().decode(Preferences.self, from: Data(#"{"scene":"pulse","streamDeckKeys":\#(json)}"#.utf8)).streamDeckKeys
        }
        // A name from a later build is an empty key; the others are read.
        let unknown = try keys(#"["stop","laserOnly","pad2"]"#)
        XCTAssertEqual(unknown.roles, [.stop, nil, .pad(1)] + [StreamDeckRole?](repeating: nil, count: 12))
        for bad in [#""stop""#, "7", "null", #"{"0":"stop"}"#, "[1,2,3]"] {
            XCTAssertEqual(try keys(bad), .standard, "not a list of names: the standard layout (\(bad))")
        }
        XCTAssertEqual(try keys("[]").roles, [StreamDeckRole?](repeating: nil, count: 15), "an empty list: every key empty")
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"scene":"pulse","streamDeckKeys":7}"#.utf8))
        XCTAssertEqual(p.scene, .pulse, "the rest of the file still loads")
    }

    func testValuesOfTheWrongTypeFallBackToTheDefaults() throws {
        let odd = #"{"scene":"pulse","streamDeckEnabled":"yes","streamDeckBrightness":"bright"}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(odd.utf8))
        XCTAssertEqual(p.scene, .pulse, "the rest of the file still loads")
        XCTAssertTrue(p.streamDeckEnabled)
        XCTAssertEqual(p.streamDeckBrightness, 70)
    }
}
