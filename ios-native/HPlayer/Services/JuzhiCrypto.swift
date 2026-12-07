import CommonCrypto
import Foundation
import Security

enum JuzhiCryptoError: LocalizedError {
    case invalidKey
    case encryptionFailed
    case decryptionFailed
    case invalidProtobuf

    var errorDescription: String? {
        switch self {
        case .invalidKey: return "密钥格式错误"
        case .encryptionFailed: return "请求加密失败"
        case .decryptionFailed: return "响应解密失败"
        case .invalidProtobuf: return "数据解析失败"
        }
    }
}

/// 橘汁 v3.0.8.0 网络协议加解密与随机串工具。
/// - 静态常量提取自 `com.hive.module.MaxApplication.attachBaseContext` 与 APK `CERT.RSA`。
/// - AES 统一使用 AES-256-ECB + PKCS7Padding（对应 APK `p123o00OoO00.OooO0O0`）。
/// - RSA 统一使用 RSA-1024/2048 X.509 SPKI 公钥 + PKCS1Padding（对应 APK `p123o00OoO00.OooO`）。
enum JuzhiCrypto {
    static let packageName = "com.asjdhjhd.mgd.p3"
    static let versionCode = "3080"
    static let versionName = "3.0.8.0"

    /// AES-256-ECB 密钥：解密 `MaxApplication.SAFE_SECRET_KEY` 得到，亦与服务端 `app.config.aeskey` 一致
    static let safeSecretKey = "OC1A06E197EF10CF3F6058CA7A803B5E"

    /// SecureRequest 与 tag/list 外层解密密钥：
    /// 由 `CERT.RSA` MD5/SHA1 + 包名 + versionCode 经 `KEY2+KEY3+KEY5+MAX_ENCRYPT_KEY+Md1khdaF` AES-256-ECB 加密，
    /// 再做 Base64 后取首尾各 16 位转大写（对应 APK `p105o00OOOo.OooO0OO.OooO0Oo`）。
    static let safeCode = "ZU1DSFFWNENKMDYXVUQRN0ZJDUC4PQ=="

    /// 一级 RSA-1024 公钥（SPKI Base64，用于 `/api/v5/find/app/zone` 握手换取二级公钥）
    static let firstLevelPublicKey =
        "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCr8SzZhjYy+rsya1K09t8d2K50" +
        "pWFoBkgUqMpKOiW+3IEVKd4eTdvg9RSOjQ82kypL6R9BnsmrS1V8s4PVDwjQbUtY" +
        "hTPPC9Hz16qY7rpD6m0d2vr09/UpWQ5uOy9PR0QTrsioveZ+DIe9jc3C+zBCu/kZ" +
        "SY/R8stwJoiitki3gwIDAQAB"

    /// `RSAPublic` 5 片中伪片段的位置（1 = 忽略 `str1`，拼接 `str2+str3+str4+str5`）
    static let fakeKeyPosition = 1

    /// 生成 `length - 1` 个互不重复的字母数字字符并追加 `=`（对应 APK `o00O.OooO00o.OooO0Oo`）。
    static func randomToken(length: Int) -> String {
        guard length > 1 else { return "=" }
        var pool = Array("1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        var rng = SystemRandomNumberGenerator()
        pool.shuffle(using: &rng)
        return String(pool.prefix(min(length - 1, pool.count))) + "="
    }

    // MARK: - AES-256-ECB PKCS7

    static func aes256ECBEncrypt(_ plaintext: String, key: String) throws -> String {
        guard let keyData = key.data(using: .utf8),
              let plainData = plaintext.data(using: .utf8) else {
            throw JuzhiCryptoError.invalidKey
        }
        let out = try cryptECB(operation: CCOperation(kCCEncrypt), data: plainData, key: keyData)
        return out.base64EncodedString()
    }

    static func aes256ECBDecrypt(_ base64Cipher: String, key: String) throws -> String {
        let cleaned = base64Cipher
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let keyData = key.data(using: .utf8),
              let cipherData = Data(base64Encoded: cleaned) else {
            throw JuzhiCryptoError.decryptionFailed
        }
        let out = try cryptECB(operation: CCOperation(kCCDecrypt), data: cipherData, key: keyData)
        guard let text = String(data: out, encoding: .utf8) else {
            throw JuzhiCryptoError.decryptionFailed
        }
        return text
    }

    /// 双层 AES-256-ECB 响应解密（对应 APK `ResponseDecodeManager.OooO0o0`）：先用 `safeCode`，再用 `safeSecretKey`。
    static func decryptDoubleAES(_ base64Cipher: String) throws -> String {
        let inner = try aes256ECBDecrypt(base64Cipher, key: safeCode)
        return try aes256ECBDecrypt(inner, key: safeSecretKey)
    }

    private static func cryptECB(operation: CCOperation, data: Data, key: Data) throws -> Data {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 || key.count == kCCKeySizeAES256 else {
            throw JuzhiCryptoError.invalidKey
        }
        let bufferSize = data.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var outLength: size_t = 0
        let status = key.withUnsafeBytes { keyPtr in
            data.withUnsafeBytes { dataPtr in
                buffer.withUnsafeMutableBytes { outPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                        keyPtr.baseAddress, key.count,
                        nil,
                        dataPtr.baseAddress, data.count,
                        outPtr.baseAddress, bufferSize,
                        &outLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw operation == CCOperation(kCCEncrypt)
                ? JuzhiCryptoError.encryptionFailed
                : JuzhiCryptoError.decryptionFailed
        }
        buffer.count = outLength
        return buffer
    }

    // MARK: - RSA PKCS#1 v1.5 公钥加密

    static func rsaEncrypt(_ plaintext: String, spkiBase64: String) throws -> String {
        let clean = spkiBase64.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let spkiDER = Data(base64Encoded: clean),
              let plainData = plaintext.data(using: .utf8) else {
            throw JuzhiCryptoError.invalidKey
        }
        let pkcs1DER = stripSPKIHeader(spkiDER)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        var keyError: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(pkcs1DER as CFData, attributes as CFDictionary, &keyError)
                ?? SecKeyCreateWithData(spkiDER as CFData, attributes as CFDictionary, &keyError) else {
            throw JuzhiCryptoError.invalidKey
        }
        var encError: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, plainData as CFData, &encError) as Data? else {
            throw JuzhiCryptoError.encryptionFailed
        }
        return cipher.base64EncodedString()
    }

    /// 剥离 X.509 `SubjectPublicKeyInfo` 外壳，兼容 1024-bit（22 字节头）和 2048-bit（24 字节头）RSA 公钥。
    static func stripSPKIHeader(_ der: Data) -> Data {
        let bytes = [UInt8](der)
        var i = 0
        guard i < bytes.count, bytes[i] == 0x30 else { return der }
        i += 1
        guard readASN1Length(bytes, &i) != nil else { return der }
        // 跳过 AlgorithmIdentifier SEQUENCE
        guard i < bytes.count, bytes[i] == 0x30 else { return der }
        i += 1
        guard let algLen = readASN1Length(bytes, &i), i + algLen < bytes.count else { return der }
        i += algLen
        // 读取 BIT STRING (0x03)
        guard i < bytes.count, bytes[i] == 0x03 else { return der }
        i += 1
        guard let bitLen = readASN1Length(bytes, &i), bitLen > 1, i + bitLen <= bytes.count else { return der }
        // 跳过 unused bits 字节 (0x00)
        guard bytes[i] == 0x00 else { return der }
        return Data(bytes[(i + 1)..<(i + bitLen)])
    }

    private static func readASN1Length(_ bytes: [UInt8], _ index: inout Int) -> Int? {
        guard index < bytes.count else { return nil }
        let first = Int(bytes[index])
        index += 1
        if first < 0x80 { return first }
        let octets = first & 0x7F
        guard octets > 0, octets <= 4, index + octets <= bytes.count else { return nil }
        var length = 0
        for _ in 0..<octets {
            length = (length << 8) | Int(bytes[index])
            index += 1
        }
        return length
    }

    /// 拼接二级公钥（按 `fakePos` 丢弃 1 片伪片段，对应 APK `p105o00OOOo.OooO0OO.OooO0O0`）。
    static func assembleSecondLevelPublicKey(str1: String, str2: String, str3: String, str4: String, str5: String,
                                             fakePos: Int = fakeKeyPosition) -> String {
        switch fakePos {
        case 1: return str2 + str3 + str4 + str5
        case 2: return str1 + str3 + str4 + str5
        case 3: return str1 + str2 + str4 + str5
        case 4: return str1 + str2 + str3 + str5
        default: return ""
        }
    }

    /// 构造 `SecureRequestProto.SecureRequest` 二进制请求体（对应 APK `o00O.OooO00o.OooOO0`）。
    static func makeSecureRequestBody(queryString: String,
                                      timestampMs: Int64? = nil,
                                      randomStr: String? = nil,
                                      fakeStr: String? = nil) throws -> Data {
        let ts = timestampMs ?? Int64(Date().timeIntervalSince1970 * 1000)
        let rand = randomStr ?? randomToken(length: 8)
        let fake = fakeStr ?? randomToken(length: 20)
        let encrypted = try aes256ECBEncrypt("\(queryString)\(ts)", key: safeCode)
        let combined = rand + encrypted
        guard combined.count >= 20 else { throw JuzhiCryptoError.encryptionFailed }
        let splitIdx = combined.index(combined.startIndex, offsetBy: 20)
        let part1 = String(combined[..<splitIdx])
        let part2 = String(combined[splitIdx...])

        var writer = JuzhiProtoWriter()
        writer.writeString(field: 1, value: part1) // aes_encrypt1
        writer.writeString(field: 2, value: part2) // aes_encrypt2
        writer.writeString(field: 3, value: fake)  // aes_fakestr
        writer.writeInt64(field: 4, value: ts)     // timestamp
        writer.writeString(field: 5, value: rand)  // random_str
        return writer.data
    }

    /// 构造 `RSARequestProto.RSARequest` 二进制请求体（用于 `/api/v5/find/app/zone`）。
    static func makeRSARequestBody(timestampMs: Int64? = nil,
                                   randomStr: String? = nil,
                                   fake1: String? = nil,
                                   fake2: String? = nil) throws -> Data {
        let ts = timestampMs ?? Int64(Date().timeIntervalSince1970 * 1000)
        let rand = randomStr ?? randomToken(length: 16)
        let sign = try rsaEncrypt("\(ts)\(rand)", spkiBase64: firstLevelPublicKey)

        var writer = JuzhiProtoWriter()
        writer.writeInt64(field: 1, value: ts)
        writer.writeString(field: 2, value: sign)
        writer.writeString(field: 3, value: fake1 ?? randomToken(length: 16))
        writer.writeString(field: 4, value: rand)
        writer.writeString(field: 5, value: fake2 ?? randomToken(length: 16))
        return writer.data
    }

    /// Java `URLEncoder.encode(str, "UTF-8")` 等价编码（仅保留字母数字与 `- _ . *`，空格转 `+`）。
    static func formURLEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.* ")
        let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        return encoded.replacingOccurrences(of: " ", with: "+")
    }
}

// MARK: - 轻量 ProtoBuf 编解码（零第三方依赖）

struct JuzhiProtoWriter {
    private(set) var data = Data()

    mutating func writeVarint(_ value: UInt64) {
        var v = value
        while v > 0x7F {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }

    mutating func writeInt64(field: Int, value: Int64) {
        writeVarint(UInt64((field << 3) | 0))
        writeVarint(UInt64(bitPattern: value))
    }

    mutating func writeBytes(field: Int, value: Data) {
        writeVarint(UInt64((field << 3) | 2))
        writeVarint(UInt64(value.count))
        data.append(value)
    }

    mutating func writeString(field: Int, value: String) {
        writeBytes(field: field, value: Data(value.utf8))
    }

    mutating func writeFloat(field: Int, value: Float) {
        writeVarint(UInt64((field << 3) | 5))
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
}

enum JuzhiProtoValue: Equatable {
    case varint(UInt64)
    case fixed64(UInt64)
    case bytes(Data)
    case fixed32(UInt32)

    var intValue: Int {
        if case .varint(let v) = self { return Int(Int64(bitPattern: v)) }
        return 0
    }

    var int64Value: Int64 {
        if case .varint(let v) = self { return Int64(bitPattern: v) }
        return 0
    }

    var boolValue: Bool {
        if case .varint(let v) = self { return v != 0 }
        return false
    }

    var floatValue: Float {
        if case .fixed32(let bits) = self { return Float(bitPattern: bits) }
        if case .fixed64(let bits) = self { return Float(Double(bitPattern: bits)) }
        return 0
    }

    var stringValue: String {
        if case .bytes(let data) = self { return String(data: data, encoding: .utf8) ?? "" }
        return ""
    }

    var dataValue: Data {
        if case .bytes(let data) = self { return data }
        return Data()
    }
}

struct JuzhiProtoField: Equatable {
    let number: Int
    let value: JuzhiProtoValue
}

enum JuzhiProtoReader {
    static func parse(_ data: Data) throws -> [JuzhiProtoField] {
        let bytes = [UInt8](data)
        var i = 0
        var fields: [JuzhiProtoField] = []
        while i < bytes.count {
            let tag = try readVarint(bytes, &i)
            let number = Int(tag >> 3)
            let wireType = Int(tag & 0x07)
            guard number > 0 else { throw JuzhiCryptoError.invalidProtobuf }
            switch wireType {
            case 0:
                fields.append(JuzhiProtoField(number: number, value: .varint(try readVarint(bytes, &i))))
            case 1:
                guard i + 8 <= bytes.count else { throw JuzhiCryptoError.invalidProtobuf }
                var v: UInt64 = 0
                for b in (0..<8).reversed() { v = (v << 8) | UInt64(bytes[i + b]) }
                i += 8
                fields.append(JuzhiProtoField(number: number, value: .fixed64(v)))
            case 2:
                let length = Int(try readVarint(bytes, &i))
                guard length >= 0, i + length <= bytes.count else { throw JuzhiCryptoError.invalidProtobuf }
                fields.append(JuzhiProtoField(number: number, value: .bytes(Data(bytes[i..<(i + length)]))))
                i += length
            case 5:
                guard i + 4 <= bytes.count else { throw JuzhiCryptoError.invalidProtobuf }
                var v: UInt32 = 0
                for b in (0..<4).reversed() { v = (v << 8) | UInt32(bytes[i + b]) }
                i += 4
                fields.append(JuzhiProtoField(number: number, value: .fixed32(v)))
            default:
                throw JuzhiCryptoError.invalidProtobuf
            }
        }
        return fields
    }

    private static func readVarint(_ bytes: [UInt8], _ index: inout Int) throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 { return result }
            shift += 7
            if shift >= 64 { throw JuzhiCryptoError.invalidProtobuf }
        }
        throw JuzhiCryptoError.invalidProtobuf
    }
}
