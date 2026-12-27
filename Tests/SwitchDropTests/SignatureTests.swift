import Security
import XCTest
@testable import SwitchDrop

final class SignatureTests: XCTestCase {
    func testOnlyMetadataWithMatchingSizeAndDLCProgramIDDeclaresDLC() {
        var header = Data(count: 1024)
        header[0x205] = 1
        header[0x209] = 0x10
        header.replaceSubrange(0x210..<0x218, with: [0x14, 0x90, 0x4f, 0x13, 0xc0, 0x51, 0x00, 0x01])
        XCTAssertEqual(NCAVerifier.declaredDLCID(header: header, archiveSize: 4096), 0x010051C0134F9014)
        XCTAssertNil(NCAVerifier.declaredDLCID(header: header, archiveSize: 4095))
        XCTAssertNil(NCAVerifier.declaredDLCID(header: Data(), archiveSize: 4096))
        header[0x205] = 4
        XCTAssertNil(NCAVerifier.declaredDLCID(header: header, archiveSize: 4096))
        header[0x205] = 1
        header[0x210] = 0
        header[0x211] = 0x88
        XCTAssertNil(NCAVerifier.declaredDLCID(header: header, archiveSize: 4096))
    }

    func testSignedMessageAndTampering() throws {
        let privateKey = try XCTUnwrap(SecKeyCreateRandomKey([
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048
        ] as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        var bytes = Data(repeating: 3, count: 512)
        let signature = try XCTUnwrap(SecKeyCreateSignature(privateKey, .rsaSignatureMessagePSSSHA256,
                                                          bytes as CFData, nil)) as Data
        func check() -> SignatureCheck {
            NCAVerifier.verify(bytes, signature: signature, key: publicKey, archive: "example.cnmt.nca")
        }
        XCTAssertEqual(check(), .passed)
        bytes[123] ^= 1
        guard case .failed(let reason) = check() else { return XCTFail("Expected failure, got \(check())") }
        XCTAssertTrue(reason.contains("metadata archive header"))
        XCTAssertTrue(reason.contains("example.cnmt.nca"))
    }

    func testUnavailableChecksAreNotMismatches() {
        let input = Data(count: 1024)
        XCTAssertEqual(NCAVerifier.unconfigured.inspect(input, archive: "test.nca", archiveSize: 1024).signature, .noKey)
        for config in [nil, "header_key = bad", "header_key = " + String(repeating: "1234", count: 16)] {
            let verifier = NCAVerifier(configuration: config)
            guard case .unavailable = verifier.inspect(input, archive: "test.nca", archiveSize: 1024).signature else {
                return XCTFail("Missing, malformed or unusable key reported as a signature result.")
            }
        }
    }

    func testHeaderChangeAfterImportAndUnreadableHeader() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".nsz")
        defer { try? FileManager.default.removeItem(at: url) }
        let name = Data("content.ncz\0".utf8)
        var data = Data("PFS0".utf8)
        for word: UInt32 in [1, UInt32(name.count), 0, 0, 0, 1024, 0, 0, 0] {
            withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(name)
        data.append(Data(count: 1024))
        try data.write(to: url)
        let file = try PackageFile(url, verifier: .unconfigured)
        XCTAssertEqual(file.signature, .noKey)
        try file.open().close()
        let unreadable = try PackageFile(url, verifier: NCAVerifier(configuration: "header_key = bad"))
        XCTAssertEqual(Entry(file: unreadable).state, .unchecked)
        XCTAssertNil(unreadable.installBlock(using: nil))
        data[data.count - 1] ^= 1
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: try XCTUnwrap(file.modified)], ofItemAtPath: url.path)
        XCTAssertThrowsError(try file.open())
    }

    @MainActor
    func testLocalPackages() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let good = env["SWITCHDROP_SIGNED"], let bad = env["SWITCHDROP_BAD_SIGNATURE"] else {
            throw XCTSkip("Opt-in local archive check")
        }
        let ok = try PackageFile(URL(fileURLWithPath: good))
        XCTAssertEqual(ok.signature, .passed)
        try ok.open().close()
        let invalid = try PackageFile(URL(fileURLWithPath: bad), catalog: nil)
        let declared = try XCTUnwrap(invalid.declaredDLCID)
        XCTAssertEqual(declared, invalid.title?.id)
        XCTAssertNotNil(invalid.content)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        func renamed(_ name: String) throws -> Entry {
            let copy = temp.appendingPathComponent(name)
            try FileManager.default.copyItem(at: invalid.url, to: copy)
            return Entry(file: try PackageFile(copy, catalog: nil))
        }
        let unlabeled = try renamed("Unlabeled.nsp")
        XCTAssertNil(unlabeled.file.title)
        XCTAssertEqual(unlabeled.file.declaredDLCID, declared)
        XCTAssertEqual(unlabeled.caption, String(format: "NSP  ·  CNMT header  ·  %016llX", declared))
        XCTAssertEqual(unlabeled.state, .unavailable)
        XCTAssertEqual(unlabeled.signatureWarning, .authenticity)
        XCTAssertNil(unlabeled.match)
        print("Offline without filename ID:", unlabeled.caption, unlabeled.state.rawValue,
              try XCTUnwrap(unlabeled.signatureWarning).rawValue)
        let mislabeled = try renamed("Different [0100000000001012][v0].nsp")
        XCTAssertEqual(mislabeled.state, .conflict)
        XCTAssertEqual(mislabeled.file.declaredDLCID, declared)
        XCTAssertEqual(mislabeled.signatureWarning, .authenticity)
        var entry = Entry(file: invalid)
        var inventory = Inventory()
        if let title = invalid.title { inventory.titles.insert(title) }
        inventory = inventory.confirmingGames([0x010051C0134F8000])
        entry.check(inventory)
        XCTAssertEqual(entry.state, .authenticity)
        XCTAssertEqual(entry.state.color, .orange)
        XCTAssertTrue(entry.file.signature.warning)
        XCTAssertNil(entry.block)
        XCTAssertEqual(entry.requiredGame, 0x010051C0134F8000)
        XCTAssertEqual(invalid.installBlock(using: Inventory()), .missing)
        XCTAssertEqual(invalid.installBlock(using: nil), .unavailable)
        XCTAssertTrue(entry.detail(waiting: false).contains(".cnmt.nca"))
        var unlabeledWithGame = unlabeled
        unlabeledWithGame.check(inventory)
        XCTAssertNil(unlabeledWithGame.block)
        XCTAssertEqual(unlabeledWithGame.state, .authenticity)
        XCTAssertNil(unlabeledWithGame.match)
        let kakarotWire = SimulatedSwitch([Packet(), Packet(1, 0), Packet(), Packet()])
        try await Transfer(wire: kakarotWire, files: [invalid], inventory: inventory) { _, _, _ in }.run()
        XCTAssertEqual(kakarotWire.output[1], Data("\(invalid.name)\n".utf8))
        if env["SWITCHDROP_LIVE_BASE"] == "1" {
            let live = try await Inventory.fetch()
            XCTAssertTrue(live.baseGames.contains(0x010051C0134F8000))
            var liveEntry = Entry(file: invalid)
            liveEntry.check(live)
            XCTAssertNil(liveEntry.block)
            XCTAssertEqual(liveEntry.state, .authenticity)
        }
        guard let clearID = env["SWITCHDROP_WARNING_WITH_ID"] else { return }
        let flagged = try PackageFile(URL(fileURLWithPath: clearID))
        guard case .failed = flagged.signature else { return XCTFail("Expected a failed header signature") }
        var flaggedInventory = Inventory().confirmingGames([0x010078D000F88000])
        if let title = flagged.title { flaggedInventory.titles.insert(title) }
        var flaggedEntry = Entry(file: flagged)
        flaggedEntry.check(flaggedInventory)
        XCTAssertNil(flaggedEntry.block)
        XCTAssertEqual(flaggedEntry.state, .authenticity)
        XCTAssertEqual(flaggedEntry.state.color, .orange)
        XCTAssertTrue(flaggedEntry.detail(waiting: false).contains(".cnmt.nca"))
        let queue = Queue()
        queue.entries = [entry, flaggedEntry]
        XCTAssertEqual(Set(queue.batch.map(\.url)), Set([invalid.url, flagged.url]))
        XCTAssertEqual(queue.matches, [invalid.id, flagged.id])
        XCTAssertEqual(queue.signatureWarnings, 2)
        XCTAssertEqual(queue.plannedSignatureWarnings, 2)
        let wire = SimulatedSwitch([Packet(), Packet(1, 0), Packet(), Packet()])
        try await Transfer(wire: wire, files: [flagged], inventory: flaggedInventory) { _, _, _ in }.run()
        XCTAssertEqual(wire.output[1], Data("\(flagged.name)\n".utf8))
    }
}
