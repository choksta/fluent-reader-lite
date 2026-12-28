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
    let saveTimer = null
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
        // Wait for lazy images to settle before deciding the page fits one
        // screen: at first paint an image-only article can still be 0px tall
        // and would otherwise be marked read the moment it opens.
        window.addEventListener("load", () => {
            let tries = 0
            const timer = setInterval(() => {
                const imgs = document.images
                let pending = false
                for (let i = 0; i < imgs.length; i++) {
                    if (!imgs[i].complete) { pending = true; break }
                }
                if (++tries > 40 || !pending) {
                    clearInterval(timer)
                    if (!pending) checkShort()
                }
            }, 250)
        }, { once: true })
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
        // Trailing save: a short scroll inside the throttle window used to be
        // dropped when the reader left the article right after it stopped.
        clearTimeout(saveTimer)
        saveTimer = setTimeout(() => {
            lastSave = Date.now()
            postStatus("pos:" + scrollFraction().toFixed(4))
        }, 350)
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
        if (window.__frliteLightboxOpen) return
        tracking = false
        const t = e.changedTouches[0]
        const dx = t.clientX - sx
        const dy = t.clientY - sy
        if (Math.abs(dx) > 70 && Math.abs(dx) > Math.abs(dy) * 1.7) {
            postStatus(dx < 0 ? "swipe:next" : "swipe:prev")
        }
    }, { passive: true })
}

// Tap an inline image to view it fullscreen. Pinch to zoom, drag to pan when
// zoomed, tap (or the close button) to dismiss.
function setupImageViewer(topInset, bottomInset) {
    var main = document.getElementById("main")
    if (!main || window.__frliteViewerReady) return
    window.__frliteViewerReady = true
    var box = document.createElement("div")
    box.id = "frlite-lightbox"
    // Stay inside the area between the native top bar and bottom toolbar.
    box.style.paddingTop = (topInset || 0) + "px"
    box.style.paddingBottom = (bottomInset || 0) + "px"
    box.style.boxSizing = "border-box"
    var img = document.createElement("img")
    var closeBtn = document.createElement("div")
    closeBtn.className = "lb-close"
    closeBtn.textContent = "\u00d7"
    closeBtn.style.top = ((topInset || 48) + 8) + "px"
    box.appendChild(img)
    box.appendChild(closeBtn)
    document.body.appendChild(box)
    var scale = 1, tx = 0, ty = 0
    var startDist = 0, startScale = 1, startTx = 0, startTy = 0
    var dragStartX = 0, dragStartY = 0, dragTx = 0, dragTy = 0, dragging = false
    var moved = false
    function apply() {
        img.style.transform =
            "translate(" + tx + "px," + ty + "px) scale(" + scale + ")"
    }
    function clampPan() {
        var r = img.getBoundingClientRect()
        var maxX = Math.max(0, (r.width - window.innerWidth) / 2 + 40)
        var maxY = Math.max(0, (r.height - window.innerHeight) / 2 + 40)
        tx = Math.max(-maxX, Math.min(maxX, tx))
        ty = Math.max(-maxY, Math.min(maxY, ty))
    }
    function reset() { scale = 1; tx = 0; ty = 0; apply() }
    function open(src) {
        img.src = src
        reset()
        window.__frliteLightboxOpen = true
        box.classList.add("show")
    }
    function close() {
        box.classList.remove("show")
        img.removeAttribute("src")
        reset()
        window.__frliteLightboxOpen = false
    }
    main.addEventListener("click", function (e) {
        var t = e.target
        if (!t || t.tagName !== "IMG") return
        e.preventDefault()
        e.stopPropagation()
        var src = t.currentSrc || t.src
        if (src) open(src)
    }, true)
    box.addEventListener("touchstart", function (e) {
        if (e.target === closeBtn) return
        if (e.touches.length === 2) {
            var a = e.touches[0], b = e.touches[1]
            startDist = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY)
            startScale = scale
            startTx = tx
            startTy = ty
            moved = true
        } else if (e.touches.length === 1) {
            var t = e.touches[0]
            moved = false
            dragging = true
            dragStartX = t.clientX
            dragStartY = t.clientY
            dragTx = tx
            dragTy = ty
        }
    }, { passive: true })
    box.addEventListener("touchmove", function (e) {
        if (e.touches.length === 2) {
            e.preventDefault()
            var a = e.touches[0], b = e.touches[1]
            var d = Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY)
            if (startDist > 0) {
                scale = Math.max(1, Math.min(4, startScale * d / startDist))
                apply()
            }
            moved = true
        } else if (e.touches.length === 1 && dragging) {
            var t = e.touches[0]
            var dx = t.clientX - dragStartX
            var dy = t.clientY - dragStartY
            if (Math.abs(dx) > 8 || Math.abs(dy) > 8) moved = true
            if (scale > 1.01) {
                e.preventDefault()
                tx = dragTx + dx
                ty = dragTy + dy
                clampPan()
                apply()
            }
        }
    }, { passive: false })
    box.addEventListener("touchend", function (e) {
        // Suppress the synthesized click: it would otherwise land on the
        // article underneath and immediately reopen the viewer (tap on img).
        e.preventDefault()
        if (e.touches.length === 0) {
            dragging = false
            // After a pinch/drag `moved` stays true; the close button must
            // still work regardless of the previous gesture state.
            if (e.target === closeBtn) {
                close()
                return
            }
            if (!moved) {
                if (scale > 1.01) reset()
                else close()
            }
        } else if (e.touches.length === 1) {
            var t = e.touches[0]
            dragStartX = t.clientX
            dragStartY = t.clientY
            dragTx = tx
            dragTy = ty
        }
    }, { passive: false })
    box.addEventListener("click", function (e) {
        // Mouse click (emulator/desktop) or synthesized click after a tap.
        if (e.target === closeBtn) {
            close()
            return
        }
        if (moved) return
        if (scale <= 1.01) close()
    })
}

// Reading typography (font size / line height / margins / justify / serif).
// Also callable in place so the tablet split view updates the open article
// when the settings page changes one of these values.
function applyTypography(t) {
    const root = document.documentElement
    if (t.fontSize) {
        root.style.fontSize = t.fontSize + "px"
    }
    if (t.lineHeight) {
        root.style.setProperty("--article-line-height", String(t.lineHeight))
    }
    if (t.margin) {
        root.style.setProperty("--article-margin", Math.round(t.margin) + "px")
    }
    root.classList.toggle("justify", !!t.justify)
    root.classList.toggle("serif", !!t.serif)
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

    applyTypography(data)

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
    setupImageViewer(data.contentTopInset || 0, data.contentBottomInset || 0)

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
