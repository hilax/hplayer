import Foundation
import SwiftUI

/// 弹幕显示设置（@AppStorage 键）。
enum DanmakuPrefs {
    static let enabled = "danmaku.enabled"
    /// 占画面高度的比例：0.25 / 0.5 / 0.75 / 1
    static let area = "danmaku.area"
    static let opacity = "danmaku.opacity"
    /// 字号倍数
    static let scale = "danmaku.scale"
    /// 速度倍数
    static let speed = "danmaku.speed"

    static let baseFontSize: CGFloat = 17
    /// 基准速度（点/秒）。所有弹幕同速，排好轨道就不会追尾。
    static let baseSpeed: CGFloat = 140
    /// 排轨道时预留的轨道数；画面放不下的轨道直接不显示（弹幕太密时自然丢一部分）。
    static let laneSlots = 24
    /// 发弹幕可选的颜色（ARGB）：白色 + 棱镜五色（全应用只有弹幕取色用棱镜色）
    static let sendColors: [UInt32] = [0xFFFFFFFF, 0xFFFF5C7A, 0xFFFFB224, 0xFF46C27D, 0xFF3DA5F4, 0xFF8E6CF6]
    /// 上次发弹幕选的颜色
    static let sendColor = "danmaku.sendColor"
}

/// 一条排好轨道的弹幕
struct PlacedDanmaku: Identifiable {
    let item: AnimeDanmaku
    let lane: Int
    var id: String { item.id }
    var time: Double { item.time }
}

/// 在线视频弹幕存储：
/// - 在线动漫：按播放进度 60 秒一段拉取，快到下一段时提前拉，支持发送弹幕；
/// - 橘汁影视：进入分集时拉取三方官方弹幕 + 橘汁本地弹幕并在后台排轨道，0 卡顿叠层渲染。
@MainActor
final class DanmakuStore: ObservableObject {
    private enum Source: Equatable {
        case none
        case anime(AnimeEpisodeRef)
        case juzhi(JuzhiEpisodeRef)
    }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: DanmakuPrefs.enabled)
            if enabled {
                switch source {
                case .anime: update(time: lastTime)
                case .juzhi(let ref): fetchJuzhiIfNeeded(ref)
                case .none: break
                }
            }
        }
    }
    @Published private(set) var placed: [PlacedDanmaku] = []
    @Published private(set) var loadedCount = 0
    @Published private(set) var isLoading = false

    /// 播放时钟锚点：currentTime 更新不够密，叠层按这两个值插值出每一帧的时间。
    private(set) var anchorTime: Double = 0
    private(set) var anchorDate = Date()

    private var source: Source = .none
    private var generation = 0
    private var items: [String: AnimeDanmaku] = [:]
    private var requested: Set<Int> = []
    private var failedAt: [Int: Date] = [:]
    private var juzhiLoaded = false
    private var juzhiRequesting = false
    private var juzhiFailedAt: Date?
    private var lastTime: Double = 0
    private let window = 60.0

    init() {
        let defaults = UserDefaults.standard
        enabled = defaults.object(forKey: DanmakuPrefs.enabled) as? Bool ?? true
    }

    /// 换集（或第一次打开）时调用；不是在线动漫传 nil。
    func configure(_ ref: AnimeEpisodeRef?) {
        let next: Source = ref.map { .anime($0) } ?? .none
        applySource(next)
    }

    /// 换集（或第一次打开）橘汁分集时调用；打开开关时立即后台拉取整集弹幕。
    func configure(_ ref: JuzhiEpisodeRef) {
        let changed = applySource(.juzhi(ref))
        if changed && enabled {
            fetchJuzhiIfNeeded(ref)
        }
    }

    @discardableResult
    private func applySource(_ next: Source) -> Bool {
        guard next != source else { return false }
        source = next
        generation += 1
        items = [:]
        requested = []
        failedAt = [:]
        juzhiLoaded = false
        juzhiRequesting = false
        juzhiFailedAt = nil
        isLoading = false
        placed = []
        loadedCount = 0
        lastTime = 0
        anchorTime = 0
        anchorDate = Date()
        return true
    }

    /// 播放进度变化时调用：更新时钟锚点，按需拉当前段和下一段。
    func update(time: Double) {
        anchorTime = time
        anchorDate = Date()
        lastTime = time
        guard enabled, !InterfacePreview.active, time.isFinite, time >= 0 else { return }
        switch source {
        case .anime:
            let index = Int(time / window)
            fetchAnime(index)
            if time - Double(index) * window >= window * 0.75 { fetchAnime(index + 1) }
        case .juzhi(let ref):
            fetchJuzhiIfNeeded(ref)
        case .none:
            break
        }
    }

    /// 叠层每帧调用：从锚点按倍速往前推，最多推 1.5 秒，免得卡顿时弹幕跑到画面前面去。
    func clock(at date: Date, playing: Bool, rate: Double) -> Double {
        guard playing else { return anchorTime }
        return anchorTime + min(max(date.timeIntervalSince(anchorDate), 0), 1.5) * rate
    }

    /// 能不能发弹幕（目前仅在线动漫账号支持发送）
    var canSend: Bool {
        if case .anime = source { return true }
        return false
    }

    /// 设置面板副标题文案
    var statusSummary: String {
        if loadedCount > 0 { return "本集已加载 \(loadedCount) 条弹幕" }
        if isLoading { return "正在加载本集弹幕…" }
        switch source {
        case .anime: return "弹幕按播放进度分段加载"
        case .juzhi: return juzhiLoaded ? "本集暂无弹幕" : "打开弹幕后自动加载"
        case .none: return "当前视频暂不支持弹幕"
        }
    }

    /// 发一条弹幕：优先走新版 ZhuQue v1 `comment/send`，未登录新版或未映射 ID 时回退旧版 `POST /app/danmu/`。
    /// 发成功后马上插到当前时间点，带「自己发的」描边。
    func send(text: String, color: UInt32, at time: Double, captcha: AnimeCaptcha?, answer: String) async throws {
        guard case .anime(let ref) = source else { throw AnimeClientError.emptyData }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let point = max(0, Int(time * 1000))
        let id: String
        if AnimeZhuqueClient.shared.hasUserToken,
           let videoId = await AnimeZhuqueClient.shared.resolveV1VideoId(for: ref.animeId) {
            let colorHex = String(format: "#%06X", color & 0x00FF_FFFF)
            id = try await AnimeZhuqueClient.shared.sendV1Danmaku(
                videoId: videoId,
                playerCode: ref.play,
                episodeNum: ref.inferredEpisodeNum ?? 1,
                content: cleaned,
                timeOffsetMs: point,
                colorHex: colorHex
            )
        } else {
            let inner = try JSONSerialization.data(withJSONObject: ["color": Int(color), "content": cleaned])
            var body: [String: Any] = ["vid": ref.animeId, "play": ref.play, "part": ref.part,
                                       "content": String(decoding: inner, as: UTF8.self), "time_point": point]
            if let captcha {
                body["uuid"] = captcha.uuid
                body["dots"] = answer.trimmingCharacters(in: .whitespaces)
            }
            let data = try await AnimeClient.shared.perform("/app/danmu/", method: "POST", body: body)
            id = (data as? [String: Any]).flatMap { AnimeJSON.string($0, ["id"]) } ?? "mine-\(UUID().uuidString)"
        }
        guard case .anime(let currentRef) = source, currentRef == ref else { return }
        // 稍微往后放一点，发完回到画面上正好从右边进来
        let item = AnimeDanmaku(id: id, time: time + 0.3, text: cleaned, color: color, mine: true)
        items[item.id] = item
        loadedCount = items.count
        if !enabled { enabled = true }
        relayout()
    }

    /// 速度或字号设置改了要重新排轨道（大批量弹幕自动转后台排布，不阻塞主线程）
    func relayout() {
        let speedFactor = UserDefaults.standard.object(forKey: DanmakuPrefs.speed) as? Double ?? 1
        let scale = UserDefaults.standard.object(forKey: DanmakuPrefs.scale) as? Double ?? 1
        let snapshot = Array(items.values)
        if snapshot.count <= 400 {
            let sorted = snapshot.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
            placed = Self.layout(sorted, speedFactor: speedFactor, scale: scale)
            return
        }
        let token = generation
        Task.detached(priority: .userInitiated) { [weak self] in
            let sorted = snapshot.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
            let laidOut = Self.layout(sorted, speedFactor: speedFactor, scale: scale)
            await MainActor.run {
                guard let self, self.generation == token else { return }
                self.placed = laidOut
            }
        }
    }

    private func fetchAnime(_ index: Int) {
        guard case .anime(let ref) = source, !requested.contains(index) else { return }
        if let failed = failedAt[index], Date().timeIntervalSince(failed) < 30 { return }
        requested.insert(index)
        let token = generation
        let start = Int(Double(index) * window * 1000)
        let end = Int(Double(index + 1) * window * 1000)
        Task { [weak self] in
            do {
                let batch = try await AnimeClient.shared.fetchDanmaku(id: ref.animeId, play: ref.play, part: ref.part,
                                                                      startMs: start, endMs: end)
                guard let self, self.generation == token else { return }
                self.merge(batch)
            } catch {
                guard let self, self.generation == token else { return }
                self.requested.remove(index)
                self.failedAt[index] = Date()
            }
        }
    }

    private func fetchJuzhiIfNeeded(_ ref: JuzhiEpisodeRef) {
        guard !InterfacePreview.active, !juzhiLoaded, !juzhiRequesting else { return }
        if let failedAt = juzhiFailedAt, Date().timeIntervalSince(failedAt) < 30 { return }
        juzhiRequesting = true
        isLoading = true
        let token = generation
        let speedFactor = UserDefaults.standard.object(forKey: DanmakuPrefs.speed) as? Double ?? 1
        let scale = UserDefaults.standard.object(forKey: DanmakuPrefs.scale) as? Double ?? 1

        Task.detached(priority: .userInitiated) { [weak self] in
            let batch = await JuzhiClient.shared.fetchDanmaku(for: ref)
            let laidOut = Self.layout(batch, speedFactor: speedFactor, scale: scale)
            var dict: [String: AnimeDanmaku] = [:]
            dict.reserveCapacity(batch.count)
            for item in batch { dict[item.id] = item }
            let count = dict.count
            await MainActor.run {
                guard let self, self.generation == token else { return }
                self.juzhiRequesting = false
                self.isLoading = false
                self.juzhiLoaded = true
                if count == 0 {
                    self.juzhiFailedAt = Date()
                } else {
                    self.items = dict
                    self.loadedCount = count
                    self.placed = laidOut
                }
            }
        }
    }

    private func merge(_ batch: [AnimeDanmaku]) {
        guard !batch.isEmpty else { return }
        for item in batch { items[item.id] = item }
        loadedCount = items.count
        relayout()
    }

    /// 贪心排轨道：同速运动，只要前一条的尾巴已经完全进入画面，后一条就能在同一轨道出发。
    nonisolated static func layout(_ sorted: [AnimeDanmaku]) -> [PlacedDanmaku] {
        let speedFactor = UserDefaults.standard.object(forKey: DanmakuPrefs.speed) as? Double ?? 1
        let scale = UserDefaults.standard.object(forKey: DanmakuPrefs.scale) as? Double ?? 1
        return layout(sorted, speedFactor: speedFactor, scale: scale)
    }

    nonisolated static func layout(_ sorted: [AnimeDanmaku], speedFactor: Double, scale: Double) -> [PlacedDanmaku] {
        let speed = Double(DanmakuPrefs.baseSpeed) * max(speedFactor, 0.3)
        let charWidth = Double(DanmakuPrefs.baseFontSize) * max(scale, 0.5)
        let gap = 24.0
        var freeAt = Array(repeating: -Double.infinity, count: DanmakuPrefs.laneSlots)
        var result: [PlacedDanmaku] = []
        result.reserveCapacity(sorted.count)
        for item in sorted {
            guard let lane = freeAt.firstIndex(where: { $0 <= item.time }) else { continue }
            let width = Double(item.text.count) * charWidth
            freeAt[lane] = item.time + (width + gap) / speed
            result.append(PlacedDanmaku(item: item, lane: lane))
        }
        return result
    }
}
