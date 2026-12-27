import Foundation

struct ContentRow: Identifiable {
    enum Status: String {
        case current = "Up to date", update = "Update available", ahead = "Newer than records"
        case unknown = "Unverified", absent = "Not installed", missing = "Missing DLC"
        case local = "Matched locally"
    }

    let id: UInt64
    let game: String
    let name: String
    let installed: UInt32?
    let known: UInt32?
    let sources: [String]
    let queued: [UInt32]
    let localMatch: Bool
    let warning: Bool
    let status: Status
    var isDLC: Bool { id != id.gameID }
    var olderQueued: Bool { queued.contains { $0 < (installed ?? 0) || $0 < (known ?? 0) } }
    var update: Bool { status == .update || olderQueued }

    var detail: String {
        var lines = [game, name, id.titleHex]
        if let known { lines.append("Highest known v\(known) · " + sources.joined(separator: ", ")) }
        if localMatch { lines.append("A local package with signed headers matches the installed content IDs.") }
        if !queued.isEmpty { lines.append("Queued " + queued.map { "v\($0)" }.joined(separator: ", ")) }
        if olderQueued { lines.append("A queued revision is older than the installed or highest known version.") }
        if warning { lines.append("See the package queue for signature warnings.") }
        return lines.joined(separator: "\n")
    }
}

struct ContentReport {
    let rows: [ContentRow]

    // Catalog refreshes must never use installed or previously cached titles.
    static func queuedGames(_ entries: [Entry]) -> Set<UInt64> {
        Set(entries.compactMap { item in
            guard ![.conflict, .ambiguous, .inconsistent, .invalidContent, .unknown].contains(item.block) else { return nil }
            return (item.cnmtTitle?.id ?? item.file.declaredDLCID ?? item.file.orderingID)?.contentID?.gameID
        })
    }

    private static func games(_ inventory: Inventory?, entries: [Entry]) -> Set<UInt64> {
        var result = inventory?.baseGames ?? []
        for title in inventory?.titles ?? [] {
            if let id = title.id.contentID { result.insert(id.gameID) }
        }
        return result.union(queuedGames(entries))
    }

    init(snapshot: ContentSnapshot, inventory: Inventory?, entries: [Entry], catalog: DLCCatalog?) {
        var games = Self.games(inventory, entries: entries)
        if games.isEmpty && inventory == nil { games.formUnion(snapshot.listings.keys) }
        var installed = Versions(), metadata = Versions()
        var ids = games
        ids.formUnion((inventory?.incompleteDLC ?? []).filter { PackageFile.dlcBase($0) != nil })
        for title in inventory?.titles ?? [] {
            guard let id = title.id.contentID else { continue }
            ids.insert(id)
            installed[id] = max(installed[id] ?? 0, title.version)
        }
        for game in games {
            if let listing = snapshot.listings[game] { ids.formUnion(listing.dlc.keys) }
        }
        // An offline identity record can corroborate an observed title but
        // does not establish that the store offers it for this edition.
        for title in catalog?.titles ?? [] where games.contains(title.id.gameID) {
            metadata[title.id] = max(metadata[title.id] ?? 0, title.version)
        }
        var names = [UInt64: String]()
        var queued = [UInt64: Set<UInt32>]()
        var warnings = Set<UInt64>(), matches = Set<UInt64>()
        for item in entries {
            let file = item.file
            guard ![.conflict, .ambiguous, .inconsistent, .invalidContent, .unknown].contains(item.block),
                  let id = (item.cnmtTitle?.id ?? file.declaredDLCID ?? file.orderingID)?.contentID else { continue }
            ids.insert(id)
            names[id] = item.displayName
            if let title = item.cnmtTitle ?? file.title, title.id.contentID == id,
               title.id != id.gameID || installed[id] == nil {
                queued[id, default: []].insert(title.version)
            }
            if item.signatureWarning != nil { warnings.insert(id) }
            if let content = file.signedMetadata,
               let match = inventory?.identify(content), match.id == id, match.id == file.declaredDLCID, match.version == installed[id],
               file.title == nil || file.title == match {
                matches.insert(id)
            }
        }

        var rows = [ContentRow]()
        for id in ids {
            let listing = snapshot.listings[id.gameID]
            let game = [inventory?.names[id.gameID], listing?.name, names[id.gameID]]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? id.gameID.titleHex
            let dlc = id != id.gameID
            let name = dlc ? listing?.dlc[id] ?? names[id] ?? "DLC \(id.titleHex)" : game
            var evidence = [String: UInt32]()
            for source in VersionSource.allCases {
                evidence[source.rawValue] = snapshot.feeds[source]?.versions[id]
            }
            evidence["TitleDB CNMT"] = metadata[id]
            let known = evidence.values.max()
            let sources = evidence.filter { $0.value == known }.keys.sorted()
            let current = installed[id]
            let status: ContentRow.Status
            if let current {
                if let known {
                    if current < known { status = .update }
                    else if current == known { status = .current }
                    else { status = matches.contains(id) ? .local : .ahead }
                } else { status = matches.contains(id) ? .local : .unknown }
            } else if inventory?.incompleteDLC.contains(id) == false && inventory?.match(Title(id: id, version: 0)) == false {
                status = dlc ? .missing : .absent
            } else { status = .unknown }
            rows.append(ContentRow(id: id, game: game, name: name, installed: current, known: known,
                                   sources: sources, queued: (queued[id] ?? []).sorted(),
                                   localMatch: matches.contains(id), warning: warnings.contains(id), status: status))
        }
        self.rows = rows.sorted {
            if $0.game == $1.game { return $0.id < $1.id }
            return $0.game.localizedStandardCompare($1.game) == .orderedAscending
        }
    }
}
