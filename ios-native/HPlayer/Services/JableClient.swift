import Foundation
import WebKit
import Combine

enum JableError: LocalizedError {
    case invalidURL
    case noStreamFound
    case timeout
    case challengeCancelled
    case serverError(Int)
    case network(Error)
    case parsingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的 Jable 地址"
        case .noStreamFound: return "未能从页面中提取到播放流地址（.m3u8）"
        case .timeout: return "页面加载超时，请检查网络或完成安全验证"
        case .challengeCancelled: return "已取消安全验证"
        case .serverError(let status): return "Jable 服务器响应异常（\(status)）"
        case .network(let err): return "网络请求失败：\(err.userMessage)"
        case .parsingFailed(let msg): return "解析页面失败：\(NetworkErrorFormatter.localizeRawMessage(msg))"
        }
    }
}

/// 播放信息：包含 HLS 播放地址与必须携带的请求头（Referer / User-Agent）
struct JablePlayback {
    let url: URL
    let headers: [String: String]
}

@MainActor
final class JableClient: NSObject, ObservableObject {
    static let shared = JableClient()

    static let baseURL = "https://jable.tv"
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    /// 媒体流播放及图片加载所需请求头
    static var mediaHeaders: [String: String] {
        [
            "User-Agent": userAgent,
            "Referer": "\(baseURL)/"
        ]
    }

    private var webView: WKWebView!
    private let session: URLSession
    private let websiteDataStore: WKWebsiteDataStore
    private var requestTask: Task<Void, Never>?
    private var loadingWebPage = false
    private var isProcessing = false
    private var queue: [QueuedTask] = []
    private var currentTask: QueuedTask?
    private var timeoutTimer: Timer?
    private var challengeCheckTimer: Timer?
    /// 当前这个请求已经在提取页面内容了：轮询和页面加载完的回调不会再提取第二次
    private var extracting = false
    /// 正在显示的安全验证页（由 JableClient 自己弹，盖在最上层，播放器窗口里也看得见）
    private var challengeController: UIViewController?
    /// 这个请求第一次看到验证页的时间：先在后台等 CloudflareChallenge.silentWait，让能自动放行的验证自己过
    private var challengeSeenAt: Date?
    /// 当前请求开始加载的时间：导航开始得比它早的页面是上一个请求的，不拿它的数据
    private var currentStartedAt = Date()
    /// 详情（含播放地址）短时间缓存：详情页刚解析过，点播放时不用再加载一遍网页
    private var detailCache: [String: (detail: JableVideoDetail, at: Date)] = [:]
    private static let detailCacheLifetime: TimeInterval = 10 * 60

    private struct QueuedTask {
        let id: UUID
        let url: URL
        let extractorJS: String
        let allowVerification: Bool
        let continuation: CheckedContinuation<String, Error>
    }

    init(session: URLSession? = nil, websiteDataStore: WKWebsiteDataStore? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 25
            self.session = URLSession(configuration: configuration)
        }
        self.websiteDataStore = websiteDataStore ?? .default()
        super.init()
        setupWebView()
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.websiteDataStore = websiteDataStore
        // 页面骨架就绪就提取、不下载图片视频字体（见 BackgroundWebPage）
        config.userContentController.addUserScript(BackgroundWebPage.domReadyScript)
        config.userContentController.add(self, name: BackgroundWebPage.domReadyHandler)
        BackgroundWebPage.installResourceBlocking(on: config.userContentController)

        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 667), configuration: config)
        webView.customUserAgent = Self.userAgent
        webView.navigationDelegate = self
    }

    // MARK: - 业务接口

    /// 获取分类列表
    func list(category: JableCategory, page: Int = 1, allowVerification: Bool = false) async throws -> [JableVideoCard] {
        let path: String
        if page <= 1 {
            path = "\(category.path)/"
        } else {
            path = "\(category.path)/\(page)/"
        }
        guard let url = URL(string: "\(Self.baseURL)/\(path)") else { throw JableError.invalidURL }
        let json = try await execute(url: url, extractorJS: Self.listExtractorScript, allowVerification: allowVerification)
        return try Self.parseVideoCards(json: json)
    }

    /// 搜索视频
    func search(query: String, page: Int = 1, allowVerification: Bool = false) async throws -> [JableVideoCard] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let resolved = PerformerName.remoteSearchKeyword(for: trimmed)
        let encoded = resolved.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? resolved
        let path: String
        if page <= 1 {
            path = "search/\(encoded)/"
        } else {
            path = "search/\(encoded)/\(page)/"
        }
        guard let url = URL(string: "\(Self.baseURL)/\(path)") else { throw JableError.invalidURL }
        let json = try await execute(url: url, extractorJS: Self.listExtractorScript, allowVerification: allowVerification)
        return try Self.parseVideoCards(json: json)
    }

    /// 获取视频详情
    func detail(videoId: String, pageUrl: String? = nil, useCache: Bool = true, allowVerification: Bool = false) async throws -> JableVideoDetail {
        if useCache, let cached = detailCache[videoId],
           Date().timeIntervalSince(cached.at) < Self.detailCacheLifetime {
            return cached.detail
        }
        let targetString: String
        if let pageUrl, !pageUrl.isEmpty {
            targetString = pageUrl
        } else {
            targetString = "\(Self.baseURL)/videos/\(videoId)/"
        }
        guard let url = URL(string: targetString) else { throw JableError.invalidURL }
        let json = try await execute(url: url, extractorJS: Self.detailExtractorScript, allowVerification: allowVerification)
        let detail = try Self.parseVideoDetail(json: json, fallbackId: videoId)
        if !detail.hlsUrl.isEmpty { detailCache[videoId] = (detail, Date()) }
        return detail
    }

    /// 解析视频播放信息：详情页刚取过就直接用缓存里的地址
    func resolvePlayback(videoId: String, allowVerification: Bool = false) async throws -> JablePlayback {
        var detail = try await self.detail(videoId: videoId, allowVerification: allowVerification)
        if detail.hlsUrl.isEmpty { detail = try await self.detail(videoId: videoId, useCache: false, allowVerification: allowVerification) }
        guard let streamURL = URL(string: detail.hlsUrl), !detail.hlsUrl.isEmpty else {
            throw JableError.noStreamFound
        }
        return JablePlayback(url: streamURL, headers: Self.mediaHeaders)
    }

    // MARK: - 内部请求调度

    /// 请求串行复用会话；离开页面或换分类时，同时支持取消当前请求与排队请求。
    private func execute(url: URL, extractorJS: String, allowVerification: Bool) async throws -> String {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let request = QueuedTask(id: id, url: url, extractorJS: extractorJS,
                                         allowVerification: allowVerification, continuation: continuation)
                // 主动重试不必等所有预加载分类依次超时。
                if allowVerification { queue.insert(request, at: 0) } else { queue.append(request) }
                processNextTaskIfNeeded()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelQueued(id) }
        }
    }

    private func cancelQueued(_ id: UUID) {
        if currentTask?.id == id {
            complete(id, with: .failure(CancellationError()))
            return
        }
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func processNextTaskIfNeeded() {
        guard !isProcessing, !queue.isEmpty else { return }
        isProcessing = true
        extracting = false
        challengeSeenAt = nil
        let task = queue.removeFirst()
        currentTask = task
        armTimeout(for: task.id)
        requestTask = Task { [weak self] in
            await self?.fetchPage(for: task)
        }
    }

    /// 和 JavBus 一样先用普通网络会话取 HTML，不执行站点的广告、跳转及额外验证脚本。
    /// 真正被拦截或播放地址需要网页脚本生成时，才回到浏览器处理。
    private func fetchPage(for task: QueuedTask) async {
        do {
            let browserCookies: [HTTPCookie] = await withCheckedContinuation { continuation in
                websiteDataStore.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
            }
            guard currentTask?.id == task.id, !Task.isCancelled else { return }
            let storage = session.configuration.httpCookieStorage
            let cookies = Self.cookies(browserCookies, matching: task.url)
            cookies.forEach { storage?.setCookie($0) }

            var request = pageRequest(for: task.url)
            if storage == nil {
                for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                    request.setValue(value, forHTTPHeaderField: name)
                }
            }
            let (data, response) = try await session.data(for: request)
            guard currentTask?.id == task.id, !Task.isCancelled else { return }
            let finalURL = response.url ?? task.url
            await copySessionCookiesToBrowser(for: finalURL)
            guard currentTask?.id == task.id, !Task.isCancelled else { return }

            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status == 403 || status == 503 {
                loadWebPage(for: task)
                return
            }
            guard (200...299).contains(status) else { throw JableError.serverError(status) }

            // DOMParser 的文档不运行页面脚本；直接从 HTML 中读取列表及 hlsUrl。
            let result = try await webView.callAsyncJavaScript(
                Self.htmlExtractionScript(extractorJS: task.extractorJS),
                arguments: ["html": String(decoding: data, as: UTF8.self), "baseURL": finalURL.absoluteString],
                in: nil, contentWorld: .defaultClient
            ) as? [String: Any]
            guard currentTask?.id == task.id, !Task.isCancelled else { return }
            guard result?["challenge"] as? Bool != true,
                  let json = result?["json"] as? String,
                  Self.hasUsableExtraction(json, extractorJS: task.extractorJS) else {
                loadWebPage(for: task)
                return
            }
            complete(task.id, with: .success(json))
        } catch {
            guard currentTask?.id == task.id else { return }
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                complete(task.id, with: .failure(CancellationError()))
            } else if error is WKError {
                loadWebPage(for: task)
            } else if error is JableError {
                complete(task.id, with: .failure(error))
            } else {
                complete(task.id, with: .failure(JableError.network(error)))
            }
        }
    }

    private func pageRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 25)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Self.baseURL + "/", forHTTPHeaderField: "Referer")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh-Hans;q=0.9,ja;q=0.8,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        return request
    }

    static func cookies(_ cookies: [HTTPCookie], matching url: URL) -> [HTTPCookie] {
        guard let host = url.host?.lowercased() else { return [] }
        return cookies.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let path = url.path.isEmpty ? "/" : url.path
            let matchesPath = path == cookie.path || (path.hasPrefix(cookie.path) &&
                (cookie.path.hasSuffix("/") || path.dropFirst(cookie.path.count).hasPrefix("/")))
            return (host == domain || (cookie.domain.hasPrefix(".") && host.hasSuffix("." + domain))) &&
                matchesPath && (!cookie.isSecure || url.scheme?.lowercased() == "https") &&
                (cookie.expiresDate.map { $0 > Date() } ?? true)
        }
    }

    private func copySessionCookiesToBrowser(for url: URL) async {
        for cookie in session.configuration.httpCookieStorage?.cookies(for: url) ?? [] {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                websiteDataStore.httpCookieStore.setCookie(cookie) { continuation.resume() }
            }
        }
    }

    private func loadWebPage(for task: QueuedTask) {
        guard currentTask?.id == task.id else { return }
        loadingWebPage = true
        armTimeout(for: task.id)
        currentStartedAt = Date()
        webView.load(pageRequest(for: task.url))
    }

    private func armTimeout(for id: UUID) {
        timeoutTimer?.invalidate()
        timeoutTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentTask?.id == id, self.challengeController == nil else { return }
                self.complete(id, with: .failure(JableError.timeout))
            }
        }
    }

    private func complete(_ id: UUID, with result: Result<String, Error>) {
        guard let task = currentTask, task.id == id else { return }
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        challengeCheckTimer?.invalidate()
        challengeCheckTimer = nil
        requestTask?.cancel()
        requestTask = nil
        loadingWebPage = false
        webView.stopLoading()
        currentTask = nil
        extracting = false
        challengeSeenAt = nil

        task.continuation.resume(with: result)
        dismissChallenge { [weak self] in
            guard let self else { return }
            self.isProcessing = false
            self.processNextTaskIfNeeded()
        }
    }

    private func inspectAndHandlePage(afterLoad: Bool = false) {
        guard loadingWebPage, let task = currentTask, !extracting else { return }
        let id = task.id
        let startedAt = currentStartedAt
        webView.evaluateJavaScript(Self.pageStateScript) { [weak self] result, _ in
            guard let self, self.currentTask?.id == id, !self.extracting else { return }
            // 现在页面骨架一就绪就提取，上一个请求的页面回调可能晚到：导航比这次请求还早的不处理
            guard BackgroundWebPage.isCurrentPage(result, startedAt: startedAt) else { return }
            if BackgroundWebPage.isChallenge(result) {
                self.presentChallenge(for: id)
                return
            }

            guard afterLoad || !self.webView.isLoading else { return }
            self.challengeCheckTimer?.invalidate()
            self.challengeCheckTimer = nil
            self.extracting = true
            self.webView.evaluateJavaScript(task.extractorJS) { [weak self] res, err in
                guard let self, self.currentTask?.id == id else { return }
                if let err {
                    self.complete(id, with: .failure(JableError.parsingFailed(err.userMessage)))
                } else if let jsonString = res as? String {
                    self.complete(id, with: .success(jsonString))
                } else {
                    self.complete(id, with: .failure(JableError.parsingFailed("页面未返回提取结果")))
                }
            }
        }
    }

    private func startChallengePolling() {
        guard challengeCheckTimer == nil else { return }
        challengeCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentTask != nil, !self.webView.isLoading else { return }
                self.inspectAndHandlePage()
            }
        }
    }

    // MARK: - 安全验证页

    private func presentChallenge(for id: UUID) {
        startChallengePolling()
        guard let task = currentTask, task.id == id, challengeController == nil else { return }
        let seen = challengeSeenAt ?? Date()
        challengeSeenAt = seen
        switch CloudflareChallenge.action(elapsed: Date().timeIntervalSince(seen),
                                          allowPresentation: task.allowVerification) {
        case .wait: return
        case .showInline:
            complete(id, with: .failure(WebsiteVerificationRequired()))
            return
        case .present: break
        }
        guard let presenter = Self.topViewController() else {
            complete(id, with: .failure(JableError.challengeCancelled))
            return
        }
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        let page = JableChallengeViewController(webView: webView) { [weak self] in
            self?.cancelChallenge(id)
        }
        let navigation = UINavigationController(rootViewController: page)
        navigation.presentationController?.delegate = page
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        challengeController = navigation
        presenter.present(navigation, animated: true)
    }

    private func dismissChallenge(completion: @escaping () -> Void) {
        guard let controller = challengeController else { completion(); return }
        challengeController = nil
        if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: completion)
        } else {
            completion()
        }
    }

    private func cancelChallenge(_ id: UUID) {
        guard currentTask?.id == id else { return }
        // 首页会同时排队取多个分类；取消一次验证后，不让后面的请求逐个再弹同一个框。
        let pending = queue
        queue.removeAll()
        complete(id, with: .failure(JableError.challengeCancelled))
        pending.forEach { $0.continuation.resume(throwing: JableError.challengeCancelled) }
    }

    private static func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .filter { !$0.isHidden && $0.rootViewController != nil }
        let window = windows.first(where: \.isKeyWindow) ?? windows.max { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    // MARK: - JSON 解析

    private struct RawCard: Decodable {
        let id: String
        let title: String
        let url: String
        let coverUrl: String
        let duration: String?
        let views: String?
    }

    private struct RawDetail: Decodable {
        let hlsUrl: String?
        let title: String?
        let coverUrl: String?
        let models: [String]?
        let tags: [String]?
        let related: [RawCard]?
    }

    nonisolated static func parseVideoCards(json: String) throws -> [JableVideoCard] {
        guard let data = json.data(using: .utf8) else { throw JableError.parsingFailed("JSON 数据格式不正确") }
        let rawCards = try JSONDecoder().decode([RawCard].self, from: data)
        return rawCards.compactMap { raw in
            guard !raw.id.isEmpty, !raw.title.isEmpty else { return nil }
            return JableVideoCard(
                id: raw.id,
                title: raw.title,
                url: raw.url,
                coverUrl: raw.coverUrl,
                duration: raw.duration ?? "",
                views: raw.views ?? ""
            )
        }
    }

    nonisolated static func parseVideoDetail(json: String, fallbackId: String) throws -> JableVideoDetail {
        guard let data = json.data(using: .utf8) else { throw JableError.parsingFailed("JSON 数据格式不正确") }
        let raw = try JSONDecoder().decode(RawDetail.self, from: data)
        let relatedCards = (raw.related ?? []).compactMap { r -> JableVideoCard? in
            guard !r.id.isEmpty, !r.title.isEmpty else { return nil }
            return JableVideoCard(id: r.id, title: r.title, url: r.url, coverUrl: r.coverUrl, duration: r.duration ?? "", views: r.views ?? "")
        }
        return JableVideoDetail(
            id: fallbackId,
            title: raw.title ?? "",
            coverUrl: raw.coverUrl ?? "",
            hlsUrl: raw.hlsUrl ?? "",
            models: raw.models ?? [],
            tags: raw.tags ?? [],
            related: relatedCards
        )
    }

    // MARK: - 网页提取 JS 脚本

    /// 正常内容页也可能带 Turnstile 小组件，不能因此打断已经能读取的列表或视频。
    static let challengeDetectionScript = """
    (() => {
        if (document.querySelector('.video-img-box, video, .plyr, #player')) return false;
        return \(CloudflareChallenge.detectionScript);
    })()
    """

    private static let pageStateScript = "(() => ({ challenge: \(challengeDetectionScript), origin: performance.timeOrigin }))()"

    static func htmlExtractionScript(extractorJS: String) -> String {
        """
        const document = new DOMParser().parseFromString(html, 'text/html');
        const window = {};
        document.querySelectorAll('base').forEach(base => base.remove());
        const base = document.createElement('base');
        base.href = baseURL;
        document.head.prepend(base);
        if (\(challengeDetectionScript)) return { challenge: true };
        return { challenge: false, json: \(extractorJS) };
        """
    }

    private static func hasUsableExtraction(_ json: String, extractorJS: String) -> Bool {
        if extractorJS == detailExtractorScript {
            return (try? parseVideoDetail(json: json, fallbackId: "").hlsUrl.isEmpty) == false
        }
        return (try? parseVideoCards(json: json)) != nil
    }

    static let listExtractorScript = """
    (() => {
        const list = [];
        const items = document.querySelectorAll('.video-img-box');
        for (let i = 0; i < items.length; i++) {
            const item = items[i];
            const a = Array.from(item.querySelectorAll('a[href]')).find(link => /\\/videos\\/[^\\/]+/.test(link.href || ''));
            if (!a) continue;
            const href = a.href || '';
            const m = href.match(/\\/videos\\/([^\\/]+)\\/?/);
            const id = m ? m[1] : '';
            if (!id) continue;

            const img = item.querySelector('img');
            let cover = '';
            if (img) {
                cover = img.getAttribute('data-src') || img.src || '';
            }

            const titleEl = item.querySelector('.title, h6');
            const title = titleEl ? titleEl.textContent.trim() : (img ? img.alt || '' : '');

            const durationEl = item.querySelector('.label, .duration');
            const duration = durationEl ? durationEl.textContent.trim() : '';

            // sub-title 里是「眼睛图标 播放数 爱心图标 收藏数」，只取播放数
            const subEl = item.querySelector('.sub-title');
            const viewCount = subEl ? (subEl.textContent.trim().split(/\\s+/)[0] || '') : '';
            const views = /^[0-9.,KkMm万]+$/.test(viewCount) ? viewCount + ' 次观看' : '';

            if (title && id) {
                list.push({
                    id: id,
                    title: title,
                    url: href,
                    coverUrl: cover,
                    duration: duration,
                    views: views
                });
            }
        }
        return JSON.stringify(list);
    })()
    """

    static let detailExtractorScript = """
    (() => {
        // 页面里的 `var hlsUrl = '…'` 会成为全局变量，先直接读它，不受脚本写法变化影响
        let hls = (typeof window.hlsUrl === 'string') ? window.hlsUrl : '';
        const scripts = document.getElementsByTagName('script');
        for (let i = 0; i < scripts.length && !hls; i++) {
            const text = scripts[i].textContent || '';
            const match = text.match(/var\\s+hlsUrl\\s*=\\s*['"]([^'"]+)['"]/);
            if (match && match[1]) {
                hls = match[1];
                break;
            }
        }
        if (!hls) {
            for (let i = 0; i < scripts.length; i++) {
                const text = scripts[i].textContent || '';
                const match = text.match(/https?:\\/\\/[^\\s"'<>]+\\.m3u8[^\\s"'<>]*/);
                if (match && match[0]) {
                    hls = match[0];
                    break;
                }
            }
        }

        const ogTitle = document.querySelector('meta[property="og:title"]')?.content;
        const h4 = document.querySelector('h4')?.textContent?.trim();
        const title = ogTitle || h4 || document.title || '';

        const ogImage = document.querySelector('meta[property="og:image"]')?.content || '';

        // 女优：.video-info .models 里每个 a.model 是一个头像，没有头像图时只显示名字第一个字，
        // 完整名字在 data-original-title（悬浮提示）里
        const modelEls = document.querySelectorAll('.video-info .models a.model, .models a.model');
        const models = Array.from(new Set(Array.from(modelEls).map(el => {
            const tip = el.querySelector('[data-original-title]');
            const img = el.querySelector('img');
            return ((tip && tip.getAttribute('data-original-title')) || el.getAttribute('title')
                || (img && (img.getAttribute('title') || img.alt)) || el.textContent || '').trim();
        }).filter(Boolean)));

        // 标签：视频信息区 h5.tags 里的分类（中文字幕、角色劇情…）和标签；不要导航菜单里的「按主題」
        const tagEls = document.querySelectorAll('.video-info h5.tags a, .video-info .tags a');
        const tags = Array.from(new Set(Array.from(tagEls).map(el => el.textContent.trim()).filter(Boolean)));

        const related = [];
        const relatedItems = document.querySelectorAll('.video-img-box');
        for (let i = 0; i < relatedItems.length; i++) {
            const item = relatedItems[i];
            const a = Array.from(item.querySelectorAll('a[href]')).find(link => /\\/videos\\/[^\\/]+/.test(link.href || ''));
            if (!a) continue;
            const href = a.href || '';
            const m = href.match(/\\/videos\\/([^\\/]+)\\/?/);
            const id = m ? m[1] : '';
            if (!id) continue;

            const img = item.querySelector('img');
            const cover = img ? (img.getAttribute('data-src') || img.src || '') : '';
            const tEl = item.querySelector('.title, h6');
            const t = tEl ? tEl.textContent.trim() : '';
            const dEl = item.querySelector('.label, .duration');
            const d = dEl ? dEl.textContent.trim() : '';
            const vEl = item.querySelector('.sub-title');
            const vCount = vEl ? (vEl.textContent.trim().split(/\\s+/)[0] || '') : '';
            const v = /^[0-9.,KkMm万]+$/.test(vCount) ? vCount + ' 次观看' : '';

            if (t && id) {
                related.push({
                    id: id,
                    title: t,
                    url: href,
                    coverUrl: cover,
                    duration: d,
                    views: v
                });
            }
        }

        return JSON.stringify({
            hlsUrl: hls,
            title: title,
            coverUrl: ogImage,
            models: models,
            tags: tags,
            related: related
        });
    })()
    """
}

// MARK: - WKNavigationDelegate

extension JableClient: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.inspectAndHandlePage(afterLoad: true)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.navigationFailed(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.navigationFailed(error) }
    }

    private func navigationFailed(_ error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        // 用户在验证页里操作时页面出错：留着验证页让他刷新重试，不直接判失败
        guard loadingWebPage, let id = currentTask?.id, challengeController == nil else { return }
        complete(id, with: .failure(JableError.network(error)))
    }
}

// MARK: - 安全验证页（UIKit）

/// 显示后台那张网页，让用户自己完成 Cloudflare 验证。验证通过、页面跳转后由 JableClient 关掉。
final class JableChallengeViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private let webView: WKWebView
    private let onCancel: () -> Void

    init(webView: WKWebView, onCancel: @escaping () -> Void) {
        self.webView = webView
        self.onCancel = onCancel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "安全验证"
        view.backgroundColor = .systemBackground
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.dismiss(animated: true, completion: self.onCancel)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .refresh, primaryAction: UIAction { [weak self] _ in
            self?.webView.reload()
        })
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 网页还要留给后台继续加载用：从验证页上拿下来，恢复成后台时的大小
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
    }

    /// 下拉关掉验证页 = 取消
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onCancel()
    }
}

// MARK: - 页面骨架就绪

extension JableClient: WKScriptMessageHandler {
    /// DOMContentLoaded：列表和播放地址已经在页面里了，马上提取，不等图片、广告加载完
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in self.inspectAndHandlePage(afterLoad: true) }
    }
}
