import Foundation
import Security

/// RSA key management for ADB authentication.
/// Produces an Android-compatible ADB public key blob and signs AUTH tokens.
final class AdbKeys {

    static let shared = AdbKeys()

    private let tag = "com.ali.adb.rsakey"
    private var cachedPrivate: SecKey?
    private var cachedBlob: Data?

    private init() {}

    // MARK: - Public API

    /// ADB public key blob (without the trailing " user@host" part).
    func publicKeyBlob() throws -> Data {
        if let blob = cachedBlob { return blob }
        let priv = try privateKey()
        guard let pub = SecKeyCopyPublicKey(priv) else { throw AdbError.crypto("public key unavailable") }
        var err: Unmanaged<CFError>?
        guard let der = SecKeyCopyExternalRepresentation(pub, &err) as Data? else {
            throw AdbError.crypto("export public key failed")
        }
        let parts = try Self.parseRSAPublicKey(der)
        let rr = Self.r2mod(parts.modulus)

        var blob = Data()
        blob.appendLE(UInt32(524))
        blob.appendLE(parts.n0inv)
        blob.append(contentsOf: parts.modulus)
        blob.append(contentsOf: rr)
        blob.appendLE(UInt32(65537))
        cachedBlob = blob
        return blob
    }

    /// Public key in OpenSSH-ish form expected by adbd ("<base64> user@host").
    func publicKeyLine() throws -> String {
        let blob = try publicKeyBlob()
        return blob.base64EncodedString() + " ali@ios"
    }

    /// Signs the 20-byte AUTH token using RSA PKCS#1 v1.5 with SHA-1, as adbd expects.
    func sign(token: Data) throws -> Data {
        let priv = try privateKey()
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(priv,
                                             .rsaSignatureMessagePKCS1v15SHA1,
                                             token as CFData,
                                             &err) as Data? else {
            throw AdbError.crypto("sign token failed")
        }
        return sig
    }

    /// Drops the stored key so the next call regenerates it.
    func reset() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag.data(using: .utf8)!,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA
        ]
        SecItemDelete(query as CFDictionary)
        cachedPrivate = nil
        cachedBlob = nil
    }

    func fingerprint() -> String {
        guard let blob = try? publicKeyBlob() else { return "-" }
        let hex = blob.map { String(format: "%02X", $0) }.joined()
        if hex.count <= 16 { return hex }
        return String(hex.prefix(8)) + "..." + String(hex.suffix(8))
    }

    // MARK: - Private key handling

    private func privateKey() throws -> SecKey {
        if let k = cachedPrivate { return k }
        if let existing = loadKey() {
            cachedPrivate = existing
            return existing
        }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag.data(using: .utf8)!
            ]
        ]
        var err: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            throw AdbError.crypto("generate RSA key failed")
        }
        cachedPrivate = key
        return key
    }

    private func loadKey() -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag.data(using: .utf8)!,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let obj = item else { return nil }
        return (obj as! SecKey)
    }

    // MARK: - DER parsing

    struct RSAParts {
        let modulus: [UInt8]
        let n0inv: UInt32
    }

    /// Accepts either PKCS#1 (RSAPublicKey) or SubjectPublicKeyInfo DER and
    /// extracts the 2048-bit modulus plus the ADB n0inv constant.
    static func parseRSAPublicKey(_ der: Data) throws -> RSAParts {
        let b = [UInt8](der)
        var modulusStart = -1
        var i = 0
        while i + 5 <= b.count {
            if b[i] == 0x02 && b[i + 1] == 0x82 && b[i + 2] == 0x01 && b[i + 3] == 0x01 && b[i + 4] == 0x00 {
                modulusStart = i + 5
                break
            }
            if b[i] == 0x02 && b[i + 1] == 0x82 && b[i + 2] == 0x01 && b[i + 3] == 0x00 {
                // 255-byte or shorter modulus, keep scanning
                i += 1
                continue
            }
            i += 1
        }
        guard modulusStart > 0, modulusStart + 256 <= b.count else {
            throw AdbError.crypto("modulus not found in public key")
        }
        let modulus = Array(b[modulusStart..<(modulusStart + 256)])
        let low = UInt32(modulus[255])
        var inv = low
        for _ in 0..<5 {
            inv = inv &* (2 &- low &* inv)
        }
        let n0inv = 0 &- inv
        return RSAParts(modulus: modulus, n0inv: n0inv)
    }

    /// rr = 2^4096 mod n, computed by repeated doubling.
    static func r2mod(_ n: [UInt8]) -> [UInt8] {
        var x = [UInt8](repeating: 0, count: 256)
        x[255] = 1
        for _ in 0..<4096 {
            var carry: UInt16 = 0
            var i = 255
            while i >= 0 {
                let v = UInt16(x[i]) * 2 + carry
                x[i] = UInt8(v & 0xFF)
                carry = v >> 8
                i -= 1
            }
            var needSubtract = carry > 0
            if !needSubtract {
                var j = 0
                while j < 256 {
                    if x[j] != n[j] {
                        needSubtract = x[j] > n[j]
                        break
                    }
                    j += 1
                }
                if j == 256 { needSubtract = true }
            }
            if needSubtract {
                var borrow = 0
                var k = 255
                while k >= 0 {
                    let d = Int(x[k]) - Int(n[k]) - borrow
                    if d < 0 {
                        x[k] = UInt8(d + 256)
                        borrow = 1
                    } else {
                        x[k] = UInt8(d)
                        borrow = 0
                    }
                    k -= 1
                }
            }
        }
        return x
    }
}
