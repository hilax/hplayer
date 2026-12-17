import SwiftUI

/// 频道、网盘文件和迷你播放条共用首页导航栈。
enum MusicRoute: Hashable {
    case folderPicker, search
    case collection(MusicCollection)
    case nowPlaying, queue, devices, sleepTimer, options

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .folderPicker: MusicFolderPickerView()
        case .search: MusicSearchView()
        case .collection(let collection): MusicCollectionView(collection: collection)
        case .nowPlaying: MusicNowPlayingView()
        case .queue: MusicQueueView()
        case .devices: MusicDevicesView()
        case .sleepTimer: MusicSleepTimerView()
        case .options: MusicOptionsView()
        }
    }
}

enum MusicCollection: Hashable {
    case recent, added, album(String), artist(String)
}

struct MusicLibraryView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var navigation: HomeNavigation
    @Environment(\.channelPageInsets) private var insets
    @ObservedObject private var store = MusicLibraryStore.shared
    @ObservedObject private var scanner = MusicCloudScanner.shared
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                if appState.isAuthenticated {
                    if scanner.isRunning || scanner.phase == .failed {
                        scannerStatusCard
                            .padding(.horizontal, Theme.contentInset)
                    }
                    if !store.tracks.isEmpty {
                        libraryHeader
                        MusicBrowser()
                    } else if !scanner.isRunning {
                        welcome
                    }
                } else {
                    welcome
                }
                MusicBottomInset()
            }
            .padding(.top, insets.top + Theme.Space.sm)
            .tracksPageScroll()
        }
        .scrollIndicators(.hidden)
        .pageScrollContainer()
        .background(Theme.pageBackground)
        .accessibilityIdentifier("music.library")
        .alert("清空音乐库索引？", isPresented: $confirmClear) {
            Button("清空索引", role: .destructive) {
                scanner.reset()
                store.clearLibrary()
                HUD.show("已清空音乐库索引", .neutral)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空本机曲目、喜欢和最近播放记录，115 网盘里的文件会保留。")
        }
    }

    private var libraryHeader: some View {
        HStack(spacing: Theme.Space.sm) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("音乐库")
                    .font(Theme.Typo.detailTitle)
                    .accessibilityAddTraits(.isHeader)
                Text("\(store.tracks.count) 首 · \(store.losslessCount) 首无损 · \(formatCapacity(store.totalSizeBytes))")
                    .font(Theme.Typo.meta.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            Button {
                navigation.path.append(MusicRoute.folderPicker)
            } label: {
                headerIcon(.add)
            }
            .disabled(scanner.isRunning)
            .accessibilityLabel("添加音乐文件夹")
            .accessibilityIdentifier("music.library.add")
            Menu {
                if !store.scannedFolders.isEmpty {
                    Button {
                        scanner.scanMusic(roots: store.scannedFolders, appState: appState)
                    } label: {
                        Label("重新扫描已选目录", icon: .refresh)
                    }
                    .disabled(scanner.isRunning)
                }
                Button {
                    scanner.scanMusic(roots: [], appState: appState)
                } label: {
                    Label("扫描整个 115 网盘", icon: .scan)
                }
                .disabled(scanner.isRunning)
                Button {
                    scanner.matchMissingArtworks(in: store) { count in
                        HUD.show(count > 0 ? "已匹配 \(count) 张专辑封面" : "没有可补充的封面", .neutral)
                    }
                } label: {
                    Label(scanner.matchingArtworks ? "正在匹配封面…" : "匹配缺失的专辑封面", icon: .posterBatch)
                }
                .disabled(scanner.matchingArtworks || scanner.isRunning)
                Divider()
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("清空音乐库索引", icon: .trash)
                }
            } label: {
                headerIcon(.more)
            }
            .accessibilityLabel("管理音乐库")
            .accessibilityIdentifier("music.library.menu")
        }
        .buttonStyle(.pressable(scale: 0.94))
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, Theme.contentInset)
    }

    private func headerIcon(_ icon: AppIcon) -> some View {
        Image(icon: icon)
            .font(.scaled(18, weight: Theme.iconWeight))
            .frame(width: 36, height: 36)
            .background(Theme.tileTint, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var welcome: some View {
        VStack(spacing: Theme.Space.xl) {
            MusicRecord()
                .frame(width: 148, height: 148)
                .padding(.top, Theme.Space.section)
            VStack(spacing: Theme.Space.sm) {
                Text("我的音乐库")
                    .font(Theme.Typo.detailTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(appState.isAuthenticated
                     ? "从 115 网盘添加音乐，按专辑和歌手整理。原文件保留在网盘，播放时自动匹配封面和歌词。"
                     : "登录 115，即可在这里收听网盘里的音乐，收藏喜欢的歌曲，查看同步歌词。")
                    .font(Theme.Typo.row)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(Theme.Space.xs)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if appState.isAuthenticated {
                VStack(spacing: Theme.Space.xs) {
                    Button {
                        navigation.path.append(MusicRoute.folderPicker)
                    } label: {
                        Label("选择音乐文件夹", icon: .folder)
                    }
                    .buttonStyle(PrimaryActionStyle())
                    .accessibilityIdentifier("music.empty.pickFolders")
                    Button("扫描整个 115 网盘") { scanner.scanMusic(roots: [], appState: appState) }
                        .font(Theme.Typo.button)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("music.empty.scanAll")
                }
            } else {
                Button("登录 115") { navigation.path.append(CloudRoute.login) }
                    .buttonStyle(PrimaryActionStyle())
                    .accessibilityIdentifier("music.login")
            }
        }
        .frame(maxWidth: 320)
        .padding(.horizontal, Theme.Space.xl)
        .frame(maxWidth: .infinity)
    }

    // MARK: 扫描进度卡片

    private var scannerStatusCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(spacing: Theme.Space.sm) {
                Image(icon: scanner.phase == .failed ? .alert : .scan)
                    .font(.scaled(16, weight: Theme.iconWeight))
                    .foregroundStyle(scanner.phase == .failed ? Theme.warning : Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(scanner.phase == .failed ? "扫描中断" : "正在扫描「\(scanner.scopeName)」")
                        .font(Theme.Typo.row.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if scanner.phase == .failed {
                        Text(scanner.lastError)
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    } else {
                        Text("当前：\(scanner.currentFolderName) · 已发现 \(scanner.progress.discoveredTracks) 首（\(scanner.progress.losslessTracks) 首无损）")
                            .font(Theme.Typo.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if scanner.isRunning {
                    Button("停止") {
                        scanner.cancel()
                    }
                    .font(Theme.Typo.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.md)
                    .frame(minHeight: 44)
                    .background(Theme.surfaceHigh, in: Capsule())
                } else {
                    Button("关闭") {
                        scanner.reset()
                    }
                    .font(Theme.Typo.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minHeight: 44)
                }
            }

            if scanner.isRunning {
                let total = max(scanner.progress.discoveredFolders, 1)
                ThinProgressBar(fraction: Double(scanner.progress.scannedFolders) / Double(total))
            }
        }
        .padding(Theme.Space.lg)
        .surfaceCard()
    }
}

private extension MusicCloudScanner {
    func scanMusic(roots: [MusicSavedFolder], appState: AppState) {
        guard !isRunning else { return }
        guard let client = appState.directClient() else {
            HUD.show("请先登录 115 网盘", .warning)
            return
        }
        let store = MusicLibraryStore.shared
        store.selectAccount(appState.libraryAccountID)
        start(roots: roots, client: client, store: store) { [weak self] discovered in
            if discovered > 0 {
                HUD.show("扫描完成，共发现 \(discovered) 首音频", .success)
                self?.matchMissingArtworks(in: store)
            } else {
                HUD.show("所选目录中未发现音频文件", .neutral)
            }
        }
    }
}

struct MusicFolderPickerView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScanFolderPicker(onSelectFolders: { targets in
            let roots = targets.map { MusicSavedFolder(id: $0.id, name: $0.name) }
            MusicCloudScanner.shared.scanMusic(roots: roots, appState: appState)
        }, copy: .musicScan)
        .safeAreaInset(edge: .bottom, spacing: 0) { MusicBottomInset(idleHeight: 0) }
    }
}
