import CLink
import Foundation
import Security

enum SignatureCheck: Equatable {
    case notApplicable, noKey, passed
    case unavailable(String), failed(String)

    var warning: Bool {
        switch self {
        case .failed, .unavailable: return true
        default: return false
        }
    }

    var detail: String? {
        switch self {
        case .notApplicable: return nil
        case .noKey: return "Signatures weren’t checked because no local header key is configured."
        case .passed: return "Nintendo’s signatures on the archive headers passed. This does not verify the entire package or a license."
        case .unavailable(let reason), .failed(let reason): return reason
        }
    }
}

struct NCAVerifier {
    static let keyFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/eshop-version/common.keys")
    static var local: Self {
        guard FileManager.default.fileExists(atPath: keyFile.path) else { return .unconfigured }
        return Self(configuration: try? String(contentsOf: keyFile, encoding: .utf8))
    }
    static let unconfigured = Self(key: nil, configured: false)
    private let key: [UInt8]?
    private let configured: Bool

    private init(key: [UInt8]?, configured: Bool) {
        self.key = key
        self.configured = configured
    }

    init(configuration: String?) {
        let values = configuration?.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "header_key" else { return nil }
            return parts[1].filter { !$0.isWhitespace }
        } ?? []
        guard values.count == 1, let value = values.first, value.utf8.count == 64,
              value.allSatisfy(\.isHexDigit) else {
            self.init(key: nil, configured: true)
            return
        }
        let bytes = stride(from: 0, to: 64, by: 2).compactMap { UInt8(value.dropFirst($0).prefix(2), radix: 16) }
        self.init(key: bytes.count == 32 ? bytes : nil, configured: true)
    }

    struct Inspection {
        let signature: SignatureCheck
        var declaredDLCID: UInt64?
    }

    // A Meta NCA's ProgramId is a declaration. It does not include a version
    // and is independent of the result of verifying the signed header.
    static func declaredDLCID(header: Data, archiveSize: Int) -> UInt64? {
        guard header.count == 1024, header[0x205] == 1,
              header.little(UInt64.self, at: 0x208) == archiveSize else { return nil }
        let id = header.little(UInt64.self, at: 0x210)
        return PackageFile.dlcBase(id) == nil ? nil : id
    }

    func inspect(_ encrypted: Data, archive: String, archiveSize: Int) -> Inspection {
        guard configured else { return Inspection(signature: .noKey) }
        guard let key else {
            return Inspection(signature: .unavailable("Couldn’t read a valid header_key from ~/.config/eshop-version/common.keys."))
        }
        guard encrypted.count == 1024 else {
            return Inspection(signature: .unavailable("The header of \(archive) is incomplete."))
        }
        var header = [UInt8](repeating: 0, count: 1024)
        guard sd_read_signed_header(key, Array(encrypted), &header) == 1,
              ["NCA2", "NCA3"].contains(String(decoding: header[512..<516], as: UTF8.self)) else {
            return Inspection(signature: .unavailable("Couldn’t read the header of \(archive). Check the local header key and archive format."))
        }
        let id = archive.hasSuffix(".cnmt.nca")
            ? Self.declaredDLCID(header: Data(header), archiveSize: archiveSize) : nil
        return Inspection(signature: verifyHeader(header, archive: archive), declaredDLCID: id)
    }

    private func verifyHeader(_ header: [UInt8], archive: String) -> SignatureCheck {
        let generation = Int(header[0x221])
        guard Self.keys.indices.contains(generation), let publicKey = Self.keys[generation] else {
            return .unavailable("No public verification key is available for generation \(generation) in \(archive).")
        }
        return Self.verify(Data(header[512...]), signature: Data(header.prefix(256)),
                           key: publicKey, archive: archive)
    }

    static func verify(_ message: Data, signature: Data, key: SecKey, archive: String) -> SignatureCheck {
        let algorithm = SecKeyAlgorithm.rsaSignatureMessagePSSSHA256
        guard SecKeyIsAlgorithmSupported(key, .verify, algorithm) else {
            return .unavailable("This Mac couldn’t verify the header of \(archive).")
        }
        var error: Unmanaged<CFError>?
        if SecKeyVerifySignature(key, algorithm, message as CFData, signature as CFData, &error) { return .passed }
        if let failure = error?.takeRetainedValue(), CFErrorGetCode(failure) != errSecVerifyFailed {
            return .unavailable("macOS couldn’t check the signature of \(archive) (error \(CFErrorGetCode(failure))).")
        }
        let kind = archive.hasSuffix(".cnmt.nca") ? "metadata" : "content"
        return .failed("Nintendo’s signature on the \(kind) archive header doesn’t match the signed data.\n\(archive)")
    }

    // Retail verification keys in PKCS#1 DER, indexed by header signature generation.
    // Source: hactool pki.c, nca_keys_retail, as used by the eshop-version verifier.
    private static let keys: [SecKey?] = [
        """
        MIIBCgKCAQEAv75AbPSngOnwfQyZYR13L5a8S55YOBsDq7F1SZ8rTVg0sAWjdSK+Gj8Dc6xw
        aNEWuQRGXrcHkS8Hiybe9gAHsrRR+A0KXlit67ya1km5ZO+ngrXPbXATsA+F9qkIqk1nZof6
        if91kBgeaz3pimjJJgTZgM4/XpLOAf8GO/LBqQzOAm8WvJJCCkFkzVK2NE2uwC7epN8naDzB
        oGCtQ/P8hsE+bEb3fCmf+v3w485k5zXy9lZWb23x4kKwg0ClwyArzJquyu1NcDCocBxw/RNj
        KQJ56tKnrzUoMhx75i8aqkB+MownQv6CeOwN6+aDS22BBEAanppn9nIp+gTwneT0AwIDAQAB
        """,
        """
        MIIBCgKCAQEArePh+gQ15bbdSeqJKbH/tkPfypagShPfQ9mUl5ZDZUhwWDOifTV7lnReC1wy
        GBQkwlizbCJ6obfLkKej+X1FFqXI7Y+tOV6eS1FoffgMNcY/ka5EpZIwDUb4QP/Q/wbSHH+W
        GNy3HWY+0XO8FYovlPMAwYPxzdeBiKvfjO+X3RsXX1j2munowi84FfUhB/g3kF0uAkAkFQ0l
        tyZdCcxM9PIblHBanu7td3fUUZn13HYe42yM0RLUV9G2g+Tk/trptDsz5TeK37V/ifGbnrAV
        sjr+6mGEW31LIxILgxLyImu5IpZLJgtjXpZXUqNnZCLK0FY+dLWYHw34szTmmGharQIDAQAB
        """,
        """
        MIIBCgKCAQEA3cjd8k5t8Mqex13He63+fSOJabbyBqICiOFVkavLTVAu/J2UdtZM2P8Q+l6T
        CrRXrFHHFmb0GlTCxQQ9G/4wIIqsb2/1x7ZouMlAa0KtESHni+l1AYbkSJsKCvh/6IfyggHm
        ow/kZq6DP06fXgEwpAC5mq5fA8wYYOXvO14VFv4cgni1L0d8BmaIXTWiZyAQ52xDaNPkWmgq
        WuJtc7AxUxwgCUT1Gp0ivhKhdxHioc1AmqKLYJvvoNNIY6L4oywIVlIuYBlnWqef3D8/aSsx
        areIShSEgDM8nUS3P0zhdeo36ugefHe3xhqi8J8QYc17WzJMN++xcWhTCu1RfTUi/QIDAQAB
        """,
        """
        MIIBCgKCAQEA56olyAGlFGsBYD7Zllq/kKyn/ZtbvYomsMsgKJpyEvUgZbO5hFgfJ7x8osme
        GJXPwnMudIxm5Z55K7gHDLBOjquFIULExW2InNsVlT+A23qafUFWJRcYQk2MrKV720JdWTVF
        XYoCtXDAcjVG0B1gAUrMHEbT1jVS1uH4O13q3bj+fVDLNSNni7bkdNJg/P1Dv5EIgcVPXRaa
        xJrG9vPh9lwHqnFsE6Sxs2a/kEw9osQLuD16jBn6/2u5HwLMttMMfRkfR/nHQAH6RuoL1ALg
        PTCaGg/qp2ZV98so4ruZ5IPDQwPu3B8CI93RLTmkZXUD7zecBtb6oRXw2xdHJk9JAwIDAQAB
        """,
        """
        MIIBCgKCAQEAjROnd2rl3MA7JdBY5CBpWVVLq3BACCgHqKf9DzEuEf5HoPmd34Dbhlonic2X
        bIXFbDl/QfL/JCDDlab3nUpFdItdKIrGmTVohaVkMoCf00g5oh0kZ2nfdawStb3DKZC+N+Sg
        gJq+Nr8fLKsrrfWXMppCnQmLCPBjR6PpGzbYLYrX4VQRleRFiGmKKzXO0KUL1V2s268RTcq4
        HucBnvRGo4qUbXa9isg70jFYDHmoJunReZzL1CtqT8bMz5CnuZhH/fpMbG+BhzvKuFD2Pjld
        TZc/DzU5U/v6zauoemKaP/IJJ5Y/B5qR9xa/xjqCWkvPSVCVjFWAfjmxSAUeIcckTwIDAQAB
        """,
    ].map { encoded in
        guard let der = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else { return nil }
        return SecKeyCreateWithData(der as CFData, [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ] as CFDictionary, nil)
    }
}
