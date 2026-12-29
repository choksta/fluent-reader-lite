import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/pages/settings/text_editor_page.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/keyword_filter.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// Manage the keyword blocklist. Matching new items are marked read at ingest;
/// they stay searchable but drop out of the unread flow.
class KeywordsPage extends StatefulWidget {
  @override
  _KeywordsPageState createState() => _KeywordsPageState();
}

class _KeywordsPageState extends State<KeywordsPage> {
  List<String> _keywords = Store.getBlockKeywords();

  void _save() {
    Store.setBlockKeywords(_keywords);
    // The compiled-regex cache must drop its patterns or edits would only take
    // effect after a restart.
    KeywordFilter.invalidate();
  }

  void _add() async {
    final text = await Navigator.of(context).push<String>(CupertinoPageRoute(
      builder: (context) => TextEditorPage(
        S.of(context).addKeyword,
        (v) async => v.trim().isNotEmpty && !_keywords.contains(v.trim()),
      ),
    ));
    if (text == null) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty || _keywords.contains(trimmed)) return;
    // Reject an invalid regex up front instead of silently treating it as text.
    try {
      RegExp(trimmed);
    } catch (_) {
      showCupertinoDialog(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: Text(S.of(context).invalidValue),
          actions: [
            CupertinoDialogAction(
              child: Text(S.of(context).close),
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
      return;
    }
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(S.of(dialogContext).addKeyword),
        content: Text(S.of(dialogContext).keywordFilterApplyWarning),
        actions: [
          CupertinoDialogAction(
            child: Text(S.of(dialogContext).cancel),
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: Text(S.of(dialogContext).confirm),
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() { _keywords.add(trimmed); });
    _save();
    // Apply immediately to already-loaded unread items, not just new fetches.
    Global.itemsModel!.applyKeywordFilter();
  }

  void _remove(String keyword) {
    setState(() { _keywords.remove(keyword); });
    _save();
  }

  @override
  Widget build(BuildContext context) {
    return ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(
        middle: Text(S.of(context).blockKeywords),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          child: Icon(CupertinoIcons.add),
          onPressed: _add,
        ),
      ),
      child: ListView(children: [
        if (_keywords.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              S.of(context).blockKeywordsHint,
              style: TextStyle(
                fontSize: AppText.subtitle,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          )
        else
          ListTileGroup(
            _keywords.asMap().entries.map((e) => MyListTile(
                  title: Text(e.value, overflow: TextOverflow.ellipsis),
                  trailing: CupertinoButton(
                    padding: EdgeInsets.zero,
                    child: Icon(CupertinoIcons.delete,
                        color: CupertinoColors.destructiveRed, size: 20),
                    onPressed: () => _remove(e.value),
                  ),
                  trailingChevron: false,
                  withDivider: e.key != _keywords.length - 1,
                )).toList(),
            title: S.of(context).blockKeywords,
          ),
      ]),
    );
  }
}
