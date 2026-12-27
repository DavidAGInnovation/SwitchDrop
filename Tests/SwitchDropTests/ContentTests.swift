import XCTest
@testable import SwitchDrop

final class ContentTests: XCTestCase {
    func testLiveSources() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SWITCHDROP_LIVE_CONTENT"] == "1")
        let inventory = try await Inventory.fetch()
        let games = inventory.baseGames
        let installed = Set(inventory.titles.compactMap { PackageFile.dlcBase($0.id) == nil ? nil : $0.id })
        print("Switch Control: \(games.count) games, \(installed.count) DLC, \(inventory.names.count) names")
        XCTAssertTrue(inventory.incomplete.isEmpty)
        XCTAssertFalse(games.isEmpty)
        var snapshot = ContentSnapshot()
        for source in VersionSource.allCases {
            do {
                let versions = try await source.read(games: games)
                snapshot.accept(source, versions)
                print("\(source.rawValue): \(versions.count) versions")
            } catch { XCTFail("\(source.rawValue): \(error)") }
        }
        let store = try await Storefront()
        var ids = Set<UInt64>()
        for game in games.sorted() {
            do {
                let listing = try await store.listing(game)
                snapshot.listings[game] = listing
                ids.formUnion(listing.dlc.keys)
            } catch { XCTFail("Store listing: \(error)") }
        }
        var entries = [Entry]()
        if let file = ProcessInfo.processInfo.environment["SWITCHDROP_LOCAL_DLC"] {
            var entry = Entry(file: try PackageFile(URL(fileURLWithPath: file)))
            entry.check(inventory)
            entries.append(entry)
        }
        let report = ContentReport(snapshot: snapshot, inventory: inventory, entries: entries, catalog: .bundled)
        for dlc in [false, true] {
            let rows = report.rows.filter { $0.isDLC == dlc }
            print(dlc ? "DLC" : "Games", Dictionary(grouping: rows, by: { $0.status.rawValue }).mapValues(\.count))
        }
        if !entries.isEmpty { XCTAssertTrue(report.rows.contains(where: \.localMatch)) }
        print("Nintendo: \(ids.count) mapped DLC, \(ids.subtracting(installed).count) absent, \(installed.subtracting(ids).count) unlisted")
    }
}

extension ContentTests {
    func testVersionLists() throws {
        let json = #"{"0100000000000000":{"0":null},"0100000000000800":{"19":"2025-01-01","2":null},"0100000000001801":{"0":null},"0100000000001001":{}}"#
        let expected: Versions = [0x0100000000000000: 19, 0x0100000000001801: 0]
        XCTAssertEqual(try VersionSource.histories(Data(json.utf8)), expected)
        let pipe = "0100000000000800|19\r\n0100000000000800|5\n0100000000001801|0\n0100000000000000|28\n"
        XCTAssertEqual(try VersionSource.pipe(Data(pipe.utf8), header: false), expected)
        XCTAssertEqual(try VersionSource.pipe(Data(("id|version\n" + pipe).utf8), header: true), expected)
        XCTAssertThrowsError(try VersionSource.pipe(Data(pipe.utf8), header: true))
        XCTAssertThrowsError(try VersionSource.pipe(Data((pipe + "0100000000000800|4294967296").utf8), header: false))
        XCTAssertThrowsError(try VersionSource.histories(Data("{}".utf8)))
    }

    func testReleaseMustMatchExactGameAndPatch() throws {
        let game: UInt64 = 0x0100000000000000
        let card = #"<div id="release-23"><a class="release-name" title="Game_Update_v3">api.nlib.cc/nx/0100000000000000/</a>"#
        XCTAssertEqual(try VersionSource.releases(card, games: [game]).first?.0, "23")
        XCTAssertTrue(try VersionSource.releases(card, games: [game + 0x2000]).isEmpty)
        let nfo = "<pre>Title ID : 0100000000000800\nUpdate Notes: 1.0.2 (v65536)</pre>"
        XCTAssertEqual(VersionSource.patch(nfo, game: game), 65536)
        XCTAssertNil(VersionSource.patch(nfo, game: game + 0x2000))
        XCTAssertNil(VersionSource.patch(nfo.replacingOccurrences(of: "0800", with: "0000"), game: game))
    }

    func testStoreRedirectScope() throws {
        let link = "https://www.nintendo.com/pos-redirect/70010000000000?c=US"
        XCTAssertEqual(try Storefront.resolve(link), "70010000000000")
        XCTAssertThrowsError(try Storefront.resolve(link.replacingOccurrences(of: "US", with: "CA")))
        XCTAssertThrowsError(try Storefront.resolve(link.replacingOccurrences(of: "www.", with: "other.")))
    }

    func testOfflineAndPartialRefresh() throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        var snapshot = ContentSnapshot()
        snapshot.accept(.nx, [1: 2, 3: 4])
        snapshot.accept(.nx, [1: 9])
        snapshot.accept(.ghost, nil)
        snapshot.accept(.scene, [3: 7])
        snapshot.accept(.scene, [:])
        try snapshot.save(cache)
        let loaded = ContentSnapshot.load(cache)
        XCTAssertEqual(loaded.feeds[.nx]?.versions, [1: 2, 3: 4])
        XCTAssertEqual(loaded.feeds[.scene]?.versions[3], 7)
        XCTAssertEqual(loaded.failures, ["nx-versions", "Ghost Land"])
        var bytes = try Data(contentsOf: cache)
        bytes[33] ^= 1
        try bytes.write(to: cache)
        XCTAssertTrue(ContentSnapshot.load(cache).feeds.isEmpty)
        let now = Date()
        XCTAssertTrue(ContentSnapshot.due(nil))
        XCTAssertTrue(ContentSnapshot.due(now.addingTimeInterval(-86400), now: now))
        XCTAssertFalse(ContentSnapshot.due(now.addingTimeInterval(-86399), now: now))
        XCTAssertTrue(ContentSnapshot.due(now.addingTimeInterval(60), now: now))
    }

    func testIdentityIndexDoesNotImplyMissingDLC() throws {
        let catalog = try XCTUnwrap(DLCCatalog.bundled)
        let game = try XCTUnwrap(catalog.titles.first?.id.gameID)
        let inventory = Inventory().confirmingGames([game])
        let report = ContentReport(snapshot: ContentSnapshot(), inventory: inventory, entries: [], catalog: catalog)
        XCTAssertEqual(report.rows.map(\.id), [game])
    }

    func testReportPreservesUncertaintyAndSelectsHighestRevision() async throws {
        let game: UInt64 = 0x0100000000000000
        let dlc = game + 0x1000
        var snapshot = ContentSnapshot()
        snapshot.listings[game] = Storefront.Listing(name: "Example", dlc: [dlc+1:"A", dlc+2:"B", dlc+3:"C"], checked: Date())
        snapshot.accept(.nx, [game: 5, dlc+1: 0])
        snapshot.accept(.ghost, [game: 2])
        let inventory = try await Inventory.collect { path in
            if path.hasPrefix("titles") {
                return Data(#"{"titles":[{"title_id":"0100000000000000","name":" ","base_version":1,"has_patch":true,"patch_version":3}],"next":-1,"complete":true}"#.utf8)
            }
            return Data(#"{"dlcs":[{"title_id":"0100000000001001","version":1,"complete":true},{"title_id":"0100000000001002","version":2,"complete":false}],"next":-1,"available":true,"snapshot":"a","total":2,"complete":true}"#.utf8)
        }
        let report = ContentReport(snapshot: snapshot, inventory: inventory, entries: [], catalog: nil)
        let rows = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.id, $0) })
        XCTAssertEqual(rows[game]?.name, "Example")
        XCTAssertEqual(rows[game]?.installed, 3)
        XCTAssertEqual(rows[game]?.known, 5)
        XCTAssertEqual(rows[game]?.sources, ["nx-versions"])
        XCTAssertEqual(rows[game]?.status, .update)
        XCTAssertEqual(rows[dlc+1]?.status, .ahead)
        XCTAssertEqual(rows[dlc+2]?.status, .unknown)
        XCTAssertEqual(rows[dlc+3]?.status, .missing)
        let offline = ContentReport(snapshot: snapshot, inventory: nil, entries: [], catalog: nil)
        XCTAssertEqual(offline.rows.count, 4)
        XCTAssertTrue(offline.rows.allSatisfy { $0.installed == nil && $0.status == .unknown })
    }
}

extension ContentTests {
    func testLiveCatalogRefresh() async throws {
        guard let value = ProcessInfo.processInfo.environment["SWITCHDROP_STORE_GAME"],
              let game = UInt64(value, radix: 16), game.contentID == game.gameID else {
            throw XCTSkip("Opt-in public storefront check")
        }
        let snapshot = await ContentSnapshot().refreshed(games: [game], store: true, force: true)
        XCTAssertEqual(snapshot.failures, [])
        XCTAssertEqual(snapshot.feeds.count, VersionSource.allCases.count)
        XCTAssertNotNil(snapshot.listings[game])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try snapshot.save(url)
        let offline = ContentSnapshot.load(url)
        XCTAssertEqual(offline.feeds[.nx]?.versions, snapshot.feeds[.nx]?.versions)
        XCTAssertEqual(offline.listings[game]?.dlc, snapshot.listings[game]?.dlc)
    }
}
