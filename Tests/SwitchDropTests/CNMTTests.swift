import CryptoKit
import XCTest
@testable import SwitchDrop

final class CNMTTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let meta = Data("synthetic metadata".utf8)
    let payload = Data(repeating: 3, count: (1 << 20) + 1)
    let title = Title(id: 0x0100000000001013, version: 7)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func id(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(16).map { String(format: "%02X", $0) }.joined()
    }

    func package(_ name: String = "No label.nsp", extra: String? = nil) throws -> PackageFile {
        var entries = [(id(payload) + ".nca", payload), (id(meta) + ".cnmt.nca", meta)]
        if let extra { entries.append((extra, Data([1]))) }
        var header = Data("PFS0".utf8), names = Data(), body = Data()
        func word<T: FixedWidthInteger>(_ x: T) {
            var value = x.littleEndian
            withUnsafeBytes(of: &value) { header.append(contentsOf: $0) }
        }
        word(UInt32(entries.count))
        word(UInt32(entries.reduce(0) { $0 + $1.0.utf8.count + 1 }))
        word(UInt32(0))
        for (entry, bytes) in entries {
            body.append(Data(count: 9))
            word(UInt64(body.count)); word(UInt64(bytes.count))
            word(UInt32(names.count)); word(UInt32(0))
            names.append(contentsOf: entry.utf8); names.append(0)
            body.append(bytes)
        }
        let url = dir.appendingPathComponent(name)
        try (header + names + body).write(to: url)
        return try PackageFile(url)
    }

    var row: String {
        #"{"title_id":"0100000000001013","version":7,"complete":true,"cnmt_content_id":"\#(id(meta))","payload_content_ids":["\#(id(payload))"]}"#
    }

    func inventory(sd: String? = nil, internalRow: String? = "", game: Bool = true) async throws -> Inventory {
        let base = game ? #"{"title_id":"0100000000000000","base_version":1,"has_patch":false,"patch_version":0}"# : ""
        return try await Inventory.collect { path in
            if path == "titles?cursor=0" {
                return Data(#"{"titles":[\#(base)],"complete":true,"next":-1}"#.utf8)
            }
            guard path.hasPrefix("dlcs?"), let item = path.contains("storage=sd") ? (sd ?? row) : internalRow
                else { throw Problem("Unavailable") }
            return Data(#"{"snapshot":"test","available":true,"complete":true,"next":-1,"total":\#(item.isEmpty ? 0 : 1),"dlcs":[\#(item)]}"#.utf8)
        }
    }

    func testContentIdentifiesDLCWithoutFilenameOrTicket() async throws {
        let installed = try await inventory(internalRow: row)
        for name in ["No label.nsp", "Extra [0100000000001013][v7].nsp"] {
            var entry = Entry(file: try package(name))
            XCTAssertEqual(entry.block, .unknown)
            entry.check(installed)
            XCTAssertEqual(entry.cnmtTitle, title)
            XCTAssertEqual(entry.state, .matched)
            XCTAssertTrue(entry.caption.contains("CNMT"))
            XCTAssertEqual(entry.requiredGame, 0x0100000000000000)
            try entry.file.open().close()
            entry.check(nil)
            XCTAssertNil(entry.cnmtTitle)
            XCTAssertNil(entry.match)
            XCTAssertEqual(entry.block, .unknown)
        }
    }

    func testEditionVersionAndFilenameAreStillChecked() async throws {
        let installed = try await inventory(sd: "", internalRow: row)
        let missing = try await inventory(game: false)
        XCTAssertEqual(try package().installBlock(using: missing), .missing)
        for name in ["[0100000000001013][v8].nsp", "[0100000000003013].nsp", "[0100000000000000].nsp"] {
            var entry = Entry(file: try package(name))
            entry.check(installed)
            XCTAssertEqual(entry.state, .conflict)
            XCTAssertNil(entry.match)
        }
    }

    func testUnknownOrAmbiguousRegistrationsStayBlocked() async throws {
        let file = try package("[0100000000001013][v7].nsp")
        let old = #"{"title_id":"0100000000001013","version":7,"complete":true}"#
        for db in try await [inventory(sd: old), inventory(internalRow: nil),
            inventory(sd: row.replacingOccurrences(of: "true", with: "false")),
            inventory(internalRow: row.replacingOccurrences(of: "0100000000001013", with: "0100000000001014")),
            inventory(sd: row.replacingOccurrences(of: id(payload), with: id(Data([1]))))] {
            var entry = Entry(file: file)
            entry.check(db)
            XCTAssertNil(entry.match)
            XCTAssertEqual(entry.block, .unknown)
        }
    }

    func testTransferRechecksRegistrationBeforeUSB() async throws {
        let file = try package()
        let installed = try await inventory()
        let removed = try await inventory(sd: "")
        let wrongEdition = try await inventory(game: false)
        for db in [nil, removed, wrongEdition] {
            let wire = SimulatedSwitch([Packet(), Packet()])
            let transfer = Transfer(wire: wire, files: [file], inventory: db) { _, _, _ in }
            XCTAssertThrowsError(try transfer.run())
            XCTAssertTrue(wire.output.isEmpty)
            XCTAssertEqual(wire.input.count, 2)
        }
        let wire = SimulatedSwitch([Packet(), Packet()])
        try Transfer(wire: wire, files: [file], inventory: installed) { _, _, _ in }.run()
        XCTAssertEqual(wire.output[1], Data("\(file.name)\n".utf8))
    }

    func testRejectsAlteredAndExtraArchives() async throws {
        let installed = try await inventory()
        for index in [0, meta.count + 10] {
            let file = try package()
            var data = try Data(contentsOf: file.url)
            data[data.count - 1 - index] ^= 1
            try data.write(to: file.url)
            try FileManager.default.setAttributes([.modificationDate: try XCTUnwrap(file.modified)], ofItemAtPath: file.url.path)
            XCTAssertThrowsError(try file.open())
            XCTAssertEqual(try PackageFile(file.url).installBlock(using: installed), .unknown)
        }
        for extra in ["unlisted.bin", id(meta) + ".cnmt.nca", id(payload) + ".nca"] {
            XCTAssertEqual(try package(extra: extra).installBlock(using: installed), .unknown)
        }
        let ticket = try package(extra: "01000000000030130000000000000000.cert")
        XCTAssertNil(ticket.content)
        XCTAssertEqual(ticket.installBlock(using: installed), .missing)
    }
}
