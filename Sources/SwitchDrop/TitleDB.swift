import CryptoKit
import Foundation

/// Identifies both inputs of one immutable TitleDB tree. The snapshot shipped
/// with SwitchDrop also has a separately pinned SHA-256 in DLCCatalog.
struct CatalogSource: Codable, Equatable {
    let revision: String
    let published: Date
    let cnmts: String
    let ncas: String

    static let bundled = Self(
        revision: "78681d452e2002a9911b3ca6b4caddb4e25febcd",
        published: ISO8601DateFormatter().date(from: "2026-12-26T23:25:49Z")!,
        cnmts: "d5f9eafe1fa10408c527b67c5768fa7379a6b5d5",
        ncas: "58fa07dc410d22d6e7eec16e9e4ce7ac5cefaad5")

    static func valid(_ sha: String) -> Bool {
        sha.wholeMatch(of: #/[0-9a-f]{40}/#) != nil
    }
}

struct TitleDB {
    typealias Fetch = (URL, Int) async throws -> Data
    let fetch: Fetch

    private struct Commit: Decodable {
        struct Info: Decodable {
            struct Committer: Decodable { let date: Date }
            struct Tree: Decodable { let sha: String }
            let committer: Committer
            let tree: Tree
        }
        let sha: String
        let commit: Info
    }

    private struct Tree: Decodable {
        struct File: Decodable {
            let path, type, sha: String
            let size: Int?
        }
        let sha: String
        let truncated: Bool
        let tree: [File]
    }

    // GitHub's tree uses Git blob identifiers. HTTPS authenticates the source.
    static func blobID(_ data: Data) -> String {
        var hash = Insecure.SHA1()
        hash.update(data: Data("blob \(data.count)\0".utf8))
        hash.update(data: data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func latest(after current: CatalogSource?, now: Date) async throws -> CatalogSnapshot? {
        let api = "https://api.github.com/repos/blawar/titledb"
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let invalid = Problem("TitleDB returned inconsistent metadata.")
        let head = try await fetch(URL(string: "\(api)/commits?sha=master&per_page=1")!, 1 << 20)
        guard let commit = try decoder.decode([Commit].self, from: head).first,
              CatalogSource.valid(commit.sha), CatalogSource.valid(commit.commit.tree.sha) else { throw invalid }
        if commit.sha == current?.revision { return nil }
        let date = commit.commit.committer.date
        guard date >= (current ?? .bundled).published, date <= now.addingTimeInterval(3600) else {
            throw Problem("Unexpected TitleDB revision date. Check your Mac’s clock.")
        }
        let treeID = commit.commit.tree.sha
        let listing = try await fetch(URL(string: "\(api)/git/trees/\(treeID)")!, 2 << 20)
        let tree = try decoder.decode(Tree.self, from: listing)
        guard tree.sha == treeID, !tree.truncated else { throw invalid }

        func file(_ path: String) throws -> Tree.File {
            let matches = tree.tree.filter { $0.path == path }
            guard matches.count == 1, let item = matches.first, item.type == "blob",
                  CatalogSource.valid(item.sha), let size = item.size,
                  (1...(128 << 20)).contains(size) else { throw invalid }
            return item
        }
        guard try file("LICENSE").sha == "94adbef386321cb78c2d526c19b17678491aa350" else {
            throw Problem("The TitleDB license changed. Check for a newer SwitchDrop release.")
        }
        let cnmts = try file("cnmts.json"), ncas = try file("ncas.json")
        if cnmts.sha == current?.cnmts && ncas.sha == current?.ncas { return nil }

        func download(_ item: Tree.File) async throws -> Data {
            try Task.checkCancellation()
            let url = URL(string: "https://raw.githubusercontent.com/blawar/titledb/\(commit.sha)/\(item.path)")!
            guard let size = item.size else { throw invalid }
            let data = try await fetch(url, size)
            guard data.count == size, Self.blobID(data) == item.sha else { throw invalid }
            return data
        }
        let source = CatalogSource(revision: commit.sha, published: date, cnmts: cnmts.sha, ncas: ncas.sha)
        let archives = try await download(ncas)
        let metadata = try await download(cnmts)
        try Task.checkCancellation()
        return try CatalogSnapshot(source: source, data: Self.compile(cnmts: metadata, ncas: archives))
    }

    private struct Archive: Decodable {
        let titleId: String
        let contentType, size: Int
    }

    private struct Metadata: Decodable {
        struct Content: Decodable { let ncaId: String; let type: Int }
        struct Meta: Decodable {}
        struct Version: Decodable {
            let value: String
            init(from decoder: Decoder) throws {
                let single = try decoder.singleValueContainer()
                if let string = try? single.decode(String.self) { value = string }
                else { value = String(try single.decode(Int64.self)) }
            }
        }
        let titleId: String
        let version: Version
        let titleType: Int
        let otherApplicationId: String?
        let contentEntries: [Content]
        let metaEntries: [Meta]
    }

    /// Keep these eligibility rules in sync with Scripts/catalog.py. A title
    /// with multiple versions cannot be joined to the unversioned NCA index.
    static func compile(cnmts: Data, ncas: Data) throws -> Data {
        let decoder = JSONDecoder()
        let files = try decoder.decode([String: Archive].self, from: ncas)
        var metas = [String: [String]]()
        for (id, file) in files where file.contentType == 1 {
            metas[file.titleId.lowercased(), default: []].append(id)
        }
        try Task.checkCancellation()
        let titles = try decoder.decode([String: [String: Metadata]].self, from: cnmts)
        var rows = ""
        for tid in titles.keys.sorted() {
            try Task.checkCancellation()
            guard let versions = titles[tid], versions.count == 1, let (version, row) = versions.first,
                  row.titleType == 130, row.titleId.lowercased() == tid, row.metaEntries.isEmpty,
                  row.version.value == version, UInt32(version) != nil,
                  tid.wholeMatch(of: #/0100[0-9a-f]{12}/#) != nil,
                  let id = UInt64(tid, radix: 16), let base = PackageFile.dlcBase(id),
                  let metaIDs = metas[tid], metaIDs.count == 1, let meta = metaIDs.first,
                  let parent = row.otherApplicationId?.lowercased(), String(format: "%016llx", base) == parent,
                  (1...16).contains(row.contentEntries.count), row.contentEntries.allSatisfy({ $0.type == 2 })
            else { continue }
            let payloads = row.contentEntries.map(\.ncaId)
            guard Set(payloads).count == payloads.count, !payloads.contains(meta),
                  payloads.allSatisfy({ files[$0]?.contentType == 5 && files[$0]?.titleId.lowercased() == tid })
            else { continue }
            guard ([meta] + payloads).allSatisfy({ (files[$0]?.size ?? 0) > 0 }) else {
                throw Problem("Invalid TitleDB archive size.")
            }
            rows += ([meta, tid, version, parent] + payloads.sorted()).joined(separator: "\t") + "\n"
        }
        return Data(rows.utf8)
    }
}

/// Download to temporary files with hard limits on the decoded bodies. Never
/// follow redirects or share credentials, cookies or the console session.
final class CatalogDownload: NSObject, URLSessionDownloadDelegate {
    private let limit: Int
    private init(limit: Int) { self.limit = limit }

    static func fetch(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("SwitchDrop-Catalog", forHTTPHeaderField: "User-Agent")
        return try await response(request, limit: limit).0
    }

    static func response(_ request: URLRequest, limit: Int, redirect: Bool = false) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 180
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (temp, response) = try await session.download(for: request, delegate: CatalogDownload(limit: limit))
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse, (redirect ? [301,302,303,307,308].contains(http.statusCode) : http.statusCode == 200),
              http.url == request.url,
              let size = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw Problem("The metadata service returned an unexpected response.")
        }
        return (try Data(contentsOf: temp, options: .mappedIfSafe), http)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit { downloadTask.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}
