#import "WebArticleViewController.h"
#import <MembranaAdWallSDK/MembranaAdWallSDK-Swift.h>
#import <WebKit/WebKit.h>

// Publishers replace this with their own original article URL, without a #goog_rewarded fragment.
static NSString *const DemoArticleURL = @"https://en.membrana.media/blog/adwall-in-action-unlocking-new-revenue-streams-for-publishers";
static void *DemoWebContentSizeContext = &DemoWebContentSizeContext;

@interface WebArticleViewController () <WKNavigationDelegate, MBRAdWallDelegate>
@property (nonatomic, strong) MBRAdWall *adWall;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) NSLayoutConstraint *heightConstraint;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *retryButton;
@property (nonatomic, strong) NSMutableArray<NSDate *> *recoveryAttempts;
@property (nonatomic, assign) BOOL isReady;
@property (nonatomic, assign) BOOL navigationFinished;
@property (nonatomic, assign) BOOL measuring;
@property (nonatomic, assign) NSUInteger navigationGeneration;
@property (nonatomic, assign) BOOL gateAttempted;
@end

@implementation WebArticleViewController

- (instancetype)initWithAdWall:(MBRAdWall *)adWall {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _adWall = adWall;
        _recoveryAttempts = [NSMutableArray array];
        self.title = @"Web article";
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    // Publisher integration step 3: constrain the native intro and the content-sized web view.
    [self configureArticle];
    self.webView.navigationDelegate = self;
    [self.webView.scrollView addObserver:self forKeyPath:@"contentSize"
                                options:NSKeyValueObservingOptionNew context:DemoWebContentSizeContext];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(measureAndGateIfVisible)
                                              name:UIApplicationDidBecomeActiveNotification object:nil];
    [self loadOriginalArticle];
    __weak typeof(self) weakSelf = self;
    // Steps 1–2 live at the application root; start also waits for that shared startup here.
    [self.adWall startWithCompletion:^(NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) { return; }
        if (error) {
            self.gateAttempted = YES;
            self.navigationItem.prompt = @"Ads are currently unavailable";
            return;
        }
        self.isReady = YES;
        [self measureAndGateIfVisible];
    }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self measureAndGateIfVisible];
}

- (void)dealloc {
    [_webView.scrollView removeObserver:self forKeyPath:@"contentSize" context:DemoWebContentSizeContext];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)configureArticle {
    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:scrollView];
    UILabel *headline = [self label:@"Membrana Media: the future of publishing" style:UIFontTextStyleTitle1];
    UILabel *lead = [self label:@"Read the introduction here, then unlock the web article below. The article recovers if WebKit stops its content process." style:UIFontTextStyleBody];
    self.statusLabel = [self label:@"Loading article…" style:UIFontTextStyleFootnote];
    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryButton setTitle:@"Reload article" forState:UIControlStateNormal];
    self.retryButton.accessibilityIdentifier = @"web-article.reload";
    [self.retryButton addTarget:self action:@selector(retryArticle) forControlEvents:UIControlEventTouchUpInside];
    self.webView = [[WKWebView alloc] init];
    self.webView.scrollView.scrollEnabled = NO;
    self.webView.accessibilityIdentifier = @"web-article.content";
    // Responsive pages need a usable initial viewport before content-height measurement.
    self.heightConstraint = [self.webView.heightAnchor constraintEqualToConstant:600];
    self.heightConstraint.active = YES;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[headline, lead, self.statusLabel, self.retryButton, self.webView]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.layoutMarginsRelativeArrangement = YES;
    stack.layoutMargins = UIEdgeInsetsMake(20, 24, 48, 24);
    [scrollView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.widthAnchor]
    ]];
}

- (UILabel *)label:(NSString *)text style:(UIFontTextStyle)style {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    return label;
}

- (void)loadOriginalArticle {
    self.navigationItem.rightBarButtonItem = nil;
    self.navigationFinished = NO;
    self.navigationGeneration += 1;
    self.retryButton.hidden = YES;
    self.statusLabel.hidden = NO;
    self.statusLabel.text = @"Loading article…";
    [self.webView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:DemoArticleURL]]];
}

- (void)retryArticle {
    [self.recoveryAttempts removeAllObjects];
    [self loadOriginalArticle];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                       change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context != DemoWebContentSizeContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf measureAndGateIfVisible]; });
}

- (void)measureAndGateIfVisible {
    if (!self.webView.window || self.presentedViewController || !self.navigationFinished || self.measuring ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) { return; }
    self.measuring = YES;
    NSUInteger generation = self.navigationGeneration;
    __weak typeof(self) weakSelf = self;
    [self.webView evaluateJavaScript:@"document.body ? Math.ceil(document.body.scrollHeight) : 0"
                 completionHandler:^(id result, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) { return; }
        self.measuring = NO;
        if (generation != self.navigationGeneration || !self.navigationFinished || !self.webView.window ||
            self.presentedViewController || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
            ![result isKindOfClass:NSNumber.class]) { return; }
        CGFloat measured = [result doubleValue];
        if (!isfinite(measured) || measured <= 100) { return; }
        CGFloat height = MIN(30000, ceil(measured)); // Bound viewport-height feedback.
        if (fabs(self.heightConstraint.constant - height) > 1) {
            self.heightConstraint.constant = height;
            [self.view layoutIfNeeded];
        }
        if (!self.isReady || self.gateAttempted) { return; }
        self.gateAttempted = YES;
        // Publisher integration step 4: protect the successfully loaded, measured web region.
        [self.adWall gateView:self.webView in:self delegate:self];
    }];
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
    self.navigationGeneration += 1;
    self.navigationFinished = NO;
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)response
    decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler {
    NSInteger status = [response.response isKindOfClass:NSHTTPURLResponse.class]
        ? ((NSHTTPURLResponse *)response.response).statusCode : 200;
    if (response.isForMainFrame && (status >= 400 || !response.canShowMIMEType)) {
        self.navigationFinished = NO;
        [self showRetry:@"Unable to load the article. Try again."];
        decisionHandler(WKNavigationResponsePolicyCancel);
    } else {
        decisionHandler(WKNavigationResponsePolicyAllow);
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    self.navigationFinished = YES;
    self.statusLabel.hidden = YES;
    self.retryButton.hidden = YES;
    [self debugLog:@"Navigation finished"];
    [self measureAndGateIfVisible];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    self.navigationFinished = NO;
    [self debugLog:@"Web content process terminated"];
    NSDate *now = NSDate.date;
    NSIndexSet *expired = [self.recoveryAttempts indexesOfObjectsPassingTest:^BOOL(NSDate *date, NSUInteger index, BOOL *stop) {
        return [now timeIntervalSinceDate:date] >= 60;
    }];
    [self.recoveryAttempts removeObjectsAtIndexes:expired];
    if (self.recoveryAttempts.count >= 2) {
        [self showRetry:@"Automatic recovery paused. Reload the article to try again."];
        return;
    }
    [self.recoveryAttempts addObject:now];
    [self debugLog:[NSString stringWithFormat:@"Recovery attempt %lu", (unsigned long)self.recoveryAttempts.count]];
    // HTML-string alternative: retain source + base URL per web view, then call
    // [webView loadHTMLString:self.articleHTML baseURL:self.articleBaseURL];
    // Its WKUserScripts stay in the configuration and run again on the new document.
    // Never reload: the page may have rewritten its current URL using the History API.
    [self loadOriginalArticle];
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self navigationFailed:error];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self navigationFailed:error];
}

- (void)navigationFailed:(NSError *)error {
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) { return; }
    self.navigationFinished = NO;
    [self showRetry:@"Unable to load the article. Try again."];
}

- (void)showRetry:(NSString *)message {
    // Recovery must stay reachable even at the bottom of a long article.
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Reload article"
        style:UIBarButtonItemStylePlain target:self action:@selector(retryArticle)];
    self.statusLabel.text = message;
    self.statusLabel.hidden = NO;
    self.retryButton.hidden = NO;
}

- (void)debugLog:(NSString *)event {
#if DEBUG
    NSLog(@"[Web article] %@; attached=%d; height=%.0f", event, self.webView.window != nil, self.webView.scrollView.contentSize.height);
#endif
}

- (void)adWallDidUnlockContent:(MBRAdWall *)adWall {
    // Publisher integration step 5: preserve access across recovery. A reward can arrive before
    // dismissal, so defer resizing or script injection until the web view is visible again.
    self.gateAttempted = YES;
}

- (void)adWall:(MBRAdWall *)adWall contentUnavailableWithReason:(MBRUnavailableReason)reason {
    self.gateAttempted = YES;
}

- (void)adWall:(MBRAdWall *)adWall didFailWithError:(NSError *)error {
    self.gateAttempted = YES;
}

@end
