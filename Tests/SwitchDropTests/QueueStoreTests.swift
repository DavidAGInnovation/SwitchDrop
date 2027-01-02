import XCTest
@testable import SwitchDrop

final class QueueStoreTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: QueueStore { QueueStore(url: dir.appendingPathComponent("queue.plist")) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func image(_ name: String) throws -> Entry {
        let url = dir.appendingPathComponent("\(name).xci")
        try Data([1, 2, 3]).write(to: url)
        return Entry(file: try PackageFile(url))
    }

    @MainActor private func reopen() async -> Queue {
        let queue = Queue(store: store, readInventory: { nil })
        await queue.restore()
        return queue
    }

    @MainActor
    func testAbruptQuitKeepsOrderAndOnlyRetriesUnfinishedFiles() async throws {
        let old = Queue(store: store)
        old.entries = try ["Done", "Interrupted", "Unopened", "In queue"].map(image)
        old.device = .sphaira
        old.requestConfirmation()
        old.sending = true
        for i in 0...2 { old.entries[i].submitted = true }
        old.entries[0].opened = true
        old.entries[0].covered = 3
        old.entries[0].closed = true
        old.entries[1].opened = true
        old.entries[1].covered = 2
        old.checkpoint()

        let queue = await reopen()
        XCTAssertEqual(queue.entries.map(\.file.url), old.entries.map(\.file.url))
        XCTAssertEqual(queue.entries.map(\.state), [.sent, .stopped, .untouched, .ready])
        XCTAssertFalse(queue.busy || queue.confirm || queue.sending)
        XCTAssertNil(queue.current)
        queue.device = .sphaira
        await queue.start()
        XCTAssertFalse(queue.sending)
        await queue.retry()
        XCTAssertEqual(queue.batch.map(\.name), ["Interrupted.xci", "Unopened.xci", "In queue.xci"])
        XCTAssertEqual(queue.entries[1].covered, 0)
        XCTAssertFalse(queue.confirm)
        let again = await reopen()
        XCTAssertEqual(again.entries.map(\.state), [.sent, .ready, .ready, .ready])
    }

    @MainActor
    func testOfflineDriveSurvivesReopeningAndRemovingOtherRows() async throws {
        var row = try image("Offline")
        row.opened = true
        row.submitted = true
        row.finished = true
        let other = try image("Other")
        try store.save([row, other])
        let offline = dir.appendingPathComponent("detached")
        try FileManager.default.moveItem(at: row.file.url, to: offline)

        let queue = await reopen()
        XCTAssertEqual(queue.entries.map(\.state), [.source, .ready])
        XCTAssertThrowsError(try queue.entries[0].file.open())
        XCTAssertFalse(queue.hasUnfinishedTransfers)
        queue.remove([queue.entries[1].id])
        let again = await reopen()
        XCTAssertTrue(again.hasUnavailableFiles)
        XCTAssertTrue(again.plan.ids.isEmpty)
        try FileManager.default.moveItem(at: offline, to: row.file.url)
        await again.checkFiles()
        XCTAssertEqual(again.entries.map(\.state), [.stopped])
        XCTAssertTrue(again.hasUnfinishedTransfers)
        await again.retry()
        XCTAssertEqual(again.batch.map(\.url), [row.file.url])
        again.remove(Set(again.entries.map(\.id)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
        let cleared = await reopen()
        XCTAssertTrue(cleared.entries.isEmpty)
    }

    @MainActor
    func testChangedFileCannotBeSent() async throws {
        let row = try image("Original")
        try store.save([row])
        try Data([0, 0]).write(to: row.file.url)
        let queue = await reopen()
        XCTAssertEqual(queue.entries.map(\.block), [.source])
        XCTAssertTrue(queue.plan.ids.isEmpty)
        await queue.checkFiles()
        XCTAssertTrue(queue.hasUnavailableFiles)
    }

    @MainActor
    func testConfirmedResultSurvivesOfflineWithoutClaimingLiveVerification() async throws {
        let queue = Queue(store: store)
        var row = try image("[0100000000000000][v0]")
        row.submitted = true
        row.opened = true
        row.match = true
        queue.entries = [row]
        queue.finishBatch(queue.plan)
        let restored = await reopen()
        XCTAssertEqual(restored.entries.map(\.state), [.previouslySeen])
        XCTAssertFalse(restored.hasUnfinishedTransfers)
        XCTAssertFalse(restored.inventoryOK)
        let checked = Queue(store: store, readInventory: {
            var inventory = Inventory()
            inventory.titles.insert(Title(id: 0x0100000000000000, version: 0))
            return inventory
        })
        await checked.restore()
        XCTAssertEqual(checked.entries.map(\.state), [.verified])
        XCTAssertFalse(checked.hasUnfinishedTransfers)
    }

    @MainActor
    func testCorruptQueueIsReportedAndNotOverwrittenOnLaunch() async throws {
        let data = Data("damaged".utf8)
        try data.write(to: store.url)
        let queue = await reopen()
        XCTAssertTrue(queue.entries.isEmpty)
        XCTAssertFalse(queue.busy)
        XCTAssertNotNil(queue.message)
        XCTAssertEqual(try Data(contentsOf: store.url), data)
    }
}
