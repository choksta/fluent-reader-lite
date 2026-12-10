import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// WebKit's covered-content viewport keeps the reading origin, scroll range
/// and indicator track intact while painting below bars. Older WebKit versions
/// retain the original visible frame.
class ReaderWebView extends StatefulWidget {
  const ReaderWebView({
    super.key,
    required this.controller,
    required this.viewKey,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  final WebViewController controller;
  final Key viewKey;

  /// Space to reserve above the page. Reader layouts push their own body down
  /// from JS, but a raw publisher page cannot know about our floating bars, so
  /// its content would start underneath them. A non-zero value switches this
  /// view from the underlap layout to an inset layout.
  final double topInset;

  /// Counterpart of [topInset] for the floating toolbar at the bottom.
  final double bottomInset;

  @override
  State<ReaderWebView> createState() => _ReaderWebViewState();
}

class _ReaderWebViewState extends State<ReaderWebView> {
  static const _channel = MethodChannel(
    'me.hyliu.fluent_reader_lite/article_insets',
  );
  EdgeInsets? _lastInsets;
  bool _canUnderlap = true;

  bool get _reserveSpace => widget.topInset > 0 || widget.bottomInset > 0;

  @override
  void didUpdateWidget(ReaderWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _lastInsets = null;
  }

  @override
  Widget build(BuildContext context) {
    final platform = widget.controller.platform;
    final padding = MediaQuery.paddingOf(context);
    final insets = EdgeInsets.only(top: padding.top, bottom: padding.bottom);
    if (!_reserveSpace &&
        _canUnderlap &&
        platform is WebKitWebViewController &&
        _lastInsets != insets) {
      _lastInsets = insets;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted ||
            widget.controller.platform != platform ||
            _lastInsets != insets) {
          return;
        }
        final supported = await _channel.invokeMethod<bool>('setInsets', {
          'id': platform.webViewIdentifier,
          'top': insets.top,
          'bottom': insets.bottom,
        });
        if (mounted && supported == false) {
          setState(() => _canUnderlap = false);
        }
      });
    }
    final EdgeInsets contentPadding;
    if (_reserveSpace) {
      contentPadding = EdgeInsets.only(
        top: widget.topInset,
        bottom: widget.bottomInset,
      );
    } else {
      contentPadding = _canUnderlap ? EdgeInsets.zero : insets;
    }
    return Padding(
      padding: contentPadding,
      child: WebViewWidget(key: widget.viewKey, controller: widget.controller),
    );
  }
}
