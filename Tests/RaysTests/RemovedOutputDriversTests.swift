import RaysCore
import RaysEngine
import RaysOutput
import XCTest

/// Output drivers this fork no longer has: Art-Net and sACN (E1.31), sent to boxes on the network,
/// and the ENTTEC DMX USB Pro protocol on a serial port. A `preferences.json` written while they
/// existed carries settings under `output.sacn` and `output.dmxUSBPro`, whatever driver was chosen,
/// the Art-Net node under `preferredNodeIdentity`, and may name one of them as the driver. Such a file must keep loading: the settings of the
/// removed drivers are read past, a removed driver becomes the driver of a fresh install, and
/// everything else in the file is still read.
final class RemovedOutputDriversTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL!
    private var store: ConfigStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("rays-removed-drivers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = ConfigStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The `output` object as a build with every driver wrote it for somebody on the Open DMX cable.
    private static let cableOutput = #"""
        {"driverID":"opendmx","sacn":{"mode":"multicast","priority":100,"sourceName":"RAYS","universeOffset":1},
         "dmxUSBPro":{},"openDMX":{"devicePath":"/dev/cu.usbserial-B001A2CD"}}
        """#

    /// The same for somebody who sent sACN to one receiver.
    private static let sacnOutput = #"""
        {"driverID":"sacn","sacn":{"mode":"unicast","unicastIP":{"value":167772169},"priority":150,"sourceName":"RAYS",
         "universeOffset":0,"cid":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"},"dmxUSBPro":{},
         "openDMX":{"devicePath":"/dev/cu.usbserial-B001A2CD","universe":1}}
        """#

    /// The same for somebody who sent Art-Net to a node on the network.
    private static let artNetOutput = #"""
        {"driverID":"artnet","sacn":{"mode":"multicast","priority":100,"sourceName":"RAYS","universeOffset":1},
         "dmxUSBPro":{},"openDMX":{"devicePath":"/dev/cu.usbserial-B001A2CD","universe":1}}
        """#

    /// The same for somebody on a DMX USB Pro, with its own device and universe.
    private static let usbProOutput = #"""
        {"driverID":"dmxusbpro","sacn":{"mode":"multicast","priority":100,"sourceName":"RAYS","universeOffset":1},
         "dmxUSBPro":{"devicePath":"/dev/cu.usbserial-EN123456","universe":1},
         "openDMX":{"devicePath":"/dev/cu.usbserial-B001A2CD","universe":1}}
        """#

    /// `preferences.json` with most settings changed, around one of the `output` objects above.
    private func oldFile(output: String) -> String {
        #"""
        {"scene":"chase","master":0.6,"energy":0.7,"subdivision":"one","startStopSync":true,"beatSource":"rekordbox",
         "outputEnabled":true,"blackout":true,"preferredNodeIdentity":"00:50:c2:11:22:33",
         "audioDeviceUID":"BuiltInSpeakerDevice","audioChannel":1,"audioOffsetMs":-35,"audioEnergyAmount":0.75,
         "autoScenes":true,"autoScenePads":{"quiet":"sunset","medium":"chase","loud":"aurora"},
         "stillInSilence":false,"streamDeckEnabled":false,"streamDeckBrightness":40,"output":\#(output)}
        """#
    }

    /// Everything in `oldFile` outside `output`.
    private func assertTheRestIsRead(
        _ p: Preferences, _ what: String, outputEnabled: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(p.scene, .chase, what, file: file, line: line)
        XCTAssertEqual(p.master, 0.6, what, file: file, line: line)
        XCTAssertEqual(p.energy, 0.7, what, file: file, line: line)
        XCTAssertTrue(p.startStopSync, what, file: file, line: line)
        XCTAssertEqual(p.beatSource, .rekordbox, what, file: file, line: line)
        // A removed driver became another one: the lights are off until the user turns them on.
        XCTAssertEqual(p.outputEnabled, outputEnabled, what, file: file, line: line)
        XCTAssertTrue(p.blackout, what, file: file, line: line)
        XCTAssertEqual(p.audioDeviceUID, "BuiltInSpeakerDevice", what, file: file, line: line)
        XCTAssertEqual(p.audioOffsetMs, -35, what, file: file, line: line)
        XCTAssertTrue(p.autoScenes, what, file: file, line: line)
        XCTAssertEqual(p.autoScenePads, AutoScenePads(quiet: .sunset, medium: .chase, loud: .aurora), what, file: file, line: line)
        XCTAssertFalse(p.stillInSilence, what, file: file, line: line)
        XCTAssertFalse(p.streamDeckEnabled, what, file: file, line: line)
        XCTAssertEqual(p.streamDeckBrightness, 40, what, file: file, line: line)
    }

    private func written(_ output: OutputSettings) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(output)) as? [String: Any])
    }

    func testTheOutputDriversThatAreLeft() {
        let registry = OutputSettings().registry
        XCTAssertEqual(registry.descriptors.map(\.id), ["opendmx"])
        XCTAssertEqual(registry.descriptors.map(\.name), ["Open DMX cable"])
        XCTAssertNil(registry.descriptor(id: "artnet"))
        XCTAssertNil(registry.descriptor(id: "sacn"))
        XCTAssertNil(registry.descriptor(id: "dmxusbpro"))
        XCTAssertEqual(OutputSettings.removedDriverIDs, ["artnet", "sacn", "dmxusbpro"])
        XCTAssertEqual(OutputSettings.startingDriverID, "opendmx", "a fresh install still starts on the Open DMX cable")
        XCTAssertEqual(OutputSettings().driverID, "opendmx")
    }

    /// The owner's file: the cable stays chosen, with its device, and the settings of the removed
    /// drivers are read past.
    func testAFileWithTheRemovedDriversSettingsKeepsTheCableAndItsDevice() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(oldFile(output: Self.cableOutput).utf8))
        XCTAssertEqual(p.output.driverID, OpenDMXDriver.driverID)
        XCTAssertEqual(p.output.openDMX.devicePath, "/dev/cu.usbserial-B001A2CD")
        XCTAssertNil(p.output.openDMX.universe)
        assertTheRestIsRead(p, "cable", outputEnabled: true)

        let driver = p.output.registry.make(id: p.output.driverID)
        XCTAssertEqual((driver as? OpenDMXDriver)?.configuration.devicePath, "/dev/cu.usbserial-B001A2CD")

        let again = try written(p.output)
        XCTAssertEqual(Set(again.keys), ["driverID", "openDMX"], "the removed drivers' settings are not written back")
        XCTAssertEqual(again["driverID"] as? String, "opendmx")
        XCTAssertEqual((again["openDMX"] as? [String: Any])?["devicePath"] as? String, "/dev/cu.usbserial-B001A2CD")
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)), p)
    }

    /// A saved choice of the removed driver becomes the driver of a fresh install; the cable's own
    /// settings in the same file are kept.
    func testASavedSACNDriverLoadsAsTheStartingDriver() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(oldFile(output: Self.sacnOutput).utf8))
        XCTAssertEqual(p.output.driverID, OutputSettings.startingDriverID)
        XCTAssertEqual(p.output.driverID, Preferences().output.driverID)
        XCTAssertEqual(p.output.openDMX.devicePath, "/dev/cu.usbserial-B001A2CD")
        XCTAssertEqual(p.output.openDMX.universe, 1)
        assertTheRestIsRead(p, "sacn")
        XCTAssertEqual(try written(p.output)["driverID"] as? String, "opendmx", "and is written back as that driver")
        XCTAssertNil(try written(p.output)["sacn"])

        let bare = try JSONDecoder().decode(Preferences.self, from: Data(#"{"master":0.4,"output":{"driverID":"sacn"}}"#.utf8))
        XCTAssertEqual(bare.output, OutputSettings())
        XCTAssertEqual(bare.master, 0.4)
    }

    /// The same for the DMX USB Pro. Its device is not handed to the cable: the cable keeps its own.
    func testASavedDMXUSBProDriverLoadsAsTheStartingDriver() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(oldFile(output: Self.usbProOutput).utf8))
        XCTAssertEqual(p.output.driverID, OutputSettings.startingDriverID)
        XCTAssertEqual(p.output.driverID, Preferences().output.driverID)
        XCTAssertEqual(p.output.openDMX.devicePath, "/dev/cu.usbserial-B001A2CD")
        XCTAssertEqual(p.output.openDMX.universe, 1)
        assertTheRestIsRead(p, "dmxusbpro")
        XCTAssertEqual(Set(try written(p.output).keys), ["driverID", "openDMX"])
        XCTAssertEqual(try written(p.output)["driverID"] as? String, "opendmx", "and is written back as that driver")

        let bare = try JSONDecoder().decode(
            Preferences.self,
            from: Data(#"{"master":0.4,"output":{"driverID":"dmxusbpro","dmxUSBPro":{"devicePath":"/dev/cu.usbserial-X"}}}"#.utf8))
        XCTAssertEqual(bare.output, OutputSettings(), "the widget's device is not taken over: the cable looks for the first one")
        XCTAssertEqual(bare.master, 0.4)
    }

    /// The lights were on for the driver that is gone. They must not come on by themselves on the
    /// cable that takes its place: it may be another device, on a rig that is confirmed.
    func testLightsLeftOnWithARemovedDriverStartSwitchedOff() throws {
        func load(_ json: String) throws -> Preferences { try JSONDecoder().decode(Preferences.self, from: Data(json.utf8)) }
        for output in [Self.artNetOutput, Self.sacnOutput, Self.usbProOutput] {
            let p = try load(oldFile(output: output))
            XCTAssertEqual(p.output.driverID, OutputSettings.startingDriverID)
            XCTAssertFalse(p.outputEnabled, "switched off with \(output.prefix(24))")
            // Saved again it is an Open DMX file like any other, and turning the lights on sticks.
            var on = p
            on.outputEnabled = true
            XCTAssertTrue(try load(String(decoding: JSONEncoder().encode(on), as: UTF8.self)).outputEnabled)
        }
        // The driver that still exists keeps the lights as they were left, on or off.
        XCTAssertTrue(try load(oldFile(output: Self.cableOutput)).outputEnabled)
        XCTAssertFalse(try load(#"{"outputEnabled":true,"output":{"driverID":"artnet"}}"#).outputEnabled)
        XCTAssertTrue(try load(#"{"outputEnabled":true}"#).outputEnabled, "no output named: nothing was replaced")
        XCTAssertFalse(try load(#"{"outputEnabled":false,"output":{"driverID":"sacn"}}"#).outputEnabled)
        // An id nobody knows is kept as written, as before: it is not one of the removed ones.
        XCTAssertTrue(try load(#"{"outputEnabled":true,"output":{"driverID":"someday"}}"#).outputEnabled)
        let withCable = #"{"outputEnabled":true,"output":{"driverID":"dmxusbpro","openDMX":{"devicePath":"/dev/cu.x"}}}"#
        XCTAssertFalse(try load(withCable).outputEnabled)
    }

    /// Whatever is under the removed drivers' keys, the file loads.
    func testTheRemovedDriversSettingsAreIgnoredWhateverTheyHold() throws {
        for odd in ["9", #""multicast""#, "null", "[1, 2]", "{}", #"{"priority":250,"universeOffset":7,"mode":"broadcast"}"#] {
            let file = #"{"master":0.4,"output":{"driverID":"opendmx","sacn":\#(odd),"dmxUSBPro":\#(odd)}}"#
            let read = try JSONDecoder().decode(Preferences.self, from: Data(file.utf8))
            XCTAssertEqual(read.master, 0.4, odd)
            XCTAssertEqual(read.output.driverID, "opendmx", odd)
            XCTAssertEqual(read.output.openDMX, OpenDMXDriver.Configuration(), odd)
        }
    }

    /// Through the store, as the app loads it: no issue is reported and nothing is copied aside.
    func testTheStoreLoadsSuchFilesWithoutAnIssue() throws {
        let files = [
            ("cable", Self.cableOutput), ("artnet", Self.artNetOutput), ("sacn", Self.sacnOutput), ("dmxusbpro", Self.usbProOutput),
        ]
        for (what, output) in files {
            try Data(oldFile(output: output).utf8).write(to: store.preferencesURL)
            var issue: String?
            let p = store.loadPreferences(issue: &issue)
            XCTAssertNil(issue, what)
            XCTAssertEqual(p.output.driverID, OpenDMXDriver.driverID, what)
            XCTAssertEqual(p.output.openDMX.devicePath, "/dev/cu.usbserial-B001A2CD", what)
            assertTheRestIsRead(p, what, outputEnabled: what == "cable")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["preferences.json"], what)
        }
    }

    /// `RaysApp` has no test target, so this reads the source: Setup › DMX output has the cable's
    /// two controls and no choice of driver, the top bar has no pill for a network box, and no file
    /// of the app or the libraries still names a removed driver.
    func testTheAppOffersOnlyTheCable() throws {
        let sources = Self.root.appendingPathComponent("Sources")
        let setup = try String(contentsOf: sources.appendingPathComponent("RaysApp/Setup/OutputDriverSetup.swift"), encoding: .utf8)
        XCTAssertTrue(setup.contains("path: output.openDMX.devicePath, universe: output.openDMX.universe,"))
        XCTAssertFalse(setup.contains("SegmentedChoice"), "one driver: nothing to choose")
        XCTAssertFalse(setup.contains("driverID"))
        let gone = [
            "RaysOutput/SACN.swift", "RaysOutput/DMXUSBPro.swift", "RaysOutput/ArtNet.swift", "RaysOutput/ArtNetController.swift",
            "RaysOutput/NodeRegistry.swift", "RaysOutput/UDPTransport.swift", "RaysOutput/DirectCablePolicy.swift",
            "RaysApp/Setup/NetworkSetup.swift", "RaysApp/Setup/DirectCableNetwork.swift",
        ]
        for file in gone {
            XCTAssertFalse(FileManager.default.fileExists(atPath: sources.appendingPathComponent(file).path), file)
        }
        let window = try String(contentsOf: sources.appendingPathComponent("RaysApp/Live/ContentView.swift"), encoding: .utf8)
        XCTAssertFalse(window.contains("ENTTEC"), "the top bar's pill for a network box is gone")
        XCTAssertFalse(window.contains("Prepare light network"))

        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 60)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let words = [
                "SACN", "E1.31", "E131", "DMXUSBPro", "SerialFrameWriter", "DMXking", "ultraDMX",
                "ArtNet", "ArtPoll", "ArtDmx", "IPv4Address", "NetworkInterface", "DatagramTransport", "DirectCable",
                "with administrator privileges",
            ]
            for gone in words {
                XCTAssertFalse(text.contains(gone), "\(file.lastPathComponent) still says \(gone)")
            }
            // The one place that may: the list of removed driver ids, and the comment above it.
            if file.lastPathComponent != "ConfigStore.swift" {
                for gone in ["sACN", "sacn", "USB Pro", "dmxusbpro", "dmxUSBPro", "Art-Net", "artnet", "manualIP"] {
                    XCTAssertFalse(text.contains(gone), "\(file.lastPathComponent) still says \(gone)")
                }
            }
        }
    }
}
