function setArticleTheme(theme) {
    const root = document.documentElement
    root.classList.toggle("light", theme === 1)
    root.classList.toggle("dark", theme === 0)
    root.style.colorScheme = theme === 1 ? "light" : "dark"
    root.style.backgroundColor = theme === 1 ? "#fff" : "#000"
}

async function getArticle(data) {
    if (data.fullContent) {
        // Mozilla Readability (Firefox Reader View) replaced Mercury for
        // fuller, cleaner extraction. It takes a Document, not an HTML string;
        // relative URLs are resolved later in renderArticle.
        const doc = new DOMParser().parseFromString(data.content, "text/html")
        const result = new Readability(doc).parse()
        if (!result || !result.content || !result.content.trim()) {
            throw new Error("Unable to extract article content")
        }
        return result.content
    }
    return data.content
}

// Common analytics query parameters. Removing them keeps outbound links clean
// and stops referrer-style tracking when the reader loads remote images.
var TRACKING_PARAMS = /^(utm_|fbclid$|gclid$|gclsrc$|mc_cid$|mc_eid$|spm$|ref$|ref_src$|igshid$|mkt_tok$|vero_id$|yclid$|__hstc$|hsCtk$|_ga$)/i

function stripTracking(url) {
    for (const key of Array.from(url.searchParams.keys())) {
        if (TRACKING_PARAMS.test(key)) url.searchParams.delete(key)
    }
    // Some trackers append a bare fragment (#utm_source=... or #ref=...).
    if (TRACKING_PARAMS.test(url.hash.replace(/^#/, "").split("=")[0])) {
        url.hash = ""
    }
    return url
}

// Pixel beacons: 1x1 (or absent-size) images whose URL names a tracker.
// Keep real inline images untouched — never hide article content.
function isTrackingPixel(img, url) {
    const w = parseInt(img.getAttribute("width") || "0", 10)
    const h = parseInt(img.getAttribute("height") || "0", 10)
    const tiny = (w > 0 && w <= 2) || (h > 0 && h <= 2)
    if (!tiny) return false
    return /(track|pixel|beacon|analytics|counter|stat)/i.test(url.href)
}

function postStatus(message) {
    try {
        ArticleStatus.postMessage(message)
    } catch (_) {
        // Channel not attached; ignore.
    }
}

function scrollingElement() {
    return document.scrollingElement || document.documentElement
}

function scrollFraction() {
    const el = scrollingElement()
    const max = el.scrollHeight - el.clientHeight
    if (max <= 0) return 1
    return Math.min(1, Math.max(0, el.scrollTop / max))
}

// Restore the last read position. Images load asynchronously and change the
// document height after first paint, so keep re-applying while the height
// settles (ResizeObserver + load) until the reader touches the page. Our own
// scrollTop assignment fires scroll events too — ignore those by remembering
// the value we set and only treating a real move away from it as user input.
function restoreScrollPosition(fraction) {
    if (!fraction || fraction <= 0.01) return
    let stopped = false
    let lastApplied = -1
    let observer = null
    let finishTimer = 0
    const apply = () => {
        if (stopped) return
        const el = scrollingElement()
        const max = el.scrollHeight - el.clientHeight
        if (max <= 0) return
        // Flag our programmatic scroll so the bar-hiding delta ignores it.
        window.__frliteRestoring = true
        clearTimeout(window.__frliteRestoreFlagTimer)
        window.__frliteRestoreFlagTimer =
            setTimeout(() => { window.__frliteRestoring = false }, 200)
        el.scrollTop = Math.round(max * fraction)
        lastApplied = el.scrollTop
    }
    const cleanup = () => {
        if (stopped) return
        stopped = true
        window.removeEventListener("scroll", onScroll)
        window.removeEventListener("touchstart", onInput, true)
        window.removeEventListener("wheel", onInput, true)
        window.removeEventListener("keydown", onInput, true)
        if (observer) observer.disconnect()
        clearTimeout(finishTimer)
    }
    const onInput = () => { lastApplied = -1; cleanup() }
    const onScroll = () => {
        if (lastApplied < 0 ||
            Math.abs(scrollingElement().scrollTop - lastApplied) > 2) {
            lastApplied = -1
            cleanup()
        }
    }
    window.addEventListener("scroll", onScroll, { passive: true })
    window.addEventListener("touchstart", onInput, { capture: true, passive: true })
    window.addEventListener("wheel", onInput, { capture: true, passive: true })
    window.addEventListener("keydown", onInput, true)
    requestAnimationFrame(apply)
    window.addEventListener("load", () => setTimeout(apply, 200), { once: true })
    if (typeof ResizeObserver !== "undefined") {
        observer = new ResizeObserver(() => apply())
        observer.observe(document.documentElement)
        if (document.body) observer.observe(document.body)
    }
    finishTimer = setTimeout(cleanup, 10000)
}

// Report scroll position (throttled) and the bar-hiding delta. These always
// run so position memory works regardless of the scroll-to-read setting; only
// the read mark below is gated on trackRead.
function setupScrollTracking(trackRead) {
    let sentRead = false
    let lastSave = 0
    let lastY = null
    const markRead = () => {
        if (sentRead || !trackRead) return
        sentRead = true
        postStatus("read")
    }
    const checkShort = () => {
        if (!trackRead) return
        const el = scrollingElement()
        if (el.scrollHeight - el.clientHeight <= 4) markRead()
    }
    if (trackRead) {
        requestAnimationFrame(checkShort)
        window.addEventListener("load", () => setTimeout(checkShort, 300), { once: true })
    }

    window.addEventListener("scroll", () => {
        const el = scrollingElement()
        const y = el.scrollTop
        // Unthrottled and tiny: the native bar mirrors this delta so it hides
        // in sync with the finger instead of jumping after the 400ms save tick.
        if (lastY !== null && y !== lastY && !window.__frliteRestoring) {
            postStatus("scrollDelta:" + (y - lastY).toFixed(1))
        }
        lastY = y
        const f = scrollFraction()
        const now = Date.now()
        if (now - lastSave > 400) {
            lastSave = now
            postStatus("pos:" + f.toFixed(4))
        }
        if (f >= 0.97) markRead()
    }, { passive: true })
}

// Horizontal swipe to move between articles. Kept deliberately conservative so
// it never fires during vertical scrolling or a text selection: the gesture
// must be mostly horizontal and travel a fair distance.
function setupSwipeNavigation() {
    let sx = 0, sy = 0, tracking = false
    document.addEventListener("touchstart", (e) => {
        if (e.touches.length !== 1) { tracking = false; return }
        sx = e.touches[0].clientX
        sy = e.touches[0].clientY
        tracking = true
    }, { passive: true })
    document.addEventListener("touchend", (e) => {
        if (!tracking) return
        tracking = false
        const t = e.changedTouches[0]
        const dx = t.clientX - sx
        const dy = t.clientY - sy
        if (Math.abs(dx) > 70 && Math.abs(dx) > Math.abs(dy) * 1.7) {
            postStatus(dx < 0 ? "swipe:next" : "swipe:prev")
        }
    }, { passive: true })
}

async function renderArticle() {
    const payload = document.getElementById("article-data")
    const data = JSON.parse(payload.textContent)
    payload.remove()
    document.documentElement.style.fontSize = data.fontSize + "px"
    if (data.theme !== null) {
        setArticleTheme(data.theme)
    }
    // Follow the OEM system font weight: body uses the resolved w400 axis,
    // bold elements use the resolved w800 axis (see article.css .sys-wght).
    if (data.wghtBody !== null && data.wghtBody !== undefined) {
        const root = document.documentElement
        root.style.setProperty("--wght-body", String(data.wghtBody))
        if (data.wghtBold !== null && data.wghtBold !== undefined) {
            root.style.setProperty("--wght-bold", String(data.wghtBold))
        }
        root.classList.add("sys-wght")
    }

    const article = await getArticle(data)
    const dom = new DOMParser().parseFromString(data.header, "text/html")
    dom.querySelector("article").innerHTML = article
    for (const script of dom.querySelectorAll("script")) script.remove()
    // Long image-heavy articles otherwise decode every image up front (WebView
    // RAM + open-time jank); only load images as they approach the viewport.
    for (const img of dom.querySelectorAll("img")) {
        if (!img.hasAttribute("loading")) img.setAttribute("loading", "lazy")
        if (!img.hasAttribute("decoding")) img.setAttribute("decoding", "async")
    }
    // WebKit also requires this attribute to keep article videos inline.
    for (const video of dom.querySelectorAll("video")) {
        video.setAttribute("playsinline", "")
    }
    for (const element of dom.querySelectorAll("[src], [href]")) {
        for (const attribute of ["src", "href"]) {
            const value = element.getAttribute(attribute)
            if (value) {
                try {
                    const url = stripTracking(new URL(value, data.url))
                    if (element.tagName === "IMG" && isTrackingPixel(element, url)) {
                        element.remove()
                        break
                    }
                    element.setAttribute(attribute, url.href)
                } catch (_) {
                    // Leave malformed URLs alone without hiding the article.
                }
            }
        }
    }
    const main = document.getElementById("main")
    main.innerHTML = dom.body.innerHTML
    main.classList.add("show")

    // The WebView spans the full screen so content can scroll under the glass
    // bar. Push the article down by the bar height (minus the html margin the
    // stylesheet already applies) so the first lines are never hidden.
    const topInset = data.contentTopInset || 0
    if (topInset > 0) {
        document.body.style.paddingTop = Math.max(0, topInset - 16) + "px"
    }
    // The WebView paints under the floating toolbar (underlap). Reserve the
    // toolbar height at the bottom of the article so its last lines can scroll
    // clear of the bar instead of being covered by it.
    const bottomInset = data.contentBottomInset || 0
    if (bottomInset > 0) {
        document.body.style.paddingBottom = bottomInset + "px"
    }

    // Position memory and the bar-hiding delta are independent from the
    // scroll-to-read toggle (data.trackReading only gates the read mark).
    restoreScrollPosition(data.restorePosition)
    setupScrollTracking(!!data.trackReading)
    if (data.swipeNavigation) {
        setupSwipeNavigation()
    }
}

renderArticle().then(
    () => postStatus("success"),
    () => postStatus("failure"),
)
