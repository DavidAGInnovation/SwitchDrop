import Foundation

/// Only source identities and transfer results survive a launch. The package
/// parser, inventory checks and user approval run in the new session.
struct SavedPackage: Codable {
    enum Phase: String, Codable { case queued, untouched, interrupted, closed }
    let path: String
    let size: Int
    let modified: Date?
    let headerDigest: Data?
    let requiredCount: Int
    let phase: Phase
    let covered: Int
    let before: Bool?
    let confirmed: Bool

    init(_ row: Entry) {
        path = row.file.url.path
        size = row.file.size
        modified = row.file.modified
        headerDigest = row.file.headerDigest
        requiredCount = row.file.required.count
        covered = row.covered
        before = row.before
        confirmed = row.submitted && (row.match ?? row.restoredConfirmation)
        if !row.submitted { phase = .queued }
        else if row.closed { phase = .closed }
        else if row.opened { phase = .interrupted }
        else { phase = .untouched }
    }

    func restore(catalog: DLCCatalog?, verifier: NCAVerifier) -> Entry {
        let url = URL(fileURLWithPath: path)
        let file: PackageFile
        do {
            let parsed = try PackageFile(url, catalog: catalog, verifier: verifier)
            guard parsed.url == url, parsed.size == size, parsed.modified == modified,
                  parsed.headerDigest == headerDigest, parsed.required.count == requiredCount else {
                throw Problem("This package changed. Remove it and add it again to review the new file.")
            }
            file = parsed
        } catch {
            file = PackageFile(unavailable: self, reason: error.localizedDescription)
        }
        var row = Entry(file: file)
        row.submitted = phase != .queued
        row.finished = row.submitted
        row.opened = phase == .interrupted || phase == .closed
        row.closed = phase == .closed
        row.covered = covered
        row.before = before
        row.restoredConfirmation = confirmed
        return row
    }
}

struct QueueStore {
    static let standard = QueueStore(url: URL.applicationSupportDirectory.appending(path: "SwitchDrop/Queue-v1.plist"))
    let url: URL

    func save(_ entries: [Entry]) throws {
        let fm = FileManager.default
        if entries.isEmpty {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            return
        }
        let data = try PropertyListEncoder().encode(entries.map(SavedPackage.init))
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func load() throws -> [SavedPackage] {
        let records = try PropertyListDecoder().decode([SavedPackage].self, from: Data(contentsOf: url))
        var paths = Set<String>()
        guard records.allSatisfy({ row in
            row.path.hasPrefix("/") && paths.insert(row.path).inserted &&
            (1..<(1 << 48)).contains(row.size) && (1...row.size).contains(row.requiredCount) &&
            (0...row.requiredCount).contains(row.covered)
        }) else { throw Problem("Invalid saved package list.") }
        return records
    }
}
