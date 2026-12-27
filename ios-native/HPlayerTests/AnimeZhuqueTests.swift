import CommonCrypto
import CryptoKit
import Foundation
import Security
import XCTest
@testable import HPlayer

final class AnimeZhuqueTests: XCTestCase {
    private let testMasterSecret = "7b94a2ab809388c89cdee6751701e638"
    private let testSignSecret = "b7a599975b90ac560466466fa8a3021f"
    private let testTimestamp: Int64 = 1_700_000_000

    // MARK: - Blowfish 表与 6 个自定义算法黄金向量

    func testBlowfishTablesIntegrity() {
        let data = AnimeEsdkV3.blowfishTablesData()
        XCTAssertEqual(data.count, 4168)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "8db771263736ba4009df42755457a35af2554be0135f1d243be85d5eda392018")
    }

    func testAllSixCiphersMatchGoldenVectorsAndRoundTrip() throws {
        let sample = Data("Hello, ZhuQue v1!".utf8)

        let xorKey = Data(1...8)
        let xorCT = try AnimeEsdkV3.magicXOREncrypt(key: xorKey, data: sample)
        XCTAssertEqual(AnimeZhuqueCrypto.hexString(from: xorCT), "98f7b4fe4313f155a1ee5588a7949ea4a4")
        XCTAssertEqual(try AnimeEsdkV3.magicXORDecrypt(key: xorKey, data: xorCT), sample)

        let rc4Key = Data(1...16)
        let rc4CT = try AnimeEsdkV3.magicRC4(key: rc4Key, data: sample)
        XCTAssertEqual(AnimeZhuqueCrypto.hexString(from: rc4CT), "074863e909796b139439740740a3e5985b")
        XCTAssertEqual(try AnimeEsdkV3.magicRC4(key: rc4Key, data: rc4CT), sample)

        let b64CT = AnimeEsdkV3.magicBase64Encode(sample)
        XCTAssertEqual(AnimeZhuqueCrypto.hexString(from: b64CT), "796d4259486d63596f6c56554a426c374679683873796b")
        XCTAssertEqual(try AnimeEsdkV3.magicBase64Decode(b64CT), sample)

        let teaKey = Data(1...16)
        let teaCT = try AnimeEsdkV3.magicTEAEncrypt(key: teaKey, data: sample)
        XCTAssertEqual(AnimeZhuqueCrypto.hexString(from: teaCT), "2b61ebad9af878dd814281dbc259dc3507b16993fbeef26d")
        XCTAssertEqual(try AnimeEsdkV3.magicTEADecrypt(key: teaKey, data: teaCT), sample)

        let chachaKey = Data(1...44)
        let chachaCT = try AnimeEsdkV3.magicChaCha20(key: chachaKey, data: sample)
        XCTAssertEqual(AnimeZhuqueCrypto.hexString(from: chachaCT), "1ad65e0d2e7f4514e27bd332ad03dba183")
        XCTAssertEqual(try AnimeEsdkV3.magicChaCha20(key: chachaKey, data: chachaCT), sample)

        let bfKey = Data(1...16)
        let bfCT = try AnimeEsdkV3.magicBlowfishEncrypt(key: bfKey, data: sample)
        XCTAssertEqual(AnimeZhuqueCrypto.hexString(from: bfCT), "415c1c279fc4bca1b24fb24326af34c05f16b05d4d1ccaa7")
        XCTAssertEqual(try AnimeEsdkV3.magicBlowfishDecrypt(key: bfKey, data: bfCT), sample)

        for length in [0, 1, 2, 3, 7, 8, 9, 100] {
            let input = Data((0..<length).map { UInt8(($0 * 17 + 31) & 0xFF) })
            XCTAssertEqual(try AnimeEsdkV3.magicXORDecrypt(key: xorKey, data: AnimeEsdkV3.magicXOREncrypt(key: xorKey, data: input)), input)
            XCTAssertEqual(try AnimeEsdkV3.magicRC4(key: rc4Key, data: AnimeEsdkV3.magicRC4(key: rc4Key, data: input)), input)
            XCTAssertEqual(try AnimeEsdkV3.magicBase64Decode(AnimeEsdkV3.magicBase64Encode(input)), input)
            XCTAssertEqual(try AnimeEsdkV3.magicTEADecrypt(key: teaKey, data: AnimeEsdkV3.magicTEAEncrypt(key: teaKey, data: input)), input)
            XCTAssertEqual(try AnimeEsdkV3.magicChaCha20(key: chachaKey, data: AnimeEsdkV3.magicChaCha20(key: chachaKey, data: input)), input)
            XCTAssertEqual(try AnimeEsdkV3.magicBlowfishDecrypt(key: bfKey, data: AnimeEsdkV3.magicBlowfishEncrypt(key: bfKey, data: input)), input)
        }
    }

    // MARK: - esdk-v3 黄金密文、派生码、分块与 HMAC 校验

    func testEsdkV3DecryptsGoldenVectorsAndMatchesDeriveCode() throws {
        let secret = Data(testMasterSecret.utf8)
        let vectors: [(ts: Int64, plaintext: String, hex: String)] = [
            (
                1_700_000_000,
                "{}",
                "0300000000000007349e03026388000c00000008a31c06bd463e3923959d7d8c6a32cb794ffdf0c6b55fe8cbf502699f62e9d0154a29f9a177077cacb45d94"
            ),
            (
                1_700_003_600,
                "{\"taskCode\":\"daily_sign\"}",
                "0300000000000007349f0504a6a2cb4f005400000010a31c06bd463e3923bc1aadbde48b1697002c6c080717373b819a068f32b7a6b38b6b38729647cfde01c2ce28b26c57472737f5c3561a1761185bd8589a430010ce0bba75891ff9ec60148d4bd4a09ee231f007e17e2fc79cdaa650ae4a3e60186b61c5942df40dc1e381368e945384b9664e09bfd368eca376194236a3b2e9749a61d1b46d55f7f82c69d864aa1f0282086759589676a5bd"
            ),
            (
                1_700_007_200,
                "{\"coinBalance\":1460,\"todaySigned\":true}",
                "030000000000000734a00504638694430028000000000010a31c06bd463e3923bc1aadbde48b169700106c080717373b819a068f32b7a6b38b6b7c451b62cd2e3c41a2a2dd1d18b62f9efc5573b89de1549f5a83a9859ff86e319f8f4ca1f9c60037c793969a3b078faf0faf3692a04d112d7a116f671a2baf77f9fa37112c6017c60e300396ce94def3a9560c4da22920541ad30bc0cbb0ff56ac6fb86ae248"
            ),
        ]

        for vector in vectors {
            let ct = AnimeZhuqueCrypto.dataFromHex(vector.hex)
            let decrypted = try AnimeEsdkV3.decryptV3(secret: secret, payload: ct)
            XCTAssertEqual(String(data: decrypted, encoding: .utf8), vector.plaintext)

            let bytes = [UInt8](ct)
            let codeLen = Int(bytes[10])
            let obfCode = Data(bytes[11..<(11 + codeLen)])
            let slot = vector.ts / 3600
            let decodedCode = AnimeEsdkV3.obfuscateCode(obfCode, mask: AnimeEsdkV3.deriveWireMask(secret: secret, slot: slot))
            XCTAssertEqual(AnimeEsdkV3.deriveCode(secret: secret, nowSeconds: vector.ts), decodedCode)
        }
    }

    func testEsdkV3ChunkedRoundTripAndTamperDetection() throws {
        let secret = Data(testMasterSecret.utf8)
        let large = Data((0..<70_000).map { UInt8(($0 * 37 + 11) & 0xFF) })
        let ct = try AnimeEsdkV3.encryptV3(secret: secret, plaintext: large, nowSeconds: testTimestamp)
        XCTAssertEqual(ct[0], 3)
        XCTAssertEqual(ct[1], 1, "超过 65536 字节必须启用分块标志")
        let pt = try AnimeEsdkV3.decryptV3(secret: secret, payload: ct)
        XCTAssertEqual(pt, large)

        var tampered = ct
        tampered[tampered.count / 2] ^= 0x01
        XCTAssertThrowsError(try AnimeEsdkV3.decryptV3(secret: secret, payload: tampered)) { error in
            XCTAssertEqual(error as? AnimeZhuqueCryptoError, .hmacVerificationFailed)
        }
    }

    // MARK: - Bootstrap 隐写、签名与 RSA 密码加密

    func testBootstrapStegoDecryptsCurrentAndPreviousSlotAndRejectsTamper() throws {
        let configJSON = """
        {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)","keyVersion":1,"configVersion":1779383134,"serverTime":1700000000}
        """
        let configData = Data(configJSON.utf8)
        for slotOffset in [Int64(0), Int64(-1)] {
            let jpeg = try makeBootstrapJPEG(
                configData: configData,
                nowSeconds: testTimestamp + slotOffset * AnimeZhuqueCrypto.bootstrapSlotSeconds
            )
            let decoded = try AnimeZhuqueCrypto.decryptBootstrapConfig(jpeg: jpeg, nowSeconds: testTimestamp)
            XCTAssertEqual(decoded.masterSecret, testMasterSecret)
            XCTAssertEqual(decoded.signSecret, testSignSecret)
        }

        var tampered = try makeBootstrapJPEG(configData: configData, nowSeconds: testTimestamp)
        tampered[tampered.count - 1] ^= 0xFF
        XCTAssertThrowsError(try AnimeZhuqueCrypto.decryptBootstrapConfig(jpeg: tampered, nowSeconds: testTimestamp)) { error in
            XCTAssertEqual(error as? AnimeZhuqueCryptoError, .bootstrapVerificationFailed)
        }
    }

    func testRequestSignatureAndRSAPasswordEncryption() throws {
        let sig = AnimeZhuqueCrypto.signRequest(
            timestampMs: "1700000000123",
            nonce: "0123456789abcdef0123456789abcdef",
            signSecret: testSignSecret
        )
        XCTAssertEqual(sig.count, 32)
        XCTAssertEqual(
            sig,
            AnimeCrypto.md5("17000000001230123456789abcdef0123456789abcdef\(AnimeZhuqueCrypto.appId)\(testSignSecret)")
        )

        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
        ]
        var genError: Unmanaged<CFError>?
        let privateKey = try XCTUnwrap(SecKeyCreateRandomKey(attrs as CFDictionary, &genError))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        let pkcs1DER = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
        let spkiHeader: [UInt8] = [
            0x30, 0x82, 0x01, 0x22,
            0x30, 0x0D,
            0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
            0x05, 0x00,
            0x03, 0x82, 0x01, 0x0F, 0x00,
        ]
        var spkiDER = Data(spkiHeader)
        spkiDER.append(pkcs1DER)
        let pem = "-----BEGIN PUBLIC KEY-----\n\(spkiDER.base64EncodedString())\n-----END PUBLIC KEY-----"

        let encoded = try AnimeZhuqueCrypto.rsaEncryptPassword("secret-pass!", publicKeyPEM: pem)
        XCTAssertEqual(encoded.count, 344)
        let cipher = try XCTUnwrap(Data(base64Encoded: encoded))
        XCTAssertEqual(cipher.count, 256)
        let plain = try XCTUnwrap(SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, cipher as CFData, nil) as Data?)
        XCTAssertEqual(String(data: plain, encoding: .utf8), "secret-pass!")
    }

    // MARK: - 任务模型解析

    func testNewV1TaskItemParsing() throws {
        let dailySign = try XCTUnwrap(AnimeTask(json: [
            "id": "100",
            "taskCode": "daily_sign",
            "name": "每日签到",
            "taskType": 1,
            "rewardType": 1,
            "rewardAmount": 30,
            "dailyLimit": 1,
            "completedCount": 1,
            "status": 1,
            "entryVisible": true,
        ]))
        XCTAssertTrue(dailySign.isSign)
        XCTAssertFalse(dailySign.isAdTask)
        XCTAssertFalse(dailySign.canClaimDirectly)
        XCTAssertTrue(dailySign.finished)
        XCTAssertEqual(dailySign.coin, 30)
        XCTAssertEqual(dailySign.rewardLabel, "+30 金币")

        let adVip = try XCTUnwrap(AnimeTask(json: [
            "id": "315897920875909121",
            "taskCode": "watch_ad_vip",
            "name": "看广告领会员",
            "taskType": 2,
            "rewardType": 2,
            "rewardAmount": 6,
            "dailyLimit": 3,
            "completedCount": 0,
            "status": 0,
            "progress": ["current": 1, "total": 3],
            "entryVisible": true,
        ]))
        XCTAssertTrue(adVip.isAdTask)
        XCTAssertFalse(adVip.canClaimDirectly)
        XCTAssertFalse(adVip.finished)
        XCTAssertEqual(adVip.coin, 0)
        XCTAssertEqual(adVip.done, 1)
        XCTAssertEqual(adVip.total, 3)
        XCTAssertEqual(adVip.rewardLabel, "+6 小时会员")

        let adCoin = try XCTUnwrap(AnimeTask(json: [
            "id": "329809607389908992",
            "taskCode": "watch_ad_coin",
            "name": "看广告领金币",
            "taskType": 2,
            "rewardType": 1,
            "rewardAmount": 200,
            "dailyLimit": 3,
            "completedCount": 0,
            "status": 0,
        ]))
        XCTAssertTrue(adCoin.isAdTask)
        XCTAssertEqual(adCoin.coin, 200)
        XCTAssertEqual(adCoin.rewardLabel, "+200 金币")

        let adCasting = try XCTUnwrap(AnimeTask(json: [
            "id": "373448632385380352",
            "taskCode": "watch_ad_casting",
            "name": "看广告补充投屏时长",
            "taskType": 2,
            "rewardType": 6,
            "rewardAmount": 360,
            "dailyLimit": 10,
            "completedCount": 0,
            "status": 0,
        ]))
        XCTAssertTrue(adCasting.isAdTask)
        XCTAssertEqual(adCasting.coin, 0)
        XCTAssertEqual(adCasting.rewardLabel, "+360 分钟投屏")

        let adDownload = try XCTUnwrap(AnimeTask(json: [
            "id": "324822257889902592",
            "taskCode": "watch_ad_unlock_download",
            "name": "看广告解锁下载",
            "taskType": 2,
            "rewardType": 5,
            "rewardAmount": 20,
            "dailyLimit": 10,
            "completedCount": 0,
            "status": 0,
        ]))
        XCTAssertTrue(adDownload.isAdTask)
        XCTAssertEqual(adDownload.coin, 0)
        XCTAssertEqual(adDownload.rewardLabel, "+20 次下载")

        let normalShare = try XCTUnwrap(AnimeTask(json: [
            "id": "555",
            "taskCode": "share_app",
            "name": "分享应用",
            "taskType": 3,
            "rewardType": 1,
            "rewardAmount": 50,
            "dailyLimit": 1,
            "completedCount": 0,
            "status": 0,
        ]))
        XCTAssertFalse(normalShare.isSign)
        XCTAssertFalse(normalShare.isAdTask)
        XCTAssertTrue(normalShare.canClaimDirectly)
        XCTAssertEqual(normalShare.rewardLabel, "+50 金币")
    }

    // MARK: - AnimeZhuqueClient 端到端 Mock（RoutedURLProtocol）

    func testClientEndToEndFlow() async throws {
        let store = InMemoryTokenStore()
        let (pem, privateKey) = try makeRSAKeyPairPEM()
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )

        var sawBootstrapPlatform = false
        var sawLoginPasswordDecrypted = false
        var sawSignInBearer = false
        var sawCompleteTaskCode = false

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""

            if path == "/api/v1/resolve" {
                return .json([
                    "code": 200,
                    "data": [
                        "endpoints": [
                            "polyvision": [
                                ["protocol": "https", "host": "api.test.local", "port": 443]
                            ]
                        ]
                    ],
                ])
            }

            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                sawBootstrapPlatform = query.contains("platform=android")
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }

            let reqBody = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]

            switch path {
            case "/api/v1/app/client/auth/encryptKey":
                return self.encryptedReply(["code": 200, "success": true, "data": ["publicKey": pem]], secret: secret)
            case "/api/v1/app/client/auth/login":
                if let pwB64 = reqBody["password"] as? String,
                   let cipher = Data(base64Encoded: pwB64),
                   let plain = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, cipher as CFData, nil) as Data?,
                   String(data: plain, encoding: .utf8) == "my-secret" {
                    sawLoginPasswordDecrypted = true
                }
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "token": "v1-token-1",
                        "refreshToken": "v1-refresh-1",
                        "expireTime": 1_800_000_000,
                        "user": ["id": "10", "name": "Tester", "coin": 1340],
                    ],
                ], secret: secret)
            case "/api/v1/app/client/vipCenter/wallet/info":
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["coinBalance": 1460, "totalEarned": 1460, "totalSpent": 0, "totalCharged": 0],
                ], secret: secret)
            case "/api/v1/app/client/vipCenter/task/list":
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "coinBalance": 1460,
                        "todaySigned": false,
                        "currentSignDays": 9,
                        "continuousSignDays": 9,
                        "redeemTargetCoins": 600,
                        "redeemTargetLabel": "再攒 600 可兑换 VIP-3天",
                        "tasks": [
                            ["id": "1", "taskCode": "daily_sign", "name": "每日签到", "taskType": 1, "rewardType": 1, "rewardAmount": 120, "dailyLimit": 1, "completedCount": 0, "status": 0],
                            ["id": "2", "taskCode": "share_app", "name": "分享给好友", "taskType": 3, "rewardType": 1, "rewardAmount": 50, "dailyLimit": 1, "completedCount": 0, "status": 0],
                        ],
                    ],
                ], secret: secret)
            case "/api/v1/app/client/vipCenter/signIn/calendar":
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "todaySigned": false,
                        "continuousSignDays": 9,
                        "currentDay": 7,
                        "nextReward": 120,
                        "days": [
                            ["day": 1, "coins": 30, "signed": true, "isToday": false],
                            ["day": 7, "coins": 120, "signed": false, "isToday": true],
                        ],
                    ],
                ], secret: secret)
            case "/api/v1/app/client/vipCenter/task/signIn":
                sawSignInBearer = request.value(forHTTPHeaderField: "Authorization") == "Bearer v1-token-1"
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["success": true, "message": "签到成功", "rewardAmount": 120, "newSignDays": 10],
                ], secret: secret)
            case "/api/v1/app/client/vipCenter/task/complete":
                sawCompleteTaskCode = (reqBody["taskCode"] as? String) == "share_app" && (reqBody["taskId"] as? String) == "2"
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["success": true, "message": "领取成功", "rewardType": 1, "rewardAmount": 50, "viewCredit": 0],
                ], secret: secret)
            default:
                return RoutedURLProtocol.Reply(status: 404)
            }
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: store,
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let login = try await client.login(account: "a@b.com", password: "my-secret", accountType: "email")
        XCTAssertEqual(login.token, "v1-token-1")
        XCTAssertTrue(sawBootstrapPlatform)
        XCTAssertTrue(sawLoginPasswordDecrypted)

        let wallet = try await client.fetchWalletInfo()
        XCTAssertEqual(wallet.coinBalance, 1460)
        XCTAssertEqual(wallet.totalEarned, 1460)

        let taskList = try await client.fetchTaskList()
        XCTAssertEqual(taskList.tasks.count, 2)
        XCTAssertEqual(taskList.redeemTargetLabel, "再攒 600 可兑换 VIP-3天")

        let calendar = try await client.fetchSignInCalendar()
        XCTAssertEqual(calendar.nextReward, 120)
        XCTAssertEqual(calendar.days.count, 2)

        let signResult = try await client.signIn()
        XCTAssertTrue(sawSignInBearer)
        XCTAssertEqual(signResult.rewardAmount, 120)
        XCTAssertEqual(signResult.newSignDays, 10)

        let completeResult = try await client.completeTask(taskId: "2", taskCode: "share_app")
        XCTAssertTrue(sawCompleteTaskCode)
        XCTAssertEqual(completeResult.rewardAmount, 50)
    }

    func testClientRefreshesTokenOn4013AndRetries() async throws {
        let store = InMemoryTokenStore(accessToken: "expired-token", refreshToken: "refresh-token-1")
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        var walletAttempts = 0
        var sawRefresh = false

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/auth/refreshToken" {
                let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                sawRefresh = (body["refreshToken"] as? String) == "refresh-token-1"
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "success": true,
                        "message": "ok",
                        "token": "fresh-token-2",
                        "refreshToken": "refresh-token-2",
                        "expireTime": 1_800_000_000,
                        "refreshExpireTime": 1_900_000_000,
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/wallet/info" {
                walletAttempts += 1
                if request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-token-2" {
                    return self.encryptedReply([
                        "code": 200,
                        "success": true,
                        "data": ["coinBalance": 2000, "totalEarned": 2000, "totalSpent": 0, "totalCharged": 0],
                    ], secret: secret)
                }
                return self.encryptedReply(["code": 4013, "msg": "无效的令牌或缺失"], secret: secret, status: 401)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: store,
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let wallet = try await client.fetchWalletInfo()
        XCTAssertTrue(sawRefresh)
        XCTAssertEqual(walletAttempts, 2)
        XCTAssertEqual(wallet.coinBalance, 2000)
        XCTAssertEqual(store.accessToken, "fresh-token-2")
        XCTAssertEqual(store.refreshToken, "refresh-token-2")
    }

    func testClientExchangesLegacyTokenWhenV1TokenMissing() async throws {
        let store = InMemoryTokenStore()
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        var sawExchange = false

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/auth/exchangeLegacyToken" {
                let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                sawExchange = (body["legacyToken"] as? String) == "legacy.jwt.token"
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "token": "exchanged-token",
                        "refreshToken": "exchanged-refresh",
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/wallet/info" {
                if request.value(forHTTPHeaderField: "Authorization") == "Bearer exchanged-token" {
                    return self.encryptedReply([
                        "code": 200,
                        "success": true,
                        "data": ["coinBalance": 888, "totalEarned": 888, "totalSpent": 0, "totalCharged": 0],
                    ], secret: secret)
                }
                return self.encryptedReply(["code": 4013, "msg": "无效的令牌或缺失"], secret: secret, status: 401)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: store,
            legacyTokenProvider: { "legacy.jwt.token" },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let wallet = try await client.fetchWalletInfo()
        XCTAssertTrue(sawExchange)
        XCTAssertEqual(wallet.coinBalance, 888)
        XCTAssertEqual(store.accessToken, "exchanged-token")
    }

    // MARK: - Section 9 播放链路、ID 映射、v2 清单、画质切换、内容与弹幕/评论

    func testIdMappingResolveAndSnowflakePassthrough() async throws {
        let suiteName = "test.zhuque.idmapping.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        var mappingCalls = 0

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/video/idMapping" {
                mappingCalls += 1
                let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                let oldIds = body["oldIds"] as? [String] ?? []
                let items: [[String: Any]] = oldIds.map { oldId in
                    if oldId == "180167" {
                        return ["oldId": oldId, "newId": "318186654005588011", "status": "mapped"]
                    }
                    return ["oldId": oldId, "status": "notFound"]
                }
                return self.encryptedReply(["code": 200, "success": true, "data": ["items": items]], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: InMemoryTokenStore(),
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) },
            idMappingDefaults: defaults
        )

        let direct = await client.resolveV1VideoId(for: 318186697634738205)
        XCTAssertEqual(direct, "318186697634738205")
        XCTAssertEqual(mappingCalls, 0)

        let mapped = await client.resolveV1VideoId(for: 180167)
        XCTAssertEqual(mapped, "318186654005588011")
        XCTAssertEqual(mappingCalls, 1)

        // 第二次命中缓存，不再请求服务端
        let cached = await client.resolveV1VideoId(for: 180167)
        XCTAssertEqual(cached, "318186654005588011")
        XCTAssertEqual(mappingCalls, 1)

        let missing = await client.resolveV1VideoId(for: 25343)
        XCTAssertNil(missing)
        XCTAssertEqual(mappingCalls, 2)
    }

    func testAutoQualityRanksAllowedResolutionsAndHonorsExplicitSelection() {
        let choices: [AnimeV1QualityOption] = [
            .init(quality: "720p", label: "高清", isDefault: true),
            .init(quality: "4k", label: "4K 超清", isVipOnly: true, requiredLevelId: "vip"),
            .init(quality: "fhd", label: "1080P 高清"),
            .init(quality: "premium", label: "8K", isVipOnly: true, requiredLevelId: "svip")
        ]
        func best(_ level: String, preferred: String? = nil) -> String? {
            let info = AnimeVipCenterInfo(json: [
                "isVip": !level.isEmpty, "currentLevelId": level,
                "tiers": [["levelId": "vip", "levelCode": 1], ["levelId": "svip", "levelCode": 2]]
            ])
            let access = AnimeQualityAccess(isVip: info.isVip, info: info)
            return AnimePlaybackResolver.qualityCandidates(choices, preferred: preferred, access: access).first?.quality
        }
        XCTAssertEqual(best(""), "fhd")
        XCTAssertEqual(best("vip"), "4k")
        XCTAssertEqual(best("svip"), "premium")
        XCTAssertEqual(best("svip", preferred: "720p"), "720p")
    }

    func testResolvePlaybackEndToEndAndMultiQualitySwitch() async throws {
        let store = InMemoryTokenStore(accessToken: "expired-token")
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        var exchangeQualities: [String] = []
        var allow4K = false
        var sawAnonymousRetry = false

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/resolve/episodes" {
                if request.value(forHTTPHeaderField: "Authorization") != nil {
                    return self.encryptedReply(["code": 4013, "msg": "无效的令牌或缺失"], secret: secret, status: 401)
                }
                sawAnonymousRetry = true
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "episodes": [
                            ["code": "cn", "displayName": "第01集", "episodeName": "1", "episodeNum": 1, "sourceId": "abc"],
                            ["code": "cn", "displayName": "第172集", "episodeName": "172", "episodeNum": 172, "sourceId": "def"],
                        ],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/resolve/qualities" {
                let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                guard body["code"] as? String == "cn" else {
                    return self.encryptedReply(["code": 400, "success": false, "msg": "线路不存在"], secret: secret)
                }
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "success": true,
                        "qualities": [
                            ["quality": "1080p", "label": "1080P 高清", "isVipOnly": false, "isDefault": true, "requiredLevelId": ""],
                            ["quality": "4k", "label": "4K 超清", "isVipOnly": true, "isDefault": false, "requiredLevelId": "315900100000000001"],
                        ],
                        "exchangeToken": "tok-123",
                        "expiresAt": (self.testTimestamp + 300) * 1000,
                        "isClientParse": false,
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/resolve/exchange" {
                let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                let quality = body["quality"] as? String ?? ""
                exchangeQualities.append(quality)
                if quality == "4k" && !allow4K {
                    return self.encryptedReply(["code": 4032, "success": false, "msg": "该清晰度需要开通会员"], secret: secret)
                }
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "success": true,
                        "playMode": "v1",
                        "playUrl": "http://play.ddmm.hzhcbkj.cn/temp/m3u8/ep172.m3u8",
                        "quality": quality,
                        "expiresIn": 20,
                        "isClientParse": false,
                    ],
                ], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: store,
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        // 传入旧线路名 "newup-cn"，应自动通过 resolve/episodes 修正为 "cn"，并在过期 token 4013 后自动匿名重试
        let ref = AnimeEpisodeRef(animeId: 318186697634738205, seriesName: "仙逆", play: "newup-cn", routeIndex: 0, part: "第172集")
        let resolved = try await AnimePlaybackResolver.shared.resolve(episode: ref, client: client)
        XCTAssertTrue(sawAnonymousRetry)
        XCTAssertEqual(resolved.url.absoluteString, "http://m3bkbfdm.hzhcbkj.cn/temp/m3u8/ep172.m3u8")
        XCTAssertEqual(resolved.format, "hls")
        XCTAssertEqual(resolved.qualities.count, 2)
        XCTAssertEqual(resolved.qualities[1].title, "4K 超清 · VIP")
        XCTAssertEqual(resolved.v1Context?.code, "cn")
        XCTAssertEqual(resolved.v1Context?.episodeNum, 172)

        // 切换 4K VIP 档位必须原样抛出 4032 错误，不能静默吞掉
        let ctx = try XCTUnwrap(resolved.v1Context)
        do {
            _ = try await AnimePlaybackResolver.shared.switchV1Quality(to: "4k", context: ctx, title: "仙逆 第172集", client: client)
            XCTFail("Expected 4032 VIP error")
        } catch let err as AnimeClientError {
            if case .serverError(let code, let msg) = err {
                XCTAssertEqual(code, 4032)
                XCTAssertTrue(msg.contains("会员"))
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }
        XCTAssertEqual(exchangeQualities, ["1080p", "4k"])

        let vip = AnimeQualityAccess(isVip: true)
        let fallback = try await AnimePlaybackResolver.shared.resolve(episode: ref, access: vip, client: client)
        XCTAssertEqual(fallback.v1Context?.activeQuality, "1080p")
        XCTAssertEqual(exchangeQualities.suffix(2), ["4k", "1080p"])

        allow4K = true
        let premium = try await AnimePlaybackResolver.shared.resolve(episode: ref, access: vip, client: client)
        XCTAssertEqual(premium.v1Context?.activeQuality, "4k")
        XCTAssertEqual(premium.qualityTitle, "4K 超清 · VIP")
        XCTAssertNotEqual(premium.streamID(for: ref.id), resolved.streamID(for: ref.id))
        _ = try await AnimePlaybackResolver.shared.refreshV1StreamURL(context: XCTUnwrap(premium.v1Context), client: client)
        XCTAssertEqual(exchangeQualities.suffix(2), ["4k", "4k"])
    }

    func testV2PlaylistBuilderValidationAndFileWrite() throws {
        let valid = AnimeV1V2Playlist(
            type: "hls_ts",
            totalDuration: 12.5,
            key: AnimeV1V2Key(method: "AES-128", uri: "https://cdn.example.com/key.bin", iv: "0x0123456789abcdef0123456789abcdef"),
            segments: [
                AnimeV1V2Segment(seq: 0, duration: 6.2, url: "https://cdn.example.com/0.ts"),
                AnimeV1V2Segment(seq: 1, duration: 6.3, url: "https://cdn.example.com/1.ts"),
            ]
        )
        let m3u8 = try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(valid)
        XCTAssertTrue(m3u8.contains("#EXTM3U"))
        XCTAssertTrue(m3u8.contains("#EXT-X-TARGETDURATION:7"))
        XCTAssertTrue(m3u8.contains("#EXT-X-KEY:METHOD=AES-128,URI=\"https://cdn.example.com/key.bin\",IV=0x0123456789abcdef0123456789abcdef"))
        XCTAssertTrue(m3u8.contains("#EXTINF:6.2,\nhttps://cdn.example.com/0.ts"))
        XCTAssertTrue(m3u8.hasSuffix("#EXT-X-ENDLIST\n"))

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("hplayer-v2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = try AnimeV2PlaylistBuilder.writeTemporaryPlaylist(m3u8, directory: tmpDir)
        XCTAssertTrue(fileURL.isFileURL)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), m3u8)

        // 校验失败场景
        XCTAssertThrowsError(try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(AnimeV1V2Playlist(type: "mp4", totalDuration: 10, segments: valid.segments)))
        XCTAssertThrowsError(try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(AnimeV1V2Playlist(type: "hls_ts", totalDuration: 10, segments: [])))
        XCTAssertThrowsError(try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(AnimeV1V2Playlist(type: "hls_ts", totalDuration: 10, segments: [AnimeV1V2Segment(seq: 1, duration: 5, url: "https://cdn.example.com/1.ts")])))
        XCTAssertThrowsError(try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(AnimeV1V2Playlist(type: "hls_ts", totalDuration: 10, key: AnimeV1V2Key(method: "AES-128", uri: "https://cdn.example.com/k", iv: "bad-iv"), segments: [AnimeV1V2Segment(seq: 0, duration: 5, url: "https://cdn.example.com/0.ts")])))
        XCTAssertThrowsError(try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(AnimeV1V2Playlist(type: "hls_ts", totalDuration: 10, segments: [AnimeV1V2Segment(seq: 0, duration: 5, url: "ftp://cdn.example.com/0.ts")])))
    }

    func testExchangeFallbackToV1AndSession4020Retry() async throws {
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        var exchangeCount = 0
        var bootstrapCount = 0
        var fallbackHadCaps: Bool?
        var shouldReturnV2OnFallback = false

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                bootstrapCount += 1
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/resolve/exchange" {
                exchangeCount += 1
                let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                if exchangeCount == 1 {
                    return self.encryptedReply(["code": 4020, "success": false, "msg": "会话已过期"], secret: secret)
                }
                if exchangeCount == 2 {
                    XCTAssertEqual(body["caps"] as? [String], ["v2ts"])
                    return self.encryptedReply([
                        "code": 200,
                        "success": true,
                        "data": ["success": true, "playMode": "v2", "playlist": ["type": "hls_ts", "totalDuration": 10, "segments": []]],
                    ], secret: secret)
                }
                fallbackHadCaps = body["caps"] != nil
                if shouldReturnV2OnFallback {
                    return self.encryptedReply([
                        "code": 200,
                        "success": true,
                        "data": ["success": true, "playMode": "v2"],
                    ], secret: secret)
                }
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "success": true,
                        "playMode": "v1",
                        "playUrl": "https://cdn.example.com/fallback.m3u8",
                        "quality": "1080p",
                        "expiresIn": 20,
                        "p2pEnabled": true,
                        "vcode": "vc123",
                    ],
                ], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: InMemoryTokenStore(),
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let resolved = try await client.resolvePlayableExchange(
            videoId: "318186697634738205",
            code: "cn",
            episodeNum: 1,
            quality: "1080p",
            exchangeToken: "tok"
        )
        XCTAssertEqual(bootstrapCount, 2, "4020 必须重新拉取 bootstrap")
        XCTAssertEqual(fallbackHadCaps, false, "回退 v1 时必须去掉 caps")
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.example.com/fallback.m3u8")
        XCTAssertEqual(resolved.result.p2pKey, "vc123_fb")

        // 若未声明 caps 仍返回 v2，必须报错
        exchangeCount = 1
        shouldReturnV2OnFallback = true
        do {
            _ = try await client.resolvePlayableExchange(
                videoId: "318186697634738205",
                code: "cn",
                episodeNum: 1,
                quality: "1080p",
                exchangeToken: "tok"
            )
            XCTFail("Expected parserFailed when fallback still returns v2")
        } catch let error as AnimePlaybackError {
            if case .parserFailed = error {
                // expected
            } else {
                XCTFail("Unexpected AnimePlaybackError: \(error)")
            }
        }
    }

    func testV1ContentUserDanmakuAndCommentParsing() async throws {
        let user = AnimeUser(json: [
            "id": "318272081651531776",
            "name": "Hilax",
            "email": "a@example.com",
            "phone": "",
            "avatar": "https://q1.qlogo.cn/g?b=qq&nk=1&s=640",
            "coin": 1460,
            "vipLevelCode": 1,
        ])
        XCTAssertEqual(user.avatarURL, "https://q1.qlogo.cn/g?b=qq&nk=1&s=640")
        XCTAssertTrue(user.isVip)
        XCTAssertEqual(user.coin, 1460)

        let danmaku = try XCTUnwrap(AnimeDanmaku(json: [
            "id": "384788821195042816",
            "time": 9190,
            "color": "#3DA5F4",
            "text": "新版有人吗？",
        ]))
        XCTAssertEqual(danmaku.time, 9.19, accuracy: 0.001)
        XCTAssertEqual(danmaku.text, "新版有人吗？")
        XCTAssertEqual(danmaku.color, 0xFF3D_A5F4)

        let comment = try XCTUnwrap(AnimeComment(json: [
            "id": "352469695477469192",
            "content": "好看！",
            "userNickname": "梦之泪殇",
            "createdAt": 1788102170000,
            "likeCount": 115,
            "replyCount": 4,
            "isTop": 1,
            "userVipLevel": 2,
            "replyToCommentId": "352401383661916160",
            "replyToUserNickname": "王林",
        ], kind: .list))
        XCTAssertEqual(comment.userName, "梦之泪殇")
        XCTAssertEqual(comment.likes, 115)
        XCTAssertEqual(comment.replies, 4)
        XCTAssertTrue(comment.pinned)
        XCTAssertTrue(comment.vip)
        XCTAssertEqual(comment.lastID, 352401383661916160)
        XCTAssertEqual(comment.replyTo, "王林")

        let listResult = AnimeZhuqueClient.parseVideoListResult(from: [
            "videos": [[
                "id": "318186697634738205",
                "title": "仙逆",
                "categoryId": "316207250154283008",
                "year": 2023,
                "area": "大陆",
                "types": "玄幻,战斗",
                "updateSchedule": "172|周日18:40更",
                "totalEpisodes": 156,
                "currentEpisodes": 172,
                "isFinished": 0,
                "score": 8.4,
                "coverUrl": "http://p4-ad.adukwai.com/a.png",
            ]],
            "pageinfo": ["total": 500, "pageIndex": 1, "pageSize": 18, "pages": 28],
        ])
        XCTAssertEqual(listResult.total, 500)
        XCTAssertEqual(listResult.items.first?.id, 318186697634738205)
        XCTAssertEqual(listResult.items.first?.stars, "8.4")
        XCTAssertEqual(listResult.items.first?.continu, "172|周日18:40更")

        // v1 视频详情与多线路集数
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/video/detail" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "video": [
                            "id": "318186654005588011",
                            "title": "恋爱与选举与巧克力",
                            "year": 2012,
                            "score": 8.0,
                            "comment_count": 42,
                            "player": [["playerCode": "newup-jp", "playerName": "日语"]],
                        ],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/resolve/episodes" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "episodes": [
                            ["code": "newup-jp", "displayName": "第01集", "episodeName": "1", "episodeNum": 1],
                            ["code": "newup-jp", "displayName": "第02集", "episodeName": "2", "episodeNum": 2],
                        ],
                    ],
                ], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }
        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: InMemoryTokenStore(),
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )
        let detail = try await client.fetchV1VideoDetail(videoId: "318186654005588011", preservedId: 180167)
        XCTAssertEqual(detail.id, 180167, "必须保留旧 ID 以兼容追番与播放记录")
        XCTAssertEqual(detail.commentTotal, 42)
        XCTAssertEqual(detail.stars, "8")
        XCTAssertEqual(detail.parts.first?.episodeNums, [1, 2])
        XCTAssertEqual(detail.episodeRefs(routeIndex: 0).first?.episodeNum, 1)
        XCTAssertEqual(detail.episodeRefs(routeIndex: 0).first?.inferredEpisodeNum, 1)
    }

    @MainActor
    func testAccountHistoryDownloadAndUploadUsesMillisecondsAndNewestRecord() async throws {
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        let suite = "test.anime.sync.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let token = InMemoryTokenStore(accessToken: "test-user")
        let video = "318186697634738205"
        let now = testTimestamp * 1000
        let uploaded = expectation(description: "progress sent")
        var bodies: [[String: Any]] = []
        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-user")
            let body = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
            if path == "/api/v1/app/client/history/list" {
                XCTAssertEqual(body["distinctVideo"] as? Bool, true)
                return self.encryptedReply(["code": 200, "data": ["playHistorys": [
                    ["videoId": video, "videoName": "测试番剧", "episodeName": "02", "episodeNum": 2,
                     "videoSource": "cn", "playProgress": 75125, "totalDuration": 900000, "lastPlayTime": now]
                ]]], secret: secret)
            }
            if path == "/api/v1/app/client/history/upload" {
                bodies.append(body)
                uploaded.fulfill()
                return self.encryptedReply(["code": 200, "data": ["id": "42"]], secret: secret)
            }
            return .init(status: 404)
        }
        let client = AnimeZhuqueClient(session: RoutedURLProtocol.session(), tokenStore: token,
            legacyTokenProvider: { nil }, bootstrapNodes: ["http://resolve.test.local:8080"], fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }, idMappingDefaults: defaults)
        let recent = RecentStore(defaults: defaults)
        let sync = AnimeHistorySync(client: client, recent: recent, defaults: defaults)
        sync.selectAccount(17)
        await sync.refresh()
        let ref = AnimeEpisodeRef(animeId: try XCTUnwrap(Int(video)), seriesName: "测试番剧", play: "cn",
                                  routeIndex: 0, part: "第02集", episodeNum: 2)
        let source = PlaybackSource.anime(ref)
        XCTAssertEqual(recent.position(for: source), 75.125)
        recent.record(source)
        recent.savePosition(for: source, seconds: 45, duration: 900)
        await sync.refresh(force: true)
        XCTAssertEqual(recent.position(for: source), 45, "新进度即使回退也优先于云端旧记录")
        XCTAssertEqual(recent.items.count, 1)
        let ctx = AnimeV1PlaybackContext(videoId: video, code: "cn", episodeNum: 2, activeQuality: "4k",
            exchangeToken: "private", exchangeTokenExpiresAtMs: 0, qualities: [])
        let point = try XCTUnwrap(AnimeHistoryPoint(context: ctx, seconds: 45.125, duration: 900, ended: false, now: now + 1))
        sync.submit(point, account: 17)
        await fulfillment(of: [uploaded], timeout: 3)
        XCTAssertEqual(bodies.first?["videoId"] as? String, video)
        XCTAssertEqual(bodies.first?["playProgress"] as? Int, 45125)
        XCTAssertEqual(bodies.first?["totalDuration"] as? Int, 900000)
        XCTAssertEqual(bodies.first?["episodeNum"] as? Int, 2)
        XCTAssertEqual(bodies.first?["videoSource"] as? String, "cn")
        XCTAssertEqual(bodies.first?["deviceId"] as? String, token.deviceId)
        XCTAssertNil(bodies.first?["exchangeToken"])
        sync.selectAccount(18)
        sync.submit(point, account: 17)
        XCTAssertTrue(recent.items.isEmpty)
        XCTAssertNil(defaults.data(forKey: "hplayer.anime.pending.18"))
        sync.selectAccount(17)
        XCTAssertEqual(recent.position(for: source), 45)
    }

    func testAnimeHistoryFinishedAndInvalidPoints() throws {
        let ctx = AnimeV1PlaybackContext(videoId: "1001", code: "cn", episodeNum: 2, activeQuality: "4k",
            exchangeToken: "", exchangeTokenExpiresAtMs: 0, qualities: [])
        XCTAssertNil(AnimeHistoryPoint(context: ctx, seconds: .nan, duration: 100, ended: false, now: 1))
        let point = try XCTUnwrap(AnimeHistoryPoint(context: ctx, seconds: 99, duration: 100, ended: true, now: 1))
        XCTAssertEqual(point.payload(deviceID: "test")["playStatus"] as? Int, 3)
        XCTAssertEqual(point.positionMS, 100000)
        XCTAssertNil(AnimeHistoryPoint(json: ["videoId": "123"]))
        XCTAssertEqual(AnimeUser(json: ["id": "318186697634738205"]).id, 318186697634738205)
    }

    func testVipCenterPlansSubscribeCoinRecordsAndCardRedeem() async throws {
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        var capturedSubscribeBody: [String: Any] = [:]
        var capturedStatusBody: [String: Any] = [:]
        var capturedRecordsBody: [String: Any] = [:]

        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/vipCenter/info" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "isVip": true,
                        "vipName": "VIP 会员",
                        "currentLevelId": "315900100000000001",
                        "expireTime": "2026-12-26T23:58:07+08:00",
                        "coinBalance": 890,
                        "downloadEnabled": true,
                        "dailyDownloadLimit": 100,
                        "maxConcurrent": 2,
                        "maxDevices": 3,
                        "maxSpeed": ["4k"],
                        "tiers": [["levelId": "315900100000000001", "levelCode": 1, "name": "VIP 会员", "isCurrent": true]],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/plans" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "currentVipLevelId": "315900100000000001",
                        "currentVipExpireAt": "2026-12-26T23:58:07+08:00",
                        "groups": [[
                            "levelId": "315900100000000001",
                            "name": "VIP 会员",
                            "dailyDownloadLimit": 100,
                            "maxDevices": 3,
                            "maxConcurrentDevices": 2,
                            "plans": [
                                ["id": "383592721225969664", "name": "VIP 会员 3天", "vipLevelId": "315900100000000001", "coinPrice": 600, "durationHours": 72, "badgeText": "推荐"],
                                ["id": "383592721230163968", "name": "VIP 会员 1月", "vipLevelId": "315900100000000001", "coinPrice": 5500, "durationHours": 720],
                            ],
                        ]],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/subscribe" {
                capturedSubscribeBody = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "orderId": "394156731804078080",
                        "status": 1,
                        "coinDeducted": true,
                        "vipGranted": true,
                        "duplicate": false,
                        "message": "购买成功",
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/subscribe/status" {
                capturedStatusBody = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "found": true,
                        "orderId": "394156731804078080",
                        "status": 1,
                        "coinDeducted": true,
                        "vipGranted": true,
                        "planId": "383592721225969664",
                        "payMethod": 3,
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/coin/records" {
                capturedRecordsBody = (try? self.decryptRequestBody(request.httpBody ?? Data(), secret: secret)) ?? [:]
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "total": 2,
                        "records": [
                            ["id": "1", "amount": -600, "balance": 890, "type": 2, "typeName": "兑换VIP", "remark": "兑换VIP套餐", "createdAt": "2026-12-23T23:58:07+08:00"],
                            ["id": "2", "amount": 120, "balance": 1490, "type": 1, "typeName": "每日签到", "remark": "连续签到", "createdAt": "2026-12-23T09:00:00+08:00"],
                        ],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vip/info" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["redeemType": 1, "faceValue": 7, "unit": 2, "coinAmount": 0, "status": 0, "expiredAt": 0],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vip/redeem" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["coinAmount": 0, "duration": 7, "redeemType": 1, "unit": 2, "vipLevel": "VIP", "message": "卡密兑换成功"],
                ], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let tokenStore = InMemoryTokenStore()
        tokenStore.accessToken = "tok-vip"
        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: tokenStore,
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let info = try await client.fetchVipCenterInfo()
        XCTAssertTrue(info.isVip)
        XCTAssertEqual(info.formattedExpireDate, "2026-12-26")
        XCTAssertEqual(info.coinBalance, 890)
        XCTAssertEqual(info.dailyDownloadLimit, 100)

        let plansResp = try await client.fetchVipPlans()
        XCTAssertEqual(plansResp.groups.count, 1)
        XCTAssertEqual(plansResp.groups[0].plans.count, 2)
        XCTAssertEqual(plansResp.groups[0].plans[0].durationLabel, "3 天")
        XCTAssertEqual(plansResp.groups[0].plans[1].durationLabel, "1 个月")

        let sub = try await client.subscribeVipWithCoins(planId: "383592721225969664", idempotencyKey: "idem-abc-123")
        XCTAssertEqual(capturedSubscribeBody["payMethod"] as? Int, 3, "金币兑换必须传 payMethod = 3")
        XCTAssertEqual(capturedSubscribeBody["planId"] as? String, "383592721225969664")
        XCTAssertEqual(capturedSubscribeBody["idempotencyKey"] as? String, "idem-abc-123")
        XCTAssertTrue(sub.vipGranted)
        XCTAssertTrue(sub.coinDeducted)
        XCTAssertEqual(sub.orderId, "394156731804078080")

        let status = try await client.fetchSubscribeStatus(orderId: sub.orderId)
        XCTAssertEqual(capturedStatusBody["orderId"] as? String, "394156731804078080")
        XCTAssertNil(capturedStatusBody["idempotencyKey"], "未传 idempotencyKey 时不应附带该字段")
        XCTAssertTrue(status.found)
        XCTAssertEqual(status.payMethod, 3)

        let ledger = try await client.fetchCoinRecords(flow: "out", page: 1, pageSize: 20)
        XCTAssertEqual(capturedRecordsBody["flow"] as? String, "out")
        XCTAssertEqual(ledger.total, 2)
        XCTAssertEqual(ledger.records.first?.amount, -600)
        XCTAssertEqual(ledger.records.first?.typeName, "兑换VIP")

        let cardInfo = try await client.fetchCardRedeemInfo(cardKey: "TEST-KEY")
        XCTAssertEqual(cardInfo.summaryText, "卡密面值：7 天")
        let cardRes = try await client.redeemCard(cardKey: "TEST-KEY")
        XCTAssertEqual(cardRes.message, "卡密兑换成功")
    }

    func testFullCalendarMilestonesDoubleStatusWelfareAndInvite() async throws {
        let cal = AnimeSignInCalendar(json: [
            "todaySigned": true,
            "continuousSignDays": 10,
            "currentDay": 10,
            "nextReward": 120,
            "cycleDays": 30,
            "ladderMode": "continuous",
            "pendingBreak": false,
            "nextMilestoneRemainDays": 15,
            "makeupTargetDay": 9,
            "milestones": [
                ["day": 25, "rewardType": "vip_hours", "amount": 24, "durationMinutes": 1440],
                ["day": 48, "rewardType": "coin", "amount": 500],
            ],
            "days": (1...10).map { d in
                ["day": d, "coins": d < 4 ? 30 : (d < 7 ? 60 : 120), "signed": d != 9, "isToday": d == 10, "isMilestone": d == 10]
            },
        ])
        XCTAssertEqual(cal.cycleDays, 30)
        XCTAssertEqual(cal.days.count, 10)
        XCTAssertEqual(cal.nextMilestoneRemainDays, 15)
        XCTAssertEqual(cal.makeupTargetDay, 9)
        XCTAssertEqual(cal.milestones.count, 2)
        XCTAssertEqual(cal.milestones[0].rewardLabel, "+24 小时会员")
        XCTAssertEqual(cal.milestones[1].rewardLabel, "+500 金币")

        let signRes = AnimeSignInResult(json: [
            "success": true,
            "message": "签到成功",
            "rewardAmount": 120,
            "newSignDays": 10,
            "doubleCoin": ["coins": 120],
            "milestoneReward": ["day": 10, "levelName": "VIP体验"],
        ])
        XCTAssertEqual(signRes.doubleCoin, 120)
        XCTAssertEqual(signRes.milestoneRewardText, "第 10 天里程碑：VIP体验")

        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/vipCenter/signIn/doubleStatus" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "success": true,
                        "dateKey": 20261224,
                        "status": "available",
                        "taskCode": "sign_double",
                        "doubleReward": ["rewardAmount": 120, "rewardType": 1],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/vipCenter/signIn/makeup" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["success": true, "message": "补签成功", "rewardAmount": 60, "newSignDays": 11],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/welfare/hub" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "totalActivities": 1,
                        "activities": [[
                            "id": "act-1",
                            "title": "新版本见面礼",
                            "subtitle": "领取 200 金币",
                            "activityType": 1,
                            "rewardType": 1,
                            "rewardAmount": 200,
                            "claimed": false,
                        ]],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/welfare/claim" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["success": true, "message": "已发放 200 金币", "rewardType": 1, "rewardAmount": 200],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/welfare/inviteInfo" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "hasInviteActivity": true,
                        "activityTitle": "邀请送会员",
                        "myInviteCode": "HP8888",
                        "hasBoundInviteCode": false,
                        "totalInvited": 3,
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/welfare/bindInviteCode" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": ["success": true, "message": "绑定成功"],
                ], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let tokenStore = InMemoryTokenStore()
        tokenStore.accessToken = "tok-welfare"
        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: tokenStore,
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let ds = try await client.fetchSignInDoubleStatus()
        XCTAssertEqual(ds.rewardAmount, 120)
        XCTAssertEqual(ds.status, "available")

        let makeup = try await client.makeupSignIn(targetDay: 9)
        XCTAssertTrue(makeup.success)
        XCTAssertEqual(makeup.newSignDays, 11)

        let hub = try await client.fetchWelfareHub()
        XCTAssertEqual(hub.activities.count, 1)
        XCTAssertEqual(hub.activities[0].rewardLabel, "+200 金币")

        let claim = try await client.claimWelfareActivity(activityId: "act-1")
        XCTAssertEqual(claim.rewardAmount, 200)

        let invite = try await client.fetchInviteInfo()
        XCTAssertEqual(invite.myInviteCode, "HP8888")
        XCTAssertEqual(invite.totalInvited, 3)

        let bindMsg = try await client.bindInviteCode("FRIEND1")
        XCTAssertEqual(bindMsg, "绑定成功")
    }

    func testScheduleCalendarHomeHotRecommendAndSearchConfig() async throws {
        let secret = Data(testMasterSecret.utf8)
        let bootstrapJPEG = try makeBootstrapJPEG(
            configData: Data("""
            {"masterSecret":"\(testMasterSecret)","signSecret":"\(testSignSecret)"}
            """.utf8),
            nowSeconds: testTimestamp
        )
        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/resolve" {
                return .json(["code": 200, "data": ["endpoints": ["polyvision": [["protocol": "https", "host": "api.test.local", "port": 443]]]]])
            }
            if path == "/api/v1/app/client/auth/bootstrap.jpg" {
                return RoutedURLProtocol.Reply(status: 200, headers: ["Content-Type": "image/jpeg"], body: bootstrapJPEG)
            }
            if path == "/api/v1/app/client/schedule/calendar" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "data": [[
                            "playDate": "2026-12-23",
                            "updateTime": "18:40",
                            "videoCalendarData": [[
                                "videoId": "318186697634738205",
                                "videoName": "仙逆",
                                "channelId": "316207250154283008",
                                "coverUrl": "https://example.com/xianni.jpg",
                                "episodeNum": "172",
                                "updateDesc": "周日18:40更",
                                "year": 2023,
                            ]],
                        ]],
                        "channels": [["channelId": "316207250154283008", "name": "国漫", "count": 1]],
                        "pageinfo": ["total": 1],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/home/hot" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "hotPlay": [
                            "title": "热播榜",
                            "items": [[
                                "rank": 1,
                                "playCount": 99999,
                                "hotScore": 100,
                                "video": ["id": "318186697634738205", "title": "仙逆", "score": 8.4],
                            ]],
                        ],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/home/recommend" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "guessYouLike": [
                            "videos": [["id": "318186654005588011", "title": "恋爱与选举与巧克力", "score": 8.0]],
                            "pageinfo": ["total": 1],
                        ],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/video/searchConfig" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "defaultKeyword": "仙逆",
                        "hotSearchData": [
                            "title": "热搜榜",
                            "items": [[
                                "rank": 1,
                                "heatValue": 50000,
                                "trendType": "up",
                                "video": ["id": "318186697634738205", "title": "仙逆"],
                            ]],
                        ],
                    ],
                ], secret: secret)
            }
            if path == "/api/v1/app/client/video/searchSuggest" {
                return self.encryptedReply([
                    "code": 200,
                    "success": true,
                    "data": [
                        "videos": [["id": "318186697634738205", "title": "仙逆"]],
                    ],
                ], secret: secret)
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = AnimeZhuqueClient(
            session: RoutedURLProtocol.session(),
            tokenStore: InMemoryTokenStore(),
            legacyTokenProvider: { nil },
            bootstrapNodes: ["http://resolve.test.local:8080"],
            fallbackHosts: [],
            nowProvider: { Date(timeIntervalSince1970: TimeInterval(self.testTimestamp)) }
        )

        let cal = try await client.fetchV1ScheduleCalendar(playDate: "2026-12-23")
        XCTAssertEqual(cal.total, 1)
        XCTAssertEqual(cal.channels.first?.name, "国漫")
        XCTAssertEqual(cal.days.first?.items.first?.name, "仙逆")
        XCTAssertEqual(cal.days.first?.items.first?.continu, "周日18:40更")

        let hot = try await client.fetchV1HomeHot()
        XCTAssertEqual(hot.count, 1)
        XCTAssertEqual(hot.first?.id, 318186697634738205)

        let rec = try await client.fetchV1HomeRecommend()
        XCTAssertEqual(rec.items.first?.id, 318186654005588011)

        let sc = try await client.fetchV1SearchConfig()
        XCTAssertEqual(sc.defaultKeyword, "仙逆")
        XCTAssertEqual(sc.items.first?.heatValue, 50000)

        let suggest = try await client.fetchV1SearchSuggest(keyword: "仙")
        XCTAssertEqual(suggest.first?.name, "仙逆")
    }

    // MARK: - 测试辅助

    private final class InMemoryTokenStore: AnimeZhuqueTokenStore {
        var accessToken: String?
        var refreshToken: String?
        let deviceId = "0123456789abcdef0123456789abcdef"

        init(accessToken: String? = nil, refreshToken: String? = nil) {
            self.accessToken = accessToken
            self.refreshToken = refreshToken
        }

        func clearTokens() {
            accessToken = nil
            refreshToken = nil
        }
    }

    private func makeRSAKeyPairPEM() throws -> (pem: String, privateKey: SecKey) {
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
        ]
        let privateKey = try XCTUnwrap(SecKeyCreateRandomKey(attrs as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        let pkcs1DER = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
        let spkiHeader: [UInt8] = [
            0x30, 0x82, 0x01, 0x22,
            0x30, 0x0D,
            0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
            0x05, 0x00,
            0x03, 0x82, 0x01, 0x0F, 0x00,
        ]
        var spkiDER = Data(spkiHeader)
        spkiDER.append(pkcs1DER)
        return ("-----BEGIN PUBLIC KEY-----\n\(spkiDER.base64EncodedString())\n-----END PUBLIC KEY-----", privateKey)
    }

    private func makeBootstrapJPEG(configData: Data, nowSeconds: Int64) throws -> Data {
        let candidate = AnimeZhuqueCrypto.deriveBootstrapCandidateKeys(nowSeconds: nowSeconds)[0]
        let encKey = candidate.subdata(in: 0..<32)
        let macKey = candidate.subdata(in: 32..<64)
        let iv = Data((0..<16).map { UInt8($0 + 1) })
        let ct = try aes256CBCEncrypt(plaintext: configData, key: encKey, iv: iv)
        var signed = Data()
        signed.append(iv)
        signed.append(ct)
        let mac = AnimeZhuqueCrypto.hmacSHA256(key: macKey, message: signed)

        var jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x02, 0xFF, 0xD9])
        jpeg.append(contentsOf: [0x89, 0x50, 0x43, 0x47])
        let len = UInt32(ct.count)
        jpeg.append(contentsOf: [
            UInt8((len >> 24) & 0xFF),
            UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF),
            UInt8(len & 0xFF),
        ])
        jpeg.append(iv)
        jpeg.append(ct)
        jpeg.append(mac)
        return jpeg
    }

    private func aes256CBCEncrypt(plaintext: Data, key: Data, iv: Data) throws -> Data {
        let bufferSize = plaintext.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var outLength: size_t = 0
        let status = key.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                plaintext.withUnsafeBytes { ptPtr in
                    buffer.withUnsafeMutableBytes { outPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count,
                            ivPtr.baseAddress,
                            ptPtr.baseAddress, plaintext.count,
                            outPtr.baseAddress, bufferSize,
                            &outLength
                        )
                    }
                }
            }
        }
        XCTAssertEqual(status, CCCryptorStatus(kCCSuccess))
        buffer.count = outLength
        return buffer
    }

    private func decryptRequestBody(_ body: Data, secret: Data) throws -> [String: Any] {
        let plain = try AnimeEsdkV3.decryptV3(secret: secret, payload: body)
        return (try JSONSerialization.jsonObject(with: plain) as? [String: Any]) ?? [:]
    }

    private func encryptedReply(_ object: [String: Any], secret: Data, status: Int = 200) -> RoutedURLProtocol.Reply {
        let json = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        let body = (try? AnimeEsdkV3.encryptV3(secret: secret, plaintext: json, nowSeconds: testTimestamp)) ?? Data()
        return RoutedURLProtocol.Reply(
            status: status,
            headers: [
                "Content-Type": "application/octet-stream",
                "X-Encrypted": "esdk-v3",
            ],
            body: body
        )
    }
}
