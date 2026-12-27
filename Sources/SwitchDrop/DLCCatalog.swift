import CryptoKit
import Foundation

/// A pinned, offline subset of TitleDB. No package identifiers leave the Mac.
struct DLCCatalog {
    struct Record {
        let title: Title
        let payloads: Set<String>
    }
    private var records = [String: Record]()
    var count: Int { records.count }
    subscript(meta: String) -> Record? { records[meta] }

    static let digest = "cada26f76c6f7a741f84712ccbfaee2f46f44787c6abcf81172bd959ee5d768c"
    static let bundled: DLCCatalog? = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "DLC", withExtension: "tsv", subdirectory: "Catalog"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? DLCCatalog(data: data, expectedDigest: digest)
    }()

    init(data: Data, expectedDigest: String) throws {
        let invalid = Problem("The DLC catalog is missing or damaged. Reinstall SwitchDrop.")
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expectedDigest,
              let text = String(data: data, encoding: .ascii) else { throw invalid }
        var seen = Set<Title>()
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard (5...20).contains(fields.count),
                  fields[1].count == 16, let id = UInt64(fields[1], radix: 16),
                  let version = UInt32(fields[2]), fields[3].count == 16,
                  let base = UInt64(fields[3], radix: 16), PackageFile.dlcBase(id) == base,
                  let content = DLCContent(cnmt: String(fields[0]), payloads: fields.dropFirst(4).map(String.init)),
                  records[content.cnmt] == nil else { throw invalid }
            let title = Title(id: id, version: version)
            guard seen.insert(title).inserted else { throw invalid }
            records[content.cnmt] = Record(title: title, payloads: content.payloads)
        }
        guard !records.isEmpty else { throw invalid }
    }
}
