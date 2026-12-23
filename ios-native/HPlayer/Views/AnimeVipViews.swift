import SwiftUI
import UIKit

// MARK: - 会员中心 / 金币兑换 VIP / 卡密兑换

/// 会员中心：当前会员状态与权益 → 金币兑换 VIP/SVIP 套餐（payMethod=3 + 幂等键）→ 卡密/激活码兑换。
struct AnimeVipCenterView: View {
    @ObservedObject private var account = AnimeAccount.shared
    @State private var loading = false
    @State private var confirmingPlan: AnimeVipPlan?
    @State private var pendingIdempotencyKey = ""
    @State private var redeemingPlanID: String?
    @State private var notice = ""
    @State private var error = ""

    // 卡密兑换（独立于金币兑换 VIP）
    @State private var cardKey = ""
    @State private var cardNo = ""
    @State private var cardInfoText = ""
    @State private var cardWorking = false
    @State private var cardError = ""
    @State private var cardNotice = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                statusCard.reveal(0)

                if account.v1NeedsRelogin {
                    DesignNotice(symbol: AppIcon.alert.name, text: "会员与兑换已升级新版接口，请退出后重新登录账号", warning: true)
                }
                if !error.isEmpty {
                    DesignNotice(symbol: AppIcon.alert.name, text: error, warning: true)
                }
                if !notice.isEmpty {
                    DesignNotice(symbol: AppIcon.success.name, text: notice)
                }

                plansSection.reveal(1)
                cardRedeemSection.reveal(2)

                SettingsSection(title: "账单与记录") {
                    NavigationLink(value: MineRoute.coinRecords) {
                        LibraryActionRow(
                            symbol: AppIcon.coin.name,
                            title: "金币明细",
                            value: "\(account.displayCoin) 金币"
                        )
                    }
                    .buttonStyle(.pressable(scale: 0.985))
                    .accessibilityIdentifier("vip.coinRecords")
                }
                .reveal(3)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.vertical, Theme.Space.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("会员与兑换")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-vip-center")
        .refreshable { await reload() }
        .task { await reload() }
        .confirmationDialog(
            "确认使用金币兑换",
            isPresented: Binding(
                get: { confirmingPlan != nil },
                set: { if !$0 { confirmingPlan = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let plan = confirmingPlan {
                Button("消耗 \(plan.coinPrice) 金币兑换「\(plan.name)」") {
                    redeem(plan, idempotencyKey: pendingIdempotencyKey)
                }
            }
            Button("取消", role: .cancel) { confirmingPlan = nil }
        } message: {
            if let plan = confirmingPlan {
                Text("当前余额 \(account.displayCoin) 金币，兑换后剩余 \(max(0, account.displayCoin - plan.coinPrice)) 金币。")
            }
        }
    }

    private var statusCard: some View {
        let isVip = account.displayIsVip
        let expire = account.vipInfo?.formattedExpireDate ?? ""
        return VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: Theme.Space.sm) {
                        Text(isVip ? account.displayVipName : "普通用户")
                            .font(.display(22))
                            .foregroundStyle(Theme.textPrimary)
                        if isVip {
                            TagBadge(text: "生效中", style: .accent)
                        }
                    }
                    if isVip && !expire.isEmpty {
                        Text("有效期至 \(expire)")
                            .font(Theme.Typo.meta.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Text("使用签到与任务获得的金币即可兑换会员")
                            .font(Theme.Typo.meta)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: Theme.Space.sm)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(account.displayCoin)")
                        .font(.display(28))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .rollingNumber()
                    Text("可用金币")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            if let info = account.vipInfo {
                let tags = entitlementTags(from: info)
                if !tags.isEmpty {
                    HStack(spacing: Theme.Space.sm) {
                        ForEach(tags, id: \.self) { tag in
                            TagBadge(text: tag, style: .neutral)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(Theme.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    private func entitlementTags(from info: AnimeVipCenterInfo) -> [String] {
        var tags: [String] = []
        if info.dailyDownloadLimit > 0 {
            tags.append("每日下载 \(info.dailyDownloadLimit)")
        }
        if info.maxDevices > 0 {
            tags.append("最多 \(info.maxDevices) 设备")
        }
        if info.maxConcurrent > 0 {
            tags.append("同时 \(info.maxConcurrent) 台")
        }
        return Array(tags.prefix(3))
    }

    @ViewBuilder
    private var plansSection: some View {
        let groups = account.vipPlans?.groups ?? []
        if groups.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                GroupLabel(title: "金币兑换会员")
                if loading {
                    HStack {
                        Spacer()
                        ProgressView().tint(Theme.textSecondary)
                        Spacer()
                    }
                    .frame(minHeight: 120)
                    .surfaceCard()
                } else {
                    EmptyStateView(
                        icon: AppIcon.coin.name,
                        title: "暂无可兑换套餐",
                        message: "下拉刷新或稍后再试。",
                        actionTitle: "重新加载"
                    ) {
                        Task { await reload() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                    .surfaceCard()
                }
            }
        } else {
            ForEach(groups) { group in
                SettingsSection(title: group.name, footnote: groupFootnote(group)) {
                    ForEach(Array(group.plans.enumerated()), id: \.element.id) { index, plan in
                        if index > 0 { RowDivider(leading: Theme.Space.lg) }
                        planRow(plan)
                    }
                }
            }
        }
    }

    private func groupFootnote(_ group: AnimeVipPlanGroup) -> String {
        var parts: [String] = []
        if group.dailyDownloadLimit > 0 { parts.append("每日下载 \(group.dailyDownloadLimit) 次") }
        if group.maxDevices > 0 { parts.append("支持 \(group.maxDevices) 台设备") }
        if group.maxConcurrentDevices > 0 { parts.append("同时在线 \(group.maxConcurrentDevices) 台") }
        return parts.joined(separator: " · ")
    }

    private func planRow(_ plan: AnimeVipPlan) -> some View {
        let affordable = account.displayCoin >= plan.coinPrice
        let isRedeeming = redeemingPlanID == plan.id
        return HStack(spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Theme.Space.xs) {
                    Text(plan.name)
                        .font(Theme.Typo.row.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    if !plan.badgeText.isEmpty {
                        TagBadge(text: plan.badgeText, style: .accent)
                    }
                }
                HStack(spacing: 6) {
                    if !plan.durationLabel.isEmpty {
                        Text(plan.durationLabel)
                    }
                    Text("\(plan.coinPrice) 金币")
                        .monospacedDigit()
                        .foregroundStyle(affordable ? Theme.accent : Theme.textTertiary)
                }
                .font(Theme.Typo.meta)
                .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: Theme.Space.sm)
            Button {
                error = ""
                notice = ""
                pendingIdempotencyKey = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                confirmingPlan = plan
            } label: {
                HStack(spacing: 4) {
                    if isRedeeming {
                        ProgressView().controlSize(.mini).tint(Theme.onPrimary)
                    }
                    Text(isRedeeming ? "兑换中" : (affordable ? "兑换" : "金币不足"))
                }
                .font(Theme.Typo.meta.weight(.semibold))
                .foregroundStyle(affordable ? Theme.onPrimary : Theme.textMuted)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(affordable ? Theme.primaryAction : Theme.surfaceHigh, in: Capsule())
            }
            .buttonStyle(.pressable(scale: 0.95))
            .disabled(!affordable || redeemingPlanID != nil)
            .accessibilityIdentifier("vip.redeem.\(plan.id)")
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.vertical, Theme.Space.md)
        .frame(minHeight: 64)
    }

    private var cardRedeemSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            GroupLabel(title: "卡密 / 激活码兑换")
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                AccountField(
                    label: "卡密",
                    placeholder: "输入卡密或激活码",
                    text: $cardKey,
                    identifier: "vip.cardKey"
                )
                AccountField(
                    label: "卡号（选填）",
                    placeholder: "如有卡号可填写",
                    text: $cardNo,
                    identifier: "vip.cardNo"
                )
                if !cardInfoText.isEmpty {
                    DesignNotice(symbol: AppIcon.info.name, text: cardInfoText)
                }
                if !cardError.isEmpty {
                    DesignNotice(symbol: AppIcon.alert.name, text: cardError, warning: true)
                }
                if !cardNotice.isEmpty {
                    DesignNotice(symbol: AppIcon.success.name, text: cardNotice)
                }
                HStack(spacing: Theme.Space.md) {
                    Button(action: queryCard) {
                        Text("查询卡密")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SecondaryActionStyle())
                    .disabled(cardKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cardWorking)
                    .accessibilityIdentifier("vip.card.query")

                    Button(action: redeemCardKey) {
                        HStack(spacing: Theme.Space.xs) {
                            if cardWorking { ProgressView().controlSize(.small).tint(Theme.onPrimary) }
                            Text("立即兑换")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryActionStyle())
                    .disabled(cardKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cardWorking)
                    .accessibilityIdentifier("vip.card.redeem")
                }
            }
            .padding(Theme.Space.lg)
            .surfaceCard()
            Text("上方套餐使用「金币」直接兑换会员；此处仅用于实体卡密/激活码。")
                .font(Theme.Typo.caption)
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, Theme.Space.xs)
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        await account.loadVipCenter()
    }

    private func redeem(_ plan: AnimeVipPlan, idempotencyKey: String) {
        confirmingPlan = nil
        error = ""
        notice = ""
        redeemingPlanID = plan.id
        Task {
            defer { redeemingPlanID = nil }
            do {
                let result = try await account.redeemVipPlan(plan, idempotencyKey: idempotencyKey)
                let msg = result.message.isEmpty ? "已兑换「\(plan.name)」" : result.message
                if !result.orderId.isEmpty {
                    notice = "\(msg)（订单号 \(result.orderId)）"
                } else {
                    notice = msg
                }
            } catch {
                self.error = error.userMessage
                Haptics.warning()
            }
        }
    }

    private func queryCard() {
        cardError = ""
        cardNotice = ""
        cardInfoText = ""
        cardWorking = true
        Task {
            defer { cardWorking = false }
            do {
                let info = try await account.fetchCardInfo(cardKey: cardKey, cardNo: cardNo)
                cardInfoText = info.summaryText
            } catch {
                cardError = error.userMessage
                Haptics.warning()
            }
        }
    }

    private func redeemCardKey() {
        cardError = ""
        cardNotice = ""
        cardWorking = true
        Task {
            defer { cardWorking = false }
            do {
                let result = try await account.redeemCard(cardKey: cardKey, cardNo: cardNo)
                cardNotice = result.message.isEmpty ? "兑换成功" : result.message
                cardKey = ""
                cardNo = ""
                cardInfoText = ""
            } catch {
                cardError = error.userMessage
                Haptics.warning()
            }
        }
    }
}

// MARK: - 金币收支明细

struct AnimeCoinRecordsView: View {
    enum Flow: String, CaseIterable, Identifiable {
        case all = ""
        case income = "in"
        case expense = "out"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .income: return "收入"
            case .expense: return "支出"
            }
        }
    }

    @ObservedObject private var account = AnimeAccount.shared
    @State private var flow: Flow = .all
    @State private var records: [AnimeCoinRecord] = []
    @State private var page = 0
    @State private var exhausted = false
    @State private var loading = false
    @State private var error = ""

    private let pageSize = 20

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.lg) {
                Picker("明细筛选", selection: $flow) {
                    ForEach(Flow.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("coin.flow")

                if records.isEmpty {
                    Group {
                        if loading {
                            ProgressView().tint(Theme.textSecondary)
                        } else if !error.isEmpty {
                            EmptyStateView(icon: AppIcon.alert.name, title: "明细没有加载出来", message: error, actionTitle: "重新加载") {
                                Task { await reload() }
                            }
                        } else {
                            EmptyStateView(icon: AppIcon.coin.name, title: "暂无金币明细", message: "签到、做任务或兑换会员后的记录会显示在这里。")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                            if index > 0 { RowDivider(leading: Theme.Space.lg) }
                            recordRow(record)
                                .onAppear {
                                    if index == records.count - 1 {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                    }
                    .surfaceCard()
                    if loading {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small).tint(Theme.textSecondary)
                            Spacer()
                        }
                        .padding(.vertical, Theme.Space.sm)
                    }
                }
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.vertical, Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("金币明细")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-coin-records")
        .refreshable { await reload() }
        .task(id: flow) { await reload() }
    }

    private func recordRow(_ record: AnimeCoinRecord) -> some View {
        let positive = record.amount >= 0
        return HStack(alignment: .center, spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.typeName)
                    .font(Theme.Typo.row)
                    .foregroundStyle(Theme.textPrimary)
                let sub = [record.remark, record.displayTime].filter { !$0.isEmpty }.joined(separator: " · ")
                if !sub.isEmpty {
                    Text(sub)
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Theme.Space.sm)
            VStack(alignment: .trailing, spacing: 2) {
                Text(positive ? "+\(record.amount)" : "\(record.amount)")
                    .font(Theme.Typo.headline.monospacedDigit())
                    .foregroundStyle(positive ? Theme.accent : Theme.textPrimary)
                if record.balance > 0 {
                    Text("余额 \(record.balance)")
                        .font(Theme.Typo.caption.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.vertical, Theme.Space.md)
        .frame(minHeight: 60)
    }

    private func reload() async {
        page = 0
        exhausted = false
        error = ""
        records = []
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, !exhausted, !InterfacePreview.active else { return }
        loading = true
        defer { loading = false }
        let requestedFlow = flow
        do {
            let next = try await account.loadCoinRecords(flow: requestedFlow.rawValue, page: page + 1, pageSize: pageSize)
            guard requestedFlow == flow else { return }
            let known = Set(records.map(\.id))
            records += next.records.filter { !known.contains($0.id) }
            page += 1
            exhausted = next.records.count < pageSize || records.count >= next.total
        } catch {
            guard requestedFlow == flow else { return }
            self.error = error.userMessage
            exhausted = true
        }
    }
}

// MARK: - 完整积分日历

struct AnimeSignInCalendarView: View {
    @ObservedObject private var account = AnimeAccount.shared
    @State private var signing = false
    @State private var makingUpDay: Int?
    @State private var error = ""
    @State private var notice = ""

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 7)

    var body: some View {
        let calendar = account.signCalendar
        let days = calendar?.days ?? []
        let signed = account.signedToday

        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                summaryCard(calendar: calendar, signed: signed).reveal(0)

                if !error.isEmpty {
                    DesignNotice(symbol: AppIcon.alert.name, text: error, warning: true)
                }
                if !notice.isEmpty {
                    DesignNotice(symbol: AppIcon.success.name, text: notice)
                }

                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    HStack {
                        Text(calendar.map { "签到周期（\($0.cycleDays) 天）" } ?? "签到日历")
                            .font(Theme.Typo.headline)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if let remain = calendar?.nextMilestoneRemainDays, remain > 0 {
                            Text("距下一里程碑 \(remain) 天")
                                .font(Theme.Typo.meta.monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }
                    }

                    if days.isEmpty {
                        EmptyStateView(icon: AppIcon.clock.name, title: "暂无日历数据", message: "下拉刷新重试。")
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(days) { day in
                                calendarCell(day, signedToday: signed)
                            }
                        }
                    }

                    if let makeupDay = calendar?.makeupTargetDay, makeupDay > 0 {
                        Button {
                            makeup(day: makeupDay)
                        } label: {
                            HStack(spacing: Theme.Space.xs) {
                                if makingUpDay == makeupDay {
                                    ProgressView().controlSize(.small).tint(Theme.textPrimary)
                                }
                                Text("补签第 \(makeupDay) 天")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SecondaryActionStyle())
                        .disabled(makingUpDay != nil)
                        .accessibilityIdentifier("calendar.makeup")
                    }

                    Button(action: sign) {
                        HStack(spacing: Theme.Space.sm) {
                            if signing { ProgressView().controlSize(.small).tint(Theme.onPrimary) }
                            Text(signed ? "今天已签到" : "签到 +\(account.signCoin) 金币")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryActionStyle())
                    .disabled(signed || signing)
                    .accessibilityIdentifier("calendar.sign")
                }
                .padding(Theme.Space.lg)
                .surfaceCard()
                .reveal(1)

                if let milestones = calendar?.milestones, !milestones.isEmpty {
                    SettingsSection(title: "连续签到里程碑") {
                        ForEach(Array(milestones.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { RowDivider(leading: Theme.Space.lg) }
                            let reached = account.displaySignDays >= item.day
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("连续 \(item.day) 天")
                                        .font(Theme.Typo.row)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(item.rewardLabel)
                                        .font(Theme.Typo.meta)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                if reached {
                                    TagBadge(text: "已达成", style: .accent)
                                } else {
                                    Text("还差 \(max(0, item.day - account.displaySignDays)) 天")
                                        .font(Theme.Typo.meta.monospacedDigit())
                                        .foregroundStyle(Theme.textTertiary)
                                }
                            }
                            .padding(.horizontal, Theme.Space.lg)
                            .padding(.vertical, Theme.Space.md)
                        }
                    }
                    .reveal(2)
                }

                SettingsSection(title: "快捷入口") {
                    NavigationLink(value: MineRoute.vipCenter) {
                        LibraryActionRow(symbol: AppIcon.sparkles.name, title: "金币兑换会员", value: "\(account.displayCoin) 金币")
                    }
                    .buttonStyle(.pressable(scale: 0.985))
                }
                .reveal(3)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.vertical, Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("积分日历")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-signin-calendar")
        .refreshable { await account.loadTasks() }
        .task { await account.loadTasks() }
    }

    private func summaryCard(calendar: AnimeSignInCalendar?, signed: Bool) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("已连续签到")
                    .font(Theme.Typo.meta)
                    .foregroundStyle(Theme.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(account.displaySignDays)")
                        .font(.display(36))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .rollingNumber()
                    Text("天")
                        .font(Theme.Typo.headline)
                        .foregroundStyle(Theme.textSecondary)
                }
                if let ds = account.signInDoubleStatus, ds.rewardAmount > 0 {
                    Text("双倍奖励：+\(ds.rewardAmount) 金币（\(ds.status.isEmpty ? "待领取" : ds.status)）")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(account.displayCoin)")
                    .font(.display(26))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                Text(signed ? "今日已领" : "明日/今日 +\(account.signCoin)")
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(Theme.Space.lg)
        .surfaceCard()
    }

    private func calendarCell(_ day: AnimeSignInDay, signedToday: Bool) -> some View {
        let done = day.signed || (day.isToday && signedToday)
        return VStack(spacing: 4) {
            ZStack {
                if done {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.primaryAction)
                } else if day.isToday {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 1.5)
                        .background(Theme.tileTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if day.isMilestone {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1)
                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.surfaceRaised)
                }
                VStack(spacing: 2) {
                    Text(day.isToday ? "今" : "\(day.day)")
                        .font(Theme.Typo.caption.weight(day.isToday || done ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(done ? Theme.onPrimary : (day.isToday ? Theme.accent : Theme.textSecondary))
                    if done {
                        Image(icon: .check)
                            .font(.scaled(10, weight: .bold))
                            .foregroundStyle(Theme.onPrimary)
                    } else if day.coins > 0 {
                        Text("+\(day.coins)")
                            .font(.scaled(10, weight: .medium).monospacedDigit())
                            .foregroundStyle(day.isMilestone ? Theme.accent : Theme.textTertiary)
                    }
                }
            }
            .frame(height: 48)
            if day.isMilestone {
                Text("里程碑")
                    .font(.scaled(9, weight: .medium))
                    .foregroundStyle(Theme.accent)
            } else if day.isMakeup {
                Text("补签")
                    .font(.scaled(9))
                    .foregroundStyle(Theme.textTertiary)
            } else if day.doubled {
                Text("双倍")
                    .font(.scaled(9))
                    .foregroundStyle(Theme.accent)
            } else {
                Text("第\(day.day)天")
                    .font(.scaled(9).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(day.day) 天\(day.coins > 0 ? "，奖励 \(day.coins) 金币" : "")，\(done ? "已签到" : (day.isToday ? "今天" : "未签到"))")
    }

    private func sign() {
        error = ""
        notice = ""
        signing = true
        Task {
            defer { signing = false }
            do {
                try await account.signToday()
                notice = "签到成功"
            } catch {
                self.error = error.userMessage
            }
        }
    }

    private func makeup(day: Int) {
        error = ""
        notice = ""
        makingUpDay = day
        Task {
            defer { makingUpDay = nil }
            do {
                let result = try await account.makeupSignIn(targetDay: day)
                notice = result.message.isEmpty ? "补签成功" : result.message
            } catch {
                self.error = error.userMessage
                Haptics.warning()
            }
        }
    }
}

// MARK: - 追番日历 / 新番更新时间表

struct AnimeScheduleRoute: Hashable {}

struct AnimeScheduleCalendarView: View {
    private struct DateOption: Identifiable, Hashable {
        let playDate: String
        let weekdayLabel: String
        let shortDate: String
        let isToday: Bool
        var id: String { playDate }
    }

    private let dateOptions: [DateOption] = Self.buildDateOptions()
    @State private var selectedDate: String
    @State private var selectedChannelId: String = ""
    @State private var response: AnimeCalendarResponse?
    @State private var loading = false
    @State private var error = ""

    init() {
        let today = Self.buildDateOptions().first(where: \.isToday)?.playDate ?? Self.dateString(for: Date())
        _selectedDate = State(initialValue: today)
    }

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 10
            let cardWidth = ((proxy.size.width - Theme.contentInset * 2 - spacing * 2) / 3).rounded(.down)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    dateStrip
                    channelStrip
                    content(cardWidth: cardWidth, spacing: spacing)
                }
                .padding(.vertical, Theme.Space.md)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(playDate: selectedDate) }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("追番日历")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-schedule-calendar")
        .task(id: selectedDate) { await load(playDate: selectedDate) }
    }

    private var dateStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.sm) {
                ForEach(dateOptions) { option in
                    let active = option.playDate == selectedDate
                    Button {
                        selectedDate = option.playDate
                    } label: {
                        VStack(spacing: 4) {
                            Text(option.isToday ? "今天" : option.weekdayLabel)
                                .font(Theme.Typo.caption.weight(active ? .semibold : .regular))
                            Text(option.shortDate)
                                .font(Theme.Typo.badge.monospacedDigit())
                        }
                        .foregroundStyle(active ? Theme.onPrimary : Theme.textPrimary)
                        .frame(width: 56, height: 52)
                        .background(active ? Theme.primaryAction : Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.pressable(scale: 0.95))
                    .accessibilityIdentifier("schedule.date.\(option.playDate)")
                }
            }
            .padding(.horizontal, Theme.contentInset)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var channelStrip: some View {
        let channels = response?.channels ?? []
        if !channels.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.sm) {
                    channelChip(title: "全部", id: "")
                    ForEach(channels) { channel in
                        channelChip(title: channel.count > 0 ? "\(channel.name) \(channel.count)" : channel.name, id: channel.channelId)
                    }
                }
                .padding(.horizontal, Theme.contentInset)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func channelChip(title: String, id: String) -> some View {
        let active = selectedChannelId == id
        return Button {
            selectedChannelId = id
        } label: {
            Text(title)
                .font(Theme.Typo.meta.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Theme.onPrimary : Theme.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(active ? Theme.primaryAction : Theme.tileTint, in: Capsule())
        }
        .buttonStyle(.pressable(scale: 0.95))
    }

    @ViewBuilder
    private func content(cardWidth: CGFloat, spacing: CGFloat) -> some View {
        let allItems = response?.days.flatMap(\.items) ?? []
        let filtered: [AnimeVideoItem] = {
            if selectedChannelId.isEmpty { return allItems }
            guard let targetId = Int(selectedChannelId) else { return allItems }
            return allItems.filter { $0.cid == targetId }
        }()

        if loading && allItems.isEmpty {
            HStack {
                Spacer()
                ProgressView().tint(Theme.textSecondary)
                Spacer()
            }
            .frame(minHeight: 240)
        } else if !error.isEmpty && allItems.isEmpty {
            EmptyStateView(icon: AppIcon.alert.name, title: "日历没加载出来", message: error, actionTitle: "重新加载") {
                Task { await load(playDate: selectedDate) }
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if filtered.isEmpty {
            EmptyStateView(icon: AppIcon.clock.name, title: "这一天没有更新记录", message: "切换其他日期看看吧。")
                .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            FixedGrid(items: filtered, columns: 3, spacing: spacing) { index, item in
                AnimeDetailLink(animeId: item.id) {
                    AnimePosterCard(item: item, width: cardWidth)
                }
                .reveal(index)
            }
            .padding(.horizontal, Theme.contentInset)
        }
    }

    private func load(playDate: String) async {
        loading = true
        error = ""
        defer { loading = false }
        do {
            let result = try await AnimeZhuqueClient.shared.fetchV1ScheduleCalendar(playDate: playDate, page: 1, pageSize: 50)
            guard playDate == selectedDate else { return }
            response = result
            if !selectedChannelId.isEmpty && !result.channels.contains(where: { $0.channelId == selectedChannelId }) {
                selectedChannelId = ""
            }
        } catch {
            guard playDate == selectedDate else { return }
            self.error = error.userMessage
        }
    }

    private static func buildDateOptions() -> [DateOption] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let now = Date()
        let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let shortFormatter = DateFormatter()
        shortFormatter.calendar = cal
        shortFormatter.timeZone = cal.timeZone
        shortFormatter.dateFormat = "M/d"

        return (-1...5).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: now) else { return nil }
            let weekday = cal.component(.weekday, from: date) - 1
            return DateOption(
                playDate: dateString(for: date),
                weekdayLabel: weekdayNames[max(0, min(6, weekday))],
                shortDate: shortFormatter.string(from: date),
                isToday: offset == 0
            )
        }
    }

    private static func dateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
