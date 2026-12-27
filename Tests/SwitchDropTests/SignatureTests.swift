import Security
import XCTest
@testable import SwitchDrop

final class SignatureTests: XCTestCase {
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
        XCTAssertEqual(NCAVerifier.unconfigured.check(input, archive: "test.nca"), .noKey)
        for config in [nil, "header_key = bad", "header_key = " + String(repeating: "1234", count: 16)] {
            let verifier = NCAVerifier(configuration: config)
            guard case .unavailable = verifier.check(input, archive: "test.nca") else {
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
        let invalid = try PackageFile(URL(fileURLWithPath: bad))
        var entry = Entry(file: invalid)
        var inventory = Inventory()
        if let title = invalid.title { inventory.titles.insert(title) }
        entry.check(inventory)
        print("Signature result:", entry.state.rawValue, entry.detail(waiting: false))
        XCTAssertEqual(entry.state, .authenticity)
        XCTAssertEqual(entry.match, true)
        XCTAssertTrue(entry.detail(waiting: false).contains(".cnmt.nca"))
        let queue = Queue()
        queue.entries = [entry]
        XCTAssertTrue(queue.batch.isEmpty)
        XCTAssertTrue(queue.matches.isEmpty)
        let wire = SimulatedSwitch([Packet()])
        await assertTransferFails {
            try await Transfer(wire: wire, files: [invalid], inventory: inventory) { _, _, _ in }.run()
        }
        XCTAssertTrue(wire.output.isEmpty)
    }
}
