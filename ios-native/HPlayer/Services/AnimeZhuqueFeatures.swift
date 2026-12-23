import Foundation

// MARK: - ZhuQue v1 会员中心、兑换 VIP、金币流水与卡密兑换模型

struct AnimeVipTier: Identifiable, Equatable {
    let levelId: String
    let levelCode: Int
    let name: String
    let isCurrent: Bool

    var id: String { levelId.isEmpty ? name : levelId }

    init?(json: [String: Any]) {
        let levelId = AnimeJSON.string(json, ["levelId"]) ?? ""
        let name = AnimeJSON.string(json, ["name"]) ?? ""
        guard !levelId.isEmpty || !name.isEmpty else { return nil }
        self.levelId = levelId
        levelCode = AnimeJSON.int(json, ["levelCode"]) ?? 0
        self.name = name
        isCurrent = AnimeJSON.bool(json["isCurrent"])
    }
}

struct AnimeVipCenterInfo: Equatable {
    let isVip: Bool
    let vipName: String
    let currentLevelId: String
    let expireTime: String
    let coinBalance: Int
    let downloadEnabled: Bool
    let dailyDownloadLimit: Int
    let maxConcurrent: Int
    let maxDevices: Int
    let maxSpeed: [String]
    let tiers: [AnimeVipTier]

    init(
        isVip: Bool,
        vipName: String,
        currentLevelId: String,
        expireTime: String,
        coinBalance: Int,
        downloadEnabled: Bool,
        dailyDownloadLimit: Int,
        maxConcurrent: Int,
        maxDevices: Int,
        maxSpeed: [String],
        tiers: [AnimeVipTier]
    ) {
        self.isVip = isVip
        self.vipName = vipName
        self.currentLevelId = currentLevelId
        self.expireTime = expireTime
        self.coinBalance = coinBalance
        self.downloadEnabled = downloadEnabled
        self.dailyDownloadLimit = dailyDownloadLimit
        self.maxConcurrent = maxConcurrent
        self.maxDevices = maxDevices
        self.maxSpeed = maxSpeed
        self.tiers = tiers
    }

    init(json: [String: Any]) {
        isVip = AnimeJSON.bool(json["isVip"])
        vipName = AnimeJSON.string(json, ["vipName"]) ?? ""
        currentLevelId = AnimeJSON.string(json, ["currentLevelId"]) ?? ""
        expireTime = AnimeJSON.string(json, ["expireTime"]) ?? ""
        coinBalance = AnimeJSON.int(json, ["coinBalance"]) ?? 0
        downloadEnabled = AnimeJSON.bool(json["downloadEnabled"])
        dailyDownloadLimit = AnimeJSON.int(json, ["dailyDownloadLimit"]) ?? 0
        maxConcurrent = AnimeJSON.int(json, ["maxConcurrent"]) ?? 0
        maxDevices = AnimeJSON.int(json, ["maxDevices"]) ?? 0
        maxSpeed = json["maxSpeed"] as? [String] ?? []
        let rawTiers = json["tiers"] as? [[String: Any]] ?? []
        tiers = rawTiers.compactMap(AnimeVipTier.init(json:))
    }

    var formattedExpireDate: String {
        guard !expireTime.isEmpty else { return "" }
        if expireTime.count >= 10 {
            return String(expireTime.prefix(10))
        }
        return expireTime
    }

    var displayTierName: String {
        if !isVip { return "普通用户" }
        return vipName.isEmpty ? "VIP 会员" : vipName
    }
}

struct AnimeVipPlan: Identifiable, Equatable {
    let id: String
    let name: String
    let vipLevelId: String
    let coinPrice: Int
    let durationHours: Double
    let badgeText: String
    let originalPrice: Int
    let salePrice: Int
    let status: Int

    init(
        id: String,
        name: String,
        vipLevelId: String,
        coinPrice: Int,
        durationHours: Double,
        badgeText: String = "",
        originalPrice: Int = 0,
        salePrice: Int = 0,
        status: Int = 1
    ) {
        self.id = id
        self.name = name
        self.vipLevelId = vipLevelId
        self.coinPrice = coinPrice
        self.durationHours = durationHours
        self.badgeText = badgeText
        self.originalPrice = originalPrice
        self.salePrice = salePrice
        self.status = status
    }

    init?(json: [String: Any]) {
        guard let id = AnimeJSON.string(json, ["id"]), !id.isEmpty,
              let name = AnimeJSON.string(json, ["name"]), !name.isEmpty else { return nil }
        self.id = id
        self.name = name
        vipLevelId = AnimeJSON.string(json, ["vipLevelId"]) ?? ""
        coinPrice = AnimeJSON.int(json, ["coinPrice"]) ?? 0
        durationHours = AnimeJSON.double(json["durationHours"]) ?? 0
        badgeText = AnimeJSON.string(json, ["badgeText"]) ?? ""
        originalPrice = AnimeJSON.int(json, ["originalPrice"]) ?? 0
        salePrice = AnimeJSON.int(json, ["salePrice"]) ?? 0
        status = AnimeJSON.int(json, ["status"]) ?? 1
    }

    var durationLabel: String {
        guard durationHours > 0 else { return "" }
        if durationHours >= 720, durationHours.truncatingRemainder(dividingBy: 720) == 0 {
            let months = Int(durationHours / 720)
            return "\(months) 个月"
        }
        if durationHours >= 24, durationHours.truncatingRemainder(dividingBy: 24) == 0 {
            let days = Int(durationHours / 24)
            return "\(days) 天"
        }
        let hours = Int(durationHours.rounded())
        return "\(hours) 小时"
    }
}

struct AnimeVipPlanGroup: Identifiable, Equatable {
    let levelId: String
    let name: String
    let dailyDownloadLimit: Int
    let maxDevices: Int
    let maxConcurrentDevices: Int
    let dailyCastDuration: Int?
    let plans: [AnimeVipPlan]

    var id: String { levelId.isEmpty ? name : levelId }

    init?(json: [String: Any]) {
        let levelId = AnimeJSON.string(json, ["levelId"]) ?? ""
        let name = AnimeJSON.string(json, ["name"]) ?? ""
        let rawPlans = json["plans"] as? [[String: Any]] ?? []
        let parsedPlans = rawPlans.compactMap(AnimeVipPlan.init(json:)).filter { $0.coinPrice > 0 }
        guard !parsedPlans.isEmpty else { return nil }
        self.levelId = levelId
        self.name = name.isEmpty ? "会员套餐" : name
        dailyDownloadLimit = AnimeJSON.int(json, ["dailyDownloadLimit"]) ?? 0
        maxDevices = AnimeJSON.int(json, ["maxDevices"]) ?? 0
        maxConcurrentDevices = AnimeJSON.int(json, ["maxConcurrentDevices"]) ?? 0
        dailyCastDuration = AnimeJSON.int(json, ["dailyCastDuration"])
        plans = parsedPlans
    }
}

struct AnimeVipPlansResponse: Equatable {
    let currentVipLevelId: String
    let currentVipExpireAt: String
    let groups: [AnimeVipPlanGroup]

    init(json: [String: Any]) {
        currentVipLevelId = AnimeJSON.string(json, ["currentVipLevelId"]) ?? ""
        currentVipExpireAt = AnimeJSON.string(json, ["currentVipExpireAt"]) ?? ""
        let rawGroups = json["groups"] as? [[String: Any]] ?? []
        groups = rawGroups.compactMap(AnimeVipPlanGroup.init(json:))
    }
}

struct AnimeSubscribeResult: Equatable {
    let orderId: String
    let status: Int
    let coinDeducted: Bool
    let vipGranted: Bool
    let duplicate: Bool
    let message: String

    init(json: [String: Any]) {
        orderId = AnimeJSON.string(json, ["orderId"]) ?? ""
        status = AnimeJSON.int(json, ["status"]) ?? 0
        coinDeducted = AnimeJSON.bool(json["coinDeducted"])
        vipGranted = AnimeJSON.bool(json["vipGranted"])
        duplicate = AnimeJSON.bool(json["duplicate"])
        message = AnimeJSON.string(json, ["message", "msg"]) ?? ""
    }
}

struct AnimeSubscribeStatusResult: Equatable {
    let found: Bool
    let orderId: String
    let status: Int
    let coinDeducted: Bool
    let vipGranted: Bool
    let planId: String
    let payMethod: Int

    init(json: [String: Any]) {
        found = AnimeJSON.bool(json["found"])
        orderId = AnimeJSON.string(json, ["orderId"]) ?? ""
        status = AnimeJSON.int(json, ["status"]) ?? 0
        coinDeducted = AnimeJSON.bool(json["coinDeducted"])
        vipGranted = AnimeJSON.bool(json["vipGranted"])
        planId = AnimeJSON.string(json, ["planId"]) ?? ""
        payMethod = AnimeJSON.int(json, ["payMethod"]) ?? 0
    }
}

struct AnimeCoinRecord: Identifiable, Equatable {
    let id: String
    let amount: Int
    let balance: Int
    let type: Int
    let typeName: String
    let remark: String
    let createdAt: String

    init?(json: [String: Any]) {
        let amount = AnimeJSON.int(json, ["amount"]) ?? 0
        let typeName = AnimeJSON.string(json, ["typeName"]) ?? ""
        let remark = AnimeJSON.string(json, ["remark"]) ?? ""
        let createdAt = AnimeJSON.string(json, ["createdAt"]) ?? ""
        let rawId = AnimeJSON.string(json, ["id"]) ?? ""
        id = rawId.isEmpty ? "\(createdAt)-\(typeName)-\(amount)" : rawId
        self.amount = amount
        balance = AnimeJSON.int(json, ["balance"]) ?? 0
        type = AnimeJSON.int(json, ["type"]) ?? 0
        self.typeName = typeName.isEmpty ? "金币变动" : typeName
        self.remark = remark
        self.createdAt = createdAt
    }

    var displayTime: String {
        if createdAt.count >= 16 {
            return String(createdAt.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }
        return createdAt
    }
}

struct AnimeCoinRecordPage: Equatable {
    let records: [AnimeCoinRecord]
    let total: Int

    init(json: [String: Any]) {
        let raw = json["records"] as? [[String: Any]] ?? []
        records = raw.compactMap(AnimeCoinRecord.init(json:))
        total = AnimeJSON.int(json, ["total"]) ?? records.count
    }
}

struct AnimeCardRedeemInfo: Equatable {
    let redeemType: Int
    let faceValue: Int
    let unit: Int
    let coinAmount: Int
    let status: Int
    let expiredAt: Int64

    init(json: [String: Any]) {
        redeemType = AnimeJSON.int(json, ["redeemType"]) ?? 0
        faceValue = AnimeJSON.int(json, ["faceValue"]) ?? 0
        unit = AnimeJSON.int(json, ["unit"]) ?? 0
        coinAmount = AnimeJSON.int(json, ["coinAmount"]) ?? 0
        status = AnimeJSON.int(json, ["status"]) ?? 0
        expiredAt = Int64(AnimeJSON.double(json["expiredAt"]) ?? 0)
    }

    var summaryText: String {
        if coinAmount > 0 {
            return "可兑换 \(coinAmount) 金币"
        }
        if faceValue > 0 {
            let unitLabel: String
            switch unit {
            case 1: unitLabel = "小时"
            case 2: unitLabel = "天"
            case 3: unitLabel = "个月"
            default: unitLabel = "单位"
            }
            return "卡密面值：\(faceValue) \(unitLabel)"
        }
        return "卡密可用"
    }
}

struct AnimeCardRedeemResult: Equatable {
    let coinAmount: Int
    let duration: Int
    let redeemType: Int
    let unit: Int
    let vipLevel: String
    let message: String

    init(json: [String: Any]) {
        coinAmount = AnimeJSON.int(json, ["coinAmount"]) ?? 0
        duration = AnimeJSON.int(json, ["duration"]) ?? 0
        redeemType = AnimeJSON.int(json, ["redeemType"]) ?? 0
        unit = AnimeJSON.int(json, ["unit"]) ?? 0
        vipLevel = AnimeJSON.string(json, ["vipLevel"]) ?? ""
        message = AnimeJSON.string(json, ["message", "msg"]) ?? ""
    }
}

// MARK: - 签到双倍 / 补签 / 福利中心 / 邀请模型

struct AnimeSignInDoubleStatus: Equatable {
    let success: Bool
    let dateKey: Int
    let status: String
    let taskCode: String
    let rewardAmount: Int
    let rewardType: Int

    init(json: [String: Any]) {
        success = json["success"].map { AnimeJSON.bool($0) } ?? true
        dateKey = AnimeJSON.int(json, ["dateKey"]) ?? 0
        status = AnimeJSON.string(json, ["status"]) ?? ""
        taskCode = AnimeJSON.string(json, ["taskCode"]) ?? ""
        if let doubleReward = json["doubleReward"] as? [String: Any] {
            rewardAmount = AnimeJSON.int(doubleReward, ["rewardAmount"]) ?? 0
            rewardType = AnimeJSON.int(doubleReward, ["rewardType"]) ?? 1
        } else {
            rewardAmount = 0
            rewardType = 1
        }
    }
}

struct AnimeMakeupSignInResult: Equatable {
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

struct AnimeWelfareActivity: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let coverUrl: String
    let activityType: Int
    let rewardType: Int
    let rewardAmount: Int
    let claimed: Bool
    let claimCount: Int
    let perUserLimit: Int
    let remainingQuota: Int
    let totalQuota: Int
    let startAt: Int64
    let endAt: Int64

    init?(json: [String: Any]) {
        guard let id = AnimeJSON.string(json, ["id"]), !id.isEmpty,
              let title = AnimeJSON.string(json, ["title"]), !title.isEmpty else { return nil }
        self.id = id
        self.title = title
        subtitle = AnimeJSON.string(json, ["subtitle"]) ?? ""
        coverUrl = AnimeJSON.string(json, ["coverUrl"]) ?? ""
        activityType = AnimeJSON.int(json, ["activityType"]) ?? 0
        rewardType = AnimeJSON.int(json, ["rewardType"]) ?? 1
        rewardAmount = AnimeJSON.int(json, ["rewardAmount"]) ?? 0
        claimed = AnimeJSON.bool(json["claimed"])
        claimCount = AnimeJSON.int(json, ["claimCount"]) ?? 0
        perUserLimit = AnimeJSON.int(json, ["perUserLimit"]) ?? 0
        remainingQuota = AnimeJSON.int(json, ["remainingQuota"]) ?? 0
        totalQuota = AnimeJSON.int(json, ["totalQuota"]) ?? 0
        startAt = Int64(AnimeJSON.double(json["startAt"]) ?? 0)
        endAt = Int64(AnimeJSON.double(json["endAt"]) ?? 0)
    }

    var rewardLabel: String {
        guard rewardAmount > 0 else { return "" }
        switch rewardType {
        case 1: return "+\(rewardAmount) 金币"
        case 2: return "+\(rewardAmount) 小时会员"
        case 3: return "+\(rewardAmount) 小时 SVIP"
        case 4: return "+\(rewardAmount) 次观影"
        case 5: return "+\(rewardAmount) 次下载"
        case 6: return "+\(rewardAmount) 分钟投屏"
        default: return "+\(rewardAmount) 奖励"
        }
    }
}

struct AnimeWelfareHub: Equatable {
    let totalActivities: Int
    let activities: [AnimeWelfareActivity]

    init(json: [String: Any]) {
        let raw = json["activities"] as? [[String: Any]] ?? []
        activities = raw.compactMap(AnimeWelfareActivity.init(json:))
        totalActivities = AnimeJSON.int(json, ["totalActivities"]) ?? activities.count
    }
}

struct AnimeWelfareClaimResult: Equatable {
    let success: Bool
    let message: String
    let rewardType: Int
    let rewardAmount: Int

    init(json: [String: Any]) {
        success = json["success"].map { AnimeJSON.bool($0) } ?? true
        message = AnimeJSON.string(json, ["message", "msg"]) ?? ""
        rewardType = AnimeJSON.int(json, ["rewardType"]) ?? 1
        rewardAmount = AnimeJSON.int(json, ["rewardAmount"]) ?? 0
    }
}

struct AnimeInviteInfo: Equatable {
    let hasInviteActivity: Bool
    let activityTitle: String
    let activitySubtitle: String
    let myInviteCode: String
    let myReferrer: String
    let hasBoundInviteCode: Bool
    let totalInvited: Int
    let inviterRewardAmount: Int
    let inviteeRewardAmount: Int

    init(json: [String: Any]) {
        hasInviteActivity = AnimeJSON.bool(json["hasInviteActivity"])
        activityTitle = AnimeJSON.string(json, ["activityTitle"]) ?? ""
        activitySubtitle = AnimeJSON.string(json, ["activitySubtitle"]) ?? ""
        myInviteCode = AnimeJSON.string(json, ["myInviteCode"]) ?? ""
        myReferrer = AnimeJSON.string(json, ["myReferrer"]) ?? ""
        hasBoundInviteCode = AnimeJSON.bool(json["hasBoundInviteCode"])
        totalInvited = AnimeJSON.int(json, ["totalInvited"]) ?? 0
        inviterRewardAmount = AnimeJSON.int(json, ["inviterRewardAmount"]) ?? 0
        inviteeRewardAmount = AnimeJSON.int(json, ["inviteeRewardAmount"]) ?? 0
    }
}

// MARK: - 追番日历 / 热播榜 / 搜索热词模型

struct AnimeCalendarChannel: Identifiable, Equatable {
    let channelId: String
    let name: String
    let count: Int

    var id: String { channelId }

    init?(json: [String: Any]) {
        guard let channelId = AnimeJSON.string(json, ["channelId"]),
              let name = AnimeJSON.string(json, ["name"]),
              !name.isEmpty else { return nil }
        self.channelId = channelId
        self.name = name
        count = AnimeJSON.int(json, ["count"]) ?? 0
    }
}

struct AnimeCalendarDay: Identifiable, Equatable {
    let playDate: String
    let updateTime: String
    let items: [AnimeVideoItem]

    var id: String { playDate }

    init?(json: [String: Any]) {
        let playDate = AnimeJSON.string(json, ["playDate"]) ?? ""
        let rawItems = json["videoCalendarData"] as? [[String: Any]] ?? []
        let items: [AnimeVideoItem] = rawItems.compactMap { v in
            guard let idStr = AnimeJSON.string(v, ["videoId", "id"]),
                  let idInt = Int(idStr) else { return nil }
            let yearInt = AnimeJSON.int(v, ["year"])
            let epNum = AnimeJSON.string(v, ["episodeNum"]) ?? ""
            let updateDesc = AnimeJSON.string(v, ["updateDesc"]) ?? ""
            let continu: String?
            if !updateDesc.isEmpty {
                continu = updateDesc
            } else if !epNum.isEmpty {
                continu = "第\(epNum)集"
            } else {
                continu = nil
            }
            return AnimeVideoItem(
                id: idInt,
                cid: AnimeJSON.string(v, ["channelId", "categoryId"]).flatMap(Int.init),
                name: AnimeJSON.string(v, ["videoName", "title", "name"]) ?? "",
                ename: AnimeJSON.string(v, ["subTitle"]),
                pic: AnimeJSON.string(v, ["coverUrl"]),
                year: (yearInt ?? 0) > 0 ? String(yearInt!) : nil,
                area: AnimeJSON.string(v, ["area"]),
                continu: continu,
                total: nil,
                isend: nil,
                type: AnimeJSON.string(v, ["typeItemName", "categoryName"]),
                actor: nil,
                director: nil,
                content: AnimeJSON.string(v, ["description"]),
                updatedAt: nil,
                stars: nil
            )
        }
        guard !playDate.isEmpty || !items.isEmpty else { return nil }
        self.playDate = playDate
        updateTime = AnimeJSON.string(json, ["updateTime"]) ?? ""
        self.items = items
    }
}

struct AnimeCalendarResponse: Equatable {
    let days: [AnimeCalendarDay]
    let channels: [AnimeCalendarChannel]
    let total: Int

    init(json: [String: Any]) {
        let rawDays = json["data"] as? [[String: Any]] ?? []
        days = rawDays.compactMap(AnimeCalendarDay.init(json:))
        let rawChannels = json["channels"] as? [[String: Any]] ?? []
        channels = rawChannels.compactMap(AnimeCalendarChannel.init(json:))
        if let pageinfo = json["pageinfo"] as? [String: Any],
           let total = AnimeJSON.int(pageinfo, ["total"]) {
            self.total = total
        } else {
            self.total = days.reduce(0) { $0 + $1.items.count }
        }
    }
}

struct AnimeHotSearchItem: Identifiable, Equatable {
    let rank: Int
    let heatValue: Int
    let trendType: String
    let item: AnimeVideoItem

    var id: Int { item.id }
}

struct AnimeSearchConfig: Equatable {
    let defaultKeyword: String
    let title: String
    let items: [AnimeHotSearchItem]

    init(json: [String: Any]) {
        defaultKeyword = AnimeJSON.string(json, ["defaultKeyword"]) ?? ""
        if let hotSearch = json["hotSearchData"] as? [String: Any] {
            title = AnimeJSON.string(hotSearch, ["title"]) ?? "热搜榜"
            let rawItems = hotSearch["items"] as? [[String: Any]] ?? []
            items = rawItems.compactMap { entry in
                guard let video = entry["video"] as? [String: Any],
                      let parsed = AnimeZhuqueClient.parseSingleVideoItem(from: video) else { return nil }
                return AnimeHotSearchItem(
                    rank: AnimeJSON.int(entry, ["rank"]) ?? 0,
                    heatValue: AnimeJSON.int(entry, ["heatValue"]) ?? 0,
                    trendType: AnimeJSON.string(entry, ["trendType"]) ?? "",
                    item: parsed
                )
            }
        } else {
            title = "热搜榜"
            items = []
        }
    }
}

// MARK: - ZhuQueClient 扩展：VIP 兑换、金币流水、卡密、福利、追番日历、热播榜与搜索

extension AnimeZhuqueClient {
    /// 获取当前 VIP 会员中心状态与权益。
    func fetchVipCenterInfo() async throws -> AnimeVipCenterInfo {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/info",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeVipCenterInfo(json: dict)
    }

    /// 获取可兑换的 VIP / SVIP 套餐列表。
    func fetchVipPlans() async throws -> AnimeVipPlansResponse {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/plans",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeVipPlansResponse(json: dict)
    }

    /// 使用金币兑换 VIP 套餐（`payMethod = 3` 表示金币支付，`idempotencyKey` 防重复扣款）。
    func subscribeVipWithCoins(
        planId: String,
        idempotencyKey: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    ) async throws -> AnimeSubscribeResult {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/subscribe",
            params: [
                "planId": planId,
                "payMethod": 3,
                "idempotencyKey": idempotencyKey,
            ],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeSubscribeResult(json: dict)
    }

    /// 按订单号查询兑换订单状态（仅在调用方明确持有匹配的 `idempotencyKey` 时传入）。
    func fetchSubscribeStatus(orderId: String, idempotencyKey: String? = nil) async throws -> AnimeSubscribeStatusResult {
        var params: [String: Any] = ["orderId": orderId]
        if let idempotencyKey, !idempotencyKey.isEmpty {
            params["idempotencyKey"] = idempotencyKey
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/subscribe/status",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeSubscribeStatusResult(json: dict)
    }

    /// 查询金币收支流水。`flow`: `""`（全部）/ `"in"`（收入）/ `"out"`（支出）。
    func fetchCoinRecords(flow: String = "", page: Int = 1, pageSize: Int = 20) async throws -> AnimeCoinRecordPage {
        var params: [String: Any] = [
            "pageIndex": max(1, page),
            "pageSize": max(1, pageSize),
        ]
        if !flow.isEmpty {
            params["flow"] = flow
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/coin/records",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeCoinRecordPage(json: dict)
    }

    /// 查询卡密/激活码信息（实体卡密兑换，不同于金币兑换 VIP）。
    func fetchCardRedeemInfo(cardKey: String, cardNo: String = "") async throws -> AnimeCardRedeemInfo {
        var params: [String: Any] = ["cardKey": cardKey.trimmingCharacters(in: .whitespacesAndNewlines)]
        let trimmedNo = cardNo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNo.isEmpty {
            params["cardNo"] = trimmedNo
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vip/info",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeCardRedeemInfo(json: dict)
    }

    /// 兑换卡密/激活码。
    func redeemCard(cardKey: String, cardNo: String = "") async throws -> AnimeCardRedeemResult {
        var params: [String: Any] = ["cardKey": cardKey.trimmingCharacters(in: .whitespacesAndNewlines)]
        let trimmedNo = cardNo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNo.isEmpty {
            params["cardNo"] = trimmedNo
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vip/redeem",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeCardRedeemResult(json: dict)
    }

    /// 查询今日签到双倍奖励状态。
    func fetchSignInDoubleStatus() async throws -> AnimeSignInDoubleStatus {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/signIn/doubleStatus",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeSignInDoubleStatus(json: dict)
    }

    /// 补签（若服务端要求广告凭证 `adToken`，将如实透传服务端提示）。
    func makeupSignIn(targetDay: Int, adToken: String = "") async throws -> AnimeMakeupSignInResult {
        var params: [String: Any] = ["targetDay": targetDay]
        if !adToken.isEmpty {
            params["adToken"] = adToken
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/signIn/makeup",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        let result = AnimeMakeupSignInResult(json: dict)
        if !result.success {
            let msg = result.message.isEmpty ? envelope.message : result.message
            throw AnimeClientError.serverError(code: envelope.code, message: msg)
        }
        return result
    }

    /// 获取福利中心活动列表。
    func fetchWelfareHub() async throws -> AnimeWelfareHub {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/welfare/hub",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeWelfareHub(json: dict)
    }

    /// 领取福利中心活动奖励或兑换活动码。
    func claimWelfareActivity(activityId: String, promoCode: String = "") async throws -> AnimeWelfareClaimResult {
        var params: [String: Any] = ["activityId": activityId]
        let trimmed = promoCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            params["promoCode"] = trimmed
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/welfare/claim",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        let result = AnimeWelfareClaimResult(json: dict)
        if !result.success {
            let msg = result.message.isEmpty ? envelope.message : result.message
            throw AnimeClientError.serverError(code: envelope.code, message: msg)
        }
        return result
    }

    /// 获取邀请好友活动与我的邀请码信息。
    func fetchInviteInfo() async throws -> AnimeInviteInfo {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/welfare/inviteInfo",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeInviteInfo(json: dict)
    }

    /// 绑定好友邀请码。
    func bindInviteCode(_ code: String) async throws -> String {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/welfare/bindInviteCode",
            params: ["inviteCode": code.trimmingCharacters(in: .whitespacesAndNewlines)],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        if let dict = envelope.data as? [String: Any] {
            let ok = dict["success"].map { AnimeJSON.bool($0) } ?? true
            let msg = AnimeJSON.string(dict, ["message", "msg"]) ?? ""
            if !ok {
                throw AnimeClientError.serverError(code: envelope.code, message: msg)
            }
            return msg.isEmpty ? "邀请码绑定成功" : msg
        }
        return envelope.message.isEmpty ? "邀请码绑定成功" : envelope.message
    }

    // MARK: 追番日历 / 热播榜 / 推荐 / 热搜与搜索联想（游客可调用）

    /// 获取追番更新日历（`playDate`: `YYYY-MM-DD`）。
    func fetchV1ScheduleCalendar(playDate: String, page: Int = 1, pageSize: Int = 50) async throws -> AnimeCalendarResponse {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/schedule/calendar",
            params: [
                "playDate": playDate,
                "pageIndex": max(1, page),
                "pageSize": max(1, pageSize),
            ]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeCalendarResponse(json: dict)
    }

    /// 获取热播榜（`home/hot`）。
    func fetchV1HomeHot() async throws -> [AnimeVideoItem] {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/home/hot",
            params: [:]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any],
              let hotPlay = dict["hotPlay"] as? [String: Any],
              let rawItems = hotPlay["items"] as? [[String: Any]] else {
            return []
        }
        return rawItems.compactMap { entry in
            guard let video = entry["video"] as? [String: Any] else { return nil }
            return Self.parseSingleVideoItem(from: video)
        }
    }

    /// 获取猜你喜欢推荐列表（`home/recommend`）。
    func fetchV1HomeRecommend(categoryId: String = "", page: Int = 1, pageSize: Int = 20, videoId: String = "") async throws -> AnimeVideoListResult {
        var params: [String: Any] = [
            "pageIndex": max(1, page),
            "pageSize": max(1, pageSize),
        ]
        if !categoryId.isEmpty { params["categoryId"] = categoryId }
        if !videoId.isEmpty { params["videoId"] = videoId }
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/home/recommend",
            params: params
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any],
              let guess = dict["guessYouLike"] as? [String: Any] else {
            return AnimeVideoListResult(total: 0, items: [])
        }
        return Self.parseVideoListResult(from: guess)
    }

    /// 获取搜索默认词与热搜榜（`video/searchConfig`）。
    func fetchV1SearchConfig() async throws -> AnimeSearchConfig {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/video/searchConfig",
            params: [:]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeSearchConfig(json: dict)
    }

    /// 获取搜索联想词/视频（`video/searchSuggest`）。
    func fetchV1SearchSuggest(keyword: String, pageSize: Int = 10) async throws -> [AnimeVideoItem] {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/video/searchSuggest",
            params: [
                "keyword": keyword,
                "pageSize": max(1, pageSize),
            ]
        )
        try ensureBusinessSuccess(envelope)
        return Self.parseVideoListResult(from: envelope.data).items
    }

    static func parseSingleVideoItem(from v: [String: Any]) -> AnimeVideoItem? {
        guard let idStr = AnimeJSON.string(v, ["id"]),
              let idInt = Int(idStr) else { return nil }
        let yearInt = AnimeJSON.int(v, ["year"])
        let scoreVal = AnimeJSON.double(v["score"]) ?? 0
        let stars = scoreVal > 0 ? String(format: scoreVal.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", scoreVal) : nil
        return AnimeVideoItem(
            id: idInt,
            cid: AnimeJSON.string(v, ["categoryId"]).flatMap(Int.init),
            name: AnimeJSON.string(v, ["title", "name"]) ?? "",
            ename: AnimeJSON.string(v, ["subTitle", "alias"]),
            pic: AnimeJSON.string(v, ["coverUrl", "posterUrl"]),
            year: (yearInt ?? 0) > 0 ? String(yearInt!) : nil,
            area: AnimeJSON.string(v, ["area"]),
            continu: formatV1ContinuPublic(v),
            total: AnimeJSON.int(v, ["totalEpisodes"]),
            isend: AnimeJSON.int(v, ["isFinished"]),
            type: AnimeJSON.string(v, ["types", "tags"]),
            actor: AnimeJSON.string(v, ["actors"]),
            director: AnimeJSON.string(v, ["director"]),
            content: AnimeJSON.string(v, ["description"]),
            updatedAt: AnimeJSON.string(v, ["updatedAt"]),
            stars: stars
        )
    }

    private static func formatV1ContinuPublic(_ video: [String: Any]) -> String? {
        if let schedule = AnimeJSON.string(video, ["updateSchedule", "customText"])?.trimmingCharacters(in: .whitespacesAndNewlines),
           !schedule.isEmpty {
            return schedule
        }
        let isFinished = (AnimeJSON.int(video, ["isFinished"]) ?? 0) == 1
        let total = AnimeJSON.int(video, ["totalEpisodes"]) ?? 0
        let current = AnimeJSON.int(video, ["currentEpisodes"]) ?? 0
        if isFinished && (total > 0 || current > 0) {
            return "全\(max(total, current))集"
        }
        if current > 0 {
            return "更新至\(current)集"
        }
        return nil
    }
}
