import 'dart:convert';
import 'dart:io';

import 'package:fluent_reader_lite/components/article_focus_controls.dart';
import 'package:fluent_reader_lite/components/article_focus_scope.dart';
import 'package:fluent_reader_lite/components/article_skeleton.dart';
import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/reader_bar.dart';
import 'package:fluent_reader_lite/components/reader_webview.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/models/feed.dart';
import 'package:fluent_reader_lite/models/feeds_model.dart';
import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/models/items_model.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/models/sources_model.dart';
import 'package:fluent_reader_lite/utils/article.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:fluent_reader_lite/utils/system_font_weight.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tuple/tuple.dart';
import 'package:fluent_reader_lite/components/cupertino_toolbar.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

typedef ArticleSelection = ({String? itemId, RSSFeed feed});

class ArticlePage extends StatefulWidget {
  static final GlobalKey<ArticlePageState> state = GlobalKey();
  static final _selection = ValueNotifier<ArticleSelection?>(null);
  static ValueListenable<ArticleSelection?> get selection => _selection;

  // Route creation and disposal can happen during a build. Publish the active
  // article after the frame so the list can safely update its selection.
  static void _scheduleSelectionUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _selection.value = state.currentState?._selection;
    });
  }

  ArticlePage() : super(key: state);

  @override
  ArticlePageState createState() => ArticlePageState();
}

enum _ArticleLoadState { Loading, Success, Failure }

class ArticlePageState extends State<ArticlePage> {
  final _shareButtonKey = GlobalKey();
  WebViewController? _controller;
  bool _pagePaddingInjected = false;
  final _articleBarHide = ValueNotifier<double>(0);
  // Lightweight feedback while switching articles/modes after the first render:
  // the reused WebView keeps showing the old page until the new one is ready,
  // so a delayed small spinner gives a clear "loading" cue without covering it.
  final _switchLoading = ValueNotifier<bool>(false);
  Brightness? _brightness;
  int requestId = 0;
  _ArticleLoadState loaded = _ArticleLoadState.Loading;
  // Once the first article rendered, keep the WebView visible across switches.
  // Flipping the stack back to the spinner made it blink on every switch.
  bool _everLoaded = false;
  bool navigated = false;
  SourceOpenTarget? _target;
  String? iid;
  bool? isSourceFeed;
  late RSSFeed _feed;
  // Reading position for the raw webpage layout, restored in onPageFinished
  // (the page must have laid out before we can scroll it).
  double _rawRestoreFraction = 0;

  ArticleSelection get _selection => (itemId: iid, feed: _feed);

  void _setFeed(bool isSource) {
    isSourceFeed = isSource;
    _feed = isSource
        ? (Global.feedsModel!.source ?? Global.feedsModel!.all)
        : Global.feedsModel!.all;
  }

  void loadNewItem(String? id, {bool? isSource}) {
    ArticleFocusScope.maybeOf(context)?.showArticle();
    requestId += 1;
    _beginSwitchLoading(requestId);
    // With scroll-to-read enabled, mark read is deferred to the reader
    // reaching the end (reported from article.js) instead of on open.
    final opening = id == null ? null : Global.itemsModel!.getItem(id);
    if (!Store.getScrollRead() && opening != null && !opening.hasRead) {
      Global.itemsModel!.updateItem(id, read: true);
    }
    setState(() {
      iid = id;
      loaded = _ArticleLoadState.Loading;
      navigated = false;
      _target = null;
      if (isSource != null) _setFeed(isSource);
    });
    ArticlePage._selection.value = _selection;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (iid == null) {
      final arguments =
          ModalRoute.of(context)!.settings.arguments as Tuple2<String, bool>;
      iid = arguments.item1;
      _setFeed(arguments.item2);
      // Mark the initially opened article read unless scroll-to-read defers it.
      // Deep links can reference an item that was since removed — guard it.
      final opened = Global.itemsModel!.getItem(iid);
      if (!Store.getScrollRead() && opened != null && !opened.hasRead) {
        Global.itemsModel!.updateItem(iid, read: true);
      }
      ArticlePage._scheduleSelectionUpdate();
    }
    final brightness = CupertinoTheme.brightnessOf(context);
    if (_brightness == brightness) return;
    _brightness = brightness;
    if (_controller != null) _setWebViewBackground(_controller!);
    _updateArticleTheme();
  }

  void _beginSwitchLoading(int currId) {
    if (!_everLoaded) return;
    _switchLoading.value = false;
    Future<void>.delayed(const Duration(milliseconds: 120), () {
      if (!mounted || currId != requestId) return;
      if (loaded == _ArticleLoadState.Loading) _switchLoading.value = true;
    });
  }

  void _endSwitchLoading() {
    if (_switchLoading.value) _switchLoading.value = false;
  }

  @override
  void dispose() {
    requestId += 1;
    // Drop the (now shared) controller reference so its platform WebView can be
    // collected once the widget subtree is gone.
    _controller = null;
    _switchLoading.dispose();
    ArticlePage._scheduleSelectionUpdate();
    super.dispose();
  }

  Color get _backgroundColor => _brightness == Brightness.dark
      ? CupertinoColors.black
      : CupertinoColors.white;

  Future<void> _setWebViewBackground(WebViewController controller) async {
    // On iOS setBackgroundColor makes WKWebView non-opaque, which makes
    // WebKit choose a black scroll indicator even over a dark document.
    // Keep it opaque and let the HTML's first-paint background set the theme.
    if (defaultTargetPlatform == TargetPlatform.iOS) return;
    await controller.setBackgroundColor(_backgroundColor);
  }

  void _updateArticleTheme() {
    if (_target == SourceOpenTarget.Local ||
        _target == SourceOpenTarget.FullContent) {
      _controller?.runJavaScript(
        'if (typeof setArticleTheme === "function") '
        'setArticleTheme(${_brightness!.index});',
      );
    }
  }

  Future<void> _goPrev() async {
    final feed = _feed;
    final idx = feed.iids.indexOf(iid);
    if (idx <= 0) return;
    loadNewItem(feed.iids[idx - 1]);
  }

  Future<void> _goNext() async {
    final feed = _feed;
    var idx = feed.iids.indexOf(iid);
    if (idx == -1 || (idx == feed.iids.length - 1 && feed.allLoaded)) return;
    if (idx == feed.iids.length - 1) {
      await feed.loadMore();
      idx = feed.iids.indexOf(iid);
    }
    if (idx != feed.iids.length - 1) {
      loadNewItem(feed.iids[idx + 1]);
    }
  }

  Future<void> _onArticleMessage(String message) async {
    // The scroll delta drives the bar in every mode, including raw webpages —
    // keep it ahead of the reader-only guard below.
    if (message.startsWith('scrollDelta:')) {
      final d = double.tryParse(message.substring('scrollDelta:'.length)) ?? 0;
      _articleBarHide.value = (_articleBarHide.value + d).clamp(0, 120);
      return;
    }
    // Raw webpage position memory uses its own key ("raw:<iid>") so it never
    // clobbers the reader-template fraction (the two layouts differ).
    if (message.startsWith('posraw:')) {
      final fraction = double.tryParse(message.substring('posraw:'.length));
      final currentIid = iid;
      if (fraction != null && currentIid != null) {
        Store.setReadPosition('raw:$currentIid', fraction);
      }
      return;
    }
    if (_target != SourceOpenTarget.Local &&
        _target != SourceOpenTarget.FullContent) return;
    // Drop position / read reports from the outgoing document while the next
    // article is still loading — otherwise a stale pos would land on the new
    // article's id.
    if (loaded != _ArticleLoadState.Success) return;
    if (message == 'read') {
      final item = Global.itemsModel!.getItem(iid);
      if (item != null && !item.hasRead) {
        Global.itemsModel!.updateItem(iid, read: true);
      }
    } else if (message.startsWith('pos:')) {
      final fraction = double.tryParse(message.substring(4));
      final currentIid = iid;
      if (fraction != null && currentIid != null) {
        Store.setReadPosition(currentIid, fraction);
      }
    } else if (message == 'swipe:next') {
      _goNext();
    } else if (message == 'swipe:prev') {
      _goPrev();
    }
  }

  Future<WebViewController> getNewWebviewController() async {
    // Reuse the platform WebView across article switches. Building a fresh
    // controller per article meant every swipe tore down and re-created a
    // native WebView, which is the single biggest source of lag in the
    // swipe-between-articles flow. The callbacks below deliberately read
    // `requestId` (a field) instead of capturing a value, so one controller can
    // serve every article.
    final existing = _controller;
    if (existing != null) return existing;
    final params = WebViewPlatform.instance is WebKitWebViewPlatform
        ? WebKitWebViewControllerCreationParams(
            allowsInlineMediaPlayback: true,
            mediaTypesRequiringUserAction: const {
              PlaybackMediaTypes.audio,
              PlaybackMediaTypes.video,
            },
          )
        : const PlatformWebViewControllerCreationParams();
    final controller = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'ArticleStatus',
        onMessageReceived: (message) {
          // scrollDelta drives the bar in every mode, including raw pages.
          // Read it before the reader-only guard drops everything else.
          if (message.message.startsWith('scrollDelta:')) {
            _onArticleMessage(message.message);
            return;
          }
          if (message.message.startsWith('posraw:')) {
            _onArticleMessage(message.message);
            return;
          }
          if (_target != SourceOpenTarget.Local &&
              _target != SourceOpenTarget.FullContent)
            return;
          if (message.message == 'success') {
            _setLoadState(requestId, _ArticleLoadState.Success);
          } else if (message.message == 'failure') {
            _setLoadState(requestId, _ArticleLoadState.Failure);
          } else {
            _onArticleMessage(message.message);
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            _pagePaddingInjected = false;
            if (mounted) _onPageReady();
            // Inject padding and system font weight as a stylesheet attached to
            // documentElement before <body> exists. Setting body padding later
            // via a 50ms polling loop made already-painted content jump down.
            if (mounted && _rawWebPage) {
              _injectRawPagePadding();
              _injectRawFontWeight();
            }
          },
          onPageFinished: (_) {
            if (mounted) _onWebpageReady();
            // Defer the full-DOM fixed-bar scan until the document is ready:
            // running it during first paint competed with publisher lazy-load
            // and caused visible frame drops right after opening an article.
            if (mounted && _rawWebPage) {
              _injectRawBarShift();
              _injectRawScrollHook();
            }
            // Re-inject on every finish: publisher pages often redirect or
            // reload once (www -> m, consent bounce). The JS guard skips the
            // same document; a fresh document gets the restore again.
            if (mounted && _rawWebPage) {
              _injectRawRestore(_rawRestoreFraction);
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) {
              _setLoadState(requestId, _ArticleLoadState.Failure);
            }
          },
          onNavigationRequest: (request) {
            if (!mounted) return NavigationDecision.prevent;
            return _onNavigate(request);
          },
        ),
      );
    // Configure the canvas before attaching or navigating the WebView.
    await _setWebViewBackground(controller);
    return controller;
  }

  void _injectRawScrollHook() {
    if (!mounted) return;
    // Capture-phase listeners catch nested scroll; the timer also reads every
    // iframe's scrollY as a fallback. Cross-origin frames throw on access and
    // are skipped — only frames we can read can drive the bar. The same timer
    // reports the reading position (throttled, as a 0..1 fraction).
    _controller?.runJavaScript(
      '(function(){if(window.__barScrollHooked)return;'
      'window.__barScrollHooked=true;var lastY=null;var lastSave=0;var lastF=null;'
      // One scroll fires report() from both document and window capture
      // listeners; coalesce deltas to a single message per frame.
      'var pd=0,ds=false;'
      'function fd(){ds=false;if(pd!==0){'
      'ArticleStatus.postMessage("scrollDelta:"+pd.toFixed(1));pd=0;}}'
      'function pos(d){try{return Math.max('
      'd.documentElement&&d.documentElement.scrollTop||0,'
      'd.body&&d.body.scrollTop||0,'
      'd.defaultView&&d.defaultView.scrollY||0)}catch(e){return 0}}'
      'function frac(){var se=document.scrollingElement||document.documentElement;'
      'var max=(se.scrollHeight||0)-(se.clientHeight||0);'
      'if(max<=0)return -1;return Math.min(1,Math.max(0,pos(document)/max));}'
      'function report(){var y=pos(document);'
      'var fs=document.getElementsByTagName("iframe");'
      'if(fs.length){for(var i=0;i<fs.length;i++){try{var d=fs[i].contentDocument;'
      'if(d)y=Math.max(y,pos(d))}catch(e){}}}'
      'if(lastY!==null&&y!==lastY&&!window.__frliteRawRestoring){'
      'pd+=y-lastY;if(!ds){ds=true;requestAnimationFrame(fd);}}lastY=y;'
      'var now=Date.now();'
      'if(window.__frliteRawPos&&now-lastSave>400){lastSave=now;var f=frac();'
      'if(f>=0&&(lastF===null||Math.abs(f-lastF)>0.004)){lastF=f;'
      'ArticleStatus.postMessage("posraw:"+f.toFixed(4));}}}'
      // One scroll event reaches report() from both the document and window
      // capture listeners; coalesce all of them to one DOM read per frame.
      'var rp=false;'
      'function schedule(){if(rp)return;rp=true;'
      'requestAnimationFrame(function(){rp=false;report();});}'
      'function hookFrames(){var fs=document.getElementsByTagName("iframe");'
      'for(var i=0;i<fs.length;i++){try{var d=fs[i].contentDocument;'
      'if(!d)continue;d.addEventListener("scroll",schedule,true);'
      'if(d.defaultView)d.defaultView.addEventListener('
      '"scroll",schedule,{passive:true,capture:true})}catch(e){}}}'
      'document.addEventListener("scroll",schedule,true);'
      'window.addEventListener("scroll",schedule,{passive:true,capture:true});'
      'window.addEventListener("load",hookFrames,{passive:true});'
      'setInterval(report,300);})();',
    );
  }

  /// Restore the last reading position on a raw publisher page. Same strategy
  /// as the reader template: apply the fraction, keep re-applying while
  /// images/asynchronous content change the height (ResizeObserver), and stop
  /// as soon as the reader scrolls or touches the page themselves.
  void _injectRawRestore(double fraction) {
    if (!mounted) return;
    // Position reporting only switches on (window.__frliteRawPos) once the
    // restore is applied — or immediately when there is nothing to restore.
    // Reporting before the restore would send the pre-restore 0/1 fraction
    // and wipe the saved position (Store drops fractions <= 0.01 / >= 0.995).
    _controller?.runJavaScript(
      '(function(){var f=${fraction.toStringAsFixed(4)};'
      'if(!(f>0.01)){window.__frliteRawPos=true;return;}'
      'if(window.__frliteRawRestored)return;window.__frliteRawRestored=true;'
      'var stopped=false;var lastApplied=-1;var observer=null;var timer=0;'
      'function se(){return document.scrollingElement||document.documentElement;}'
      'function apply(){if(stopped)return;var el=se();'
      'var max=(el.scrollHeight||0)-(el.clientHeight||0);if(max<=0)return;'
      'window.__frliteRawRestoring=true;clearTimeout(window.__frliteRawRestoreFlag);'
      'window.__frliteRawRestoreFlag=setTimeout(function(){'
      'window.__frliteRawRestoring=false;},200);'
      'el.scrollTop=Math.round(max*f);lastApplied=el.scrollTop;'
      'window.__frliteRawPos=true;}'
      'function cleanup(){if(stopped)return;stopped=true;'
      'window.__frliteRawPos=true;'
      'window.removeEventListener("scroll",onScroll);'
      'window.removeEventListener("touchstart",onInput,true);'
      'window.removeEventListener("wheel",onInput,true);'
      'window.removeEventListener("keydown",onInput,true);'
      'if(observer)observer.disconnect();clearTimeout(timer);}'
      'function onInput(){lastApplied=-1;cleanup();}'
      'function onScroll(){var el=se();'
      'if(lastApplied<0||Math.abs(el.scrollTop-lastApplied)>2){'
      'lastApplied=-1;cleanup();}}'
      'window.addEventListener("scroll",onScroll,{passive:true});'
      'window.addEventListener("touchstart",onInput,{capture:true,passive:true});'
      'window.addEventListener("wheel",onInput,{capture:true,passive:true});'
      'window.addEventListener("keydown",onInput,true);'
      'requestAnimationFrame(apply);'
      'window.addEventListener("load",function(){setTimeout(apply,200);},{once:true});'
      'if(typeof ResizeObserver!=="undefined"){'
      'var lastMax=-1;'
      'observer=new ResizeObserver(function(){'
      'var el=se();var max=(el.scrollHeight||0)-(el.clientHeight||0);'
      'if(lastMax>=0&&Math.abs(max-lastMax)<Math.max(40,lastMax*0.05))return;'
      'lastMax=max;apply();});'
      'observer.observe(document.documentElement);'
      'if(document.body)observer.observe(document.body);}'
      'timer=setTimeout(cleanup,4000);})();',
    );
  }

  void _injectRawPagePadding() {
    if (_pagePaddingInjected || !mounted) return;
    _pagePaddingInjected = true;
    final p = MediaQuery.paddingOf(context);
    final top = (p.top + kMinInteractiveDimensionCupertino).toInt();
    final toolbarHeight = (Global.isTablet(context) ? 50.0 : 44.0).toInt();
    final bottom = readerBarBlurEnabled ? toolbarHeight + p.bottom.toInt() : 0;
    _controller?.runJavaScript(
      '(function(){'
      // Attach the padding as a stylesheet on documentElement immediately,
      // before <body> exists: body is born with the correct padding instead of
      // painting once at the top and jumping down when a polling tick fires.
      'var st=document.getElementById("frlite-pad");'
      'if(!st){st=document.createElement("style");st.id="frlite-pad";'
      'st.textContent="body{padding-top:${top}px!important;padding-bottom:${bottom}px!important}";'
      '(document.head||document.documentElement).appendChild(st);}'
      'function pad(){var b=document.body;if(!b)return false;'
      'b.style.setProperty("padding-top","${top}px","important");'
      'b.style.setProperty("padding-bottom","${bottom}px","important");'
      'return true;}'
      'pad();})();',
    );
  }

  /// Shift publisher pinned bottom bars (comment/compose/back-to-top) above
  /// our floating toolbar. Runs after onPageFinished so the full-DOM
  /// getComputedStyle scan never competes with first-paint lazy loading.
  void _injectRawBarShift() {
    if (!mounted) return;
    final toolbarHeight = (Global.isTablet(context) ? 50.0 : 44.0).toInt();
    _controller?.runJavaScript(
      '(function(){if(window.__frliteBarShifted)return;'
      'window.__frliteBarShifted=true;'
      'function shift(){var all=document.querySelectorAll("body *");'
      'var found=0;'
      'for(var i=0;i<all.length;i++){var e=all[i];'
      'if(e.getAttribute("data-bar-shifted"))continue;'
      'var cs=window.getComputedStyle(e);'
      'if(cs.position==="fixed"&&parseFloat(cs.bottom)<=1){'
      'e.style.setProperty("transform","translateY(-${toolbarHeight}px)","important");'
      'e.setAttribute("data-bar-shifted","1");found++;}}'
      'return found;}'
      'var m=0,miss=0,u=setInterval(function(){'
      'var n=shift();miss=n>0?0:miss+1;'
      'if(++m>3||miss>=2)clearInterval(u)},200);})();',
    );
  }

  /// Raw publisher pages are rendered by the WebView's own CSS, so their text
  /// does not inherit Flutter's system-weight handling. Inject matching
  /// `font-variation-settings` rules: body text follows the system base, and
  /// the common bold tags follow the system's bold level.
  void _injectRawFontWeight() {
    if (!mounted) return;
    final body = wghtForLogical(400);
    if (body == null) {
      _controller?.runJavaScript(
        '(function(){var s=document.getElementById("frlite-wght");'
        'if(s)s.remove();})();',
      );
      return;
    }
    final bold = wghtForLogical(700) ?? body;
    final css = 'html{font-variation-settings:"wght" ${body.toInt()} !important}'
        'b,strong,h1,h2,h3,h4,h5,h6{font-variation-settings:"wght" ${bold.toInt()} !important}';
    _controller?.runJavaScript(
      '(function(){var css=`$css`;'
      'function apply(){var d=document.documentElement;if(!d)return false;'
      'var s=document.getElementById("frlite-wght");'
      'if(!s){s=document.createElement("style");s.id="frlite-wght";'
      '(document.head||d).appendChild(s);}'
      's.textContent=css;return true;}'
      'if(!apply()){var n=0,t=setInterval(function(){'
      'if(apply()||++n>40)clearInterval(t)},100);}'
      '})();',
    );
  }

  /// Re-apply the system font weight to the open article after it changed
  /// while the app was in the background (the WebView never inherits
  /// Flutter's text styles). Template pages update their CSS variables in
  /// place instead of reloading, preserving scroll position and any fetched
  /// full-content HTML.
  void onSystemWghtChanged() {
    final target = _target;
    if (target == null) return;
    if (target == SourceOpenTarget.Local ||
        target == SourceOpenTarget.FullContent) {
      final body = wghtForLogical(400);
      final bold = wghtForLogical(800);
      final js = body == null
          ? 'document.documentElement.classList.remove("sys-wght")'
          : '(function(){var r=document.documentElement;'
              'r.style.setProperty("--wght-body","${body.toInt()}");'
              '${bold == null ? '' : 'r.style.setProperty("--wght-bold","${bold.toInt()}");'}'
              'r.classList.add("sys-wght");})()';
      _controller?.runJavaScript(js);
    } else {
      _injectRawFontWeight();
    }
  }

  void _setLoadState(int currId, _ArticleLoadState state) {
    if (!mounted || currId != requestId) return;
    _endSwitchLoading();
    setState(() {
      loaded = state;
      navigated = state == _ArticleLoadState.Success;
      if (state == _ArticleLoadState.Success) _everLoaded = true;
    });
  }

  void loadRequest(Uri uri, {double restoreFraction = 0}) async {
    final currId = requestId;
    _rawRestoreFraction = restoreFraction;
    try {
      final controller = await getNewWebviewController();
      if (!mounted || currId != requestId) return;
      setState(() => _controller = controller);
      await controller.loadRequest(uri);
    } catch (_) {
      _setLoadState(currId, _ArticleLoadState.Failure);
    }
  }

  Future<NavigationDecision> _onNavigate(NavigationRequest request) async {
    if (navigated && request.isMainFrame) {
      final internal = Global.globalModel!.inAppBrowser;
      if (internal) {
        await launch(
          request.url,
          forceSafariVC: true,
          forceWebView: true,
        );
      } else {
        await Utils.launchSafe(request.url, context);
      }
      return NavigationDecision.prevent;
    } else {
      return NavigationDecision.navigate;
    }
  }

  void _loadHtml(RSSItem item, RSSSource? source, {loadFull = false}) async {
    final currId = requestId;
    if (loadFull) setState(() {});
    try {
      var content = item.content;
      if (loadFull) {
        // Show the skeleton while fetching full content (up to 30 s on a slow
        // site); without this, switching modes looks like a frozen screen.
        _everLoaded = false;
        loaded = _ArticleLoadState.Loading;
        // Many sites reject non-browser UAs; use the same one as local feed
        // fetching so full-text mode works on the same hosts as RSS mode.
        final response = await http
            .get(
              Uri.parse(item.link),
              headers: {
                'user-agent':
                    'Mozilla/5.0 (compatible; FluentReaderLite/1.1; +https://github.com/yang991178/fluent-reader-lite)',
              },
            )
            .timeout(const Duration(seconds: 30));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('Article request failed: ${response.statusCode}');
        }
        content = decodeArticleResponse(response);
      }
      final template = await rootBundle.loadString(
        'assets/article/article.html',
      );
      if (!mounted || currId != requestId) return;
      final creator = item.creator;
      var h =
          '<p id="source">${htmlEscape.convert(source?.name ?? '')}'
          '${creator != null && creator.isNotEmpty ? ' / ' + htmlEscape.convert(creator) : ''}</p>';
      h += '<p id="title">${htmlEscape.convert(item.title)}</p>';
      h +=
          '<p id="date">${DateFormat.yMd(Localizations.localeOf(context).toString()).add_Hm().format(item.date)}</p>';
      h += '<article></article>';
      // The WebView fills the screen so scrolling content can pass under the
      // glass bar, but the article body itself must start below the bar or the
      // first lines are hidden. Push the body down by the bar's height.
      final media = MediaQuery.of(context);
      final contentTopInset =
          media.padding.top + kMinInteractiveDimensionCupertino;
      // The toolbar is a real bar below the WebView (underlap), so the article
      // body needs a matching bottom pad or its last lines hide behind it.
      final toolbarHeight = Global.isTablet(context) ? 50.0 : 44.0;
      final contentBottomInset =
          (readerBarBlurEnabled ? toolbarHeight : 0) + media.padding.bottom;
      final document = buildArticleDocument(template, {
        'content': content,
        'header': h,
        'fontSize': Store.getArticleFontSize(),
        'url': item.link,
        'fullContent': loadFull,
        'theme': _brightness!.index,
        'trackReading': Store.getScrollRead(),
        'restorePosition': Store.getReadPosition(item.id),
        'lineHeight': Store.getArticleLineHeight(),
        'margin': Store.getArticleMargin(),
        'justify': Store.getArticleJustify(),
        'serif': Store.getArticleSerif(),
        'swipeNavigation': Store.getSwipeNav(),
        'contentTopInset': contentTopInset,
        'contentBottomInset': contentBottomInset,
        'wghtBody': wghtForLogical(400),
        'wghtBold': wghtForLogical(800),
      });
      final controller = await getNewWebviewController();
      if (!mounted || currId != requestId) return;
      setState(() {
        _controller = controller;
      });
      // Pass the document as data rather than expanding it into a navigation
      // URL, which can exceed WebView limits on large publisher pages.
      await controller.loadHtmlString(
        document,
        baseUrl: 'http://127.0.0.1:9000/article/',
      );
    } catch (_) {
      _setLoadState(currId, _ArticleLoadState.Failure);
    }
  }

  void _onPageReady() {
    if (_target == SourceOpenTarget.Local ||
        _target == SourceOpenTarget.FullContent)
      return;
    _endSwitchLoading();
    setState(() {
      loaded = _ArticleLoadState.Success;
      _everLoaded = true;
    });
  }

  void _onWebpageReady() {
    _updateArticleTheme();
    if (loaded == _ArticleLoadState.Success) navigated = true;
  }

  void _setOpenTarget(RSSSource? source, {SourceOpenTarget? target}) {
    setState(() {
      _target = target ?? source?.openTarget ?? SourceOpenTarget.Local;
    });
  }

  /// Switching the layout inside the reader is remembered on the source's
  /// openTarget, so reopening an article (or the next one) keeps the mode
  /// the reader just chose instead of snapping back to the source default.
  void _changeOpenTarget(
    RSSItem item,
    RSSSource? source,
    SourceOpenTarget target,
  ) {
    _setOpenTarget(source, target: target);
    _loadOpenTarget(item, source);
    if (source != null && source.openTarget != target) {
      Global.sourcesModel!.put(source.clone()..openTarget = target);
    }
  }

  /// True when the WebView shows a raw publisher page instead of one of our
  /// reader layouts. Those pages cannot be told about our floating bars, so the
  /// WebView reserves their height.
  bool get _rawWebPage =>
      _target == SourceOpenTarget.Webpage ||
      _target == SourceOpenTarget.External;

  /// IT之家's RSS links point to www.ithome.com; on mobile UA its ua.min.js
  /// client-side redirects to m.ithome.com, which costs a whole extra desktop
  /// page load (HTML + scripts) before the mobile article even starts. Go
  /// straight to the mobile URL using the site's own mapping.
  Uri _rawRequestUri(String link) {
    final uri = Uri.tryParse(link);
    if (uri != null && uri.host == 'www.ithome.com') {
      final m = RegExp(r'^/(\d+)/(\d+)/(\d+)\.htm$')
          .firstMatch(uri.path);
      if (m != null) {
        return Uri.parse(
          'https://m.ithome.com/html/${m.group(1)}${m.group(2)}${m.group(3)}.htm',
        );
      }
    }
    if (uri != null &&
        (uri.host == 'news.mydrivers.com' || uri.host == 'www.mydrivers.com')) {
      final m = RegExp(r'^/\d+/\d+/(\d+)\.htm$').firstMatch(uri.path);
      if (m != null) {
        return Uri.parse(
          'https://m.mydrivers.com/newsview/${m.group(1)}.html',
        );
      }
    }
    return Uri.parse(link);
  }

  void _loadOpenTarget(RSSItem item, RSSSource? source) {
    requestId += 1;
    _beginSwitchLoading(requestId);
    loaded = _ArticleLoadState.Loading;
    navigated = false;
    // Reset any bar hide from the previous mode so switching reader <-> webpage
    // does not make the bar jump into or out of view.
    _articleBarHide.value = 0;
    switch (_target) {
      case SourceOpenTarget.Local:
        _loadHtml(item, source);
        break;
      case SourceOpenTarget.FullContent:
        _loadHtml(item, source, loadFull: true);
        break;
      case SourceOpenTarget.Webpage:
      case SourceOpenTarget.External:
        loadRequest(
          _rawRequestUri(item.link),
          restoreFraction: Store.getReadPosition('raw:${item.id}'),
        );
        break;
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final focus = ArticleFocusScope.maybeOf(context);
    final resolvedDarkGrey = MyColors.dynamicDarkGrey.resolveFrom(context);
    final viewOptions = {
      0: Padding(
        child: Icon(
          Icons.rss_feed,
          color: resolvedDarkGrey,
          semanticLabel: S.of(context).rssText,
        ),
        padding: EdgeInsets.symmetric(horizontal: 8),
      ),
      1: Icon(
        Icons.article_outlined,
        color: resolvedDarkGrey,
        semanticLabel: S.of(context).loadFull,
      ),
      2: Icon(
        Icons.language,
        color: resolvedDarkGrey,
        semanticLabel: S.of(context).loadWebpage,
      ),
    };
    return Selector2<ItemsModel, SourcesModel, Tuple2<RSSItem?, RSSSource?>>(
      selector: (context, itemsModel, sourcesModel) {
        // The item can be gone (deep link into a purged item), so keep the
        // tuple nullable and let the builder show an empty state instead of
        // crashing the whole reader.
        var item = itemsModel.getItem(iid);
        var source = item == null ? null : sourcesModel.getSource(item.source);
        return Tuple2(item, source);
      },
      builder: (context, tuple, child) {
        var item = tuple.item1;
        var source = tuple.item2;
        if (item == null) return const SizedBox.shrink();
        if (_target == null) {
          _target = source?.openTarget ?? SourceOpenTarget.Local;
          _loadOpenTarget(item, source);
        }
        final body = Stack(children: [
          SafeArea(
          top: !readerBarBlurEnabled,
          child: Builder(
            builder: (context) {
              final insets = readerBarBlurEnabled
                  ? MediaQuery.paddingOf(context)
                  : EdgeInsets.zero;
              return IndexedStack(
                // Keep the WebView mounted after the first render so switching
                // articles does not flip to the spinner and back (the blink).
                index: loaded == _ArticleLoadState.Failure
                    ? 2
                    : (_everLoaded ? 1 : loaded.index),
                children: [
                  ArticleSkeleton(
                    title: item.title,
                    sourceName: source?.name,
                  ),
                  if (_controller != null)
                    ReaderWebView(
                      // A stable key keeps the platform view attached to the
                      // reused controller. Keying by requestId used to force a
                      // full teardown on every article switch. No view insets:
                      // reader pages pad from JS and raw pages get theirs in
                      // onPageFinished, so the bar area keeps showing content.
                      viewKey: const ValueKey("article-webview"),
                      controller: _controller!,
                    )
                  else
                    const SizedBox.shrink(),
                  Padding(
                    padding: insets,
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            S.of(context).wentWrong,
                            style: TextStyle(
                              color: CupertinoColors.label.resolveFrom(context),
                            ),
                          ),
                          CupertinoButton(
                            child: Text(S.of(context).retry),
                            onPressed: () {
                              _loadOpenTarget(item, source);
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          bottom: false,
          ),
          // Delayed, non-blocking cue when switching between already-rendered
          // articles/modes. The old page stays readable underneath.
          IgnorePointer(
            child: ValueListenableBuilder<bool>(
              valueListenable: _switchLoading,
              builder: (context, active, _) {
                if (!active) return const SizedBox.shrink();
                // Below the overlapping navigation bar (segmented control), so
                // the cue is never hidden behind it.
                final top = MediaQuery.paddingOf(context).top + 220;
                return Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: EdgeInsets.only(top: top),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemBackground
                            .resolveFrom(context)
                            .withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const CupertinoActivityIndicator(radius: 8),
                    ),
                  ),
                );
              },
            ),
          ),
        ]);
        return PopScope(
          canPop: focus?.enabled != true || focus!.listVisible,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop && focus?.enabled == true) focus!.showList();
          },
          child: ReaderPageScaffold(
            keepMiddle: true,
            underlapNavigationBar: true,
            navigationBarHide: _articleBarHide,
            navigationBar: CupertinoNavigationBar(
              padding: EdgeInsetsDirectional.zero,
              backgroundColor: readerBarColor(context),
              border: readerBarBorder(context),
              automaticBackgroundVisibility: false,
              leading: focus?.enabled == true
                  ? ArticlePaneButton(onPressed: focus!.showList)
                  : null,
              trailing: focus?.available == true
                  ? ArticleFocusToggle(
                      enabled: focus!.enabled,
                      onPressed: focus.toggle,
                    )
                  : null,
              middle: CupertinoSlidingSegmentedControl(
                children: viewOptions,
                onValueChanged: (dynamic v) {
                  _changeOpenTarget(item, source, SourceOpenTarget.values[v]);
                },
                groupValue: _target!.index,
              ),
            ),
            child: Consumer<FeedsModel>(
              child: body,
              builder: (context, feedsModel, child) {
                final feed = _feed;
                var idx = feed.iids.indexOf(iid);
                return CupertinoToolbar(
                  items: [
                    CupertinoToolbarItem(
                      icon: item.hasRead
                          ? CupertinoIcons.circle
                          : CupertinoIcons.smallcircle_fill_circle,
                      semanticLabel: item.hasRead
                          ? S.of(context).markUnread
                          : S.of(context).markRead,
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        Global.itemsModel!.updateItem(
                          item.id,
                          read: !item.hasRead,
                        );
                      },
                    ),
                    CupertinoToolbarItem(
                      icon: item.starred
                          ? CupertinoIcons.star_fill
                          : CupertinoIcons.star,
                      semanticLabel: item.starred
                          ? S.of(context).unstar
                          : S.of(context).star,
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        Global.itemsModel!.updateItem(
                          item.id,
                          starred: !item.starred,
                        );
                      },
                    ),
                    CupertinoToolbarItem(
                      key: _shareButtonKey,
                      icon: CupertinoIcons.share,
                      semanticLabel: S.of(context).share,
                      onPressed: () {
                        final button =
                            _shareButtonKey.currentContext!.findRenderObject()
                                as RenderBox;
                        SharePlus.instance.share(
                          ShareParams(
                            text: "${item.title}\n${item.link}",
                            sharePositionOrigin:
                                button.localToGlobal(Offset.zero) & button.size,
                          ),
                        );
                      },
                    ),
                  ],
                  trailingItems: [
                    CupertinoToolbarItem(
                      icon: CupertinoIcons.chevron_up,
                      semanticLabel: S.of(context).prev,
                      onPressed: idx <= 0 ? null : _goPrev,
                    ),
                    CupertinoToolbarItem(
                      icon: CupertinoIcons.chevron_down,
                      semanticLabel: S.of(context).next,
                      onPressed:
                          (idx == -1 ||
                              (idx == feed.iids.length - 1 && feed.allLoaded))
                          ? null
                          : _goNext,
                    ),
                  ],
                  body: child!,
                );
              },
            ),
          ),
        );
      },
    );
  }
}
