import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/pages/article_page.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class ReadingPage extends StatefulWidget {
  @override
  _ReadingPageState createState() => _ReadingPageState();
}

class _ReadingPageState extends State<ReadingPage> {
  int _fontSize = Store.getArticleFontSize();
  double _lineHeight = Store.getArticleLineHeight();
  int _margin = Store.getArticleMargin();
  bool _justify = Store.getArticleJustify();
  bool _serif = Store.getArticleSerif();
  bool _scrollRead = Store.getScrollRead();
  bool _swipeNav = Store.getSwipeNav();

  void _typographyChanged() {
    ArticlePage.state.currentState?.applyTypographyFromStore();
  }

  @override
  Widget build(BuildContext context) {
    return ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(
        middle: Text(S.of(context).reading),
      ),
      child: ListView(children: [
        ListTileGroup([
          MyListTile(
            title: Text(S.of(context).fontSize),
            trailing: Text(_fontSize.toString()),
            trailingChevron: false,
            withDivider: false,
          ),
          MyListTile(
            title: Expanded(child: CupertinoSlider(
              min: 10,
              max: 22,
              divisions: 13,
              value: _fontSize.toDouble(),
              onChanged: (v) { setState(() { _fontSize = v.toInt(); }); },
              onChangeEnd: (v) { Store.setArticleFontSize(v.toInt()); _typographyChanged(); },
            )),
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: S.of(context).preferences),
        ListTileGroup([
          MyListTile(
            title: Text(S.of(context).lineHeight),
            trailing: Text(_lineHeight.toStringAsFixed(1)),
            trailingChevron: false,
            withDivider: false,
          ),
          MyListTile(
            title: Expanded(child: CupertinoSlider(
              min: 1.3,
              max: 2.0,
              divisions: 7,
              value: _lineHeight,
              onChanged: (v) { setState(() { _lineHeight = (v * 10).round() / 10; }); },
              onChangeEnd: (v) {
                final h = (v * 10).round() / 10;
                setState(() { _lineHeight = h; });
                Store.setArticleLineHeight(h);
                _typographyChanged();
              },
            )),
            trailingChevron: false,
            withDivider: false,
          ),
          MyListTile(
            title: Text(S.of(context).sideMargins),
            trailing: Text('$_margin px'),
            trailingChevron: false,
            withDivider: false,
          ),
          MyListTile(
            title: Expanded(child: CupertinoSlider(
              min: 12,
              max: 40,
              divisions: 7,
              value: _margin.toDouble(),
              onChanged: (v) { setState(() { _margin = v.toInt(); }); },
              onChangeEnd: (v) { Store.setArticleMargin(v.toInt()); _typographyChanged(); },
            )),
            trailingChevron: false,
            withDivider: false,
          ),
          MyListTile(
            title: Text(S.of(context).justifyText),
            trailing: CupertinoSwitch(
              value: _justify,
              onChanged: (v) { setState(() { _justify = v; }); Store.setArticleJustify(v); _typographyChanged(); },
            ),
            trailingChevron: false,
          ),
          MyListTile(
            title: Text(S.of(context).serifFont),
            trailing: CupertinoSwitch(
              value: _serif,
              onChanged: (v) { setState(() { _serif = v; }); Store.setArticleSerif(v); _typographyChanged(); },
            ),
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: S.of(context).typography),
        ListTileGroup([
          MyListTile(
            title: Text(S.of(context).scrollRead),
            trailing: CupertinoSwitch(
              value: _scrollRead,
              onChanged: (v) { setState(() { _scrollRead = v; }); Store.setScrollRead(v); },
            ),
            trailingChevron: false,
          ),
          MyListTile(
            title: Text(S.of(context).swipeNav),
            trailing: CupertinoSwitch(
              value: _swipeNav,
              onChanged: (v) { setState(() { _swipeNav = v; }); Store.setSwipeNav(v); },
            ),
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: S.of(context).readingBehavior),
        ListTileGroup([
          MyListTile(
            title: Text(
              S.of(context).clearReadingMemory,
              style: TextStyle(color: CupertinoColors.systemRed.resolveFrom(context)),
            ),
            trailingChevron: false,
            withDivider: false,
            onTap: _confirmClearReadingMemory,
          ),
        ], title: S.of(context).preferences),
      ]),
    );
  }

  Future<void> _confirmClearReadingMemory() async {
    final s = S.of(context);
    await showCupertinoDialog(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(s.clearReadingMemory),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(s.clearReadingMemoryDesc),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(s.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              Store.clearReadingMemory();
              Navigator.of(dialogContext).pop();
            },
            child: Text(s.confirm),
          ),
        ],
      ),
    );
  }
}
