import SwiftUI
import UniformTypeIdentifiers

func bytes(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}

// Only the progress display observes byte changes. The queue publishes when
// a package opens or closes, so the table doesn't rebuild on every USB tick.
final class TransferProgress: ObservableObject {
    @Published fileprivate(set) var covered: Int

    init(_ count: Int) { covered = count }
}

struct Entry: Identifiable {
    let file: PackageFile
    var id: UUID { file.id }
    private var savedCovered = 0
    fileprivate(set) var liveProgress: TransferProgress?
    var covered: Int {
        get { liveProgress?.covered ?? savedCovered }
        set {
            savedCovered = newValue
            liveProgress = nil
        }
    }
    var opened = false
    var closed = false
    var submitted = false
    var finished = false
    var match: Bool? = nil
    var before: Bool? = nil
    // A previous launch's confirmation keeps completed rows out of Retry
    // when the Switch is offline. A fresh negative check supersedes it.
    var restoredConfirmation = false
    private(set) var cnmtTitle: Title?
    var requiredGame: UInt64? { cnmtTitle.flatMap { PackageFile.dlcBase($0.id) } ?? file.requiredGame }
    var installOrder: Int {
        if requiredGame != nil { return 2 }
        return file.orderingID.map { $0 & 0x1fff == 0x800 } == true ? 1 : 0
    }
    var alternateMatch = false
    private(set) var block: PackageFile.Block?

    init(file: PackageFile) {
        self.file = file
        check(nil)
    }

    mutating func check(_ inventory: Inventory?) {
        block = file.installBlock(using: inventory)
        alternateMatch = false
        match = nil
        cnmtTitle = file.identifiedDLC(using: inventory)
        guard block != .source else { return }
        guard let inventory, let title = cnmtTitle ?? file.title else { return }
        if let id = file.conflictingID {
            alternateMatch = inventory.titles.contains(Title(id: id, version: title.version))
        } else if block == nil || (submitted && !file.ticketlessCNMT) {
            // A completed transfer can still be checked when the base list is unavailable.
            match = inventory.match(title)
        }
        if match == false { restoredConfirmation = false }
    }

    enum State: String {
        case source = "Check file"
        case older = "Older version"
        case waiting = "After game", invalid = "Invalid package", inconsistent = "ID conflict"
        case ready = "Queued", matched = "On Switch", active = "Sending", sent = "Sent"
        case verified = "Verified", existing = "Already present", partial = "Unverified"
        case conflict = "ID mismatch", previouslySeen = "Seen before"
        case ambiguous = "Check IDs", unknown = "DLC ID unclear", unconfirmed = "ID unconfirmed"
        case authenticity = "Authenticity failed", unchecked = "Can’t check signature"
        case unavailable = "Check games", missingGame = "No base game"
        case missing = "Check on Switch", untouched = "Not requested", stopped = "Interrupted"
        var symbol: String {
            switch self {
            case .matched, .existing: return "checkmark.circle"
            case .verified: return "checkmark.circle.fill"
            case .ready: return "circle.dotted"
            case .waiting: return "clock"
            case .active, .sent: return "arrow.up.circle"
            default: return "exclamationmark.triangle"
            }
        }
        var color: Color {
            switch self {
            case .verified, .matched, .existing: return .green
            case .ready, .waiting: return .secondary
            case .active, .sent: return .accentColor
            default: return .orange
            }
        }
    }

    var signatureWarning: State? {
        switch file.signature {
        case .failed: return .authenticity
        case .unavailable: return .unchecked
        default: return nil
        }
    }

    var state: State {
        if submitted && block == .source { return .source }
        if submitted && !opened && !finished && block == .missing { return .waiting }
        if !submitted, let block {
            switch block {
            case .source: return .source
            case .older: return .older
            case .invalidContent: return .invalid
            case .inconsistent: return .inconsistent
            case .conflict: return .conflict
            case .ambiguous: return .ambiguous
            case .unknown: return file.declaredDLCID == nil ? .unknown : .unconfirmed
            case .unavailable: return .unavailable
            case .missing: return .missingGame
            }
        }
        if !submitted, let signatureWarning { return signatureWarning }
        if file.conflictingID != nil && finished { return .conflict }
        if !submitted { return match == true ? .matched : .ready }
        if !finished && !closed { return opened ? .active : .ready }
        if match == true { return before == true ? .existing : .verified }
        if match == nil && restoredConfirmation { return .previouslySeen }
        if !opened { return .untouched }
        if !closed { return .stopped }
        if match == false { return .missing }
        if before == true { return .previouslySeen }
        return covered == file.required.count ? .sent : .partial
    }

    var canRetry: Bool {
        guard submitted, finished else { return false }
        switch state {
        case .stopped, .untouched, .partial: return true
        case .missing: return covered < file.required.count
        default: return false
        }
    }

    mutating func requeue() {
        // Keep the file identity and the latest inventory and edition checks.
        covered = 0
        opened = false
        closed = false
        submitted = false
        finished = false
        before = nil
        restoredConfirmation = false
    }

    var displayName: String {
        let base = file.url.deletingPathExtension().lastPathComponent
        guard file.title != nil, let tag = base.firstMatch(of: Title.idTag) else { return base }
        let name = String(base[..<tag.range.lowerBound]).trimmingCharacters(in: .whitespaces)
        if let split = name.range(of: " — ") {
            let game = name[..<split.lowerBound]
            let rest = name[split.upperBound...]
            if rest.hasPrefix(game) { return String(rest) }
        }
        return name.isEmpty ? base : name
    }

    var caption: String {
        let ext = file.url.pathExtension.uppercased()
        if let title = cnmtTitle {
            let source = file.catalogTitle == nil ? "CNMT · Switch" : "CNMT · TitleDB"
            return String(format: "%@  ·  %@  ·  %016llX  ·  v%u", ext, source, title.id, title.version)
        }
        if let id = file.declaredDLCID, file.directoryIDs.isEmpty {
            return String(format: "%@  ·  CNMT header  ·  %016llX", ext, id)
        }
        guard let title = file.title else {
            if let id = file.directoryIDs.first, file.directoryIDs.count == 1 {
                return String(format: "%@  ·  %016llX", ext, id)
            }
            return ext
        }
        return String(format: "%@  ·  %016llX  ·  v%u", ext, title.id, title.version)
    }

    func detail(waiting: Bool) -> String {
        var lines = [file.name, "\(bytes(file.required.count)) of package data"]
        if let id = file.declaredDLCID {
            lines.insert(String(format: "The .cnmt.nca header declares DLC ID %016llX.", id), at: 0)
        }
        if let detail = file.signature.detail { lines.insert(detail, at: 0) }
        if opened { lines.append("\(bytes(covered)) requested and sent") }
        if file.catalogTitle != nil {
            lines.append("The CNMT and all payloads match the offline TitleDB catalog. Installation is checked separately.")
        } else if cnmtTitle != nil {
            lines.append("The CNMT and all payloads match one installed DLC on the paired Switch.")
        }
        if let other = file.conflictingID {
            lines.append(String(format: "Package directory ID %016llX differs from the filename.", other))
            if alternateMatch { lines.append("The alternate ID and version appear on the paired Switch.") }
        }
        if let block, !submitted || block == .source {
            switch block {
            case .source: return "\(file.url.path)\n\(file.unavailableReason ?? "File unavailable.")"
            case .older: lines.append("The paired Switch already has a newer version of this update or DLC.")
            case .invalidContent: lines.append("The archives don’t match the catalog entry for this CNMT. Check the original package.")
            case .inconsistent: lines.append("The archive, package directory or independent records disagree about the DLC. Check the package and edition.")
            case .conflict: lines.append("Blocked because the package and filename disagree.")
            case .ambiguous: lines.append("Blocked because the package lists multiple IDs including DLC. Use separate files.")
            case .unknown:
                lines.append(file.declaredDLCID == nil
                    ? "Couldn’t confirm the DLC ID. Check the package and refresh the paired Switch inventory."
                    : "Couldn’t validate the archive content for the ID declared in the metadata header.")
            case .unavailable: lines.append("Couldn’t confirm the base game. Connect to Switch Control and check inventory.")
            case .missing:
                lines.append(waiting
                    ? "Included in this batch. SwitchDrop will send this DLC once the paired Switch confirms the matching game."
                    : "This edition is missing. Install the matching base game first, then check inventory.")
            }
            if let base = requiredGame { lines.append(String(format: "Required game ID %016llX", base)) }
        }
        if state == .previouslySeen { lines.append("Matched a previous inventory. Current installation unconfirmed.") }
        if state == .partial { lines.append("Sphaira read only part of the package. Installation unconfirmed.") }
        if cnmtTitle == nil && match == true { lines.append("Filename ID and version match the paired Switch inventory.") }
        else if match == false { lines.append("No exact ID and version match in the paired inventory.") }
        if submitted && match != true { lines.append("Check Installed and Failed in Sphaira.") }
        return lines.joined(separator: "\n")
    }
}

// Bind the user's confirmation to this exact ordered set, including which
// files need an installed game before their first byte can be sent.
struct InstallPlan: Equatable {
    let ids: [UUID]
    let identities: [Title?]
    let waiting: [UUID: UInt64]
}

@MainActor final class Queue: ObservableObject {
    let updater: CatalogUpdater
    let content = ContentCatalog()
    private var queueCatalog: DLCCatalog?
    private(set) var queueSource: CatalogSource?
    @Published var showCatalog = false
    @Published var entries = [Entry]()

    private let store: QueueStore?
    private let readInventory: () async throws -> Inventory?
    private var needsRestore = false
    init(updater: CatalogUpdater? = nil, store: QueueStore? = nil,
         readInventory: @escaping () async throws -> Inventory? = {
             guard Inventory.paired else { return nil }
             return try await Inventory.fetch()
         }) {
        self.updater = updater ?? CatalogUpdater()
        self.store = store
        self.readInventory = readInventory
        if let store, FileManager.default.fileExists(atPath: store.url.path) {
            needsRestore = true
            importing = true
        }
    }

    func checkpoint() {
        guard let store, !needsRestore, !importing else { return }
        do {
            try store.save(entries)
        } catch {
            message = "Couldn’t save the queue. Keep SwitchDrop open until you’ve reviewed your files.\n\n\(error.localizedDescription)"
        }
    }

    func restore() async {
        guard needsRestore, let store else { return }
        needsRestore = false
        do {
            let records = try store.load()
            entries = await readFiles(records)
        } catch {
            message = "Couldn’t restore the saved queue.\n\n\(error.localizedDescription)"
            importing = false
            return
        }
        importing = false
        await verify()
    }

    private func readFiles(_ records: [SavedPackage]) async -> [Entry] {
        let catalog = catalogForImport()
        return await Task.detached(priority: .userInitiated) {
            let verifier = NCAVerifier.local
            return records.map { $0.restore(catalog: catalog, verifier: verifier) }
        }.value
    }

    var hasUnavailableFiles: Bool { entries.contains { $0.block == .source } }

    func checkFiles() async {
        guard !busy, !confirm, hasUnavailableFiles else { return }
        importing = true
        let missing = entries.indices.filter { entries[$0].block == .source }
        let records = missing.map { SavedPackage(entries[$0]) }
        let replacements = await readFiles(records)
        for (i, row) in zip(missing, replacements) {
            selection.remove(entries[i].id)
            entries[i] = row
        }
        importing = false
        await verify()
    }

    // Keep every import in one queue on the same catalog, even if a download
    // finishes during a confirmation, inventory check or transfer.
    func catalogForImport() -> DLCCatalog? {
        if entries.isEmpty {
            queueCatalog = updater.catalog
            queueSource = updater.source
        }
        return queueCatalog
    }

    @Published var device = Device.absent
    @Published var selection = Set<UUID>()
    @Published var importing = false
    @Published var checking = false
    @Published var sending = false
    @Published var stopping = false
    @Published var message: String?
    @Published var help = false
    @Published var confirm = false
    private var reviewed: InstallPlan?

    func requestConfirmation() {
        guard canStart else { return }
        reviewed = plan
        confirm = true
    }
    @Published var note = ""
    @Published var current: UUID?
    @Published var inventoryError = ""
    @Published var released = false
    var inventoryInfo: String {
        guard inventoryOK else { return inventoryError }
        let n = entries.filter { $0.match == true }.count
        return "\(n) of \(entries.count) on paired Switch" + (released ? "  ·  USB released" : "")
    }
    @Published var inventoryOK = false
    private var worker: Task<Void, Error>?
    private var acceptingProgress = false
    var busy: Bool { importing || checking || sending }
    var hasUnfinishedTransfers: Bool { entries.contains(where: \.canRetry) }
    var pending: [Entry] { entries.filter { !$0.submitted } }
    var eligible: [Entry] { pending.filter { $0.block == nil } }
    // A queued base is a scheduling hint only. The inventory remains the
    // authority for every DLC check, including the final USB guard.
    var waitingIDs: Set<UUID> {
        let bases = Set(entries.compactMap { row -> UInt64? in
            guard row.block == nil, !row.finished, let id = row.file.orderingID,
                  id & 0x1fff == 0 else { return nil }
            return id
        })
        return Set(pending.compactMap { row in
            guard row.block == .missing,
                  let base = row.requiredGame, bases.contains(base) else { return nil }
            return row.id
        })
    }
    var blocked: Int { pending.count - eligible.count - waitingIDs.count }
    var signatureWarnings: Int { pending.filter { $0.file.signature.warning }.count }
    var plannedSignatureWarnings: Int {
        let included = Set(plan.ids)
        return pending.filter { included.contains($0.id) && $0.file.signature.warning }.count
    }
    var waitingMessage: String {
        let count = waitingIDs.count
        guard count > 0 else { return "" }
        let packages = count == 1 ? "1 DLC package" : "\(count) DLC packages"
        return "SwitchDrop will send \(packages) automatically once Switch Control confirms the matching game."
    }
    var plan: InstallPlan {
        let waiting = waitingIDs
        let conditional = pending.filter { waiting.contains($0.id) }
        let rows = eligible.sorted { $0.installOrder < $1.installOrder } + conditional
        var parents = [UUID: UInt64]()
        for row in conditional { parents[row.id] = row.requiredGame }
        return InstallPlan(ids: rows.map(\.id), identities: rows.map(\.cnmtTitle), waiting: parents)
    }

    var batch: [PackageFile] {
        let byID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0.file) })
        return plan.ids.compactMap { byID[$0] }
    }
    var canStart: Bool { !busy && device == .sphaira && !eligible.isEmpty }
    var matches: Set<UUID> { Set(eligible.filter { $0.match == true }.map(\.id)) }
    var summary: String {
        let n = entries.count
        return "\(n) \(n == 1 ? "package" : "packages")  ·  \(bytes(entries.reduce(0) { $0 + $1.file.size }))"
    }
    var batchStatus: String {
        if stopping { return "Cancelling…" }
        let batch = entries.filter { $0.submitted && !$0.finished }
        let closed = batch.filter(\.closed).count
        return "\(note)  ·  \(closed) of \(batch.count) processed"
    }

    var currentEntry: Entry? { entries.first { $0.id == current } }
    var results: String {
        let items = entries.filter(\.submitted)
        let matched = items.filter { $0.match == true }.count
        let sent = items.filter { $0.state == .sent }.count
        let review = items.count - matched - sent
        return [(matched, "on Switch"), (sent, "sent"), (review, "to review")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: "  ·  ")
    }

    func monitor() async {
        while !Task.isCancelled {
            if !sending {
                let found = await Task.detached(priority: .utility) { Device.probe() }.value
                if !sending && device != found { device = found }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func choose() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Add Packages"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = PackageFile.extensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        guard !busy, !urls.isEmpty else { return }
        importing = true
        let catalog = catalogForImport()
        Task {
            let (items, errors) = await Task.detached { PackageFile.expand(urls, catalog: catalog) }.value
            let existing = Set(entries.map(\.file.url))
            let fresh = items.filter { !existing.contains($0.url) }
            entries.append(contentsOf: fresh.map { Entry(file: $0) })
            if !errors.isEmpty {
                message = errors.prefix(4).joined(separator: "\n") + (errors.count > 4 ? "\nAnd \(errors.count - 4) more." : "")
            } else if fresh.isEmpty { message = "Those packages are already in the list." }
            importing = false
            if !fresh.isEmpty {
                note = ""
                checkpoint()
                await verify()
            }
        }
    }

    func remove(_ ids: Set<UUID>) {
        guard !busy else { return }
        entries.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if entries.isEmpty { note = ""; inventoryError = ""; inventoryOK = false }
        checkpoint()
    }

    func retry() async {
        guard !busy, !confirm else { return }
        let files = entries.filter(\.canRetry).map(\.file)
        guard !files.isEmpty else { return }

        // A disconnected source drive can cause the interruption. Preserve the
        // entire result list until the original files are readable again.
        do {
            importing = true
            defer { importing = false }
            try await Task.detached(priority: .userInitiated) {
                for file in files { try file.open().close() }
            }.value
        } catch {
            message = "Couldn’t retry. Check that the source drive is connected and the files are available.\n\n\(error.localizedDescription)"
            return
        }

        let ids = Set(files.map(\.id))
        reviewed = nil
        for i in entries.indices where ids.contains(entries[i].id) {
            entries[i].requeue()
        }
        note = files.count == 1 ? "1 package queued for retry." : "\(files.count) packages queued for retry."
        checkpoint()
        // Never fold unrelated pending files into a Retry confirmation.
        if ids.isSuperset(of: plan.ids) { requestConfirmation() }
    }

    @discardableResult
    func verify() async -> Inventory? {
        guard !busy, !entries.isEmpty else { return nil }
        checking = true
        defer { checking = false }
        do {
            guard let inventory = try await readInventory() else {
                inventoryError = ""
                inventoryOK = false
                for i in entries.indices { entries[i].check(nil) }
                return nil
            }
            for i in entries.indices {
                entries[i].check(inventory)
            }
            inventoryError = inventory.warning
            released = inventory.usbReleased
            inventoryOK = true
            if entries.contains(where: \.submitted) { checkpoint() }
            return inventory
        } catch {
            for i in entries.indices { entries[i].check(nil) }
            inventoryOK = false
            if let issue = error as? Problem {
                inventoryError = issue.localizedDescription
            } else if (error as? URLError)?.code == .cancelled {
                inventoryError = "Couldn’t verify the paired device identity."
            } else {
                inventoryError = "Check Switch Control, Wi-Fi and Local Network access."
            }
            return nil
        }
    }

    func cancel() {
        stopping = true
        worker?.cancel()
    }

    func start() async {
        guard canStart, let approved = reviewed else { return }
        reviewed = nil
        let changed = "The compatible packages changed. Review the queue and confirm again. Nothing was sent."
        guard approved == plan else { message = changed; return }
        let inventory: Inventory?
        if !approved.waiting.isEmpty || eligible.contains(where: { $0.requiredGame != nil || $0.file.title.map { $0.id & 0x1fff == 0x800 } == true }) {
            inventory = await verify()
            guard approved == plan else { message = changed; return }
        } else {
            inventory = nil
        }
        guard canStart else { return }
        let files = batch
        guard Set(files.map(\.name)).count == files.count else {
            message = "Two files share a name. Remove or rename one before installing."
            return
        }
        sending = true
        acceptingProgress = true
        note = "Waiting for Sphaira…"
        let included = Set(approved.ids)
        for i in entries.indices where included.contains(entries[i].id) {
            entries[i].before = entries[i].match
            entries[i].match = nil
            entries[i].submitted = true
        }
        checkpoint()
        inventoryError = ""
        let task = Task.detached(priority: .userInitiated) { [self] in
            let check = inventory?.gameReader.map { GameCheck(read: $0) }
            let transfer = Transfer(wire: try USB(), files: files, inventory: inventory,
                                    waiting: approved.waiting, gameCheck: check, onCheck: {
                DispatchQueue.main.async {
                    guard self.acceptingProgress else { return }
                    self.current = nil
                    self.note = "Verifying installed games…"
                }
            }) { id, count, closed in
                DispatchQueue.main.async {
                    guard self.acceptingProgress else { return }
                    self.recordProgress(id: id, count: count, closed: closed)
                }
            }
            try await transfer.run()
        }
        worker = task
        Task {
            let result = await task.result
            // Finish on the same serial queue as the OPEN/CLOSE callbacks.
            DispatchQueue.main.async { [self] in
                switch result {
                case .success:
                    note = "Session ended. Check Installed and Failed in Sphaira."
                case .failure(is CancellationError):
                    note = "Cancelled. Check the Switch before starting again."
                case .failure(let error):
                    note = "Session stopped."
                    message = error.localizedDescription
                }
                if finishBatch(approved) { Task { await verify() } }
            }
        }
    }

    func recordProgress(id: UUID, count: Int, closed: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        if !closed, let progress = entries[i].liveProgress {
            if progress.covered != count { progress.covered = count }
            return
        }

        var row = entries[i]
        row.opened = true
        row.closed = closed
        if closed {
            row.covered = count
        } else {
            row.liveProgress = TransferProgress(count)
        }
        entries[i] = row
        if current != id { current = id }
        note = closed ? "Waiting for Sphaira…" : "Sending package"
        checkpoint()
    }

    @discardableResult
    func finishBatch(_ approved: InstallPlan) -> Bool {
        acceptingProgress = false
        // The progress display clears the current file during game verification.
        // Keep completed work out of the next batch even if that check fails.
        let hadRequests = entries.contains { $0.submitted && !$0.finished && $0.opened }
        for i in entries.indices where entries[i].submitted && !entries[i].finished {
            // Cancellation and read errors can end a batch without a close.
            if let progress = entries[i].liveProgress { entries[i].covered = progress.covered }
            if hadRequests && (entries[i].opened || approved.waiting[entries[i].id] == nil) {
                entries[i].finished = true
            } else {
                entries[i].submitted = false
                entries[i].match = entries[i].before
            }
        }
        current = nil
        worker = nil
        sending = false
        stopping = false
        checkpoint()
        return hadRequests
    }
}
