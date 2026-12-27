import XCTest
@testable import SwitchDrop

final class InventoryTests: XCTestCase {
    let dlc = Title(id: 0x01006A800016F009, version: 131072)
    let game = Title(id: 0x0100000011D90000, version: 0)
    let row = #"{"title_id":"01006A800016F009","version":131072,"complete":true}"#
    let gameRow = #"{"title_id":"0100000011D90000","base_version":0,"has_patch":true,"patch_version":393216}"#

    func page(_ rows: String, total: Int = 1, next: Int = -1, digest: String = "a") -> String {
        """
        {"complete":true,"available":true,"next":\(next),"total":\(total),"snapshot":"\(digest)","dlcs":[\(rows)]}
        """
    }

    func collect(_ replies: [String: String]) async throws -> Inventory {
        try await Inventory.collect { path in
            guard let reply = replies[path] else { throw Problem("Unavailable") }
            return Data(reply.utf8)
        }
    }

    func testExclusionsCountTowardGameCursorWithoutAddingGames() async throws {
        let rows = (1...15).map { index in
            gameRow.replacingOccurrences(of: "0100000011D90000", with: String(format: "%016llX", game.id + UInt64(index * 0x2000)))
        }.joined(separator: ",")
        let excluded = #"{"title_id":"0100EF00134F4000","reason":"dlc_only"}"#
        let result = try await collect([
            "titles?cursor=0": #"{"complete":true,"next":16,"titles":[\#(rows)],"excluded":[\#(excluded)]}"#,
            "titles?cursor=16": #"{"complete":true,"next":-1,"titles":[\#(gameRow)],"excluded":[]}"#,
            "dlcs?storage=sd&cursor=0": page(row),
            "dlcs?storage=internal&cursor=0": page("", total: 0)
        ])
        XCTAssertTrue(result.incomplete.isEmpty)
        XCTAssertEqual(result.match(game), true)
        XCTAssertEqual(result.match(Title(id: 0x0100EF00134F4000, version: 0)), false)
        XCTAssertEqual(result.match(dlc), true)
    }

    func testSparseGameListDoesNotSuppressDLC() async throws {
        let result = try await collect([
            "settings/usb": #"{"enabled":false,"sphaira_active":true}"#,
            "titles?cursor=0": #"{"complete":false,"next":16,"titles":[]}"#,
            "titles?cursor=16": #"{"complete":true,"next":-1,"titles":[\#(gameRow)]}"#,
            "dlcs?storage=sd&cursor=0": page(row),
            "dlcs?storage=internal&cursor=0": page("", total: 0)
        ])
        XCTAssertEqual(result.incomplete, [.games])
        XCTAssertTrue(result.usbReleased)
        XCTAssertEqual(result.match(game), true)
        XCTAssertEqual(result.match(Title(id: game.id + 0x800, version: 393216)), true)
        XCTAssertNil(result.match(Title(id: game.id, version: 99)))
        XCTAssertEqual(result.match(dlc), true)
        XCTAssertEqual(result.match(Title(id: dlc.id, version: 99)), false)
    }

    func testChangedSDListingDoesNotDiscardOtherSources() async throws {
        let second = row.replacingOccurrences(of: "F009", with: "F010")
        let result = try await collect([
            "titles?cursor=0": #"{"complete":true,"next":-1,"titles":[\#(gameRow)]}"#,
            "dlcs?storage=sd&cursor=0": page(row, total: 2, next: 1),
            "dlcs?storage=sd&cursor=1": page(second, total: 2, digest: "b"),
            "dlcs?storage=internal&cursor=0": page(second)
        ])
        XCTAssertEqual(result.incomplete, [.sd])
        XCTAssertNil(result.match(dlc))
        XCTAssertEqual(result.match(game), true)
        XCTAssertEqual(result.match(Title(id: 0x01006A800016F010, version: 131072)), true)
    }

    func testLossOfNetworkPreservesFinishedStorage() async throws {
        let inventory = try await Inventory.collect { path in
            if path == "dlcs?storage=sd&cursor=0" { return Data(self.page(self.row).utf8) }
            if path.contains("internal") { throw URLError(.networkConnectionLost) }
            throw Problem("Unavailable")
        }
        XCTAssertEqual(inventory.incomplete, [.games, .internalDLC])
        XCTAssertEqual(inventory.match(dlc), true)
        XCTAssertNil(inventory.match(Title(id: dlc.id, version: 99)))
    }

    func testMissingTitleEndpointAndIncompleteRecords() async throws {
        let inventory = try await collect([
            "dlcs?storage=sd&cursor=0": page(row.replacingOccurrences(of: "true", with: "false")),
            "dlcs?storage=internal&cursor=0": page("", total: 0)
        ])
        XCTAssertEqual(inventory.incomplete, [.games])
        XCTAssertNil(inventory.match(game))
        XCTAssertEqual(inventory.match(dlc), false)
    }

    func testShortReadUsesIndependentInventory() async throws {
        let inventory = try await collect([
            "titles?cursor=0": #"{"complete":false,"next":-1,"titles":[]}"#,
            "dlcs?storage=sd&cursor=0": page(row)
        ])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Example [01006A800016F009][v131072].xci")
        try Data(count: 50000).write(to: url)
        var item = Entry(file: try PackageFile(url))
        item.submitted = true
        item.finished = true
        item.opened = true
        item.closed = true
        item.covered = 2800
        item.check(inventory)
        XCTAssertEqual(item.state, .verified)
        item.before = true
        XCTAssertEqual(item.state, .existing)
        item.check(nil)
        XCTAssertEqual(item.state, .previouslySeen)
        item.before = nil
        XCTAssertEqual(item.state, .partial)
    }
}
