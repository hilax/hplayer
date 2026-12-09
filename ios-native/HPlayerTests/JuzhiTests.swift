import XCTest
@testable import HPlayer

@MainActor
final class JuzhiTests: XCTestCase {
    // MARK: - 频道顺序与标题

    func testHomeChannelPlacesJuzhiBetweenLibraryAndJable() throws {
        let all = HomeChannel.allCases
        let libraryIdx = try XCTUnwrap(all.firstIndex(of: .library))
        let juzhiIdx = try XCTUnwrap(all.firstIndex(of: .juzhi))
        let jableIdx = try XCTUnwrap(all.firstIndex(of: .jable))
        XCTAssertEqual(juzhiIdx, libraryIdx + 1)
        XCTAssertEqual(jableIdx, juzhiIdx + 1)
        XCTAssertEqual(HomeChannel.juzhi.title, "橘汁")
    }

    // MARK: - 加解密与 ProtoBuf

    func testAES256ECBRoundTripAndDoubleAES() throws {
        let sample = #"[{"name":"🔥推荐","sections":[]}]"#
        let enc = try JuzhiCrypto.aes256ECBEncrypt(sample, key: JuzhiCrypto.safeSecretKey)
        let dec = try JuzhiCrypto.aes256ECBDecrypt(enc, key: JuzhiCrypto.safeSecretKey)
        XCTAssertEqual(dec, sample)

        let doubleEnc = try JuzhiCrypto.aes256ECBEncrypt(enc, key: JuzhiCrypto.safeCode)
        XCTAssertEqual(try JuzhiCrypto.decryptDoubleAES(doubleEnc), sample)
    }

    func testRSA1024SPKIStripAndEncrypt() throws {
        let spki = try XCTUnwrap(Data(base64Encoded: JuzhiCrypto.firstLevelPublicKey))
        let pkcs1 = JuzhiCrypto.stripSPKIHeader(spki)
        // 1024-bit RSA SPKI 为 162 字节，头长 22 字节 -> PKCS#1 为 140 字节
        XCTAssertEqual(spki.count, 162)
        XCTAssertEqual(pkcs1.count, 140)
        XCTAssertEqual(pkcs1.first, 0x30)

        let cipherB64 = try JuzhiCrypto.rsaEncrypt("1796653859672AbCdEf123456789=", spkiBase64: JuzhiCrypto.firstLevelPublicKey)
        let cipher = try XCTUnwrap(Data(base64Encoded: cipherB64))
        XCTAssertEqual(cipher.count, 128, "1024-bit RSA PKCS#1 v1.5 密文固定 128 字节")
    }

    func testAssembleSecondLevelPublicKey() {
        XCTAssertEqual(
            JuzhiCrypto.assembleSecondLevelPublicKey(str1: "F", str2: "A", str3: "B", str4: "C", str5: "D", fakePos: 1),
            "ABCD"
        )
        XCTAssertEqual(
            JuzhiCrypto.assembleSecondLevelPublicKey(str1: "A", str2: "F", str3: "B", str4: "C", str5: "D", fakePos: 2),
            "ABCD"
        )
        XCTAssertEqual(
            JuzhiCrypto.assembleSecondLevelPublicKey(str1: "A", str2: "B", str3: "F", str4: "C", str5: "D", fakePos: 3),
            "ABCD"
        )
        XCTAssertEqual(
            JuzhiCrypto.assembleSecondLevelPublicKey(str1: "A", str2: "B", str3: "C", str4: "F", str5: "D", fakePos: 4),
            "ABCD"
        )
    }

    func testSecureRequestBodyRoundTripsQueryAndTimestamp() throws {
        let ts: Int64 = 1_796_654_000_123
        let rand = "AbC1234="
        let fake = "Fake0123456789abcde="
        let query = "page=1&pagesize=20&typeId1=21"
        let body = try JuzhiCrypto.makeSecureRequestBody(queryString: query, timestampMs: ts, randomStr: rand, fakeStr: fake)
        let fields = try JuzhiProtoReader.parse(body)
        let map = Dictionary(uniqueKeysWithValues: fields.map { ($0.number, $0.value) })

        let p1 = try XCTUnwrap(map[1]?.stringValue)
        let p2 = try XCTUnwrap(map[2]?.stringValue)
        XCTAssertEqual(p1.count, 20)
        XCTAssertEqual(map[3]?.stringValue, fake)
        XCTAssertEqual(map[4]?.int64Value, ts)
        XCTAssertEqual(map[5]?.stringValue, rand)

        let combined = p1 + p2
        XCTAssertTrue(combined.hasPrefix(rand))
        let aesCipher = String(combined.dropFirst(rand.count))
        let plain = try JuzhiCrypto.aes256ECBDecrypt(aesCipher, key: JuzhiCrypto.safeCode)
        XCTAssertEqual(plain, "\(query)\(ts)")
    }

    func testRandomTokenCharacteristics() {
        let t16 = JuzhiCrypto.randomToken(length: 16)
        XCTAssertEqual(t16.count, 16)
        XCTAssertTrue(t16.hasSuffix("="))
        XCTAssertEqual(Set(t16.dropLast()).count, 15, "随机串主体字符不应重复")

        let t8 = JuzhiCrypto.randomToken(length: 8)
        XCTAssertEqual(t8.count, 8)
        XCTAssertTrue(t8.hasSuffix("="))
    }

    // MARK: - 模型与解析器

    func testBannerVideoIdParsingAndTextCleaners() {
        XCTAssertEqual(JuzhiBanner.parseVideoId(from: "/navigate/video?id=728928"), 728928)
        XCTAssertEqual(JuzhiBanner.parseVideoId(from: "/navigate/video?foo=bar&id=292911"), 292911)
        XCTAssertNil(JuzhiBanner.parseVideoId(from: "https://example.com/ad"))
        XCTAssertEqual(JuzhiText.cleanSectionTitle("全网热播🎉"), "全网热播")
        XCTAssertEqual(JuzhiText.cleanSectionTitle("🔥推荐"), "推荐")
        XCTAssertEqual(JuzhiText.stripHTML("<p>\u{3000}第一段&nbsp;内容</p><p>第二段<br/>换行</p>"), "第一段 内容\n第二段\n换行")
    }

    func testHomeResponseParsesDoubleEncryptedPayload() throws {
        let tabs: [[String: Any]] = [
            [
                "name": "🔥推荐",
                "state": 1,
                "carousels": [
                    ["id": 1, "title": "兰香如故", "description": "兰香如故", "cover": "https://img.example/1.webp", "link": "/navigate/video?id=723822", "themeColor": "#c28d57"],
                    ["id": 2, "title": "外链广告", "cover": "https://img.example/ad.webp", "link": "https://ads.example/"],
                ],
                "sections": [
                    [
                        "sectionName": "全网热播🎉",
                        "typeId": "21",
                        "vodList": [
                            [
                                "id": 786071,
                                "name": "多喜一家人",
                                "area": "内地",
                                "year": 2026,
                                "stars": 8.4,
                                "remark": "更新至29集/共34集",
                                "clazz": "电视,剧集,家庭",
                                "coverImage": ["path": "https://img.example/p1.jpg"],
                            ],
                        ],
                    ],
                ],
            ],
            [
                "name": "剧集",
                "typeId": 21,
                "columnCount": 3,
                "state": 1,
            ],
            [
                "name": "电影",
                "typeId": 20,
                "columnCount": 3,
                "state": 1,
            ],
        ]
        let innerJSON = String(data: try JSONSerialization.data(withJSONObject: tabs), encoding: .utf8)!
        let innerEnc = try JuzhiCrypto.aes256ECBEncrypt(innerJSON, key: JuzhiCrypto.safeSecretKey)
        let outerEnc = try JuzhiCrypto.aes256ECBEncrypt(innerEnc, key: JuzhiCrypto.safeCode)
        let envelopeData = try JSONSerialization.data(withJSONObject: ["code": 200, "msg": NSNull(), "data": outerEnc])

        let snapshot = try JuzhiClient.parseHomeResponse(envelopeData)
        XCTAssertEqual(snapshot.carousels.count, 1)
        XCTAssertEqual(snapshot.carousels[0].videoId, 723822)
        XCTAssertEqual(snapshot.carousels[0].subtitle, "")
        XCTAssertEqual(snapshot.sections.count, 1)
        XCTAssertEqual(snapshot.sections[0].title, "全网热播")
        XCTAssertEqual(snapshot.sections[0].typeId, 21)
        XCTAssertEqual(snapshot.sections[0].items.first?.id, 786071)
        XCTAssertEqual(snapshot.sections[0].items.first?.formattedStars, "8.4")
        XCTAssertEqual(snapshot.categories.map(\.typeId), [21, 20])
    }

    func testRouteGroupingPreservesSourceCnFirstSeenOrder() {
        let videos = [
            JuzhiEpisode(dramaId: 10, episode: 1, season: 1, title: "1", titleOld: "", source: "pylg", sourceCn: "自建蓝光", path: "p1", isVip: false),
            JuzhiEpisode(dramaId: 10, episode: 1, season: 1, title: "1", titleOld: "", source: "PAN1", sourceCn: "NS蓝光-1", path: "n1", isVip: false),
            JuzhiEpisode(dramaId: 10, episode: 2, season: 1, title: "2", titleOld: "", source: "pylg", sourceCn: "自建蓝光", path: "p2", isVip: false),
            JuzhiEpisode(dramaId: 10, episode: 2, season: 1, title: "2", titleOld: "", source: "PAN1", sourceCn: "NS蓝光-1", path: "n2", isVip: false),
        ]
        let routes = JuzhiPlayRoute.group(videos)
        XCTAssertEqual(routes.map(\.sourceName), ["自建蓝光", "NS蓝光-1"])
        XCTAssertEqual(routes[0].episodes.map(\.episode), [1, 2])
        XCTAssertEqual(routes[1].episodes.map(\.episode), [1, 2])
        XCTAssertEqual(routes[0].episodes[0].displayName, "第1集")
    }

    func testDramaDetailAndPlayUrlProtobufParsing() throws {
        var cover = JuzhiProtoWriter()
        cover.writeString(field: 1, value: "https://img.example/cover.jpg")

        var ep = JuzhiProtoWriter()
        ep.writeString(field: 2, value: "1")
        ep.writeString(field: 4, value: "PAN1-abc+def=")
        ep.writeString(field: 9, value: "PAN1")
        ep.writeString(field: 10, value: "NS蓝光-1")
        ep.writeInt64(field: 13, value: 1)
        ep.writeInt64(field: 15, value: 283037)

        var detail = JuzhiProtoWriter()
        detail.writeString(field: 1, value: "内地")
        detail.writeBytes(field: 2, value: cover.data)
        detail.writeInt64(field: 4, value: 283037)
        detail.writeString(field: 6, value: "<p>长安诡案</p>")
        detail.writeString(field: 9, value: "唐朝诡事录之长安")
        detail.writeFloat(field: 10, value: 8.6)
        detail.writeInt64(field: 18, value: 2025)
        detail.writeString(field: 26, value: "40集全")
        detail.writeInt64(field: 27, value: 1)
        detail.writeBytes(field: 29, value: ep.data)

        let parsed = try JuzhiClient.parseDramaDetail(detail.data)
        XCTAssertEqual(parsed.id, 283037)
        XCTAssertEqual(parsed.name, "唐朝诡事录之长安")
        XCTAssertEqual(parsed.formattedStars, "8.6")
        XCTAssertEqual(parsed.cleanSynopsis, "长安诡案")
        XCTAssertTrue(parsed.isEnd)
        XCTAssertEqual(parsed.routes.count, 1)
        XCTAssertEqual(parsed.routes[0].source, "PAN1")

        // 非 HTTP token（例如 SH4K 原样回显）必须判为 unplayable
        var badPlay = JuzhiProtoWriter()
        badPlay.writeString(field: 1, value: "SH4K-17eb24f4")
        XCTAssertThrowsError(try JuzhiClient.parsePlayUrl(badPlay.data, source: "SH4K", routeName: "VIP4K"))

        // 有效 HTTP URL + headers map
        var hdr = JuzhiProtoWriter()
        hdr.writeString(field: 1, value: "Referer")
        hdr.writeString(field: 2, value: "https://ref.example/")
        var goodPlay = JuzhiProtoWriter()
        goodPlay.writeString(field: 1, value: "https://cdn.example/index.m3u8")
        goodPlay.writeInt64(field: 5, value: 0)
        goodPlay.writeBytes(field: 6, value: hdr.data)
        let stream = try JuzhiClient.parsePlayUrl(goodPlay.data, source: "PAN1", routeName: "NS蓝光-1")
        XCTAssertEqual(stream.url.absoluteString, "https://cdn.example/index.m3u8")
        XCTAssertEqual(stream.headers["Referer"], "https://ref.example/")
    }

    // MARK: - 续播记录与播放列表

    func testEpisodeRefRoundTripsSpecialCharactersAndSharesProgressAcrossRoutes() throws {
        let ref = JuzhiEpisodeRef(
            dramaId: 283037,
            dramaName: "唐朝诡事录之长安",
            source: "qiyi",
            sourceCn: "QY",
            episode: 3,
            episodeName: "第3集",
            path: "https://www.iqiyi.com/v_16ne2x4z6zc.html?a=1&b=2+3",
            coverUrl: "https://img.example/c.jpg"
        )
        XCTAssertTrue(ref.recordURL.hasPrefix("hpjuzhi://video/283037/3"))
        let restored = try XCTUnwrap(JuzhiEpisodeRef(recordURL: ref.recordURL, title: ref.episodeTitle))
        XCTAssertEqual(restored, ref)
        XCTAssertNil(JuzhiEpisodeRef(recordURL: "hpdrama://video/283037/3", title: "x"))

        let suite = "juzhi-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RecentStore(defaults: defaults)

        let sourceLineA = PlaybackSource.juzhi(ref)
        let sourceLineB = PlaybackSource.juzhi(JuzhiEpisodeRef(
            dramaId: 283037, dramaName: "唐朝诡事录之长安",
            source: "PAN1", sourceCn: "NS蓝光-1",
            episode: 3, episodeName: "第3集", path: "PAN1-xyz"
        ))

        store.record(sourceLineA)
        store.savePosition(for: sourceLineA, seconds: 300, duration: 1200)
        store.record(sourceLineB)

        XCTAssertEqual(store.items.count, 1, "同一集切换线路应合并为同一条观看记录")
        XCTAssertEqual(store.progress(for: sourceLineB) ?? 0, 0.25, accuracy: 0.001)

        let item = store.items[0]
        XCTAssertTrue(item.isJuzhi)
        XCTAssertFalse(item.isAnime)
        XCTAssertFalse(item.isJable)
        XCTAssertFalse(item.isMissAV)
        XCTAssertEqual(store.source(for: item), sourceLineB)

        let stored = try XCTUnwrap(RecentPlaylistStore.StoredSource(sourceLineA))
        XCTAssertEqual(stored.source, sourceLineA)
    }

    // MARK: - 客户端握手、签名重试与线路自动回退

    func testClientHandshakeFallbackRouteAndRehandshakeOnSigError() async throws {
        // 用一级 RSA 公钥本身充当 mock 二级公钥（合法 1024-bit SPKI）
        let pub = JuzhiCrypto.firstLevelPublicKey
        let step = pub.count / 4
        let i1 = pub.index(pub.startIndex, offsetBy: step)
        let i2 = pub.index(i1, offsetBy: step)
        let i3 = pub.index(i2, offsetBy: step)

        var zoneCalls = 0
        var usableCalls = 0
        let lock = NSLock()

        func apiResult(code: Int64, msg: String = "", data: Data = Data()) -> Data {
            var w = JuzhiProtoWriter()
            w.writeInt64(field: 1, value: code)
            w.writeString(field: 2, value: msg)
            if !data.isEmpty { w.writeBytes(field: 3, value: data) }
            return w.data
        }

        RoutedURLProtocol.install { req in
            let path = req.url?.path ?? ""
            if path == "/az.txt" {
                return .json(["domain": "http://mock-juzhi.local", "enabled": true])
            }
            if path == "/api/v5/find/app/zone" {
                lock.lock(); zoneCalls += 1; lock.unlock()
                var rsa = JuzhiProtoWriter()
                rsa.writeString(field: 1, value: "FAKE_CHUNK")
                rsa.writeString(field: 2, value: String(pub[..<i1]))
                rsa.writeString(field: 3, value: String(pub[i1..<i2]))
                rsa.writeString(field: 4, value: String(pub[i2..<i3]))
                rsa.writeString(field: 5, value: String(pub[i3...]))
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, msg: "成功", data: rsa.data))
            }
            if path == "/api/proto/v5/videoUsableUrl" {
                lock.lock(); usableCalls += 1; let call = usableCalls; lock.unlock()
                if call == 1 {
                    // 模拟二级公钥失效触发自动重新握手
                    return RoutedURLProtocol.Reply(body: apiResult(code: 100004, msg: "sig过期"))
                }
                if call == 2 {
                    // 主线路 SH4K 原样回显 token
                    var p = JuzhiProtoWriter()
                    p.writeString(field: 1, value: "SH4K-raw-token")
                    return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: p.data))
                }
                // 回退线路 PAN1 返回有效 m3u8
                var p = JuzhiProtoWriter()
                p.writeString(field: 1, value: "http://cdn.local/play.m3u8")
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: p.data))
            }
            if path == "/api/proto/v5/drama/getDetail" {
                var ep1 = JuzhiProtoWriter()
                ep1.writeString(field: 2, value: "1")
                ep1.writeString(field: 4, value: "SH4K-raw-token")
                ep1.writeString(field: 9, value: "SH4K")
                ep1.writeString(field: 10, value: "VIP4K")
                ep1.writeInt64(field: 13, value: 1)

                var ep2 = JuzhiProtoWriter()
                ep2.writeString(field: 2, value: "1")
                ep2.writeString(field: 4, value: "PAN1-good")
                ep2.writeString(field: 9, value: "PAN1")
                ep2.writeString(field: 10, value: "NS蓝光-1")
                ep2.writeInt64(field: 13, value: 1)

                var d = JuzhiProtoWriter()
                d.writeInt64(field: 4, value: 283037)
                d.writeString(field: 9, value: "测试剧")
                d.writeBytes(field: 29, value: ep1.data)
                d.writeBytes(field: 29, value: ep2.data)
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: d.data))
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = JuzhiClient(
            session: RoutedURLProtocol.session(),
            baseURL: "http://fallback.local",
            bootstrapURLs: ["http://boot.local/az.txt"],
            deviceId: "0123456789abcdef"
        )
        let ref = JuzhiEpisodeRef(
            dramaId: 283037, dramaName: "测试剧",
            source: "SH4K", sourceCn: "VIP4K",
            episode: 1, episodeName: "第1集", path: "SH4K-raw-token"
        )
        let stream = try await client.resolvePlayback(for: ref)
        XCTAssertEqual(stream.url.absoluteString, "http://cdn.local/play.m3u8")
        XCTAssertEqual(stream.source, "PAN1")
        XCTAssertEqual(zoneCalls, 2, "遇到 sig 过期应自动重新握手")
        XCTAssertEqual(usableCalls, 3, "SH4K 返回非 HTTP 后应自动回退到 PAN1")
    }

    // MARK: - 封面地址归一化、豆瓣防盗链头、ATS 配置与详情缓存

    func testCoverURLNormalizationProxyUnwrapAndLegacyCacheDecode() throws {
        // 已知支持 HTTPS 的主流图床应升级协议，纯 IP 端口保持原协议
        XCTAssertEqual(
            JuzhiCoverURL.normalize(" http://m.ykimg.com/050E00006B128F08\r\n"),
            "https://m.ykimg.com/050E00006B128F08"
        )
        XCTAssertEqual(
            JuzhiCoverURL.normalize("http://pic6.iqiyipic.com/image/a.jpg"),
            "https://pic6.iqiyipic.com/image/a.jpg"
        )
        XCTAssertEqual(
            JuzhiCoverURL.normalize("http://img.qwapp.top/friday/banner/a.jpg"),
            "https://img.qwapp.top/friday/banner/a.jpg"
        )
        XCTAssertEqual(
            JuzhiCoverURL.normalize("http://43.248.128.122:6789/upload/vod/a.webp"),
            "http://43.248.128.122:6789/upload/vod/a.webp"
        )
        XCTAssertEqual(JuzhiCoverURL.normalize("//cdn.example/p.jpg"), "https://cdn.example/p.jpg")
        XCTAssertEqual(JuzhiCoverURL.normalize("mac://cdn.example/p.jpg"), "https://cdn.example/p.jpg")

        // 多重 HTML 实体转义还原
        XCTAssertEqual(
            JuzhiCoverURL.normalize("https://p3-fanqiesdk-sign.fanqiesdkpic.com/a?lk3s=1&amp;amp;x-expires=2&amp;amp;sig=3"),
            "https://p3-fanqiesdk-sign.fanqiesdkpic.com/a?lk3s=1&x-expires=2&sig=3"
        )

        // img.php?url= 反代优先直连原图床，保留反代作为备用
        let proxy = "https://cms.meilinvps.com/img.php?url=https://img3.doubanio.com/view/photo/s_ratio_poster/public/p2932809653.jpg"
        let unwrapped = JuzhiCoverURL.resolve(primary: proxy, secondary: proxy)
        XCTAssertEqual(unwrapped.primary, "https://img3.doubanio.com/view/photo/s_ratio_poster/public/p2932809653.jpg")
        XCTAssertEqual(unwrapped.fallback, proxy)

        // 主图与缩略图不同时保留备用图
        let pair = JuzhiCoverURL.resolve(
            primary: "https://cos.hxx2023.cc/a.webp",
            secondary: "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.png"
        )
        XCTAssertEqual(pair.primary, "https://cos.hxx2023.cc/a.webp")
        XCTAssertEqual(pair.fallback, "https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.png")

        // 兼容旧版磁盘缓存（无 fallbackCoverUrl 字段），反序列化时自动归一化
        let legacyCardJSON = Data(#"""
        {"id":1,"name":"疾风劲草","coverUrl":"http://m.ykimg.com/abc","remark":"更新至10集","area":"内地","year":2026,"stars":8.0,"clazz":"悬疑","actor":"","director":"","brief":"","cateType2":0}
        """#.utf8)
        let card = try JSONDecoder().decode(JuzhiVideoCard.self, from: legacyCardJSON)
        XCTAssertEqual(card.coverUrl, "https://m.ykimg.com/abc")
        XCTAssertEqual(card.fallbackCoverUrl, "")

        let route = JuzhiDetailRoute(card: card)
        XCTAssertEqual(route.remark, "更新至10集")
        XCTAssertEqual(route.subtitle, "2026 · 内地")

        let legacyBannerJSON = Data(#"""
        {"id":9,"videoId":99,"title":"测试","subtitle":"","coverUrl":"http://img.qwapp.top/b.jpg","themeColor":"#000000"}
        """#.utf8)
        let banner = try JSONDecoder().decode(JuzhiBanner.self, from: legacyBannerJSON)
        XCTAssertEqual(banner.coverUrl, "https://img.qwapp.top/b.jpg")
        XCTAssertEqual(banner.fallbackCoverUrl, "")
    }

    func testDoubanImageHeadersAndATSConfiguration() throws {
        let url = try XCTUnwrap(URL(string: "https://img2.doubanio.com/view/photo/s_ratio_poster/public/p2933103931.jpg"))
        let headers = ImagePipeline.defaultImageHeaders(for: url)
        XCTAssertEqual(headers["Referer"], "https://movie.douban.com/")
        XCTAssertTrue((headers["User-Agent"] ?? "").contains("Mozilla/5.0"))

        // iOS 10+ 下 NSAllowsLocalNetworking 会静默屏蔽 NSAllowsArbitraryLoads，必须避免并存
        let hostATS = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any])
        XCTAssertEqual(hostATS["NSAllowsArbitraryLoads"] as? Bool, true)
        XCTAssertNil(hostATS["NSAllowsLocalNetworking"])
    }

    func testDetailCachingAndForceRefresh() async throws {
        let pub = JuzhiCrypto.firstLevelPublicKey
        let step = pub.count / 4
        let i1 = pub.index(pub.startIndex, offsetBy: step)
        let i2 = pub.index(i1, offsetBy: step)
        let i3 = pub.index(i2, offsetBy: step)

        var detailCalls = 0
        var zoneCalls = 0
        let lock = NSLock()

        func apiResult(code: Int64, data: Data) -> Data {
            var w = JuzhiProtoWriter()
            w.writeInt64(field: 1, value: code)
            w.writeBytes(field: 3, value: data)
            return w.data
        }

        RoutedURLProtocol.install { req in
            let path = req.url?.path ?? ""
            if path == "/api/v5/find/app/zone" {
                lock.lock(); zoneCalls += 1; lock.unlock()
                var rsa = JuzhiProtoWriter()
                rsa.writeString(field: 1, value: "FAKE")
                rsa.writeString(field: 2, value: String(pub[..<i1]))
                rsa.writeString(field: 3, value: String(pub[i1..<i2]))
                rsa.writeString(field: 4, value: String(pub[i2..<i3]))
                rsa.writeString(field: 5, value: String(pub[i3...]))
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: rsa.data))
            }
            if path == "/api/proto/v5/drama/getDetail" {
                lock.lock(); detailCalls += 1; lock.unlock()
                var cover = JuzhiProtoWriter()
                cover.writeString(field: 1, value: "http://m.ykimg.com/primary")
                cover.writeString(field: 2, value: "http://m.ykimg.com/thumb")
                var d = JuzhiProtoWriter()
                d.writeBytes(field: 2, value: cover.data)
                d.writeInt64(field: 4, value: 786071)
                d.writeString(field: 9, value: "多喜一家人")
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: d.data))
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = JuzhiClient(
            session: RoutedURLProtocol.session(),
            baseURL: "http://mock-juzhi.local",
            bootstrapURLs: [],
            deviceId: "0123456789abcdef"
        )
        await client.warmUp()
        XCTAssertEqual(zoneCalls, 1)

        let first = try await client.fetchDetail(id: 786071)
        let second = try await client.fetchDetail(id: 786071)
        XCTAssertEqual(first.coverUrl, "https://m.ykimg.com/primary")
        XCTAssertEqual(first.fallbackCoverUrl, "https://m.ykimg.com/thumb")
        XCTAssertEqual(second.id, 786071)
        XCTAssertEqual(detailCalls, 1, "TTL 内重复请求同一详情应命中内存缓存")

        _ = try await client.fetchDetail(id: 786071, forceRefresh: true)
        XCTAssertEqual(detailCalls, 2, "forceRefresh 应绕过详情缓存")

        await client.resetSession()
        _ = try await client.fetchDetail(id: 786071)
        XCTAssertEqual(detailCalls, 3, "resetSession 应清空详情缓存")
    }

    // MARK: - 橘汁弹幕解析、候选官源匹配与合并

    func testDanmuConfigParsingCandidatePathsAndParsing() throws {
        let configPayload: [String: Any] = [
            "code": 200,
            "data": [
                [
                    "keyName": "app.config.danmu",
                    "keyValue": #"{"url":"http://114.66.60.166:8098/?key=D8okDMzhgv&url=","fieldName":"danmuku","playGroup":["mgtv","qq","qiyi","youku","bilibili"],"timeIndex":"0","colorIndex":"2","positionIndex":"1","contentIndex":"4","serverFetch":false}"#,
                ],
            ],
        ]
        let configData = try JSONSerialization.data(withJSONObject: configPayload)
        let cfg = try XCTUnwrap(JuzhiClient.parseDanmuConfigResponse(configData))
        XCTAssertEqual(cfg.url, "http://114.66.60.166:8098/?key=D8okDMzhgv&url=")
        XCTAssertEqual(cfg.playGroup, ["mgtv", "qq", "qiyi", "youku", "bilibili"])
        XCTAssertEqual(cfg.timeIndex, 0)
        XCTAssertEqual(cfg.colorIndex, 2)
        XCTAssertEqual(cfg.contentIndex, 4)
        XCTAssertFalse(cfg.serverFetch)

        // 当前播放自建蓝光 pylg 线路时，仍应匹配同集 qq/qiyi 官源链接用于拉取弹幕
        let detail = JuzhiVideoDetail(
            id: 786071, name: "多喜一家人", coverUrl: "", remark: "", area: "内地", year: 2026,
            stars: 8.4, starsCount: 0, director: "", actor: "", brief: "", intro: "", tag: "",
            isEnd: false, isVip: false, cateType1: 21, cateType2: 0, vodPubdate: "",
            routes: [
                JuzhiPlayRoute(source: "pylg", sourceName: "自建蓝光", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 2, season: 1, title: "2", titleOld: "", source: "pylg", sourceCn: "自建蓝光", path: "pylg-token-2", isVip: false),
                ]),
                JuzhiPlayRoute(source: "qq", sourceName: "腾讯", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "qq", sourceCn: "腾讯", path: "https://v.qq.com/x/cover/ep1.html", isVip: false),
                    JuzhiEpisode(dramaId: 786071, episode: 2, season: 1, title: "2", titleOld: "", source: "qq", sourceCn: "腾讯", path: "https://v.qq.com/x/cover/ep2.html", isVip: false),
                ]),
                JuzhiPlayRoute(source: "qiyi", sourceName: "爱奇艺", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 2, season: 1, title: "2", titleOld: "", source: "qiyi", sourceCn: "爱奇艺", path: "https://www.iqiyi.com/v_ep2.html", isVip: false),
                ]),
            ]
        )
        let ref = JuzhiEpisodeRef(
            dramaId: 786071, dramaName: "多喜一家人", source: "pylg", sourceCn: "自建蓝光",
            episode: 2, episodeName: "第2集", path: "pylg-token-2"
        )
        let paths = JuzhiClient.danmuCandidatePaths(ref: ref, detail: detail, playGroup: cfg.playGroup)
        XCTAssertEqual(paths, ["https://v.qq.com/x/cover/ep2.html", "https://www.iqiyi.com/v_ep2.html"])
        XCTAssertEqual(JuzhiClient.danmuMovieKey(ref: ref, detail: detail), "2")

        // 三方弹幕解析：过滤广告文案、解析亮色、过暗颜色回退 nil（白色）
        let thirdJSON: [String: Any] = [
            "code": 23,
            "danmuku": [
                [3, "top", "#4ADADA", "", "认准橘汁唯一官网:juzhi666.app"],
                [12.5, "right", "#0f1623", "", "太好看了"],
                [20, "right", "#ffbbaa", "", "前方高能"],
            ],
        ]
        let thirdItems = JuzhiClient.parseThirdPartyDanmaku(try JSONSerialization.data(withJSONObject: thirdJSON), config: cfg)
        XCTAssertEqual(thirdItems.count, 2)
        XCTAssertEqual(thirdItems[0].text, "太好看了")
        XCTAssertEqual(thirdItems[0].time, 12.5, accuracy: 0.01)
        XCTAssertNil(thirdItems[0].color, "过暗弹幕颜色应自动回退白色")
        XCTAssertEqual(thirdItems[1].text, "前方高能")
        XCTAssertEqual(thirdItems[1].color, 0xFFFFBBAA)

        // 本地弹幕解析与合并去重
        let localJSON: [String: Any] = [
            "code": 200,
            "data": [
                ["id": 101, "danmuContent": "前方高能", "danmuTime": 20, "danmuAttrs": ##"{"l":9,"c":"#46c27d"}"##],
                ["id": 102, "danmuContent": "本地吐槽", "danmuTime": 5, "danmuAttrs": ##"{"1":"6","c":"#aaffd4"}"##],
            ],
        ]
        let localItems = JuzhiClient.parseLocalDanmaku(try JSONSerialization.data(withJSONObject: localJSON))
        XCTAssertEqual(localItems.count, 2)
        XCTAssertEqual(localItems[0].color, 0xFF46C27D)

        let merged = JuzhiClient.mergeDanmaku(thirdParty: thirdItems, local: localItems)
        XCTAssertEqual(merged.map(\.text), ["本地吐槽", "太好看了", "前方高能"])
        XCTAssertEqual(merged.last?.color, 0xFF46C27D, "同秒同文本去重应保留本地弹幕")
    }

    func testClientFetchDanmakuFallbackAndDetailPreviewCard() async throws {
        let pub = JuzhiCrypto.firstLevelPublicKey
        let step = pub.count / 4
        let i1 = pub.index(pub.startIndex, offsetBy: step)
        let i2 = pub.index(i1, offsetBy: step)
        let i3 = pub.index(i2, offsetBy: step)

        func apiResult(code: Int64, data: Data) -> Data {
            var w = JuzhiProtoWriter()
            w.writeInt64(field: 1, value: code)
            w.writeBytes(field: 3, value: data)
            return w.data
        }

        RoutedURLProtocol.install { req in
            let urlStr = req.url?.absoluteString ?? ""
            let path = req.url?.path ?? ""
            if path == "/api/v5/find/app/zone" {
                var rsa = JuzhiProtoWriter()
                rsa.writeString(field: 1, value: "FAKE")
                rsa.writeString(field: 2, value: String(pub[..<i1]))
                rsa.writeString(field: 3, value: String(pub[i1..<i2]))
                rsa.writeString(field: 4, value: String(pub[i2..<i3]))
                rsa.writeString(field: 5, value: String(pub[i3...]))
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: rsa.data))
            }
            if path == "/api/v2/config/getConfigList.do" {
                return .json([
                    "code": 200,
                    "data": [[
                        "keyName": "app.config.danmu",
                        "keyValue": #"{"url":"http://danmu.local/?url=","fieldName":"danmuku","playGroup":["qq","qiyi"],"timeIndex":"0","colorIndex":"2","positionIndex":"1","contentIndex":"4","serverFetch":false}"#,
                    ]],
                ])
            }
            if path == "/api/proto/v5/drama/getDetail" {
                var ep1 = JuzhiProtoWriter()
                ep1.writeString(field: 2, value: "1")
                ep1.writeString(field: 4, value: "https://v.qq.com/empty.html")
                ep1.writeString(field: 9, value: "qq")
                ep1.writeString(field: 10, value: "腾讯")
                ep1.writeInt64(field: 13, value: 1)

                var ep2 = JuzhiProtoWriter()
                ep2.writeString(field: 2, value: "1")
                ep2.writeString(field: 4, value: "https://www.iqiyi.com/hit.html")
                ep2.writeString(field: 9, value: "qiyi")
                ep2.writeString(field: 10, value: "爱奇艺")
                ep2.writeInt64(field: 13, value: 1)

                var d = JuzhiProtoWriter()
                d.writeInt64(field: 4, value: 786071)
                d.writeString(field: 9, value: "多喜一家人")
                d.writeBytes(field: 29, value: ep1.data)
                d.writeBytes(field: 29, value: ep2.data)
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: d.data))
            }
            if urlStr.contains("danmu.local") {
                if urlStr.contains("empty.html") {
                    return .json(["code": 23, "danmuku": []])
                }
                return .json(["code": 23, "danmuku": [[8.0, "right", "#ffffff", "", "爱奇艺命中弹幕"]]])
            }
            if path == "/api/danmu/getMovieDanmuList.do" {
                return .json(["code": 200, "data": [["id": 1, "danmuContent": "本地弹幕", "danmuTime": 3, "danmuAttrs": ##"{"c":"#ffbbaa"}"##]]])
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = JuzhiClient(
            session: RoutedURLProtocol.session(),
            baseURL: "http://mock-juzhi.local",
            bootstrapURLs: [],
            deviceId: "0123456789abcdef"
        )
        let ref = JuzhiEpisodeRef(
            dramaId: 786071, dramaName: "多喜一家人", source: "pylg", sourceCn: "自建蓝光",
            episode: 1, episodeName: "第1集", path: "pylg-raw"
        )
        let list = await client.fetchDanmaku(for: ref)
        XCTAssertEqual(list.map(\.text), ["本地弹幕", "爱奇艺命中弹幕"], "首个官源弹幕为空时应自动回退尝试下一个官源并合并本地弹幕")

        // 详情路由应完整透传卡片元数据以便首帧渲染
        let card = JuzhiVideoCard(
            id: 786071, name: "多喜一家人", coverUrl: "https://img.example/1.jpg",
            remark: "更新至29集", area: "内地", year: 2026, stars: 8.4,
            clazz: "家庭,剧情", actor: "主演A", director: "导演B", brief: "<p>温馨喜剧</p>"
        )
        let route = JuzhiDetailRoute(card: card)
        XCTAssertEqual(route.previewCard?.formattedStars, "8.4")
        XCTAssertEqual(route.previewCard?.tags, ["家庭", "剧情"])
        XCTAssertEqual(route.previewCard?.cleanBrief, "温馨喜剧")

        // DanmakuStore 接入橘汁后应为只读模式（不显示发弹幕按钮）
        let store = DanmakuStore()
        store.enabled = false
        store.configure(ref)
        XCTAssertFalse(store.canSend)
    }

    // MARK: - 默认播放源「自建4K-2」与播放器画质内切源

    func testPreferredDefaultRouteSelectsSelfBuilt4K2AndRespectsSavedSource() {
        XCTAssertTrue(JuzhiPlayRoute.isPreferredDefaultName("自建4K-2"))
        XCTAssertTrue(JuzhiPlayRoute.isPreferredDefaultName(" 自建 4k-2 "))
        XCTAssertTrue(JuzhiPlayRoute.isPreferredDefaultName("自建4K－2"))
        XCTAssertFalse(JuzhiPlayRoute.isPreferredDefaultName("自建4K"))
        XCTAssertFalse(JuzhiPlayRoute.isPreferredDefaultName("自建4K-1"))
        XCTAssertFalse(JuzhiPlayRoute.isPreferredDefaultName("自建4K-20"))
        XCTAssertFalse(JuzhiPlayRoute.isPreferredDefaultName("自建蓝光"))

        let withPreferred = JuzhiVideoDetail(
            id: 786071, name: "多喜一家人", coverUrl: "", remark: "", area: "内地", year: 2026,
            stars: 8.4, starsCount: 0, director: "", actor: "", brief: "", intro: "", tag: "",
            isEnd: true, isVip: false, cateType1: 21, cateType2: 0, vodPubdate: "",
            routes: [
                JuzhiPlayRoute(source: "pylg", sourceName: "自建蓝光", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "pylg", sourceCn: "自建蓝光", path: "pylg-1", isVip: false),
                ]),
                JuzhiPlayRoute(source: "tocyyds", sourceName: "自建4K-2", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "tocyyds", sourceCn: "自建4K-2", path: "toc-1", isVip: false),
                ]),
                JuzhiPlayRoute(source: "newxfyun", sourceName: "自建4K", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "newxfyun", sourceCn: "自建4K", path: "xf-1", isVip: false),
                ]),
            ]
        )

        XCTAssertEqual(withPreferred.defaultRouteIndex, 1, "存在「自建4K-2」时默认播放源应选中它")
        XCTAssertEqual(withPreferred.resolvedRouteIndex(savedSource: nil), 1)
        XCTAssertEqual(withPreferred.resolvedRouteIndex(savedSource: "pylg", savedSourceName: "自建蓝光"), 0, "已有历史选择应保留用户切换的播放源")
        XCTAssertEqual(withPreferred.resolvedRouteIndex(savedSource: "offline_src", savedSourceName: "已下线"), 1, "历史播放源失效时回退到「自建4K-2」")

        let withoutPreferred = JuzhiVideoDetail(
            id: 283037, name: "唐朝诡事录之长安", coverUrl: "", remark: "", area: "内地", year: 2025,
            stars: 8.6, starsCount: 0, director: "", actor: "", brief: "", intro: "", tag: "",
            isEnd: true, isVip: false, cateType1: 21, cateType2: 0, vodPubdate: "",
            routes: [
                JuzhiPlayRoute(source: "zijianm3u8", sourceName: "VIP4K", episodes: [
                    JuzhiEpisode(dramaId: 283037, episode: 1, season: 1, title: "1", titleOld: "", source: "zijianm3u8", sourceCn: "VIP4K", path: "vip-1", isVip: false),
                ]),
                JuzhiPlayRoute(source: "PAN1", sourceName: "NS蓝光-1", episodes: [
                    JuzhiEpisode(dramaId: 283037, episode: 1, season: 1, title: "1", titleOld: "", source: "PAN1", sourceCn: "NS蓝光-1", path: "pan-1", isVip: false),
                ]),
            ]
        )
        XCTAssertEqual(withoutPreferred.defaultRouteIndex, 0, "无「自建4K-2」时默认选中第一条播放源")
        XCTAssertEqual(withoutPreferred.resolvedRouteIndex(savedSource: nil), 0)

        let testDramaId = 998_786
        let epKey = "juzhi.last_ep.\(testDramaId)"
        let srcKey = "juzhi.last_src.\(testDramaId)"
        let nameKey = "juzhi.last_src_name.\(testDramaId)"
        defer {
            UserDefaults.standard.removeObject(forKey: epKey)
            UserDefaults.standard.removeObject(forKey: srcKey)
            UserDefaults.standard.removeObject(forKey: nameKey)
        }
        JuzhiEpisodeRef.rememberRoute(dramaId: testDramaId, source: "tocyyds", sourceName: "自建4K-2")
        XCTAssertEqual(JuzhiEpisodeRef.lastWatchedSource(for: testDramaId), "tocyyds")
        XCTAssertEqual(JuzhiEpisodeRef.lastWatchedSourceName(for: testDramaId), "自建4K-2")
    }

    func testJuzhiQualityChoicesFilterCurrentEpisodeAndShowLiveResolution() {
        let detail = JuzhiVideoDetail(
            id: 786071, name: "多喜一家人", coverUrl: "https://img.example/cover.jpg", remark: "34集全", area: "内地", year: 2026,
            stars: 8.4, starsCount: 0, director: "", actor: "", brief: "", intro: "", tag: "",
            isEnd: true, isVip: false, cateType1: 21, cateType2: 0, vodPubdate: "",
            routes: [
                JuzhiPlayRoute(source: "pylg", sourceName: "自建蓝光", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "pylg", sourceCn: "自建蓝光", path: "pylg-1", isVip: false),
                    JuzhiEpisode(dramaId: 786071, episode: 34, season: 1, title: "34", titleOld: "", source: "pylg", sourceCn: "自建蓝光", path: "pylg-34", isVip: false),
                ]),
                JuzhiPlayRoute(source: "tocyyds", sourceName: "自建4K-2", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "tocyyds", sourceCn: "自建4K-2", path: "toc-1", isVip: false),
                    JuzhiEpisode(dramaId: 786071, episode: 34, season: 1, title: "34", titleOld: "", source: "tocyyds", sourceCn: "自建4K-2", path: "toc-34", isVip: false),
                ]),
                JuzhiPlayRoute(source: "PAN2", sourceName: "NS蓝光-2", episodes: [
                    JuzhiEpisode(dramaId: 786071, episode: 1, season: 1, title: "1", titleOld: "", source: "PAN2", sourceCn: "NS蓝光-2", path: "pan2-1", isVip: false),
                ]),
            ]
        )

        let ep1Ref = JuzhiEpisodeRef(
            dramaId: 786071, dramaName: "多喜一家人",
            source: "tocyyds", sourceCn: "自建4K-2",
            episode: 1, episodeName: "第1集", path: "toc-1"
        )
        let activeID = PlayerView.juzhiChoiceID(source: "tocyyds", sourceName: "自建4K-2")
        let ep1Choices = PlayerView.juzhiQualityChoices(
            for: ep1Ref,
            detail: detail,
            selectedQuality: "自建4K-2",
            selectedQualityID: activeID,
            liveResolution: "4K · HDR"
        )
        XCTAssertEqual(ep1Choices.map(\.title), ["自建蓝光", "自建4K-2", "NS蓝光-2"])
        XCTAssertEqual(ep1Choices[0].detail, "")
        XCTAssertEqual(ep1Choices[1].detail, "4K · HDR")
        XCTAssertEqual(ep1Choices[2].detail, "")

        // 第 34 集：NS蓝光-2 仅 1 集，不应混入可选播放源列表
        let ep34Ref = JuzhiEpisodeRef(
            dramaId: 786071, dramaName: "多喜一家人",
            source: "tocyyds", sourceCn: "自建4K-2",
            episode: 34, episodeName: "第34集", path: "toc-34"
        )
        let ep34Choices = PlayerView.juzhiQualityChoices(
            for: ep34Ref,
            detail: detail,
            selectedQuality: "自建4K-2",
            selectedQualityID: activeID,
            liveResolution: "4K"
        )
        XCTAssertEqual(ep34Choices.map(\.title), ["自建蓝光", "自建4K-2"])

        // 详情尚未到达时至少保留当前播放源，避免退回「只有原画」空态
        let fallbackChoices = PlayerView.juzhiQualityChoices(
            for: ep1Ref,
            detail: nil,
            selectedQuality: "自建4K-2",
            selectedQualityID: activeID,
            liveResolution: "4K"
        )
        XCTAssertEqual(fallbackChoices.map(\.title), ["自建4K-2"])
        XCTAssertEqual(fallbackChoices.first?.detail, "4K")
    }

    func testClientFallbackPrioritizesSelfBuilt4K2() async throws {
        let pub = JuzhiCrypto.firstLevelPublicKey
        let step = pub.count / 4
        let i1 = pub.index(pub.startIndex, offsetBy: step)
        let i2 = pub.index(i1, offsetBy: step)
        let i3 = pub.index(i2, offsetBy: step)

        var usableCalls = 0
        let lock = NSLock()

        func apiResult(code: Int64, data: Data = Data()) -> Data {
            var w = JuzhiProtoWriter()
            w.writeInt64(field: 1, value: code)
            if !data.isEmpty { w.writeBytes(field: 3, value: data) }
            return w.data
        }

        RoutedURLProtocol.install { req in
            let path = req.url?.path ?? ""
            if path == "/api/v5/find/app/zone" {
                var rsa = JuzhiProtoWriter()
                rsa.writeString(field: 1, value: "FAKE")
                rsa.writeString(field: 2, value: String(pub[..<i1]))
                rsa.writeString(field: 3, value: String(pub[i1..<i2]))
                rsa.writeString(field: 4, value: String(pub[i2..<i3]))
                rsa.writeString(field: 5, value: String(pub[i3...]))
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: rsa.data))
            }
            if path == "/api/proto/v5/drama/getDetail" {
                var ep1 = JuzhiProtoWriter()
                ep1.writeString(field: 2, value: "1")
                ep1.writeString(field: 4, value: "SH4K-bad")
                ep1.writeString(field: 9, value: "SH4K")
                ep1.writeString(field: 10, value: "VIP4K")
                ep1.writeInt64(field: 13, value: 1)

                var ep2 = JuzhiProtoWriter()
                ep2.writeString(field: 2, value: "1")
                ep2.writeString(field: 4, value: "PAN1-ok")
                ep2.writeString(field: 9, value: "PAN1")
                ep2.writeString(field: 10, value: "NS蓝光-1")
                ep2.writeInt64(field: 13, value: 1)

                var ep3 = JuzhiProtoWriter()
                ep3.writeString(field: 2, value: "1")
                ep3.writeString(field: 4, value: "TOC-4k2")
                ep3.writeString(field: 9, value: "tocyyds")
                ep3.writeString(field: 10, value: "自建4K-2")
                ep3.writeInt64(field: 13, value: 1)

                var d = JuzhiProtoWriter()
                d.writeInt64(field: 4, value: 786071)
                d.writeString(field: 9, value: "多喜一家人")
                d.writeBytes(field: 29, value: ep1.data)
                d.writeBytes(field: 29, value: ep2.data)
                d.writeBytes(field: 29, value: ep3.data)
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: d.data))
            }
            if path == "/api/proto/v5/videoUsableUrl" {
                lock.lock(); usableCalls += 1; let call = usableCalls; lock.unlock()
                var p = JuzhiProtoWriter()
                if call == 1 {
                    p.writeString(field: 1, value: "SH4K-bad")
                } else {
                    p.writeString(field: 1, value: "https://cdn.local/4k2.m3u8")
                }
                return RoutedURLProtocol.Reply(body: apiResult(code: 200, data: p.data))
            }
            return RoutedURLProtocol.Reply(status: 404)
        }

        let client = JuzhiClient(
            session: RoutedURLProtocol.session(),
            baseURL: "http://mock-juzhi.local",
            bootstrapURLs: [],
            deviceId: "0123456789abcdef"
        )
        let ref = JuzhiEpisodeRef(
            dramaId: 786071, dramaName: "多喜一家人",
            source: "SH4K", sourceCn: "VIP4K",
            episode: 1, episodeName: "第1集", path: "SH4K-bad"
        )
        let stream = try await client.resolvePlayback(for: ref)
        XCTAssertEqual(stream.source, "tocyyds", "主线路失败回退时应优先尝试「自建4K-2」")
        XCTAssertEqual(stream.routeName, "自建4K-2")
        XCTAssertEqual(stream.url.absoluteString, "https://cdn.local/4k2.m3u8")
    }
}
