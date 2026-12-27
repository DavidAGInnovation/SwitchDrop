import Foundation

typealias Versions = [UInt64: UInt32]

extension UInt64 {
    var titleHex: String { String(format: "%016llX", self) }
    var gameID: UInt64 { self & ~UInt64(0x1fff) }

    // Only application and patch records share a revision history. Some DLC
    // IDs also have bit 0x800 set and must retain it.
    var contentID: UInt64? {
        guard self >> 48 == 0x0100 else { return nil }
        switch self & 0x1fff {
        case 0, 0x800: return gameID
        case 0x1000...: return self
        default: return nil
        }
    }
}

enum VersionSource: String, Codable, CaseIterable {
    case titleDB = "TitleDB", ghost = "Ghost Land", nx = "nx-versions", scene = "scene.cat"

    private static let invalid = Problem("Invalid version list.")

    static func pipe(_ data: Data, header: Bool) throws -> Versions {
        guard let text = String(data: data, encoding: .utf8) else { throw invalid }
        var lines = text.split(whereSeparator: \.isNewline)[...]
        if header && lines.popFirst() != "id|version" { throw invalid }
        var result = Versions()
        for line in lines {
            let pair = line.split(separator: "|", omittingEmptySubsequences: false)
            guard pair.count == 2, pair[0].count == 16, pair[0].allSatisfy(\.isHexDigit),
                  let id = UInt64(pair[0], radix: 16), pair[1].count <= 10,
                  pair[1].allSatisfy(\.isNumber), let version = UInt32(pair[1]) else { throw invalid }
            guard id != id.gameID, let key = id.contentID else { continue }
            result[key] = max(result[key] ?? 0, version)
        }
        guard !result.isEmpty else { throw invalid }
        return result
    }

    static func histories(_ data: Data) throws -> Versions {
        let histories = try JSONDecoder().decode([String: [String: String?]].self, from: data)
        var result = Versions()
        for (raw, records) in histories {
            guard raw.count == 16, let id = UInt64(raw, radix: 16) else { throw invalid }
            guard let key = id.contentID else { continue }
            for number in records.keys {
                guard let version = UInt32(number) else { throw invalid }
                result[key] = max(result[key] ?? 0, version)
            }
        }
        guard !result.isEmpty else { throw invalid }
        return result
    }

    static func releases(_ html: String, games: Set<UInt64>) throws -> [(String, UInt64)] {
        let markers = html.matches(of: #/id="release-([0-9]{1,10})"/#)
        guard !markers.isEmpty else { throw invalid }
        var result = [(String, UInt64)]()
        for (i, marker) in markers.enumerated() {
            let end = i + 1 < markers.count ? markers[i+1].range.lowerBound : html.endIndex
            let card = html[marker.range.upperBound..<end]
            guard card.firstMatch(of: #/(?i)release-name" title="[^"]{1,300}_Update[_"]/#) != nil,
                  let match = card.firstMatch(of: #/api\.nlib\.cc\/nx\/([0-9a-fA-F]{16})\//#),
                  let game = UInt64(match.1, radix: 16), games.contains(game) else { continue }
            result.append((String(marker.1), game))
        }
        return result
    }

    static func patch(_ html: String, game: UInt64) -> UInt32? {
        guard let pre = html.firstMatch(of: #/(?is)<pre\b[^>]*>(.*?)<\/pre>/#),
              let tid = pre.1.firstMatch(of: #/\bTitle ID\s*:\s*([0-9A-Fa-f]{16})\b/#),
              UInt64(tid.1, radix: 16) == game | 0x800,
              let tag = pre.1.firstMatch(of: #/\bUpdate Notes\s*:[^\r\n]*?\(v([0-9]{1,10})\)/#),
              let version = UInt32(tag.1), version > 0 else { return nil }
        return version
    }

    func read(games: Set<UInt64>) async throws -> Versions {
        func get(_ url: String, mb: Int = 8) async throws -> Data {
            var request = URLRequest(url: URL(string: url)!)
            request.setValue(self == .scene ? "Mozilla/5.0 (SwitchDrop)" : "Switch-Version-Checker/1.0",
                             forHTTPHeaderField: "User-Agent")
            return try await CatalogDownload.response(request, limit: mb << 20).0
        }
        switch self {
        case .titleDB:
            return try await Self.histories(get("https://raw.githubusercontent.com/blawar/titledb/master/versions.json", mb: 32))
        case .ghost:
            return try await Self.pipe(get("https://data.ghostland.at/nx/owned.txt"), header: false)
        case .nx:
            return try await Self.pipe(get("https://raw.githubusercontent.com/16BitWonder/nx-versions/master/versions.txt"), header: true)
        case .scene:
            var result = Versions()
            for suffix in ["", "&p=2"] {
                let page = try await get("https://scene.cat/?cat=nsw" + suffix)
                let html = String(decoding: page, as: UTF8.self)
                for (number, game) in try Self.releases(html, games: games) {
                    let nfo = try await get("https://scene.cat/nfo/\(number)", mb: 1)
                    if let version = Self.patch(String(decoding: nfo, as: UTF8.self), game: game) {
                        result[game] = max(result[game] ?? 0, version)
                    }
                }
                if html.matches(of: #/id="release-[0-9]+"/#).count < 30 { break }
            }
            return result
        }
    }
}
