import CryptoKit
import XCTest
@testable import SwitchDrop

final class CatalogUpdateTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    var cache: URL { dir.appendingPathComponent("catalog") }
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    let meta = String(repeating: "1", count: 32)
    let payload = String(repeating: "2", count: 32)
    let id = "0100000000001001"
    let base = "0100000000000000"
    let revision = String(repeating: "a", count: 40)
    let tree = String(repeating: "b", count: 40)
    var cnmts: Data {
        Data("""
        {"\(id)":{"7":{"titleId":"\(id)","version":"7","titleType":130,"metaEntries":[],
        "otherApplicationId":"\(base)","contentEntries":[{"type":2,"ncaId":"\(payload)"}]}}}
        """.utf8)
    }
    var ncas: Data {
        Data("""
        {"\(meta)":{"contentType":1,"size":128,"titleId":"\(id)"},
         "\(payload)":{"contentType":5,"size":1024,"titleId":"\(id)"}}
        """.utf8)
    }
    var expected: Data { Data("\(meta)\t\(id)\t7\t\(base)\t\(payload)\n".utf8) }
    var source: CatalogSource {
        CatalogSource(revision: revision, published: CatalogSource.bundled.published.addingTimeInterval(1),
                      cnmts: TitleDB.blobID(cnmts), ncas: TitleDB.blobID(ncas))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    func mock(changed: Bool = false, corrupt: Bool = false, older: Bool = false) -> TitleDB {
        let stamp = ISO8601DateFormatter().string(from: source.published.addingTimeInterval(older ? -60 : 0))
        return TitleDB { [self] url, limit in
            XCTAssertEqual(url.scheme, "https")
            switch url.lastPathComponent {
            case "commits":
                XCTAssertEqual(url.host, "api.github.com")
                return Data("""
                [{"sha":"\(revision)","commit":{"committer":{"date":"\(stamp)"},"tree":{"sha":"\(tree)"}}}]
                """.utf8)
            case tree:
                return Data("""
                {"sha":"\(tree)","truncated":false,"tree":[
                {"path":"LICENSE","type":"blob","size":1069,"sha":"94adbef386321cb78c2d526c19b17678491aa350"},
                {"path":"cnmts.json","type":"blob","size":\(cnmts.count),"sha":"\(source.cnmts)"},
                {"path":"ncas.json","type":"blob","size":\(ncas.count),"sha":"\(source.ncas)"}]}
                """.utf8)
            default:
                XCTAssertTrue(changed, "Unexpected metadata download")
                XCTAssertEqual(url.host, "raw.githubusercontent.com")
                XCTAssertTrue(url.path.hasPrefix("/blawar/titledb/\(revision)/"))
                let body = url.lastPathComponent == "cnmts.json" ? cnmts : ncas
                XCTAssertEqual(limit, body.count)
                return corrupt ? Data(repeating: 0, count: body.count) : body
            }
        }
    }

    func testUnchangedFilesSkipDownload() async throws {
        let prior = CatalogSource(revision: CatalogSource.bundled.revision, published: CatalogSource.bundled.published,
                                  cnmts: source.cnmts, ncas: source.ncas)
        let result = try await mock().latest(after: prior, now: source.published)
        XCTAssertNil(result)
    }

    @MainActor func testUpdatePersistsAndFailureKeepsLastGoodCopy() async throws {
        let updater = CatalogUpdater(cache: cache, defaults: defaults, baseline: nil, client: mock(changed: true))
        XCTAssertTrue(updater.due(at: Date()))
        await updater.check()
        XCTAssertNil(updater.error)
        XCTAssertEqual(updater.catalog?.count, 1)
        XCTAssertEqual(updater.source, source)
        let date = try XCTUnwrap(updater.lastChecked)
        XCTAssertFalse(updater.due(at: date.addingTimeInterval(86399)))
        XCTAssertTrue(updater.due(at: date.addingTimeInterval(86400)))
        updater.automatic = false
        let saved = try Data(contentsOf: cache)
        let offline = CatalogUpdater(cache: cache, defaults: defaults, baseline: nil,
                                     client: TitleDB(fetch: { _, _ in throw URLError(.notConnectedToInternet) }))
        XCTAssertFalse(offline.automatic)
        XCTAssertFalse(offline.due(at: date.addingTimeInterval(90000)))
        await offline.check()
        XCTAssertNotNil(offline.error)
        XCTAssertEqual(offline.lastChecked, date)
        XCTAssertEqual(offline.catalog?[meta]?.title.id, UInt64(id, radix: 16))
        XCTAssertEqual(try Data(contentsOf: cache), saved)
        try Data(saved.dropLast()).write(to: cache)
        let fallback = CatalogUpdater(cache: cache, defaults: defaults)
        XCTAssertEqual(fallback.source, .bundled)
        XCTAssertEqual(fallback.catalog?.count, DLCCatalog.bundled?.count)
        XCTAssertNil(fallback.lastChecked)
    }

    @MainActor func testRejectsOlderOrDamagedInputs() async {
        for client in [mock(older: true), mock(changed: true, corrupt: true)] {
            let updater = CatalogUpdater(cache: cache, defaults: defaults, baseline: nil, client: client)
            await updater.check()
            XCTAssertNotNil(updater.error)
            XCTAssertNil(updater.source)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        }
    }

    func testRulesRejectRemapsAndAmbiguousRecords() throws {
        XCTAssertEqual(try TitleDB.compile(cnmts: cnmts, ncas: ncas), expected)
        let other = String(repeating: "3", count: 32)
        let ambiguous = Data((String(decoding: ncas.dropLast(), as: UTF8.self) +
            ",\"\(other)\":{\"contentType\":1,\"size\":10,\"titleId\":\"\(id)\"}}").utf8)
        XCTAssertTrue(try TitleDB.compile(cnmts: cnmts, ncas: ambiguous).isEmpty)
        let snapshot = try CatalogSnapshot(source: source, data: expected)
        let modified = String(decoding: expected, as: UTF8.self).replacingOccurrences(of: meta, with: other)
        let remap = try CatalogSnapshot(source: source, data: Data(modified.utf8))
        XCTAssertFalse(snapshot.catalog.accepts(remap.catalog))
    }

    @MainActor func testAutomaticCheckKeepsOpenQueueOnItsOriginalCatalog() async throws {
        let updater = CatalogUpdater(cache: cache, defaults: defaults, baseline: nil, client: mock(changed: true))
        let queue = Queue(updater: updater)
        XCTAssertNil(queue.catalogForImport())
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let game = dir.appendingPathComponent("demo.xci")
        try Data([42]).write(to: game)
        queue.entries = [Entry(file: try PackageFile(game))]
        let monitor = Task { await updater.monitor() }
        defer { monitor.cancel() }
        for _ in 0..<100 where updater.lastChecked == nil && updater.error == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(updater.source, source)
        XCTAssertNil(queue.catalogForImport())
        queue.remove([queue.entries[0].id])
        XCTAssertEqual(queue.catalogForImport()?[meta]?.title.version, 7)
        XCTAssertEqual(queue.queueSource, source)
    }

    @MainActor func testDisabledAutomaticChecksAndStorageFailure() async throws {
        let updater = CatalogUpdater(cache: cache, defaults: defaults, baseline: nil, client: mock(changed: true))
        updater.automatic = false
        await updater.monitor()
        XCTAssertNil(updater.lastChecked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        // An unwritable destination must never activate the candidate in memory.
        try Data([1]).write(to: dir)
        await updater.check()
        XCTAssertNotNil(updater.error)
        XCTAssertNil(updater.catalog)
        XCTAssertNil(updater.lastChecked)
    }

    func testFullCatalogParity() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SWITCHDROP_TITLEDB"] else { throw XCTSkip("Opt-in pinned TitleDB inputs") }
        let folder = URL(fileURLWithPath: path)
        let ncas = try Data(contentsOf: folder.appendingPathComponent("ncas.json"))
        let cnmts = try Data(contentsOf: folder.appendingPathComponent("cnmts.json"))
        XCTAssertEqual(TitleDB.blobID(cnmts), CatalogSource.bundled.cnmts)
        XCTAssertEqual(TitleDB.blobID(ncas), CatalogSource.bundled.ncas)
        let rows = try TitleDB.compile(cnmts: cnmts, ncas: ncas)
        let index = try DLCCatalog(data: rows, expectedDigest: DLCCatalog.digest)
        XCTAssertEqual(index.count, DLCCatalog.bundled?.count)
    }

    func testLiveDownload() async throws {
        guard ProcessInfo.processInfo.environment["SWITCHDROP_LIVE_TITLEDB"] == "1" else { throw XCTSkip("Opt-in GitHub download") }
        let snapshot = try await TitleDB(fetch: CatalogDownload.fetch).latest(after: nil, now: Date())
        let candidate = try XCTUnwrap(snapshot)
        print("Downloaded TitleDB", candidate.source.revision, candidate.catalog.count)
        XCTAssertTrue(try XCTUnwrap(DLCCatalog.bundled).accepts(candidate.catalog))
        try candidate.save(to: cache)
        XCTAssertEqual(CatalogSnapshot.cached(at: cache)?.source, candidate.source)
    }
}
