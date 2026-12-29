import 'dart:io';

import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/utils/check_update.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/system_font_weight.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

class AboutPage extends StatefulWidget {
  @override
  _AboutPageState createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool _checking = false;

  Future<void> _checkUpdate() async {
    if (_checking) return;
    setState(() => _checking = true);
    UpdateInfo? latest;
    String? current;
    try {
      latest = await fetchLatestRelease();
      current = (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      latest = null;
    }
    if (!mounted) return;
    // Clear the busy state before the dialog so the row is not left showing
    // "Checking..." while the dialog awaits user input.
    setState(() => _checking = false);
    final s = S.of(context);
    if (latest == null || current == null) {
      await showCupertinoDialog(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          title: Text(s.updateCheckFailed),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(s.confirm),
            ),
          ],
        ),
      );
      return;
    }
    final hasUpdate = compareVersions(latest.tag, current) > 0;
    final info = latest;
    await showCupertinoDialog(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(hasUpdate ? s.newVersionFound : s.alreadyLatestVersion),
        content:
            hasUpdate ? Text("${s.version}: $current → ${info.tag}") : null,
        actions: [
          if (hasUpdate)
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () {
                Navigator.of(dialogContext).pop();
                Utils.openExternal(info.htmlUrl, context: context);
              },
              child: Text(s.viewRelease),
            ),
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(s.cancel),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String version =
        ModalRoute.of(context)!.settings.arguments as String? ?? "1.0.0";
    final nameStyle = TextStyle(
      color: CupertinoColors.label.resolveFrom(context),
      fontSize: AppText.section,
      fontWeight: FontWeight.bold,
      fontVariations: wghtVariations(600),
      height: 1.5,
    );
    final versionStyle = TextStyle(
      color: CupertinoColors.label.resolveFrom(context),
      fontSize: AppText.body,
      height: 1.5,
    );
    final copyrightStyle = TextStyle(
      color: CupertinoColors.secondaryLabel.resolveFrom(context),
      fontSize: AppText.caption,
      height: 2,
    );

    return ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: CupertinoNavigationBar(
        middle: Text(
            Platform.isAndroid ? S.of(context).contact : S.of(context).about),
      ),
      child: ListView(
        children: [
          Container(
            padding: EdgeInsets.symmetric(vertical: 100),
            child: Column(
              children: [
                Image.asset("assets/icons/logo.png", width: 80, height: 80),
                Text("Fluent Reader Lite", style: nameStyle),
                Text("${S.of(context).version} $version", style: versionStyle),
                Text("Copyright © 2021 Haoyuan Liu. All rights reserved.",
                    style: copyrightStyle),
              ],
            ),
          ),
          ListTileGroup([
            MyListTile(
              title: Text(_checking
                  ? S.of(context).checkingUpdate
                  : S.of(context).checkUpdate),
              trailing: _checking
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CupertinoActivityIndicator(radius: 8),
                    )
                  : null,
              trailingChevron: false,
              onTap: _checking ? null : _checkUpdate,
            ),
            MyListTile(
              title: Text(S.of(context).openSource),
              onTap: () {
                Utils.openExternal(
                    "https://github.com/yang991178/fluent-reader-lite");
              },
            ),
            MyListTile(
              title: Text(S.of(context).website),
              onTap: () {
                Utils.openExternal("https://hyliu.me/fluent-reader-lite/");
              },
            ),
            MyListTile(
              title: Text(S.of(context).feedback),
              onTap: () {
                Utils.openExternal(
                    "https://github.com/yang991178/fluent-reader-lite/issues");
              },
              withDivider: false,
            ),
          ]),
        ],
      ),
    );
  }
}
