import 'package:fluent_reader_lite/components/ios_bar_layout.dart';
import 'package:fluent_reader_lite/components/reader_bar.dart';
import 'package:fluent_reader_lite/models/service.dart';
import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/pages/article_page.dart';
import 'package:fluent_reader_lite/pages/error_log_page.dart';
import 'package:fluent_reader_lite/pages/settings/about_page.dart';
import 'package:fluent_reader_lite/pages/settings/add_source_page.dart';
import 'package:fluent_reader_lite/pages/home_page.dart';
import 'package:fluent_reader_lite/pages/search_page.dart';
import 'package:fluent_reader_lite/pages/setup_page.dart';
import 'package:fluent_reader_lite/pages/settings/feed_page.dart';
import 'package:fluent_reader_lite/pages/settings/keywords_page.dart';
import 'package:fluent_reader_lite/pages/settings/general_page.dart';
import 'package:fluent_reader_lite/pages/settings/opml_page.dart';
import 'package:fluent_reader_lite/pages/settings/reading_page.dart';
import 'package:fluent_reader_lite/pages/settings/services/feedbin_page.dart';
import 'package:fluent_reader_lite/pages/settings/services/fever_page.dart';
import 'package:fluent_reader_lite/pages/settings/services/greader_page.dart';
import 'package:fluent_reader_lite/pages/settings/services/inoreader_page.dart';
import 'package:fluent_reader_lite/pages/settings/source_edit_page.dart';
import 'package:fluent_reader_lite/pages/settings/sources_page.dart';
import 'package:fluent_reader_lite/pages/settings_page.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:fluent_reader_lite/utils/system_font_weight.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:modal_bottom_sheet/modal_bottom_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generated/l10n.dart';
import 'models/global_model.dart';
import 'package:kyant_glass/kyant_glass.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // SharedPreferences and the liquid-glass shaders are independent and both
  // are needed before the first frame — start them together instead of
  // waiting for one after the other.
  final spFuture = SharedPreferences.getInstance();
  final glassFuture = KyantGlass.precache();
  Store.sp = await spFuture;
  Global.init();
  // Android 15+ (targetSdk 35+) enforces edge-to-edge with a transparent
  // gesture bar by default. Do not set SystemUIOverlayStyle colors here: on
  // OEM ROMs that manual path repainted the gesture area opaque (verified by
  // pixel sampling). Let the system default handle it, as mature Flutter
  // readers do.
  await glassFuture;
  WidgetsBinding.instance.addObserver(_AppLifecycle());
  runApp(MyApp());
}

/// Registered as a [WidgetsBindingObserver] rather than replacing the
/// `SystemChannels.lifecycle` message handler: overriding that handler stops
/// ServicesBinding from dispatching lifecycle changes to WidgetsBinding, so
/// no widget (e.g. the glass tab bar, whose animations cancel on pause) ever
/// receives didChangeAppLifecycleState and the scheduler never pauses frames.
class _AppLifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Idle pooled sockets die in the background; close them so the first
      // refresh after resume reconnects instead of hanging until timeout.
      if (Global.service is LocalServiceHandler) {
        LocalServiceHandler.resetClient();
      }
    } else if (state == AppLifecycleState.resumed) {
      // OEM font-weight sliders can change while the app is paused; re-read
      // the system weight and rebuild the text-bearing surfaces if it moved.
      // The JNI scan runs in a background isolate so this cannot drop a frame.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (await refreshSystemWght()) {
          Global.feedsModel!.broadcast();
          Global.sourcesModel!.touch();
          Global.globalModel!.touch();
          ArticlePage.state.currentState?.onSystemWghtChanged();
        }
      });
      if (Global.server != null) {
        () async {
          try {
            await Global.server!.restart();
          } catch (exp) {
            // A failed restart leaves the asset server dead; rebuild it so
            // article pages do not stay broken until the next resume.
            Store.setErrorLog("article server: $exp");
            Global.server = null;
            await Global.startServer();
          }
        }();
      }
      final syncModel = Global.syncModel!;
      if (Global.globalModel!.syncOnStart &&
          (DateTime.now().difference(syncModel.lastSynced).inMinutes >= 10 ||
              !syncModel.lastSyncSuccess)) {
        // Not awaited: runs in the background. If the app just came back the
        // network may not be ready yet, so retry once after a short pause when
        // the first attempt fails. An interrupted sync left over from before
        // the background is queued inside SyncModel and runs right after.
        () async {
          await syncModel.syncWithService(bypassThrottle: true);
          if (!syncModel.lastSyncSuccess &&
              Global.globalModel!.syncOnStart) {
            await Future.delayed(const Duration(seconds: 5));
            if (Global.globalModel!.syncOnStart) {
              await syncModel.syncWithService(bypassThrottle: true);
            }
          }
        }();
      }
    }
  }
}

class MyApp extends StatelessWidget {
  static final Map<String, Widget Function(BuildContext)> baseRoutes = {
    "/article": (context) => ArticlePage(),
    "/search": (context) => SearchPage(),
    "/error-log": (context) => ErrorLogPage(),
    "/settings": (context) => SettingsPage(),
    "/settings/sources": (context) => SourcesPage(),
    "/settings/opml": (context) => OpmlPage(),
    "/settings/sources/add": (context) => AddSourcePage(),
    "/settings/sources/edit": (context) => SourceEditPage(),
    "/settings/feed": (context) => FeedPage(),
    "/settings/keywords": (context) => KeywordsPage(),
    "/settings/reading": (context) => ReadingPage(),
    "/settings/general": (context) => GeneralPage(),
    "/settings/about": (context) => AboutPage(),
    "/settings/service/fever": (context) => FeverPage(),
    "/settings/service/feedbin": (context) => FeedbinPage(),
    "/settings/service/inoreader": (context) => InoreaderPage(),
    "/settings/service/greader": (context) => GReaderPage(),
    "/settings/service": (context) {
      var serviceType =
          SyncService.values[Store.sp.getInt(StoreKeys.SYNC_SERVICE) ?? 0];
      switch (serviceType) {
        case SyncService.Fever:
          return FeverPage();
        case SyncService.Feedbin:
          return FeedbinPage();
        case SyncService.GReader:
          return GReaderPage();
        case SyncService.Inoreader:
          return InoreaderPage();
        case SyncService.Local:
        case SyncService.None:
          return SetupPage(embedded: true);
      }
    },
  };
  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: Global.globalModel),
        ChangeNotifierProvider.value(value: Global.sourcesModel),
        ChangeNotifierProvider.value(value: Global.itemsModel),
        ChangeNotifierProvider.value(value: Global.feedsModel),
        ChangeNotifierProvider.value(value: Global.groupsModel),
        ChangeNotifierProvider.value(value: Global.syncModel),
      ],
      child: Consumer<GlobalModel>(
        builder: (context, globalModel, child) => CupertinoApp(
          title: "Fluent Reader",
          debugShowCheckedModeBanner: false,
          localizationsDelegates: [
            // ... app-specific localization delegate[s] here
            S.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          locale: globalModel.locale,
          supportedLocales: [
            const Locale("de"),
            const Locale("en"),
            const Locale("es"),
            const Locale("zh"),
            const Locale("fr"),
            const Locale("uk"),
            const Locale("hr"),
            const Locale("pt"),
            const Locale("tr"),
            const Locale("ru"),
          ],
          localeResolutionCallback: (_locale, supportedLocales) {
            // Flutter passes null when the platform locale cannot be resolved.
            _locale = Locale(_locale?.languageCode ?? supportedLocales.first.languageCode);
            if (globalModel.locale != null)
              return globalModel.locale;
            else if (supportedLocales.contains(_locale))
              return _locale;
            else
              return Locale("en");
          },
          theme: CupertinoThemeData(
            primaryColor: AppColors.accent,
            brightness: globalModel.getBrightness(),
          ),
          routes: {
            "/": (context) => CupertinoScaffold(
              body: CupertinoTheme(
                // For fixing the bug with modal_bottom_sheet overriding primary color
                data: CupertinoTheme.of(context)
                    .copyWith(primaryColor: AppColors.accent),
                child: HomePage(),
              ),
            ),
            ...baseRoutes,
          },
          builder: (context, child) {
            // modal_bottom_sheet and overlay_dialog still use the SDK widgets.
            // ignore: deprecated_member_use
            Widget app = CupertinoUiCompatibilityBridge(
              // ignore: deprecated_member_use
              child: MaterialUiCompatibilityBridge(child: child!),
            );
            // Keep both system bars transparent (edge-to-edge) and flip the
            // icon brightness with the theme so they stay legible.
            final dark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
            final iconBrightness = dark ? Brightness.light : Brightness.dark;
            app = AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: iconBrightness,
                statusBarBrightness: dark ? Brightness.dark : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
                systemNavigationBarIconBrightness: iconBrightness,
                systemNavigationBarContrastEnforced: false,
                systemStatusBarContrastEnforced: false,
              ),
              child: app,
            );
            app = Theme(
              data: ThemeData(brightness: CupertinoTheme.brightnessOf(context)),
              child: IosBarLayoutProvider(
                child: ReaderTransparencyTheme(child: app),
              ),
            );
            // Follow the OEM system font weight (HyperOS/ColorOS/MagicOS…)
            // so body text matches native rendering. Null on unsupported
            // devices keeps the default weight.
            final wght = wghtVariations(400);
            if (wght != null) {
              app = DefaultTextStyle.merge(
                style: TextStyle(fontVariations: wght),
                child: app,
              );
            }
            final mediaQueryData = MediaQuery.of(context);
            final textScale = Global.globalModel!.textScale;
            if (textScale == null) return app;
            return MediaQuery(
              data: mediaQueryData.copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: app,
            );
          },
        ),
      ),
    );
  }
}
