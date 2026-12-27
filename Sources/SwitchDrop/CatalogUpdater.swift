import CryptoKit
import SwiftUI

struct CatalogSnapshot {
    let source: CatalogSource
    let catalog: DLCCatalog
    let data: Data

    init(source: CatalogSource, data: Data) throws {
        self.source = source
        self.data = data
        catalog = try DLCCatalog(validating: data)
    }

    private struct Payload: Codable {
        let source: CatalogSource
        let data: Data
    }

    private static let limit = 16 << 20

    /// Persist the metadata and rows as one checksummed, atomic file outside
    /// the signed app. The checksum detects local corruption, not authorship.
    func save(to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let body = try encoder.encode(Payload(source: source, data: data))
        let file = Data(SHA256.hash(data: body)) + body
        guard file.count <= Self.limit else { throw Problem("The new catalog is too large.") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file.write(to: url, options: .atomic)
    }

    static func cached(at url: URL, baseline: DLCCatalog? = .bundled) -> Self? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (33...limit).contains(size), let bytes = try? Data(contentsOf: url), bytes.count == size else { return nil }
        let body = bytes.dropFirst(32)
        guard bytes.prefix(32).elementsEqual(SHA256.hash(data: body)),
              let payload = try? PropertyListDecoder().decode(Payload.self, from: body),
              payload.source.published >= CatalogSource.bundled.published,
              [payload.source.revision, payload.source.cnmts, payload.source.ncas].allSatisfy(CatalogSource.valid),
              let snapshot = try? Self(source: payload.source, data: payload.data),
              baseline?.accepts(snapshot.catalog) != false else { return nil }
        return snapshot
    }
}

@MainActor final class CatalogUpdater: ObservableObject {
    static let interval: TimeInterval = 24 * 60 * 60
    private let cache: URL
    private let defaults: UserDefaults
    private let client: TitleDB
    private let baseline: DLCCatalog?
    private(set) var catalog: DLCCatalog?
    @Published private(set) var source: CatalogSource?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var checking = false
    @Published private(set) var error: String?
    @Published private(set) var result: String?
    @Published var automatic: Bool {
        didSet { defaults.set(automatic, forKey: "automaticTitleDB") }
    }

    init(cache: URL = URL.applicationSupportDirectory.appending(path: "SwitchDrop/TitleDB-v1.cache"),
         defaults: UserDefaults = .standard, baseline: DLCCatalog? = .bundled,
         client: TitleDB = TitleDB(fetch: CatalogDownload.fetch)) {
        self.cache = cache
        self.defaults = defaults
        self.client = client
        self.baseline = baseline
        let stored = CatalogSnapshot.cached(at: cache, baseline: baseline)
        catalog = stored?.catalog ?? baseline
        source = stored?.source ?? (baseline == nil ? nil : .bundled)
        automatic = defaults.object(forKey: "automaticTitleDB") as? Bool ?? true
        if let source, defaults.string(forKey: "checkedRevision") == source.revision {
            lastChecked = defaults.object(forKey: "lastTitleDBCheck") as? Date
        }
    }

    func due(at now: Date) -> Bool {
        guard automatic, !checking else { return false }
        guard let lastChecked else { return true }
        let age = now.timeIntervalSince(lastChecked)
        return age < 0 || age >= Self.interval
    }

    func monitor() async {
        while automatic && !Task.isCancelled {
            if due(at: Date()) { await check() }
            let next = (lastChecked ?? Date()).addingTimeInterval(Self.interval)
            let delay = next.timeIntervalSinceNow
            do { try await Task.sleep(for: .seconds(delay > 0 && delay <= Self.interval ? delay : Self.interval)) }
            catch { return }
        }
    }

    func check() async {
        guard !checking else { return }
        checking = true
        result = nil
        error = nil
        defer { checking = false }
        let previous = source
        let active = catalog
        do {
            let update = try await Task.detached(priority: .utility) { [cache, client, baseline] in
                guard let next = try await client.latest(after: previous, now: Date()) else {
                    return nil as CatalogSnapshot?
                }
                guard active?.accepts(next.catalog) != false,
                      previous == .bundled || baseline?.accepts(next.catalog) != false else {
                    throw Problem("The update conflicts with known records or is unexpectedly small.")
                }
                try next.save(to: cache)
                return next
            }.value
            if let update {
                catalog = update.catalog
                source = update.source
                result = "Catalog updated."
            } else {
                result = "Your catalog is up to date."
            }
            lastChecked = Date()
            defaults.set(source?.revision, forKey: "checkedRevision")
            defaults.set(lastChecked, forKey: "lastTitleDBCheck")
        } catch {
            self.error = (error as? Problem)?.localizedDescription ?? "Couldn’t update from TitleDB. Check your connection or try again later."
        }
    }
}
