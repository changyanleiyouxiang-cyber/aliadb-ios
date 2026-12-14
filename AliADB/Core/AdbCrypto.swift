import Foundation
import Security

/// ADB 认证密钥：生成 / 持久化 RSA-2048 私钥，产出设备可识别的 Android 公钥 blob
final class AdbCrypto {
    static let shared = AdbCrypto()

    private let keyTag = "com.ali.adb.rsakey"
    private(set) var privateKey: SecKey?
    private lazy var cachedPublicBlob: Data? = buildAndroidPublicKeyBlob()

    private init() {
        privateKey = AdbCrypto.loadKey(tag: keyTag) ?? AdbCrypto.createKey(tag: keyTag)
    }

    var hasKey: Bool { privateKey != nil }

    // MARK: Keychain

    private static func loadKey(tag: String) -> SecKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(tag.utf8),
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let key = item {
            return (key as! SecKey)
        }
        return nil
    }

    private static func createKey(tag: String) -> SecKey? {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: Data(tag.utf8)
            ]
        ]
        var error: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attrs as CFDictionary, &error)
    }

    /// 重新生成密钥（车机换了 / 授权异常时使用）
    func regenerate() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(keyTag.utf8),
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA
        ]
        SecItemDelete(query as CFDictionary)
        privateKey = AdbCrypto.createKey(tag: keyTag)
        cachedPublicBlob = buildAndroidPublicKeyBlob()
    }

    // MARK: 签名

    func sign(token: Data) -> Data? {
        guard let key = privateKey else { return nil }
        let algorithm = SecKeyAlgorithm.rsaSignatureMessagePKCS1v15SHA1
        guard SecKeyIsAlgorithmSupported(key, .sign, algorithm) else { return nil }
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, algorithm, token as CFData, &error) else {
            return nil
        }
        return signature as Data
    }

    /// AUTH 报文 payload：base64(公钥结构) + '\0'
    func publicKeyPayload() -> Data? {
        guard let blob = cachedPublicBlob else { return nil }
        var data = blob.base64EncodedData()
        data.append(0)
        return data
    }

    /// 公钥指纹（用于在车机授权弹窗里核对）
    var keyFingerprint: String {
        guard let blob = cachedPublicBlob else { return "无密钥" }
        let crc = CRC32.compute(blob)
        return String(format: "%08X", crc)
    }

    // MARK: Android RSAPublicKey 结构构造（524 字节）

    private func buildAndroidPublicKeyBlob() -> Data? {
        guard let key = privateKey,
              let publicKey = SecKeyCopyPublicKey(key) else { return nil }
        var error: Unmanaged<CFError>?
        guard let der = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else { return nil }
        guard let (modulus, exponent) = AdbCrypto.parseRSAPublicKeyDER(der) else { return nil }

        // modulus 补齐/截断到 256 字节（大端）
        var n = modulus
        if n.count > 256 { n = n.suffix(256) }
        if n.count < 256 { n = Data(repeating: 0, count: 256 - n.count) + n }

        // little-endian 32bit word 数组
        var words = [UInt32](repeating: 0, count: 64)
        for i in 0..<64 {
            let start = 256 - (i + 1) * 4
            var v: UInt32 = 0
            for k in 0..<4 {
                v = (v << 8) | UInt32(n[n.startIndex + start + k])
            }
            words[i] = v
        }

        let nLow = words[0]
        // 牛顿迭代求 n^-1 mod 2^32
        var inv: UInt32 = 1
        for _ in 0..<5 {
            inv = inv &* (2 &- (nLow &* inv))
        }
        let n0inv: UInt32 = 0 &- inv

        let rr = AdbCrypto.rr(words: words)   // 2^4096 mod n，little-endian words

        var blob = Data(capacity: 524)
        blob.appendLE(UInt32(64))
        blob.appendLE(n0inv)
        for w in words { blob.appendLE(w) }
        for w in rr { blob.appendLE(w) }
        blob.appendLE(exponent)
        return blob
    }

    /// rr = R^2 mod n，R = 2^2048。以倍增取模实现，避免引入大数库
    private static func rr(words: [UInt32]) -> [UInt32] {
        var acc = [UInt32](repeating: 0, count: 64)
        acc[0] = 1
        for _ in 0..<4096 {
            var carry: UInt32 = 0
            for i in 0..<64 {
                let v = acc[i]
                acc[i] = (v << 1) | carry
                carry = v >> 31
            }
            if carry != 0 || compare(acc, words) >= 0 {
                var borrow: UInt64 = 0
                for i in 0..<64 {
                    let a = UInt64(acc[i])
                    let b = UInt64(words[i]) + borrow
                    if a >= b {
                        acc[i] = UInt32(a - b)
                        borrow = 0
                    } else {
                        acc[i] = UInt32(a &+ (UInt64(1) << 32) &- b)
                        borrow = 1
                    }
                }
            }
        }
        return acc
    }

    private static func compare(_ a: [UInt32], _ b: [UInt32]) -> Int {
        var i = 63
        while i >= 0 {
            if a[i] != b[i] { return a[i] > b[i] ? 1 : -1 }
            i -= 1
        }
        return 0
    }

    /// 解析 PKCS#1 RSAPublicKey DER：SEQUENCE { INTEGER n, INTEGER e }
    private static func parseRSAPublicKeyDER(_ der: Data) -> (Data, UInt32)? {
        var bytes = [UInt8](der)
        var idx = 0

        func readTag() -> UInt8? {
            guard idx < bytes.count else { return nil }
            let t = bytes[idx]; idx += 1
            return t
        }
        func readLength() -> Int? {
            guard idx < bytes.count else { return nil }
            var len = Int(bytes[idx]); idx += 1
            if len & 0x80 != 0 {
                let n = len & 0x7F
                len = 0
                for _ in 0..<n {
                    guard idx < bytes.count else { return nil }
                    len = (len << 8) | Int(bytes[idx]); idx += 1
                }
            }
            return len
        }
        func readInteger() -> Data? {
            guard readTag() == 0x02 else { return nil }
            guard let len = readLength(), idx + len <= bytes.count else { return nil }
            var value = Data(bytes[idx..<(idx + len)])
            idx += len
            while value.count > 1 && value.first == 0x00 { value.removeFirst() }
            return value
        }

        guard readTag() == 0x30 else { return nil }
        guard readLength() != nil else { return nil }
        guard let n = readInteger() else { return nil }
        guard let eData = readInteger() else { return nil }
        var e: UInt32 = 0
        for byte in eData { e = (e << 8) | UInt32(byte) }
        return (n, e)
    }
}
