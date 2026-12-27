import Foundation
import Security
import CryptoKit

private final class PinnedConnection: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let host: String
    let address: String
    let fingerprint: String
    init(host: String, address: String, fingerprint: String) {
        self.host = host
        self.address = address
        self.fingerprint = fingerprint
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == address, let trust = space.serverTrust,
              let certs = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = certs.first,
              SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map({ String(format: "%02x", $0) }).joined() == fingerprint,
              // The paired device uses a self-issued CA identity. Require an exact
              // leaf pin and configured device name, then check local X.509 validity.
              (SecCertificateCopySubjectSummary(leaf) as String?)?.lowercased() == host,
              SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// Own the session for one inventory and its optional mid-transfer check.
// The latter must use the same endpoint, token and certificate pin.
private final class InventorySession: Sendable {
    let session: URLSession
    init(_ session: URLSession) { self.session = session }
    deinit { session.invalidateAndCancel() }
}

struct Inventory {
    typealias GameReader = @Sendable () async throws -> Set<UInt64>
    private(set) var gameReader: GameReader?

    // Display snapshots must not keep the paired transfer session alive.
    var displaySnapshot: Inventory {
        var copy = self
        copy.gameReader = nil
        return copy
    }

    func confirmingGames(_ games: Set<UInt64>) -> Inventory {
        var result = self
        result.baseGames = games
        result.incomplete.remove(.games)
        return result
    }

    private struct Pair: Decodable {
        let hostname: String, port: Int, token_file: String, certificate_sha256: String
    }
    private struct Game: Decodable {
        let name: String?
        let title_id: String, base_version: UInt32, has_patch: Bool, patch_version: UInt32
    }
    private struct AddOn: Decodable {
        let title_id: String, version: UInt32, complete: Bool
        let cnmt_content_id: String?
        let payload_content_ids: [String]?
    }
    private struct Registration: Hashable {
        let title: Title
        let payloads: Set<String>
    }
    private struct Exclusion: Decodable {
        let title_id: String, reason: String
    }
    private struct Page: Decodable {
        let excluded: [Exclusion]?
        let next: Int, complete: Bool
        let titles: [Game]?, dlcs: [AddOn]?, snapshot: String?, total: Int?, available: Bool?
    }
    struct Settings: Decodable {
        let enabled: Bool, sphaira_active: Bool?
    }
    static let profile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/switch-control/identity-free/config.json")
    static var paired: Bool { FileManager.default.fileExists(atPath: profile.path) }
    var titles = Set<Title>()
    // Only application rows count. A DLC or patch alone cannot satisfy this check.
    private(set) var baseGames = Set<UInt64>()
    private(set) var incompleteDLC = Set<UInt64>()
    private(set) var names = [UInt64: String]()
    private var registrations = [String: Set<Registration>]()

    func identify(_ content: DLCContent) -> Title? {
        guard incomplete.isDisjoint(with: [.sd, .internalDLC]),
              let candidates = registrations[content.cnmt], candidates.count == 1,
              let entry = candidates.first, entry.payloads == content.payloads else { return nil }
        return entry.title
    }

    // A public catalog must never override conflicting evidence on this console.
    func contradicts(_ content: DLCContent, title: Title) -> Bool {
        let expected = Registration(title: title, payloads: content.payloads)
        if let candidates = registrations[content.cnmt], candidates != [expected] { return true }
        return registrations.contains { meta, candidates in
            meta != content.cnmt && candidates.contains { $0.title == title }
        }
    }

    var usbReleased = false
    private(set) var incomplete = Set<Source>()

    enum Source: String, CaseIterable {
        case games = "games and updates"
        case sd = "SD card DLC"
        case internalDLC = "internal DLC"

        var endpoint: String {
            switch self {
            case .games: return "titles?"
            case .sd: return "dlcs?storage=sd&"
            case .internalDLC: return "dlcs?storage=internal&"
            }
        }
    }

    // Absence is meaningful only if every relevant source returned a complete list.
    func match(_ title: Title) -> Bool? {
        if titles.contains(title) { return true }
        let isDLC = title.id & 0x1fff >= 0x1000
        let unknown = isDLC ? !incomplete.isDisjoint(with: [.sd, .internalDLC]) : incomplete.contains(.games)
        return unknown ? nil : false
    }

    var warning: String {
        if incomplete == [.games] { return "Game list incomplete. DLC checked separately." }
        let sources = Source.allCases.filter { incomplete.contains($0) }.map(\.rawValue)
        return sources.isEmpty ? "" : "Incomplete inventory for " + sources.joined(separator: ", ") + "."
    }

    static func fetch() async throws -> Inventory {
        let pair = try JSONDecoder().decode(Pair.self, from: Data(contentsOf: profile))
        let host = pair.hostname.lowercased()
        let token = try String(contentsOfFile: pair.token_file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard host.hasSuffix(".local"), !token.isEmpty, (1...65535).contains(pair.port),
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }) else {
            throw Problem("Check the local Switch Control pairing.")
        }
        // Switch Control advertises an IPv4 service over mDNS. Resolve that
        // family explicitly and use the same endpoint for every inventory page.
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var response: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &response) == 0, let head = response else {
            throw Problem("Check Wi-Fi and allow Local Network access for SwitchDrop.")
        }
        defer { freeaddrinfo(head) }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard getnameinfo(head.pointee.ai_addr, head.pointee.ai_addrlen, &buffer,
                          socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else {
            throw Problem("Couldn’t locate the paired Switch.")
        }
        let address = String(cString: buffer)
        let pin = PinnedConnection(host: host, address: address, fingerprint: pair.certificate_sha256.lowercased())
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        let owner = InventorySession(URLSession(configuration: config, delegate: pin, delegateQueue: nil))
        let read: @Sendable (String) async throws -> Data = { path in
            try Task.checkCancellation()
            guard let url = URL(string: "https://\(address):\(pair.port)/\(path)"), url.host == address else {
                throw Problem("Invalid Switch Control address.")
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await owner.session.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw Problem("Switch Control couldn’t read the inventory.")
            }
            return data
        }
        var result = try await collect(read: read)
        result.gameReader = {
            let listing = try await load(.games, read: read)
            guard listing.complete else { throw Problem("The game list is incomplete.") }
            return listing.baseGames
        }
        return result
    }

    static func collect(read: (String) async throws -> Data) async throws -> Inventory {
        var result = Inventory()
        // USB handoff is a separate capability and is never required for title checks.
        if let data = try? await read("settings/usb"),
           let settings = try? JSONDecoder().decode(Settings.self, from: data) {
            result.usbReleased = !settings.enabled && settings.sphaira_active == true
        }
        var firstFailure: Error?
        var readable = false
        for source in Source.allCases {
            try Task.checkCancellation()
            do {
                let listing = try await load(source, read: read)
                result.incompleteDLC.formUnion(listing.incompleteDLC)
                result.titles.formUnion(listing.titles)
                result.registrations.merge(listing.registrations) { $0.union($1) }
                if source == .games {
                    result.baseGames = listing.baseGames
                    result.names = listing.names
                }
                if !listing.complete { result.incomplete.insert(source) }
                readable = true
            } catch {
                try Task.checkCancellation()
                if error is URLError {
                    guard readable else { throw error }
                    // Keep the sources that have already completed, but make no
                    // further requests over a failed connection.
                    for pending in Source.allCases.drop(while: { $0 != source }) {
                        result.incomplete.insert(pending)
                    }
                    break
                }
                if firstFailure == nil { firstFailure = error }
                result.incomplete.insert(source)
            }
        }
        if !readable, let firstFailure { throw firstFailure }
        return result
    }

    private static func load(_ source: Source, read: (String) async throws -> Data) async throws
        -> (titles: Set<Title>, baseGames: Set<UInt64>, registrations: [String: Set<Registration>], complete: Bool, names: [UInt64: String], incompleteDLC: Set<UInt64>) {
        var registrations = [String: Set<Registration>]()
        var baseGames = Set<UInt64>()
        var titles = Set<Title>()
        var incompleteDLC = Set<UInt64>()
        var names = [UInt64: String]()
        var cursor = 0, snapshot: String?, total: Int?
        var complete = true
        let invalid = Problem("Switch Control returned an inconsistent inventory.")
        while true {
            let data = try await read(source.endpoint + "cursor=\(cursor)")
            let page = try JSONDecoder().decode(Page.self, from: data)
            guard page.next == -1 || (page.next > cursor && page.next <= 100000) else { throw invalid }
            if source == .games {
                // Switch Control skips application records without base metadata.
                // Its cursor counts scanned records, including the ones it omitted.
                guard let games = page.titles else { throw invalid }
                let excluded = page.excluded ?? []
                let scanned = games.count + excluded.count
                guard scanned <= 16 else { throw invalid }
                for entry in excluded {
                    guard UInt64(entry.title_id, radix: 16) != nil else { throw invalid }
                    if !["dlc_only", "patch_only", "patch_and_dlc_only"].contains(entry.reason) {
                        complete = false
                    }
                }
                if !page.complete { complete = false }
                if page.next != -1 {
                    guard page.next == cursor + 16, !page.complete || scanned == 16 else { throw invalid }
                }
                for game in games {
                    guard game.title_id.count == 16, let base = UInt64(game.title_id, radix: 16), base <= .max - 0x800 else { throw invalid }
                    baseGames.insert(base)
                    names[base] = game.name
                    titles.insert(Title(id: base, version: game.base_version))
                    if game.has_patch { titles.insert(Title(id: base + 0x800, version: game.patch_version)) }
                }
            } else {
                // Commit each storage only after its full, consistent snapshot has arrived.
                guard page.complete, page.available == true, let rows = page.dlcs,
                      let digest = page.snapshot, !digest.isEmpty, let count = page.total,
                      snapshot == nil || snapshot == digest, total == nil || total == count,
                      cursor + rows.count <= count else { throw invalid }
                snapshot = digest
                total = count
                for item in rows {
                    guard let id = UInt64(item.title_id, radix: 16) else { throw invalid }
                    guard item.complete else { incompleteDLC.insert(id); continue }
                    let title = Title(id: id, version: item.version)
                    titles.insert(title)
                    if PackageFile.dlcBase(id) != nil, let meta = item.cnmt_content_id,
                       let payloads = item.payload_content_ids,
                       let content = DLCContent(cnmt: meta, payloads: payloads) {
                        registrations[content.cnmt, default: []].insert(
                            Registration(title: title, payloads: content.payloads))
                    }
                }
                if page.next == -1 {
                    guard cursor + rows.count == count else { throw invalid }
                } else {
                    guard page.next == cursor + rows.count, page.next < count else { throw invalid }
                }
            }
            if page.next == -1 { return (titles, baseGames, registrations, complete, names, incompleteDLC) }
            cursor = page.next
        }
    }
}
