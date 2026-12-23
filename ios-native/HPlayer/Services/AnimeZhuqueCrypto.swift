import CommonCrypto
import Compression
import CryptoKit
import Foundation
import Security

enum AnimeZhuqueCryptoError: LocalizedError, Equatable {
    case invalidBootstrapStego(String)
    case bootstrapVerificationFailed
    case invalidBootstrapConfig
    case invalidPayload(String)
    case hmacVerificationFailed
    case unsupportedProtocolVersion(UInt8)
    case unsupportedCompression(UInt8)
    case decompressionFailed
    case invalidAlgorithm(UInt8)
    case invalidKeyLength(algorithm: String, got: Int)
    case invalidPadding
    case invalidBase64
    case invalidPublicKey
    case rsaEncryptionFailed
    case aesFailed

    var errorDescription: String? {
        switch self {
        case .invalidBootstrapStego(let reason): return "配置图片解析失败：\(reason)"
        case .bootstrapVerificationFailed: return "配置图片校验失败"
        case .invalidBootstrapConfig: return "引导配置格式异常"
        case .invalidPayload(let reason): return "密文格式异常：\(reason)"
        case .hmacVerificationFailed: return "响应完整性校验失败"
        case .unsupportedProtocolVersion(let v): return "不支持的协议版本（\(v)）"
        case .unsupportedCompression(let f): return "不支持的压缩格式（\(f)）"
        case .decompressionFailed: return "响应解压失败"
        case .invalidAlgorithm(let id): return "未知的加密算法（0x\(String(id, radix: 16))）"
        case .invalidKeyLength(let algo, let got): return "\(algo) 密钥长度异常（\(got)）"
        case .invalidPadding: return "密文填充校验失败"
        case .invalidBase64: return "MagicBase64 解码失败"
        case .invalidPublicKey: return "登录公钥解析失败"
        case .rsaEncryptionFailed: return "密码加密失败"
        case .aesFailed: return "AES 解密失败"
        }
    }
}

struct AnimeZhuqueBootstrapConfig: Codable, Equatable {
    let masterSecret: String
    let signSecret: String
    let keyVersion: Int?
    let configVersion: Int64?
    let serverTime: Int64?
}

enum AnimeZhuqueCrypto {
    static let appId = "315891530526580736"
    static let addressingAppId = "2090385866238025728"
    static let payloadHex = "3a881c742789416a997ade9f1b84679a60b97b4906521e31859a046e3fe1b4ab"
    static let seedMaskHex = "21caab4890ce93bbb7a4231991fff4ddb434ed91730345e330f13b6a3c670fbf"
    static let bootstrapSlotSeconds: Int64 = 2_592_000

    private static let stegoMagic: [UInt8] = [0x89, 0x50, 0x43, 0x47] // \x89PCG

    // MARK: - Bootstrap 隐写解密

    static func parseBootstrapStego(_ jpeg: Data) throws -> (iv: Data, ciphertext: Data, mac: Data) {
        let bytes = [UInt8](jpeg)
        guard bytes.count >= 2 else {
            throw AnimeZhuqueCryptoError.invalidBootstrapStego("数据过短")
        }
        var eoiIndex: Int?
        for i in stride(from: bytes.count - 2, through: 0, by: -1) {
            if bytes[i] == 0xFF && bytes[i + 1] == 0xD9 {
                eoiIndex = i
                break
            }
        }
        guard let eoi = eoiIndex else {
            throw AnimeZhuqueCryptoError.invalidBootstrapStego("缺少 JPEG EOI 标记")
        }
        let tailStart = eoi + 2
        let tailCount = bytes.count - tailStart
        guard tailCount >= 56 else {
            throw AnimeZhuqueCryptoError.invalidBootstrapStego("隐写载荷过短")
        }
        for i in 0..<4 {
            guard bytes[tailStart + i] == stegoMagic[i] else {
                throw AnimeZhuqueCryptoError.invalidBootstrapStego("魔数不匹配")
            }
        }
        let plen = Int(readBE32(bytes, offset: tailStart + 4))
        guard plen > 0, plen % 16 == 0, plen == tailCount - 56 else {
            throw AnimeZhuqueCryptoError.invalidBootstrapStego("载荷长度无效")
        }
        let ivStart = tailStart + 8
        let ctStart = tailStart + 24
        let macStart = ctStart + plen
        return (
            iv: Data(bytes[ivStart..<ctStart]),
            ciphertext: Data(bytes[ctStart..<macStart]),
            mac: Data(bytes[macStart..<(macStart + 32)])
        )
    }

    static func deriveBootstrapCandidateKeys(appId: String = appId, nowSeconds: Int64) -> [Data] {
        let payload = dataFromHex(payloadHex)
        let mask = dataFromHex(seedMaskHex)
        let seed = Data(zip(payload, mask).map { $0 ^ $1 })
        let slot = nowSeconds / bootstrapSlotSeconds
        let symKey = SymmetricKey(data: seed)
        return [slot, slot - 1, slot + 1].map { candidateSlot in
            let info = Data("bootstrap:\(appId):\(candidateSlot)".utf8)
            var hmac = HMAC<SHA512>(key: symKey)
            hmac.update(data: info)
            return Data(hmac.finalize())
        }
    }

    static func decryptBootstrapConfig(
        jpeg: Data,
        appId: String = appId,
        nowSeconds: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> AnimeZhuqueBootstrapConfig {
        let stego = try parseBootstrapStego(jpeg)
        var signedPayload = Data()
        signedPayload.reserveCapacity(stego.iv.count + stego.ciphertext.count)
        signedPayload.append(stego.iv)
        signedPayload.append(stego.ciphertext)

        for candidate in deriveBootstrapCandidateKeys(appId: appId, nowSeconds: nowSeconds) {
            let macKey = candidate.subdata(in: 32..<64)
            let computed = hmacSHA256(key: macKey, message: signedPayload)
            guard constantTimeEqual(computed, stego.mac) else { continue }
            let encKey = candidate.subdata(in: 0..<32)
            let plaintext = try aes256CBCDecrypt(ciphertext: stego.ciphertext, key: encKey, iv: stego.iv)
            guard let config = try? JSONDecoder().decode(AnimeZhuqueBootstrapConfig.self, from: plaintext),
                  !config.masterSecret.isEmpty,
                  !config.signSecret.isEmpty else {
                throw AnimeZhuqueCryptoError.invalidBootstrapConfig
            }
            return config
        }
        throw AnimeZhuqueCryptoError.bootstrapVerificationFailed
    }

    // MARK: - 请求签名与登录密码 RSA 加密

    static func signRequest(
        timestampMs: String,
        nonce: String,
        appId: String = appId,
        signSecret: String
    ) -> String {
        AnimeCrypto.md5(timestampMs + nonce + appId + signSecret)
    }

    static func rsaEncryptPassword(_ password: String, publicKeyPEM: String) throws -> String {
        let base64Body = publicKeyPEM
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("-----") }
            .joined()
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let spkiDER = Data(base64Encoded: base64Body), !spkiDER.isEmpty else {
            throw AnimeZhuqueCryptoError.invalidPublicKey
        }
        let pkcs1DER = JuzhiCrypto.stripSPKIHeader(spkiDER)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        var keyError: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(pkcs1DER as CFData, attributes as CFDictionary, &keyError)
                ?? SecKeyCreateWithData(spkiDER as CFData, attributes as CFDictionary, &keyError) else {
            throw AnimeZhuqueCryptoError.invalidPublicKey
        }
        var encError: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(
            secKey,
            .rsaEncryptionPKCS1,
            Data(password.utf8) as CFData,
            &encError
        ) as Data? else {
            throw AnimeZhuqueCryptoError.rsaEncryptionFailed
        }
        return cipher.base64EncodedString()
    }

    // MARK: - 基础工具

    static func hmacSHA256(key: Data, message: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        var mac = HMAC<SHA256>(key: symKey)
        mac.update(data: message)
        return Data(mac.finalize())
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        let a = [UInt8](lhs)
        let b = [UInt8](rhs)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    static func aes256CBCDecrypt(ciphertext: Data, key: Data, iv: Data) throws -> Data {
        guard key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else {
            throw AnimeZhuqueCryptoError.aesFailed
        }
        let bufferSize = ciphertext.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var outLength: size_t = 0
        let status = key.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                ciphertext.withUnsafeBytes { ctPtr in
                    buffer.withUnsafeMutableBytes { outPtr in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count,
                            ivPtr.baseAddress,
                            ctPtr.baseAddress, ciphertext.count,
                            outPtr.baseAddress, bufferSize,
                            &outLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else {
            throw AnimeZhuqueCryptoError.aesFailed
        }
        buffer.count = outLength
        return buffer
    }

    static func dataFromHex(_ hex: String) -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let value = UInt8(hex[index..<next], radix: 16) {
                bytes.append(value)
            }
            index = next
        }
        return Data(bytes)
    }

    static func hexString(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    fileprivate static func readBE16(_ bytes: [UInt8], offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    fileprivate static func readBE32(_ bytes: [UInt8], offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    fileprivate static func readBE64(_ bytes: [UInt8], offset: Int) -> Int64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(bytes[offset + i])
        }
        return Int64(bitPattern: value)
    }

    fileprivate static func appendBE16(_ value: UInt16, to out: inout [UInt8]) {
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))
    }

    fileprivate static func appendBE32(_ value: UInt32, to out: inout [UInt8]) {
        out.append(UInt8((value >> 24) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))
    }

    fileprivate static func appendBE64(_ value: Int64, to out: inout [UInt8]) {
        let bits = UInt64(bitPattern: value)
        for shift in stride(from: 56, through: 0, by: -8) {
            out.append(UInt8((bits >> shift) & 0xFF))
        }
    }

    fileprivate static func readLE32(_ bytes: [UInt8], offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    fileprivate static func appendLE32(_ value: UInt32, to out: inout [UInt8]) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
    }
}

// MARK: - esdk-v3 纯 Swift 实现（100% 字节级对齐 libmagic_cipher.so）

enum AnimeEsdkV3 {
    static let sortedFingerprints: [UInt8] = [0x19, 0x3b, 0x75, 0x82, 0x9a, 0xe4]

    private static let wireCodeMaskLabel = Data("wire-code-mask".utf8)
    private static let payloadIntegrityLabel = Data("payload-integrity".utf8)
    private static let chunkMagic: [UInt8] = [0x45, 0x43, 0x53, 0x4D] // ECSM
    private static let defaultChunkSize = 65_536

    private static let magicBase64Alphabet: [UInt8] = Array("ghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/abcdef".utf8)
    private static let magicBase64DecodeTable: [Int] = {
        var table = [Int](repeating: -1, count: 256)
        for (idx, ch) in magicBase64Alphabet.enumerated() {
            table[Int(ch)] = idx
        }
        return table
    }()

    /// libmagic_cipher.so 文件偏移 0x13b84 处的自定义 Blowfish 初始 P[18] + S[4][256] 表（4168 字节，小端 UInt32）。
    /// SHA-256: 8db771263736ba4009df42755457a35af2554be0135f1d243be85d5eda392018
    static let blowfishTablesBase64 =
        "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"

    static func blowfishTablesData() -> Data {
        Data(base64Encoded: blowfishTablesBase64) ?? Data()
    }

    private static let initialBlowfishTables: (p: [UInt32], s: [[UInt32]]) = {
        let raw = [UInt8](blowfishTablesData())
        precondition(raw.count == 4168, "Blowfish 初始表长度必须为 4168 字节")
        var p = [UInt32](repeating: 0, count: 18)
        for i in 0..<18 {
            p[i] = AnimeZhuqueCrypto.readLE32(raw, offset: i * 4)
        }
        var s = [[UInt32]]()
        s.reserveCapacity(4)
        for box in 0..<4 {
            var arr = [UInt32](repeating: 0, count: 256)
            for i in 0..<256 {
                arr[i] = AnimeZhuqueCrypto.readLE32(raw, offset: 72 + (box * 256 + i) * 4)
            }
            s.append(arr)
        }
        return (p, s)
    }()

    static func keyLength(for fingerprint: UInt8) throws -> Int {
        switch fingerprint {
        case 0x19: return 16 // MagicRC4
        case 0x3b: return 44 // MagicChaCha20
        case 0x75: return 16 // MagicBlowfish
        case 0x82: return 0  // MagicBase64
        case 0x9a: return 16 // MagicTEA
        case 0xe4: return 8  // MagicXOR
        default: throw AnimeZhuqueCryptoError.invalidAlgorithm(fingerprint)
        }
    }

    // MARK: - 密钥派生与封包 / 解包

    static func deriveWireMask(secret: Data, slot: Int64) -> Data {
        var msg = [UInt8]()
        msg.reserveCapacity(8 + wireCodeMaskLabel.count)
        AnimeZhuqueCrypto.appendBE64(slot, to: &msg)
        msg.append(contentsOf: wireCodeMaskLabel)
        return AnimeZhuqueCrypto.hmacSHA256(key: secret, message: Data(msg))
    }

    static func obfuscateCode(_ code: Data, mask: Data) -> Data {
        var out = [UInt8](code)
        let maskBytes = [UInt8](mask)
        guard !maskBytes.isEmpty, out.count > 1 else { return Data(out) }
        for i in 1..<out.count {
            out[i] ^= maskBytes[(i - 1) % maskBytes.count]
        }
        return Data(out)
    }

    /// 精确复现 `libmagic_cipher.so` `magic_sdk_derive_code` 中输入 key 与输出 buffer 重叠时的原地 HMAC-SHA256。
    static func hmacSha256Aliased(key32: Data, message: Data) -> Data {
        let keyBytes = [UInt8](key32)
        var ipad = [UInt8](repeating: 0x36, count: 64)
        for i in 0..<min(32, keyBytes.count) {
            ipad[i] = keyBytes[i] ^ 0x36
        }
        var innerInput = Data(ipad)
        innerInput.append(message)
        let inner = [UInt8](Data(SHA256.hash(data: innerInput)))

        var opad = [UInt8](repeating: 0x5C, count: 64)
        for i in 0..<32 {
            opad[i] = inner[i] ^ 0x5C
        }
        var outerInput = Data(opad)
        outerInput.append(contentsOf: inner)
        return Data(SHA256.hash(data: outerInput))
    }

    static func deriveCode(secret: Data, nowSeconds: Int64, nodeCount: Int = 0) -> Data {
        let slot = nowSeconds / 3600
        var slotBytes = [UInt8]()
        AnimeZhuqueCrypto.appendBE64(slot, to: &slotBytes)
        let h = AnimeZhuqueCrypto.hmacSHA256(key: secret, message: Data(slotBytes))
        let hBytes = [UInt8](h)
        var count = nodeCount > 0 ? nodeCount : (Int(hBytes[1]) % 3) + 2
        count = max(2, min(8, count))

        var cur = h
        var code = [UInt8]()
        code.reserveCapacity(count + 1)
        code.append(UInt8(count))
        for i in 0..<count {
            let curFirst = cur[cur.startIndex]
            code.append(sortedFingerprints[Int(curFirst) % sortedFingerprints.count])
            cur = hmacSha256Aliased(key32: cur, message: Data([UInt8(i)]))
        }
        return Data(code)
    }

    static func encryptV3(
        secret: Data,
        plaintext: Data,
        nowSeconds: Int64 = Int64(Date().timeIntervalSince1970),
        randomBytes: ((Int) -> Data)? = nil
    ) throws -> Data {
        let slot = nowSeconds / 3600
        let code = deriveCode(secret: secret, nowSeconds: nowSeconds, nodeCount: 0)
        let codeBytes = [UInt8](code)
        let mask = deriveWireMask(secret: secret, slot: slot)
        let obfCode = [UInt8](obfuscateCode(code, mask: mask))

        let nodeFps = Array(codeBytes.dropFirst())
        var totalKeyLength = 0
        for fp in nodeFps {
            totalKeyLength += try keyLength(for: fp)
        }
        let randPool: [UInt8]
        if totalKeyLength > 0 {
            if let randomBytes {
                let supplied = [UInt8](randomBytes(totalKeyLength))
                guard supplied.count == totalKeyLength else {
                    throw AnimeZhuqueCryptoError.invalidPayload("随机密钥长度不匹配")
                }
                randPool = supplied
            } else {
                randPool = try secureRandomBytes(count: totalKeyLength)
            }
        } else {
            randPool = []
        }

        var keys = [Data]()
        keys.reserveCapacity(nodeFps.count)
        var serializedKeys = [UInt8]()
        var pos = 0
        for fp in nodeFps {
            let klen = try keyLength(for: fp)
            let k = Data(randPool[pos..<(pos + klen)])
            pos += klen
            keys.append(k)
            AnimeZhuqueCrypto.appendBE16(UInt16(klen), to: &serializedKeys)
            serializedKeys.append(contentsOf: k)
        }

        let chunked = plaintext.count > defaultChunkSize
        let ciphertext = chunked
            ? try chunkEncrypt(fingerprints: nodeFps, keys: keys, data: plaintext, chunkSize: defaultChunkSize)
            : try chainEncrypt(fingerprints: nodeFps, keys: keys, data: plaintext)

        var body = [UInt8]()
        body.reserveCapacity(13 + obfCode.count + serializedKeys.count + ciphertext.count)
        body.append(0x03)
        body.append(chunked ? 0x01 : 0x00)
        AnimeZhuqueCrypto.appendBE64(slot, to: &body)
        body.append(UInt8(obfCode.count))
        body.append(contentsOf: obfCode)
        AnimeZhuqueCrypto.appendBE16(UInt16(serializedKeys.count), to: &body)
        body.append(contentsOf: serializedKeys)
        body.append(contentsOf: ciphertext)

        let bodyData = Data(body)
        var macInput = Data()
        macInput.reserveCapacity(payloadIntegrityLabel.count + bodyData.count)
        macInput.append(payloadIntegrityLabel)
        macInput.append(bodyData)
        let mac = AnimeZhuqueCrypto.hmacSHA256(key: secret, message: macInput)

        var result = bodyData
        result.append(mac)
        return result
    }

    static func decryptV3(secret: Data, payload: Data) throws -> Data {
        let bytes = [UInt8](payload)
        guard bytes.count >= 47 else {
            throw AnimeZhuqueCryptoError.invalidPayload("长度不足")
        }
        let bodyBytes = Array(bytes[0..<(bytes.count - 32)])
        let macBytes = Data(bytes[(bytes.count - 32)..<bytes.count])

        var macInput = Data()
        macInput.reserveCapacity(payloadIntegrityLabel.count + bodyBytes.count)
        macInput.append(payloadIntegrityLabel)
        macInput.append(contentsOf: bodyBytes)
        let expectedMAC = AnimeZhuqueCrypto.hmacSHA256(key: secret, message: macInput)
        guard AnimeZhuqueCrypto.constantTimeEqual(expectedMAC, macBytes) else {
            throw AnimeZhuqueCryptoError.hmacVerificationFailed
        }

        let version = bodyBytes[0]
        guard version == 3 else {
            throw AnimeZhuqueCryptoError.unsupportedProtocolVersion(version)
        }
        let flags = bodyBytes[1]
        if flags >= 8 {
            throw AnimeZhuqueCryptoError.unsupportedCompression(flags)
        }
        let compressionBits = flags & 0x06
        if compressionBits != 0 && compressionBits != 0x02 {
            throw AnimeZhuqueCryptoError.unsupportedCompression(flags)
        }

        let slot = AnimeZhuqueCrypto.readBE64(bodyBytes, offset: 2)
        let codeLen = Int(bodyBytes[10])
        let klenOffset = 11 + codeLen
        guard klenOffset + 2 <= bodyBytes.count else {
            throw AnimeZhuqueCryptoError.invalidPayload("code 段越界")
        }
        let obfCode = Data(bodyBytes[11..<klenOffset])
        let serializedKeysLen = Int(AnimeZhuqueCrypto.readBE16(bodyBytes, offset: klenOffset))
        let keysStart = klenOffset + 2
        let ctStart = keysStart + serializedKeysLen
        guard ctStart <= bodyBytes.count else {
            throw AnimeZhuqueCryptoError.invalidPayload("keys 段越界")
        }

        let code = [UInt8](obfuscateCode(obfCode, mask: deriveWireMask(secret: secret, slot: slot)))
        guard !code.isEmpty else {
            throw AnimeZhuqueCryptoError.invalidPayload("code 为空")
        }
        let nodeCount = Int(code[0])
        guard code.count >= nodeCount + 1 else {
            throw AnimeZhuqueCryptoError.invalidPayload("code 节点数不匹配")
        }
        let nodeFps = Array(code[1..<(1 + nodeCount)])

        let keysData = Array(bodyBytes[keysStart..<ctStart])
        var keys = [Data]()
        keys.reserveCapacity(nodeCount)
        var pos = 0
        while pos + 2 <= keysData.count && keys.count < nodeCount {
            let ln = Int(AnimeZhuqueCrypto.readBE16(keysData, offset: pos))
            pos += 2
            guard pos + ln <= keysData.count else {
                throw AnimeZhuqueCryptoError.invalidPayload("单个密钥长度越界")
            }
            keys.append(Data(keysData[pos..<(pos + ln)]))
            pos += ln
        }
        guard keys.count == nodeCount else {
            throw AnimeZhuqueCryptoError.invalidPayload("密钥数量不足")
        }

        let ct = Data(bodyBytes[ctStart..<bodyBytes.count])
        let decrypted = (flags & 1) != 0
            ? try chunkDecrypt(fingerprints: nodeFps, keys: keys, data: ct)
            : try chainDecrypt(fingerprints: nodeFps, keys: keys, data: ct)

        if compressionBits == 0x02 {
            return try decompressZlib(decrypted)
        }
        return decrypted
    }

    // MARK: - 加密链与分块

    private static func chainEncrypt(fingerprints: [UInt8], keys: [Data], data: Data) throws -> Data {
        var current = data
        for (fp, key) in zip(fingerprints, keys) {
            current = try encryptNode(fingerprint: fp, key: key, data: current)
        }
        return current
    }

    private static func chainDecrypt(fingerprints: [UInt8], keys: [Data], data: Data) throws -> Data {
        var current = data
        for (fp, key) in zip(fingerprints, keys).reversed() {
            current = try decryptNode(fingerprint: fp, key: key, data: current)
        }
        return current
    }

    private static func chunkEncrypt(fingerprints: [UInt8], keys: [Data], data: Data, chunkSize: Int) throws -> Data {
        let bytes = [UInt8](data)
        let chunkCount = bytes.isEmpty ? 0 : (bytes.count + chunkSize - 1) / chunkSize
        var out = [UInt8]()
        out.append(contentsOf: chunkMagic)
        AnimeZhuqueCrypto.appendBE32(UInt32(chunkSize), to: &out)
        AnimeZhuqueCrypto.appendBE32(UInt32(chunkCount), to: &out)
        for i in 0..<chunkCount {
            let start = i * chunkSize
            let end = min(start + chunkSize, bytes.count)
            let chunk = try chainEncrypt(fingerprints: fingerprints, keys: keys, data: Data(bytes[start..<end]))
            AnimeZhuqueCrypto.appendBE32(UInt32(chunk.count), to: &out)
            out.append(contentsOf: chunk)
        }
        return Data(out)
    }

    private static func chunkDecrypt(fingerprints: [UInt8], keys: [Data], data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, Array(bytes[0..<4]) == chunkMagic else {
            throw AnimeZhuqueCryptoError.invalidPayload("ECSM 分块魔数异常")
        }
        let chunkCount = Int(AnimeZhuqueCrypto.readBE32(bytes, offset: 8))
        var offset = 12
        var out = Data()
        for _ in 0..<chunkCount {
            guard offset + 4 <= bytes.count else {
                throw AnimeZhuqueCryptoError.invalidPayload("ECSM 分块长度越界")
            }
            let len = Int(AnimeZhuqueCrypto.readBE32(bytes, offset: offset))
            offset += 4
            guard offset + len <= bytes.count else {
                throw AnimeZhuqueCryptoError.invalidPayload("ECSM 分块数据越界")
            }
            let piece = try chainDecrypt(fingerprints: fingerprints, keys: keys, data: Data(bytes[offset..<(offset + len)]))
            out.append(piece)
            offset += len
        }
        return out
    }

    private static func encryptNode(fingerprint: UInt8, key: Data, data: Data) throws -> Data {
        switch fingerprint {
        case 0x19: return try magicRC4(key: key, data: data)
        case 0x3b: return try magicChaCha20(key: key, data: data)
        case 0x75: return try magicBlowfishEncrypt(key: key, data: data)
        case 0x82: return magicBase64Encode(data)
        case 0x9a: return try magicTEAEncrypt(key: key, data: data)
        case 0xe4: return try magicXOREncrypt(key: key, data: data)
        default: throw AnimeZhuqueCryptoError.invalidAlgorithm(fingerprint)
        }
    }

    private static func decryptNode(fingerprint: UInt8, key: Data, data: Data) throws -> Data {
        switch fingerprint {
        case 0x19: return try magicRC4(key: key, data: data)
        case 0x3b: return try magicChaCha20(key: key, data: data)
        case 0x75: return try magicBlowfishDecrypt(key: key, data: data)
        case 0x82: return try magicBase64Decode(data)
        case 0x9a: return try magicTEADecrypt(key: key, data: data)
        case 0xe4: return try magicXORDecrypt(key: key, data: data)
        default: throw AnimeZhuqueCryptoError.invalidAlgorithm(fingerprint)
        }
    }

    // MARK: - 6 个自定义密码算法

    static func magicXOREncrypt(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 8 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicXOR", got: k.count)
        }
        let src = [UInt8](data)
        var out = [UInt8](repeating: 0, count: src.count)
        var prev: UInt8 = 0x5A
        for i in 0..<src.count {
            let x = src[i] ^ (prev &+ UInt8(truncatingIfNeeded: i)) ^ k[i & 7]
            let c = (x << 3) | (x >> 5)
            out[i] = c
            prev = c
        }
        return Data(out)
    }

    static func magicXORDecrypt(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 8 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicXOR", got: k.count)
        }
        let src = [UInt8](data)
        var out = [UInt8](repeating: 0, count: src.count)
        var prev: UInt8 = 0x5A
        for i in 0..<src.count {
            let c = src[i]
            let x = (c >> 3) | (c << 5)
            out[i] = x ^ (prev &+ UInt8(truncatingIfNeeded: i)) ^ k[i & 7]
            prev = c
        }
        return Data(out)
    }

    static func magicRC4(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 16 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicRC4", got: k.count)
        }
        var s = [UInt8](repeating: 0, count: 256)
        for i in 0..<256 {
            s[i] = UInt8((i + 13) & 0xFF)
        }
        var j: UInt8 = 0
        for i in 0..<256 {
            j = j &+ s[i] &+ k[i & 15] &+ UInt8(i ^ 0xAA)
            s.swapAt(i, Int(j))
        }
        let src = [UInt8](data)
        var out = [UInt8](repeating: 0, count: src.count)
        var a: UInt8 = 0x11
        var b: UInt8 = 0x22
        for idx in 0..<src.count {
            a = a &+ b &+ 1
            b = b &+ s[Int(a)]
            s.swapAt(Int(a), Int(b))
            let kIndex = (s[Int(a)] &+ s[Int(b)]) ^ k[idx & 15]
            out[idx] = src[idx] ^ s[Int(kIndex)]
        }
        return Data(out)
    }

    static func magicBase64Encode(_ data: Data) -> Data {
        let src = [UInt8](data)
        let n = src.count
        var out = [UInt8]()
        out.reserveCapacity((n * 4 + 2) / 3)
        var i = 0
        while i + 3 <= n {
            let v = (UInt32(src[i]) << 16) | (UInt32(src[i + 1]) << 8) | UInt32(src[i + 2])
            out.append(magicBase64Alphabet[Int((v >> 18) & 63)])
            out.append(magicBase64Alphabet[Int((v >> 12) & 63)])
            out.append(magicBase64Alphabet[Int((v >> 6) & 63)])
            out.append(magicBase64Alphabet[Int(v & 63)])
            i += 3
        }
        let rem = n - i
        if rem == 1 {
            let v = UInt32(src[i]) << 16
            out.append(magicBase64Alphabet[Int((v >> 18) & 63)])
            out.append(magicBase64Alphabet[Int((v >> 12) & 63)])
        } else if rem == 2 {
            let v = (UInt32(src[i]) << 16) | (UInt32(src[i + 1]) << 8)
            out.append(magicBase64Alphabet[Int((v >> 18) & 63)])
            out.append(magicBase64Alphabet[Int((v >> 12) & 63)])
            out.append(magicBase64Alphabet[Int((v >> 6) & 63)])
        }
        return Data(out)
    }

    static func magicBase64Decode(_ data: Data) throws -> Data {
        let src = [UInt8](data)
        let n = src.count
        var out = [UInt8]()
        out.reserveCapacity((n * 3) / 4)
        var i = 0
        while i + 4 <= n {
            let c0 = magicBase64DecodeTable[Int(src[i])]
            let c1 = magicBase64DecodeTable[Int(src[i + 1])]
            let c2 = magicBase64DecodeTable[Int(src[i + 2])]
            let c3 = magicBase64DecodeTable[Int(src[i + 3])]
            guard c0 >= 0, c1 >= 0, c2 >= 0, c3 >= 0 else {
                throw AnimeZhuqueCryptoError.invalidBase64
            }
            let v = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3
            out.append(UInt8((v >> 16) & 0xFF))
            out.append(UInt8((v >> 8) & 0xFF))
            out.append(UInt8(v & 0xFF))
            i += 4
        }
        let rem = n - i
        if rem == 1 {
            throw AnimeZhuqueCryptoError.invalidBase64
        } else if rem == 2 {
            let c0 = magicBase64DecodeTable[Int(src[i])]
            let c1 = magicBase64DecodeTable[Int(src[i + 1])]
            guard c0 >= 0, c1 >= 0 else { throw AnimeZhuqueCryptoError.invalidBase64 }
            let v = (c0 << 18) | (c1 << 12)
            out.append(UInt8((v >> 16) & 0xFF))
        } else if rem == 3 {
            let c0 = magicBase64DecodeTable[Int(src[i])]
            let c1 = magicBase64DecodeTable[Int(src[i + 1])]
            let c2 = magicBase64DecodeTable[Int(src[i + 2])]
            guard c0 >= 0, c1 >= 0, c2 >= 0 else { throw AnimeZhuqueCryptoError.invalidBase64 }
            let v = (c0 << 18) | (c1 << 12) | (c2 << 6)
            out.append(UInt8((v >> 16) & 0xFF))
            out.append(UInt8((v >> 8) & 0xFF))
        }
        return Data(out)
    }

    static func magicTEAEncrypt(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 16 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicTEA", got: k.count)
        }
        let k0 = AnimeZhuqueCrypto.readBE32(k, offset: 0)
        let k1 = AnimeZhuqueCrypto.readBE32(k, offset: 4)
        let k2 = AnimeZhuqueCrypto.readBE32(k, offset: 8)
        let k3 = AnimeZhuqueCrypto.readBE32(k, offset: 12)

        var padded = [UInt8](data)
        let pad = 8 - (padded.count & 7)
        padded.append(contentsOf: repeatElement(UInt8(pad), count: pad))

        var out = [UInt8]()
        out.reserveCapacity(padded.count)
        let delta: UInt32 = 0xB7E1_5163
        for offset in stride(from: 0, to: padded.count, by: 8) {
            var v0 = AnimeZhuqueCrypto.readBE32(padded, offset: offset)
            var v1 = AnimeZhuqueCrypto.readBE32(padded, offset: offset + 4)
            var sum: UInt32 = 0
            for _ in 0..<32 {
                sum = sum &+ delta
                v0 = v0 &+ (((v1 << 5) &+ k0) ^ (v1 &+ sum) ^ ((v1 >> 3) &+ k1))
                v1 = v1 &+ (((v0 << 5) &+ k2) ^ (v0 &+ sum) ^ ((v0 >> 3) &+ k3))
            }
            AnimeZhuqueCrypto.appendBE32(v0, to: &out)
            AnimeZhuqueCrypto.appendBE32(v1, to: &out)
        }
        return Data(out)
    }

    static func magicTEADecrypt(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 16 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicTEA", got: k.count)
        }
        let src = [UInt8](data)
        guard !src.isEmpty, src.count % 8 == 0 else {
            throw AnimeZhuqueCryptoError.invalidPayload("MagicTEA 密文长度非 8 的倍数")
        }
        let k0 = AnimeZhuqueCrypto.readBE32(k, offset: 0)
        let k1 = AnimeZhuqueCrypto.readBE32(k, offset: 4)
        let k2 = AnimeZhuqueCrypto.readBE32(k, offset: 8)
        let k3 = AnimeZhuqueCrypto.readBE32(k, offset: 12)

        var out = [UInt8]()
        out.reserveCapacity(src.count)
        let delta: UInt32 = 0xB7E1_5163
        for offset in stride(from: 0, to: src.count, by: 8) {
            var v0 = AnimeZhuqueCrypto.readBE32(src, offset: offset)
            var v1 = AnimeZhuqueCrypto.readBE32(src, offset: offset + 4)
            var sum: UInt32 = delta &* 32
            for _ in 0..<32 {
                v1 = v1 &- (((v0 << 5) &+ k2) ^ (v0 &+ sum) ^ ((v0 >> 3) &+ k3))
                v0 = v0 &- (((v1 << 5) &+ k0) ^ (v1 &+ sum) ^ ((v1 >> 3) &+ k1))
                sum = sum &- delta
            }
            AnimeZhuqueCrypto.appendBE32(v0, to: &out)
            AnimeZhuqueCrypto.appendBE32(v1, to: &out)
        }
        return try stripPKCS7Block8(out)
    }

    static func magicChaCha20(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 44 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicChaCha20", got: k.count)
        }
        let constants: [UInt32] = [0x6967_416D, 0x4843_2063, 0x6168_4341, 0x754F_5220] // "mAgic CHACha ROu"
        var base = [UInt32](repeating: 0, count: 16)
        for i in 0..<4 { base[i] = constants[i] }
        for i in 0..<8 { base[4 + i] = AnimeZhuqueCrypto.readLE32(k, offset: i * 4) }
        for i in 0..<3 { base[13 + i] = AnimeZhuqueCrypto.readLE32(k, offset: 32 + i * 4) }

        let src = [UInt8](data)
        var out = [UInt8](repeating: 0, count: src.count)
        var counter: UInt32 = 1

        @inline(__always)
        func rotl(_ x: UInt32, _ n: UInt32) -> UInt32 {
            (x << n) | (x >> (32 - n))
        }

        @inline(__always)
        func quarterRound(_ w: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            w[a] = w[a] &+ w[b]; w[d] = rotl(w[d] ^ w[a], 15)
            w[c] = w[c] &+ w[d]; w[b] = rotl(w[b] ^ w[c], 11)
            w[a] = w[a] &+ w[b]; w[d] = rotl(w[d] ^ w[a], 9)
            w[c] = w[c] &+ w[d]; w[b] = rotl(w[b] ^ w[c], 6)
        }

        var keystream = [UInt8]()
        keystream.reserveCapacity(64)

        for offset in stride(from: 0, to: src.count, by: 64) {
            base[12] = counter
            var w = base
            for _ in 0..<10 {
                quarterRound(&w, 0, 4, 8, 12)
                quarterRound(&w, 1, 5, 9, 13)
                quarterRound(&w, 2, 6, 10, 14)
                quarterRound(&w, 3, 7, 11, 15)
                quarterRound(&w, 0, 5, 10, 15)
                quarterRound(&w, 1, 6, 11, 12)
                quarterRound(&w, 2, 7, 8, 13)
                quarterRound(&w, 3, 4, 9, 14)
            }
            keystream.removeAll(keepingCapacity: true)
            for i in 0..<16 {
                AnimeZhuqueCrypto.appendLE32(w[i] &+ base[i], to: &keystream)
            }
            let end = min(offset + 64, src.count)
            for i in 0..<(end - offset) {
                out[offset + i] = src[offset + i] ^ keystream[i]
            }
            counter = counter &+ 1
        }
        return Data(out)
    }

    static func magicBlowfishEncrypt(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 16 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicBlowfish", got: k.count)
        }
        let (p, s) = blowfishExpandKey(k)
        var padded = [UInt8](data)
        let pad = 8 - (padded.count & 7)
        padded.append(contentsOf: repeatElement(UInt8(pad), count: pad))

        var out = [UInt8]()
        out.reserveCapacity(padded.count)
        for offset in stride(from: 0, to: padded.count, by: 8) {
            let l = AnimeZhuqueCrypto.readBE32(padded, offset: offset)
            let r = AnimeZhuqueCrypto.readBE32(padded, offset: offset + 4)
            let (el, er) = blowfishEncryptBlock(p: p, s: s, left: l, right: r)
            AnimeZhuqueCrypto.appendBE32(el, to: &out)
            AnimeZhuqueCrypto.appendBE32(er, to: &out)
        }
        return Data(out)
    }

    static func magicBlowfishDecrypt(key: Data, data: Data) throws -> Data {
        let k = [UInt8](key)
        guard k.count == 16 else {
            throw AnimeZhuqueCryptoError.invalidKeyLength(algorithm: "MagicBlowfish", got: k.count)
        }
        let src = [UInt8](data)
        guard !src.isEmpty, src.count % 8 == 0 else {
            throw AnimeZhuqueCryptoError.invalidPayload("MagicBlowfish 密文长度非 8 的倍数")
        }
        let (p, s) = blowfishExpandKey(k)
        var out = [UInt8]()
        out.reserveCapacity(src.count)
        for offset in stride(from: 0, to: src.count, by: 8) {
            var l = AnimeZhuqueCrypto.readBE32(src, offset: offset)
            var r = AnimeZhuqueCrypto.readBE32(src, offset: offset + 4)
            for i in stride(from: 17, through: 2, by: -1) {
                l ^= p[i]
                let f = blowfishF(s, l)
                r ^= f
                swap(&l, &r)
            }
            let outL = r ^ p[0]
            let outR = l ^ p[1]
            AnimeZhuqueCrypto.appendBE32(outL, to: &out)
            AnimeZhuqueCrypto.appendBE32(outR, to: &out)
        }
        return try stripPKCS7Block8(out)
    }

    @inline(__always)
    private static func blowfishF(_ s: [[UInt32]], _ x: UInt32) -> UInt32 {
        let a = Int((x >> 24) & 0xFF)
        let b = Int((x >> 16) & 0xFF)
        let c = Int((x >> 8) & 0xFF)
        let d = Int(x & 0xFF)
        return ((s[0][a] &+ s[1][b]) ^ s[2][c]) &+ s[3][d]
    }

    @inline(__always)
    private static func blowfishEncryptBlock(p: [UInt32], s: [[UInt32]], left: UInt32, right: UInt32) -> (UInt32, UInt32) {
        var l = left
        var r = right
        for i in 0..<16 {
            l ^= p[i]
            r ^= blowfishF(s, l)
            swap(&l, &r)
        }
        return (r ^ p[17], l ^ p[16])
    }

    private static func blowfishExpandKey(_ key: [UInt8]) -> (p: [UInt32], s: [[UInt32]]) {
        var p = initialBlowfishTables.p
        var s = initialBlowfishTables.s
        var idx = 0
        for i in 0..<18 {
            var word: UInt32 = 0
            for _ in 0..<4 {
                word = (word << 8) | UInt32(key[idx])
                idx = (idx + 1) % key.count
            }
            p[i] ^= word
        }
        var l: UInt32 = 0
        var r: UInt32 = 0
        for i in stride(from: 0, to: 18, by: 2) {
            (l, r) = blowfishEncryptBlock(p: p, s: s, left: l, right: r)
            p[i] = l
            p[i + 1] = r
        }
        for box in 0..<4 {
            for i in stride(from: 0, to: 256, by: 2) {
                (l, r) = blowfishEncryptBlock(p: p, s: s, left: l, right: r)
                s[box][i] = l
                s[box][i + 1] = r
            }
        }
        return (p, s)
    }

    private static func stripPKCS7Block8(_ bytes: [UInt8]) throws -> Data {
        guard let last = bytes.last else { throw AnimeZhuqueCryptoError.invalidPadding }
        let pad = Int(last)
        guard pad >= 1, pad <= 8, pad <= bytes.count else {
            throw AnimeZhuqueCryptoError.invalidPadding
        }
        for i in (bytes.count - pad)..<bytes.count where bytes[i] != last {
            throw AnimeZhuqueCryptoError.invalidPadding
        }
        return Data(bytes[0..<(bytes.count - pad)])
    }

    private static func secureRandomBytes(count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw AnimeZhuqueCryptoError.invalidPayload("随机密钥生成失败")
        }
        return bytes
    }

    private static func decompressZlib(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { return Data() }
        // 若带标准 2 字节 zlib 头与 4 字节 Adler-32 尾，先剥离以供 Apple COMPRESSION_ZLIB 解压 raw deflate
        let rawDeflate: [UInt8]
        if bytes.count >= 6,
           (bytes[0] & 0x0F) == 0x08,
           ((Int(bytes[0]) << 8) | Int(bytes[1])) % 31 == 0 {
            rawDeflate = Array(bytes[2..<(bytes.count - 4)])
        } else {
            rawDeflate = bytes
        }
        return try rawDeflate.withUnsafeBufferPointer { srcPtr in
            guard let baseAddress = srcPtr.baseAddress else { return Data() }
            var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0, src_ptr: baseAddress, src_size: srcPtr.count, state: nil)
            let status = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            guard status == COMPRESSION_STATUS_OK else {
                throw AnimeZhuqueCryptoError.decompressionFailed
            }
            defer { compression_stream_destroy(&stream) }

            let chunkSize = 64 * 1024
            var dstBuffer = [UInt8](repeating: 0, count: chunkSize)
            var output = Data()
            stream.src_ptr = baseAddress
            stream.src_size = srcPtr.count
            while true {
                let res = dstBuffer.withUnsafeMutableBufferPointer { dstPtr -> compression_status in
                    stream.dst_ptr = dstPtr.baseAddress!
                    stream.dst_size = chunkSize
                    return compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
                if res == COMPRESSION_STATUS_END {
                    return output
                }
                if res == COMPRESSION_STATUS_ERROR || (produced == 0 && stream.src_size == 0) {
                    throw AnimeZhuqueCryptoError.decompressionFailed
                }
            }
        }
    }
}
