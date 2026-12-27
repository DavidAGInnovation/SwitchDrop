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
        let matches = files.compactMap(\.title).filter { inventory.titles.contains($0) }
        print("Inventory", inventory.titles.count, "matches", matches.count, "USB released", inventory.usbReleased)
    }
}
