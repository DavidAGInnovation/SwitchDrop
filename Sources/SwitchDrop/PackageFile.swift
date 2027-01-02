import CryptoKit
import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

extension Data {
    func little<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
}

struct Title: Hashable {
    let id: UInt64
    let version: UInt32

    init(id: UInt64, version: UInt32) {
        self.id = id
        self.version = version
    }

    static let idTag = #/(?i)\[([0-9a-f]{16})\]/#

    init?(filename: String) {
        let ids = filename.matches(of: Self.idTag)
        let versions = filename.matches(of: #/(?i)\[v([0-9]+)\]/#)
        // Allow region tags such as [US] without pairing unrelated IDs and versions.
        guard ids.count == 1, let tag = ids.first, let id = UInt64(tag.1, radix: 16),
              versions.count == 1, let revision = versions.first, let version = UInt32(revision.1),
              tag.range.upperBound <= revision.range.lowerBound else { return nil }
        let gap = filename[tag.range.upperBound..<revision.range.lowerBound]
        guard gap.wholeMatch(of: #/(?i)\s*(?:\[[a-z]{2,3}\]\s*)*/#) != nil else { return nil }
        self.init(id: id, version: version)
    }
}

struct DLCContent: Equatable {
    let cnmt: String
    let payloads: Set<String>

    init?(cnmt: String, payloads: [String]) {
        let ids = [cnmt] + payloads
        guard payloads.count <= 16, ids.allSatisfy({
            $0.wholeMatch(of: #/[a-fA-F0-9]{32}/#) != nil && $0.contains(where: { $0 != "0" })
        }), Set(ids.map { $0.lowercased() }).count == ids.count else { return nil }
        self.cnmt = cnmt.lowercased()
        self.payloads = Set(payloads.map { $0.lowercased() })
    }
}

struct PackageFile: Identifiable {
    static let extensions = ["nsp", "nsz", "xci", "xcz"]
    let id = UUID()
    let url: URL
    let size: Int
    let modified: Date?
    let required: IndexSet
    let title: Title?
    let directoryIDs: Set<UInt64>
    let content: DLCContent?
    let signedMetadata: DLCContent?
    let ticketlessCNMT: Bool
    let catalogRecord: DLCCatalog.Record?
    let declaredDLCID: UInt64?
    let signature: SignatureCheck
    let headerDigest: Data?
    let unavailableReason: String?
    var catalogTitle: Title? {
        guard let content, let catalogRecord, catalogRecord.payloads == content.payloads else { return nil }
        return catalogRecord.title
    }
    let filenameIDs: Set<UInt64>
    var conflictingID: UInt64? {
        guard directoryIDs.count == 1, let id = directoryIDs.first,
              !filenameIDs.isEmpty, filenameIDs != [id] else { return nil }
        return id
    }

    // DLC occupies the upper half of its parent application's 0x2000-ID range.
    // Preserve the full parent ID, including any edition-specific bits.
    static func dlcBase(_ id: UInt64) -> UInt64? {
        guard id >> 48 == 0x0100, id & 0x1fff >= 0x1000 else { return nil }
        return id & ~UInt64(0x1fff)
    }

    enum Block {
        case conflict, ambiguous, unknown, unavailable, missing, invalidContent, inconsistent, older, source
    }

    var requiredGame: UInt64? {
        if directoryIDs.count == 1, let id = directoryIDs.first { return Self.dlcBase(id) }
        guard directoryIDs.isEmpty, content != nil, let declaredDLCID else { return nil }
        return Self.dlcBase(declaredDLCID)
    }

    func identifiedDLC(using inventory: Inventory?) -> Title? {
        guard let content else { return nil }
        return catalogTitle ?? inventory?.identify(content)
    }

    func installBlock(using inventory: Inventory?) -> Block? {
        if unavailableReason != nil { return .source }
        if conflictingID != nil { return .conflict }
        if catalogRecord != nil && catalogTitle == nil { return .invalidContent }
        if let content, let catalogTitle, inventory?.contradicts(content, title: catalogTitle) == true {
            return .inconsistent
        }
        let identified = identifiedDLC(using: inventory)
        // The metadata header identifies the DLC even before it is registered on
        // the console. It must still agree with every other available ID.
        if let declaredDLCID {
            if !directoryIDs.isEmpty && directoryIDs != [declaredDLCID] { return .inconsistent }
            if let identified, identified.id != declaredDLCID { return .inconsistent }
            if !filenameIDs.isEmpty && filenameIDs != [declaredDLCID] { return .conflict }
        }
        if let identified {
            guard filenameIDs.isEmpty || filenameIDs == [identified.id],
                  title == nil || title == identified else { return .conflict }
        } else if ticketlessCNMT && (declaredDLCID == nil || content == nil) {
            return .unknown
        }
        let ids = identified.map { Set([$0.id]) }
            ?? declaredDLCID.map { Set([$0]) }
            ?? directoryIDs.union(filenameIDs)
        if let candidate = identified ?? title, ids == [candidate.id],
           candidate.id & 0x1fff == 0x800 || Self.dlcBase(candidate.id) != nil,
           inventory?.titles.contains(where: { $0.id == candidate.id && $0.version > candidate.version }) == true {
            return .older
        }
        guard ids.contains(where: { Self.dlcBase($0) != nil }) else { return nil }
        guard ids.count == 1 else { return .ambiguous }
        guard let base = identified.flatMap({ Self.dlcBase($0.id) }) ?? requiredGame else { return .unknown }
        guard let inventory else { return .unavailable }
        if inventory.baseGames.contains(base) { return nil }
        return inventory.incomplete.contains(.games) ? .unavailable : .missing
    }

    var orderingID: UInt64? {
        if directoryIDs.count == 1 { return directoryIDs.first }
        return filenameIDs.count == 1 ? filenameIDs.first : nil
    }

    var name: String { url.lastPathComponent }

    // Keep an offline row in place without trusting saved metadata for transfer.
    init(unavailable saved: SavedPackage, reason: String) {
        url = URL(fileURLWithPath: saved.path)
        size = saved.size
        modified = saved.modified
        required = IndexSet(integersIn: 0..<saved.requiredCount)
        headerDigest = saved.headerDigest
        unavailableReason = reason
        title = Title(filename: url.lastPathComponent)
        directoryIDs = []
        filenameIDs = []
        content = nil
        signedMetadata = nil
        ticketlessCNMT = false
        catalogRecord = nil
        declaredDLCID = nil
        signature = .notApplicable
    }

    init(_ source: URL, catalog: DLCCatalog? = .bundled, verifier: NCAVerifier = .local) throws {
        unavailableReason = nil
        url = source.standardizedFileURL.resolvingSymlinksInPath()
        guard Self.extensions.contains(url.pathExtension.lowercased()),
              !url.lastPathComponent.contains(where: { $0.isNewline }) else {
            throw Problem("Choose an NSP, NSZ, XCI or XCZ file with a single-line name.")
        }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentModificationDateKey])
        guard info.isRegularFile == true, let length = info.fileSize, length > 0, length < 1 << 48 else {
            throw Problem("This file is empty or has an unsupported size.")
        }
        size = length
        modified = info.contentModificationDate
        let name = url.lastPathComponent
        title = Title(filename: name)
        let tags = name.matches(of: #/(?i)(?:^|[^0-9a-f])(0100[0-9a-f]{12})(?=[^0-9a-f]|$)/#)
        filenameIDs = Set(tags.compactMap { UInt64($0.1, radix: 16) })
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        if ["nsp", "nsz"].contains(url.pathExtension.lowercased()) {
            let layout = try Self.pfs(file, size: length, verifier: verifier)
            signature = layout.signature
            declaredDLCID = layout.declaredDLCID
            headerDigest = Data(layout.headerDigest)
            required = layout.required
            directoryIDs = layout.ids
            signedMetadata = layout.signedMetadata
            content = layout.content
            catalogRecord = layout.ticketlessCNMT ? layout.metaID.flatMap { catalog?[$0] } : nil
            ticketlessCNMT = layout.ticketlessCNMT
        } else {
            // Cartridge images may contain partitions the console never asks for.
            required = IndexSet(integersIn: 0..<length)
            directoryIDs = []
            signedMetadata = nil
            content = nil
            catalogRecord = nil
            ticketlessCNMT = false
            signature = .notApplicable
            declaredDLCID = nil
            headerDigest = nil
        }
    }

    func open() throws -> FileHandle {
        if let unavailableReason { throw Problem(unavailableReason) }
        let handle = try FileHandle(forReadingFrom: url)
        let current = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey])
        guard try handle.seekToEnd() == size, current.contentModificationDate == modified else {
            throw Problem("\(name) changed. Remove it and add it again.")
        }
        // Recheck the same descriptor used for transfer, even for replacements
        // that preserve both file size and modification time.
        if ["nsp", "nsz"].contains(url.pathExtension.lowercased()) {
            try handle.seek(toOffset: 0)
            let layout = try Self.pfs(handle, size: size, verifier: .unconfigured)
            guard layout.ids == directoryIDs, layout.required == required,
                  Data(layout.headerDigest) == headerDigest,
                  layout.content == content, layout.ticketlessCNMT == ticketlessCNMT else {
                throw Problem("\(name) changed. Remove it and add it again.")
            }
        }
        try handle.seek(toOffset: 0)
        return handle
    }

    private struct Archive {
        let id: String
        let range: Range<Int>
        let meta: Bool

        // Hash only declared archive bytes. Padding and PFS0 headers aren't part of an NCA.
        func matchesID(in file: FileHandle) throws -> Bool {
            try file.seek(toOffset: UInt64(range.lowerBound))
            var remaining = range.count
            var digest = SHA256()
            while remaining > 0 {
                guard let chunk = try file.read(upToCount: min(remaining, 1 << 20)),
                      !chunk.isEmpty else { throw Problem("The package ended unexpectedly.") }
                digest.update(data: chunk)
                remaining -= chunk.count
            }
            return digest.finalize().prefix(16).map { String(format: "%02x", $0) }.joined() == id
        }
    }

    private struct Layout {
        let required: IndexSet
        let ids: Set<UInt64>
        let ticketlessCNMT: Bool
        let metaID: String?
        let content: DLCContent?
        let signedMetadata: DLCContent?
        let declaredDLCID: UInt64?
        let signature: SignatureCheck
        let headerDigest: SHA256.Digest
    }

    // Only the table and the declared payloads are meaningful. Files can have
    // alignment gaps, including one between the string table and first payload.
    private static func pfs(_ file: FileHandle, size: Int, verifier: NCAVerifier) throws -> Layout {
        let invalid = Problem("The package has an invalid or incomplete PFS0 file table.")
        guard let h = try file.read(upToCount: 16), h.count == 16,
              h.prefix(4) == Data("PFS0".utf8) else { throw invalid }
        let n = Int(h.little(UInt32.self, at: 4))
        let strings = Int(h.little(UInt32.self, at: 8))
        let start = 16 + 24 * n + strings
        guard (1...65536).contains(n), strings > 0, start <= min(size, 16 << 20),
              let table = try file.read(upToCount: start - 16), table.count == start - 16,
              table.last == 0 else { throw invalid }
        var result = IndexSet(integersIn: 0..<start)
        var ids = Set<UInt64>()
        var archives = [Archive]()
        var metaID: String?
        var headers = [(name: String, range: Range<Int>)]()
        for i in 0..<n {
            let at = 24 * i
            let offset = table.little(UInt64.self, at: at)
            let bytes = table.little(UInt64.self, at: at + 8)
            let name = Int(table.little(UInt32.self, at: at + 16))
            guard name < strings, table[24 * n + name] != 0, offset <= size - start,
                  bytes <= size - start - Int(offset) else { throw invalid }
            let begin = start + Int(offset)
            let range = begin..<(begin + Int(bytes))
            let index = 24 * n + name
            let field = table[index..<min(index + 256, table.count)]
            guard let end = field.firstIndex(of: 0) else { throw invalid }
            let entry = String(decoding: table[index..<end], as: UTF8.self).lowercased()
            if entry.hasSuffix(".nca") || entry.hasSuffix(".ncz") { headers.append((entry, range)) }
            if end - index >= 36 {
                if entry.wholeMatch(of: #/[a-f0-9]{32}\.(tik|cert)/#) != nil,
                   let id = UInt64(entry.prefix(16), radix: 16) {
                    ids.insert(id)
                } else if entry.wholeMatch(of: #/[a-f0-9]{32}(\.cnmt)?\.nca/#) != nil {
                    let meta = entry.hasSuffix(".cnmt.nca")
                    if meta { metaID = String(entry.prefix(32)) }
                    archives.append(Archive(id: String(entry.prefix(32)), range: range, meta: meta))
                }
            }
            guard !result.intersects(integersIn: range) else { throw invalid }
            result.insert(integersIn: range)
        }
        guard result.count > start else { throw invalid }
        // Check metadata first so a package with several failures reports the
        // reason its identity cannot be trusted. NCZ retains the NCA header.
        var digest = SHA256()
        digest.update(data: h)
        digest.update(data: table)
        var signature = SignatureCheck.notApplicable
        var declaredDLCID: UInt64?
        let singleMeta = headers.lazy.filter { $0.name.hasSuffix(".cnmt.nca") }.prefix(2).count == 1
        for header in headers.sorted(by: { $0.name.hasSuffix(".cnmt.nca") && !$1.name.hasSuffix(".cnmt.nca") }) {
            try file.seek(toOffset: UInt64(header.range.lowerBound))
            let length = min(header.range.count, 1024)
            let bytes = try file.read(upToCount: length) ?? Data()
            guard bytes.count == length else { throw invalid }
            digest.update(data: bytes)
            if case .failed = signature { continue }
            let inspection = verifier.inspect(bytes, archive: header.name, archiveSize: header.range.count)
            if singleMeta, let id = inspection.declaredDLCID { declaredDLCID = id }
            if case .unavailable = signature, inspection.signature == .passed { continue }
            signature = inspection.signature
        }
        let candidate = ids.isEmpty && metaID != nil
        var content: DLCContent?
        if candidate, archives.count == n, n <= 17, archives.allSatisfy({ !$0.range.isEmpty }),
           archives.filter(\.meta).count == 1, let meta = archives.first(where: \.meta),
           let identity = DLCContent(cnmt: meta.id, payloads: archives.filter { !$0.meta }.map(\.id)),
           try meta.matchesID(in: file),
           try archives.allSatisfy({ try $0.meta || $0.matchesID(in: file) }) {
            content = identity
        }
        // A signed metadata match can corroborate an installed registration.
        // Never use this lighter check to authorize or identify a transfer.
        var signedMetadata: DLCContent?
        if signature == .passed, let declaredDLCID, singleMeta, let meta = archives.first(where: \.meta),
           ids.isEmpty || ids == [declaredDLCID], meta.range.count <= 16 << 20,
           content != nil || (try? meta.matchesID(in: file)) == true {
            signedMetadata = DLCContent(cnmt: meta.id, payloads: archives.filter { !$0.meta }.map(\.id))
        }
        return Layout(required: result, ids: ids, ticketlessCNMT: candidate, metaID: metaID, content: content,
                      signedMetadata: signedMetadata,
                      declaredDLCID: declaredDLCID, signature: signature, headerDigest: digest.finalize())
    }

    static func expand(_ urls: [URL], catalog: DLCCatalog? = .bundled) -> ([PackageFile], [String]) {
        var items: [PackageFile] = [], errors: [String] = []
        let verifier = NCAVerifier.local
        var seen = Set<URL>()
        func add(_ url: URL) {
            do {
                let item = try PackageFile(url, catalog: catalog, verifier: verifier)
                if seen.insert(item.url).inserted { items.append(item) }
            } catch { errors.append("\(url.lastPathComponent) — \(error.localizedDescription)") }
        }
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                var files: [URL] = []
                let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { path, error in
                        errors.append("\(path.lastPathComponent) — \(error.localizedDescription)")
                        return true
                    })
                while let child = walker?.nextObject() as? URL {
                    if extensions.contains(child.pathExtension.lowercased()),
                       (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false {
                        files.append(child)
                    }
                }
                if files.isEmpty { errors.append("No packages found in \(url.lastPathComponent).") }
                files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.forEach(add)
            } else { add(url) }
        }
        return (items, errors)
    }
}
