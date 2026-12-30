import 'package:fluent_reader_lite/models/feeds_model.dart';
import 'package:fluent_reader_lite/models/global_model.dart';
import 'package:fluent_reader_lite/models/groups_model.dart';
import 'package:fluent_reader_lite/models/items_model.dart';
import 'package:fluent_reader_lite/models/service.dart';
import 'package:fluent_reader_lite/models/services/feedbin.dart';
import 'package:fluent_reader_lite/models/services/fever.dart';
import 'package:fluent_reader_lite/models/services/greader.dart';
import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/models/sources_model.dart';
import 'package:fluent_reader_lite/models/sync_model.dart';
import 'package:fluent_reader_lite/utils/db.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:fluent_reader_lite/utils/utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:jaguar/serve/server.dart';
import 'package:jaguar_flutter_asset/jaguar_flutter_asset.dart';
import 'package:sqflite/sqflite.dart';

abstract class Global {
  static bool _initialized = false;
  static GlobalModel? globalModel;
  static SourcesModel? sourcesModel;
  static ItemsModel? itemsModel;
  static FeedsModel? feedsModel;
  static GroupsModel? groupsModel;
  static SyncModel? syncModel;
  static ServiceHandler? service;
  static Database? db;
  static Jaguar? server;
  // True while the cold-start sync is running; prevents the first resumed
  // lifecycle event from queueing a duplicate full sync right after launch.
  static bool coldStartSyncing = false;
  static final GlobalKey<NavigatorState> articlePanel = GlobalKey();

  static void init() {
    assert(!_initialized);
    _initialized = true;
    globalModel = GlobalModel();
    sourcesModel = SourcesModel();
    itemsModel = ItemsModel();
    feedsModel = FeedsModel();
    groupsModel = GroupsModel();
    var serviceType =
        SyncService.values[Store.sp.getInt(StoreKeys.SYNC_SERVICE) ?? 0];
    switch (serviceType) {
      case SyncService.None:
        // Fresh install: default to local mode so no account is ever required.
      case SyncService.Local:
        service = LocalServiceHandler();
        break;
      case SyncService.Fever:
        service = FeverServiceHandler();
        break;
      case SyncService.Feedbin:
        service = FeedbinServiceHandler();
        break;
      case SyncService.GReader:
      case SyncService.Inoreader:
        service = GReaderServiceHandler();
        break;
    }
    syncModel = SyncModel();
    _initContents();
  }

  static void _initContents() async {
    coldStartSyncing = true;
    try {
      db = await DatabaseHelper.getDatabase();
      // 0 means "never delete", so skip the entire cleanup pass.
      if (globalModel!.keepItemsDays > 0) {
        final cutoff = DateTime.now()
            .subtract(Duration(days: globalModel!.keepItemsDays))
            .millisecondsSinceEpoch;
      // Collect the ids first so saved reading positions for expired articles
      // can be dropped together with the rows.
      final expired = await db!.query(
        "items",
        columns: ["iid"],
        where: "date < ? AND starred = 0",
        whereArgs: [cutoff],
      );
      await db!.delete(
        "items",
        where: "date < ? AND starred = 0",
        whereArgs: [cutoff],
      );
        if (expired.isNotEmpty) {
          Store.removeReadPositions(expired.map((r) => r["iid"] as String));
        }
      }
      // The local asset server only backs article rendering. If its port is still
      // held by a previous instance, serve() throws — and letting that propagate
      // would skip every step below, leaving the UI on a spinner forever.
      try {
        server = Jaguar(address: "127.0.0.1", port: 9000);
        server!.addRoute(serveFlutterAssets());
        await server!.serve();
      } catch (exp) {
        server = null;
        Store.setErrorLog("article server: $exp");
      }
      await sourcesModel!.init();
      await feedsModel!.all.init();
      if (globalModel!.syncOnStart) {
        await syncModel!.syncWithService(bypassThrottle: true);
        // On a cold start right after the phone wakes, the network stack may not
        // be ready yet and every fetch fails. Retry once shortly after instead of
        // leaving the list stale until the user pulls to refresh.
        if (!syncModel!.lastSyncSuccess) {
          await Future.delayed(const Duration(seconds: 5));
          await syncModel!.syncWithService(bypassThrottle: true);
        }
      }
      Utils.cleanupImageCache();
    } finally {
      coldStartSyncing = false;
    }
  }

  static Brightness currentBrightness(BuildContext context) {
    return globalModel!.getBrightness() ??
        MediaQuery.of(context).platformBrightness;
  }

  static const tabletBreakpoint = 640.0;

  static bool isTablet(BuildContext context) =>
      MediaQuery.sizeOf(context).width > tabletBreakpoint;

  static NavigatorState? responsiveNavigator(BuildContext context) {
    return articlePanel.currentState ??
        Navigator.of(context, rootNavigator: true);
  }
}
