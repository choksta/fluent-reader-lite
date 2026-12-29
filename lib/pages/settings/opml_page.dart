import 'dart:convert';

import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/opml.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

class OpmlPage extends StatefulWidget {
  @override
  _OpmlPageState createState() => _OpmlPageState();
}

class _OpmlPageState extends State<OpmlPage> {
  bool _busy = false;

  void _showResult(String title, String message) {
    showCupertinoDialog(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            child: Text(S.of(context).confirm),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  void _pickAndImport() async {
    final content = await Utils.pickOpmlFile();
    if (!mounted || content == null || content.trim().isEmpty) return;
    _importContent(content);
  }

  void _importPaste() async {
    final content = await Navigator.of(context).push<String>(
      CupertinoPageRoute(builder: (context) => _OpmlPastePage()),
    );
    if (!mounted || content == null || content.trim().isEmpty) return;
    _importContent(content);
  }

  void _importContent(String content) async {
    setState(() { _busy = true; });
    try {
      final sources = Opml.parse(content);
      if (sources.isNotEmpty) {
        await Global.sourcesModel!.putAll(sources, force: true);
        await Global.syncModel!.syncWithService(force: true);
      }
      if (!mounted) return;
      _showResult(
        S.of(context).importOpml,
        '${S.of(context).importSuccess} ${sources.length}',
      );
    } catch (exp) {
      if (!mounted) return;
      _showResult(S.of(context).importFailure, exp.toString());
    } finally {
      if (mounted) setState(() { _busy = false; });
    }
  }

  void _export() async {
    if (_busy) return;
    setState(() { _busy = true; });
    try {
      final sources = Global.sourcesModel!.getSources().toList();
      final content = Opml.build(sources);
      final file = XFile.fromData(
        utf8.encode(content),
        name: "fluent-reader-subscriptions.opml",
        mimeType: "text/x-opml",
      );
      await SharePlus.instance.share(
        ShareParams(files: [file], subject: S.of(context).opml),
      );
    } catch (exp) {
      if (!mounted) return;
      _showResult(S.of(context).exportFailure, exp.toString());
    } finally {
      if (mounted) setState(() { _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = ListTileGroup([
      MyListTile(
        title: Text(S.of(context).importOpml),
        trailing: _busy ? CupertinoActivityIndicator() : null,
        onTap: _busy ? null : _pickAndImport,
      ),
      MyListTile(
        title: Text(S.of(context).importOpmlPaste),
        trailing: _busy ? CupertinoActivityIndicator() : null,
        onTap: _busy ? null : _importPaste,
      ),
      MyListTile(
        title: Text(S.of(context).exportOpml),
        trailing: _busy ? CupertinoActivityIndicator() : null,
        onTap: _busy ? null : _export,
        withDivider: false,
      ),
    ], title: S.of(context).opml);
    return ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(middle: Text(S.of(context).opml)),
      child: ListView(children: [
        actions,
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            S.of(context).opmlHint,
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

/// Paste the contents of an .opml file (open it in a text editor and copy).
class _OpmlPastePage extends StatefulWidget {
  @override
  _OpmlPastePageState createState() => _OpmlPastePageState();
}

class _OpmlPastePageState extends State<_OpmlPastePage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(
        middle: Text(S.of(context).importOpml),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          child: Text(S.of(context).confirm),
          onPressed: _save,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(16),
        child: TextField(
          controller: _controller,
          maxLines: null,
          expands: true,
          textAlignVertical: TextAlignVertical.top,
          autofocus: true,
          style: TextStyle(fontSize: AppText.subtitle),
          decoration: InputDecoration(
            hintText: '<?xml version="1.0"?><opml>...</opml>',
            border: OutlineInputBorder(),
          ),
        ),
      ),
    );
  }
}
