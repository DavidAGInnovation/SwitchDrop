import CryptoKit
import Foundation

/// Public US product metadata. The anonymous storefront session is scoped
/// to this refresh and never shared with the paired inventory connection.
struct Storefront {
    struct Listing: Codable {
        let name: String
        let dlc: [UInt64: String]
        let checked: Date
    }

    private struct Product: Decodable {
        struct Variation: Decodable { let product: Product? }
        struct Details: Decodable {
            struct Right: Decodable { let titleId: String? }
            struct ROM: Decodable { let platform: String?, totalRomSize: String? }
            let rights: [Right]?, romSizes: [ROM]?
        }
        struct Code: Decodable { let code: String? }
        let name: String, nsuid: String?, applicationId: String?, isUpgrade: Bool?
        let softwareDetails: Details?, platforms: [Code]?, platform: Code?, dlcType: Code?
        let downloadableContents: [Product]?, softwareContents: [Product]?, variations: [Variation]?

        var ids: Set<UInt64> {
            let raw = [applicationId] + (softwareDetails?.rights?.map(\.titleId) ?? [])
            return Set(raw.compactMap { text in
                guard let text, text.count == 16 else { return nil }
                return UInt64(text, radix: 16)
            })
        }
        var switch2Only: Bool {
            let roms = softwareDetails?.romSizes?.filter { $0.totalRomSize != nil }.compactMap(\.platform) ?? []
            let codes = Set(roms.isEmpty ? (platforms?.compactMap(\.code) ?? []) + [platform?.code].compactMap { $0 } : roms)
            return name.firstMatch(of: #/(?i)Switch[\s™®]*2\b/#) != nil ||
                (!codes.isDisjoint(with: ["BEE", "NINTENDO_SWITCH_2"]) && codes.isDisjoint(with: ["HAC", "NINTENDO_SWITCH"]))
        }
    }

    private static let invalid = Problem("Incomplete Nintendo eShop response.")
    private let guest: String
    private struct Response: Decodable {
        struct Body: Decodable {
            struct Session: Decodable { let customerToken: String }
            let tokens: Session?, product: Product?
        }
        struct Issue: Decodable {}
        let data: Body?
        let errors: [Issue]?
    }

    private static func graph(_ query: String, operation: String, variables: [String: String], guest: String? = nil) async throws -> Response.Body {
        var request = URLRequest(url: URL(string: "https://graph.nintendo.com/")!)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = [
            "User-Agent": "Mozilla/5.0 (SwitchDrop)", "Accept": "application/json",
            "Content-Type": "application/json", "locale": "en-US", "x-nintendo-graph": "true",
            "apollographql-client-name": "ncom", "apollographql-client-version": "1.0.0",
            "Origin": "https://www.nintendo.com", "Referer": "https://www.nintendo.com/"
        ]
        request.setValue(guest, forHTTPHeaderField: "x-customer-token")
        let digest = SHA256.hash(data: Data(query.utf8)).map { String(format: "%02x", $0) }.joined()
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query, "operationName": operation, "variables": variables,
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": digest]]
        ] as [String: Any])
        let data = try await CatalogDownload.response(request, limit: 8 << 20).0
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.errors?.isEmpty != false, let body = response.data else { throw invalid }
        return body
    }

    init() async throws {
        let response = try await Self.graph(Self.guestQuery, operation: "GenerateGuestTokens", variables: [:])
        guard let token = response.tokens?.customerToken, !token.isEmpty else { throw Self.invalid }
        guest = token
    }

    private func product(_ id: String) async throws -> Product {
        guard id.wholeMatch(of: #/[0-9]{14}/#) != nil else { throw Self.invalid }
        let data = try await Self.graph(Self.productQuery, operation: "GameDlcCatalog", variables: ["nsuid": id], guest: guest)
        guard let item = data.product, item.nsuid == id else { throw Self.invalid }
        return item
    }

    static func resolve(_ location: String) throws -> String {
        guard let url = URLComponents(string: location), url.scheme == "https",
              url.port == nil, url.user == nil, url.password == nil else { throw invalid }
        if url.host == "www.nintendo.com",
           url.queryItems?.filter({ $0.name == "c" }).map(\.value) == ["US"],
           let match = url.path.wholeMatch(of: #/\/pos-redirect\/(7001[0-9]{10})/#) { return String(match.1) }
        if url.host == "ec.nintendo.com",
           let match = url.path.wholeMatch(of: #/\/US\/[a-z]{2}\/titles\/(7001[0-9]{10})/#) { return String(match.1) }
        throw invalid
    }

    func listing(_ game: UInt64) async throws -> Listing {
        var request = URLRequest(url: URL(string: "https://ec.nintendo.com/apps/\(game.titleHex)/US")!)
        request.setValue("Mozilla/5.0 (SwitchDrop)", forHTTPHeaderField: "User-Agent")
        let response = try await CatalogDownload.response(request, limit: 1 << 20, redirect: true).1
        let id = try Self.resolve(response.value(forHTTPHeaderField: "Location") ?? "")
        let root = try await product(id)
        guard root.ids.contains(game), var pending = root.downloadableContents, !root.name.isEmpty else { throw Self.invalid }
        pending += root.variations?.compactMap(\.product).filter { $0.isUpgrade == true } ?? []
        var visited = Set<String>()
        var names = [UInt64: String]()
        while var item = pending.popLast() {
            if item.switch2Only { continue }
            guard let nsuid = item.nsuid else { throw Self.invalid }
            if !visited.insert(nsuid).inserted { continue }
            guard visited.count <= 2000 else { throw Self.invalid }
            let bundle = item.dlcType?.code == "BUNDLE"
            if bundle && item.softwareContents == nil {
                item = try await product(nsuid)
                guard item.softwareContents != nil else { throw Self.invalid }
            }
            pending += item.softwareContents ?? []
            for tid in item.ids where PackageFile.dlcBase(tid) == game {
                if !bundle || names[tid] == nil { names[tid] = item.name }
            }
        }
        return Listing(name: root.name, dlc: names, checked: Date())
    }

    private static let guestQuery = """
    mutation GenerateGuestTokens {
      tokens: generateGuestTokens(input: {}) { customerToken }
    }
    """
    private static let productQuery = """
    query GameDlcCatalog($nsuid: String!) {
      product(input: {nsuid: $nsuid}) {
        ...CatalogProduct
        downloadableContents {
          ...CatalogProduct
          softwareContents { ...CatalogProduct }
        }
        variations { product { ...CatalogProduct } }
        softwareContents { ...CatalogProduct }
      }
    }
    fragment CatalogProduct on Product {
      name nsuid applicationId urlKey isUpgrade
      dlcType { code }
      platform { code }
      platforms { code }
      softwareDetails {
        rights { titleId }
        romSizes { totalRomSize platform }
      }
    }
    """
}
