import 'package:fluent_reader_lite/components/reader_page_scaffold.dart';
import 'package:fluent_reader_lite/components/list_tile_group.dart';
import 'package:fluent_reader_lite/components/my_list_tile.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/models/global_model.dart';
import 'package:fluent_reader_lite/utils/colors.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:provider/provider.dart';
import 'package:tuple/tuple.dart';

class GeneralPage extends StatefulWidget {
  @override
  _GeneralPageState createState() => _GeneralPageState();
}

class _GeneralPageState extends State<GeneralPage> {
  bool _clearingCache = false;
  bool _bgCheck = Store.getBgCheck();
  bool _notificationGranted = true;
  double? textScale;

  @override
  void initState() {
    super.initState();
    _queryNotificationPermission();
  }

  static const _channel = MethodChannel('frlite/bgcheck');

  Future<void> _queryNotificationPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('permissionGranted');
      if (mounted && granted != null) {
        setState(() => _notificationGranted = granted);
      }
    } catch (_) {
      // iOS or an engine without the channel: assume granted.
    }
  }

  Future<void> _setNativeBgCheck(bool enabled) async {
    try {
      await _channel.invokeMethod('setEnabled', enabled);
      await _queryNotificationPermission();
    } catch (_) {
      // e.g. iOS or an engine without the channel: keep the preference only.
    }
  }

  void _clearCache() async {
    setState(() {
      _clearingCache = true;
    });
    try {
      await DefaultCacheManager().emptyCache();
      await Utils.cleanupImageCache(stalePeriod: Duration());
      if (!mounted) return;
      showCupertinoDialog<void>(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          content: Text(S.of(dialogContext).cacheCleared),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              child: Text(S.of(dialogContext).confirm),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) => ReaderPageScaffold(
        backgroundColor: MyColors.background,
        navigationBar: CupertinoNavigationBar(
          middle: Text(S.of(context).general),
        ),
        child: Consumer<GlobalModel>(
          builder: (context, globalModel, child) {
            final useSystemTextScale = globalModel.textScale == null;
            final textScaleItems = ListTileGroup([
              MyListTile(
                title: Text(S.of(context).followSystem),
                trailing: CupertinoSwitch(
                  value: useSystemTextScale,
                  onChanged: (v) {
                    textScale = null;
                    globalModel.textScale = v ? null : 1;
                  },
                ),
                trailingChevron: false,
                withDivider: !useSystemTextScale,
              ),
              if (!useSystemTextScale)
                MyListTile(
                  title: Expanded(
                      child: CupertinoSlider(
                    min: 0.5,
                    max: 1.5,
                    divisions: 8,
                    value: textScale ?? globalModel.textScale!,
                    onChanged: (v) {
                      setState(() {
                        textScale = v;
                      });
                    },
                    onChangeEnd: (v) {
                      textScale = null;
                      globalModel.textScale = v;
                    },
                  )),
                  trailingChevron: false,
                  withDivider: false,
                ),
            ], title: S.of(context).fontSize);
            final syncItems = ListTileGroup([
              MyListTile(
                title: Text(S.of(context).syncOnStart),
                trailing: CupertinoSwitch(
                  value: globalModel.syncOnStart,
                  onChanged: (v) {
                    globalModel.syncOnStart = v;
                    setState(() {});
                  },
                ),
                trailingChevron: false,
              ),
              MyListTile(
                title: Text(S.of(context).inAppBrowser),
                trailing: CupertinoSwitch(
                  value: globalModel.inAppBrowser,
                  onChanged: (v) {
                    globalModel.inAppBrowser = v;
                    setState(() {});
                  },
                ),
                trailingChevron: false,
              ),
              MyListTile(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(S.of(context).bgCheck),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        S.of(context).bgCheckDesc,
                        style: TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.secondaryLabel
                              .resolveFrom(context),
                        ),
                      ),
                    ),
                  ],
                ),
                trailing: CupertinoSwitch(
                  value: _bgCheck,
                  onChanged: (v) {
                    setState(() => _bgCheck = v);
                    Store.setBgCheck(v);
                    _setNativeBgCheck(v);
                  },
                ),
                trailingChevron: false,
                withDivider: _bgCheck && !_notificationGranted,
              ),
              if (_bgCheck && !_notificationGranted)
                MyListTile(
                  title: Text(S.of(context).notificationPermissionOff),
                  trailing: CupertinoButton(
                    padding: EdgeInsets.zero,
                    child: Text(S.of(context).goToSettings),
                    onPressed: () async {
                      try {
                        await _channel.invokeMethod('openNotificationSettings');
                      } catch (_) {}
                    },
                  ),
                  trailingChevron: false,
                  withDivider: false,
                ),
            ], title: S.of(context).preferences);
            final storageItems = ListTileGroup([
              MyListTile(
                title: Text(S.of(context).clearCache),
                onTap: _clearingCache ? null : _clearCache,
                trailing: _clearingCache ? CupertinoActivityIndicator() : null,
                trailingChevron: !_clearingCache,
              ),
              MyListTile(
                title: Text(S.of(context).autoDelete),
                trailing: Text(globalModel.keepItemsDays == 0
                    ? S.of(context).neverDelete
                    : S.of(context).daysAgo(globalModel.keepItemsDays)),
                trailingChevron: false,
                withDivider: false,
              ),
              MyListTile(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CupertinoSlider(
                      min: 0,
                      max: 4,
                      divisions: 4,
                      value: (globalModel.keepItemsDays ~/ 7).toDouble(),
                      onChanged: (v) {
                        globalModel.keepItemsDays = (v * 7).toInt();
                        setState(() {});
                      },
                    ),
                    Text(
                      S.of(context).autoDeleteDesc,
                      style: TextStyle(
                        fontSize: 12,
                        color: CupertinoColors.secondaryLabel.resolveFrom(
                          context,
                        ),
                      ),
                    ),
                  ],
                ),
                trailingChevron: false,
                withDivider: false,
              ),
            ], title: S.of(context).storage);
            final themeItems = ListTileGroup.fromOptions(
              [
                Tuple2(S.of(context).followSystem, ThemeSetting.Default),
                Tuple2(S.of(context).light, ThemeSetting.Light),
                Tuple2(S.of(context).dark, ThemeSetting.Dark),
              ],
              globalModel.theme,
              (t) {
                globalModel.theme = t;
              },
              title: S.of(context).theme,
            );
            final localeItems = ListTileGroup.fromOptions(
              [
                Tuple2(S.of(context).followSystem, null),
                const Tuple2("Deutsch", Locale("de")),
                const Tuple2("English", Locale("en")),
                const Tuple2("Español", Locale("es")),
                const Tuple2("Français", Locale("fr")),
                const Tuple2("hrvatski", Locale("hr")),
                const Tuple2("Português do Brasil", Locale("pt")),
                const Tuple2("Русский", Locale("ru")),
                const Tuple2("Türkçe", Locale("tr")),
                const Tuple2("Українська", Locale("uk")),
                const Tuple2("中文（简体）", Locale("zh")),
              ],
              globalModel.locale,
              (l) {
                globalModel.locale = l;
              },
              title: S.of(context).language,
            );
            return ListView(
              children: [
                syncItems,
                textScaleItems,
                storageItems,
                themeItems,
                localeItems,
              ],
            );
          },
        ),
      );
}
