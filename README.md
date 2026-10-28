# MembranaAdWall examples

This repository contains customer-facing iOS and Android integrations for MembranaAdWall SDK. Each
platform owns a top-level directory: `iOS/` and `Android/`.

## iOS

1. Open `iOS/MembranaAdWallDemo.xcodeproj`.
2. Select the `DemoUIKit`, `DemoSwiftUI`, or `DemoObjC` scheme. The matching folder beside the project owns that target's models and sample content.

Each example is commented as publisher integration steps 1-5, from creating the SDK instance
through granting access in the unlock callback. Follow them in order to see the whole flow.

The apps request the live `membrana-media-demo` settings. A second Membrana-owned example App ID,
`membrana-media-demo-rewarded-only`, is available for a wall whose only way past the gate is the
rewarded ad; each example carries it as a commented line beside the active one, so switching is a
one-line edit. Publishers replace both with the App ID supplied for their application. Settings
content, placement, and ad-unit selection remain SDK-owned.

Every example also carries a commented **test integration** block next to step 1. Uncommenting it
enables `enableIntegrationTesting`, which runs the SDK against Google's dedicated test ad units and
a capping ledger isolated from production, so no real inventory is requested and production capping
history is untouched. Remove or disable that call before shipping: it changes ad configuration and
capping behavior and suppresses analytics delivery by default.

`DemoUIKit` sets `adWall.logLevel = .debug` in Debug builds before calling `start()`. Run the app
from Xcode and filter the debug console for the `media.membrana.adwall.sdk` subsystem to inspect
settings requests, retries, capping, ad preloading, and presentation activity. The SDK defaults to
`.error`; publishers should enable broader logging only when they intentionally need diagnostics.

The host application must finish its privacy and consent flow before calling `start()`.
MembranaAdWall does not display consent UI or own consent state.

The example plists are intentionally not production templates. The demos do not request App
Tracking Transparency, so they omit `NSUserTrackingUsageDescription`; a publisher must add that
description if its own consent flow requests tracking, and keep every declaration aligned with the
app's actual GMA and mediation setup.

Each example does ship Google's `SKAdNetworkItems` list so it can be copied as a starting point.
Google maintains the canonical list and adds buyers to it over time, so re-check it against
[Prepare privacy strategies](https://developers.google.com/ad-manager/mobile-ads-sdk/ios/privacy/strategies) when you update Google Mobile Ads rather than trusting the
copy committed here.

The `iOS/` sources and committed Xcode project are synchronized from the private SDK repository. The project resolves MembranaAdWall SDK from [`notsy-bv/adwall_mobile_sdk_ios_resources`](https://github.com/notsy-bv/adwall_mobile_sdk_ios_resources). The iOS synchronization leaves Android example directories untouched.

The **Web article** scenario in all three iOS apps places a native introduction above a
content-sized, non-scrolling `WKWebView`, then gates the web view after its first successful load.
It demonstrates recovery from web content process termination by loading the original Membrana Media
article URL, a limit of two automatic attempts per minute, a visible **Reload article** fallback
for termination or navigation failure, and height measurement after navigation and content changes.
The samples include a commented retained-HTML/base-URL recovery alternative beside the URL path.
Height comes from `document.body.scrollHeight`; a feed must own source and recovery per web view.
Unlock is preserved across recovery; the wall is requested at most once per screen. Reward callbacks
can precede ad dismissal, so web layout work waits until the view is visible again.

## Android

1. Open the `Android/` folder in Android Studio. It is one Gradle project that resolves
   MembranaAdWall SDK from Maven Central.
2. Run `demo-views` (Android Views in Kotlin, with a Java callback bridge) or `demo-compose`
   (Jetpack Compose). Each module owns its own content and UI.

Each example offers a whole-page, a partial-page, a branded wall, and a **Web article** scenario,
and is commented as publisher integration steps 1-5 in `DemoApplication.kt` and the article screen, from creating the SDK instance
through granting access in the unlock callback.

The Web article scenario uses the same Membrana Media URL as iOS. It demonstrates a native intro,
a content-sized WebView, one partial gate, bounded renderer recovery (API 26+), and visible manual
retry. Android replaces an unusable WebView inside a stable protected container; the access decision
survives recovery. The Views app uses its Java bridge; Compose uses AndroidView with AdWallGate.
Their recovery code also shows a retained-HTML/base-URL alternative; each feed item owns its source.

As on iOS, the apps request the live `membrana-media-demo` settings, and `DemoApplication.kt`
carries `membrana-media-demo-rewarded-only` as a commented alternative, so switching is a one-line
edit. Each `AndroidManifest.xml` declares Google's sample Google Mobile Ads application ID.
Publishers replace both the App ID and the Google Mobile Ads application ID with the ones supplied
for their application.

`DemoApplication.kt` also carries a commented **test integration** call. Uncommenting it enables
`enableIntegrationTesting()` before `start()`, with Google's test ad units and a capping ledger
isolated from production; it works only in a debuggable build. Remove or disable it before shipping.
As on iOS, the host application must finish its privacy and consent flow before calling `start()`.

The examples use `media.membrana:adwall-sdk`, built on the Google Mobile Ads SDK
(`play-services-ads`). To run them on GMA Next-Gen, replace that line with the commented
`media.membrana:adwall-sdk-nextgen` line in each module's `build.gradle.kts`; the app code stays the
same.

[`Android/README.md`](Android/README.md) is the Android SDK guide: installation, manifest setup,
gating from Views, Compose, and Java, callbacks, consent changes, privacy, and integration testing.

The `Android/` project is synchronized from the private Android SDK repository after each Maven
Central release. The Android synchronization leaves `iOS/` and this README untouched.
