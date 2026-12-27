import XCTest
@testable import SwitchDrop

private final class SimulatedSwitch: Wire {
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

    func testPaddedTransfer() throws {
        let file = try PackageFile(package())
        XCTAssertEqual(file.size, 153536)
        XCTAssertEqual(file.required.count, 121040)
        let device = SimulatedSwitch([Packet(), Packet(1), Packet(0, 32768, 120768), Packet(0, 0, 272), Packet(), Packet()])
        var events: [Int] = []
        try Transfer(wire: device, files: [file]) { _, n, closed in if closed { events.append(n) } }.run()
        XCTAssertEqual(events, [121040])
        XCTAssertEqual(device.output[1], Data((file.name + "\n").utf8))
        XCTAssertEqual(try Packet(data: device.output[2]).c, 153536)
        XCTAssertEqual(try Packet(data: device.output[3]).c, device.output[4].crc)
        XCTAssertEqual(device.output[4], Data(repeating: 7, count: 120768))
        XCTAssertEqual(device.output[6].count, 272)
        XCTAssertEqual(device.output.count, 9)
        XCTAssertTrue(device.input.isEmpty)
    }

    func testReopenedAndOverlappingRequests() throws {
        let file = try PackageFile(package())
        let device = SimulatedSwitch([Packet(), Packet(1), Packet(0, 0, 33000), Packet(),
                                      Packet(1), Packet(0, 32768, 1000), Packet(0, 32768, 1000), Packet(), Packet()])
        var events: [Int] = []
        try Transfer(wire: device, files: [file]) { _, n, closed in if closed { events.append(n) } }.run()
        XCTAssertEqual(events, [504,1272])
    }

    func testBadCommandsAndDisconnect() throws {
        let file = try PackageFile(package())
        for script in [[Packet(1)], [Packet(), Packet(1, 7)], [Packet(), Packet(1), Packet(0, .max, 1)],
                       [Packet(), Packet(1), Packet(0, 0, .max)], [Packet(), Packet(1)]] {
            let device = SimulatedSwitch(script)
            XCTAssertThrowsError(try Transfer(wire: device, files: [file]) { _, _, _ in }.run())
        }
    }

    func testCancellationBeforeUSB() async throws {
        let file = try PackageFile(package())
        let device = SimulatedSwitch([Packet()])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try Transfer(wire: device, files: [file]) { _, _, _ in }.run()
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

    func testLargeCartridgeSizeAndOffset() throws {
        let url = dir.appendingPathComponent("Cart.xci")
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: (1 << 32) + 32)
        try handle.close()
        let file = try PackageFile(url)
        let device = SimulatedSwitch([Packet(), Packet(1), Packet(1, 0, 32), Packet(), Packet()])
        try Transfer(wire: device, files: [file]) { _, _, _ in }.run()
        let size = try Packet(data: device.output[2])
        XCTAssertEqual(size.b, 1)
        XCTAssertEqual(size.c, 32)
        XCTAssertEqual(device.output[4].count, 32)
    }
}
