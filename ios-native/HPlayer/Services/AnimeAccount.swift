import Foundation
import SwiftUI
import UIKit

// MARK: - 模型

/// HPlayer 账号（动漫接口的用户）。兼容旧版 `GET /app/users/info` 与新版 ZhuQue v1 `UserApiInfo` 字段。
struct AnimeUser: Codable, Equatable {
    let id: Int
    let name: String
    let email: String
    let phone: String
    let avatarURL: String
    /// 金币
    let coin: Int
    /// 连续签到天数
    let signDays: Int
    let isVip: Bool

    init(
        id: Int,
        name: String,
        email: String,
        phone: String,
        avatarURL: String,
        coin: Int,
        signDays: Int,
        isVip: Bool
    ) {
        self.id = id
        self.name = name
        self.email = email
        self.phone = phone
        self.avatarURL = avatarURL
        self.coin = coin
        self.signDays = signDays
        self.isVip = isVip
    }

    init(json: [String: Any]) {
        id = AnimeJSON.int(json, ["id"]) ?? 0
        name = AnimeJSON.string(json, ["user_name", "uname", "nickname", "name"]) ?? ""
        email = AnimeJSON.string(json, ["email"]) ?? ""
        phone = AnimeJSON.string(json, ["phone"]) ?? ""
        avatarURL = AnimeAccount.usableImageURL(AnimeJSON.string(json, ["pic_url", "avatar"]) ?? "")
        coin = AnimeJSON.int(json, ["coinBalance", "coin"]) ?? 0
        signDays = AnimeJSON.int(json, ["continuousSignDays", "signnum"]) ?? 0
        if let vipStatus = AnimeJSON.int(json, ["vipStatus", "vipLevelCode"]) {
            isVip = vipStatus > 0
        } else {
            isVip = AnimeJSON.bool(json["isvip"])
        }
    }

    func updating(coin: Int? = nil, signDays: Int? = nil, isVip: Bool? = nil) -> AnimeUser {
        AnimeUser(
            id: id,
            name: name,
            email: email,
            phone: phone,
            avatarURL: avatarURL,
            coin: coin ?? self.coin,
            signDays: signDays ?? self.signDays,
            isVip: isVip ?? self.isVip
        )
    }

    /// 卡片上显示的名字：没有昵称时用邮箱或手机号
    var displayName: String {
        if !name.isEmpty { return name }
        if !email.isEmpty { return email }
        if !phone.isEmpty { return phone }
        return "HPlayer 用户"
    }
}

/// 新版 ZhuQue v1 钱包信息（`POST /api/v1/app/client/vipCenter/wallet/info`）。
struct AnimeWalletInfo: Codable, Equatable {
    let coinBalance: Int
    let totalEarned: Int
    let totalSpent: Int
    let totalCharged: Int

    init(coinBalance: Int, totalEarned: Int, totalSpent: Int, totalCharged: Int) {
        self.coinBalance = coinBalance
        self.totalEarned = totalEarned
        self.totalSpent = totalSpent
        self.totalCharged = totalCharged
    }

    init(json: [String: Any]) {
        coinBalance = AnimeJSON.int(json, ["coinBalance"]) ?? 0
        totalEarned = AnimeJSON.int(json, ["totalEarned"]) ?? 0
        totalSpent = AnimeJSON.int(json, ["totalSpent"]) ?? 0
        totalCharged = AnimeJSON.int(json, ["totalCharged"]) ?? 0
    }
}

/// 新版 ZhuQue v1 签到日历单日项。
struct AnimeSignInDay: Identifiable, Equatable {
    let day: Int
    let coins: Int
    let signed: Bool
    let isToday: Bool
    let isMilestone: Bool
    let isMakeup: Bool
    let doubled: Bool

    var id: Int { day }

    init(day: Int, coins: Int, signed: Bool, isToday: Bool, isMilestone: Bool = false, isMakeup: Bool = false, doubled: Bool = false) {
        self.day = day
        self.coins = coins
        self.signed = signed
        self.isToday = isToday
        self.isMilestone = isMilestone
        self.isMakeup = isMakeup
        self.doubled = doubled
    }

    init?(json: [String: Any]) {
        guard let day = AnimeJSON.int(json, ["day"]) else { return nil }
        self.day = day
        coins = AnimeJSON.int(json, ["coins"]) ?? 0
        signed = AnimeJSON.bool(json["signed"])
        isToday = AnimeJSON.bool(json["isToday"])
        isMilestone = AnimeJSON.bool(json["isMilestone"])
        isMakeup = AnimeJSON.bool(json["isMakeup"])
        doubled = AnimeJSON.bool(json["doubled"])
    }
}

/// 新版 ZhuQue v1 签到日历 / 奖励预览（`signIn/calendar` 与 `signIn/rewardPreview`）。
struct AnimeSignInCalendar: Equatable {
    let todaySigned: Bool
    let continuousSignDays: Int
    let currentDay: Int
    let nextReward: Int
    let days: [AnimeSignInDay]

    init(todaySigned: Bool, continuousSignDays: Int, currentDay: Int, nextReward: Int, days: [AnimeSignInDay]) {
        self.todaySigned = todaySigned
        self.continuousSignDays = continuousSignDays
        self.currentDay = currentDay
        self.nextReward = nextReward
        self.days = days
    }

    init(json: [String: Any]) {
        todaySigned = AnimeJSON.bool(json["todaySigned"])
        continuousSignDays = AnimeJSON.int(json, ["continuousSignDays"]) ?? 0
        currentDay = AnimeJSON.int(json, ["currentDay"]) ?? 1
        nextReward = AnimeJSON.int(json, ["nextReward"]) ?? 0
        let rawDays = json["days"] as? [[String: Any]] ?? []
        days = rawDays.compactMap(AnimeSignInDay.init(json:))
    }
}

/// 新版 ZhuQue v1 签到结果（`POST /api/v1/app/client/vipCenter/task/signIn`）。
struct AnimeSignInResult: Equatable {
    let success: Bool
    let message: String
    let rewardAmount: Int
    let newSignDays: Int

    init(json: [String: Any]) {
        success = json["success"].map { AnimeJSON.bool($0) } ?? true
        message = AnimeJSON.string(json, ["message", "msg"]) ?? ""
        rewardAmount = AnimeJSON.int(json, ["rewardAmount"]) ?? 0
        newSignDays = AnimeJSON.int(json, ["newSignDays"]) ?? 0
    }
}

/// 新版 ZhuQue v1 完成任务结果（`POST /api/v1/app/client/vipCenter/task/complete`）。
struct AnimeTaskCompleteResult: Equatable {
    let success: Bool
    let message: String
    let rewardType: Int
    let rewardAmount: Double
    let viewCredit: Int

    init(json: [String: Any]) {
        success = json["success"].map { AnimeJSON.bool($0) } ?? true
        message = AnimeJSON.string(json, ["message", "msg"]) ?? ""
        rewardType = AnimeJSON.int(json, ["rewardType"]) ?? 1
        rewardAmount = AnimeJSON.double(json["rewardAmount"]) ?? 0
        viewCredit = AnimeJSON.int(json, ["viewCredit"]) ?? 0
    }
}

/// 任务中心的一项。同时兼容新版 ZhuQue v1 `TaskApiItem` 与旧版 `/app/task` 字段。
struct AnimeTask: Identifiable, Equatable {
    let id: String
    let title: String
    let memo: String
    /// 完成奖励的金币（非金币奖励类型时为 0）
    let coin: Int
    /// sign / video / taskCode …
    let action: String
    /// 新版 taskCode（如 `daily_sign`、`watch_ad_vip`）
    let taskCode: String
    /// 新版 taskType（1 = 签到，2 = 激励广告）
    let taskType: Int
    /// 新版 rewardType（1=金币, 2=VIP小时, 3=SVIP小时, 4=观影次数, 5=下载解锁, 6=投屏分钟）
    let rewardType: Int
    /// 新版 rewardAmount
    let rewardAmount: Double
    let tag: String
    let entryVisible: Bool
    /// 已完成次数 / 需要次数（接口没给时为 nil）
    let done: Int?
    let total: Int?
    let finished: Bool

    init?(json: [String: Any]) {
        guard let title = AnimeJSON.string(json, ["name", "title"]) else { return nil }
        let parsedTaskCode = AnimeJSON.string(json, ["taskCode"]) ?? ""
        let parsedAction = AnimeJSON.string(json, ["action"]) ?? parsedTaskCode
        id = AnimeJSON.string(json, ["id", "taskCode", "action"]) ?? title
        self.title = title
        memo = AnimeJSON.string(json, ["description", "memo", "desc"]) ?? ""
        action = parsedAction
        taskCode = parsedTaskCode
        taskType = AnimeJSON.int(json, ["taskType"]) ?? 0
        tag = AnimeJSON.string(json, ["tag"]) ?? ""
        if let rawVisible = json["entryVisible"], !(rawVisible is NSNull) {
            entryVisible = AnimeJSON.bool(rawVisible)
        } else {
            entryVisible = true
        }

        let hasNewRewardType = json["rewardType"] != nil && !(json["rewardType"] is NSNull)
        rewardType = AnimeJSON.int(json, ["rewardType"]) ?? 1
        if let amount = AnimeJSON.double(json["rewardAmount"]) {
            rewardAmount = amount
        } else {
            rewardAmount = Double(AnimeJSON.int(json, ["coin", "gold", "reward"]) ?? 0)
        }
        if hasNewRewardType {
            coin = rewardType == 1 ? Int(rewardAmount.rounded()) : 0
        } else {
            coin = AnimeJSON.int(json, ["coin", "gold", "reward"]) ?? 0
        }

        let progressDict = json["progress"] as? [String: Any]
        if let progressDict, let pTotal = AnimeJSON.int(progressDict, ["total"]), pTotal > 0 {
            total = pTotal
            done = AnimeJSON.int(progressDict, ["current"]) ?? AnimeJSON.int(json, ["completedCount"]) ?? 0
        } else if let dailyLimit = AnimeJSON.int(json, ["dailyLimit"]), dailyLimit > 0 {
            total = dailyLimit
            done = AnimeJSON.int(json, ["completedCount"]) ?? 0
        } else if let totalLimit = AnimeJSON.int(json, ["totalLimit"]), totalLimit > 0 {
            total = totalLimit
            done = AnimeJSON.int(json, ["completedCount"]) ?? 0
        } else {
            total = AnimeJSON.int(json, ["num", "max", "total", "limit"])
            done = AnimeJSON.int(json, ["completedCount", "finish_num", "finished_num", "done", "count", "progress", "user_num"])
        }

        // 新版 TaskApiItem 用整数 status（1 = 已完成）
        if let statusNum = json["status"] as? NSNumber {
            let statusInt = statusNum.intValue
            if statusInt == 1 {
                finished = true
            } else if let done, let total, total > 0 {
                finished = done >= total
            } else {
                finished = false
            }
        } else {
            // 兼容旧版完成标记字段名
            let flagKey = json.keys.first { key in
                let lower = key.lowercased()
                return ["finish", "complete", "issign", "is_sign", "signed", "is_done", "isdone"].contains { lower.contains($0) }
            }
            let flag = flagKey.flatMap { json[$0] }
            if let flag, !(flag is [Any]), !(flag is [String: Any]) {
                finished = AnimeJSON.bool(flag)
            } else if let done, let total, total > 0 {
                finished = done >= total
            } else {
                finished = false
            }
        }
    }

    var isSign: Bool {
        taskCode == "daily_sign" || taskType == 1 || action == "sign" || title.contains("签到")
    }

    var isAdTask: Bool {
        taskType == 2 || taskCode.hasPrefix("watch_ad")
    }

    /// 普通可直领任务（签到走 signIn 接口，广告任务需真实广告 SDK 回调，不走 taskComplete）。
    var canClaimDirectly: Bool {
        !finished && !isSign && !isAdTask && !taskCode.isEmpty
    }

    var rewardLabel: String {
        guard rewardAmount > 0 else { return "" }
        let formatted: String
        if rewardAmount.rounded() == rewardAmount {
            formatted = "\(Int(rewardAmount.rounded()))"
        } else {
            formatted = String(format: "%.1f", rewardAmount)
        }
        switch rewardType {
        case 1: return "+\(formatted) 金币"
        case 2: return "+\(formatted) 小时会员"
        case 3: return "+\(formatted) 小时 SVIP"
        case 4: return "+\(formatted) 次观影"
        case 5: return "+\(formatted) 次下载"
        case 6: return "+\(formatted) 分钟投屏"
        default: return "+\(formatted) 奖励"
        }
    }
}

/// 一条消息（回复我的 / 系统通知 / 反馈）。`/app/messagebox/reply` 字段来自实测及反编译模型。
struct AnimeMessage: Identifiable, Equatable {
    let id: String
    let numericID: Int
    let sender: String
    let title: String
    let content: String
    /// 被回复的我的那条评论
    let quote: String
    /// 被引用原评论的作者名
    let quoteAuthor: String
    let time: String
    let videoID: Int?
    let videoName: String
    let unread: Bool

    init?(json: [String: Any], kind: AnimeMessageKind? = nil) {
        let text = AnimeJSON.string(json, ["content", "comments", "message", "msg", "reply", "body"]) ?? ""
        let title = AnimeJSON.string(json, ["title", "subject"]) ?? ""
        guard !text.isEmpty || !title.isEmpty else { return nil }
        id = AnimeJSON.string(json, ["id", "mid"]) ?? UUID().uuidString
        numericID = AnimeJSON.int(json, ["id", "mid"]) ?? 0
        let isReply = (kind == .reply) || json["quote_comments"] != nil || json["quote_name"] != nil
        sender = AnimeJSON.string(json, isReply
            ? ["uname", "user_name", "name", "from_name", "sender", "nickname"]
            : ["uname", "user_name", "from_name", "sender", "nickname"]) ?? ""
        self.title = title
        content = text
        quote = AnimeJSON.string(json, ["quote_comments", "last_comments", "last_content", "quote", "source_content", "my_comments"]) ?? ""
        quoteAuthor = AnimeJSON.string(json, ["quote_name", "last_name"]) ?? ""
        time = AnimeComment.displayTime(AnimeJSON.string(json, ["created_at", "updated_at", "time"]) ?? "")
        videoID = AnimeJSON.int(json, ["vid", "video_id"])
        videoName = AnimeJSON.string(json, isReply ? ["vname", "video_name"] : ["vname", "video_name", "name"]) ?? ""
        let read = json["isread"] ?? json["is_read"] ?? json["read"] ?? json["state"]
        unread = read.map { !AnimeJSON.bool($0) } ?? false
    }
}

/// 消息的四类（`/app/messagebox/…`）
enum AnimeMessageKind: String, CaseIterable, Identifiable {
    case reply, sys, fromReport = "from_report", helpReport = "help_report"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .reply: return "回复"
        case .sys: return "系统"
        case .fromReport: return "影片反馈"
        case .helpReport: return "求片反馈"
        }
    }
}

/// 登录、注册用哪种账号
enum AnimeAccountKind: String, CaseIterable, Identifiable {
    case email, phone
    var id: String { rawValue }
    var title: String { self == .email ? "邮箱" : "手机号" }
    /// 接口里的 enum 字段：整数，1 = 邮箱，2 = 手机号（传字符串或 0 都返回「参数错误」，实测）
    var code: Int { self == .email ? 1 : 2 }
}

/// 图片算术验证码（例：「6 × 9 = ?」）。答案填进 dots 提交。
struct AnimeCaptcha: Equatable {
    let uuid: String
    let image: UIImage

    static func == (lhs: AnimeCaptcha, rhs: AnimeCaptcha) -> Bool { lhs.uuid == rhs.uuid }
}

// MARK: - 账号状态

/// HPlayer 账号：登录 / 注册 / 退出，用户资料、签到任务、消息。
/// 令牌存在钥匙串（AnimeSigner），这里只管界面要的状态。115 网盘账号在「网盘」页，和这里无关。
@MainActor
final class AnimeAccount: ObservableObject {
    static let shared = AnimeAccount()

    @Published private(set) var isSignedIn: Bool
    @Published private(set) var user: AnimeUser?
    @Published private(set) var tasks: [AnimeTask] = []
    @Published private(set) var signCoin = 30
    @Published private(set) var wallet: AnimeWalletInfo?
    @Published private(set) var signCalendar: AnimeSignInCalendar?
    @Published private(set) var redeemTargetLabel = ""
    @Published private(set) var v1NeedsRelogin = false
    /// 各类消息的未读数（汇总接口给的话）
    @Published private(set) var unread: [AnimeMessageKind: Int] = [:]
    @Published private(set) var loadingUser = false
    @Published var lastError = ""

    @Published private var v1TodaySigned: Bool?
    @Published private var v1CoinBalance: Int?
    @Published private var v1ContinuousSignDays: Int?

    nonisolated private static let cachedUserKey = "hplayer.anime.cachedUser"
    private var sessionObserver: NSObjectProtocol?
    private var lastRefreshedAt: Date?
    private let refreshThrottle: TimeInterval = 60

    private init() {
        isSignedIn = !InterfacePreview.active && (AnimeSigner.shared.hasUserToken || AnimeZhuqueClient.shared.hasUserToken)
        if isSignedIn, let cached = Self.loadCachedUser() {
            user = cached
            signedDay = UserDefaults.standard.string(forKey: signedDayKey) ?? ""
        }
        sessionObserver = NotificationCenter.default.addObserver(forName: .animeSessionExpired, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !AnimeZhuqueClient.shared.hasUserToken else { return }
                self.clearSession(message: "登录已过期，请重新登录")
            }
        }
    }

    var totalUnread: Int { unread.values.reduce(0, +) }

    var displayCoin: Int {
        wallet?.coinBalance ?? v1CoinBalance ?? user?.coin ?? 0
    }

    var displaySignDays: Int {
        signCalendar?.continuousSignDays ?? v1ContinuousSignDays ?? user?.signDays ?? 0
    }

    /// 今天的签到任务完成了没有：新版任务列表/日历说完成了，或者本机记着今天签过
    var signedToday: Bool {
        if let v1TodaySigned {
            return v1TodaySigned || signedDay == Self.today()
        }
        return (tasks.first(where: \.isSign)?.finished ?? false) || signedDay == Self.today()
    }

    /// 本机记的最近一次签到日期（按账号分开记）
    @Published private var signedDay: String = ""

    private var signedDayKey: String { "anime.signedDay.\(user?.id ?? 0)" }

    private static func today() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private func rememberSignedToday() {
        signedDay = Self.today()
        UserDefaults.standard.set(signedDay, forKey: signedDayKey)
    }

    // MARK: 验证码

    /// 注册发验证码前的图形验证码。scene：register
    func captcha(scene: String) async throws -> AnimeCaptcha {
        let data = try await AnimeClient.shared.perform("/app/users/captcha", method: "POST", body: ["type": scene])
        return try Self.decodeCaptcha(data)
    }

    /// 发评论、发弹幕被要求验证时的验证码
    func commentCaptcha() async throws -> AnimeCaptcha {
        try Self.decodeCaptcha(try await AnimeClient.shared.perform("/app/vod_comment/captcha"))
    }

    private static func decodeCaptcha(_ data: Any) throws -> AnimeCaptcha {
        guard let json = data as? [String: Any],
              let uuid = AnimeJSON.string(json, ["uuid"]),
              let base64 = AnimeJSON.string(json, ["image_base64", "image", "img"]) else {
            throw AnimeClientError.emptyData
        }
        let payload = base64.components(separatedBy: ",").last ?? base64
        guard let bytes = Data(base64Encoded: payload), let image = UIImage(data: bytes) else {
            throw AnimeClientError.emptyData
        }
        return AnimeCaptcha(uuid: uuid, image: image)
    }

    // MARK: 注册 / 登录 / 退出

    private func accountFields(_ kind: AnimeAccountKind, _ account: String) -> [String: Any] {
        let value = account.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["email": kind == .email ? value : "", "phone": kind == .phone ? value : "", "enum": kind.code]
    }

    /// 发邮箱 / 短信验证码（注册用），要先答对图形验证码
    func sendCode(kind: AnimeAccountKind, account: String, captcha: AnimeCaptcha, answer: String) async throws {
        var body = accountFields(kind, account)
        body["type"] = "register"
        body["uuid"] = captcha.uuid
        body["dots"] = answer.trimmingCharacters(in: .whitespaces)
        try await AnimeClient.shared.perform("/app/users/smscode", method: "POST", body: body)
    }

    func register(kind: AnimeAccountKind, account: String, nickname: String, code: String, password: String) async throws {
        var body = accountFields(kind, account)
        body["user_name"] = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        body["smscode"] = code.trimmingCharacters(in: .whitespaces)
        body["password"] = password
        try await AnimeClient.shared.perform("/app/users/register", method: "POST", body: body)
    }

    /// 登录只要账号和密码，不用验证码；同时登录旧版（评论/弹幕/消息）与新版 ZhuQue v1（积分/签到）
    func signIn(kind: AnimeAccountKind, account: String, password: String) async throws {
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines)
        var mutableLegacyBody = accountFields(kind, trimmed)
        mutableLegacyBody["password"] = password
        let legacyBody = mutableLegacyBody

        let legacyTask = Task { await Self.performLegacyLogin(body: legacyBody) }
        let v1Task = Task { await Self.performV1Login(account: trimmed, password: password, accountType: kind.rawValue) }

        let legacyResult = await withTaskCancellationHandler {
            await legacyTask.value
        } onCancel: {
            legacyTask.cancel()
        }
        let v1Result = await withTaskCancellationHandler {
            await v1Task.value
        } onCancel: {
            v1Task.cancel()
        }
        var legacyToken: String?
        var legacyError: Error?
        switch legacyResult {
        case .success(let token):
            legacyToken = token
            AnimeSigner.shared.setUserToken(token)
        case .failure(let error):
            legacyError = error
        }

        var v1Login: AnimeZhuqueLoginResult?
        var v1Error: Error?
        switch v1Result {
        case .success(let login):
            v1Login = login
        case .failure(let error):
            v1Error = error
        }

        if v1Login == nil, let legacyToken {
            v1Login = try? await AnimeZhuqueClient.shared.exchangeLegacyToken(legacyToken)
        }

        guard legacyToken != nil || v1Login != nil else {
            if let v1Error, case AnimeClientError.serverError = v1Error {
                throw v1Error
            }
            if let legacyError {
                throw legacyError
            }
            throw v1Error ?? AnimeClientError.emptyData
        }

        if let userJSON = v1Login?.userJSON, legacyToken == nil {
            let fetched = AnimeUser(json: userJSON)
            user = fetched
            Self.saveCachedUser(fetched)
        }

        v1NeedsRelogin = v1Login == nil
        isSignedIn = true
        lastError = ""
        Haptics.success()
        await refresh()
    }

    private static func performLegacyLogin(body: [String: Any]) async -> Result<String, Error> {
        do {
            let data = try await AnimeClient.shared.perform("/app/users/login", method: "POST", body: body)
            guard let json = data as? [String: Any],
                  let token = AnimeJSON.string(json, ["token"]),
                  token.split(separator: ".").count == 3 else {
                return .failure(AnimeClientError.emptyData)
            }
            return .success(token)
        } catch {
            return .failure(error)
        }
    }

    private static func performV1Login(account: String, password: String, accountType: String) async -> Result<AnimeZhuqueLoginResult, Error> {
        do {
            return .success(try await AnimeZhuqueClient.shared.login(account: account, password: password, accountType: accountType))
        } catch {
            return .failure(error)
        }
    }

    func signOut() async {
        // 先告诉服务端；失败也照样清掉本机的登录
        if AnimeSigner.shared.hasUserToken {
            _ = try? await AnimeClient.shared.call("/app/users/logout", method: "POST")
        }
        clearSession(message: "")
    }

    private func clearSession(message: String) {
        AnimeSigner.shared.setUserToken(nil)
        AnimeZhuqueClient.shared.clearTokens()
        isSignedIn = false
        user = nil
        tasks = []
        wallet = nil
        signCalendar = nil
        redeemTargetLabel = ""
        v1NeedsRelogin = false
        v1TodaySigned = nil
        v1CoinBalance = nil
        v1ContinuousSignDays = nil
        unread = [:]
        signedDay = ""
        lastRefreshedAt = nil
        Self.clearCachedUser()
        lastError = message
    }

    // MARK: 资料、任务、消息

    /// 登录后拉一遍资料、新版任务/积分/签到和消息汇总
    func refresh() async {
        guard isSignedIn, !InterfacePreview.active else { return }
        loadingUser = true
        defer { loadingUser = false }
        let infoTask = Task { await self.loadUser() }
        let taskListTask = Task { await self.loadTasks() }
        let summaryTask = Task { await self.loadUnread() }
        await withTaskCancellationHandler {
            await infoTask.value
            await taskListTask.value
            await summaryTask.value
        } onCancel: {
            infoTask.cancel()
            taskListTask.cancel()
            summaryTask.cancel()
        }
        if user != nil || wallet != nil { lastRefreshedAt = Date() }
    }

    func refreshIfNeeded() async {
        guard isSignedIn, !InterfacePreview.active, !loadingUser else { return }
        if let lastRefreshedAt, (user != nil || wallet != nil), Date().timeIntervalSince(lastRefreshedAt) < refreshThrottle {
            return
        }
        await refresh()
    }

    private func loadUser() async {
        if AnimeZhuqueClient.shared.hasUserToken {
            do {
                var fetched = try await AnimeZhuqueClient.shared.fetchUserInfo()
                if let latestCoin = wallet?.coinBalance ?? v1CoinBalance {
                    fetched = fetched.updating(coin: latestCoin)
                }
                if let latestDays = signCalendar?.continuousSignDays ?? v1ContinuousSignDays {
                    fetched = fetched.updating(signDays: latestDays)
                } else if let existingDays = user?.signDays, existingDays > 0 {
                    fetched = fetched.updating(signDays: existingDays)
                }
                user = fetched
                Self.saveCachedUser(fetched)
                signedDay = UserDefaults.standard.string(forKey: signedDayKey) ?? ""
                return
            } catch {
                if !AnimeSigner.shared.hasUserToken {
                    if isSignedIn { lastError = error.userMessage }
                    return
                }
            }
        }
        guard AnimeSigner.shared.hasUserToken else { return }
        do {
            let data = try await AnimeClient.shared.perform("/app/users/info")
            if let json = data as? [String: Any] {
                var fetched = AnimeUser(json: json)
                if let latestCoin = wallet?.coinBalance ?? v1CoinBalance {
                    fetched = fetched.updating(coin: latestCoin)
                }
                if let latestDays = signCalendar?.continuousSignDays ?? v1ContinuousSignDays {
                    fetched = fetched.updating(signDays: latestDays)
                }
                user = fetched
                Self.saveCachedUser(fetched)
                signedDay = UserDefaults.standard.string(forKey: signedDayKey) ?? ""
            }
        } catch {
            if isSignedIn { lastError = error.userMessage }
        }
    }

    func loadTasks() async {
        guard !InterfacePreview.active else { return }
        if isSignedIn && !AnimeZhuqueClient.shared.hasUserToken {
            let recovered = await AnimeZhuqueClient.shared.ensureV1SessionFromLegacyIfNeeded()
            v1NeedsRelogin = !recovered
        } else if AnimeZhuqueClient.shared.hasUserToken {
            v1NeedsRelogin = false
        }

        let hasV1Token = AnimeZhuqueClient.shared.hasUserToken
        let taskListHandle = Task { try? await AnimeZhuqueClient.shared.fetchTaskList() }
        let walletHandle = Task<AnimeWalletInfo?, Never> {
            hasV1Token ? (try? await AnimeZhuqueClient.shared.fetchWalletInfo()) : nil
        }
        let calendarHandle = Task<AnimeSignInCalendar?, Never> {
            hasV1Token ? (try? await AnimeZhuqueClient.shared.fetchSignInCalendar()) : nil
        }
        let previewHandle = Task<AnimeSignInCalendar?, Never> {
            hasV1Token ? nil : (try? await AnimeZhuqueClient.shared.fetchSignInRewardPreview())
        }

        let (taskList, fetchedWallet, fetchedCalendar, fetchedPreview) = await withTaskCancellationHandler {
            let list = await taskListHandle.value
            let walletInfo = await walletHandle.value
            let calendar = await calendarHandle.value
            let preview = await previewHandle.value
            return (list, walletInfo, calendar, preview)
        } onCancel: {
            taskListHandle.cancel()
            walletHandle.cancel()
            calendarHandle.cancel()
            previewHandle.cancel()
        }

        var effectiveCalendar = fetchedCalendar ?? fetchedPreview
        if effectiveCalendar == nil && hasV1Token {
            effectiveCalendar = try? await AnimeZhuqueClient.shared.fetchSignInRewardPreview()
        }

        if let taskList {
            tasks = taskList.tasks
            redeemTargetLabel = taskList.redeemTargetLabel
            v1TodaySigned = taskList.todaySigned
            if let balance = taskList.coinBalance {
                v1CoinBalance = balance
            }
            if taskList.continuousSignDays > 0 || !hasV1Token {
                v1ContinuousSignDays = taskList.continuousSignDays
            }
            if taskList.todaySigned {
                rememberSignedToday()
            }
        }

        if let fetchedWallet {
            wallet = fetchedWallet
            v1CoinBalance = fetchedWallet.coinBalance
            v1NeedsRelogin = false
        }

        if let effectiveCalendar {
            signCalendar = effectiveCalendar
            if effectiveCalendar.nextReward > 0 {
                signCoin = effectiveCalendar.nextReward
            } else if let todayCoins = effectiveCalendar.days.first(where: \.isToday)?.coins, todayCoins > 0 {
                signCoin = todayCoins
            }
            if hasV1Token && fetchedCalendar != nil {
                v1TodaySigned = effectiveCalendar.todaySigned
                v1ContinuousSignDays = effectiveCalendar.continuousSignDays
                if effectiveCalendar.todaySigned {
                    rememberSignedToday()
                }
            }
        }

        let syncedCoin = fetchedWallet?.coinBalance ?? v1CoinBalance
        let syncedDays = (fetchedCalendar != nil ? fetchedCalendar?.continuousSignDays : nil) ?? v1ContinuousSignDays
        if let existing = user, (syncedCoin != nil || syncedDays != nil) {
            let updated = existing.updating(coin: syncedCoin, signDays: syncedDays)
            if updated != existing {
                user = updated
                Self.saveCachedUser(updated)
            }
        }
    }

    nonisolated static func saveCachedUser(_ user: AnimeUser, in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(user) else { return }
        defaults.set(data, forKey: cachedUserKey)
    }

    nonisolated static func loadCachedUser(from defaults: UserDefaults = .standard) -> AnimeUser? {
        guard let data = defaults.data(forKey: cachedUserKey) else { return nil }
        return try? JSONDecoder().decode(AnimeUser.self, from: data)
    }

    nonisolated static func clearCachedUser(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cachedUserKey)
    }

    private func loadUnread() async {
        guard AnimeSigner.shared.hasUserToken else { return }
        guard let data = try? await AnimeClient.shared.perform("/app/messagebox") else { return }
        unread = Self.unreadCounts(in: data)
    }

    /// 汇总接口的结构没有展开：可能是 {sys: n, reply: n…}，也可能是 [{type, count}]
    static func unreadCounts(in data: Any) -> [AnimeMessageKind: Int] {
        var result: [AnimeMessageKind: Int] = [:]
        if let dict = data as? [String: Any] {
            for kind in AnimeMessageKind.allCases {
                if let value = dict[kind.rawValue] {
                    if let count = AnimeJSON.double(value) { result[kind] = Int(count) }
                    else if let inner = value as? [String: Any],
                            let count = AnimeJSON.int(inner, ["unread", "count", "num", "total"]) { result[kind] = count }
                }
            }
        }
        for record in AnimeJSON.records(in: data) {
            guard let type = AnimeJSON.string(record, ["type", "key", "action"]),
                  let kind = AnimeMessageKind(rawValue: type),
                  let count = AnimeJSON.int(record, ["unread", "count", "num", "total"]) else { continue }
            result[kind] = count
        }
        return result.filter { $0.value > 0 }
    }

    /// 每日签到（新版 ZhuQue v1 `POST /api/v1/app/client/vipCenter/task/signIn`）。
    /// 服务端回「今天已经签过到了哦 / 任务已被完成」说明今天已经签过：当成签到成功，不再提示错误。
    func signToday() async throws {
        do {
            let result = try await AnimeZhuqueClient.shared.signIn()
            Haptics.success()
            v1NeedsRelogin = false
            v1TodaySigned = true
            if result.newSignDays > 0 {
                v1ContinuousSignDays = result.newSignDays
            }
            if result.rewardAmount > 0 {
                let updatedCoin = displayCoin + result.rewardAmount
                v1CoinBalance = updatedCoin
                if let currentWallet = wallet {
                    wallet = AnimeWalletInfo(
                        coinBalance: updatedCoin,
                        totalEarned: currentWallet.totalEarned + result.rewardAmount,
                        totalSpent: currentWallet.totalSpent,
                        totalCharged: currentWallet.totalCharged
                    )
                }
            }
        } catch AnimeZhuqueError.authRequired {
            v1NeedsRelogin = true
            throw AnimeZhuqueError.authRequired
        } catch {
            let text = error.userMessage
            guard text.contains("已经签过") || text.contains("已被完成") || text.contains("已签到") || text.contains("已经签到") else {
                throw error
            }
            v1TodaySigned = true
        }
        rememberSignedToday()
        await loadTasks()
    }

    /// 领取普通任务奖励（新版 ZhuQue v1 `POST /api/v1/app/client/vipCenter/task/complete`）。
    @discardableResult
    func completeTask(_ task: AnimeTask) async throws -> AnimeTaskCompleteResult {
        do {
            let result = try await AnimeZhuqueClient.shared.completeTask(taskId: task.id, taskCode: task.taskCode)
            Haptics.success()
            v1NeedsRelogin = false
            await loadTasks()
            return result
        } catch AnimeZhuqueError.authRequired {
            v1NeedsRelogin = true
            throw AnimeZhuqueError.authRequired
        }
    }

    func messages(_ kind: AnimeMessageKind, page: Int) async throws -> [AnimeMessage] {
        let data = try await AnimeClient.shared.perform("/app/messagebox/\(kind.rawValue)?limit=20&page=\(page)")
        return AnimeJSON.records(in: data).compactMap { AnimeMessage(json: $0, kind: kind) }
    }

    func markRead(_ kind: AnimeMessageKind) {
        unread[kind] = nil
    }

    /// 接口里的头像地址是占位域名（6666.com），换不出真实地址时当作没有头像
    nonisolated static func usableImageURL(_ raw: String) -> String {
        guard let url = URL(string: raw), let host = url.host, !host.contains("6666.com") else { return "" }
        return raw
    }
}
