import MembranaAdWallSDK
import UIKit
import WebKit

final class WebArticleViewController: UIViewController, WKNavigationDelegate, MembranaAdWallDelegate {
    // Publishers replace this with their own original article URL, without a #goog_rewarded fragment.
    private let articleURL = URL(string: "https://en.membrana.media/blog/adwall-in-action-unlocking-new-revenue-streams-for-publishers")!
    private let adWall: MembranaAdWall
    private let webView = WKWebView()
    private let retryButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private var heightConstraint: NSLayoutConstraint!
    private var contentSizeObservation: NSKeyValueObservation?
    private var activeObserver: NSObjectProtocol?
    private var startTask: Task<Void, Never>?
    private var isReady = false
    private var navigationFinished = false
    private var measuring = false
    private var navigationGeneration = 0
    private var gateAttempted = false
    private var recoveryAttempts: [Date] = []

    init(adWall: MembranaAdWall) {
        self.adWall = adWall
        super.init(nibName: nil, bundle: nil)
        title = "Web article"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        // Publisher integration step 3: constrain the native intro and the content-sized web view.
        configureArticle()
        webView.navigationDelegate = self
        contentSizeObservation = webView.scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.measureAndGateIfVisible() }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.measureAndGateIfVisible() }
        loadOriginalArticle()
        let adWall = adWall
        startTask = Task { @MainActor [weak self] in
            do {
                // Steps 1–2 live at the application root; start() also waits for that startup here.
                try await adWall.start()
                guard !Task.isCancelled, let self else { return }
                isReady = true
                measureAndGateIfVisible()
            } catch {
                self?.gateAttempted = true
                self?.demoSetPrompt("Ads are currently unavailable")
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        measureAndGateIfVisible()
    }

    deinit {
        startTask?.cancel()
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    private func configureArticle() {
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)
        let headline = label("Membrana Media: the future of publishing", style: .title1)
        let lead = label("Read the introduction here, then unlock the web article below. The article recovers if WebKit stops its content process.", style: .body)
        statusLabel.numberOfLines = 0
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        retryButton.setTitle("Reload article", for: .normal)
        retryButton.addTarget(self, action: #selector(retryArticle), for: .touchUpInside)
        retryButton.accessibilityIdentifier = "web-article.reload"
        webView.scrollView.isScrollEnabled = false
        webView.accessibilityIdentifier = "web-article.content"
        // Give responsive pages a usable initial viewport before following their content height.
        heightConstraint = webView.heightAnchor.constraint(equalToConstant: 600)
        heightConstraint.isActive = true
        let stack = UIStackView(arrangedSubviews: [headline, lead, statusLabel, retryButton, webView])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 16
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 20, left: 24, bottom: 48, right: 24)
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])
    }

    private func label(_ text: String, style: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    private func loadOriginalArticle() {
        navigationItem.rightBarButtonItem = nil
        navigationFinished = false
        navigationGeneration += 1
        retryButton.isHidden = true
        statusLabel.text = "Loading article…"
        statusLabel.isHidden = false
        webView.load(URLRequest(url: articleURL))
    }

    @objc private func retryArticle() {
        recoveryAttempts.removeAll()
        loadOriginalArticle()
    }

    private func measureAndGateIfVisible() {
        guard webView.window != nil, presentedViewController == nil,
              UIApplication.shared.applicationState == .active, navigationFinished, !measuring else { return }
        measuring = true
        let generation = navigationGeneration
        webView.evaluateJavaScript("document.body ? Math.ceil(document.body.scrollHeight) : 0") { [weak self] result, _ in
            guard let self else { return }
            measuring = false
            guard generation == navigationGeneration, navigationFinished, webView.window != nil,
                  presentedViewController == nil, UIApplication.shared.applicationState == .active,
                  let number = result as? NSNumber else { return }
            let measured = CGFloat(number.doubleValue)
            guard measured.isFinite, measured > 100 else { return }
            let height = min(30_000, measured) // Bound viewport-height (vh) feedback.
            if abs(heightConstraint.constant - height) > 1 {
                heightConstraint.constant = height
                view.layoutIfNeeded()
            }
            guard isReady, !gateAttempted else { return }
            gateAttempted = true
            // Publisher integration step 4: gate only after successful navigation and DOM measurement.
            adWall.gate(webView, in: self, delegate: self)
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
        statusLabel.isHidden = true
        retryButton.isHidden = true
        debugLog("Navigation finished")
        measureAndGateIfVisible()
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
        // HTML-string alternative: retain the source and its base URL per web view, then use
        // webView.loadHTMLString(articleHTML, baseURL: articleBaseURL)
        // WKUserScripts remain in webView.configuration and run again on that new document.
        // Never reload(): History API / infinite-scroll pages may have changed their current URL.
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
        // Keep recovery reachable even when the reader is at the bottom of a long article.
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Reload article", style: .plain, target: self, action: #selector(retryArticle)
        )
        statusLabel.text = message
        statusLabel.isHidden = false
        retryButton.isHidden = false
    }

    private func debugLog(_ event: String) {
        #if DEBUG
        print("[Web article] \(event); attached=\(webView.window != nil); height=\(webView.scrollView.contentSize.height)")
        #endif
    }

    func adWallDidUnlockContent(_ adWall: MembranaAdWall) {
        // Publisher integration step 5: preserve access across every later recovery navigation.
        // A reward can arrive before the ad closes. Do not resize or inject into WebKit here.
        gateAttempted = true
        demoSetPrompt("Content unlocked")
    }

    func adWall(_ adWall: MembranaAdWall, contentUnavailableWithReason reason: MembranaAdWallUnavailableReason) {
        gateAttempted = true
        demoSetPrompt("No wall available; publisher fallback applied")
    }

    func adWall(_ adWall: MembranaAdWall, didFailWithError error: NSError) {
        gateAttempted = true
        demoSetPrompt("Ad error; publisher fallback applied")
    }
}
