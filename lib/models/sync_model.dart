import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class SyncModel with ChangeNotifier {
  bool hasService = Global.service != null;
  bool syncing = false;
  bool _lastSyncSuccess = Store.sp.getBool(StoreKeys.LAST_SYNC_SUCCESS) ?? true;
  DateTime _lastSynced = DateTime.fromMillisecondsSinceEpoch(
    Store.sp.getInt(StoreKeys.LAST_SYNCED) ?? 0
  );

  void checkHasService() {
    var value = Global.service != null;
    if (value != hasService) {
      hasService = value;
      notifyListeners();
    }
  }

  Future<void> removeService() async {
    if (syncing || Global.service == null) return;
    syncing = true;
    notifyListeners();
    try {
      var sids = Global.sourcesModel!.getSources().map((s) => s.id).toList();
      await Global.sourcesModel!.removeSources(sids);
      Global.service!.remove();
      hasService = false;
    } catch (exp) {
      Store.setErrorLog("remove service: $exp");
    } finally {
      // Without this, a failure halfway through left syncing=true forever and
      // blocked every later sync / refresh.
      syncing = false;
      notifyListeners();
    }
  }

  bool get lastSyncSuccess => _lastSyncSuccess;
  set lastSyncSuccess(bool value) {
    _lastSyncSuccess = value;
    Store.sp.setBool(StoreKeys.LAST_SYNC_SUCCESS, value);
  }

  DateTime get lastSynced => _lastSynced;
  set lastSynced(DateTime value) {
    _lastSynced = value;
    Store.sp.setInt(StoreKeys.LAST_SYNCED, value.millisecondsSinceEpoch);
  }

  Future<void> syncWithService({bool force = false}) async {
    if (syncing || Global.service == null) return;
    syncing = true;
    notifyListeners();
    try {
      // A manual pull-to-refresh bypasses the per-source fetch throttle.
      if (Global.service is LocalServiceHandler) {
        final local = Global.service as LocalServiceHandler;
        local.forceFetch = force;
        // Reset before any work: if updateSources()/syncItems() throws before
        // fetchItems() runs, the finally must not advance lastSynced using a
        // stale flag left over from a previous sync.
        local.lastFetchIssuedRequest = false;
        local.lastFailedSources = 0;
      }
      await Global.service!.reauthenticate();
      await Global.sourcesModel!.updateSources();
      await Global.itemsModel!.syncItems();
      await Global.itemsModel!.fetchItems();
      lastSyncSuccess = true;
    } catch (exp) {
      lastSyncSuccess = false;
      Store.setErrorLog(exp.toString());
      debugPrint('sync failed: $exp');
    } finally {
      // Everything that must happen regardless of outcome lives here. Leaving
      // `syncing` reset outside the finally meant a throw inside the catch
      // (error logging itself) latched syncing=true and blocked every future
      // refresh until the app restarted.
      if (Global.service is LocalServiceHandler) {
        final local = Global.service as LocalServiceHandler;
        local.forceFetch = false;
        // Only advance lastSynced when a real network request went out. A sync
        // where every local source was throttled must not reset the clock —
        // doing so hid the real fetch time and delayed the next refresh by a
        // full throttle window.
        if (local.lastFetchIssuedRequest) lastSynced = DateTime.now();
      } else {
        lastSynced = DateTime.now();
      }
      syncing = false;
      notifyListeners();
    }
  }
}