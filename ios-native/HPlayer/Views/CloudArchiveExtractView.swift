import SwiftUI

/// 115 网盘压缩包在线云解压页：
/// 自动触发云端解析压缩包结构，支持加密压缩包输入密码、在线预览包内多层目录、
/// 勾选指定文件或一键全部解压到当前目录 / 同名文件夹 / 任意网盘目录，并实时展示云端解压进度。
struct CloudArchiveExtractView: View {
    let file: P115File
    let client: Direct115Client?
    let currentFolderID: String
    let currentFolderName: String
    /// 解压完成（或删除原压缩包）后立刻回调，供目录页静默刷新。
    let onDidExtract: () -> Void
    /// 可选：解压到新文件夹 / 目标文件夹后，点击「打开解压文件夹」时的跳转回调。
    var onOpenFolder: ((Crumb) -> Void)? = nil

    private enum Phase: Equatable {
        case preparing(statusText: String, percent: Int?)
        case needsPassword(String)
        case loadingEntries
        case ready
        case extracting(percent: Int, targetName: String)
        case completed(targetName: String, targetCrumb: Crumb?)
        case failed(String)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .preparing(statusText: "正在检查云解压状态…", percent: nil)
    @State private var password = ""
    @State private var revealPassword = false
    @State private var submittingPassword = false

    @State private var archivePathComponents: [String] = []
    @State private var entries: [Direct115ArchiveEntry] = []
    @State private var selectedIDs: Set<String> = []
    @State private var loadingSubfolder = false
    @State private var entryError: String?

    @State private var destinationID: String
    @State private var destinationName: String
    @State private var createSubfolder = true
    @State private var didAutoTuneSubfolder = false
    @State private var showFolderPicker = false
    @State private var confirmDeleteOriginal = false
    @State private var deletingOriginal = false
    @State private var originalDeleted = false
    @State private var workTask: Task<Void, Never>?

    init(
        file: P115File,
        client: Direct115Client?,
        currentFolderID: String,
        currentFolderName: String,
        onDidExtract: @escaping () -> Void = {},
        onOpenFolder: ((Crumb) -> Void)? = nil
    ) {
        self.file = file
        self.client = client
        self.currentFolderID = currentFolderID
        self.currentFolderName = currentFolderName.isEmpty ? "115 网盘" : currentFolderName
        self.onDidExtract = onDidExtract
        self.onOpenFolder = onOpenFolder
        _destinationID = State(initialValue: currentFolderID)
        _destinationName = State(initialValue: currentFolderName.isEmpty ? "115 网盘" : currentFolderName)
    }

    private var currentArchivePath: String {
        archivePathComponents.joined(separator: "/")
    }

    private var allEntriesSelected: Bool {
        !entries.isEmpty && selectedIDs.count == entries.count
    }

    private var previewTargetText: String {
        if createSubfolder && archivePathComponents.isEmpty {
            return "\(destinationName) / \(file.archiveBaseName)"
        }
        return destinationName
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    archiveHeaderCard

                    if Int64(file.size) > Direct115Client.maxCloudExtractBytes {
                        DesignNotice(
                            symbol: AppIcon.alert.name,
                            text: "该文件超过 20 GB，超出 115 云解压单文件体积限制。",
                            warning: true
                        )
                    } else {
                        if file.isLikelySplitArchive {
                            DesignNotice(
                                symbol: AppIcon.info.name,
                                text: "检测到分卷命名格式。115 云解压通常仅支持单卷压缩包，如解析失败请尝试下载后本地解压。",
                                warning: true
                            )
                        }
                        phaseBody
                    }
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)

            if phase == .ready && !entries.isEmpty {
                extractFooterBar
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("在线解压")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $showFolderPicker) {
            SaveFolderPickerSheet(client: client) { id, path in
                destinationID = id
                destinationName = path.isEmpty ? "115 网盘" : path
            }
        }
        .alert("将原压缩包移入回收站？", isPresented: $confirmDeleteOriginal) {
            Button("移入回收站", role: .destructive) {
                deleteOriginalArchive()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("「\(file.name)」会移入 115 回收站，解压出的文件不受影响。")
        }
        .designScreen("cloud-archive-extract")
        .onAppear {
            if case .preparing = phase, workTask == nil, Int64(file.size) <= Direct115Client.maxCloudExtractBytes {
                startPreparation(secret: "")
            }
        }
        .onDisappear {
            workTask?.cancel()
        }
    }

    // MARK: - 顶部压缩包信息卡

    private var archiveHeaderCard: some View {
        HStack(spacing: 12) {
            Image(appIconNamed: AppIcon.archive.name)
                .font(.scaled(22, weight: Theme.iconWeight))
                .foregroundStyle(Theme.accent)
                .frame(width: 48, height: 48)
                .background(Theme.accentWash, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(file.name)
                    .font(Theme.Typo.row.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    if !file.archiveFormatBadge.isEmpty {
                        TagBadge(text: file.archiveFormatBadge, style: .accent)
                    }
                    if file.size > 0 {
                        Text(DownloadFormat.bytes(Int64(file.size)))
                            .font(Theme.Typo.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .surfaceCard()
    }

    // MARK: - 各阶段主内容

    @ViewBuilder
    private var phaseBody: some View {
        switch phase {
        case let .preparing(statusText, percent):
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.accent)
                    Text(statusText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    if let percent, percent > 0 {
                        Text("\(percent)%")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                }
                if let percent, percent > 0 {
                    ThinProgressBar(fraction: Double(percent) / 100.0)
                }
                Text("115 云端正在解析压缩包目录，大体积压缩包可能需要等待数秒至数十秒。")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(16)
            .surfaceCard()

        case .needsPassword(let hint):
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(appIconNamed: AppIcon.lock.name)
                        .font(.scaled(16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("请输入解压密码")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                }

                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Group {
                        if revealPassword {
                            TextField("输入压缩包密码", text: $password)
                        } else {
                            SecureField("输入压缩包密码", text: $password)
                        }
                    }
                    .font(Theme.Typo.row)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { submitPassword() }
                    .accessibilityIdentifier("cloud.extract.passwordField")

                    Button {
                        revealPassword.toggle()
                    } label: {
                        Image(appIconNamed: revealPassword ? AppIcon.hidden.name : AppIcon.eye.name)
                            .font(.scaled(15))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealPassword ? "隐藏密码" : "显示密码")
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1)
                }

                Button {
                    submitPassword()
                } label: {
                    HStack(spacing: 8) {
                        if submittingPassword {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(appIconNamed: AppIcon.unlock.name)
                        }
                        Text(submittingPassword ? "正在验证密码…" : "解锁并查看内容")
                    }
                }
                .buttonStyle(PrimaryActionStyle())
                .disabled(password.isEmpty || submittingPassword)
                .accessibilityIdentifier("cloud.extract.submitPassword")
            }
            .padding(16)
            .surfaceCard()

        case .loadingEntries:
            VStack(spacing: 12) {
                ProgressView().tint(Theme.accent)
                Text("正在读取压缩包内的文件列表…")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .surfaceCard()

        case .ready:
            destinationCard
            archiveBrowserSection

        case let .extracting(percent, targetName):
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.accent)
                    Text("正在云端解压到「\(targetName)」")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(percent)%")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
                ThinProgressBar(fraction: max(0.03, Double(percent) / 100.0))
                Text("由 115 服务器直接云端解压到网盘，不消耗手机流量与存储空间。")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(16)
            .surfaceCard()

        case let .completed(targetName, targetCrumb):
            VStack(spacing: 14) {
                Image(appIconNamed: AppIcon.success.name)
                    .font(.scaled(34, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 64, height: 64)
                    .background(Theme.accentWash, in: Circle())

                Text("解压完成")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)

                Text("已保存到「\(targetName)」")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)

                Button {
                    dismiss()
                    if let targetCrumb, let onOpenFolder {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            onOpenFolder(targetCrumb)
                        }
                    }
                } label: {
                    Label(
                        (targetCrumb != nil && onOpenFolder != nil) ? "打开解压文件夹" : "返回目录",
                        image: AppIcon.folder.name
                    )
                }
                .buttonStyle(PrimaryActionStyle())
                .padding(.top, 4)
                .accessibilityIdentifier("cloud.extract.openTarget")

                if client != nil && !originalDeleted {
                    Button {
                        confirmDeleteOriginal = true
                    } label: {
                        HStack(spacing: 8) {
                            if deletingOriginal {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(appIconNamed: AppIcon.trash.name)
                            }
                            Text(deletingOriginal ? "正在移入回收站…" : "将原压缩包移入回收站")
                        }
                    }
                    .buttonStyle(SecondaryActionStyle())
                    .disabled(deletingOriginal)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .surfaceCard()

        case .failed(let message):
            VStack(spacing: 14) {
                EmptyStateMark(.alert, size: 88)
                Text("在线解压未完成")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("重试") {
                        startPreparation(secret: password)
                    }
                    .buttonStyle(PrimaryActionStyle())

                    Button("输入密码") {
                        phase = .needsPassword("若压缩包已加密，请输入解压密码后重试。")
                    }
                    .buttonStyle(SecondaryActionStyle())
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .surfaceCard()
        }
    }

    // MARK: - 解压目标设置卡

    private var destinationCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(appIconNamed: AppIcon.folder.name)
                    .font(.scaled(16, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("解压到")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                    Text(previewTargetText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button("更改") {
                    Haptics.select()
                    showFolderPicker = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background(Theme.accentWash, in: Capsule())
                .accessibilityIdentifier("cloud.extract.pickFolder")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if archivePathComponents.isEmpty {
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, 42)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("创建同名文件夹")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("自动新建「\(file.archiveBaseName)」整理包内文件")
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Toggle("创建同名文件夹", isOn: $createSubfolder)
                        .labelsHidden()
                        .tint(Theme.accentFill)
                        .accessibilityIdentifier("cloud.extract.createSubfolder")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .surfaceCard()
    }

    // MARK: - 包内目录浏览与勾选

    private var archiveBrowserSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !archivePathComponents.isEmpty {
                archiveBreadcrumb
            }

            HStack {
                Text(entries.isEmpty ? "当前目录为空" : "包内文件 · 共 \(entries.count) 项")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 8)
                if !entries.isEmpty {
                    Button(allEntriesSelected ? "取消全选" : "全选") {
                        Haptics.select()
                        selectedIDs = allEntriesSelected ? [] : Set(entries.map(\.id))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 30)
                }
            }

            if loadingSubfolder {
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.accent)
                    Text("正在读取子目录…")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .surfaceCard()
            } else if let entryError {
                VStack(spacing: 10) {
                    Text(entryError)
                        .font(.footnote)
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                    Button("重新加载") {
                        loadArchiveEntries(path: currentArchivePath)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(16)
                .surfaceCard()
            } else if entries.isEmpty {
                MagnetEmptyState(icon: .folder, title: "此目录没有可解压的文件")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        archiveEntryRow(entry)
                        if index < entries.count - 1 {
                            Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, 52)
                        }
                    }
                }
                .surfaceCard()
            }
        }
    }

    private var archiveBreadcrumb: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button {
                    navigateArchiveBreadcrumb(to: -1)
                } label: {
                    Text("压缩包")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Theme.surfaceRaised, in: Capsule())
                }
                .buttonStyle(.plain)

                ForEach(Array(archivePathComponents.enumerated()), id: \.offset) { idx, part in
                    Image(appIconNamed: AppIcon.forward.name)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                    if idx == archivePathComponents.count - 1 {
                        Text(part)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Theme.tileTint, in: Capsule())
                    } else {
                        Button {
                            navigateArchiveBreadcrumb(to: idx)
                        } label: {
                            Text(part)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(Theme.surfaceRaised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func archiveEntryRow(_ entry: Direct115ArchiveEntry) -> some View {
        let checked = selectedIDs.contains(entry.id)
        return HStack(spacing: 10) {
            Button {
                Haptics.select()
                if checked {
                    selectedIDs.remove(entry.id)
                } else {
                    selectedIDs.insert(entry.id)
                }
            } label: {
                Image(appIconNamed: checked ? AppIcon.selected.name : AppIcon.unselected.name)
                    .font(.scaled(18))
                    .foregroundStyle(checked ? Theme.accent : Theme.textTertiary)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                if entry.isDir {
                    Haptics.select()
                    archivePathComponents.append(entry.name)
                    loadArchiveEntries(path: currentArchivePath)
                } else {
                    Haptics.select()
                    if checked { selectedIDs.remove(entry.id) } else { selectedIDs.insert(entry.id) }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(appIconNamed: icon(for: entry).name)
                        .font(.scaled(18, weight: Theme.iconWeight))
                        .foregroundStyle(entry.isDir ? Theme.accent : Theme.textSecondary)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if !entry.isDir && entry.size > 0 {
                            Text(DownloadFormat.bytes(entry.size))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }

                    Spacer(minLength: 6)

                    if entry.isDir {
                        Image(appIconNamed: AppIcon.forward.name)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
    }

    private var extractFooterBar: some View {
        let count = selectedIDs.count
        let title = count > 0 ? "解压所选 \(count) 项到网盘" : (archivePathComponents.isEmpty ? "一键解压全部到网盘" : "解压当前目录全部内容")
        return VStack(spacing: 6) {
            Button {
                startExtraction()
            } label: {
                Label(title, image: AppIcon.archive.name)
            }
            .buttonStyle(PrimaryActionStyle())
            .accessibilityIdentifier("cloud.extract.start")
            Text("不勾选时默认解压当前目录中的全部文件与子文件夹")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, Theme.contentInset)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Theme.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 0.5)
        }
    }

    // MARK: - 115 云解压流程控制

    private func startPreparation(secret: String) {
        guard let client else {
            phase = .failed("请先登录 115 网盘")
            return
        }
        workTask?.cancel()
        submittingPassword = !secret.isEmpty
        if secret.isEmpty {
            phase = .preparing(statusText: "正在检查云端解析状态…", percent: nil)
        }

        workTask = Task { @MainActor in
            defer { submittingPassword = false }
            do {
                var state: Direct115ExtractPushState
                if secret.isEmpty {
                    let existing = try await client.extractPushProgress(pickCode: file.pickCode)
                    if existing.status == .notStarted {
                        phase = .preparing(statusText: "正在提交 115 云端解析…", percent: nil)
                        state = try await client.pushExtract(pickCode: file.pickCode, secret: "")
                    } else {
                        state = existing
                    }
                } else {
                    phase = .preparing(statusText: "正在验证密码并解析压缩包…", percent: nil)
                    state = try await client.pushExtract(pickCode: file.pickCode, secret: secret)
                }

                // 轮询云端预处理进度，直到 unzip_status == 4 或返回明确结果
                var polls = 0
                while !Task.isCancelled {
                    switch state.status {
                    case .ready:
                        await fetchEntriesOnMain(client: client, path: currentArchivePath, initialLoad: true)
                        return
                    case .passwordRequired(let hint):
                        Haptics.warning()
                        phase = .needsPassword(hint)
                        return
                    case .failed(let reason):
                        Haptics.warning()
                        phase = .failed(reason)
                        return
                    case .notStarted:
                        if polls == 0 {
                            state = try await client.pushExtract(pickCode: file.pickCode, secret: secret)
                        } else {
                            phase = .preparing(statusText: "正在排队等待 115 云端解析…", percent: nil)
                        }
                    case .preparing(let percent):
                        let label = percent > 0 ? "115 云端正在解析压缩包（\(percent)%）…" : "115 云端正在解析压缩包…"
                        phase = .preparing(statusText: label, percent: percent > 0 ? percent : nil)
                    }
                    polls += 1
                    if polls > 300 {
                        phase = .failed("115 云端解析耗时较长，请稍后重新点击此压缩包查看结果。")
                        return
                    }
                    try await Task.sleep(nanoseconds: 1_200_000_000)
                    state = try await client.extractPushProgress(pickCode: file.pickCode)
                }
            } catch is CancellationError {
                return
            } catch Direct115ExtractError.passwordRequired(let hint) {
                Haptics.warning()
                phase = .needsPassword(hint)
            } catch {
                Haptics.warning()
                phase = .failed(error.userMessage)
            }
        }
    }

    private func submitPassword() {
        guard !password.isEmpty, !submittingPassword else { return }
        Haptics.tap()
        startPreparation(secret: password)
    }

    private func loadArchiveEntries(path: String) {
        guard let client else { return }
        workTask?.cancel()
        loadingSubfolder = true
        entryError = nil
        selectedIDs.removeAll()
        workTask = Task { @MainActor in
            await fetchEntriesOnMain(client: client, path: path, initialLoad: false)
        }
    }

    @MainActor
    private func fetchEntriesOnMain(client: Direct115Client, path: String, initialLoad: Bool) async {
        if initialLoad {
            phase = .loadingEntries
        } else {
            loadingSubfolder = true
            entryError = nil
        }
        do {
            let list = try await client.extractListAll(pickCode: file.pickCode, path: path)
            guard !Task.isCancelled else { return }
            entries = list
            selectedIDs.removeAll()
            if initialLoad && !didAutoTuneSubfolder {
                didAutoTuneSubfolder = true
                // 压缩包根目录若本身就只有一个文件夹，默认不再额外套一层同名目录
                createSubfolder = !(list.count == 1 && list[0].isDir)
            }
            loadingSubfolder = false
            phase = .ready
        } catch is CancellationError {
            return
        } catch Direct115ExtractError.passwordRequired(let hint) {
            loadingSubfolder = false
            phase = .needsPassword(hint)
        } catch {
            loadingSubfolder = false
            if initialLoad {
                phase = .failed(error.userMessage)
            } else {
                entryError = error.userMessage
            }
        }
    }

    private func navigateArchiveBreadcrumb(to index: Int) {
        Haptics.select()
        if index < 0 {
            archivePathComponents = []
        } else if index < archivePathComponents.count - 1 {
            archivePathComponents = Array(archivePathComponents.prefix(through: index))
        }
        loadArchiveEntries(path: currentArchivePath)
    }

    private func startExtraction() {
        guard let client else {
            phase = .failed("请先登录 115 网盘")
            return
        }
        Haptics.tap()
        workTask?.cancel()

        let chosenEntries = selectedIDs.isEmpty ? entries : entries.filter { selectedIDs.contains($0.id) }
        let selectedFiles = chosenEntries.filter { !$0.isDir }.map(\.name)
        let selectedDirs = chosenEntries.filter { $0.isDir }.map(\.name)
        let archiveDir = currentArchivePath
        let shouldCreateSubfolder = createSubfolder && archiveDir.isEmpty
        let baseDestinationID = destinationID
        let baseDestinationName = destinationName
        let subfolderBaseName = file.archiveBaseName

        phase = .extracting(percent: 0, targetName: previewTargetText)

        workTask = Task { @MainActor in
            do {
                var targetID = baseDestinationID
                var targetLabel = baseDestinationName
                var targetCrumb: Crumb? = baseDestinationID == currentFolderID ? nil : Crumb(cid: baseDestinationID, name: baseDestinationName)

                if shouldCreateSubfolder {
                    let created = try await createUniqueSubfolder(
                        named: subfolderBaseName,
                        in: baseDestinationID,
                        client: client
                    )
                    targetID = created.id
                    targetLabel = "\(baseDestinationName) / \(created.name)"
                    targetCrumb = Crumb(cid: created.id, name: created.name)
                    phase = .extracting(percent: 0, targetName: targetLabel)
                }

                let extractID = try await client.startExtractToFolder(
                    pickCode: file.pickCode,
                    inArchivePath: archiveDir,
                    files: selectedFiles,
                    dirs: selectedDirs,
                    toParentID: targetID
                )

                var polls = 0
                while !Task.isCancelled {
                    let progress = try await client.extractTaskProgress(extractID: extractID)
                    phase = .extracting(percent: progress.percent, targetName: targetLabel)
                    if progress.isDone {
                        Haptics.success()
                        phase = .completed(targetName: targetLabel, targetCrumb: targetCrumb)
                        onDidExtract()
                        HUD.show("解压完成", .success)
                        return
                    }
                    polls += 1
                    if polls > 600 {
                        phase = .failed("云端解压仍在后台进行，请稍后刷新目标文件夹查看结果。")
                        return
                    }
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
            } catch is CancellationError {
                return
            } catch {
                Haptics.warning()
                phase = .failed(error.userMessage)
            }
        }
    }

    private func createUniqueSubfolder(named base: String, in parentID: String, client: Direct115Client) async throws -> P115File {
        for attempt in 0..<6 {
            let candidate = attempt == 0 ? base : "\(base) (\(attempt))"
            do {
                return try await client.createFolder(named: candidate, in: parentID)
            } catch Direct115FileError.nameExists {
                continue
            }
        }
        return try await client.createFolder(named: "\(base)_\(Int(Date().timeIntervalSince1970))", in: parentID)
    }

    private func deleteOriginalArchive() {
        guard let client, !deletingOriginal else { return }
        deletingOriginal = true
        Task { @MainActor in
            defer { deletingOriginal = false }
            do {
                try await client.moveToRecycleBin([file.id])
                originalDeleted = true
                onDidExtract()
                HUD.show("已将原压缩包移入回收站", .success)
            } catch {
                Haptics.warning()
                HUD.show(error.userMessage, .error)
            }
        }
    }

    private func icon(for entry: Direct115ArchiveEntry) -> AppIcon {
        if entry.isDir { return .folder }
        if entry.isVideo { return .video }
        if entry.isAudio { return .audio }
        if entry.isArchive { return .archive }
        return .file
    }
}
