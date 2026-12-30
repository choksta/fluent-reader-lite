package me.hyliu.fluent_reader_lite

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.WindowCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/** Passes the session arguments from Flutter's MainActivity to the native reader. */
object NativeArticleBridge {
    @JvmField var argsJson: String? = null
}

/**
 * Native (non-Flutter) article reader: the WebView draws directly to the screen
 * through the system compositor, like a regular Android browser, instead of being
 * wrapped as a Flutter platform-view texture. Top and bottom bars are native
 * views translated on the render thread while scrolling.
 */
class NativeArticleActivity : Activity() {
    private lateinit var args: JSONObject
    private var dark = false

    private lateinit var root: FrameLayout
    private lateinit var webView: WebView
    private lateinit var topBar: LinearLayout
    private lateinit var bottomBar: LinearLayout
    private lateinit var segViews: List<TextView>
    private lateinit var readBtn: TextView
    private lateinit var starBtn: TextView
    private lateinit var prevBtn: TextView
    private lateinit var nextBtn: TextView

    private var target = 2
    private var openTarget = 2
    private var statusInset = 0
    private var navInset = 0
    private var hasRead = false
    private var starred = false
    private var pos: Double? = null
    private var rawPos: Double? = null
    private var action: String? = null
    private var barOffsetDp = 0f
    private var barMaxDp = 70f
    private var animating = false
    private var rawHtmlCache: String? = null

    private val density get() = resources.displayMetrics.density
    private fun dp(v: Int) = (v * density).toInt()

    private val fg: Int get() = if (dark) 0xFFF2F2F7.toInt() else 0xFF1C1C1E.toInt()
    private val fg2: Int get() = if (dark) 0xFF8E8E93.toInt() else 0xFF6E6E73.toInt()
    private val barBg: Int get() = if (dark) 0xFF141414.toInt() else 0xFFFFFFFF.toInt()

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

        loadTarget(target)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (Build.VERSION.SDK_INT < 33) finishWithResult()
    }

    override fun onDestroy() {
        if (::webView.isInitialized) {
            try {
                webView.removeJavascriptInterface("NativeArticle")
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
        root = FrameLayout(this).apply {
            setBackgroundColor(if (dark) 0xFF000000.toInt() else 0xFFFFFFFF.toInt())
        }
        webView = WebView(this).apply {
            setBackgroundColor(if (dark) 0xFF000000.toInt() else 0xFFFFFFFF.toInt())
        }
        root.addView(webView, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        // Top bar: back + 3-mode segmented control (matches the Flutter reader).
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
            val tv = textView(label, 13f, fg2).apply {
                layoutParams = LinearLayout.LayoutParams(dp(54), dp(30))
                setOnClickListener { if (target != i) switchTo(i) }
            }
            views.add(tv)
            segGroup.addView(tv)
        }
        segViews = views
        topBar.addView(back)
        topBar.addView(segGroup)
        root.addView(topBar, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.TOP))

        // Bottom bar: read, star, share, prev, next.
        bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(barBg)
        }
        readBtn = textView("\u25CB", 24f, fg).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(44), 1f)
            setOnClickListener { hasRead = !hasRead; updateButtons() }
        }
        starBtn = textView("\u2606", 24f, fg).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(44), 1f)
            setOnClickListener { starred = !starred; updateButtons() }
        }
        val shareBtn = textView("\u2197", 24f, fg).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(44), 1f)
            setOnClickListener { shareArticle() }
        }
        prevBtn = textView("\u2227", 24f, fg).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(44), 1f)
            setOnClickListener { if (!args.isNull("prevId")) finishWithAction("prev") }
        }
        nextBtn = textView("\u2228", 24f, fg).apply {
            layoutParams = LinearLayout.LayoutParams(0, dp(44), 1f)
            setOnClickListener { if (!args.isNull("nextId")) finishWithAction("next") }
        }
        bottomBar.addView(readBtn)
        bottomBar.addView(starBtn)
        bottomBar.addView(shareBtn)
        bottomBar.addView(prevBtn)
        bottomBar.addView(nextBtn)
        root.addView(bottomBar, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM))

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
                topBar.setPadding(dp(4), top, dp(4), 0)
                bottomBar.setPadding(0, 0, 0, bottom)
                topBar.post { barMaxDp = maxOf(topBar.height.toFloat() / density, 48f) }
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
        updateButtons()
    }

    private fun updateButtons() {
        readBtn.text = if (hasRead) "\u25CF" else "\u25CB"
        starBtn.text = if (starred) "\u2605" else "\u2606"
        prevBtn.alpha = if (args.isNull("prevId")) 0.3f else 1f
        nextBtn.alpha = if (args.isNull("nextId")) 0.3f else 1f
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
        d.put("swipeNavigation", args.optBoolean("swipeNav", true))
        d.put("contentTopInset", (statusInset / density + 48).toDouble())
        d.put("contentBottomInset", (44 + navInset / density).toDouble())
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
        val y = barOffsetDp * density
        if (animate) {
            animating = true
            topBar.animate().translationY(-y).setDuration(150)
                .withEndAction { animating = false }.start()
            bottomBar.animate().translationY(y).setDuration(150).start()
        } else {
            topBar.translationY = -y
            bottomBar.translationY = y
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
                barOffsetDp = (barOffsetDp + d).coerceIn(0f, barMaxDp)
                applyBars(false)
            }
            message == "scrollEnd" -> {
                if (!animating) {
                    barOffsetDp = if (barOffsetDp > barMaxDp / 2) barMaxDp else 0f
                    applyBars(true)
                }
            }
            message.startsWith("posraw:") -> {
                message.substring("posraw:".length).toDoubleOrNull()?.let { rawPos = it }
            }
            message.startsWith("pos:") -> {
                message.substring("pos:".length).toDoubleOrNull()?.let { pos = it }
            }
            message == "read" -> {
                if (!hasRead) {
                    hasRead = true
                    updateButtons()
                }
            }
            message == "swipe:next" -> if (!args.isNull("nextId")) finishWithAction("next")
            message == "swipe:prev" -> if (!args.isNull("prevId")) finishWithAction("prev")
            // "success" / "failure" need no native handling beyond logging.
        }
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

    // --- injected JS (same behaviour as the Flutter reader) ---

    private fun rawStartJs(): String {
        val top = (statusInset / density + 48).toInt()
        val bottom = (44 + navInset / density).toInt()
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
        sb.append("st.textContent='body{padding-top:'+top+'px!important;padding-bottom:'+bottom+'px!important}';")
        sb.append("(document.head||document.documentElement).appendChild(st);}")
        sb.append("function pad(){var b=document.body;if(!b)return;")
        sb.append("b.style.setProperty('padding-top',top+'px','important');")
        sb.append("b.style.setProperty('padding-bottom',bottom+'px','important');}")
        sb.append("pad();")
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

        // Shift publisher pinned bottom bars above our native toolbar (44dp),
        // and slide them down/up together with it so they never float in the
        // middle of the page once the native bar hides on scroll.
        val barMaxCss = maxOf(barMaxDp, 48f).toInt()
        sb.append("(function(){if(window.__frliteBarShifted)return;window.__frliteBarShifted=true;")
        sb.append("var MAX=").append(barMaxCss).append(",bo=0,ms=[];")
        sb.append("function apply(anim){var p=MAX>0?Math.min(1,Math.max(0,bo/MAX)):0;")
        sb.append("for(var i=0;i<ms.length;i++){var m=ms[i],e=m.e,h=m.h;")
        sb.append("var z=-44+p*(44+h+8);")
        sb.append("e.style.setProperty('transition',anim?'transform 150ms cubic-bezier(0.4,0,0.2,1)':'none','important');")
        sb.append("e.style.setProperty('transform','translateY('+z.toFixed(1)+'px)','important');}}")
        sb.append("function shift(){var all=document.querySelectorAll('body *');var found=0;")
        sb.append("for(var i=0;i<all.length;i++){var e=all[i];")
        sb.append("if(e.getAttribute('data-bar-shifted'))continue;")
        sb.append("var cs=window.getComputedStyle(e);")
        sb.append("if(cs.position==='fixed'&&parseFloat(cs.bottom)<=1){")
        sb.append("var h=e.getBoundingClientRect().height||48;")
        sb.append("e.setAttribute('data-bar-shifted','1');ms.push({e:e,h:h});found++;}}")
        sb.append("if(found)apply(false);return found;}")
        sb.append("window.__frliteWebShift=function(kind,d){")
        sb.append("if(kind==='d'){bo=Math.min(MAX,Math.max(0,bo+d));apply(false);}")
        sb.append("else{bo=bo>MAX/2?MAX:0;apply(true);}};")
        sb.append("var m=0,miss=0,u=setInterval(function(){var n=shift();miss=n>0?0:miss+1;")
        sb.append("if(++m>3||miss>=2)clearInterval(u)},200);})();")
        return sb.toString()
    }
}
