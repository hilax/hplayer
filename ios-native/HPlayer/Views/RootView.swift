import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var animeAccount = AnimeAccount.shared
    @State private var incomingMagnet: MagnetPlaybackRequest?
    @ObservedObject private var magnetRelay = MagnetRelayCenter.shared

    var body: some View {
        HomeView(appState: appState)
            .task {
                PlayerWarmup.prepare()
                let authTask = Task { await appState.checkAuth() }
                let accountTask = Task { await AnimeAccount.shared.refreshIfNeeded() }
                await authTask.value
                await accountTask.value
            }
            .task(id: animeAccount.historyAccountID) {
                AnimeHistorySync.shared.selectAccount(animeAccount.historyAccountID)
                await AnimeHistorySync.shared.refresh()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active { Task { await AnimeHistorySync.shared.refresh(force: true) } }
            }
            .onOpenURL { url in
                guard url.scheme?.lowercased() == "magnet" else { return }
                incomingMagnet = MagnetPlaybackRequest(magnet: url.absoluteString)
            }
            // 全局提示上点了「去播放」：后台准备好的磁力资源从这里打开
            .onChange(of: magnetRelay.openRequest?.id) { _ in
                guard let request = magnetRelay.openRequest else { return }
                magnetRelay.openRequest = nil
                incomingMagnet = request
            }
            // 从别的 App 打开的磁力链接：直接进播放窗口，解析进度显示在窗口里
            .magnetPlayer(item: $incomingMagnet)
    }
}
