import 'package:fluent_reader_lite/components/cached_image.dart';
import 'package:fluent_reader_lite/components/article_focus_scope.dart';
import 'package:fluent_reader_lite/components/dismissible_background.dart';
import 'package:fluent_reader_lite/components/favicon.dart';
import 'package:fluent_reader_lite/components/time_text.dart';
import 'package:fluent_reader_lite/models/feeds_model.dart';
import 'package:fluent_reader_lite/models/item.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/pages/article_page.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:fluent_reader_lite/utils/system_font_weight.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tuple/tuple.dart';
import 'package:url_launcher/url_launcher.dart';

class ArticleItem extends StatefulWidget {
  final RSSItem item;
  final RSSSource? source;
  final Function openActionSheet;
  final bool selected;
  final bool hideSeparator;
  final String searchKeyword;

  ArticleItem(
    this.item,
    this.source,
    this.openActionSheet, {
    this.selected = false,
    this.hideSeparator = false,
    this.searchKeyword = '',
    Key? key,
  }) : super(key: key);

  @override
  _ArticleItemState createState() => _ArticleItemState();
}

class _ArticleItemState extends State<ArticleItem> {
  // Press highlight is isolated in a ValueNotifier so a touch only repaints
  // the background layer instead of rebuilding the whole row.
  final ValueNotifier<bool> _pressed = ValueNotifier(false);

  @override
  void dispose() {
    _pressed.dispose();
    super.dispose();
  }

  Widget _highlighted(
    String text,
    TextStyle style, {
    TextOverflow? overflow,
    int? maxLines,
  }) {
    final keyword = widget.searchKeyword;
    if (keyword.isEmpty) {
      return Text(text, style: style, overflow: overflow, maxLines: maxLines);
    }
    final lower = text.toLowerCase();
    final needle = keyword.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (true) {
      final idx = lower.indexOf(needle, start);
      if (idx < 0) break;
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx), style: style));
      }
      final accent = AppColors.accent.resolveFrom(context);
      spans.add(TextSpan(
        text: text.substring(idx, idx + needle.length),
        style: style.copyWith(
          color: accent,
          backgroundColor: accent.withValues(alpha: 0.18),
        ),
      ));
      start = idx + needle.length;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start), style: style));
    }
    return Text.rich(
      TextSpan(children: spans),
      maxLines: maxLines,
      overflow: overflow,
    );
  }

  void _openArticle() {
    Navigator.of(context, rootNavigator: true).popUntil((route) {
      return route.isFirst;
    });
    final external = widget.source?.openTarget == SourceOpenTarget.External;
    // Scroll-to-read defers the read mark to the reader reaching the end;
    // external links leave the app so there is nothing to wait for.
    if (!widget.item.hasRead && (!Store.getScrollRead() || external)) {
      Global.itemsModel!.updateItem(widget.item.id, read: true);
    }
    if (external) {
      launch(widget.item.link, forceSafariVC: false, forceWebView: false);
    } else {
      ArticleFocusScope.maybeOf(context)?.showArticle();
      var isSource = Navigator.of(context).canPop();
      final articleState = ArticlePage.state.currentState;
      final articleRoute =
          articleState == null ? null : ModalRoute.of(articleState.context);
      // Only reuse the mounted reader while its route is actually on top: a
      // page popped a moment ago is still mounted during the exit animation
      // and would swallow the tap into a dying state.
      if (articleState != null && articleRoute?.isCurrent == true) {
        articleState.loadNewItem(
          widget.item.id,
          isSource: isSource,
        );
      } else {
        var navigator = Global.responsiveNavigator(context)!;
        while (navigator.canPop()) navigator.pop();
        navigator.pushNamed(
          "/article",
          arguments: Tuple2(widget.item.id, isSource),
        );
      }
    }
  }

  void _openActionSheet() {
    HapticFeedback.mediumImpact();
    widget.openActionSheet(widget.item);
  }

  Widget _imagePlaceholderBuilder(BuildContext context) {
    return Container(color: CupertinoColors.systemGrey5.resolveFrom(context));
  }

  static final _unreadIndicator = Padding(
    padding: EdgeInsets.symmetric(horizontal: 4),
    child: Icon(
      CupertinoIcons.circle_fill,
      size: 8,
      color: MyColors.indicatorOrange,
    ),
  );
  static final _starredIndicator = Padding(
    padding: EdgeInsets.symmetric(horizontal: 4),
    child: Icon(
      CupertinoIcons.star_fill,
      size: 9,
      color: MyColors.indicatorOrange,
    ),
  );

  IconData? _getDismissIcon(ItemSwipeOption option) {
    switch (option) {
      case ItemSwipeOption.ToggleRead:
        return widget.item.hasRead
            ? Icons.radio_button_checked
            : Icons.radio_button_unchecked;
      case ItemSwipeOption.ToggleStar:
        return widget.item.starred
            ? CupertinoIcons.star
            : CupertinoIcons.star_fill;
      case ItemSwipeOption.Share:
        return CupertinoIcons.share;
      case ItemSwipeOption.OpenMenu:
        return CupertinoIcons.ellipsis;
      case ItemSwipeOption.OpenExternal:
        return CupertinoIcons.square_arrow_right;
    }
  }

  void _performSwipeAction(ItemSwipeOption option) async {
    switch (option) {
      case ItemSwipeOption.ToggleRead:
        await Future.delayed(Duration(milliseconds: 200));
        Global.itemsModel!.updateItem(
          widget.item.id,
          read: !widget.item.hasRead,
        );
        break;
      case ItemSwipeOption.ToggleStar:
        await Future.delayed(Duration(milliseconds: 200));
        Global.itemsModel!.updateItem(
          widget.item.id,
          starred: !widget.item.starred,
        );
        break;
      case ItemSwipeOption.Share:
        SharePlus.instance.share(
          ShareParams(text: "${widget.item.title}\n${widget.item.link}"),
        );
        break;
      case ItemSwipeOption.OpenMenu:
        widget.openActionSheet(widget.item);
        break;
      case ItemSwipeOption.OpenExternal:
        if (!widget.item.hasRead) {
          Global.itemsModel!.updateItem(widget.item.id, read: true);
        }
        launch(widget.item.link, forceSafariVC: false, forceWebView: false);
        break;
    }
  }

  Future<bool> _onDismiss(DismissDirection direction) async {
    HapticFeedback.mediumImpact();
    if (direction == DismissDirection.startToEnd) {
      _performSwipeAction(Global.feedsModel!.swipeR);
    } else {
      _performSwipeAction(Global.feedsModel!.swipeL);
    }
    return false;
  }

  static const _dismissThresholds = {DismissDirection.horizontal: 0.25};

  @override
  Widget build(BuildContext context) {
    final _descStyle = TextStyle(
      fontSize: AppText.caption,
      color: CupertinoColors.secondaryLabel.resolveFrom(context),
    );
    final _titleStyle = TextStyle(
      fontSize: AppText.title,
      fontWeight: FontWeight.w600,
      // Logical w600: the delta comes from the device font's own axis table
      // (MiSans: w400=330 → w600=450), matching the system's bold weight.
      fontVariations: wghtVariations(600),
      color: Global.feedsModel!.dimRead && widget.item.hasRead
          ? CupertinoColors.secondaryLabel.resolveFrom(context)
          : CupertinoColors.label.resolveFrom(context),
    );
    final _snippetStyle = TextStyle(
      fontSize: AppText.title,
      color: CupertinoColors.secondaryLabel.resolveFrom(context),
    );
    final infoLine = Padding(
      padding: EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              widget.source?.name ?? '',
              style: _descStyle,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Row(
            children: [
              if (!Global.feedsModel!.dimRead && !widget.item.hasRead)
                _unreadIndicator,
              if (widget.item.starred) _starredIndicator,
              TimeText(widget.item.date, style: _descStyle),
            ],
          ),
        ],
      ),
    );
    final itemTexts = Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _highlighted(
            widget.item.title,
            _titleStyle,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
          ),
          if (Global.feedsModel!.showSnippet && widget.item.snippet.length > 0)
            _highlighted(
              widget.item.snippet,
              _snippetStyle,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
        ],
      ),
    );
    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _pressed.value = true,
      onTapUp: (_) => _pressed.value = false,
      onTapCancel: () => _pressed.value = false,
      onLongPress: _openActionSheet,
      onTap: _openArticle,
      child: Semantics(
        selected: widget.selected,
        child: ValueListenableBuilder<bool>(
          valueListenable: _pressed,
          builder: (context, pressed, child) => ColoredBox(
            color: pressed
                ? CupertinoColors.systemGrey4.resolveFrom(context)
                : widget.selected
                ? CupertinoColors.systemGrey5.resolveFrom(context)
                : CupertinoColors.systemBackground.resolveFrom(context),
            child: child,
          ),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(0, 20, 8, 0),
                      child: Favicon(widget.source),
                    ),
                    Expanded(
                      flex: 1,
                      child: Column(
                        children: [
                          infoLine,
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              itemTexts,
                              if (Global.feedsModel!.showThumb &&
                                  widget.item.thumb != null)
                                Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(AppRadius.sm),
                                    child: CachedImage(
                                      imageUrl: widget.item.thumb!,
                                      width: 64,
                                      height: 64,
                                      fit: BoxFit.cover,
                                      placeholderBuilder:
                                          _imagePlaceholderBuilder,
                                      errorBuilder: _imagePlaceholderBuilder,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.hideSeparator)
                const SizedBox(height: 1)
              else
                Padding(
                  padding: EdgeInsets.only(left: 16),
                  child: Divider(
                    color: CupertinoColors.separator.resolveFrom(context),
                    height: 1,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Dismissible(
      key: Key("D-${widget.item.id}"),
      background: DismissibleBackground(
        _getDismissIcon(Global.feedsModel!.swipeR),
        true,
      ),
      secondaryBackground: DismissibleBackground(
        _getDismissIcon(Global.feedsModel!.swipeL),
        false,
      ),
      dismissThresholds: _dismissThresholds,
      confirmDismiss: _onDismiss,
      child: body,
    );
  }
}
