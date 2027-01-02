import XCTest
@testable import SwitchDrop

final class SingleConfirmationTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let gameID: UInt64 = 0x0100000000000000

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func image(_ title: String) throws -> PackageFile {
        let url = dir.appendingPathComponent("[\(title)][v0].xci")
        try Data([42]).write(to: url)
        return try PackageFile(url)
    }

    private func dlc(_ suffix: String) throws -> PackageFile {
        let url = dir.appendingPathComponent("DLC-\(suffix).nsp")
        let name = Data("010000000000\(suffix)0000000000000000.tik\0".utf8)
        var bytes = Data("PFS0".utf8)
        for word: UInt32 in [1, UInt32(name.count), 0, 0, 0, 1, 0, 0, 0] {
            withUnsafeBytes(of: word.littleEndian) { bytes.append(contentsOf: $0) }
        }
        try (bytes + name + Data([99])).write(to: url)
        return try PackageFile(url)
    }

    private func mixed(_ wire: SimulatedSwitch, check: GameCheck, onCheck: @escaping () -> Void = {}) throws -> Transfer {
        let game = try image("0100000000000000")
        let update = try image("0100000000000800")
        let a = try dlc("1001"), b = try dlc("1002")
        return Transfer(wire: wire, files: [game, update, a, b], inventory: Inventory(),
                        waiting: [a.id: gameID, b.id: gameID], gameCheck: check, onCheck: onCheck) { _, _, _ in }
    }

    // One greeting, two complete file exchanges, then the first DLC OPEN.
    private var firstDLC: [Packet] {
        [Packet(), Packet(1, 0), Packet(0, 0, 1), Packet(),
         Packet(1, 1), Packet(0, 0, 1), Packet(), Packet(1, 2)]
    }

    func testOneManifestAndOneCheckForBothDLCs() async throws {
        let wire = SimulatedSwitch(firstDLC + [Packet(0, 0, 128), Packet(), Packet(1, 3),
                                              Packet(0, 0, 128), Packet(), Packet()])
        var checks = 0
        let transfer = try mixed(wire, check: GameCheck(read: { [gameID] in [gameID] })) {
            checks += 1
            XCTAssertEqual(wire.output.count, 10)
        }
        try await transfer.run()
        XCTAssertTrue(wire.input.isEmpty)
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(wire.output[1], Data(transfer.files.map { $0.name + "\n" }.joined().utf8))
        XCTAssertEqual(wire.output[12], try Data(contentsOf: transfer.files[2].url))
        XCTAssertEqual(wire.output[16], try Data(contentsOf: transfer.files[3].url))
        XCTAssertEqual(wire.output.last, Packet().encoded)
    }

    func testFailureAndTimeoutWithholdDLCBytes() async throws {
        let checks = [
            GameCheck(read: { [] }),
            GameCheck(read: { [0x0100000000002000] }),
            GameCheck(read: { throw URLError(.notConnectedToInternet) }),
            GameCheck(read: { [gameID] in
                try await Task.sleep(for: .seconds(5))
                return [gameID]
            }, budget: .milliseconds(20))
        ]
        for check in checks {
            let wire = SimulatedSwitch(firstDLC + [Packet(0, 0, 128)])
            let transfer = try mixed(wire, check: check)
            let start = ContinuousClock.now
            await assertTransferFails { try await transfer.run() }
            XCTAssertLessThan(start.duration(to: .now), .seconds(1))
            XCTAssertEqual(wire.output.count, 11)
            XCTAssertEqual(wire.output.last, Packet(1).encoded)
            XCTAssertEqual(wire.input.count, 1)
        }
    }

    func testCancellationDuringCheckSendsNoDLC() async throws {
        let wire = SimulatedSwitch(firstDLC)
        let transfer = try mixed(wire, check: GameCheck(read: { [gameID] in [gameID] })) {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let task = Task { try await transfer.run() }
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        XCTAssertEqual(wire.output.count, 11)
        XCTAssertEqual(wire.output.last, Packet(1).encoded)
    }

    func testNoEarlyOpenOrUnrelatedBase() async throws {
        let wire = SimulatedSwitch([Packet(), Packet(1, 2)])
        let transfer = try mixed(wire, check: GameCheck(read: { [gameID] in [gameID] })) {
            XCTFail("No lookup before the base and patch close")
        }
        await assertTransferFails { try await transfer.run() }
        XCTAssertEqual(wire.output.count, 3)
        XCTAssertEqual(wire.output.last, Packet(1).encoded)
        let wrong = try image("0100000000002000")
        let fresh = SimulatedSwitch([Packet()])
        let invalid = Transfer(wire: fresh, files: [wrong] + transfer.files.dropFirst(),
                               inventory: Inventory(), waiting: transfer.waiting,
                               gameCheck: transfer.gameCheck) { _, _, _ in }
        await assertTransferFails { try await invalid.run() }
        XCTAssertTrue(fresh.output.isEmpty)
    }

    @MainActor
    func testChangingQueueAfterReviewRequiresNewApproval() async throws {
        let queue = Queue()
        queue.device = .sphaira
        let game = try image("0100000000000000")
        var item = Entry(file: try dlc("1001"))
        item.check(Inventory())
        queue.entries = [item, Entry(file: game)]
        queue.requestConfirmation()
        XCTAssertEqual(queue.plan.ids, [game.id, item.id])
        queue.remove([item.id])
        await queue.start()
        XCTAssertFalse(queue.sending)
        XCTAssertNotNil(queue.message)
        XCTAssertFalse(queue.entries[0].submitted)
    }

    @MainActor
    func testRetryAfterDisconnectKeepsCompletedTransfersAndMatches() async throws {
        let queue = Queue()
        let files = try ["0100000000000000", "0100000000002000", "0100000000004000",
                         "0100000000006000"].map(image)
        queue.entries = files.map(Entry.init)
        let approved = queue.plan
        for i in queue.entries.indices { queue.entries[i].submitted = true }
        queue.entries[0].opened = true
        queue.entries[0].covered = files[0].required.count
        queue.entries[0].closed = true
        queue.entries[1].opened = true
        queue.entries[1].covered = 1
        queue.entries[1].before = false
        XCTAssertTrue(queue.finishBatch(approved))
        queue.entries[3].match = true
        XCTAssertEqual(queue.entries.map(\.state), [.sent, .stopped, .untouched, .verified])
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertTrue(queue.hasUnfinishedTransfers)

        await queue.retry()
        XCTAssertEqual(queue.entries.map(\.id), files.map(\.id))
        XCTAssertEqual(queue.entries.map(\.state), [.sent, .ready, .ready, .verified])
        XCTAssertEqual(queue.plan.ids, [files[1].id, files[2].id])
        XCTAssertNil(queue.entries[1].before)
        XCTAssertEqual(queue.entries[1].covered, 0)
        XCTAssertFalse(queue.entries[1].opened)
        XCTAssertFalse(queue.entries[1].finished)
        XCTAssertFalse(queue.hasUnfinishedTransfers)
        XCTAssertFalse(queue.confirm)
        XCTAssertFalse(queue.busy)
        queue.device = .sphaira
        XCTAssertTrue(queue.canStart)
    }

    @MainActor
    func testRetryChecksSourceBeforeChangingResultsAndRequestsConfirmation() async throws {
        let queue = Queue()
        queue.device = .sphaira
        let file = try image("0100000000000000")
        var partial = Entry(file: file)
        partial.submitted = true
        partial.opened = true
        partial.closed = true
        partial.finished = true
        queue.entries = [partial]
        let offline = dir.appendingPathComponent("offline")
        try FileManager.default.moveItem(at: file.url, to: offline)
        await queue.retry()
        XCTAssertNotNil(queue.message)
        XCTAssertFalse(queue.busy)
        XCTAssertFalse(queue.confirm)
        XCTAssertEqual(queue.entries[0].state, .partial)
        XCTAssertTrue(queue.hasUnfinishedTransfers)

        queue.message = nil
        try FileManager.default.moveItem(at: offline, to: file.url)
        await queue.retry()
        XCTAssertTrue(queue.confirm)
        XCTAssertFalse(queue.sending)
        XCTAssertFalse(queue.entries[0].closed)
        XCTAssertEqual(queue.plan.ids, [file.id])
    }

    @MainActor
    func testRetryRespectsBusyQueueAndRestoresWaitingDLCWithoutAutoConfirmingOtherFiles() async throws {
        let queue = Queue()
        queue.device = .sphaira
        let game = try image("0100000000000000")
        var item = Entry(file: try dlc("1001"))
        item.check(Inventory())
        queue.entries = [Entry(file: game), item]
        let approved = queue.plan
        for i in queue.entries.indices { queue.entries[i].submitted = true }
        queue.entries[0].opened = true
        XCTAssertTrue(queue.finishBatch(approved))
        let extra = try image("0100000000002000")
        queue.entries.append(Entry(file: extra))
        queue.checking = true
        await queue.retry()
        XCTAssertEqual(queue.entries[0].state, .stopped)
        queue.checking = false
        await queue.retry()
        XCTAssertFalse(queue.confirm)
        XCTAssertEqual(queue.plan.ids, [game.id, extra.id, item.id])
        XCTAssertEqual(queue.plan.waiting, [item.id: gameID])
    }

    @MainActor
    func testFailedVerificationKeepsOnlyUnopenedDLCQueued() throws {
        let queue = Queue()
        let game = try image("0100000000000000")
        var item = Entry(file: try dlc("1001"))
        item.check(Inventory())
        queue.entries = [Entry(file: game), item]
        let approved = queue.plan
        for i in queue.entries.indices { queue.entries[i].submitted = true }
        queue.entries[0].opened = true
        queue.entries[0].closed = true
        queue.current = nil
        XCTAssertTrue(queue.finishBatch(approved))
        XCTAssertTrue(queue.entries[0].finished)
        XCTAssertEqual(queue.pending.map(\.id), [item.id])
        XCTAssertTrue(queue.batch.isEmpty)
        queue.entries[1].check(Inventory().confirmingGames([gameID]))
        XCTAssertEqual(queue.batch.map(\.id), [item.id])
    }
}
