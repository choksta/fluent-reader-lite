import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/pages/settings/text_editor_page.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// Add a local RSS/Atom source. RSSHub routes are ordinary URLs and work here.
class AddSourcePage extends StatefulWidget {
  @override
  _AddSourcePageState createState() => _AddSourcePageState();
}

class _AddSourcePageState extends State<AddSourcePage> {
  String? _url;
  String? _title;
  bool _saving = false;

  void _editUrl() async {
    final url = await Navigator.of(context).push(CupertinoPageRoute(
      builder: (context) => TextEditorPage(
        S.of(context).sourceUrl,
        Utils.testUrl,
        initialValue: _url ?? "",
        inputType: TextInputType.url,
        autocorrect: false,
        suggestions: [
          "https://rsshub.app/",
          "https://www.zhihu.com/rss",
          "https://sspai.com/feed",
          "https://www.ifanr.com/feed",
        ],
      ),
    ));
    if (!mounted || url == null) return;
    setState(() {
      _url = url;
      _title = null;
    });
    // Probe the feed title so the user gets a meaningful source name.
    setState(() { _saving = true; });
    try {
      final title = await LocalServiceHandler().probeTitle(url);
      if (!mounted) return;
      setState(() {
        _title = title;
        _saving = false;
      });
    } catch (exp) {
      if (!mounted) return;
      setState(() { _saving = false; });
      showCupertinoDialog(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: Text(S.of(context).invalidFeedUrl),
          content: Text(exp.toString()),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              child: Text(S.of(context).close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    }
  }

  void _editName() async {
    final name = await Navigator.of(context).push(CupertinoPageRoute(
      builder: (context) => TextEditorPage(
        S.of(context).name,
        Utils.notEmpty,
        initialValue: _title ?? "",
      ),
    ));
    if (!mounted || name == null) return;
    setState(() { _title = name; });
  }

  void _save() async {
    if (_url == null || _title == null || _saving) return;
    final id = "local::$_url";
    if (Global.sourcesModel!.has(id)) {
      showCupertinoDialog(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: Text(S.of(context).sourceExists),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              child: Text(S.of(context).close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
      return;
    }
    setState(() { _saving = true; });
    final source = RSSSource(id, _url!, _title!);
    await Global.sourcesModel!.put(source, force: true);
    // Fetch articles for the new source right away. syncWithService swallows
    // errors into its own error log, so check the flag: a silent failure used
    // to pop back to the list and make the user think the feed was loaded.
    await Global.syncModel!.syncWithService();
    if (!mounted) return;
    setState(() { _saving = false; });
    final fetchFailed = Global.service is LocalServiceHandler &&
        (Global.service as LocalServiceHandler).lastFailedSources > 0;
    if (!Global.syncModel!.lastSyncSuccess || fetchFailed) {
      await showCupertinoDialog(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: Text(S.of(context).wentWrong),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              child: Text(S.of(context).close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final canSave = _url != null && _title != null && !_saving;
    return ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(
        middle: Text(S.of(context).addSource),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          child: _saving
              ? CupertinoActivityIndicator()
              : Text(S.of(context).save),
          onPressed: canSave ? _save : null,
        ),
      ),
      child: ListView(children: [
        MyListTile(
          title: Text(S.of(context).sourceUrl),
          trailing: _saving && _url != null && _title == null
              ? CupertinoActivityIndicator()
              : ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 180),
                  child: Text(
                    _url ?? S.of(context).enter,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
          onTap: _saving ? null : _editUrl,
        ),
        MyListTile(
          title: Text(S.of(context).name),
          trailing: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 180),
            child: Text(
              _title ?? S.of(context).enter,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          onTap: _url == null || _saving ? null : _editName,
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            S.of(context).localRssHint,
            style: TextStyle(
              fontSize: AppText.subtitle,
              color: CupertinoColors.secondaryLabel.resolveFrom(context),
            ),
          ),
        ),
      ]),
    );
  }
}
