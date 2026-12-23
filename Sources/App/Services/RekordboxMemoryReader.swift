import Darwin
import Foundation
import SidechainTempo

/// Reads rekordbox's memory. Read-only: it never writes to rekordbox and never suspends it.
///
/// What it reads, and where, is `RekordboxOffsets` (the master deck, and each deck's tempo,
/// playback position, track text and analysis path). How: the process is found by the path of its
/// executable, opened with `task_for_pid`, and every value is copied out with
/// `mach_vm_read_overwrite`. Those are the only calls made on rekordbox's task, and the task port is
/// given back in `detach()`.
///
/// macOS allows `task_for_pid` only when rekordbox was re-signed with `get-task-allow` (the user
/// runs `Scripts/resign-rekordbox.sh` once) and Sidechain is signed with the debugger entitlement (the
/// app made by `Scripts/build-app.sh`). In any other build `attach()` answers `.notReadable`.
/// The memory locations are for one version of rekordbox on one processor (`RekordboxOffsets.known`);
/// any other answers `.unknownVersion` and is not opened at all.
///
/// Used on the main actor only (the listener's poll); not `Sendable`. One `read()` takes about
/// 12 microseconds and allocates nothing but the reading's list of decks: texts are copied into a
/// buffer the reader keeps, and turned into strings again only when their bytes changed.
final class RekordboxMemoryReader {
    enum Failure: Equatable {
        /// No rekordbox process.
        case notRunning
        /// A rekordbox whose memory locations are not known; the value is its version, empty when
        /// that could not be read either.
        case unknownVersion(String)
        /// macOS refused to open rekordbox, or where it is loaded could not be found.
        case notReadable
    }

    /// The version string of the rekordbox that is attached ("7.2.18.0311").
    private(set) var version: String?

    /// How rekordbox's executable ends, wherever the app is installed.
    private static let executableSuffix = Array("/rekordbox.app/Contents/MacOS/rekordbox".utf8)
    /// The longest track text and analysis path that are read, in bytes.
    private static let textLength = 200
    private static let pathLength = 500
    /// Mapped memory begins and ends at multiples of this (the smallest page of any Mac).
    private static let mappingGranule: UInt64 = 4096

    /// A text as it was last read, with what was made of it: nothing is decoded again while the
    /// bytes in rekordbox stay the same.
    private struct Text {
        var raw: [UInt8] = []
        var first = ""
        var second = ""
    }

    private var pid: pid_t = 0
    private var task = mach_port_t(MACH_PORT_NULL)
    /// The address rekordbox's executable is loaded at: every chain starts there.
    private var base: UInt64 = 0
    private var offsets: RekordboxOffsets?
    /// Title and artist of each deck, and its analysis path.
    private var trackTexts: [Text] = []
    private var analysisPaths: [Text] = []
    /// Where texts are copied to; as long as the longest one.
    private let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 512, alignment: 8)
    /// The version of the process last looked at, so the app's Info.plist is read once per process
    /// and not at every attempt to attach.
    private var versionOf: (pid: pid_t, version: String)?
    /// The process macOS refused to open. Nothing about that changes while it runs (rekordbox is
    /// re-signed while it is closed, and Sidechain's own signature is what it was started with), so it is
    /// not asked again until `askAgain()`: every refused request is a line in the system log.
    private var refused: pid_t?

    deinit {
        detach()
        scratch.deallocate()
    }

    /// Finds rekordbox, checks its version and opens it. Call again after a failure or after `detach()`.
    /// A rekordbox that macOS refused to open stays `.notReadable` without being asked again, until
    /// it is another process (it was closed and opened) or `askAgain()` is called.
    func attach() -> Failure? {
        detach()
        guard let found = Self.findRekordbox() else {
            versionOf = nil
            refused = nil
            return .notRunning
        }
        if let refused, refused != found.pid { self.refused = nil }
        let version: String
        if let known = versionOf, known.pid == found.pid {
            version = known.version
        } else {
            version = Self.version(ofExecutable: found.path)
            versionOf = (found.pid, version)
        }
        // A rekordbox under Rosetta cannot be followed: its list of loaded images starts with
        // Rosetta's own, not with rekordbox. (rekordbox 7 refuses to start that way in any case.)
        guard RekordboxOffsets.knows(version: version), !found.translated else { return .unknownVersion(version) }
        guard refused != found.pid else { return .notReadable }
        var port = mach_port_t(MACH_PORT_NULL)
        guard task_for_pid(mach_task_self_, found.pid, &port) == KERN_SUCCESS, port != mach_port_t(MACH_PORT_NULL) else {
            refused = found.pid
            return .notReadable
        }
        task = port
        guard let base = loadAddress() else {
            detach()
            return .notReadable
        }
        // Which half of rekordbox runs decides the offsets, not how Sidechain was built: read it from
        // the header rekordbox is loaded with.
        guard let header = bytes(16, at: base), let architecture = RekordboxOffsets.architecture(ofMachHeader: header),
            let offsets = RekordboxOffsets.find(version: version, architecture: architecture)
        else {
            detach()
            return .unknownVersion(version)
        }
        self.base = base
        self.pid = found.pid
        self.offsets = offsets
        self.version = version
        trackTexts = Array(repeating: Text(), count: offsets.deckCount)
        analysisPaths = Array(repeating: Text(), count: offsets.deckCount)
        return nil
    }

    /// One reading of the decks; nil when rekordbox went away (the caller detaches and tries to
    /// attach again later) and while nothing is attached.
    ///
    /// A deck whose tempo or position cannot be read is an empty deck in the reading, and a track
    /// text or analysis path that cannot be read is an empty string: an empty deck has null
    /// pointers in those places. When the master deck is the one that cannot be read, or its index
    /// cannot be read or names no deck, the reading is nil only if the process is gone.
    func read() -> RekordboxReading? {
        guard let offsets, task != mach_port_t(MACH_PORT_NULL) else { return nil }
        let master = resolve(offsets.masterDeck).flatMap { value(at: $0, 0 as UInt8) }.map { Int($0) }
        let count = offsets.deckCount
        var masterRead = false
        var decks: [RekordboxDeck] = []
        decks.reserveCapacity(count)
        for deck in 0..<count {
            guard let tempo = resolve(offsets.tempo[deck]).flatMap({ value(at: $0, 0 as Float32) }),
                let position = resolve(offsets.position[deck]).flatMap({ value(at: $0, 0 as Int64) })
            else {
                decks.append(RekordboxDeck(bpm: 0, positionSamples: 0, title: "", artist: "", analysisPath: ""))
                continue
            }
            if deck == master { masterRead = true }
            let text = trackText(deck: deck, chain: offsets.trackText[deck])
            decks.append(
                RekordboxDeck(
                    bpm: Double(tempo), positionSamples: position, title: text.title, artist: text.artist,
                    analysisPath: analysisPath(deck: deck, chain: offsets.analysisPath[deck])))
        }
        if !masterRead, processIsGone { return nil }
        return RekordboxReading(masterDeck: master ?? -1, decks: decks)
    }

    /// Lets the next `attach()` ask macOS again for a rekordbox it refused to open.
    func askAgain() { refused = nil }

    /// Gives the task port back and forgets the process.
    func detach() {
        if task != mach_port_t(MACH_PORT_NULL) { mach_port_deallocate(mach_task_self_, task) }
        task = mach_port_t(MACH_PORT_NULL)
        pid = 0
        base = 0
        offsets = nil
        version = nil
        trackTexts = []
        analysisPaths = []
    }

    // MARK: Finding rekordbox

    /// The process whose executable path ends like rekordbox's.
    /// `translated`: it runs under Rosetta (`P_TRANSLATED`).
    private static func findRekordbox() -> (pid: pid_t, path: String, translated: Bool)? {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&name, 4, nil, &size, nil, 0) == 0 else { return nil }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Room for processes that start between the two calls.
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 16)
        size = processes.count * stride
        guard sysctl(&name, 4, &processes, &size, nil, 0) == 0 else { return nil }
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for process in processes.prefix(size / stride) {
            let pid = process.kp_proc.p_pid
            guard pid > 0 else { continue }
            let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
            guard length >= executableSuffix.count, length <= path.count else { continue }
            if path[(length - executableSuffix.count)..<length].elementsEqual(executableSuffix) {
                let translated = process.kp_proc.p_flag & P_TRANSLATED != 0
                return (pid, String(decoding: path[..<length], as: UTF8.self), translated)
            }
        }
        return nil
    }

    /// `CFBundleShortVersionString` of the app the executable is in
    /// (`…/rekordbox.app/Contents/Info.plist`, two folders above it); empty when it cannot be read.
    private static func version(ofExecutable path: String) -> String {
        let contents = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()
        let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist"))
        return info?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// Where the executable is loaded: the task's list of loaded images (`TASK_DYLD_INFO`) holds,
    /// 8 bytes in, the address of the list's entries, and the first entry starts with the load
    /// address of the first image, the executable.
    private func loadAddress() -> UInt64? {
        var info = task_dyld_info()
        var count = mach_msg_type_number_t(MemoryLayout<task_dyld_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task, task_flavor_t(TASK_DYLD_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, let images = value(at: info.all_image_info_addr &+ 8, 0 as UInt64), images != 0 else { return nil }
        guard let address = value(at: images, 0 as UInt64), address != 0 else { return nil }
        return address
    }

    /// The process is no more (not merely unreadable).
    private var processIsGone: Bool { pid <= 0 || (kill(pid, 0) != 0 && errno == ESRCH) }

    // MARK: Reading

    /// Copies `count` bytes at `address` of rekordbox to `destination`; false when any of them cannot be read.
    private func copy(_ count: Int, at address: UInt64, to destination: UnsafeMutableRawPointer) -> Bool {
        var copied: mach_vm_size_t = 0
        let result = mach_vm_read_overwrite(
            task, mach_vm_address_t(address), mach_vm_size_t(count), mach_vm_address_t(UInt(bitPattern: destination)), &copied)
        return result == KERN_SUCCESS && copied == mach_vm_size_t(count)
    }

    /// The value of a plain type (an integer, a float) at `address`. `zero` only says the type.
    /// `count` bytes copied out of rekordbox; nil when they cannot all be read.
    private func bytes(_ count: Int, at address: UInt64) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: count)
        let read = out.withUnsafeMutableBytes { buffer in
            buffer.baseAddress.map { copy(count, at: address, to: $0) } ?? false
        }
        return read ? out : nil
    }

    private func value<T>(at address: UInt64, _ zero: T) -> T? {
        var out = zero
        let read = withUnsafeMutableBytes(of: &out) { bytes in
            bytes.baseAddress.map { copy(bytes.count, at: address, to: $0) } ?? false
        }
        return read ? out : nil
    }

    /// Follows a chain (see `RekordboxOffsets`): from the load address, every offset but the last is
    /// added and the pointer there is read; the last is added. nil for a null pointer or one that
    /// cannot be read.
    private func resolve(_ chain: [UInt64]) -> UInt64? {
        guard let last = chain.last else { return nil }
        var address = base
        for offset in chain.dropLast() {
            guard let next = value(at: address &+ offset, 0 as UInt64), next != 0 else { return nil }
            address = next
        }
        return address &+ last
    }

    /// Copies zero-terminated text into `scratch`, at most `limit` bytes of it.
    ///
    /// A read that crosses into memory that is not there fails as a whole. Memory can only end at
    /// a multiple of `mappingGranule`, and a text is shorter than that, so a failed read is tried
    /// once more up to the next such address: that is all of the text there is to read.
    /// - Returns: how many bytes come before the zero (or were read without meeting one), and
    ///   whether the zero was met; nil when nothing could be read.
    private func text(at address: UInt64, limit: Int) -> (length: Int, complete: Bool)? {
        guard let destination = scratch.baseAddress else { return nil }
        var count = min(limit, scratch.count)
        if !copy(count, at: address, to: destination) {
            let toBoundary = Int(Self.mappingGranule - address % Self.mappingGranule)
            guard toBoundary < count, copy(toBoundary, at: address, to: destination) else { return nil }
            count = toBoundary
        }
        let length = UnsafeRawBufferPointer(rebasing: scratch[..<count]).firstIndex(of: 0) ?? count
        return (length, length < count)
    }

    /// The first `length` bytes of `scratch` are the bytes kept in `text`.
    private func scratchHolds(_ text: Text, length: Int) -> Bool {
        guard text.raw.count == length else { return false }
        guard length > 0, let read = scratch.baseAddress else { return true }
        return text.raw.withUnsafeBytes { kept in kept.baseAddress.map { memcmp($0, read, length) == 0 } ?? false }
    }

    /// A deck's title and artist. A chain that cannot be followed (an empty deck has null pointers
    /// there) and text that cannot be read give two empty strings.
    private func trackText(deck: Int, chain: [UInt64]) -> (title: String, artist: String) {
        guard let address = resolve(chain), let read = text(at: address, limit: Self.textLength) else { return ("", "") }
        if !scratchHolds(trackTexts[deck], length: read.length) {
            let bytes = UnsafeRawBufferPointer(rebasing: scratch[..<read.length])
            let parsed = RekordboxOffsets.titleAndArtist(fromTrackText: String(decoding: bytes, as: UTF8.self))
            trackTexts[deck] = Text(raw: Array(bytes), first: parsed.title, second: parsed.artist)
        }
        return (trackTexts[deck].first, trackTexts[deck].second)
    }

    /// The path of a deck's `ANLZ0000.DAT`; empty when the chain cannot be followed, when the text
    /// cannot be read, and when its end was not reached (a path cut short names another folder).
    private func analysisPath(deck: Int, chain: [UInt64]) -> String {
        guard let address = resolve(chain), let read = text(at: address, limit: Self.pathLength), read.complete else { return "" }
        if !scratchHolds(analysisPaths[deck], length: read.length) {
            let bytes = UnsafeRawBufferPointer(rebasing: scratch[..<read.length])
            analysisPaths[deck] = Text(raw: Array(bytes), first: String(decoding: bytes, as: UTF8.self))
        }
        return analysisPaths[deck].first
    }
}
