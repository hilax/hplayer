import SwiftUI
import UIKit

// MARK: - 输入框

/// 登录 / 注册里的一个输入框：上方小标签，下方输入区，焦点时 1pt 琥珀边。右边可以放一个附件（显示密码、获取验证码）。
struct AccountField<Accessory: View>: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var secure = false
    var keyboard: UIKeyboardType = .default
    var content: UITextContentType?
    var identifier = ""
    @ViewBuilder var accessory: () -> Accessory
    @FocusState private var focused: Bool
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text(label)
                .font(Theme.Typo.meta.weight(.medium))
                .foregroundStyle(focused ? Theme.accent : Theme.textSecondary)
            HStack(spacing: Theme.Space.sm) {
                Group {
                    if secure && !revealed {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .focused($focused)
                .keyboardType(keyboard)
                .textContentType(content)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(Theme.Typo.body)
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.accent)
                .accessibilityIdentifier(identifier)
                if secure {
                    Button { revealed.toggle() } label: {
                        Image(appIconNamed: revealed ? AppIcon.hidden.name : AppIcon.eye.name)
                            .font(.scaled(16, weight: Theme.iconWeight))
                            .foregroundStyle(Theme.textTertiary)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealed ? "隐藏密码" : "显示密码")
                }
                accessory()
            }
            .padding(.leading, Theme.Space.md + 2)
            .padding(.trailing, 4)
            .frame(minHeight: 48)
            .fieldChrome(focused: focused)
        }
        .animation(Motion.quick, value: focused)
    }
}

extension AccountField where Accessory == EmptyView {
    init(label: String, placeholder: String, text: Binding<String>, secure: Bool = false,
         keyboard: UIKeyboardType = .default, content: UITextContentType? = nil, identifier: String = "") {
        self.init(label: label, placeholder: placeholder, text: text, secure: secure, keyboard: keyboard,
                  content: content, identifier: identifier) { EmptyView() }
    }
}

/// 图片算术验证码（「6 × 9 = ?」）：左边图片（点一下换一张），右边填答案
struct CaptchaField: View {
    let captcha: AnimeCaptcha?
    let loading: Bool
    @Binding var answer: String
    let onRefresh: () -> Void
    var identifier = "account.captcha"

    var body: some View {
        AccountField(label: "验证码", placeholder: "图中算式的结果", text: $answer, keyboard: .numbersAndPunctuation,
                     identifier: identifier) {
            Button(action: onRefresh) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .fill(Color.white)
                    if let captcha {
                        Image(uiImage: captcha.image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(2)
                    } else if loading {
                        ProgressView().controlSize(.small).tint(Color.gray)
                    } else {
                        Image(appIconNamed: AppIcon.refresh.name)
                            .font(.scaled(14, weight: Theme.iconWeight))
                            .foregroundStyle(Color.gray)
                    }
                }
                .frame(width: 112, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.96))
            .accessibilityLabel("换一张验证码")
        }
    }
}

// MARK: - 登录 / 注册

/// 登录和注册：从底部弹出，顶部切换。登录只要账号密码；注册时获取邮件 / 短信验证码前要答一道图片算术题。
/// 账号默认用邮箱，下面一行文字可以换成手机号。
struct AnimeSignInSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case signIn, signUp
        var id: String { rawValue }
        var title: String { self == .signIn ? "登录" : "注册" }
    }

    @ObservedObject private var account = AnimeAccount.shared
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode
    @State private var kind: AnimeAccountKind = .email
    @State private var login = ""
    @State private var password = ""
    @State private var nickname = ""
    @State private var code = ""
    @State private var answer = ""
    @State private var captcha: AnimeCaptcha?
    @State private var captchaLoading = false
    @State private var working = false
    @State private var error = ""
    @State private var notice = ""
    @State private var codeCountdown = 0
    @State private var countdownTask: Task<Void, Never>?

    var modal = true

    init(startWith mode: Mode = .signIn, modal: Bool = true) {
        self.modal = modal
        _mode = State(initialValue: mode)
    }

    var body: some View {
        let base = ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                if modal {
                    HStack {
                        Text(mode.title)
                            .font(Theme.Typo.detailTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        SheetCloseButton()
                    }
                    .padding(.top, Theme.Space.lg)
                }

                Picker("登录或注册", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.top, modal ? 0 : Theme.Space.lg)
                .accessibilityIdentifier("account.mode")

                VStack(alignment: .leading, spacing: Theme.Space.md + 2) {
                    if mode == .signUp {
                        AccountField(label: "昵称", placeholder: "不能有数字和特殊符号", text: $nickname,
                                     content: .nickname, identifier: "account.nickname")
                    }
                    AccountField(label: kind.title, placeholder: kind == .email ? "name@example.com" : "11 位手机号",
                                 text: $login, keyboard: kind == .email ? .emailAddress : .phonePad,
                                 content: kind == .email ? .emailAddress : .telephoneNumber, identifier: "account.login")
                    if mode == .signUp {
                        CaptchaField(captcha: captcha, loading: captchaLoading, answer: $answer) { loadCaptcha() }
                        AccountField(label: kind == .email ? "邮件验证码" : "短信验证码", placeholder: "收到的验证码",
                                     text: $code, keyboard: .numberPad, content: .oneTimeCode, identifier: "account.code") {
                            Button(action: sendCode) {
                                Text(codeCountdown > 0 ? "\(codeCountdown) 秒" : "获取验证码")
                                    .font(Theme.Typo.meta.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(codeCountdown > 0 ? Theme.textMuted : Theme.textPrimary)
                                    .padding(.horizontal, Theme.Space.md)
                                    .frame(height: 36)
                                    .background(Theme.surface, in: Capsule())
                                    .overlay { Capsule().strokeBorder(Theme.rule, lineWidth: 1) }
                            }
                            .buttonStyle(.pressable(scale: 0.95))
                            .disabled(codeCountdown > 0 || working)
                            .accessibilityIdentifier("account.sendCode")
                        }
                    }
                    AccountField(label: "密码", placeholder: mode == .signUp ? "不少于 6 位" : "输入密码", text: $password,
                                 secure: true, content: mode == .signUp ? .newPassword : .password, identifier: "account.password")
                }

                if !error.isEmpty {
                    DesignNotice(symbol: AppIcon.alert.name, text: error, warning: true)
                        .transition(.opacity)
                }
                if !notice.isEmpty {
                    DesignNotice(symbol: AppIcon.success.name, text: notice)
                        .transition(.opacity)
                }

                Button(action: submit) {
                    HStack(spacing: Theme.Space.sm) {
                        if working { ProgressView().controlSize(.small).tint(Theme.onPrimary) }
                        Text(mode == .signIn ? "登录" : "注册")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryActionStyle())
                .disabled(!canSubmit || working)
                .accessibilityIdentifier("account.submit")

                HStack(spacing: 4) {
                    Spacer()
                    Text(kind == .email ? "没有邮箱？" : "想用邮箱？")
                        .foregroundStyle(Theme.textTertiary)
                    Button(kind == .email ? "改用手机号" : "改用邮箱") {
                        kind = kind == .email ? .phone : .email
                        login = ""
                    }
                    .font(Theme.Typo.meta.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityIdentifier("account.switchKind")
                    Spacer()
                }
                .font(Theme.Typo.meta)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xl)
            .animation(Motion.smooth, value: mode)
            .animation(Motion.smooth, value: error)
        }
        .scrollDismissesKeyboard(.interactively)
        .background((modal ? Theme.surface : Theme.pageBackground).ignoresSafeArea())
        .designScreen("account-sign-in")
        .task { if mode == .signUp && captcha == nil { loadCaptcha() } }
        .onChange(of: mode) { newMode in
            error = ""
            answer = ""
            if newMode == .signUp { loadCaptcha() }
        }
        .onDisappear { countdownTask?.cancel() }

        if modal {
            base
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .designSheet()
        } else {
            base
                .navigationTitle(mode.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
        }
    }

    private var trimmedLogin: String { login.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var loginValid: Bool {
        switch kind {
        case .email: return trimmedLogin.contains("@") && trimmedLogin.contains(".")
        case .phone: return trimmedLogin.range(of: #"^1[3-9]\d{9}$"#, options: .regularExpression) != nil
        }
    }

    private var canSubmit: Bool {
        guard loginValid, !password.isEmpty else { return false }
        if mode == .signUp {
            return password.count >= 6 && !nickname.trimmingCharacters(in: .whitespaces).isEmpty
                && !code.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    private func loadCaptcha() {
        captchaLoading = true
        captcha = nil
        Task {
            defer { captchaLoading = false }
            captcha = try? await account.captcha(scene: "register")
        }
    }

    private func sendCode() {
        error = ""
        guard loginValid else { error = kind == .email ? "先填一个正确的邮箱" : "先填一个正确的手机号"; return }
        guard let captcha, !answer.trimmingCharacters(in: .whitespaces).isEmpty else {
            error = "先填上图中算式的结果"
            return
        }
        working = true
        Task {
            defer { working = false }
            do {
                try await account.sendCode(kind: kind, account: trimmedLogin, captcha: captcha, answer: answer)
                notice = kind == .email ? "验证码已发到邮箱" : "验证码已发到手机"
                startCountdown()
            } catch {
                self.error = error.userMessage
            }
            // 验证码只能用一次，用过就换一张
            answer = ""
            loadCaptcha()
        }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        codeCountdown = 60
        countdownTask = Task {
            while codeCountdown > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                codeCountdown -= 1
            }
        }
    }

    private func submit() {
        error = ""
        notice = ""
        working = true
        Task {
            defer { working = false }
            do {
                switch mode {
                case .signIn:
                    try await account.signIn(kind: kind, account: trimmedLogin, password: password)
                    dismiss()
                    return
                case .signUp:
                    try await account.register(kind: kind, account: trimmedLogin, nickname: nickname,
                                               code: code, password: password)
                    notice = "注册成功，用刚才的账号登录"
                    code = ""
                    mode = .signIn
                }
            } catch {
                self.error = error.userMessage
                Haptics.warning()
                if mode == .signUp {
                    answer = ""
                    loadCaptcha()
                }
            }
        }
    }
}

extension View {
    /// 需要登录的操作（评论、点赞、发弹幕）没登录时弹出登录面板
    func animeSignInSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) { AnimeSignInSheet() }
    }
}

// MARK: - 任务中心（合并会员与兑换）

/// 任务中心：一体化会员与金币总览卡 + 分段切换（「任务签到」/「会员兑换」）。
struct AnimeTasksView: View {
    enum Section: String, CaseIterable, Identifiable {
        case tasks
        case redeem

        var id: String { rawValue }
        var title: String {
            switch self {
            case .tasks: return "任务签到"
            case .redeem: return "会员兑换"
            }
        }
    }

    @ObservedObject private var account = AnimeAccount.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabNamespace

    @State private var selectedSection: Section
    @State private var vipLoading = false
    @State private var signing = false
    @State private var claimingTaskID: String?
    @State private var claimingWelfareID: String?
    @State private var inviteInput = ""
    @State private var bindingInvite = false
    @State private var welfareNotice = ""
    @State private var welfareError = ""
    @State private var inviteNotice = ""
    @State private var inviteError = ""
    @State private var error = ""
    @State private var taskError = ""

    init(initialSection: Section = .tasks) {
        _selectedSection = State(initialValue: initialSection)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                heroCard.reveal(0)

                if account.v1NeedsRelogin {
                    DesignNotice(
                        symbol: AppIcon.alert.name,
                        text: "积分、签到与会员兑换已升级新版接口，请退出后重新登录账号",
                        warning: true
                    )
                }

                sectionSwitcher.reveal(1)

                Group {
                    if selectedSection == .tasks {
                        tasksContent
                    } else {
                        AnimeVipRedeemContent(
                            loading: vipLoading,
                            onReload: { await loadVipData() },
                            onEarnMore: { selectSection(.tasks) }
                        )
                    }
                }
                .id(selectedSection)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.vertical, Theme.Space.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("任务中心")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-tasks")
        .refreshable { await loadAll() }
        .task { await loadAll() }
    }

    private var otherTasks: [AnimeTask] { account.tasks.filter { !$0.isSign && $0.entryVisible } }

    private var hasPendingTaskBadge: Bool {
        if !account.signedToday { return true }
        if account.welfareActivities.contains(where: { !$0.claimed }) { return true }
        return otherTasks.contains(where: { !$0.finished && $0.canClaimDirectly })
    }

    private var cheapestAffordablePlan: AnimeVipPlan? {
        let balance = account.displayCoin
        let allPlans = (account.vipPlans?.groups ?? []).flatMap(\.plans)
        return allPlans
            .filter { $0.coinPrice > 0 && $0.coinPrice <= balance }
            .min(by: { $0.coinPrice < $1.coinPrice })
    }

    private var hasRedeemBadge: Bool {
        !account.displayIsVip && cheapestAffordablePlan != nil
    }

    private var entitlementTags: [String] {
        guard let info = account.vipInfo else { return [] }
        var tags: [String] = []
        if info.dailyDownloadLimit > 0 { tags.append("每日下载 \(info.dailyDownloadLimit)") }
        if info.maxDevices > 0 { tags.append("最多 \(info.maxDevices) 设备") }
        if info.maxConcurrent > 0 { tags.append("同时 \(info.maxConcurrent) 台") }
        return Array(tags.prefix(3))
    }

    private func selectSection(_ section: Section) {
        guard selectedSection != section else { return }
        Haptics.select()
        withAnimation(reduceMotion ? nil : Motion.snappy) {
            selectedSection = section
        }
    }

    private func loadAll() async {
        vipLoading = true
        let tasksJob = Task { await account.loadTasks() }
        let vipJob = Task { await account.loadVipCenter() }
        await withTaskCancellationHandler {
            await tasksJob.value
            await vipJob.value
        } onCancel: {
            tasksJob.cancel()
            vipJob.cancel()
        }
        vipLoading = false
    }

    private func loadVipData() async {
        vipLoading = true
        defer { vipLoading = false }
        await account.loadVipCenter()
    }

    // MARK: 顶部总览卡（资产 + 会员）

    private var heroCard: some View {
        let isVip = account.displayIsVip
        let expire = account.vipInfo?.formattedExpireDate ?? ""
        return VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(alignment: .top, spacing: Theme.Space.md) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: Theme.Space.sm) {
                        Text(isVip ? account.displayVipName : "普通用户")
                            .font(.display(22))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if isVip {
                            TagBadge(text: "生效中", style: .accent)
                        }
                    }
                    if isVip && !expire.isEmpty {
                        Text("有效期至 \(expire)")
                            .font(Theme.Typo.meta.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Text(account.signedToday ? "攒金币可随时兑换会员权益" : "今日未签到，完成签到即可领取金币")
                            .font(Theme.Typo.meta)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Theme.Space.sm)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(account.displayCoin)")
                        .font(.display(32))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .rollingNumber()
                    Text("可用金币")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            if !entitlementTags.isEmpty {
                HStack(spacing: Theme.Space.sm) {
                    ForEach(entitlementTags, id: \.self) { tag in
                        TagBadge(text: tag, style: .neutral)
                    }
                }
            }

            Rectangle()
                .fill(Theme.rule)
                .frame(height: Theme.Stroke.hairline)

            HStack(spacing: Theme.Space.sm) {
                if let wallet = account.wallet, wallet.totalEarned > 0 {
                    Text("累计获得 \(wallet.totalEarned)")
                        .font(Theme.Typo.meta.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                } else if !account.redeemTargetLabel.isEmpty {
                    Text(account.redeemTargetLabel)
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                } else {
                    Text(account.displaySignDays > 0 ? "已连续签到 \(account.displaySignDays) 天" : "签到领金币")
                        .font(Theme.Typo.meta.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: Theme.Space.sm)
                NavigationLink(value: MineRoute.coinRecords) {
                    HStack(spacing: 4) {
                        Image(icon: .coin)
                            .font(.scaled(13, weight: Theme.iconWeight))
                        Text("金币明细")
                            .font(Theme.Typo.meta.weight(.medium))
                        Image(icon: .forward)
                            .font(.scaled(10, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.96))
                .accessibilityIdentifier("tasks.coinRecords")
            }
        }
        .padding(Theme.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isVip {
                RadialGradient(
                    colors: [Theme.accent.opacity(0.11), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 220
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .surfaceCard()
    }

    // MARK: 分段切换（任务签到 / 会员兑换）

    private var sectionSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(Section.allCases) { section in
                let isSelected = selectedSection == section
                let showDot = section == .tasks ? (hasPendingTaskBadge && !isSelected) : (hasRedeemBadge && !isSelected)
                Button {
                    selectSection(section)
                } label: {
                    HStack(spacing: 6) {
                        Image(icon: section == .tasks ? .checkIn : .sparkles)
                            .font(.scaled(14, weight: Theme.iconWeight))
                        Text(section.title)
                            .font(Theme.Typo.meta.weight(isSelected ? .semibold : .medium))
                        if showDot {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .foregroundStyle(isSelected ? Theme.onPrimary : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Theme.primaryAction)
                                .matchedGeometryEffect(id: "tasks.section.pill", in: tabNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(section == .tasks ? "tasks.tab.tasks" : "tasks.tab.redeem")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.surfaceRaised, in: Capsule())
        .overlay { Capsule().strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline) }
    }

    // MARK: 「任务签到」分区

    private var tasksContent: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            signCard
            if !account.welfareActivities.isEmpty {
                welfareSection
            }
            if !otherTasks.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    if !taskError.isEmpty {
                        DesignNotice(symbol: AppIcon.alert.name, text: taskError, warning: true)
                    }
                    SettingsSection(title: "其他任务") {
                        ForEach(Array(otherTasks.enumerated()), id: \.element.id) { index, task in
                            if index > 0 { RowDivider(leading: Theme.Space.lg) }
                            taskRow(task)
                        }
                    }
                }
            }
            if let invite = account.inviteInfo, (!invite.myInviteCode.isEmpty || invite.hasInviteActivity) {
                inviteSection(invite)
            }
            redeemCalloutCard
        }
    }

    private var redeemCalloutCard: some View {
        Button { selectSection(.redeem) } label: {
            HStack(spacing: Theme.Space.md) {
                Image(icon: .sparkles)
                    .font(.scaled(18, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.tileTint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(cheapestAffordablePlan != nil ? "当前金币已可兑换会员" : "会员与卡密兑换")
                        .font(Theme.Typo.row.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(cheapestAffordablePlan.map { "可立即兑换「\($0.name)」· \($0.coinPrice) 金币" } ?? "查看 VIP 套餐或使用激活码兑换")
                        .font(Theme.Typo.meta.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Space.sm)
                Image(icon: .forward)
                    .font(.scaled(12, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.md)
            .frame(minHeight: 62)
            .surfaceCard()
        }
        .buttonStyle(.pressable(scale: 0.985))
        .accessibilityIdentifier("tasks.exchangeVip")
    }

    /// 连续签到天数映射到 7 天格子：优先用新版 signIn/calendar 真实数据，缺失时回退按 streak 推算
    private var signCard: some View {
        let streak = account.displaySignDays
        let signed = account.signedToday
        let calendarDays = account.signCalendar?.days ?? []
        let filled = signed ? ((max(streak, 1) - 1) % 7 + 1) : streak % 7
        let today = signed ? filled - 1 : filled
        return VStack(alignment: .leading, spacing: Theme.Space.lg) {
            HStack(alignment: .firstTextBaseline) {
                Text("每日签到")
                    .font(Theme.Typo.headline)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(streak > 0 ? "已连续 \(streak) 天" : "每天 +\(account.signCoin) 金币")
                    .font(Theme.Typo.meta.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                NavigationLink(value: MineRoute.signCalendar) {
                    Text("完整日历")
                        .font(Theme.Typo.meta.weight(.medium))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.pressable(scale: 0.95))
                .accessibilityIdentifier("tasks.calendar")
            }
            HStack(spacing: 0) {
                if !calendarDays.isEmpty {
                    ForEach(calendarDays.prefix(7)) { day in
                        dayCell(
                            dayNumber: day.day,
                            done: day.signed || (day.isToday && signed),
                            isToday: day.isToday,
                            coins: day.coins
                        )
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ForEach(0..<7, id: \.self) { index in
                        dayCell(dayNumber: index + 1, done: index < filled, isToday: index == today, coins: nil)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            if let remain = account.signCalendar?.nextMilestoneRemainDays, remain > 0 {
                Text("再连续签到 \(remain) 天可领取里程碑奖励")
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            if !error.isEmpty {
                DesignNotice(symbol: AppIcon.alert.name, text: error, warning: true)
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
            .accessibilityIdentifier("tasks.sign")
        }
        .padding(Theme.Space.lg)
        .surfaceCard()
    }

    private func dayCell(dayNumber: Int, done: Bool, isToday: Bool, coins: Int?) -> some View {
        VStack(spacing: 6) {
            ZStack {
                if done {
                    Circle().fill(Theme.primaryAction)
                    Image(icon: .check)
                        .font(.scaled(14, weight: .bold))
                        .foregroundStyle(Theme.onPrimary)
                } else if isToday {
                    Circle().strokeBorder(Theme.accent, lineWidth: 1.5)
                    Text("今")
                        .font(Theme.Typo.meta.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                } else {
                    Circle().fill(Theme.surfaceRaised)
                    Text("\(dayNumber)")
                        .font(Theme.Typo.meta.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(width: 36, height: 36)
            Text(coins.map { $0 > 0 ? "+\($0)" : "第 \(dayNumber) 天" } ?? "第 \(dayNumber) 天")
                .font(Theme.Typo.badge.monospacedDigit())
                .foregroundStyle(isToday ? Theme.accent : Theme.textTertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(dayNumber) 天\(coins.map { $0 > 0 ? "，奖励 \($0) 金币" : "" } ?? "")，\(done ? "已签到" : (isToday ? "今天" : "未到"))")
    }

    private func taskRow(_ task: AnimeTask) -> some View {
        let rewardText = task.rewardLabel
        let isClaiming = claimingTaskID == task.id
        return HStack(spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(Theme.Typo.row)
                    .foregroundStyle(Theme.textPrimary)
                HStack(spacing: 6) {
                    if let done = task.done, let total = task.total, total > 0 {
                        Text("\(min(done, total)) / \(total)")
                            .monospacedDigit()
                    } else if !task.memo.isEmpty {
                        Text(task.memo).lineLimit(1)
                    }
                    if !rewardText.isEmpty {
                        Text(rewardText).monospacedDigit()
                    }
                }
                .font(Theme.Typo.meta)
                .foregroundStyle(Theme.textTertiary)
                if let done = task.done, let total = task.total, total > 0, !task.finished {
                    ThinProgressBar(fraction: Double(done) / Double(total))
                        .frame(width: 120)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: Theme.Space.sm)
            if task.finished {
                Label("已完成", image: AppIcon.success.name)
                    .font(Theme.Typo.meta)
                    .foregroundStyle(Theme.textTertiary)
            } else if task.canClaimDirectly {
                Button { claim(task) } label: {
                    HStack(spacing: 4) {
                        if isClaiming { ProgressView().controlSize(.mini).tint(Theme.onPrimary) }
                        Text(isClaiming ? "领取中" : "领取")
                    }
                    .font(Theme.Typo.meta.weight(.semibold))
                    .foregroundStyle(Theme.onPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Theme.primaryAction, in: Capsule())
                }
                .buttonStyle(.pressable(scale: 0.95))
                .disabled(claimingTaskID != nil)
                .accessibilityIdentifier("tasks.claim.\(task.taskCode)")
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.vertical, Theme.Space.md)
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
    }

    private func sign() {
        error = ""
        signing = true
        Task {
            defer { signing = false }
            do { try await account.signToday() } catch { self.error = error.userMessage }
        }
    }

    private var welfareSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            if !welfareError.isEmpty {
                DesignNotice(symbol: AppIcon.alert.name, text: welfareError, warning: true)
            }
            if !welfareNotice.isEmpty {
                DesignNotice(symbol: AppIcon.success.name, text: welfareNotice)
            }
            SettingsSection(title: "福利活动") {
                ForEach(Array(account.welfareActivities.enumerated()), id: \.element.id) { index, activity in
                    if index > 0 { RowDivider(leading: Theme.Space.lg) }
                    let isClaiming = claimingWelfareID == activity.id
                    HStack(spacing: Theme.Space.md) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(activity.title)
                                .font(Theme.Typo.row)
                                .foregroundStyle(Theme.textPrimary)
                            let meta = [activity.subtitle, activity.rewardLabel].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(Theme.Typo.meta)
                                    .foregroundStyle(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: Theme.Space.sm)
                        if activity.claimed {
                            Label("已领取", image: AppIcon.success.name)
                                .font(Theme.Typo.meta)
                                .foregroundStyle(Theme.textTertiary)
                        } else {
                            Button { claimWelfare(activity) } label: {
                                HStack(spacing: 4) {
                                    if isClaiming { ProgressView().controlSize(.mini).tint(Theme.onPrimary) }
                                    Text(isClaiming ? "领取中" : "领取")
                                }
                                .font(Theme.Typo.meta.weight(.semibold))
                                .foregroundStyle(Theme.onPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(Theme.primaryAction, in: Capsule())
                            }
                            .buttonStyle(.pressable(scale: 0.95))
                            .disabled(claimingWelfareID != nil)
                        }
                    }
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.vertical, Theme.Space.md)
                    .frame(minHeight: 60)
                }
            }
        }
    }

    private func inviteSection(_ invite: AnimeInviteInfo) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            GroupLabel(title: invite.activityTitle.isEmpty ? "邀请好友" : invite.activityTitle)
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                if !invite.myInviteCode.isEmpty {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("我的邀请码")
                                .font(Theme.Typo.caption)
                                .foregroundStyle(Theme.textTertiary)
                            Text(invite.myInviteCode)
                                .font(Theme.Typo.headline.monospaced())
                                .foregroundStyle(Theme.textPrimary)
                        }
                        Spacer()
                        Button("复制") {
                            UIPasteboard.general.string = invite.myInviteCode
                            inviteNotice = "已复制邀请码"
                            Haptics.success()
                        }
                        .font(Theme.Typo.meta.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Theme.surfaceHigh, in: Capsule())
                    }
                }
                if !invite.hasBoundInviteCode {
                    AccountField(
                        label: "绑定好友邀请码",
                        placeholder: "输入邀请码",
                        text: $inviteInput,
                        identifier: "tasks.inviteCode"
                    ) {
                        Button(action: bindInvite) {
                            Text(bindingInvite ? "提交中" : "绑定")
                                .font(Theme.Typo.meta.weight(.semibold))
                                .foregroundStyle(Theme.onPrimary)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(Theme.primaryAction, in: Capsule())
                        }
                        .disabled(inviteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || bindingInvite)
                    }
                }
                if !inviteError.isEmpty {
                    DesignNotice(symbol: AppIcon.alert.name, text: inviteError, warning: true)
                }
                if !inviteNotice.isEmpty {
                    DesignNotice(symbol: AppIcon.success.name, text: inviteNotice)
                }
            }
            .padding(Theme.Space.lg)
            .surfaceCard()
        }
    }

    private func claim(_ task: AnimeTask) {
        taskError = ""
        claimingTaskID = task.id
        Task {
            defer { claimingTaskID = nil }
            do {
                _ = try await account.completeTask(task)
            } catch {
                self.taskError = error.userMessage
            }
        }
    }

    private func claimWelfare(_ activity: AnimeWelfareActivity) {
        welfareError = ""
        welfareNotice = ""
        claimingWelfareID = activity.id
        Task {
            defer { claimingWelfareID = nil }
            do {
                let result = try await account.claimWelfare(activityId: activity.id)
                welfareNotice = result.message.isEmpty ? "领取成功" : result.message
            } catch {
                welfareError = error.userMessage
            }
        }
    }

    private func bindInvite() {
        inviteError = ""
        inviteNotice = ""
        bindingInvite = true
        Task {
            defer { bindingInvite = false }
            do {
                let msg = try await account.bindInviteCode(inviteInput)
                inviteNotice = msg
                inviteInput = ""
            } catch {
                inviteError = error.userMessage
            }
        }
    }
}

// MARK: - 消息通知

/// 消息通知：回复 / 系统 / 影片反馈 / 求片反馈，分页加载。点带影片的消息进动漫详情，回复消息可直接回复。
struct AnimeMessagesView: View {
    @ObservedObject private var account = AnimeAccount.shared
    @State private var kind: AnimeMessageKind = .reply
    @State private var items: [AnimeMessage] = []
    @State private var page = 0
    @State private var exhausted = false
    @State private var loading = false
    @State private var error = ""
    @State private var replyTarget: SocialComposerTarget?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.lg) {
                Picker("消息类型", selection: $kind) {
                    ForEach(AnimeMessageKind.allCases) { kind in
                        let count = account.unread[kind] ?? 0
                        Text(count > 0 ? "\(kind.title) \(count)" : kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("messages.kind")

                content
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.vertical, Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("消息通知")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-messages")
        .overlay {
            if let replyTarget {
                SocialComposer(target: replyTarget) { self.replyTarget = nil }
            }
        }
        .refreshable { await reload() }
        .task(id: kind) { await reload() }
    }

    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            Group {
                if loading {
                    ProgressView().tint(Theme.textSecondary)
                } else if !error.isEmpty {
                    EmptyStateView(icon: AppIcon.alert.name, title: "消息没有加载出来", message: error,
                                   actionTitle: "重新加载") { Task { await reload() } }
                } else {
                    EmptyStateView(icon: AppIcon.bell.name, title: "暂时没有消息", message: "有人回复你的评论时会出现在这里。")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, message in
                    if index > 0 { RowDivider(leading: Theme.Space.lg + 40 + Theme.Space.md) }
                    row(message)
                        .onAppear { if index == items.count - 1 { Task { await loadMore() } } }
                }
            }
            .padding(.vertical, Theme.Space.xs)
            .surfaceCard()
        }
    }

    @ViewBuilder
    private func row(_ message: AnimeMessage) -> some View {
        if kind == .reply, let vid = message.videoID, vid > 0, message.numericID > 0 {
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink(value: AnimeDetailRoute(animeId: vid)) {
                    messageBody(message, showsFooter: false)
                }
                .buttonStyle(.pressable(scale: 0.985))

                HStack(spacing: Theme.Space.sm) {
                    let meta = [message.videoName, message.time].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !meta.isEmpty {
                        Text(meta)
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: 0)
                    Button {
                        let targetComment = AnimeComment(
                            localID: message.numericID,
                            userName: message.sender.isEmpty ? "用户" : message.sender,
                            content: message.content,
                            replyTo: ""
                        )
                        replyTarget = .comment(vid: vid, replyTo: targetComment, rootID: nil)
                    } label: {
                        HStack(spacing: 4) {
                            Image(icon: .comment).iconStyle(size: 12, color: Theme.textSecondary)
                            Text("回复")
                        }
                        .font(.scaled(12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Theme.tileTint, in: Capsule())
                    }
                    .buttonStyle(.pressable(scale: 0.95))
                    .accessibilityIdentifier("messages.reply.\(message.id)")
                }
                .padding(.leading, Theme.Space.lg + 40 + Theme.Space.md)
                .padding(.trailing, Theme.Space.lg)
                .padding(.bottom, Theme.Space.md)
            }
        } else if let vid = message.videoID, vid > 0 {
            NavigationLink(value: AnimeDetailRoute(animeId: vid)) { messageBody(message, showsFooter: true) }
                .buttonStyle(.pressable(scale: 0.985))
        } else {
            messageBody(message, showsFooter: true)
        }
    }

    private func messageBody(_ message: AnimeMessage, showsFooter: Bool) -> some View {
        let quoteLine = message.quoteAuthor.isEmpty ? message.quote : "@\(message.quoteAuthor)：\(message.quote)"
        return HStack(alignment: .top, spacing: Theme.Space.md) {
            Text(String((message.sender.isEmpty ? (kind == .sys ? "系" : "?") : message.sender).prefix(1)))
                .font(Theme.Typo.row.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 40, height: 40)
                .background(Theme.surfaceHigh, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                if !message.sender.isEmpty || !message.title.isEmpty {
                    HStack(spacing: 4) {
                        if !message.sender.isEmpty {
                            Text(message.sender).font(Theme.Typo.row.weight(.semibold))
                        }
                        if !message.title.isEmpty {
                            Text(message.title).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .font(Theme.Typo.row)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                }
                if !message.content.isEmpty {
                    Text(message.content)
                        .font(Theme.Typo.row)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !quoteLine.isEmpty {
                    Text(quoteLine)
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, Theme.Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.tileTint, in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
                }
                if showsFooter {
                    Text([message.videoName, message.time].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if message.unread {
                Circle().fill(Theme.accent).frame(width: 8, height: 8).padding(.top, 6)
                    .accessibilityLabel("未读")
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.top, Theme.Space.md + 2)
        .padding(.bottom, showsFooter ? Theme.Space.md + 2 : Theme.Space.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func reload() async {
        page = 0
        exhausted = false
        error = ""
        items = []
        await loadMore()
        account.markRead(kind)
    }

    private func loadMore() async {
        guard !loading, !exhausted, !InterfacePreview.active else { return }
        loading = true
        defer { loading = false }
        let requested = kind
        do {
            let next = try await account.messages(requested, page: page + 1)
            guard requested == kind else { return }
            let known = Set(items.map(\.id))
            items += next.filter { !known.contains($0.id) }
            page += 1
            exhausted = next.count < 20
        } catch {
            guard requested == kind else { return }
            self.error = error.userMessage
            exhausted = true
        }
    }
}

// MARK: - 接口诊断（「关于」里长按版本号进入）

/// 登录后把账号相关接口的解密原文列出来，方便对字段。不改任何数据：只有 GET。
struct AnimeDiagnosticsView: View {
    private struct Probe: Identifiable {
        let path: String
        var id: String { path }
    }

    private let probes = [
        "v1:/api/v1/app/client/util/serverTime",
        "v1:/api/v1/app/client/auth/userInfo",
        "v1:/api/v1/app/client/vipCenter/task/list",
        "v1:/api/v1/app/client/vipCenter/wallet/info",
        "v1:/api/v1/app/client/vipCenter/signIn/calendar",
        "v1:/api/v1/app/client/vipCenter/signIn/rewardPreview",
        "v1:/api/v1/app/client/vipCenter/signIn/doubleStatus",
        "v1:/api/v1/app/client/vipCenter/info",
        "v1:/api/v1/app/client/vipCenter/plans",
        #"v1:/api/v1/app/client/vipCenter/coin/records|{"pageIndex":1,"pageSize":10}"#,
        "v1:/api/v1/app/client/welfare/hub",
        "v1:/api/v1/app/client/welfare/inviteInfo",
        "v1:/api/v1/app/client/home/hot",
        "v1:/api/v1/app/client/video/searchConfig",
        #"v1:/api/v1/app/client/schedule/calendar|{"playDate":"2026-12-23","pageIndex":1,"pageSize":10}"#,
        #"v1:/api/v1/app/client/video/detail|{"videoId":"318186697634738205"}"#,
        #"v1:/api/v1/app/client/resolve/episodes|{"videoId":"318186697634738205","code":"cn"}"#,
        #"v1:/api/v1/app/client/resolve/qualities|{"videoId":"318186697634738205","code":"cn","episodeNum":1,"caps":["v2ts"],"prefetch":false}"#,
        "/app/users/info",
        "/app/messagebox",
        "/app/messagebox/reply?limit=5&page=1",
        "/app/messagebox/sys?limit=5&page=1",
        "/app/vod_comment/getsublist?theme_cid=264121&limit=5",
        "/app/vod_comment/captcha",
        "/app/config",
    ].map(Probe.init)
    @State private var results: [String: String] = [:]
    @State private var running = false

    var body: some View {
        List {
            Section {
                Button(running ? "正在请求…" : "全部请求一遍") { runAll() }
                    .disabled(running)
                Button("复制全部结果") {
                    UIPasteboard.general.string = probes.map { "## \($0.path)\n\(results[$0.path] ?? "")" }.joined(separator: "\n\n")
                    Haptics.success()
                }
                .disabled(results.isEmpty)
            } footer: {
                let legacyStatus = AnimeSigner.shared.hasUserToken ? "已登录" : "未登录"
                let v1Status = AnimeZhuqueClient.shared.hasUserToken ? "已登录" : "未登录"
                Text("旧版令牌：\(legacyStatus) · 新版 v1 令牌：\(v1Status)")
            }
            ForEach(probes) { probe in
                Section(probe.path) {
                    Text(results[probe.path] ?? "还没请求")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(40)
                }
            }
        }
        .navigationTitle("接口诊断")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("anime-diagnostics")
    }

    private func runAll() {
        running = true
        Task {
            defer { running = false }
            for probe in probes {
                do {
                    if probe.path.hasPrefix("v1:") {
                        let spec = String(probe.path.dropFirst(3))
                        let parts = spec.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                        let v1Path = String(parts[0])
                        var params: [String: Any] = [:]
                        if parts.count == 2,
                           let bodyData = String(parts[1]).data(using: .utf8),
                           let parsed = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                            params = parsed
                        }
                        let raw = try await AnimeZhuqueClient.shared.probeRaw(path: v1Path, params: params, attachAuth: true)
                        results[probe.path] = Self.pretty(raw)
                    } else {
                        let envelope = try await AnimeClient.shared.call(probe.path)
                        results[probe.path] = Self.pretty(envelope.raw)
                    }
                } catch {
                    results[probe.path] = "请求失败：\(error.userMessage)"
                }
            }
        }
    }

    private static func pretty(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .withoutEscapingSlashes]),
              let text = String(data: pretty, encoding: .utf8) else { return raw }
        // 验证码图片的 base64 太长，截掉
        return text.replacingOccurrences(of: #"data:image/[^"]{60,}"#, with: "data:image/…", options: .regularExpression)
    }
}
