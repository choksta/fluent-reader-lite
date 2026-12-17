import 'dart:convert';
import 'dart:io';

import 'package:fluent_reader_lite/components/article_focus_controls.dart';
import 'package:fluent_reader_lite/components/article_focus_scope.dart';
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

  @override
  void dispose() {
    requestId += 1;
    // Drop the (now shared) controller reference so its platform WebView can be
    // collected once the widget subtree is gone.
    _controller = null;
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
    if (_target != SourceOpenTarget.Local &&
        _target != SourceOpenTarget.FullContent) return;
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
            // Inject padding as soon as the document starts, before first
            // paint. Doing it in onPageFinished relaid out the page and showed
            // as a visible top jump when switching modes.
            if (mounted && _rawWebPage) {
              _injectRawPagePadding();
              _injectRawScrollHook();
              _injectRawFontWeight();
            }
          },
          onPageFinished: (_) {
            if (mounted) _onWebpageReady();
            // Raw pages get their padding from JS, like the reader layouts do.
            // Keeping the WebView full-screen means the bar area still shows
            // page content through the glass instead of a dead white band.
            if (mounted && _rawWebPage) {
              _pagePaddingInjected = false;
              _injectRawPagePadding();
            }
            if (mounted && _rawWebPage) _injectRawScrollHook();
            if (mounted && _rawWebPage) _injectRawFontWeight();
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
    // are skipped — only frames we can read can drive the bar.
    _controller?.runJavaScript(
      '(function(){if(window.__barScrollHooked)return;'
      'window.__barScrollHooked=true;var lastY=null;'
      'function pos(d){try{return Math.max('
      'd.documentElement&&d.documentElement.scrollTop||0,'
      'd.body&&d.body.scrollTop||0,'
      'd.defaultView&&d.defaultView.scrollY||0)}catch(e){return 0}}'
      'function report(){var y=pos(document);'
      'var fs=document.getElementsByTagName("iframe");'
      'for(var i=0;i<fs.length;i++){try{var d=fs[i].contentDocument;'
      'if(d)y=Math.max(y,pos(d))}catch(e){}}'
      'if(lastY!==null&&y!==lastY)ArticleStatus.postMessage('
      '"scrollDelta:"+(y-lastY).toFixed(1));lastY=y;}'
      'function hookFrames(){var fs=document.getElementsByTagName("iframe");'
      'for(var i=0;i<fs.length;i++){try{var d=fs[i].contentDocument;'
      'if(!d)continue;d.addEventListener("scroll",report,true);'
      'if(d.defaultView)d.defaultView.addEventListener('
      '"scroll",report,{passive:true,capture:true})}catch(e){}}}'
      'document.addEventListener("scroll",report,true);'
      'window.addEventListener("scroll",report,{passive:true,capture:true});'
      'window.addEventListener("load",hookFrames,{passive:true});'
      'setInterval(report,100);})();',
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
      '(function(){function pad(){'
      'var b=document.body;if(!b)return false;'
      // Only pad body: padding on both html and body nests and doubles the
      // gap. This single pad equals just the floating bar height.
      'b.style.setProperty("padding-top","${top}px","important");'
      'b.style.setProperty("padding-bottom","${bottom}px","important");'
      'return true;}'
      'var n=0,t=setInterval(function(){if(pad()||++n>50)clearInterval(t)},50);'
      // Publisher pages pin their own bars (comment/compose/back-to-top) with
      // position:fixed at the bottom. Body padding cannot move those — shift
      // them up by the toolbar height so they clear our bar without shrinking
      // the WebView viewport (which produced a large empty gap). Repeat a few
      // times because those bars mount asynchronously after page load.
      'function shift(){var all=document.querySelectorAll("body *");'
      'for(var i=0;i<all.length;i++){var e=all[i];'
      'if(e.getAttribute("data-bar-shifted"))continue;'
      'var cs=window.getComputedStyle(e);'
      'if(cs.position==="fixed"&&parseFloat(cs.bottom)<=1){'
      'e.style.setProperty("transform","translateY(-${toolbarHeight}px)","important");'
      'e.setAttribute("data-bar-shifted","1");}}}'
      'var m=0,u=setInterval(function(){shift();if(++m>20)clearInterval(u)},100);})();',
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
    setState(() {
      loaded = state;
      navigated = state == _ArticleLoadState.Success;
      if (state == _ArticleLoadState.Success) _everLoaded = true;
    });
  }

  void loadRequest(Uri uri) async {
    final currId = requestId;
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
      await launch(
        request.url,
        forceSafariVC: internal,
        forceWebView: internal,
      );
      return NavigationDecision.prevent;
    } else {
      return NavigationDecision.navigate;
    }
  }

  void _loadHtml(RSSItem item, RSSSource? source, {loadFull = false}) async {
    final currId = requestId;
    try {
      var content = item.content;
      if (loadFull) {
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

  /// True when the WebView shows a raw publisher page instead of one of our
  /// reader layouts. Those pages cannot be told about our floating bars, so the
  /// WebView reserves their height.
  bool get _rawWebPage =>
      _target == SourceOpenTarget.Webpage ||
      _target == SourceOpenTarget.External;

  void _loadOpenTarget(RSSItem item, RSSSource? source) {
    requestId += 1;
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
        loadRequest(Uri.parse(item.link));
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
        final body = SafeArea(
          top: !readerBarBlurEnabled,
          child: Builder(
            builder: (context) {
              final insets = readerBarBlurEnabled
                  ? MediaQuery.paddingOf(context)
                  : EdgeInsets.zero;
              return IndexedStack(
                // Keep the WebView mounted after the first render so switching
                // articles does not flip to the spinner and back (the blink).
                index: _everLoaded ? 1 : loaded.index,
                children: [
                  Padding(
                    padding: insets,
                    child: Center(
                      child: CupertinoActivityIndicator(
                        animating: loaded == _ArticleLoadState.Loading,
                      ),
                    ),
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
        );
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
                  _setOpenTarget(source, target: SourceOpenTarget.values[v]);
                  _loadOpenTarget(item, source);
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
                          ? S.of(context).star
                          : S.of(context).unstar,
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
