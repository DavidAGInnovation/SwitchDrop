import SwiftUI
import UniformTypeIdentifiers

func bytes(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}

struct Entry: Identifiable {
    let file: PackageFile
    var id: UUID { file.id }
    var covered = 0
    var opened = false
    var closed = false
    var submitted = false
    var finished = false
    var match: Bool? = nil
    var before: Bool? = nil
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
        guard let inventory, let title = cnmtTitle ?? file.title else { return }
        if let id = file.conflictingID {
            alternateMatch = inventory.titles.contains(Title(id: id, version: title.version))
        } else if block == nil || (submitted && !file.ticketlessCNMT) {
            // A completed transfer can still be checked when the base list is unavailable.
            match = inventory.match(title)
        }
    }

    enum State: String {
        case waiting = "After game", invalid = "Invalid package", inconsistent = "ID conflict"
        case ready = "Queued", matched = "On Switch", active = "Sending", sent = "Sent"
        case verified = "Verified", existing = "Already present", partial = "Unverified"
        case conflict = "ID mismatch", previouslySeen = "Seen before"
        case ambiguous = "Check IDs", unknown = "DLC ID unclear"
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

    var state: State {
        if !submitted, let block {
            switch block {
            case .invalidContent: return .invalid
            case .inconsistent: return .inconsistent
            case .conflict: return .conflict
            case .ambiguous: return .ambiguous
            case .unknown: return .unknown
            case .unavailable: return .unavailable
            case .missing: return .missingGame
            }
        }
        if file.conflictingID != nil && finished { return .conflict }
        if !submitted { return match == true ? .matched : .ready }
        if !finished && !closed { return opened ? .active : .ready }
        if match == true { return before == true ? .existing : .verified }
        if !opened { return .untouched }
        if !closed { return .stopped }
        if match == false { return .missing }
        if before == true { return .previouslySeen }
        return covered == file.required.count ? .sent : .partial
    }

    var displayName: String {
        let base = file.url.deletingPathExtension().lastPathComponent
        guard file.title != nil, let tag = base.firstMatch(of: #/(?i)\[[0-9a-f]{16}\]\s*\[v[0-9]+\]/#) else { return base }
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
            let source = file.catalogTitle == nil ? "CNMT" : "CNMT catalog"
            return String(format: "%@  ·  %@  ·  %016llX  ·  v%u", ext, source, title.id, title.version)
        }
        guard let title = file.title else {
            if let id = file.directoryIDs.first, file.directoryIDs.count == 1 {
                return String(format: "%@  ·  %016llX", ext, id)
            }
            return ext
        }
        return String(format: "%@  ·  %016llX  ·  v%u", ext, title.id, title.version)
    }

    var detail: String {
        var lines = [file.name, "\(bytes(file.required.count)) of package data"]
        if opened { lines.append("\(bytes(covered)) requested and sent") }
        if file.catalogTitle != nil {
            lines.append("The CNMT and all payloads match the bundled TitleDB catalog. Installation is checked separately.")
        } else if cnmtTitle != nil {
            lines.append("The CNMT and all payloads match one installed DLC on the paired Switch.")
        }
        if let other = file.conflictingID {
            lines.append(String(format: "Package directory ID %016llX differs from the filename.", other))
            if alternateMatch { lines.append("The alternate ID and version appear on the paired Switch.") }
        }
        if !submitted, let block {
            switch block {
            case .invalidContent: lines.append("The archives don’t match the catalog entry for this CNMT. Check the original package.")
            case .inconsistent: lines.append("The paired Switch and the catalog disagree about the content IDs. Check the package and edition.")
            case .conflict: lines.append("Blocked because the package and filename disagree.")
            case .ambiguous: lines.append("Blocked because the package lists multiple IDs including DLC. Use separate files.")
            case .unknown: lines.append("Couldn’t confirm the DLC ID. Check the package and refresh the paired Switch inventory.")
            case .unavailable: lines.append("Couldn’t confirm the base game. Connect to Switch Control and check inventory.")
            case .missing: lines.append("This edition is missing. Install the matching base game first, then check inventory.")
            }
            if let base = requiredGame { lines.append(String(format: "Required game ID %016llX", base)) }
        }
        if state == .previouslySeen { lines.append("Matched before transfer. Current installation unconfirmed.") }
        if state == .partial { lines.append("Sphaira read only part of the package. Installation unconfirmed.") }
        if cnmtTitle == nil && match == true { lines.append("Filename ID and version match the paired Switch inventory.") }
        else if match == false { lines.append("No exact ID and version match in the paired inventory.") }
        if submitted && match != true { lines.append("Check Installed and Failed in Sphaira.") }
        return lines.joined(separator: "\n")
    }
}

@MainActor final class Queue: ObservableObject {
    @Published var entries = [Entry]()
    @Published var device = Device.absent
    @Published var selection = Set<UUID>()
    @Published var importing = false
    @Published var checking = false
    @Published var sending = false
    @Published var stopping = false
    @Published var message: String?
    @Published var help = false
    @Published var confirm = false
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
            guard row.block == .missing || row.block == .unavailable,
                  let base = row.requiredGame, bases.contains(base) else { return nil }
            return row.id
        })
    }
    var blocked: Int { pending.count - eligible.count - waitingIDs.count }
    var waitingMessage: String {
        let count = waitingIDs.count
        return count == 0 ? "" : "\(count) DLC waiting for the game. Confirm a second batch after the inventory check."
    }
    var batch: [PackageFile] {
        // Stable ordering, even if Finder provided the DLC or patch first.
        eligible.sorted { $0.installOrder < $1.installOrder }.map(\.file)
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
        Task {
            let (items, errors) = await Task.detached { PackageFile.expand(urls) }.value
            let existing = Set(entries.map(\.file.url))
            let fresh = items.filter { !existing.contains($0.url) }
            entries.append(contentsOf: fresh.map { Entry(file: $0) })
            if !errors.isEmpty {
                message = errors.prefix(4).joined(separator: "\n") + (errors.count > 4 ? "\nAnd \(errors.count - 4) more." : "")
            } else if fresh.isEmpty { message = "Those packages are already in the list." }
            importing = false
            if !fresh.isEmpty {
                note = ""
                await verify()
            }
        }
    }

    func remove(_ ids: Set<UUID>) {
        guard !busy else { return }
        entries.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if entries.isEmpty { note = ""; inventoryError = ""; inventoryOK = false }
    }

    @discardableResult
    func verify() async -> Inventory? {
        guard !busy, !entries.isEmpty else { return nil }
        guard Inventory.paired else {
            inventoryError = ""
            inventoryOK = false
            for i in entries.indices { entries[i].check(nil) }
            return nil
        }
        checking = true
        defer { checking = false }
        do {
            let inventory = try await Inventory.fetch()
            for i in entries.indices {
                entries[i].check(inventory)
            }
            inventoryError = inventory.warning
            released = inventory.usbReleased
            inventoryOK = true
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
        guard canStart else { return }
        let confirmed = eligible.map(\.id)
        let identities = eligible.map(\.cnmtTitle)
        // Recheck the installed edition after confirmation. Never silently add
        // a previously blocked file or send a stale selection.
        let inventory: Inventory?
        if eligible.contains(where: { $0.requiredGame != nil }) {
            inventory = await verify()
            guard eligible.map(\.id) == confirmed, eligible.map(\.cnmtTitle) == identities else {
                message = "The list of compatible DLC changed. Review the queue and confirm again. Nothing was sent."
                return
            }
        } else {
            inventory = nil
        }
        guard canStart else { return }
        let waiting = waitingIDs
        let files = batch
        guard Set(files.map(\.name)).count == files.count else {
            message = "Two files share a name. Remove or rename one before installing."
            return
        }
        sending = true
        acceptingProgress = true
        note = "Waiting for Sphaira…"
        for i in entries.indices where !entries[i].submitted && entries[i].block == nil {
            entries[i].before = entries[i].match
            entries[i].match = nil
            entries[i].submitted = true
        }
        inventoryError = ""
        let task = Task.detached(priority: .userInitiated) { [self] in
            let transfer = Transfer(wire: try USB(), files: files, inventory: inventory) { id, count, closed in
                DispatchQueue.main.async {
                    guard self.acceptingProgress, let i = self.entries.firstIndex(where: { $0.id == id }) else { return }
                    self.current = id
                    self.entries[i].opened = true
                    self.entries[i].covered = count
                    self.entries[i].closed = closed
                    self.note = closed ? "Waiting for Sphaira…" : "Sending package"
                }
            }
            try transfer.run()
        }
        worker = task
        Task {
            do {
                try await task.value
                note = "Session ended. Check Installed and Failed in Sphaira."
            } catch is CancellationError {
                note = "Cancelled. Check the Switch before starting again."
            } catch {
                note = "Session stopped."
                message = error.localizedDescription
            }
            acceptingProgress = false
            let hadRequests = current != nil
            for i in entries.indices where entries[i].submitted && !entries[i].finished {
                if hadRequests { entries[i].finished = true }
                else { entries[i].submitted = false; entries[i].match = entries[i].before }
            }
            current = nil
            worker = nil
            sending = false
            stopping = false
            if hadRequests {
                await verify()
                if eligible.contains(where: { waiting.contains($0.id) }) {
                    note = "Game confirmed. Reopen Sphaira’s USB tab and confirm the remaining DLC."
                }
            }
        }
    }
}
