import CryptoKit
import Foundation

/// A validated, offline subset of TitleDB. No package identifiers leave the Mac.
struct DLCCatalog {
    struct Record: Equatable {
        let title: Title
        let payloads: Set<String>
    }
    private var records = [String: Record]()
    var titles: [Title] { records.values.map(\.title) }
    var count: Int { records.count }
    subscript(meta: String) -> Record? { records[meta] }

    // A changed mapping for known content needs review. Reject unexpectedly
    // small results too, but allow records to disappear as versions multiply.
    func accepts(_ next: DLCCatalog) -> Bool {
        guard next.count * 10 >= count * 9 else { return false }
        let known = Dictionary(uniqueKeysWithValues: records.map { ($0.value.title, $0.key) })
        for (meta, record) in next.records {
            if let old = records[meta], old != record { return false }
            if let previous = known[record.title], previous != meta { return false }
        }
        return true
    }

    static let digest = "cada26f76c6f7a741f84712ccbfaee2f46f44787c6abcf81172bd959ee5d768c"
    static let bundled: DLCCatalog? = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        guard let url = bundle.url(forResource: "DLC", withExtension: "tsv", subdirectory: "Catalog"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? DLCCatalog(data: data, expectedDigest: digest)
    }()

    init(data: Data, expectedDigest: String) throws {
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expectedDigest else {
            throw Problem("The bundled catalog failed its integrity check.")
        }
        try self.init(validating: data)
    }

    init(validating data: Data) throws {
        let invalid = Problem("The DLC catalog is empty or malformed.")
        guard let text = String(data: data, encoding: .ascii) else { throw invalid }
        var seen = Set<UInt64>()
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard (5...20).contains(fields.count),
                  fields[1].count == 16, let id = UInt64(fields[1], radix: 16),
                  let version = UInt32(fields[2]), fields[3].count == 16,
                  let base = UInt64(fields[3], radix: 16), PackageFile.dlcBase(id) == base,
                  let content = DLCContent(cnmt: String(fields[0]), payloads: fields.dropFirst(4).map(String.init)),
                  records[content.cnmt] == nil else { throw invalid }
            let title = Title(id: id, version: version)
            guard seen.insert(id).inserted else { throw invalid }
            records[content.cnmt] = Record(title: title, payloads: content.payloads)
        }
        guard !records.isEmpty else { throw invalid }
    }
}
