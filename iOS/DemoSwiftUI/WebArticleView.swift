import MembranaAdWallSDK
import SwiftUI
import WebKit

struct WebArticleView: View {
    @ObservedObject var model: SwiftUIDemoModel
    @StateObject private var article = WebArticleModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Membrana Media: the future of publishing").font(.title.bold())
                Text("Read the introduction here, then unlock the web article below. The article recovers if WebKit stops its content process.")
                if let status = article.status { Text(status).font(.footnote) }
                if article.needsRetry {
                    Button("Reload article") { article.retry() }
                }
                // Publisher integration step 3: the native intro stays outside the protected view.
                WebArticleContent(article: article)
                    .frame(height: article.height)
                    .overlay {
                        if article.gateInstalled {
                            // Publisher integration step 4: this overlay has the web view's bounds.
                            // Keep its identity after unlock/reload so it can never install twice.
                            Color.clear.membranaAdWallGate(using: model.adWall, delegate: article)
                        }
                    }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 48)
        }
        .toolbar {
            if article.needsRetry {
                Button("Reload article") { article.retry() }
            }
        }
        .navigationTitle("Web article")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { article.setSDKReady(model.isReady) }
        .onChange(of: model.isReady) { article.setSDKReady($0) }
    }
}

private struct WebArticleContent: UIViewRepresentable {
    let article: WebArticleModel

    func makeUIView(context: Context) -> ArticleWebView { article.webView }
    func updateUIView(_ uiView: ArticleWebView, context: Context) {}
}

private final class ArticleWebView: WKWebView {
    var attachmentChanged: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        DispatchQueue.main.async { [weak self] in self?.attachmentChanged?() }
    }
}

@MainActor
private final class WebArticleModel: NSObject, ObservableObject, WKNavigationDelegate, MembranaAdWallDelegate {
    // Publishers replace this with their own original article URL, without a #goog_rewarded fragment.
    private let articleURL = URL(string: "https://en.membrana.media/blog/adwall-in-action-unlocking-new-revenue-streams-for-publishers")!
    let webView = ArticleWebView()
    // A usable initial viewport lets responsive/lazy page content lay out before measurement.
    @Published var height: CGFloat = 600
    @Published var status: String? = "Loading article…"
    @Published var needsRetry = false
    @Published private(set) var gateInstalled = false
    private var gateResolved = false
    private var isSDKReady = false
    private var navigationFinished = false
    private var measuring = false
    private var navigationGeneration = 0
    private var recoveryAttempts: [Date] = []
    private var contentSizeObservation: NSKeyValueObservation?
    private var activeObserver: NSObjectProtocol?

    override init() {
        super.init()
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = self
        webView.attachmentChanged = { [weak self] in self?.measureIfVisible() }
        contentSizeObservation = webView.scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.measureIfVisible() }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.measureIfVisible() }
        }
        loadOriginalArticle()
    }

    deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    func setSDKReady(_ ready: Bool) {
        // Publisher integration steps 1–2 live at the app root; await its shared SDK startup.
        isSDKReady = ready
        measureIfVisible()
    }

    private func loadOriginalArticle() {
        navigationFinished = false
        navigationGeneration += 1
        needsRetry = false
        status = "Loading article…"
        webView.load(URLRequest(url: articleURL))
    }

    func retry() {
        recoveryAttempts.removeAll()
        loadOriginalArticle()
    }

    private func measureIfVisible() {
        guard webView.window != nil, UIApplication.shared.applicationState == .active,
              navigationFinished, !measuring else { return }
        measuring = true
        let generation = navigationGeneration
        webView.evaluateJavaScript("document.body ? Math.ceil(document.body.scrollHeight) : 0") { [weak self] result, _ in
            guard let self else { return }
            measuring = false
            guard generation == navigationGeneration, navigationFinished, webView.window != nil,
                  UIApplication.shared.applicationState == .active, let number = result as? NSNumber else { return }
            let measured = CGFloat(number.doubleValue)
            guard measured.isFinite, measured > 100 else { return }
            let boundedHeight = min(30_000, measured) // Bound vh-based growth feedback.
            if abs(height - boundedHeight) > 1 { height = boundedHeight }
            if isSDKReady, !gateInstalled, !gateResolved { gateInstalled = true }
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationGeneration += 1
        navigationFinished = false
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        let status = (navigationResponse.response as? HTTPURLResponse)?.statusCode ?? 200
        if navigationResponse.isForMainFrame, status >= 400 || !navigationResponse.canShowMIMEType {
            navigationFinished = false
            showRetry("Unable to load the article. Try again.")
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        navigationFinished = true
        status = nil
        needsRetry = false
        debugLog("Navigation finished")
        measureIfVisible()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navigationFinished = false
        debugLog("Web content process terminated")
        recoveryAttempts = recoveryAttempts.filter { Date().timeIntervalSince($0) < 60 }
        guard recoveryAttempts.count < 2 else {
            showRetry("Automatic recovery paused. Reload the article to try again.")
            return
        }
        recoveryAttempts.append(Date())
        debugLog("Recovery attempt \(recoveryAttempts.count)")
        // HTML-string alternative: keep source and base URL per web view, then call
        // webView.loadHTMLString(articleHTML, baseURL: articleBaseURL)
        // Its configured WKUserScripts run again automatically.
        // reload() could follow a URL rewritten by the page's History API instead.
        loadOriginalArticle()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error)
    }

    private func navigationFailed(_ error: Error) {
        let failure = error as NSError
        guard failure.domain != NSURLErrorDomain || failure.code != NSURLErrorCancelled else { return }
        navigationFinished = false
        showRetry("Unable to load the article. Try again.")
    }

    private func showRetry(_ message: String) {
        status = message
        needsRetry = true
    }

    private func debugLog(_ event: String) {
        #if DEBUG
        print("[Web article] \(event); attached=\(webView.window != nil); height=\(webView.scrollView.contentSize.height)")
        #endif
    }

    func adWallDidUnlockContent(_ adWall: MembranaAdWall) {
        // Publisher integration step 5: a reward may arrive while the ad is still on screen.
        // Only preserve access here; measurement waits for window attachment/foreground reentry.
        gateResolved = true
    }

    func adWall(_ adWall: MembranaAdWall, contentUnavailableWithReason reason: MembranaAdWallUnavailableReason) {
        gateResolved = true
    }

    func adWall(_ adWall: MembranaAdWall, didFailWithError error: NSError) {
        gateResolved = true
    }
}
