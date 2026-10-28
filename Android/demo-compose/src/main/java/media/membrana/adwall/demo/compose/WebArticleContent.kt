package media.membrana.adwall.demo.compose

import android.annotation.SuppressLint
import androidx.annotation.RequiresApi
import android.content.Context
import android.graphics.Bitmap
import android.os.SystemClock
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.net.http.SslError
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import kotlin.math.ceil

internal enum class WebArticleStatus { LOADING, READY, FAILED, RECOVERY_PAUSED }

/** App-owned browser; this stable host survives replacement of an unusable WebView. */
@SuppressLint("ViewConstructor") // Code-driven sample with screen-owned callbacks; never inflated from XML.
internal class WebArticleContent(
    context: Context,
    private val onReady: () -> Unit,
    private val onStatus: (WebArticleStatus) -> Unit,
    private val onHeight: ((Int) -> Unit)? = null,
    private val retainedHtml: String? = null,
) : FrameLayout(context) {
    companion object {
        // Publishers replace this with their own original article URL.
        const val ARTICLE_URL = "https://en.membrana.media/blog/adwall-in-action-unlocking-new-revenue-streams-for-publishers"
        private const val ARTICLE_BASE_URL = "https://en.membrana.media/"
    }

    var currentWebView: WebView? = null
        private set
    private var foreground = false
    private var disposed = false
    private var navigationFinished = false
    private var navigationFailed = false
    private var measuring = false
    private var documentGeneration = 0
    private val recoveryAttempts = mutableListOf<Long>()
    private val measure = object : Runnable {
        override fun run() {
            measureIfVisible()
            if (foreground && !disposed) postDelayed(this, 500)
        }
    }

    init { loadOriginalArticle() }

    fun setForeground(visible: Boolean) {
        foreground = visible
        removeCallbacks(measure)
        if (visible && !disposed) post(measure)
    }

    fun retry() {
        recoveryAttempts.clear()
        loadOriginalArticle()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun loadOriginalArticle() {
        if (disposed) return
        navigationFinished = false
        navigationFailed = false
        documentGeneration++
        measuring = false
        onStatus(WebArticleStatus.LOADING)
        val browser = currentWebView ?: object : WebView(context) {
            override fun onTouchEvent(event: MotionEvent): Boolean {
                parent?.requestDisallowInterceptTouchEvent(false)
                if (event.actionMasked == MotionEvent.ACTION_MOVE) return false
                return super.onTouchEvent(event) // WebView retains native tap and accessibility handling.
            }
            override fun performClick(): Boolean = super.performClick()
        }.also { web ->
            currentWebView = web
            web.settings.javaScriptEnabled = true // The publisher article uses responsive scripts.
            web.settings.domStorageEnabled = true
            web.settings.allowFileAccess = false
            web.settings.allowContentAccess = false
            web.isVerticalScrollBarEnabled = false
            web.isHorizontalScrollBarEnabled = false
            web.isNestedScrollingEnabled = false
            web.overScrollMode = View.OVER_SCROLL_NEVER
            web.webViewClient = client
            addView(web, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        }
        // API/HTML alternative: retain the HTML and its matching base URL on this article host.
        // Recreate settings and CSS/JS injection for every replacement, then use
        // browser.loadDataWithBaseURL(articleBaseUrl, articleHtml, "text/html", "UTF-8", null).
        // Never reload(): the page may have rewritten its current URL using the History API.
        if (retainedHtml == null) browser.loadUrl(ARTICLE_URL)
        else browser.loadDataWithBaseURL(ARTICLE_BASE_URL, retainedHtml, "text/html", "UTF-8", null)
    }

    private val client: WebViewClient
        get() = object : WebViewClient() {
            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                if (view !== currentWebView || disposed) return
                navigationFinished = false
                navigationFailed = false
                documentGeneration++
                measuring = false
                onStatus(WebArticleStatus.LOADING)
            }

            override fun onPageFinished(view: WebView, url: String?) {
                if (view !== currentWebView || disposed || navigationFailed) return
                navigationFinished = true
                onStatus(WebArticleStatus.READY)
                debugLog("Navigation finished")
                measureIfVisible()
            }

            override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
                handler.cancel() // Never bypass certificate validation, including in these examples.
                if (error.url == view.url || error.url == ARTICLE_URL) failNavigation(view)
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) failNavigation(view)
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
                if (request.isForMainFrame) failNavigation(view)
            }

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                request.url.scheme !in listOf("https", "http")

            @RequiresApi(26)
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (view !== currentWebView) return true
                debugLog("Renderer terminated; crashed=${detail.didCrash()}")
                navigationFinished = false
                documentGeneration++
                measuring = false
                currentWebView = null
                removeView(view)
                view.destroy() // A dead Android WebView cannot be reused, even with loadUrl().
                if (disposed) return true
                val now = SystemClock.elapsedRealtime()
                recoveryAttempts.removeAll { now - it >= 60_000 }
                if (recoveryAttempts.size >= 2) {
                    onStatus(WebArticleStatus.RECOVERY_PAUSED)
                } else {
                    recoveryAttempts += now
                    debugLog("Recovery attempt ${recoveryAttempts.size}")
                    // HTML-string alternative: keep each article's HTML + base URL on its host,
                    // then loadDataWithBaseURL on the replacement and reapply CSS/JS when visible.
                    post { if (!disposed) loadOriginalArticle() }
                }
                return true // This app handled cleanup and recovery for this specific WebView.
            }
        }

    private fun failNavigation(view: WebView) {
        if (view !== currentWebView || disposed) return
        navigationFailed = true
        navigationFinished = false
        onStatus(WebArticleStatus.FAILED)
    }

    private fun measureIfVisible() {
        val browser = currentWebView ?: return
        if (!foreground || !hasWindowFocus() || !isAttachedToWindow || !isShown || measuring ||
            windowVisibility != View.VISIBLE || !navigationFinished || navigationFailed) return
        measuring = true
        val generation = documentGeneration
        browser.evaluateJavascript("document.body ? Math.ceil(document.body.scrollHeight) : 0") { result ->
            if (disposed || browser !== currentWebView || generation != documentGeneration) return@evaluateJavascript
            measuring = false
            if (!foreground || !hasWindowFocus() || !isAttachedToWindow || !navigationFinished || navigationFailed) return@evaluateJavascript
            val measured = result.toDoubleOrNull() ?: return@evaluateJavascript
            if (!measured.isFinite() || measured <= 100) return@evaluateJavascript
            val density = resources.displayMetrics.density
            val bounded = ceil(measured * density).toInt().coerceAtMost((30_000 * density).toInt())
            if (onHeight != null) onHeight.invoke(bounded)
            else if (layoutParams.height != bounded) layoutParams = layoutParams.apply { height = bounded }
            post { if (!disposed && navigationFinished && foreground && hasWindowFocus()) onReady() }
        }
    }

    fun dispose() {
        disposed = true
        foreground = false
        removeCallbacks(measure)
        currentWebView?.let { removeView(it); it.destroy() }
        currentWebView = null
    }

    private fun debugLog(event: String) {
        if (BuildConfig.DEBUG) {
            Log.d("WebArticle", "$event; attached=$isAttachedToWindow; focused=${hasWindowFocus()}; height=${currentWebView?.contentHeight ?: 0}")
        }
    }
}
