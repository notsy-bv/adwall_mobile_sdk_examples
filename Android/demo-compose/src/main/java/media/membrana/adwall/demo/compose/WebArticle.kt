package media.membrana.adwall.demo.compose

import android.view.ViewGroup
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.findViewTreeLifecycleOwner
import kotlinx.coroutines.CancellationException
import media.membrana.adwall.*
import media.membrana.adwall.compose.AdWallGate

@Composable
internal fun WebArticle(adWall: AdWall, onStatus: (String) -> Unit) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val lifecycle = LocalView.current.findViewTreeLifecycleOwner()?.lifecycle
    var pageStatus by remember { mutableStateOf(WebArticleStatus.LOADING) }
    var heightPixels by remember { mutableIntStateOf(with(density) { 600.dp.roundToPx() }) }
    var pageReady by remember { mutableStateOf(false) }
    var sdkReady by remember { mutableStateOf(false) }
    var gateInstalled by remember { mutableStateOf(false) }
    var gateRequested by rememberSaveable { mutableStateOf(false) }
    var accessResolved by rememberSaveable { mutableStateOf(false) }
    val latestStatus by rememberUpdatedState(onStatus)
    val browser = remember(context) {
        WebArticleContent(context,
            onReady = { pageReady = true },
            onStatus = { pageStatus = it; if (it != WebArticleStatus.READY) pageReady = false },
            onHeight = { heightPixels = it },
        )
    }
    DisposableEffect(browser, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> browser.setForeground(true)
                Lifecycle.Event.ON_PAUSE -> browser.setForeground(false)
                else -> Unit
            }
        }
        lifecycle?.addObserver(observer)
        browser.setForeground(lifecycle?.currentState?.isAtLeast(Lifecycle.State.RESUMED) == true)
        onDispose { lifecycle?.removeObserver(observer); browser.dispose() }
    }
    LaunchedEffect(adWall) {
        // Publisher steps 1–2: the app root owns the instance; await its shared startup here.
        try { adWall.start(); sdkReady = true }
        catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { accessResolved = true; latestStatus("Ads are currently unavailable") }
    }
    LaunchedEffect(sdkReady, pageReady, pageStatus) {
        // A recreated Activity reconnects the already-gated logical screen promptly, while a
        // first visit still waits for navigation and measurement. Recovery keeps this branch alive.
        if (sdkReady && !accessResolved && (gateRequested || (pageReady && pageStatus == WebArticleStatus.READY))) {
            gateInstalled = true
            gateRequested = true
        }
    }
    val listener = remember {
        object : AdWallListener {
            override fun onContentUnlocked(adWall: AdWall) {
                // Publisher step 5: reward can arrive before dismissal. Do not resize or inject here.
                accessResolved = true
                latestStatus("Content unlocked")
            }
            override fun onContentUnavailable(adWall: AdWall, reason: AdWallUnavailableReason) {
                accessResolved = true
                latestStatus("Content available")
            }
            override fun onFailure(adWall: AdWall, error: AdWallException) {
                accessResolved = true
                latestStatus("Ads are currently unavailable")
            }
        }
    }
    Column(Modifier.fillMaxSize()) {
        when (pageStatus) {
            WebArticleStatus.LOADING -> Text("Loading article…", Modifier.padding(horizontal = 24.dp))
            WebArticleStatus.FAILED, WebArticleStatus.RECOVERY_PAUSED -> {
                Text(if (pageStatus == WebArticleStatus.FAILED) "Unable to load the article. Try again."
                    else "Automatic recovery paused. Reload the article to try again.", Modifier.padding(horizontal = 24.dp))
                Button(onClick = browser::retry, modifier = Modifier.padding(horizontal = 24.dp)) { Text("Reload article") }
            }
            WebArticleStatus.READY -> Unit
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState(), enabled = !gateInstalled || accessResolved)
            .padding(horizontal = 24.dp, vertical = 20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text("Membrana Media: the future of publishing", style = MaterialTheme.typography.headlineLarge)
            Text("Read the introduction here, then unlock the web article below. The article recovers if WebView stops its content process.")
            // Publisher step 3: the native introduction stays outside the protected web region.
            val webContent: @Composable () -> Unit = {
                AndroidView(factory = {
                    // Applying the gate transfers this same browser to its protected Compose host.
                    (browser.parent as? ViewGroup)?.removeView(browser)
                    browser
                }, modifier = Modifier.fillMaxWidth().height(with(density) { heightPixels.toDp() }))
            }
            // Step 4: add the gate once, then keep this branch and host through every recovery/unlock.
            if (gateInstalled) AdWallGate(adWall, listener = listener, content = webContent)
            else webContent()
            Spacer(Modifier.height(28.dp))
        }
    }
}
