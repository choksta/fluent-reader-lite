import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/pages/settings/sources_page.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/system_font_weight.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

class SetupPage extends StatelessWidget {
  /// When embedded (opened from settings), show a navigation bar so the user
  /// can go back. When launched at startup, there is no bar.
  final bool embedded;

  SetupPage({this.embedded = false});

  void _configure(BuildContext context, String route) {
    Navigator.of(context).pushNamed(route);
  }

  void _useLocal(BuildContext context) async {
    LocalServiceHandler().persist();
    await Global.syncModel!.syncWithService();
    Global.syncModel!.checkHasService();
    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    if (embedded) {
      // Opened from settings: just return one level instead of popping the
      // whole settings stack back to the feed list.
      navigator.pop();
      return;
    }
    // Return to the reading UI (drop the setup/config stack).
    while (navigator.canPop()) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final welcomeStyle = TextStyle(
      color: CupertinoColors.label.resolveFrom(context),
      fontSize: AppText.hero,
      fontWeight: FontWeight.bold,
      fontVariations: wghtVariations(600),
      height: 1.5,
    );
    final top = embedded
        ? SizedBox(height: 24)
        : Container(
            padding: EdgeInsets.symmetric(vertical: 100),
            child: Column(
              children: [
                Image.asset("assets/icons/logo.png", width: 80, height: 80),
                Text(S.of(context).welcome, style: welcomeStyle),
              ],
            ),
          );

    final local = ListTileGroup([
      MyListTile(
        title: Text(S.of(context).localRss),
        onTap: () => _useLocal(context),
        withDivider: false,
      ),
    ], title: S.of(context).serviceMode);

    final openSources = MyListTile(
      title: Text(S.of(context).addSource),
      onTap: () => Navigator.of(context).push(CupertinoPageRoute(
        builder: (context) => SourcesPage(),
      )),
      withDivider: false,
    );

    final services = ListTileGroup([
      MyListTile(
        title: Text("Fever API"),
        onTap: () {
          _configure(context, "/settings/service/fever");
        },
      ),
      MyListTile(
        title: Text("Google Reader API"),
        onTap: () {
          _configure(context, "/settings/service/greader");
        },
      ),
      MyListTile(
        title: Text("Inoreader"),
        onTap: () {
          _configure(context, "/settings/service/inoreader");
        },
      ),
      MyListTile(
        title: Text("Feedbin"),
        onTap: () {
          _configure(context, "/settings/service/feedbin");
        },
        withDivider: false,
      ),
    ], title: S.of(context).cloudServices);

    final settings = ListTileGroup([
      MyListTile(
        title: Text(S.of(context).general),
        onTap: () {
          _configure(context, "/settings/general");
        },
      ),
      MyListTile(
        title: Text(S.of(context).about),
        onTap: () async {
          var infos = await PackageInfo.fromPlatform();
          Navigator.of(context)
              .pushNamed("/settings/about", arguments: infos.version);
        },
        withDivider: false,
      ),
    ], title: S.of(context).settings);

    final body = ListView(children: [
      top,
      local,
      openSources,
      services,
      settings,
    ]);

    final page = ReaderPageScaffold(
      backgroundColor: MyColors.background,
      navigationBar: embedded
          ? CupertinoNavigationBar(middle: Text(S.of(context).service))
          : null,
      child: body,
    );

    final b = Global.currentBrightness(context) == Brightness.light;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: b ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      child: page,
    );
  }
}
