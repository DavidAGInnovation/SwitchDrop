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
        return try PackageFile(url, verifier: .unconfigured)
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
            XCTAssertTrue(entry.caption.contains("CNMT · Switch"))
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
            await assertTransferFails { try await transfer.run() }
            XCTAssertTrue(wire.output.isEmpty)
            XCTAssertEqual(wire.input.count, 2)
        }
        let wire = SimulatedSwitch([Packet(), Packet()])
        try await Transfer(wire: wire, files: [file], inventory: installed) { _, _, _ in }.run()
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
            XCTAssertEqual(try PackageFile(file.url, verifier: .unconfigured).installBlock(using: installed), .unknown)
        }
        for extra in ["unlisted.bin", id(meta) + ".cnmt.nca", id(payload) + ".nca"] {
            XCTAssertEqual(try package(extra: extra).installBlock(using: installed), .unknown)
        }
        let ticket = try package(extra: "01000000000030130000000000000000.cert")
        XCTAssertNil(ticket.content)
        XCTAssertEqual(ticket.installBlock(using: installed), .missing)
    }
}

extension CNMTTests {
    private func catalog(payloadID: String? = nil, parent: String = "0100000000000000",
                         duplicate: Bool = false) throws -> DLCCatalog {
        let line = "\(id(meta))\t0100000000001013\t7\t\(parent)\t\(payloadID ?? id(payload))\n"
        let data = Data((duplicate ? line + line : line).utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return try DLCCatalog(data: data, expectedDigest: digest)
    }

    func testPinnedCatalogAndInvalidInputs() throws {
        let index = try XCTUnwrap(DLCCatalog.bundled)
        XCTAssertEqual(index.count, 11323)
        let record = try XCTUnwrap(index["58b46b2d9b35ede73c21772f4d3ca2cf"])
        XCTAssertEqual(record.title, Title(id: 0x0100001017217002, version: 0))
        XCTAssertEqual(record.payloads, ["aff79c5914d8c746f432f7b98c7376fb"])
        XCTAssertThrowsError(try DLCCatalog(data: Data([1]), expectedDigest: DLCCatalog.digest))
        XCTAssertThrowsError(try catalog(parent: "0100000000002000"))
        XCTAssertThrowsError(try catalog(duplicate: true))
        XCTAssertThrowsError(try catalog(payloadID: id(meta)))
    }

    func testCatalogIdentifiesFirstInstallWithoutClaimingPresence() async throws {
        let file = try PackageFile(package().url, catalog: catalog(), verifier: .unconfigured)
        var item = Entry(file: file)
        XCTAssertEqual(item.cnmtTitle, title)
        XCTAssertEqual(item.state, .unavailable)
        XCTAssertNil(item.match)
        let fresh = try await inventory(sd: "")
        item.check(fresh)
        XCTAssertEqual(item.match, false)
        XCTAssertEqual(item.state, .ready)
        XCTAssertTrue(item.caption.contains("CNMT · TitleDB"))
        let wire = SimulatedSwitch([Packet(), Packet()])
        try await Transfer(wire: wire, files: [file], inventory: fresh) { _, _, _ in }.run()
        XCTAssertEqual(wire.output[1], Data("No label.nsp\n".utf8))
        item.check(try await inventory())
        XCTAssertEqual(item.state, .matched)
        item.check(nil)
        XCTAssertEqual(item.state, .unavailable)
        XCTAssertEqual(item.cnmtTitle, title)
    }

    func testCatalogNeverOverridesConflictsOrMismatchedPayloads() async throws {
        let db = try await inventory(sd: "")
        let other = try await inventory(sd: row.replacingOccurrences(of: "0100000000001013", with: "0100000000003013"))
        let differentMeta = try await inventory(sd: row.replacingOccurrences(of: id(meta), with: id(Data([1]))))
        let file = try PackageFile(package().url, catalog: catalog(), verifier: .unconfigured)
        XCTAssertEqual(file.installBlock(using: other), .inconsistent)
        XCTAssertEqual(file.installBlock(using: differentMeta), .inconsistent)
        for name in ["[0100000000003013][v7].nsp", "[0100000000001013][v0].nsp"] {
            let conflict = try PackageFile(package(name).url, catalog: catalog(), verifier: .unconfigured)
            XCTAssertEqual(conflict.installBlock(using: db), .conflict)
        }
        let wrong = try PackageFile(file.url, catalog: catalog(payloadID: id(Data([2]))), verifier: .unconfigured)
        XCTAssertEqual(wrong.installBlock(using: db), .invalidContent)
        var bytes = try Data(contentsOf: file.url)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file.url)
        let corrupt = try PackageFile(file.url, catalog: catalog(), verifier: .unconfigured)
        XCTAssertEqual(corrupt.installBlock(using: db), .invalidContent)
        for (blocked, inventory) in [(file, other), (wrong, db), (corrupt, db)] {
            let wire = SimulatedSwitch([Packet()])
            await assertTransferFails { try await Transfer(wire: wire, files: [blocked], inventory: inventory) { _, _, _ in }.run() }
            XCTAssertTrue(wire.output.isEmpty)
        }
    }

    @MainActor
    func testSinglePlanIncludesOnlyMatchingDeferredDLC() async throws {
        let queue = Queue()
        let dlc = try PackageFile(package().url, catalog: catalog(), verifier: .unconfigured)
        let missing = try await inventory(sd: "", game: false)
        let installed = try await inventory(sd: "")
        func image(_ name: String) throws -> PackageFile {
            let url = dir.appendingPathComponent(name + ".xci")
            try Data([1]).write(to: url)
            return try PackageFile(url, verifier: .unconfigured)
        }
        let patch = try image("[0100000000000800][v1]")
        let game = try image("[0100000000000000][v0]")
        let other = try image("[0100000000002000][v0]")
        queue.entries = [Entry(file: dlc), Entry(file: patch), Entry(file: other)]
        queue.entries[0].check(missing)
        XCTAssertTrue(queue.waitingIDs.isEmpty)
        XCTAssertEqual(queue.blocked, 1)
        queue.entries[2] = Entry(file: game)
        XCTAssertEqual(queue.waitingIDs, [dlc.id])
        XCTAssertEqual(queue.blocked, 0)
        XCTAssertEqual(queue.batch.map(\.id), [game.id, patch.id, dlc.id])
        let approval = queue.plan
        XCTAssertEqual(approval.waiting, [dlc.id: 0x0100000000000000])
        queue.entries[0].check(installed)
        XCTAssertEqual(queue.batch.map(\.id), [game.id, patch.id, dlc.id])
        XCTAssertNotEqual(queue.plan, approval)
        queue.entries[1].submitted = true
        queue.entries[2].submitted = true
        queue.entries[0].check(missing)
        XCTAssertEqual(queue.waitingIDs, [dlc.id])
        queue.entries[1].finished = true
        queue.entries[2].finished = true
        XCTAssertTrue(queue.waitingIDs.isEmpty)
        XCTAssertTrue(queue.batch.isEmpty)
        XCTAssertEqual(queue.entries[0].state, .missingGame)
        queue.entries[0].check(installed)
        XCTAssertEqual(queue.batch.map(\.id), [dlc.id])
    }
}

extension CNMTTests {
    @MainActor
    func testCatalogScopeFollowsOnlyTheQueue() async throws {
        let queue = Queue()
        let empty = await queue.verify()
        XCTAssertNil(empty)
        XCTAssertTrue(ContentReport.queuedGames(queue.entries).isEmpty)
        let patch = try package("Update [0100000000002800][v8].nsp", extra: "01000000000028000000000000000001.tik")
        var entry = Entry(file: patch)
        entry.check(try await inventory())
        queue.entries = [entry]
        XCTAssertEqual(ContentReport.queuedGames(queue.entries), [0x0100000000002000])
        queue.remove([entry.id])
        XCTAssertTrue(ContentReport.queuedGames(queue.entries).isEmpty)
    }

    func testOlderRevisionBlockedOnlyForSameInstalledID() async throws {
        var inventory = try await inventory()
        let old = try package("Earlier [0100000000001013][v6].nsp", extra: "01000000000010130000000000000001.tik")
        var entry = Entry(file: old)
        entry.check(inventory)
        XCTAssertEqual(entry.state, .older)
        XCTAssertEqual(old.installBlock(using: inventory), .older)
        let patch = try package("Update [0100000000000800][v8].nsp", extra: "01000000000008000000000000000001.tik")
        inventory.titles.insert(Title(id: 0x0100000000002800, version: 9))
        XCTAssertNil(patch.installBlock(using: inventory))
        inventory.titles.insert(Title(id: 0x0100000000000800, version: 9))
        XCTAssertEqual(patch.installBlock(using: inventory), .older)
    }
}
