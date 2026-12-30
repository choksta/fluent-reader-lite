package me.hyliu.fluent_reader_lite

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.animation.AccelerateDecelerateInterpolator
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color as ComposeColor
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.abs

/** Passes the session arguments from Flutter's MainActivity to the native reader. */
object NativeArticleBridge {
    @JvmField var argsJson: String? = null
}

/**
 * Native (non-Flutter) article reader: the WebView draws directly to the screen
 * through the system compositor, like a regular Android browser. The bottom
 * controls are a floating liquid-glass capsule rendered with Kyant's Backdrop
 * library (the same effect family as the home tab bar); the top bar stays a
 * plain native rectangle. Both bars translate away on scroll.
 */
class NativeArticleActivity : ComponentActivity() {
    companion object {
        private const val CAPSULE_HEIGHT_DP = 50f
        private const val CAPSULE_BOTTOM_DP = 8f
        private const val CAPSULE_GAP_DP = 8f

        // Distance from the bottom edge to the top of the floating capsule,
        // plus the gap we keep between the publisher's pinned bottom bar and
        // the capsule. Also used as the publisher bar's upward shift.
        private const val CAPSULE_CLEARANCE_DP =
            CAPSULE_BOTTOM_DP + CAPSULE_HEIGHT_DP + CAPSULE_GAP_DP // 66

        // Extra breathing room for the article's last lines under the capsule.
        private const val CONTENT_BOTTOM_PAD_DP =
            CAPSULE_BOTTOM_DP + CAPSULE_HEIGHT_DP + 12f // 70
    }

    private lateinit var args: JSONObject
    private var dark = false

    private lateinit var root: FrameLayout
    private lateinit var webView: WebView
    private lateinit var topBar: LinearLayout
    private lateinit var segViews: List<TextView>

    private var target = 2
    private var openTarget = 2
    private var statusInset = 0
    private var navInset = 0
    private var hasRead by mutableStateOf(false)
    private var starred by mutableStateOf(false)
    private var pos: Double? = null
    private var rawPos: Double? = null
    private var action: String? = null
    private var barOffsetDp = 0f
    private val capsuleOffsetDp = mutableFloatStateOf(0f)
    private val navInsetPx = mutableIntStateOf(0)
    private val pageBarHeightDp = mutableFloatStateOf(0f)
    private var capsuleAnimator: ValueAnimator? = null
    private var animating = false
    private var rawHtmlCache: String? = null
    private var initialLoadStarted = false
    private var commentVisible by mutableStateOf(false)
    private var lightboxOpen = false
    private var commentText by mutableStateOf("0")

    private val density get() = resources.displayMetrics.density
    private fun dp(v: Int) = (v * density).toInt()

    private val fg: Int get() = if (dark) 0xFFF2F2F7.toInt() else 0xFF1C1C1E.toInt()
    private val fg2: Int get() = if (dark) 0xFF8E8E93.toInt() else 0xFF6E6E73.toInt()
    private val barBg: Int get() = if (dark) 0xFF141414.toInt() else 0xFFFFFFFF.toInt()

    /** How far the bars travel before they are completely off screen. */
    private fun hideExtentDp(): Float {
        val topBarDp = if (::topBar.isInitialized && topBar.height > 0) {
            topBar.height / density
        } else 0f
        val bottomDp = maxOf(navInset / density, pageBarHeightDp.floatValue)
        return maxOf(topBarDp, bottomDp + CAPSULE_CLEARANCE_DP, 48f)
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        val raw = NativeArticleBridge.argsJson
        if (raw == null) {
            finish()
            super.onCreate(savedInstanceState)
            return
        }
        args = try { JSONObject(raw) } catch (e: Exception) {
            finish(); super.onCreate(savedInstanceState); return
        }
        dark = args.optBoolean("dark", false)
        setTheme(if (dark) R.style.NativeArticleDark else R.style.NativeArticleLight)
        super.onCreate(savedInstanceState)

        openTarget = args.optInt("openTarget", 2)
        target = openTarget
        hasRead = args.optBoolean("hasRead", false)
        starred = args.optBoolean("starred", false)
        pos = if (args.isNull("readFraction")) null else args.optDouble("readFraction", 0.0)
        rawPos = if (args.isNull("rawFraction")) null else args.optDouble("rawFraction", 0.0)
        if (pos == 0.0) pos = null
        if (rawPos == 0.0) rawPos = null

        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        run {
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
        }
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !dark
            isAppearanceLightNavigationBars = !dark
        }

        buildUi()

        webView.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: android.graphics.Bitmap?) {
                super.onPageStarted(view, url, favicon)
                if (target == 2) {
                    commentVisible = false
                    pageBarHeightDp.floatValue = 0f
                }
                // A synchronous evaluate here can run before the new document
                // commits and get discarded with the outgoing page; retry once
                // the frame is committed (idempotent guards inside the JS).
                if (target == 2) {
                    view?.postDelayed({
                        if (target == 2) view.evaluateJavascript(rawStartJs(), null)
                    }, 60)
                }
            }

            override fun onPageCommitVisible(view: WebView?, url: String?) {
                super.onPageCommitVisible(view, url)
                if (target == 2) view?.evaluateJavascript(rawStartJs(), null)
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                if (target == 2) {
                    view?.evaluateJavascript(rawStartJs(), null)
                    view?.evaluateJavascript(rawFinishJs(), null)
                }
            }

            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                val url = request?.url?.toString() ?: return false
                if (!request.hasGesture()) return false
                // In-app browser on the same rules as the Flutter reader.
                try {
                    startActivity(
                        Intent(this@NativeArticleActivity, io.flutter.plugins.urllauncher.WebViewActivity::class.java)
                            .putExtra("url", url)
                            .putExtra("enableJavaScript", true)
                            .putExtra("enableDomStorage", true)
                    )
                } catch (e: Exception) {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    } catch (_: Exception) {}
                }
                return true
            }
        }

        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT
            ) { finishWithResult() }
        }

        // Load only once the WebView is attached to the Compose hierarchy, so
        // its first committed frame is painted into the active window.
        webView.post {
            if (!initialLoadStarted) {
                initialLoadStarted = true
                loadTarget(target)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (Build.VERSION.SDK_INT < 33) finishWithResult()
    }

    override fun onDestroy() {
        capsuleAnimator?.cancel()
        capsuleAnimator = null
        if (::topBar.isInitialized) topBar.animate().cancel()
        if (::webView.isInitialized) {
            try {
                webView.removeJavascriptInterface("NativeArticle")
                (webView.parent as? ViewGroup)?.removeView(webView)
                webView.destroy()
            } catch (_: Exception) {}
        }
        super.onDestroy()
    }

    private fun textView(text: String, sizeSp: Float, color: Int) = TextView(this).apply {
        this.text = text
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        setTextColor(color)
        gravity = Gravity.CENTER
    }

    private fun buildUi() {
        val pageBg = if (dark) 0xFF000000.toInt() else 0xFFFFFFFF.toInt()
        root = FrameLayout(this).apply {
            setBackgroundColor(pageBg)
        }
        webView = SwipeWebView(this).apply {
            setBackgroundColor(pageBg)
            // Backdrop samples the page behind the glass by drawing the
            // WebView into its own layer again; without a stable hardware
            // layer the page flickers on every redraw.
            setLayerType(View.LAYER_TYPE_HARDWARE, null)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        // Top bar stays a plain native rectangle: back + 3-mode segments.
        topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(barBg)
            setPadding(dp(4), 0, dp(4), 0)
            clipToPadding = false
        }
        val back = textView("\u2039", 32f, fg).apply {
            layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
            setOnClickListener { finishWithResult() }
            contentDescription = "Back"
        }
        val segGroup = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(0, dp(44), 1f)
        }
        val labels = listOf("\u539f\u6587", "\u5168\u6587", "\u7f51\u9875")
        val views = ArrayList<TextView>()
        for ((i, label) in labels.withIndex()) {
            val tv = textView(label, 15f, fg2).apply {
                layoutParams = LinearLayout.LayoutParams(dp(60), dp(32))
                setOnClickListener { if (target != i) switchTo(i) }
            }
            views.add(tv)
            segGroup.addView(tv)
        }
        segViews = views
        topBar.addView(back)
        topBar.addView(segGroup)

        val composeView = ComposeView(this).apply {
            setContent { ReaderContent() }
        }
        root.addView(composeView, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        root.addView(topBar, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.TOP))
        setContentView(root)

        root.setOnApplyWindowInsetsListener { _, insets ->
            val top: Int
            val bottom: Int
            if (Build.VERSION.SDK_INT >= 30) {
                val bars = insets.getInsets(WindowInsets.Type.systemBars())
                top = bars.top
                bottom = bars.bottom
            } else {
                @Suppress("DEPRECATION")
                top = insets.systemWindowInsetTop
                @Suppress("DEPRECATION")
                bottom = insets.systemWindowInsetBottom
            }
            if (top != statusInset || bottom != navInset) {
                statusInset = top
                navInset = bottom
                navInsetPx.intValue = bottom
                topBar.setPadding(dp(4), top, dp(4), 0)
            }
            insets
        }

        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            loadWithOverviewMode = true
            useWideViewPort = false
            displayZoomControls = false
            builtInZoomControls = true
            javaScriptCanOpenWindowsAutomatically = true
            @Suppress("DEPRECATION")
            setSupportMultipleWindows(true)
        }
        webView.addJavascriptInterface(JsBridge(), "NativeArticle")
        updateSegments()
    }

    private fun updateSegments() {
        val selectedBg = if (dark) 0xFF3A3A3C.toInt() else 0xFFFFFFFF.toInt()
        val containerBg = if (dark) 0xFF2C2C2E.toInt() else 0xFFE5E5EA.toInt()
        // Recolor every segment: selected gets a rounded pill, others stay flat.
        for ((i, tv) in segViews.withIndex()) {
            if (i == target) {
                tv.setBackgroundColor(selectedBg)
                tv.background = GradientDrawable().apply {
                    setColor(selectedBg)
                    cornerRadius = dp(9).toFloat()
                }
                tv.setTextColor(fg)
                tv.setTypeface(null, Typeface.BOLD)
            } else {
                tv.background = GradientDrawable().apply {
                    setColor(containerBg)
                    cornerRadius = dp(9).toFloat()
                }
                tv.background = null
                tv.setTextColor(fg2)
                tv.setTypeface(null, Typeface.NORMAL)
            }
        }
    }

    private fun switchTo(t: Int) {
        loadTarget(t)
    }

    private fun loadTarget(t: Int) {
        val previous = target
        target = t
        openTarget = t
        updateSegments()
        barOffsetDp = 0f
        applyBars(false)
        commentVisible = false
        commentText = "0"
        pageBarHeightDp.floatValue = 0f
        lightboxOpen = false
        when (t) {
            0 -> loadTemplate(args.optString("content"), false)
            1 -> loadFull(previous)
            else -> {
                val url = args.optString("rawUrl").ifEmpty { args.optString("link") }
                webView.loadUrl(url)
            }
        }
    }

    private fun loadFull(fallbackTarget: Int) {
        val cached = rawHtmlCache
        if (cached != null) {
            loadTemplate(cached, true)
            return
        }
        Toast.makeText(this, "\u6b63\u5728\u6293\u53d6\u5168\u6587\u2026", Toast.LENGTH_SHORT).show()
        val link = args.optString("link")
        Thread {
            val html = try { fetchPage(link) } catch (e: Exception) { null }
            runOnUiThread {
                if (isFinishing || isDestroyed) return@runOnUiThread
                if (html == null) {
                    Toast.makeText(this, "\u5168\u6587\u6293\u53d6\u5931\u8d25", Toast.LENGTH_SHORT).show()
                    target = fallbackTarget
                    openTarget = fallbackTarget
                    updateSegments()
                    loadTarget(fallbackTarget)
                } else {
                    rawHtmlCache = html
                    loadTemplate(html, true)
                }
            }
        }.start()
    }

    private fun fetchPage(link: String): String? {
        val conn = URL(link).openConnection() as HttpURLConnection
        conn.connectTimeout = 15000
        conn.readTimeout = 15000
        conn.setRequestProperty(
            "User-Agent",
            "Mozilla/5.0 (compatible; FluentReaderLite/1.1; +https://github.com/yang991178/fluent-reader-lite)"
        )
        conn.instanceFollowRedirects = true
        return try {
            if (conn.responseCode !in 200..299) return null
            conn.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }
        } finally {
            conn.disconnect()
        }
    }

    private fun headerHtml(): String {
        val source = args.optString("sourceName")
        val creator = args.optString("creator")
        val sb = StringBuilder()
        sb.append("<p id=\"source\">").append(TextUtils.htmlEncode(source))
        if (creator.isNotEmpty()) sb.append(" / ").append(TextUtils.htmlEncode(creator))
        sb.append("</p>")
        sb.append("<p id=\"title\">").append(TextUtils.htmlEncode(args.optString("title"))).append("</p>")
        sb.append("<p id=\"date\">").append(TextUtils.htmlEncode(args.optString("dateText"))).append("</p>")
        sb.append("<article></article>")
        return sb.toString()
    }

    private fun buildTemplate(content: String, full: Boolean): String {
        val tpl = assets.open("flutter_assets/assets/article/article.html")
            .bufferedReader().use { it.readText() }
        val scheme = if (dark) "dark" else "light"
        val bg = if (dark) "#000" else "#fff"
        val html = tpl.replaceFirst(
            "<html>",
            "<html class=\"$scheme\" style=\"color-scheme: $scheme; background-color: $bg\">"
        )
        val d = JSONObject()
        d.put("content", content)
        d.put("header", headerHtml())
        d.put("fontSize", args.optDouble("fontSize", 16.0).toInt())
        d.put("url", args.optString("link"))
        d.put("fullContent", full)
        d.put("theme", if (dark) 0 else 1)
        d.put("trackReading", args.optBoolean("scrollRead", false))
        d.put("restorePosition", args.optDouble("readFraction", 0.0))
        d.put("lineHeight", args.optDouble("lineHeight", 1.6))
        d.put("margin", args.optDouble("margin", 16.0))
        d.put("justify", args.optBoolean("justify", false))
        d.put("serif", args.optBoolean("serif", false))
        // Phone native reader: horizontal swipe switches reading modes
        // (handled by SwipeWebView), so disable the template's article swipe.
        d.put("swipeNavigation", false)
        d.put("contentTopInset", (statusInset / density + 48).toDouble())
        d.put("contentBottomInset", (CONTENT_BOTTOM_PAD_DP + navInset / density).toDouble())
        d.put("wghtBody", if (args.isNull("wghtBody")) JSONObject.NULL else args.optDouble("wghtBody"))
        d.put("wghtBold", if (args.isNull("wghtBold")) JSONObject.NULL else args.optDouble("wghtBold"))
        val json = d.toString().replace("<", "\\u003c")
        return html.replace("<!-- ARTICLE_DATA -->", json)
    }

    private fun loadTemplate(content: String, full: Boolean) {
        val html = buildTemplate(content, full)
        webView.loadDataWithBaseURL("http://127.0.0.1:9000/article/", html, "text/html", "utf-8", null)
    }

    private fun shareArticle() {
        try {
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, args.optString("title") + "\n" + args.optString("link"))
            }
            startActivity(Intent.createChooser(send, null))
        } catch (_: Exception) {}
    }

    private fun applyBars(animate: Boolean) {
        val yTop = -barOffsetDp * density
        topBar.animate().cancel()
        capsuleAnimator?.cancel()
        capsuleAnimator = null
        if (animate) {
            animating = true
            topBar.animate().translationY(yTop).setDuration(150)
                .withEndAction { animating = false }.start()
            val anim = ValueAnimator.ofFloat(capsuleOffsetDp.floatValue, barOffsetDp)
            anim.duration = 150
            anim.interpolator = AccelerateDecelerateInterpolator()
            anim.addUpdateListener { capsuleOffsetDp.floatValue = (it.animatedValue as Float) }
            anim.addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    animating = false
                }
            })
            capsuleAnimator = anim
            anim.start()
        } else {
            animating = false
            topBar.translationY = yTop
            capsuleOffsetDp.floatValue = barOffsetDp
        }
    }

    /**
     * WebView with a conservative horizontal-swipe detector for switching
     * reading modes (原文 / 全文 / 网页). Vertical scrolling, pinch zoom,
     * horizontally scrollable pages, text selection and the image lightbox
     * keep the gesture for themselves.
     */
    private inner class SwipeWebView(context: android.content.Context) : WebView(context) {
        private val claimSlop = dp(24).toFloat()
        private val swipeTrigger = dp(64).toFloat()
        private var downX = 0f
        private var downY = 0f
        private var downAt = 0L
        private var tracking = false
        private var claimed = false
        private var invalid = false
        private var aborted = false

        override fun onTouchEvent(event: MotionEvent): Boolean {
            val action = event.actionMasked
            if (claimed) {
                return when (action) {
                    MotionEvent.ACTION_MOVE -> true
                    MotionEvent.ACTION_UP -> {
                        val dx = event.x - downX
                        val dy = event.y - downY
                        resetGesture()
                        if (!invalid && abs(dx) >= swipeTrigger && abs(dx) > abs(dy) * 1.8f) {
                            val next = if (dx < 0) target + 1 else target - 1
                            if (next in 0..2 && next != target) switchBySwipe(next)
                        }
                        true
                    }
                    MotionEvent.ACTION_CANCEL -> {
                        resetGesture()
                        true
                    }
                    MotionEvent.ACTION_POINTER_DOWN -> {
                        invalid = true
                        true
                    }
                    else -> true
                }
            }
            when (action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.x
                    downY = event.y
                    downAt = SystemClock.uptimeMillis()
                    tracking = event.pointerCount == 1
                    invalid = !tracking
                    aborted = false
                }
                MotionEvent.ACTION_POINTER_DOWN -> {
                    aborted = true
                    tracking = false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (tracking && !aborted) {
                        val dx = event.x - downX
                        val dy = event.y - downY
                        val adx = abs(dx)
                        val ady = abs(dy)
                        if (ady > claimSlop && ady >= adx) {
                            // Vertical scroll/pull: leave it to the WebView.
                            aborted = true
                        } else if (adx > claimSlop && adx > ady * 1.8f) {
                            // A long hold is text selection / long-press, not
                            // a swipe; a horizontally scrollable page or the
                            // image lightbox owns horizontal drags too.
                            val heldLong = SystemClock.uptimeMillis() - downAt > 350L
                            val horizontalPage = lightboxOpen ||
                                canScrollHorizontally(if (dx < 0) 1 else -1)
                            if (heldLong || horizontalPage || event.pointerCount > 1) {
                                aborted = true
                            } else {
                                claimed = true
                                invalid = false
                                cancelWebViewGesture(event)
                                return true
                            }
                        }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> resetGesture()
            }
            return super.onTouchEvent(event)
        }

        private fun resetGesture() {
            tracking = false
            claimed = false
            invalid = false
            aborted = false
        }

        private fun cancelWebViewGesture(event: MotionEvent) {
            val cancel = MotionEvent.obtain(event)
            cancel.action = MotionEvent.ACTION_CANCEL
            super.onTouchEvent(cancel)
            cancel.recycle()
        }

        private fun switchBySwipe(next: Int) {
            val from = target
            // An active text selection (e.g. dragging its handle) owns the gesture.
            evaluateJavascript(
                "(function(){try{var s=window.getSelection();" +
                    "return !(s&&String(s).length>0);}catch(e){return true;}})()"
            ) { result ->
                if (result != null && result.trim() == "true" &&
                    target == from && next in 0..2 && next != target && !lightboxOpen
                ) {
                    performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                    switchTo(next)
                }
            }
        }
    }

    private inner class JsBridge {
        @JavascriptInterface
        fun post(message: String) {
            webView.post { onJsMessage(message) }
        }
    }

    private fun onJsMessage(message: String) {
        when {
            message.startsWith("scrollDelta:") -> {
                val d = message.substring("scrollDelta:".length).toFloatOrNull() ?: return
                val base = if (animating) capsuleOffsetDp.floatValue else barOffsetDp
                barOffsetDp = (base + d).coerceIn(0f, hideExtentDp())
                applyBars(false)
            }
            message == "scrollEnd" -> {
                if (!animating) {
                    barOffsetDp = if (barOffsetDp > hideExtentDp() / 2) hideExtentDp() else 0f
                    applyBars(true)
                }
            }
            message.startsWith("pagebar:") -> {
                pageBarHeightDp.floatValue =
                    (message.substring("pagebar:".length).toFloatOrNull() ?: 0f).coerceAtLeast(0f)
            }
            message == "commentOff" -> {
                commentVisible = false
            }
            message.startsWith("comment:") -> {
                commentText = message.substring("comment:".length).trim().ifEmpty { "0" }
                commentVisible = true
            }
            message.startsWith("posraw:") -> {
                message.substring("posraw:".length).toDoubleOrNull()?.let { rawPos = it }
            }
            message.startsWith("pos:") -> {
                message.substring("pos:".length).toDoubleOrNull()?.let { pos = it }
            }
            message == "read" -> {
                if (!hasRead) hasRead = true
            }
            message == "lightbox:1" -> lightboxOpen = true
            message == "lightbox:0" -> lightboxOpen = false
            // "success" / "failure" need no native handling beyond logging.
        }
    }

    private fun jumpToComments() {
        webView.evaluateJavascript(
            "(function(){try{return (window.__frliteJumpComment&&window.__frliteJumpComment())||false}catch(e){return false}})()",
            null
        )
    }

    private fun finishWithAction(act: String) {
        action = act
        finishWithResult()
    }

    private fun finishWithResult() {
        val out = JSONObject()
        out.put("itemId", args.optString("itemId"))
        out.put("hasRead", hasRead)
        out.put("starred", starred)
        out.put("openTarget", openTarget)
        out.put("pos", pos ?: JSONObject.NULL)
        out.put("rawPos", rawPos ?: JSONObject.NULL)
        out.put("action", action ?: JSONObject.NULL)
        setResult(RESULT_OK, Intent().putExtra("result", out.toString()))
        finish()
    }

    // --- Compose bottom bar ---

    @Composable
    private fun ReaderContent() {
        val pageBg = if (dark) ComposeColor.Black else ComposeColor.White
        val backdrop = rememberLayerBackdrop {
            drawRect(pageBg)
            drawContent()
        }
        val dens = LocalDensity.current
        val navDp = with(dens) { navInsetPx.intValue.toDp() }
        // JS reports CSS px, which already match dp in the article WebView.
        val pageBarDp = pageBarHeightDp.floatValue.dp
        val bottomPad by animateDpAsState(
            targetValue = maxOf(navDp, pageBarDp) + CAPSULE_BOTTOM_DP.dp,
            label = "capsuleBottomPad"
        )
        val accent = if (dark) ComposeColor(0xFF0091FF) else ComposeColor(0xFF0088FF)
        val fgColor = if (dark) ComposeColor(0xFFF2F2F7) else ComposeColor(0xFF1C1C1E)
        val surfaceTint = if (dark) ComposeColor(0x1AFFFFFF) else ComposeColor(0x6BFFFFFF)
        val hasPrev = !args.isNull("prevId")
        val hasNext = !args.isNull("nextId")

        Box(Modifier.fillMaxSize().background(pageBg)) {
            Box(Modifier.fillMaxSize().layerBackdrop(backdrop)) {
                AndroidView(
                    factory = { webView },
                    modifier = Modifier.fillMaxSize().graphicsLayer { alpha = 0.999f }
                )
            }

            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = bottomPad)
                    .width(280.dp)
                    .height(CAPSULE_HEIGHT_DP.dp)
                    .graphicsLayer {
                        translationY = capsuleOffsetDp.floatValue * dens.density
                    }
                    .drawBackdrop(
                        backdrop = backdrop,
                        shape = { RoundedCornerShape(50) },
                        effects = {
                            vibrancy()
                            blur(2.dp.toPx())
                            lens(11.dp.toPx(), 26.dp.toPx())
                        },
                        onDrawSurface = { drawRect(surfaceTint) }
                    )
            ) {
                Row(
                    modifier = Modifier.fillMaxSize().padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    CapsuleButton(
                        modifier = Modifier.weight(1f),
                        icon = CapsuleIcon.READ,
                        active = hasRead,
                        fgColor = fgColor,
                        activeColor = accent,
                        onClick = { hasRead = !hasRead }
                    )
                    CapsuleButton(
                        modifier = Modifier.weight(1f),
                        icon = CapsuleIcon.STAR,
                        active = starred,
                        fgColor = fgColor,
                        activeColor = accent,
                        onClick = { starred = !starred }
                    )
                    CapsuleButton(
                        modifier = Modifier.weight(1f),
                        icon = CapsuleIcon.SHARE,
                        fgColor = fgColor,
                        onClick = { shareArticle() }
                    )
                    CapsuleButton(
                        modifier = Modifier.weight(1f),
                        icon = CapsuleIcon.PREV,
                        fgColor = fgColor,
                        enabled = hasPrev,
                        onClick = { finishWithAction("prev") }
                    )
                    CapsuleButton(
                        modifier = Modifier.weight(1f),
                        icon = CapsuleIcon.NEXT,
                        fgColor = fgColor,
                        enabled = hasNext,
                        onClick = { finishWithAction("next") }
                    )
                }
            }

            if (commentVisible) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(
                            end = 14.dp,
                            bottom = bottomPad + CAPSULE_HEIGHT_DP.dp + 10.dp
                        )
                ) {
                    CommentGlassButton(
                        backdrop = backdrop,
                        surfaceTint = surfaceTint,
                        fgColor = fgColor,
                        count = commentText,
                        onClick = { jumpToComments() }
                    )
                }
            }
        }
    }

    @Composable
    private fun CommentGlassButton(
        backdrop: Backdrop,
        surfaceTint: ComposeColor,
        fgColor: ComposeColor,
        count: String,
        onClick: () -> Unit
    ) {
        val interaction = remember { MutableInteractionSource() }
        val pressed by interaction.collectIsPressedAsState()
        val scale by animateFloatAsState(
            targetValue = if (pressed) 0.88f else 1f,
            label = "commentButtonScale"
        )
        Box(
            modifier = Modifier
                .size(48.dp)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                }
                .drawBackdrop(
                    backdrop = backdrop,
                    shape = { RoundedCornerShape(50) },
                    effects = {
                        vibrancy()
                        blur(2.dp.toPx())
                        lens(11.dp.toPx(), 26.dp.toPx())
                    },
                    onDrawSurface = { drawRect(surfaceTint) }
                )
                .clickable(
                    interactionSource = interaction,
                    indication = null,
                    onClick = onClick
                ),
            contentAlignment = Alignment.Center
        ) {
            Canvas(modifier = Modifier.size(24.dp)) {
                val u = size.width / 24f
                val stroke = Stroke(
                    width = 1.9f * u,
                    cap = StrokeCap.Round,
                    join = StrokeJoin.Round
                )
                drawRoundRect(
                    color = fgColor,
                    topLeft = Offset(3f * u, 4f * u),
                    size = Size(18f * u, 13.5f * u),
                    cornerRadius = CornerRadius(4f * u, 4f * u),
                    style = stroke
                )
                val tail = Path()
                tail.moveTo(8.2f * u, 17.5f * u)
                tail.lineTo(7.2f * u, 21.5f * u)
                tail.lineTo(12.4f * u, 17.5f * u)
                drawPath(path = tail, color = fgColor, style = stroke)
                drawLine(
                    color = fgColor,
                    start = Offset(7.2f * u, 9f * u),
                    end = Offset(16.8f * u, 9f * u),
                    strokeWidth = 1.7f * u,
                    cap = StrokeCap.Round
                )
                drawLine(
                    color = fgColor,
                    start = Offset(7.2f * u, 12.6f * u),
                    end = Offset(13.6f * u, 12.6f * u),
                    strokeWidth = 1.7f * u,
                    cap = StrokeCap.Round
                )
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-3).dp, y = 3.dp)
                    .defaultMinSize(minWidth = 16.dp, minHeight = 16.dp)
                    .background(ComposeColor(0xFFD22222), RoundedCornerShape(50))
                    .padding(horizontal = 4.dp, vertical = 1.dp),
                contentAlignment = Alignment.Center
            ) {
                BasicText(
                    text = count,
                    style = TextStyle(
                        color = ComposeColor.White,
                        fontSize = 9.sp,
                        fontWeight = FontWeight.Bold,
                        textAlign = TextAlign.Center,
                        lineHeight = 11.sp
                    )
                )
            }
        }
    }

    private enum class CapsuleIcon { READ, STAR, SHARE, PREV, NEXT }

    @Composable
    private fun CapsuleButton(
        modifier: Modifier,
        icon: CapsuleIcon,
        fgColor: ComposeColor,
        activeColor: ComposeColor = fgColor,
        active: Boolean = false,
        enabled: Boolean = true,
        onClick: () -> Unit
    ) {
        val interaction = remember { MutableInteractionSource() }
        val pressed by interaction.collectIsPressedAsState()
        val scale by animateFloatAsState(
            targetValue = if (pressed && enabled) 0.86f else 1f,
            label = "capsuleButtonScale"
        )
        Box(
            modifier = modifier
                .fillMaxHeight()
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                    alpha = if (enabled) 1f else 0.3f
                }
                .clickable(
                    interactionSource = interaction,
                    indication = null,
                    enabled = enabled,
                    onClick = onClick
                ),
            contentAlignment = Alignment.Center
        ) {
            CapsuleIconCanvas(
                icon = icon,
                color = if (active) activeColor else fgColor,
                filled = active
            )
        }
    }

    @Composable
    private fun CapsuleIconCanvas(icon: CapsuleIcon, color: ComposeColor, filled: Boolean) {
        Canvas(modifier = Modifier.size(24.dp)) {
            val w = size.width
            val h = size.height
            val cx = w / 2f
            val cy = h / 2f
            val u = w / 24f
            val stroke = Stroke(
                width = 1.9f * u,
                cap = StrokeCap.Round,
                join = StrokeJoin.Round
            )
            when (icon) {
                CapsuleIcon.READ -> {
                    val r = 8.5f * u
                    if (filled) {
                        drawCircle(color = color, radius = r, center = Offset(cx, cy))
                    } else {
                        drawCircle(color = color, radius = r, center = Offset(cx, cy), style = stroke)
                    }
                }
                CapsuleIcon.STAR -> {
                    val outer = 9.6f * u
                    val inner = 4.35f * u
                    val path = Path()
                    for (i in 0 until 10) {
                        val r = if (i % 2 == 0) outer else inner
                        val a = Math.toRadians((-90 + i * 36).toDouble())
                        val x = cx + (r * Math.cos(a)).toFloat()
                        val y = cy + (r * Math.sin(a)).toFloat()
                        if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                    }
                    path.close()
                    if (filled) {
                        drawPath(path = path, color = color)
                    } else {
                        drawPath(path = path, color = color, style = stroke)
                    }
                }
                CapsuleIcon.SHARE -> {
                    drawLine(
                        color = color,
                        start = Offset(5.5f * u, 18.5f * u),
                        end = Offset(18.2f * u, 5.8f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                    drawLine(
                        color = color,
                        start = Offset(11.2f * u, 5.8f * u),
                        end = Offset(18.2f * u, 5.8f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                    drawLine(
                        color = color,
                        start = Offset(18.2f * u, 5.8f * u),
                        end = Offset(18.2f * u, 12.8f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                }
                CapsuleIcon.PREV -> {
                    drawLine(
                        color = color,
                        start = Offset(5.8f * u, 14.8f * u),
                        end = Offset(12f * u, 8.6f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                    drawLine(
                        color = color,
                        start = Offset(12f * u, 8.6f * u),
                        end = Offset(18.2f * u, 14.8f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                }
                CapsuleIcon.NEXT -> {
                    drawLine(
                        color = color,
                        start = Offset(5.8f * u, 9.2f * u),
                        end = Offset(12f * u, 15.4f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                    drawLine(
                        color = color,
                        start = Offset(12f * u, 15.4f * u),
                        end = Offset(18.2f * u, 9.2f * u),
                        strokeWidth = stroke.width,
                        cap = StrokeCap.Round
                    )
                }
            }
        }
    }

    // --- injected JS (same behaviour as the Flutter reader) ---

    private fun rawStartJs(): String {
        val top = (statusInset / density + 48).toInt()
        val bottom = (CONTENT_BOTTOM_PAD_DP + navInset / density).toInt()
        val wb = if (args.isNull("wghtBody")) null else args.optDouble("wghtBody")
        val wbBold = if (args.isNull("wghtBold")) null else args.optDouble("wghtBold")
        val wbCss = if (wb != null) {
            "html{font-variation-settings:'wght' ${wb.toInt()} !important}" +
                "b,strong,h1,h2,h3,h4,h5,h6{font-variation-settings:'wght' ${(wbBold ?: wb).toInt()} !important}"
        } else ""
        val sb = StringBuilder()
        sb.append("(function(){")
        sb.append("var top=$top,bottom=$bottom;")
        sb.append("var st=document.getElementById('frlite-pad');")
        sb.append("if(!st){st=document.createElement('style');st.id='frlite-pad';")
        sb.append("st.textContent='body{padding-top:'+top+'px!important;padding-bottom:var(--frlite-pb,'+bottom+'px)!important}';")
        sb.append("(document.head||document.documentElement).appendChild(st);}")
        sb.append("function pad(){var b=document.body;if(!b)return;")
        sb.append("b.style.setProperty('padding-top',top+'px','important');")
        sb.append("b.style.setProperty('padding-bottom','var(--frlite-pb,'+bottom+'px)','important');}")
        sb.append("pad();")
        sb.append("if(/(^|\\.)ithome\\.com$/.test(location.hostname||'')){")
        sb.append("var its=document.getElementById('frlite-it-css');")
        sb.append("if(!its){its=document.createElement('style');its.id='frlite-it-css';")
        sb.append("its.textContent='.footer{display:none!important}.fixed-btn{display:none!important}';")
        sb.append("(document.head||document.documentElement).appendChild(its);}}")
        sb.append("if(/(^|\\.)mydrivers\\.com$/.test(location.hostname||'')){")
        sb.append("var kc=document.getElementById('frlite-kkj-css');")
        sb.append("if(!kc){kc=document.createElement('style');kc.id='frlite-kkj-css';")
        sb.append("kc.textContent='.newsinfo_bottom{display:none!important}.fh_top,#gotop{display:none!important}';")
        sb.append("(document.head||document.documentElement).appendChild(kc);}}")
        if (wbCss.isNotEmpty()) {
            sb.append("var fs=document.getElementById('frlite-wght');")
            sb.append("if(!fs){fs=document.createElement('style');fs.id='frlite-wght';")
            sb.append("(document.head||document.documentElement).appendChild(fs);}")
            sb.append("fs.textContent=").append(JSONObject.quote(wbCss)).append(";")
        }
        sb.append("})();")
        return sb.toString()
    }

    private fun rawFinishJs(): String {
        val f = rawPos ?: 0.0
        val topBarDp = if (::topBar.isInitialized && topBar.height > 0) {
            topBar.height / density
        } else {
            statusInset / density + 44f
        }
        val topCss = String.format(java.util.Locale.US, "%.2f", topBarDp)
        val navCss = String.format(java.util.Locale.US, "%.2f", navInset / density)
        val sb = StringBuilder()
        // Scroll hook: rAF-coalesced delta + position reporting + scroll end.
        sb.append("(function(){")
        sb.append("if(window.__barScrollHooked)return;window.__barScrollHooked=true;")
        sb.append("var lastY=null,lastSave=0,lastF=null,pd=0,ds=false,rp=false,endT=0;")
        sb.append("function post(m){try{NativeArticle.post(m)}catch(e){}}")
        sb.append("function pos(d){try{return Math.max(d.documentElement&&d.documentElement.scrollTop||0,d.body&&d.body.scrollTop||0,d.defaultView&&d.defaultView.scrollY||0)}catch(e){return 0}}")
        sb.append("function frac(){var se=document.scrollingElement||document.documentElement;")
        sb.append("var max=(se.scrollHeight||0)-(se.clientHeight||0);if(max<=0)return -1;")
        sb.append("return Math.min(1,Math.max(0,pos(document)/max));}")
        sb.append("function fd(){ds=false;if(pd!==0){if(window.__frliteWebShift)window.__frliteWebShift('d',pd);post('scrollDelta:'+pd.toFixed(1));pd=0;}}")
        sb.append("function report(){var y=pos(document);var fs=document.getElementsByTagName('iframe');")
        sb.append("if(fs.length){for(var i=0;i<fs.length;i++){try{var d=fs[i].contentDocument;")
        sb.append("if(d)y=Math.max(y,pos(d))}catch(e){}}}")
        sb.append("if(lastY!==null&&y!==lastY&&!window.__frliteRawRestoring){")
        sb.append("pd+=y-lastY;if(!ds){ds=true;requestAnimationFrame(fd);}")
        sb.append("clearTimeout(endT);endT=setTimeout(function(){pd=0;ds=false;post('scrollEnd');if(window.__frliteWebShift)window.__frliteWebShift('e');},140);}")
        sb.append("lastY=y;var now=Date.now();")
        sb.append("if(window.__frliteRawPos&&now-lastSave>400){lastSave=now;var f=frac();")
        sb.append("if(f>=0&&(lastF===null||Math.abs(f-lastF)>0.004)){lastF=f;post('posraw:'+f.toFixed(4));}}}")
        sb.append("function schedule(){if(rp)return;rp=true;requestAnimationFrame(function(){rp=false;report();});}")
        sb.append("function hookFrames(){var fs=document.getElementsByTagName('iframe');")
        sb.append("for(var i=0;i<fs.length;i++){try{var d=fs[i].contentDocument;if(!d)continue;")
        sb.append("d.addEventListener('scroll',schedule,true);")
        sb.append("if(d.defaultView)d.defaultView.addEventListener('scroll',schedule,{passive:true,capture:true})}catch(e){}}}")
        sb.append("document.addEventListener('scroll',schedule,true);")
        sb.append("window.addEventListener('scroll',schedule,{passive:true,capture:true});")
        sb.append("window.addEventListener('load',hookFrames,{passive:true});")
        sb.append("setInterval(report,300);})();")

        // Position restore (only when a saved fraction exists).
        if (f > 0.01) {
            sb.append("(function(){var f=${"%.4f".format(f)};")
            sb.append("if(!(f>0.01)){window.__frliteRawPos=true;return;}")
            sb.append("if(window.__frliteRawRestored)return;window.__frliteRawRestored=true;")
            sb.append("var stopped=false;var lastApplied=-1;var observer=null;var timer=0;")
            sb.append("function se(){return document.scrollingElement||document.documentElement;}")
            sb.append("function apply(){if(stopped)return;var el=se();")
            sb.append("var max=(el.scrollHeight||0)-(el.clientHeight||0);if(max<=0)return;")
            sb.append("window.__frliteRawRestoring=true;clearTimeout(window.__frliteRawRestoreFlag);")
            sb.append("window.__frliteRawRestoreFlag=setTimeout(function(){window.__frliteRawRestoring=false;},200);")
            sb.append("el.scrollTop=Math.round(max*f);lastApplied=el.scrollTop;window.__frliteRawPos=true;}")
            sb.append("function cleanup(){if(stopped)return;stopped=true;window.__frliteRawPos=true;")
            sb.append("window.removeEventListener('scroll',onScroll);")
            sb.append("window.removeEventListener('touchstart',onInput,true);")
            sb.append("window.removeEventListener('wheel',onInput,true);")
            sb.append("if(observer)observer.disconnect();clearTimeout(timer);}")
            sb.append("function onInput(){lastApplied=-1;cleanup();}")
            sb.append("function onScroll(){var el=se();if(lastApplied<0||Math.abs(el.scrollTop-lastApplied)>2){lastApplied=-1;cleanup();}}")
            sb.append("window.addEventListener('scroll',onScroll,{passive:true});")
            sb.append("window.addEventListener('touchstart',onInput,{capture:true,passive:true});")
            sb.append("window.addEventListener('wheel',onInput,{capture:true,passive:true});")
            sb.append("requestAnimationFrame(apply);")
            sb.append("window.addEventListener('load',function(){setTimeout(apply,200);},{once:true});")
            sb.append("if(typeof ResizeObserver!=='undefined'){var lastMax=-1;")
            sb.append("observer=new ResizeObserver(function(){var el=se();")
            sb.append("var max=(el.scrollHeight||0)-(el.clientHeight||0);")
            sb.append("if(lastMax>=0&&Math.abs(max-lastMax)<Math.max(40,lastMax*0.05))return;")
            sb.append("lastMax=max;apply();});")
            sb.append("observer.observe(document.documentElement);")
            sb.append("if(document.body)observer.observe(document.body);}")
            sb.append("timer=setTimeout(cleanup,4000);})();")
        } else {
            sb.append("window.__frliteRawPos=true;")
        }

        // IT之家: replace their fixed footer with our native glass comment
        // button (count synced via message). The page's own comment handler is
        // just a scroll to .con-box .comment, which we reproduce here.
        sb.append("(function(){var host=location.hostname||'';")
        sb.append("var isIT=/(^|\\.)ithome\\.com$/.test(host)||!!document.querySelector('.footer .ft .comment-num');")
        sb.append("if(!isIT)return;")
        sb.append("var st=document.getElementById('frlite-it-css');")
        sb.append("if(!st){st=document.createElement('style');st.id='frlite-it-css';")
        sb.append("st.textContent='.footer{display:none!important}.fixed-btn{display:none!important}';")
        sb.append("(document.head||document.documentElement).appendChild(st);}")
        sb.append("window.__frliteJumpComment=function(){")
        sb.append("var el=document.querySelector('.con-box .comment')||document.querySelector('.comment');")
        sb.append("if(!el)return false;")
        sb.append("var y=el.getBoundingClientRect().top+(window.pageYOffset||document.documentElement.scrollTop||document.body.scrollTop||0);")
        sb.append("try{window.scrollTo({top:y,behavior:'smooth'});}catch(e){window.scrollTo(0,y);}return true;};")
        sb.append("function cpost(m){try{NativeArticle.post(m)}catch(e){}}")
        sb.append("var shown=false,last=null;")
        sb.append("function upd(){var n=document.querySelector('.footer .ft .comment-num');")
        sb.append("if(!n){if(shown){shown=false;cpost('commentOff');}return;}")
        sb.append("var t=n.querySelector('.comment-number');var v=t?(t.textContent||'').trim():'';")
        sb.append("if(!v&&t)v=(t.getAttribute('data-news-comment-count')||'').trim();")
        sb.append("if(!v)v='0';")
        sb.append("if(!shown||v!==last){shown=true;last=v;cpost('comment:'+v);}}")
        sb.append("upd();setInterval(upd,700);})();")

        // 快科技 (mydrivers): hide their fixed bottom bar and back-to-top
        // button, keep the count synced and jump to the in-page comments
        // (#MyComments, loaded by GetNewsViewComments on the mobile page).
        sb.append("(function(){var host=location.hostname||'';")
        sb.append("var isKKJ=/(^|\\.)mydrivers\\.com$/.test(host)||!!document.querySelector('.newsinfo_bottom');")
        sb.append("if(!isKKJ)return;")
        sb.append("var kc=document.getElementById('frlite-kkj-css');")
        sb.append("if(!kc){kc=document.createElement('style');kc.id='frlite-kkj-css';")
        sb.append("kc.textContent='.newsinfo_bottom{display:none!important}.fh_top,#gotop{display:none!important}';")
        sb.append("(document.head||document.documentElement).appendChild(kc);}")
        sb.append("window.__frliteJumpComment=function(){")
        sb.append("var el=document.querySelector('#MyComments');")
        sb.append("if(el&&el.previousElementSibling&&/(^|\\s)plunt(\\s|$)/.test(el.previousElementSibling.className||'')){")
        sb.append("el=el.previousElementSibling;}")
        sb.append("if(!el)el=document.querySelector('.plunt');")
        sb.append("if(!el)return false;")
        sb.append("var y=el.getBoundingClientRect().top+(window.pageYOffset||document.documentElement.scrollTop||document.body.scrollTop||0);")
        sb.append("try{window.scrollTo({top:y,behavior:'smooth'});}catch(e){window.scrollTo(0,y);}return true;};")
        sb.append("function kpost(m){try{NativeArticle.post(m)}catch(e){}}")
        sb.append("var shown=false,last=null;")
        sb.append("function upd(){var bar=document.querySelector('.newsinfo_bottom');")
        sb.append("if(!bar){if(shown){shown=false;kpost('commentOff');}return;}")
        sb.append("var t=document.querySelector('#span_reviewcount_bootom')||document.querySelector('#tpinglun');")
        sb.append("var v=t?(t.textContent||'').trim():'';if(!v)v='0';")
        sb.append("if(!shown||v!==last){shown=true;last=v;kpost('comment:'+v);}}")
        sb.append("upd();setInterval(upd,700);})();")

        // Generic page adaptation: keep wide fixed bottom bars where the page
        // put them, float our capsule just above them, and slide both away
        // together on scroll (so the publisher's bar is never pushed far up).
        sb.append("(function(){if(window.__frliteBarShifted)return;window.__frliteBarShifted=true;")
        sb.append("var TOP=").append(topCss).append(",NAV=").append(navCss)
        sb.append(",CLEAR=").append(CAPSULE_CLEARANCE_DP.toInt())
        sb.append(",PAD=").append(CONTENT_BOTTOM_PAD_DP.toInt()).append(";")
        sb.append("var bo=0,ms=[],barH=0,T=Math.max(TOP,NAV+CLEAR,48);")
        sb.append("function calc(){var h=0;for(var i=0;i<ms.length;i++){if(ms[i].h>h)h=ms[i].h;}")
        sb.append("barH=h;T=Math.max(TOP,Math.max(NAV,h)+CLEAR,48);}")
        sb.append("function apply(anim){var p=T>0?Math.min(1,Math.max(0,bo/T)):0;")
        sb.append("for(var i=0;i<ms.length;i++){var e=ms[i].e;")
        sb.append("e.style.setProperty('transition',anim?'transform 150ms cubic-bezier(0.4,0,0.2,1)':'none','important');")
        sb.append("e.style.setProperty('transform','translateY('+(p*T).toFixed(1)+'px)','important');}}")
        sb.append("function notify(){try{NativeArticle.post('pagebar:'+Math.round(barH))}catch(e){}")
        sb.append("document.documentElement.style.setProperty('--frlite-pb',Math.round(Math.max(NAV,barH)+PAD)+'px');}")
        sb.append("function scan(){var all=document.querySelectorAll('body *');var changed=false;")
        sb.append("for(var i=0;i<all.length;i++){var e=all[i];")
        sb.append("if(e.getAttribute('data-bar-shifted'))continue;")
        sb.append("var cs=window.getComputedStyle(e);")
        sb.append("if(cs.position!=='fixed')continue;var b=parseFloat(cs.bottom);if(!(b<=2))continue;")
        sb.append("if(cs.display==='none'||cs.visibility==='hidden'||parseFloat(cs.opacity)===0||cs.pointerEvents==='none')continue;")
        sb.append("var r=e.getBoundingClientRect();")
        sb.append("if(r.height<16||r.width<window.innerWidth*0.5)continue;")
        sb.append("e.setAttribute('data-bar-shifted','1');ms.push({e:e,h:r.height});changed=true;}")
        sb.append("if(changed){calc();apply(false);notify();}return changed;}")
        sb.append("window.__frliteWebShift=function(kind,d){")
        sb.append("if(kind==='d'){bo=Math.min(T,Math.max(0,bo+d));apply(false);}")
        sb.append("else{bo=bo>T/2?T:0;apply(true);}};")
        sb.append("var tries=0,fast=setInterval(function(){var n=scan();")
        sb.append("if(n){clearInterval(fast);var slow=setInterval(scan,1500);")
        sb.append("setTimeout(function(){clearInterval(slow)},15000);}")
        sb.append("else if(++tries>20){clearInterval(fast);}},400);")
        sb.append("window.addEventListener('load',function(){setTimeout(scan,300);});")
        sb.append("window.addEventListener('resize',scan);})();")
        return sb.toString()
    }
}
