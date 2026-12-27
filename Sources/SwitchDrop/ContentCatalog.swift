import Combine
import CryptoKit
import Foundation

struct ContentSnapshot: Codable {
    struct Feed: Codable {
        let checked: Date
        let versions: Versions
    }
    var feeds = [VersionSource: Feed]()
    var listings = [UInt64: Storefront.Listing]()
    var sceneGames = Set<UInt64>()
    var failures = [String]()
    var attempted: Date?

    static func due(_ date: Date?, now: Date = Date()) -> Bool {
        guard let date else { return true }
        return !(0..<86400).contains(now.timeIntervalSince(date))
    }

    static func load(_ url: URL) -> Self {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (33...64 << 20).contains(size), let bytes = try? Data(contentsOf: url),
              bytes.count == size, SHA256.hash(data: bytes.dropFirst(32)).elementsEqual(bytes.prefix(32)),
              let value = try? JSONDecoder().decode(Self.self, from: bytes.dropFirst(32)) else { return Self() }
        return value
    }

    func save(_ url: URL) throws {
        let bytes = try JSONEncoder().encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (Data(SHA256.hash(data: bytes)) + bytes).write(to: url, options: .atomic)
    }

    mutating func accept(_ source: VersionSource, _ result: Versions?) {
        guard var versions = result,
              source == .scene || (!versions.isEmpty && versions.count * 10 >= (feeds[source]?.versions.count ?? 0) * 9)
        else { failures.append(source.rawValue); return }
        // Recent release pages rotate. Keep older observations for these games.
        if source == .scene, let old = feeds[source] {
            versions.merge(old.versions, uniquingKeysWith: max)
        }
        feeds[source] = Feed(checked: Date(), versions: versions)
    }

    func refreshed(games: Set<UInt64>, store: Bool, force: Bool) async -> Self {
        var next = self
        let bulk = force || Self.due(attempted)
        if bulk {
            next.failures = []
            next.attempted = Date()
        }
        await withTaskGroup(of: (VersionSource, Versions?).self) { group in
            for source in VersionSource.allCases {
                if source == .scene {
                    guard !games.isEmpty && (bulk || !games.isSubset(of: sceneGames) || Self.due(feeds[source]?.checked)) else { continue }
                    next.failures.removeAll { $0 == source.rawValue }
                } else if !bulk { continue }
                group.addTask { (source, try? await source.read(games: games)) }
            }
            for await (source, versions) in group {
                next.accept(source, versions)
                if source == .scene, versions != nil { next.sceneGames = games }
            }
        }
        let needed = games.filter { force || Self.due(listings[$0]?.checked) }
        if store && !needed.isEmpty {
            next.failures.removeAll { $0.hasPrefix("Nintendo") }
            var missing = 0
            if let client = try? await Storefront() {
                for game in needed.sorted() {
                    guard !Task.isCancelled else { return self }
                    do { next.listings[game] = try await client.listing(game) }
                    catch { missing += 1 }
                }
            } else { missing = needed.count }
            if missing > 0 { next.failures.append("Nintendo eShop (\(missing))") }
        }
        return next
    }
}

@MainActor final class ContentCatalog: ObservableObject {
    @Published private(set) var snapshot = ContentSnapshot()
    @Published private(set) var checking = false
    @Published private(set) var saveFailed = false
    @Published var storefront = UserDefaults.standard.bool(forKey: "includeUSStore") {
        didSet { UserDefaults.standard.set(storefront, forKey: "includeUSStore") }
    }
    private let cache = URL.applicationSupportDirectory.appending(path: "SwitchDrop/Content-v1.cache")
    private var loaded = false
    private var operation: Task<Void, Never>?
    private var scope = Set<UInt64>()

    func refresh(games: Set<UInt64>? = nil, force: Bool = false, online: Bool = true) async {
        while let operation { await operation.value }
        if let games { scope = games }
        checking = true
        let task = Task {
            defer { checking = false; operation = nil }
            if !loaded {
                snapshot = await Task.detached(priority: .utility) { [cache] in ContentSnapshot.load(cache) }.value
                loaded = true
            }
            guard online else { return }
            let needsScene = !scope.isEmpty && (!scope.isSubset(of: snapshot.sceneGames) || ContentSnapshot.due(snapshot.feeds[.scene]?.checked))
            let needsStore = storefront && scope.contains { ContentSnapshot.due(snapshot.listings[$0]?.checked) }
            guard force || ContentSnapshot.due(snapshot.attempted) || needsScene || needsStore else { return }
            let next = await snapshot.refreshed(games: scope, store: storefront, force: force)
            snapshot = next
            saveFailed = await Task.detached(priority: .utility) { [cache] in
                do { try next.save(cache); return false }
                catch { return true }
            }.value
        }
        operation = task
        await task.value
    }

    func monitor(automatic: Bool) async {
        await refresh(online: automatic)
        while automatic && !Task.isCancelled {
            let age = Date().timeIntervalSince(snapshot.attempted ?? Date())
            let delay = age < 0 || age >= 86400 ? 86400 : 86400 - age
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            await refresh()
        }
    }
}
