import XCTest
@testable import SwitchDrop

func assertTransferFails(file: StaticString = #filePath, line: UInt = #line,
                         _ action: () async throws -> Void) async {
    do {
        try await action()
        XCTFail("Expected transfer rejection", file: file, line: line)
    } catch {}
}

final class SimulatedSwitch: Wire {
    var input: [Data]
    var output: [Data] = []
    init(_ commands: [Packet]) { input = commands.map(\.encoded) }
    func receive(greeting: Bool) throws -> Data {
        guard !input.isEmpty else { throw Problem("Unexpected end of session.") }
        return input.removeFirst()
    }
    func send(_ bytes: Data) throws { output.append(bytes) }
}

final class TransferTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func package(_ name: String = "Sample [0100000011D90800][v393216].nsp", offset: UInt64 = 32496) throws -> URL {
        // A 272-byte PFS0 header, then 32,496 bytes of alignment and a 120,768-byte payload.
        var data = Data("PFS0".utf8)
        func word<T: FixedWidthInteger>(_ x: T) {
            var value = x.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        word(UInt32(1)); word(UInt32(232)); word(UInt32(0))
        word(offset); word(UInt64(120768)); word(UInt64(0))
        data.append(Data("payload.bin".utf8))
        data.append(Data(repeating: 0, count: 32768 - data.count))
        data.append(Data(repeating: 7, count: 120768))
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testPackageDirectoryConflict() throws {
        let url = try package()
        var bytes = try Data(contentsOf: url)
        let entry = Data("0100ef00134f50120000000000000000.tik\0".utf8)
        bytes.replaceSubrange(40..<(40 + entry.count), with: entry)
        try bytes.write(to: url)
        let file = try PackageFile(url)
        XCTAssertEqual(file.conflictingID, 0x0100ef00134f5012)
        var item = Entry(file: file)
        var inventory = Inventory()
        inventory.titles.insert(try XCTUnwrap(file.title))
        inventory.titles.insert(Title(id: 0x0100ef00134f5012, version: 393216))
        item.check(inventory)
        XCTAssertTrue(item.alternateMatch)
        XCTAssertNil(item.match)
        XCTAssertEqual(item.state, .conflict)
        item.submitted = true
        item.finished = true
        XCTAssertEqual(item.state, .conflict)
    }

    private func dlcFile(_ name: String, _ ids: [String]) throws -> PackageFile {
        var data = Data("PFS0".utf8)
        func word<T: FixedWidthInteger>(_ x: T) {
            var value = x.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        let names = ids.map { Data(($0 + "0000000000000000.tik\0").utf8) }
        word(UInt32(names.count)); word(UInt32(names.reduce(0) { $0 + $1.count })); word(UInt32(0))
        var offset: UInt32 = 0
        for (i, entry) in names.enumerated() {
            word(UInt64(i)); word(UInt64(1)); word(offset); word(UInt32(0))
            offset += UInt32(entry.count)
        }
        for entry in names { data.append(entry) }
        data.append(Data(count: names.count))
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return try PackageFile(url)
    }

    private func games(_ ids: [String], complete: Bool = true) async throws -> Inventory {
        let rows = ids.map { #"{"title_id":"\#($0)","base_version":7,"has_patch":false,"patch_version":0}"# }
        return try await Inventory.collect { path in
            guard path == "titles?cursor=0" else { throw Problem("Unavailable") }
            return Data(#"{"complete":\#(complete),"next":-1,"titles":[\#(rows.joined(separator: ","))]}"#.utf8)
        }
    }

    func testWrongEditionCannotReachUSB() async throws {
        let inventory = try await games(["010051C0134F8000"])
        for suffix in ["12", "14"] {
            let other = "0100EF00134F50" + suffix
            let wrongLabel = try dlcFile("DLC [010051C0134F90\(suffix)][v0].nsp", [other])
            let exactLabel = try dlcFile("DLC [\(other)][v0].nsp", [other])
            let renamed = try dlcFile("Renamed-\(suffix).nsz", [other.lowercased()])
            XCTAssertEqual(wrongLabel.installBlock(using: inventory), .conflict)
            for file in [exactLabel, renamed] {
                XCTAssertEqual(file.requiredGame, 0x0100EF00134F4000)
                XCTAssertEqual(file.installBlock(using: inventory), .missing)
            }
            for file in [wrongLabel, exactLabel, renamed] {
                let wire = SimulatedSwitch([Packet(), Packet()])
                await assertTransferFails { try await Transfer(wire: wire, files: [file], inventory: inventory) { _, _, _ in }.run() }
                XCTAssertTrue(wire.output.isEmpty)
                XCTAssertEqual(wire.input.count, 2)
            }
        }
    }

    func testUnknownDLCAndUnavailableInventory() async throws {
        let valid = try dlcFile("Extra.nsp", ["010051C0134F9012"])
        let incomplete = try await games([], complete: false)
        XCTAssertEqual(valid.installBlock(using: nil), .unavailable)
        XCTAssertEqual(valid.installBlock(using: incomplete), .unavailable)
        let inventory = try await games(["010051C0134F8000"])
        XCTAssertNil(valid.installBlock(using: inventory))
        let noID = try PackageFile(package("Extra [010051C0134F9012].nsp"))
        XCTAssertEqual(noID.installBlock(using: inventory), .unknown)
        let bundle = try dlcFile("Bundle.nsp", ["010051C0134F9012", "0100EF00134F5014"])
        XCTAssertEqual(bundle.installBlock(using: inventory), .ambiguous)
        var noGame = try await games([])
        noGame.titles.insert(Title(id: 0x010051C0134F9012, version: 0))
        XCTAssertEqual(valid.installBlock(using: noGame), .missing)
        XCTAssertNil(PackageFile.dlcBase(0x010051C0134F8000))
        XCTAssertNil(PackageFile.dlcBase(0x010051C0134F8800))
    }

    @MainActor
    func testMixedQueueSendsOnlyEligibleFiles() async throws {
        let queue = Queue()
        queue.device = .sphaira
        let inventory = try await games(["010051C0134F8000"])
        let valid = try dlcFile("Good [010051C0134F9012][v0].nsp", ["010051C0134F9012"])
        let wrong = try dlcFile("Other edition.nsp", ["0100EF00134F5012"])
        let update = try PackageFile(package())
        queue.entries = [Entry(file: wrong)]
        queue.entries[0].check(inventory)
        XCTAssertFalse(queue.canStart)
        queue.entries.append(contentsOf: [Entry(file: valid), Entry(file: update)])
        for i in queue.entries.indices { queue.entries[i].check(inventory) }
        XCTAssertEqual(queue.blocked, 1)
        XCTAssertTrue(queue.canStart)
        let wire = SimulatedSwitch([Packet(), Packet()])
        let batch = queue.eligible.map(\.file)
        try await Transfer(wire: wire, files: batch, inventory: inventory) { _, _, _ in }.run()
        XCTAssertEqual(wire.output[1], Data("\(valid.name)\n\(update.name)\n".utf8))
        let changed = try await games([])
        await assertTransferFails { try await Transfer(wire: wire, files: batch, inventory: changed) { _, _, _ in }.run() }
        queue.entries[1].check(nil)
        XCTAssertEqual(queue.eligible.map(\.id), [update.id])
    }

    func testDirectoryRecheckedOnOpen() throws {
        let file = try dlcFile("Replaced.nsp", ["010051C0134F9012"])
        let date = try XCTUnwrap(file.modified)
        _ = try dlcFile(file.name, ["0100EF00134F5012"])
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.url.path)
        XCTAssertThrowsError(try file.open())
    }

    func testWireFormat() throws {
        XCTAssertEqual(Data("123456789".utf8).crc, 0xe3069283)
        var packet = Packet(1, 2, 3).encoded
        XCTAssertEqual(packet.count, 24)
        XCTAssertEqual(Array(packet.prefix(8)), [0x30,0x48,0x50,0x53,1,0,0,0])
        XCTAssertEqual(try Packet(data: packet).c, 3)
        packet[8] ^= 1
        XCTAssertThrowsError(try Packet(data: packet))
        XCTAssertThrowsError(try Packet(data: Data()))
    }

    func testPaddedTransfer() async throws {
        let file = try PackageFile(package())
        XCTAssertEqual(file.size, 153536)
        XCTAssertEqual(file.required.count, 121040)
        let device = SimulatedSwitch([Packet(), Packet(1), Packet(0, 32768, 120768), Packet(0, 0, 272), Packet(), Packet()])
        var events: [Int] = []
        try await Transfer(wire: device, files: [file]) { _, n, closed in if closed { events.append(n) } }.run()
        XCTAssertEqual(events, [121040])
        XCTAssertEqual(device.output[1], Data((file.name + "\n").utf8))
        XCTAssertEqual(try Packet(data: device.output[2]).c, 153536)
        XCTAssertEqual(try Packet(data: device.output[3]).c, device.output[4].crc)
        XCTAssertEqual(device.output[4], Data(repeating: 7, count: 120768))
        XCTAssertEqual(device.output[6].count, 272)
        XCTAssertEqual(device.output.count, 9)
        XCTAssertTrue(device.input.isEmpty)
    }

    func testReopenedAndOverlappingRequests() async throws {
        let file = try PackageFile(package())
        let device = SimulatedSwitch([Packet(), Packet(1), Packet(0, 0, 33000), Packet(),
                                      Packet(1), Packet(0, 32768, 1000), Packet(0, 32768, 1000), Packet(), Packet()])
        var events: [Int] = []
        try await Transfer(wire: device, files: [file]) { _, n, closed in if closed { events.append(n) } }.run()
        XCTAssertEqual(events, [504,1272])
    }

    func testBadCommandsAndDisconnect() async throws {
        let file = try PackageFile(package())
        for script in [[Packet(1)], [Packet(), Packet(1, 7)], [Packet(), Packet(1), Packet(0, .max, 1)],
                       [Packet(), Packet(1), Packet(0, 0, .max)], [Packet(), Packet(1)]] {
            let device = SimulatedSwitch(script)
            await assertTransferFails { try await Transfer(wire: device, files: [file]) { _, _, _ in }.run() }
        }
    }

    func testCancellationBeforeUSB() async throws {
        let file = try PackageFile(package())
        let device = SimulatedSwitch([Packet()])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await Transfer(wire: device, files: [file]) { _, _, _ in }.run()
        }
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        XCTAssertTrue(device.output.isEmpty)
    }

    func testInvalidTableChangedFileAndDuplicateImport() throws {
        XCTAssertThrowsError(try PackageFile(package("invalid.nsp", offset: .max)))
        let url = try package()
        let (items, issues) = PackageFile.expand([url, dir])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(issues.count, 1)
        try Data("PFS0".utf8).write(to: url)
        XCTAssertThrowsError(try items[0].open())
        XCTAssertThrowsError(try PackageFile(url))
    }

    func testRegionTagBetweenIDAndVersionVerifiesInstalledPackage() throws {
        let id: UInt64 = 0x0100ABF008968000
        let file = try PackageFile(package("Sample Game [0100ABF008968000][US][v0](Base).nsp"))
        var row = Entry(file: file)
        row.submitted = true
        row.finished = true
        row.opened = true
        row.closed = true
        row.covered = file.required.count
        XCTAssertEqual(row.state, .sent)
        XCTAssertEqual(row.displayName, "Sample Game")
        XCTAssertTrue(row.caption.hasSuffix("v0"))

        var inventory = Inventory()
        inventory.titles.insert(Title(id: id, version: 1))
        row.check(inventory)
        XCTAssertEqual(row.state, .missing)
        inventory.titles.insert(Title(id: id, version: 0))
        row.check(inventory)
        XCTAssertEqual(row.state, .verified)
    }

    func testFilenameRequiresUnambiguousIDAndVersion() {
        let id = "[0100abf008968000]"
        XCTAssertEqual(Title(filename: "\(id) [USA] [V42].nsp"), Title(id: 0x0100ABF008968000, version: 42))
        for tags in ["\(id)[US]", "\(id)[US][v4294967296]", "\(id)[US][v1][v2]",
                     "[0100000000000000]\(id)[US][v0]", "\(id) other title [v0]"] {
            XCTAssertNil(Title(filename: tags + ".nsp"), tags)
        }
    }

    func testIdentityAndOutcomes() throws {
        let file = try PackageFile(package())
        XCTAssertEqual(file.title, Title(id: 0x0100000011D90800, version: 393216))
        XCTAssertNil(Title(filename: "[0100000011D90800].nsp"))
        XCTAssertNil(Title(filename: file.name + file.name))
        var row = Entry(file: file)
        XCTAssertEqual(row.state, .ready)
        row.submitted = true
        row.finished = true
        XCTAssertEqual(row.state, .untouched)
        row.opened = true
        row.closed = true
        row.covered = 2800
        XCTAssertEqual(row.state, .partial)
        row.match = true
        row.before = true
        XCTAssertEqual(row.state, .existing)
        row.before = false
        XCTAssertEqual(row.state, .verified)
        row.match = nil
        row.covered = file.required.count
        XCTAssertEqual(row.state, .sent)
        row.match = false
        XCTAssertEqual(row.state, .missing)
    }

    func testReadingManyChunksKeepsLiveAllocationsBounded() async throws {
        // Unlike SimulatedSwitch, discard sent buffers just as the real USB
        // receiver does. Measure while the transfer is still on the same task.
        final class Sink: Wire {
            var commands: ArraySlice<Packet>
            var samples: [Int] = []
            let size = 4 << 20

            init() {
                let chunk = UInt32(size)
                let reads = (0..<32).map { Packet(0, UInt32($0) * chunk, chunk) }
                commands = ([Packet(), Packet(1)] + reads + [Packet(), Packet()])[...]
            }

            func receive(greeting: Bool) throws -> Data {
                try XCTUnwrap(commands.popFirst()).encoded
            }

            func send(_ bytes: Data) {
                guard bytes.count == size else { return }
                var stats = malloc_statistics_t()
                malloc_zone_statistics(nil, &stats)
                samples.append(stats.size_in_use)
            }
        }

        let sink = Sink()
        let url = dir.appendingPathComponent("Stream.xci")
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(32 * sink.size))
        try handle.close()
        let file = try PackageFile(url)
        try await Transfer(wire: sink, files: [file]) { _, _, _ in }.run()
        XCTAssertEqual(sink.samples.count, 32)
        let growth = try XCTUnwrap(sink.samples.max()) - XCTUnwrap(sink.samples.first)
        print("Peak live allocation growth in bytes:", growth)
        XCTAssertLessThan(growth, 4 * sink.size)
    }

    func testLargeCartridgeSizeAndOffset() async throws {
        let url = dir.appendingPathComponent("Cart.xci")
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: (1 << 32) + 32)
        try handle.close()
        let file = try PackageFile(url)
        let device = SimulatedSwitch([Packet(), Packet(1), Packet(1, 0, 32), Packet(), Packet()])
        try await Transfer(wire: device, files: [file]) { _, _, _ in }.run()
        let size = try Packet(data: device.output[2])
        XCTAssertEqual(size.b, 1)
        XCTAssertEqual(size.c, 32)
        XCTAssertEqual(device.output[4].count, 32)
    }
}
