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

    init?(filename: String) {
        let pattern = #/(?i)\[([0-9a-f]{16})\]\s*\[v([0-9]+)\]/#
        let matches = filename.matches(of: pattern)
        guard matches.count == 1, let match = matches.first, let id = UInt64(match.1, radix: 16),
              let version = UInt32(match.2) else { return nil }
        self.init(id: id, version: version)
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
        case conflict, ambiguous, unknown, unavailable, missing
    }

    var requiredGame: UInt64? {
        guard directoryIDs.count == 1, let id = directoryIDs.first else { return nil }
        return Self.dlcBase(id)
    }

    func installBlock(using inventory: Inventory?) -> Block? {
        if conflictingID != nil { return .conflict }
        let ids = directoryIDs.union(filenameIDs)
        guard ids.contains(where: { Self.dlcBase($0) != nil }) else { return nil }
        guard ids.count == 1 else { return .ambiguous }
        guard let base = requiredGame else { return .unknown }
        guard let inventory else { return .unavailable }
        if inventory.baseGames.contains(base) { return nil }
        return inventory.incomplete.contains(.games) ? .unavailable : .missing
    }

    var name: String { url.lastPathComponent }

    init(_ source: URL) throws {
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
            let layout = try Self.pfs(file, size: length)
            required = layout.required
            directoryIDs = layout.ids
        } else {
            // Cartridge images may contain partitions the console never asks for.
            required = IndexSet(integersIn: 0..<length)
            directoryIDs = []
        }
    }

    func open() throws -> FileHandle {
        let handle = try FileHandle(forReadingFrom: url)
        let current = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey])
        guard try handle.seekToEnd() == size, current.contentModificationDate == modified else {
            throw Problem("\(name) changed. Remove it and add it again.")
        }
        // Recheck the same descriptor used for transfer, even for replacements
        // that preserve both file size and modification time.
        if ["nsp", "nsz"].contains(url.pathExtension.lowercased()) {
            try handle.seek(toOffset: 0)
            let layout = try Self.pfs(handle, size: size)
            guard layout.ids == directoryIDs, layout.required == required else {
                throw Problem("\(name) changed. Remove it and add it again.")
            }
        }
        try handle.seek(toOffset: 0)
        return handle
    }

    // Only the table and the declared payloads are meaningful. Files can have
    // alignment gaps, including one between the string table and first payload.
    private static func pfs(_ file: FileHandle, size: Int) throws -> (required: IndexSet, ids: Set<UInt64>) {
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
        for i in 0..<n {
            let at = 24 * i
            let offset = table.little(UInt64.self, at: at)
            let bytes = table.little(UInt64.self, at: at + 8)
            let name = Int(table.little(UInt32.self, at: at + 16))
            guard name < strings, table[24 * n + name] != 0, offset <= size - start,
                  bytes <= size - start - Int(offset) else { throw invalid }
            // Compare only directory names. A lone conflicting title ID is
            // evidence of a naming problem, never proof of package identity.
            let index = 24 * n + name
            let field = table[index..<min(index + 38, table.count)]
            if let end = field.firstIndex(of: 0), end - index >= 36,
               let entry = String(data: table[index..<end], encoding: .ascii)?.lowercased(),
               entry.wholeMatch(of: #/[a-f0-9]{32}\.(tik|cert)/#) != nil,
               let id = UInt64(entry.prefix(16), radix: 16) {
                ids.insert(id)
            }
            let begin = start + Int(offset)
            let range = begin..<(begin + Int(bytes))
            guard !result.intersects(integersIn: range) else { throw invalid }
            result.insert(integersIn: range)
        }
        guard result.count > start else { throw invalid }
        return (result, ids)
    }

    static func expand(_ urls: [URL]) -> ([PackageFile], [String]) {
        var items: [PackageFile] = [], errors: [String] = []
        var seen = Set<URL>()
        func add(_ url: URL) {
            do {
                let item = try PackageFile(url)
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
