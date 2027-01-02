import SwiftUI
import UIKit

// MARK: - 危险操作的主按钮

/// 删除这类危险操作的主按钮：红色胶囊 + 白字（和其他按钮同一套状态）。
struct DestructiveActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ActionButtonBody(configuration: configuration, kind: .destructive, minHeight: 50)
    }
}

// 轻提示、操作进行中的遮罩：已统一到 HUD.swift（HUD.show / .hudProgress）

// MARK: - 底部操作栏

/// 多选之后浮在底部的操作栏：移动、复制、重命名、信息、下载、加入首页、删除。
struct FileActionDock: View {
    let summary: FileSelectionSummary
    var busy = false
    let canRename: Bool
    let canInspect: Bool
    let canDownload: Bool
    let canAddToHome: Bool
    let onMove: () -> Void
    let onCopy: () -> Void
    let onRename: () -> Void
    let onInfo: () -> Void
    let onDownload: () -> Void
    let onAddToHome: () -> Void
    let onDelete: () -> Void

    private var hasSelection: Bool { summary.count > 0 }

    var body: some View {
        VStack(spacing: 6) {
            Text(hasSelection ? summary.text : "点按项目进行选择")
                .font(.scaled(12))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityIdentifier("library.dock.summary")
            HStack(spacing: 0) {
                action(.moveTo, "移动", "library.dock.move", enabled: hasSelection, perform: onMove)
                action(.copy, "复制", "library.dock.copy", enabled: hasSelection, perform: onCopy)
                action(.rename, "重命名", "library.dock.rename", enabled: canRename, perform: onRename)
                action(.info, "信息", "library.dock.info", enabled: canInspect, perform: onInfo)
                action(.download, "下载", "library.dock.download", enabled: canDownload, perform: onDownload)
                action(.addToLibrary, "加入首页", "library.dock.home", enabled: canAddToHome, perform: onAddToHome)
                action(.trash, "删除", "library.dock.delete", enabled: hasSelection, danger: true, perform: onDelete)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .padding(.horizontal, 4)
        .floatingSurface(cornerRadius: Theme.Radius.sheet)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.dock")
    }

    private func action(_ icon: AppIcon, _ title: String, _ identifier: String, enabled: Bool,
                        danger: Bool = false, perform: @escaping () -> Void) -> some View {
        let active = enabled && !busy
        let iconColor: Color = !active ? Theme.textTertiary : (danger ? Theme.danger : Theme.accent)
        let titleColor: Color = !active ? Theme.textTertiary : (danger ? Theme.danger : Theme.textPrimary)
        return Button(action: perform) {
            VStack(spacing: 5) {
                Image(appIconNamed: icon.name)
                    .font(.scaled(20, weight: Theme.iconWeight))
                    .foregroundStyle(iconColor)
                Text(title)
                    .font(.scaled(11))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(scale: 0.9))
        .disabled(!active)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - 起名弹窗（新建文件夹、重命名）

/// 使用系统居中 `.alert` + `TextField`，避免在目录页或目录选择器上再叠一层底部 Sheet。
struct NamePromptRequest: Identifiable, Equatable {
    let id = UUID()
    let title: String
    var hint = ""
    let confirmTitle: String
    let placeholder: String
    var initial = ""
}

private struct NamePromptAlertModifier: ViewModifier {
    @Binding var request: NamePromptRequest?
    let onConfirm: (NamePromptRequest, String) -> Void

    @State private var text = ""
    @State private var active: NamePromptRequest?
    @State private var errorHint = ""

    private var isPresented: Binding<Bool> {
        Binding(
            get: { active != nil },
            set: { if !$0 { active = nil; request = nil } }
        )
    }

    private var cleaned: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var invalidCharacters: Bool { cleaned.contains("/") || cleaned.contains("\\") }
    private var canConfirm: Bool { !cleaned.isEmpty && !invalidCharacters }

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { next in
                guard let next else { active = nil; return }
                text = next.initial
                errorHint = ""
                active = next
            }
            .onAppear {
                if let initial = request, active == nil {
                    text = initial.initial
                    errorHint = ""
                    active = initial
                }
            }
            .alert(active?.title ?? "", isPresented: isPresented, presenting: active) { current in
                TextField(current.placeholder, text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("library.name.field")
                Button("取消", role: .cancel) {
                    active = nil
                    request = nil
                }
                .accessibilityIdentifier("library.name.cancel")
                Button(current.confirmTitle) {
                    let value = cleaned
                    guard !value.isEmpty else { return }
                    if value.contains("/") || value.contains("\\") {
                        Haptics.warning()
                        HUD.show("名称里不能包含 / 或 \\", .error)
                        let retry = NamePromptRequest(
                            title: current.title,
                            hint: "名称里不能包含 / 或 \\",
                            confirmTitle: current.confirmTitle,
                            placeholder: current.placeholder,
                            initial: text
                        )
                        DispatchQueue.main.async { request = retry }
                        return
                    }
                    active = nil
                    request = nil
                    onConfirm(current, value)
                }
                .disabled(!canConfirm)
                .accessibilityIdentifier("library.name.confirm")
            } message: { current in
                if !errorHint.isEmpty {
                    Text(errorHint)
                } else if !current.hint.isEmpty {
                    Text(current.hint)
                }
            }
    }
}

extension View {
    func namePromptAlert(
        request: Binding<NamePromptRequest?>,
        onConfirm: @escaping (NamePromptRequest, String) -> Void
    ) -> some View {
        modifier(NamePromptAlertModifier(request: request, onConfirm: onConfirm))
    }
}

// MARK: - 删除确认

struct DeleteConfirmSheet: View {
    let files: [P115File]
    /// 其中已经在 HPlayer 资料库里的视频数（包括所选文件夹下记录过的）
    let libraryVideoCount: Int
    @Binding var removeFromLibrary: Bool
    var titleOverride: String? = nil
    var explanationOverride: String? = nil
    var confirmTitle = "移入回收站"
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var summary: FileSelectionSummary { FileSelectionSummary(files) }
    private var shown: [P115File] { Array(files.prefix(5)) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    fileList
                    if libraryVideoCount > 0 { libraryOption }
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            buttons
        }
        .background(Theme.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var explanation: String {
        if let explanationOverride { return explanationOverride }
        if summary.folders > 0 {
            return "文件会移入 115 回收站，可在回收站中还原。\n夹内的文件会一并移入。"
        }
        return "文件会移入 115 回收站，可在回收站中还原。"
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(appIconNamed: AppIcon.trash.name)
                .font(.scaled(24, weight: Theme.iconWeight))
                .foregroundStyle(Theme.danger)
                .frame(width: 48, height: 48)
                .background(Theme.danger.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .padding(.bottom, 6)
            Text(titleOverride ?? "删除 \(files.count) 项？")
                .font(.scaled(18, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(explanation)
                .font(.scaled(13))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity)
    }

    private func symbol(for file: P115File) -> AppIcon {
        if file.isDir { return .folder }
        if file.isVideo { return .video }
        if file.isAudio { return .audio }
        if file.isArchive { return .archive }
        return .file
    }

    private var fileList: some View {
        VStack(spacing: 0) {
            ForEach(shown) { file in
                HStack(spacing: 10) {
                    Image(appIconNamed: symbol(for: file).name)
                        .font(.scaled(14, weight: Theme.iconWeight))
                        .foregroundStyle(file.isDir ? Theme.accent : Theme.textSecondary)
                        .frame(width: 18)
                    Text(file.name)
                        .font(.scaled(13))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(file.isDir ? "文件夹" : formatSize(file.size))
                        .font(.scaled(12))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(height: 38)
                if file.id != shown.last?.id {
                    Rectangle().fill(Theme.hairline).frame(height: 0.5)
                }
            }
            if files.count > shown.count {
                Text("另有 \(files.count - shown.count) 项")
                    .font(.scaled(12))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .padding(.top, 16)
    }

    private var libraryOption: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("同时从 HPlayer 资料库移除")
                    .font(.scaled(14, weight: .medium))
                Text("其中 \(libraryVideoCount) 个视频已入库，海报与观看记录将一并清理")
                    .font(.scaled(12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("同时从 HPlayer 资料库移除", isOn: $removeFromLibrary)
                .labelsHidden()
                .tint(Theme.gold)
                .accessibilityIdentifier("library.delete.librarySwitch")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .padding(.top, 12)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button(confirmTitle) {
                dismiss()
                onConfirm()
            }
            .buttonStyle(DestructiveActionStyle())
            .accessibilityIdentifier("library.delete.confirm")
            Button("取消") { dismiss() }
                .buttonStyle(SecondaryActionStyle())
                .accessibilityIdentifier("library.delete.cancel")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }
}

/// 片库卡片删除 115 网盘影片的统一确认、进度遮罩与错误提示。
/// 单文件降级为系统居中 `.alert`，多文件（如整部剧集）保留带文件清单的 `DeleteConfirmSheet`。
private struct CloudVideoDeleteModifier: ViewModifier {
    @Binding var request: CloudDeleteRequest?
    @Binding var problem: String?
    @EnvironmentObject private var appState: AppState
    @Environment(\.libraryStoreRefs) private var storeRefs
    @State private var operation: String?

    private var singleRequest: CloudDeleteRequest? {
        guard let request, request.files.count <= 1 else { return nil }
        return request
    }

    private var batchBinding: Binding<CloudDeleteRequest?> {
        Binding(
            get: {
                guard let request, request.files.count > 1 else { return nil }
                return request
            },
            set: { if $0 == nil { request = nil } }
        )
    }

    func body(content: Content) -> some View {
        content
            .hudProgress(operation)
            .alert(
                singleRequest?.confirmTitle ?? "",
                isPresented: Binding(get: { singleRequest != nil }, set: { if !$0 { request = nil } }),
                presenting: singleRequest
            ) { current in
                Button("移入 115 回收站", role: .destructive) {
                    request = nil
                    perform(current)
                }
                .accessibilityIdentifier("library.delete.confirm")
                Button("取消", role: .cancel) { request = nil }
                    .accessibilityIdentifier("library.delete.cancel")
            } message: { current in
                Text(current.explanation)
            }
            .sheet(item: batchBinding) { current in
                DeleteConfirmSheet(
                    files: current.files,
                    libraryVideoCount: 0,
                    removeFromLibrary: .constant(true),
                    titleOverride: current.confirmTitle,
                    explanationOverride: current.explanation,
                    confirmTitle: "移入 115 回收站"
                ) {
                    perform(current)
                }
            }
            .alert("删除失败", isPresented: Binding(
                get: { problem != nil },
                set: { if !$0 { problem = nil } }
            )) {
                Button("好", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? "")
            }
    }

    private func perform(_ request: CloudDeleteRequest) {
        guard operation == nil else { return }
        guard let client = appState.directClient() else {
            Haptics.warning()
            problem = "请先登录 115 账号后再删除网盘影片"
            return
        }
        guard let refs = storeRefs else {
            Haptics.warning()
            problem = "媒体库尚未就绪，请稍后重试"
            return
        }
        operation = request.progressText
        Task {
            defer { operation = nil }
            do {
                let done = try await CloudLibraryDeletion.execute(
                    request,
                    client: client,
                    library: refs.mediaLibrary,
                    recents: RecentStore.shared,
                    scanner: refs.scanner,
                    appState: appState
                )
                HUD.show(done, .success)
            } catch is CancellationError {
                return
            } catch {
                Haptics.warning()
                problem = error.userMessage
            }
        }
    }
}

extension View {
    func cloudVideoDelete(request: Binding<CloudDeleteRequest?>, problem: Binding<String?>) -> some View {
        modifier(CloudVideoDeleteModifier(request: request, problem: problem))
    }
}

// MARK: - 移动 / 复制到

enum FileDestinationMode: String, Identifiable {
    case move
    case copy

    var id: String { rawValue }
    var title: String { self == .move ? "移动到" : "复制到" }
    var verb: String { self == .move ? "移动" : "复制" }
}

/// 选择目标文件夹：从当前所在的位置开始，逐级进入；可以新建文件夹；在「移动到」和「复制到」之间切换。
struct FolderPickerSheet: View {
    let client: Direct115Client?
    let files: [P115File]
    /// 所选文件现在所在的文件夹；移动到这里是没有意义的
    let sourceFolderID: String
    let onConfirm: (FileDestinationMode, Crumb) -> Void

    @State private var mode: FileDestinationMode
    @State private var trail: [Crumb]
    @State private var folders: [P115File]
    @State private var loading: Bool
    @State private var error = ""
    @State private var newFolderPrompt: NamePromptRequest?
    @State private var skipFirstLoad: Bool
    @Environment(\.dismiss) private var dismiss

    init(client: Direct115Client?, files: [P115File], sourceFolderID: String, trail: [Crumb],
         mode: FileDestinationMode, preloadedFolders: [P115File]? = nil,
         onConfirm: @escaping (FileDestinationMode, Crumb) -> Void) {
        self.client = client
        self.files = files
        self.sourceFolderID = sourceFolderID
        self.onConfirm = onConfirm
        _mode = State(initialValue: mode)
        _trail = State(initialValue: trail.isEmpty ? [Crumb(cid: "0", name: "网盘")] : trail)
        _folders = State(initialValue: preloadedFolders ?? [])
        _loading = State(initialValue: preloadedFolders == nil)
        _skipFirstLoad = State(initialValue: preloadedFolders != nil)
    }

    private var current: Crumb { trail.last ?? Crumb(cid: "0", name: "网盘") }
    private var summary: FileSelectionSummary { FileSelectionSummary(files) }
    private var blockedIDs: Set<String> { Set(files.filter { $0.isDir }.map { $0.id }) }
    private var pathText: String { FileOperationText.pathLabel(trail) }
    private var alreadyHere: Bool { mode == .move && current.cid == sourceFolderID }
    private var canConfirm: Bool { !alreadyHere && !blockedIDs.contains(current.cid) }

    var body: some View {
        VStack(spacing: 0) {
            modePicker
                .padding(.top, 8)
            summaryCard
            breadcrumb
            folderList
            footer
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("选择目标文件夹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新建") {
                    newFolderPrompt = NamePromptRequest(
                        title: "新建文件夹",
                        hint: "会创建在「\(current.name)」里面。",
                        confirmTitle: "创建",
                        placeholder: "文件夹名称"
                    )
                }
                .fontWeight(.medium)
                .accessibilityIdentifier("library.picker.new")
            }
        }
        .task(id: current.cid) {
            if skipFirstLoad {
                skipFirstLoad = false
                return
            }
            await load(current.cid)
        }
        .namePromptAlert(request: $newFolderPrompt) { _, name in
            createFolder(name)
        }
    }

    // MARK: 版面

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach([FileDestinationMode.move, FileDestinationMode.copy]) { option in
                let selected = mode == option
                Button {
                    if !selected {
                        Haptics.select()
                        mode = option
                    }
                } label: {
                    Text(option.title)
                        .font(.scaled(14, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selected ? Theme.surfaceHigh : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
                .accessibilityIdentifier("library.picker.mode.\(option.rawValue)")
            }
        }
        .padding(3)
        .background(Theme.pageBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var summaryCard: some View {
        HStack(spacing: 10) {
            Image(appIconNamed: AppIcon.folder.name)
                .font(.scaled(16, weight: Theme.iconWeight))
                .foregroundStyle(Theme.accent)
            Text("将 \(summary.count) 项（\(summary.kindsText)）\(mode.verb)到所选位置")
                .font(.scaled(13))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(trail.enumerated()), id: \.offset) { index, crumb in
                    if index > 0 {
                        Image(appIconNamed: AppIcon.forward.name)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    let last = index == trail.count - 1
                    Button {
                        if !last {
                            Haptics.tap()
                            trail = Array(trail.prefix(index + 1))
                        }
                    } label: {
                        Text(index == 0 ? "网盘" : crumb.name)
                            .font(.scaled(13, weight: last ? .semibold : .regular))
                            .foregroundStyle(last ? Theme.accent : Theme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(maxWidth: 170, minHeight: 28)
                            .background(last ? Theme.tileTint : Theme.surfaceRaised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.picker.crumb.\(index)")
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var folderList: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !error.isEmpty {
            VStack(spacing: 12) {
                DesignNotice(symbol: AppIcon.alert.name, text: error, warning: true)
                Button("重试") { Task { await load(current.cid) } }
                    .buttonStyle(SecondaryActionStyle())
                    .frame(maxWidth: 160)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if folders.isEmpty {
            Text("这里没有子文件夹")
                .font(.scaled(14))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(folders) { folder in
                        pickerRow(folder)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func pickerRow(_ folder: P115File) -> some View {
        let blocked = blockedIDs.contains(folder.id)
        return Button {
            guard !blocked else { return }
            Haptics.tap()
            trail.append(Crumb(cid: folder.id, name: folder.name))
        } label: {
            HStack(spacing: 12) {
                Image(appIconNamed: AppIcon.folder.name)
                    .font(.scaled(18, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.tileTint, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                Text(folder.name)
                    .font(.scaled(15))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if blocked {
                    Text("已选中，不可作为目标")
                        .font(.scaled(12))
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    Image(appIconNamed: AppIcon.forward.name)
                        .font(.scaled(12, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            .opacity(blocked ? 0.45 : 1)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 0.5).padding(.leading, 64)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityIdentifier("library.picker.folder.\(folder.id)")
    }

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(appIconNamed: AppIcon.folder.name)
                    .font(.scaled(13, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.accent)
                Text("目标位置：")
                    .font(.scaled(13))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize()
                Text(pathText)
                    .font(.scaled(13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("library.picker.destination")
            if alreadyHere {
                DesignNotice(text: "所选项目已经在这个文件夹里了，请换一个位置。", warning: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryActionStyle())
                    .frame(width: 112)
                Button("\(mode.verb)到此处") {
                    let destination = current
                    let chosen = mode
                    dismiss()
                    onConfirm(chosen, destination)
                }
                .buttonStyle(PrimaryActionStyle())
                .disabled(!canConfirm)
                .accessibilityIdentifier("library.picker.confirm")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 0.5) }
    }

    // MARK: 加载与新建

    private func load(_ cid: String) async {
        guard let client else {
            loading = false
            error = "请先登录 115"
            return
        }
        loading = true
        error = ""
        do {
            let listed = try await client.files(cid: cid)
            guard !Task.isCancelled, cid == current.cid else { return }
            folders = listed.filter { $0.isDir }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            loading = false
        } catch {
            guard !Task.isCancelled, cid == current.cid else { return }
            self.error = error.userMessage
            folders = []
            loading = false
        }
    }

    private func createFolder(_ name: String) {
        guard let client else { return }
        let parent = current.cid
        Task {
            do {
                let folder = try await client.createFolder(named: name, in: parent)
                guard parent == current.cid else { return }
                folders.append(folder)
                folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                error = ""
            } catch {
                self.error = error.userMessage
            }
        }
    }
}

// MARK: - 文件信息

struct FileInfoSheet: View {
    let file: P115File
    let client: Direct115Client?
    let inLibrary: Bool
    let onPlay: (() -> Void)?
    let onExtract: (() -> Void)?
    let onRename: (String) -> Void
    let onDownload: (() -> Void)?
    var preloaded: Direct115FileInfo?

    @State private var displayName: String
    @State private var renamePrompt: NamePromptRequest?
    @State private var info: Direct115FileInfo?
    @State private var loading = true
    @State private var error = ""
    @StateObject private var copier = CopyFeedback()
    @Environment(\.dismiss) private var dismiss

    init(file: P115File, client: Direct115Client?, inLibrary: Bool, onPlay: (() -> Void)?,
         onExtract: (() -> Void)? = nil, onRename: @escaping (String) -> Void,
         onDownload: (() -> Void)?, preloaded: Direct115FileInfo? = nil) {
        self.file = file
        self.client = client
        self.inLibrary = inLibrary
        self.onPlay = onPlay
        self.onExtract = onExtract
        self.onRename = onRename
        self.onDownload = onDownload
        self.preloaded = preloaded
        _displayName = State(initialValue: file.name)
        _info = State(initialValue: preloaded)
        _loading = State(initialValue: preloaded == nil)
    }

    private static let groupedFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                titleBlock
                detailCard
                actionRow
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("文件信息")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .namePromptAlert(request: $renamePrompt) { _, newName in
            displayName = newName
            onRename(newName)
        }
        .task {
            guard preloaded == nil else { return }
            await load()
        }
        .designScreen("file-info")
    }

    // MARK: 版面

    private var placeholderIcon: some View {
        let iconName: String
        if file.isDir {
            iconName = AppIcon.folder.name
        } else if file.isVideo {
            iconName = AppIcon.video.name
        } else if file.isAudio {
            iconName = AppIcon.audio.name
        } else if file.isArchive {
            iconName = AppIcon.archive.name
        } else {
            iconName = AppIcon.file.name
        }
        return Image(appIconNamed: iconName)
            .font(.scaled(34, weight: Theme.iconWeight))
            .foregroundStyle(file.isArchive ? Theme.accent : Theme.textSecondary)
    }

    private var hero: some View {
        Theme.surfaceRaised
            .frame(height: 190)
            .frame(maxWidth: .infinity)
            .overlay {
                if file.isDir {
                    FolderGlyph().frame(width: 76, height: 60)
                } else if let url = URL(string: file.thumbUrl), !file.thumbUrl.isEmpty {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            placeholderIcon
                        }
                    }
                } else {
                    placeholderIcon
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 10)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(displayName)
                .font(.scaled(18, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("library.info.name")
            HStack(spacing: 6) {
                if inLibrary { badge("已入库", highlighted: true) }
                if file.isDir { badge("文件夹") }
                if !file.extensionLabel.isEmpty { badge(file.extensionLabel) }
                if !file.isDir, file.size > 0 { badge(DownloadFormat.bytes(Int64(file.size))) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }

    private func badge(_ text: String, highlighted: Bool = false) -> some View {
        Text(text)
            .font(.scaled(11, weight: .semibold))
            .foregroundStyle(highlighted ? Theme.accent : Theme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(highlighted ? Theme.tileTint : Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
    }

    private struct Row: Identifiable {
        let id: String
        let label: String
        let value: String
        var detail = ""
        var mono = false
        var copyable = false
    }

    private func timeText(_ date: Date?) -> String {
        date.map { Self.timeFormatter.string(from: $0) } ?? "—"
    }

    private var rows: [Row] {
        var result: [Row] = []
        if let info, !info.location.isEmpty {
            result.append(Row(id: "location", label: "位置", value: info.location.joined(separator: " › ")))
        }
        let sizeValue: String
        if let info, !info.sizeText.isEmpty {
            sizeValue = info.sizeText
        } else {
            sizeValue = file.size > 0 ? DownloadFormat.bytes(Int64(file.size)) : "—"
        }
        var sizeDetail = ""
        if !file.isDir, file.size > 0 {
            let grouped = Self.groupedFormatter.string(from: NSNumber(value: file.size)) ?? "\(file.size)"
            sizeDetail = "\(grouped) 字节"
        }
        result.append(Row(id: "size", label: "大小", value: sizeValue, detail: sizeDetail))
        if let info, file.isDir {
            result.append(Row(id: "content", label: "包含", value: "\(info.fileCount) 个文件，\(info.folderCount) 个文件夹"))
        }
        if let info {
            result.append(Row(id: "modified", label: "修改时间", value: timeText(info.modifiedAt)))
            result.append(Row(id: "created", label: file.isDir ? "创建时间" : "上传时间", value: timeText(info.createdAt)))
        }
        let code = info?.pickCode.isEmpty == false ? (info?.pickCode ?? "") : file.pickCode
        if !file.isDir, !code.isEmpty {
            result.append(Row(id: "pickcode", label: "提取码", value: code, mono: true, copyable: true))
        }
        let hash = info?.sha1.isEmpty == false ? (info?.sha1 ?? "") : file.sha1
        if !file.isDir, !hash.isEmpty {
            result.append(Row(id: "sha1", label: "SHA1", value: hash.uppercased(), mono: true, copyable: true))
        }
        return result
    }

    private var detailCard: some View {
        VStack(spacing: 0) {
            let list = rows
            ForEach(list) { row in
                detailRow(row)
                if row.id != list.last?.id {
                    Rectangle().fill(Theme.hairline).frame(height: 0.5)
                }
            }
            if loading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在读取详细信息").font(.scaled(13)).foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            if !error.isEmpty {
                DesignNotice(symbol: AppIcon.alert.name, text: error, warning: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private func detailRow(_ row: Row) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(row.label)
                .font(.scaled(13))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.value)
                    .font(row.mono ? .scaled(12, design: .monospaced) : .scaled(14))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !row.detail.isEmpty {
                    Text(row.detail).font(.scaled(12)).foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 4)
            if row.copyable { copyButton(row.value) }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library.info.\(row.id)")
    }

    private func copyButton(_ value: String) -> some View {
        Button {
            copier.copy(value, key: value)
        } label: {
            Image(appIconNamed: copier.isCopied(value) ? AppIcon.check.name : AppIcon.copy.name)
                .font(.scaled(14, weight: Theme.iconWeight))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(scale: 0.88))
        .accessibilityLabel("复制")
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            if let onPlay {
                Button {
                    dismiss()
                    onPlay()
                } label: {
                    Label("播放", image: AppIcon.play.name)
                }
                .buttonStyle(PrimaryActionStyle())
                .accessibilityIdentifier("library.info.play")
            } else if let onExtract {
                Button {
                    dismiss()
                    onExtract()
                } label: {
                    Label("在线解压", image: AppIcon.archive.name)
                }
                .buttonStyle(PrimaryActionStyle())
                .accessibilityIdentifier("library.info.extract")
            }
            Button {
                renamePrompt = NamePromptRequest(
                    title: "重命名",
                    confirmTitle: "完成",
                    placeholder: "新名称",
                    initial: displayName
                )
            } label: {
                Label("重命名", image: AppIcon.rename.name)
            }
            .buttonStyle(SecondaryActionStyle())
            .accessibilityIdentifier("library.info.rename")
            if let onDownload {
                Button {
                    dismiss()
                    onDownload()
                } label: {
                    Label("下载", image: AppIcon.download.name)
                }
                .buttonStyle(SecondaryActionStyle())
                .accessibilityIdentifier("library.info.download")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
    }

    // MARK: 加载

    private func load() async {
        guard let client else {
            loading = false
            error = "请先登录 115"
            return
        }
        do {
            let result = try await client.fileInfo(id: file.id)
            guard !Task.isCancelled else { return }
            info = result
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.userMessage
            loading = false
        }
    }
}
