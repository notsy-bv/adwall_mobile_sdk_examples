package media.membrana.adwall.demo.views

import android.os.Bundle
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.doOnPreDraw
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.google.android.material.textview.MaterialTextView
import media.membrana.adwall.*

class WebArticleActivity : AppCompatActivity(), AdWallListener {
    private val adWall get() = (application as DemoApplication).adWall
    private lateinit var browser: WebArticleContent
    private lateinit var statusLabel: MaterialTextView
    private lateinit var retryButton: Button
    private var sdkReady = false
    private var gateAttempted = false
    private var reconnectingGate = false
    private var accessResolved = false
    private var pageStatus = WebArticleStatus.LOADING

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        accessResolved = savedInstanceState?.getBoolean("web.article.accessResolved") ?: false
        reconnectingGate = savedInstanceState?.getBoolean("web.article.gateRequested") == true && !accessResolved
        title = "Web article"
        supportActionBar?.setDisplayHomeAsUpEnabled(true)
        val root = FrameLayout(this)
        ViewCompat.setOnApplyWindowInsetsListener(root) { view, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsetsCompat.CONSUMED
        }
        val screen = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        statusLabel = label("Loading article…", 14)
        retryButton = Button(this).apply {
            text = "Reload article"
            visibility = View.GONE
            setOnClickListener { browser.retry() }
        }
        // Keep the failure message and retry outside the scrollable article, always reachable.
        screen.addView(statusLabel)
        screen.addView(retryButton)
        val article = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(20), dp(24), dp(48))
            addView(label("Membrana Media: the future of publishing", 30))
            addView(label("Read the introduction here, then unlock the web article below. The article recovers if WebView stops its content process.", 18))
        }
        // Publisher integration step 3: keep a stable protected host around the replaceable WebView.
        browser = WebArticleContent(this, ::gateIfReady, ::showPageStatus)
        article.addView(browser, LinearLayout.LayoutParams(-1, dp(600)))
        screen.addView(ScrollView(this).apply { addView(article) }, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(screen, FrameLayout.LayoutParams(-1, -1))
        setContentView(root)
        // Steps 1–2 are owned by DemoApplication. This waits for that shared startup.
        JavaGateBridge.start(adWall) { error ->
            if (isDestroyed || isFinishing) return@start
            if (error == null) {
                sdkReady = true
                reconnectGateAfterRecreation()
            }
            else accessResolved = true // This example leaves the publisher article available.
        }
    }

    private fun reconnectGateAfterRecreation() {
        // This logical screen already loaded and gated before rotation. Reattach its existing
        // SDK flow promptly; a slow network reload must not consume the continuation window.
        if (reconnectingGate && !accessResolved) browser.doOnPreDraw { gateIfReady() }
    }

    private fun gateIfReady() {
        if (!sdkReady || gateAttempted || accessResolved || isDestroyed || isFinishing) return
        gateAttempted = true
        // Publisher integration step 4: gate once after successful navigation and measurement.
        JavaGateBridge.gate(adWall, browser, this, this, null)
    }

    private fun showPageStatus(status: WebArticleStatus) {
        pageStatus = status
        statusLabel.text = when (status) {
            WebArticleStatus.LOADING -> "Loading article…"
            WebArticleStatus.FAILED -> "Unable to load the article. Try again."
            WebArticleStatus.RECOVERY_PAUSED -> "Automatic recovery paused. Reload the article to try again."
            WebArticleStatus.READY -> ""
        }
        statusLabel.visibility = if (status == WebArticleStatus.READY) View.GONE else View.VISIBLE
        retryButton.visibility = if (canRetry()) View.VISIBLE else View.GONE
        invalidateOptionsMenu()
    }

    private fun canRetry() = pageStatus == WebArticleStatus.FAILED || pageStatus == WebArticleStatus.RECOVERY_PAUSED

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menu.add("Reload article").apply {
            isVisible = canRetry()
            setShowAsAction(MenuItem.SHOW_AS_ACTION_IF_ROOM)
            setOnMenuItemClickListener { browser.retry(); true }
        }
        return true
    }

    override fun onResume() { super.onResume(); if (::browser.isInitialized) browser.setForeground(true) }
    override fun onPause() { if (::browser.isInitialized) browser.setForeground(false); super.onPause() }
    override fun onDestroy() { if (::browser.isInitialized) browser.dispose(); super.onDestroy() }
    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("web.article.accessResolved", accessResolved)
        outState.putBoolean("web.article.gateRequested", gateAttempted || reconnectingGate)
        super.onSaveInstanceState(outState)
    }
    override fun onSupportNavigateUp(): Boolean { finish(); return true }

    override fun onContentUnlocked(adWall: AdWall) {
        // Publisher integration step 5: the ad may still be up. Preserve access; do not touch WebView.
        accessResolved = true
        supportActionBar?.subtitle = "Content unlocked"
    }
    override fun onContentUnavailable(adWall: AdWall, reason: AdWallUnavailableReason) {
        accessResolved = true
        supportActionBar?.subtitle = "Content available"
    }
    override fun onFailure(adWall: AdWall, error: AdWallException) {
        accessResolved = true
        supportActionBar?.subtitle = "Ads are currently unavailable"
    }

    private fun label(value: String, size: Int) = MaterialTextView(this).apply {
        text = value
        textSize = size.toFloat()
        setPadding(0, dp(8), 0, dp(10))
    }
    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
}
