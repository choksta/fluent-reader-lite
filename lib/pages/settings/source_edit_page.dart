import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/models/source.dart';
import 'package:fluent_reader_lite/models/sources_model.dart';
import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/pages/settings/text_editor_page.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tuple/tuple.dart';

class SourceEditPage extends StatelessWidget {
  void _editName(BuildContext context, RSSSource? source) async {
    final String? name = await Navigator.of(context).push(CupertinoPageRoute(
      builder: (context) => TextEditorPage(
        S.of(context).name,
        (v) => v.trim().length > 0,
        initialValue: source!.name,
      ),
    ));
    if (name == null || name == source!.name) return;
    var cloned = source.clone();
    cloned.name = name;
    await Global.sourcesModel!.put(cloned);
  }

  void _deleteSource(BuildContext context, RSSSource? source) async {
    final bool? confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(S.of(context).deleteSource),
        content: Text(S.of(context).deleteSourceConfirm),
        actions: [
          CupertinoDialogAction(
            child: Text(S.of(context).cancel),
            onPressed: () => Navigator.of(context).pop(false),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: Text(S.of(context).confirm),
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || source == null) return;
    await Global.sourcesModel!.removeSources([source.id]);
    if (!context.mounted) return;
    Navigator.of(context).pop();
  }

  void _editIcon(BuildContext context, RSSSource? source) async {
    final String? iconUrl = await Navigator.of(context).push(CupertinoPageRoute(
      builder: (context) => TextEditorPage(
        S.of(context).icon,
        (v) async {
          var trimmed = v.trim();
          if (trimmed.length == 0) return false;
          return await Utils.validateFavicon(trimmed);
        },
        initialValue: source!.iconUrl,
      ),
    ));
    if (iconUrl == null || iconUrl == source!.iconUrl) return;
    var cloned = source.clone();
    cloned.iconUrl = iconUrl;
    await Global.sourcesModel!.put(cloned);
  }

  @override
  Widget build(BuildContext context) {
    final String? sid = ModalRoute.of(context)!.settings.arguments as String?;
    return Selector<SourcesModel, RSSSource?>(
      selector: (context, sourcesModel) => sourcesModel.getSource(sid),
      builder: (context, source, child) {
        final urlStyle = TextStyle(
          color: CupertinoColors.secondaryLabel.resolveFrom(context),
        );
        final urlTile = ListTileGroup([
          MyListTile(
            title: Flexible(child: Text(source!.url, style: urlStyle, overflow: TextOverflow.ellipsis)),
            trailing: Icon(
              CupertinoIcons.doc_on_clipboard,
              semanticLabel: S.of(context).copy,
            ),
            onTap: () { Clipboard.setData(ClipboardData(text: source.url)); },
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: "URL");
        final editSource = ListTileGroup([
          MyListTile(
            title: Text(S.of(context).name),
            onTap: () { _editName(context, source); },
          ),
          MyListTile(
            title: Text(S.of(context).icon),
            onTap: () { _editIcon(context, source); },
            withDivider: false,
          ),
        ], title: S.of(context).edit);
        final openTarget = ListTileGroup.fromOptions(
          [
            Tuple2(S.of(context).rssText, SourceOpenTarget.Local),
            Tuple2(S.of(context).loadFull, SourceOpenTarget.FullContent),
            Tuple2(S.of(context).loadWebpage, SourceOpenTarget.Webpage),
            Tuple2(S.of(context).openExternal, SourceOpenTarget.External),
          ],
          source.openTarget,
          (v) {
            var cloned = source.clone();
            cloned.openTarget = v;
            Global.sourcesModel!.put(cloned);
          },
          title: S.of(context).openTarget,
        );
        final preferences = ListTileGroup([
          MyListTile(
            title: Flexible(child: Text(S.of(context).hideFromAllArticles)),
            trailing: Semantics(
              label: S.of(context).hideFromAllArticles,
              child: CupertinoSwitch(
                value: source.hidden,
                onChanged: (value) {
                  Global.sourcesModel!.setHidden(source.id, value);
                },
              ),
            ),
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: S.of(context).preferences);
        final isLocal = Global.service is LocalServiceHandler;
        final refreshGroup = ListTileGroup.fromOptions(
          [5, 10, 15, 30, 60, 120, 0].map((m) => Tuple2<String, int>(
                m == 0
                    ? S.of(context).everySync
                    : '${S.of(context).minutesShort.replaceFirst('\$n', m.toString())}',
                m,
              )).toList(),
          source.refreshMinutes,
          (v) {
            var cloned = source.clone();
            cloned.refreshMinutes = v;
            Global.sourcesModel!.put(cloned);
          },
          title: S.of(context).refreshInterval,
        );
        final deleteButton = ListTileGroup([
          MyListTile(
            title: Center(
              child: Text(
                S.of(context).deleteSource,
                style: TextStyle(color: CupertinoColors.destructiveRed),
              ),
            ),
            onTap: () => _deleteSource(context, source),
            trailingChevron: false,
            withDivider: false,
          ),
        ], title: "");
        return ReaderPageScaffold(
          backgroundColor: MyColors.background,
          navigationBar: CupertinoNavigationBar(
            middle: Text(source.name, overflow: TextOverflow.ellipsis),
          ),
          child: ListView(children: [
            urlTile,
            editSource,
            openTarget,
            preferences,
            if (isLocal) refreshGroup,
            if (isLocal) deleteButton,
          ],),
        );
      },
    );
  }
}
