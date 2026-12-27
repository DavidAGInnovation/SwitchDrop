import XCTest
@testable import SwitchDrop

final class Checks: XCTestCase {
    func testReadOnly() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SWITCHDROP_CHECK"] else { throw XCTSkip("Opt-in local check") }
        let (files, errors) = PackageFile.expand([URL(fileURLWithPath: path)])
        print("USB interface", Device.probe(), "packages", files.count, "errors", errors.count,
              "padded", files.filter { $0.required.count < $0.size }.count,
              "identified", files.compactMap(\.title).count)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertFalse(files.isEmpty)
        for file in files { try file.open().close() }
        let inventory = try await Inventory.fetch()
        let rows = files.map { file in
            var entry = Entry(file: file)
            entry.check(inventory)
            return entry
        }
        let matches = rows.filter { $0.match == true }
        let identified = rows.compactMap(\.cnmtTitle)
        print("Inventory", inventory.titles.count, "matches", matches.count, "CNMT", identified.count,
              "USB released", inventory.usbReleased)
        if let expected = env["SWITCHDROP_EXPECT_CNMT"] {
            XCTAssertEqual(identified.map { String(format: "%016llX", $0.id) }, [expected])
            XCTAssertEqual(rows.map(\.state), [.matched])
        }
    }
}
