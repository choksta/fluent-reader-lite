import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class ReadingPage extends StatefulWidget {
  @override
  _ReadingPageState createState() => _ReadingPageState();
}

class _ReadingPageState extends State<ReadingPage> {
  int _fontSize = Store.getArticleFontSize();
  bool _scrollRead = Store.getScrollRead();
  bool _swipeNav = Store.getSwipeNav();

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
              onChangeEnd: (v) { Store.setArticleFontSize(v.toInt()); },
            )),
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: S.of(context).preferences),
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
