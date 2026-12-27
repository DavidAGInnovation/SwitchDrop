import Foundation
import CLink

enum Device: Int {
    case absent, sphaira, control, mtp, multiple, error
    static func probe() -> Self { Self(rawValue: Int(sd_probe())) ?? .error }
    var hint: String {
        switch self {
        case .absent: return "Connect your Switch with a USB data cable."
        case .sphaira: return "Keep Sphaira’s USB install screen open."
        case .control: return "Switch Control has USB. Open Sphaira to release it."
        case .mtp: return "Select USB instead of MTP in Sphaira’s Install menu."
        case .multiple: return "Connect only one Switch at a time."
        case .error: return "Couldn’t read USB devices."
        }
    }
}

protocol Wire {
    func receive(greeting: Bool) throws -> Data
    func send(_ bytes: Data) throws
}

final class USB: Wire {
    let link: OpaquePointer
    init() throws {
        var code: Int32 = 0
        guard let link = sd_open(&code) else {
            throw Problem("Couldn’t open USB. Quit other transfer apps and check the USB tab. \(String(cString: sd_error(code)))")
        }
        self.link = link
    }
    deinit { sd_close(link) }

    func receive(greeting: Bool) throws -> Data {
        let until = ContinuousClock.now.advanced(by: .seconds(greeting ? 10 : 180))
        var bytes = Data(count: 24)
        // Poll only an outstanding read to keep cancellation responsive.
        while ContinuousClock.now < until {
            try Task.checkCancellation()
            let n = bytes.withUnsafeMutableBytes { sd_transfer(link, 1, $0.baseAddress, 24, 500) }
            if n == 24 { return bytes }
            if n < 0 { throw Problem("USB read stopped. \(String(cString: sd_error(n)))") }
        }
        throw Problem(greeting
            ? "No greeting from Sphaira. If it says Finished, press B and reopen Install → USB. Quit Sphaira Connect before starting."
            : "Sphaira stopped requesting data. Check the message on your Switch.")
    }

    func send(_ bytes: Data) throws {
        let n = bytes.withUnsafeBytes {
            sd_transfer(link, 0, UnsafeMutableRawPointer(mutating: $0.baseAddress), Int32($0.count), 10000)
        }
        guard n == bytes.count else { throw Problem("USB write stopped. \(String(cString: sd_error(n)))") }
    }
}

extension Data {
    var crc: UInt32 { withUnsafeBytes { sd_crc($0.baseAddress, $0.count) } }
}

struct Packet {
    let a: UInt32, b: UInt32, c: UInt32
    init(_ a: UInt32 = 0, _ b: UInt32 = 0, _ c: UInt32 = 0) {
        self.a = a
        self.b = b
        self.c = c
    }
    init(data: Data) throws {
        guard data.count == 24, data.little(UInt32.self, at: 0) == 0x53504830,
              data.prefix(20).crc == data.little(UInt32.self, at: 20) else {
            throw Problem("Invalid Sphaira packet or checksum. Check the USB connection.")
        }
        self.init(data.little(UInt32.self, at: 4), data.little(UInt32.self, at: 8), data.little(UInt32.self, at: 12))
    }
    var encoded: Data {
        var data = [UInt32(0x53504830), a, b, c, 0].map(\.littleEndian).withUnsafeBytes { Data($0) }
        var crc = data.crc.littleEndian
        withUnsafeBytes(of: &crc) { data.append(contentsOf: $0) }
        return data
    }
}

struct Transfer {
    let wire: Wire
    let files: [PackageFile]
    var inventory: Inventory? = nil
    let progress: (UUID, Int, Bool) -> Void

    func run() throws {
        guard files.allSatisfy({ $0.installBlock(using: inventory) == nil }) else {
            throw Problem("Blocked package in transfer. Check the game edition and package IDs.")
        }
        let manifest = Data(files.map { $0.name + "\n" }.joined().utf8)
        guard !files.isEmpty, manifest.count <= 1024 * 1024 else { throw Problem("Choose a smaller batch of packages.") }
        guard Set(files.map(\.name)).count == files.count else { throw Problem("Remove or rename duplicate filenames before installing.") }
        var remaining = files.map(\.required)
        try Task.checkCancellation()
        let greeting = try Packet(data: wire.receive(greeting: true))
        guard greeting.a == 0, greeting.b == 0, greeting.c == 0 else {
            throw Problem("Unexpected greeting. Open Sphaira’s USB install tab.")
        }
        try wire.send(Packet(0, UInt32(manifest.count)).encoded)
        try wire.send(manifest)
        while true {
            try Task.checkCancellation()
            let cmd = try Packet(data: wire.receive(greeting: false))
            if cmd.a == 0 { try wire.send(Packet().encoded); return }
            let index = Int(cmd.b)
            guard cmd.a == 1, files.indices.contains(index) else {
                try wire.send(Packet(1).encoded)
                throw Problem("The Switch requested an unknown package.")
            }
            try serve(files[index], missing: &remaining[index])
        }
    }

    private func serve(_ item: PackageFile, missing: inout IndexSet) throws {
        let handle: FileHandle
        do { handle = try item.open() }
        catch { try? wire.send(Packet(1).encoded); throw error }
        defer { try? handle.close() }
        try wire.send(Packet(0, UInt32(item.size >> 32), UInt32(truncatingIfNeeded: item.size)).encoded)
        let total = item.required.count
        progress(item.id, total - missing.count, false)
        var last = ContinuousClock.now
        while true {
            try Task.checkCancellation()
            let read = try Packet(data: wire.receive(greeting: false))
            let offset = UInt64(read.a) << 32 | UInt64(read.b)
            if read.c == 0 && offset == 0 {
                try wire.send(Packet().encoded)
                progress(item.id, total - missing.count, true)
                return
            }
            guard offset < item.size, read.c > 0, read.c <= 32 << 20 else {
                try wire.send(Packet(1).encoded)
                throw Problem("Sphaira requested an invalid file range.")
            }
            let count = min(Int(read.c), item.size - Int(offset))
            let chunk: Data
            do {
                try handle.seek(toOffset: offset)
                guard let block = try handle.read(upToCount: count), block.count == count else {
                    throw Problem("Couldn’t read \(item.name) completely.")
                }
                chunk = block
            } catch { try? wire.send(Packet(1).encoded); throw error }
            try wire.send(Packet(0, UInt32(count), chunk.crc).encoded)
            try wire.send(chunk)
            missing.remove(integersIn: Int(offset)..<(Int(offset) + count))
            if last.duration(to: .now) >= .milliseconds(100) {
                progress(item.id, total - missing.count, false)
                last = .now
            }
        }
    }
}
