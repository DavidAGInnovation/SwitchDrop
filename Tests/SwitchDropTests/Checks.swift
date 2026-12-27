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

    // Optional hardware check. File requests stay entirely in memory. Only
    // an empty file list is sent over USB, after the real paired game check.
    func testLiveSession() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SWITCHDROP_EMPTY_SESSION"] == "1", let path = env["SWITCHDROP_CHECK"] else {
            throw XCTSkip("Opt-in Sphaira USB session")
        }
        let inventory = try await Inventory.fetch()
        let read = try XCTUnwrap(inventory.gameReader)
        let dlc = try PackageFile(URL(fileURLWithPath: path))
        var row = Entry(file: dlc)
        row.check(inventory)
        let base = try XCTUnwrap(row.requiredGame)
        let prior = inventory.confirmingGames(inventory.baseGames.subtracting([base]))
        guard inventory.usbReleased, inventory.baseGames.contains(base),
              dlc.installBlock(using: prior) == .missing, Device.probe() == .sphaira else {
            throw Problem("Use an installed DLC with the matching game and Sphaira’s USB tab open.")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let game = dir.appendingPathComponent(String(format: "[%016llX][v0].xci", base))
        try Data([1]).write(to: game)
        let wire = SimulatedSwitch([Packet(), Packet(1), Packet(0, 0, 1), Packet(),
                                    Packet(1, 1), Packet(0, 0, 16), Packet(), Packet()])
        let batch = Transfer(wire: wire, files: [try PackageFile(game), dlc], inventory: prior,
                             waiting: [dlc.id: base], gameCheck: GameCheck(read: read)) { _, _, _ in }
        let usb = try USB()
        let greeting = try Packet(data: usb.receive(greeting: true))
        guard greeting.a == 0, greeting.b == 0, greeting.c == 0 else { throw Problem("Unexpected greeting") }
        let start = ContinuousClock.now
        // Newline alone has no filenames. No package data goes to this link.
        do { try await batch.run() }
        catch { try? usb.send(Packet(1).encoded); throw error }
        let elapsed = start.duration(to: .now)
        try usb.send(Packet(0, 1).encoded)
        try usb.send(Data([10]))
        let quit = try Packet(data: usb.receive(greeting: true))
        guard quit.a == 0 else { throw Problem("Expected an empty USB session.") }
        try usb.send(Packet().encoded)
        XCTAssertEqual(wire.output[8].count, 16)
        XCTAssertTrue(wire.input.isEmpty)
        XCTAssertLessThan(elapsed, .seconds(2))
        print("Live game verification and simulated DLC open:", elapsed, "USB session closed with zero packages.")
    }
}
