import 'dart:async';

import 'package:fluent_reader_lite/models/services/local.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:fluent_reader_lite/utils/store.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class SyncModel with ChangeNotifier {
  bool hasService = Global.service != null;
  bool syncing = false;

  /// Source-level refresh feedback for the UI (local service only).
  int syncDone = 0;
  int syncTotal = 0;
  List<String> failedSources = const [];
  bool _activeForce = false;
  bool _pendingSync = false;
  bool _pendingForce = false;
  bool _pendingBypassThrottle = false;
  Completer<void>? _pendingCompleter;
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

  /// [force]: manual pull-to-refresh — bypasses the per-source throttle AND
  /// sends no conditional headers (must fetch a fresh 200).
  /// [bypassThrottle]: resume / cold-start sync — bypasses the throttle but
  /// keeps the ETag / Last-Modified conditional request (unchanged feeds 304).
  ///
  /// If another sync is running, this request is queued and the returned
  /// future settles only once that queued run has actually finished (so the
  /// pull-to-refresh spinner stays up for the real refresh, not just for the
  /// queueing).
  Future<void> syncWithService({
    bool force = false,
    bool bypassThrottle = false,
  }) {
    if (Global.service == null) return Future.value();
    if (syncing) {
      // A resume/manual request arriving while a sync is in flight (e.g. one
      // frozen together with the app in the background) must not be dropped:
      // queue it and run again as soon as the current sync finishes.
      _pendingSync = true;
      _pendingForce = _pendingForce || force;
      _pendingBypassThrottle = _pendingBypassThrottle || bypassThrottle;
      if (force && !_activeForce && Global.service is LocalServiceHandler) {
        // A user pull must not wait out a background/resume sync stuck on dead
        // sockets for its request timeout: fail the in-flight requests now and
        // let the queued force refresh take over.
        (Global.service as LocalServiceHandler).abortFetch();
      }
      return (_pendingCompleter ??= Completer<void>()).future;
    }
    return _runSync(force: force, bypassThrottle: bypassThrottle);
  }

  Future<void> _runSync({bool force = false, bool bypassThrottle = false}) async {
    var runForce = force;
    var runBypass = bypassThrottle;
    while (true) {
      _pendingSync = false;
      _pendingForce = false;
      _pendingBypassThrottle = false;
      syncing = true;
      _activeForce = runForce;
      syncDone = 0;
      syncTotal = 0;
      if (failedSources.isNotEmpty) failedSources = const [];
      notifyListeners();
      try {
        // A manual pull-to-refresh bypasses the per-source fetch throttle.
        if (Global.service is LocalServiceHandler) {
          final local = Global.service as LocalServiceHandler;
          local.onFetchProgress = () {
            syncDone = local.fetchDone;
            syncTotal = local.fetchTotal;
            failedSources = local.failedSourceIds.toList(growable: false);
            notifyListeners();
          };
          local.forceFetch = runForce;
          local.bypassThrottle = runBypass;
          // Reset before any work: if updateSources()/syncItems() throws before
          // fetchItems() runs, the finally must not advance lastSynced using a
          // stale flag left over from a previous sync.
          local.lastFetchIssuedRequest = false;
          local.lastFetchSucceeded = false;
          local.lastFailedSources = 0;
        }
        await Global.service!.reauthenticate();
        await Global.sourcesModel!.updateSources();
        await Global.itemsModel!.syncItems();
        await Global.itemsModel!.fetchItems();
        final local = Global.service is LocalServiceHandler
            ? Global.service as LocalServiceHandler
            : null;
        if (local != null &&
            local.lastFetchIssuedRequest &&
            !local.lastFetchSucceeded) {
          // Every attempted source failed (dead sockets after a long background,
          // network not ready yet). Treat as a failed sync so the resume path
          // tries again instead of counting this as a fresh sync time.
          lastSyncSuccess = false;
        } else {
          lastSyncSuccess = true;
        }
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
          local.bypassThrottle = false;
          // Only advance lastSynced when a request actually succeeded. A sync
          // where every source was throttled, or where every request failed
          // (e.g. sockets killed while backgrounded), must not reset the clock —
          // doing so hid the real fetch time and delayed the next refresh by the
          // full 10-minute resume gate / throttle window.
          if (local.lastFetchIssuedRequest && local.lastFetchSucceeded) {
            lastSynced = DateTime.now();
          }
        } else {
          lastSynced = DateTime.now();
        }
      }
      if (Global.service is LocalServiceHandler) {
        final local = Global.service as LocalServiceHandler;
        local.onFetchProgress = null;
        failedSources = local.failedSourceIds.toList(growable: false);
        notifyListeners();
      }
      if (_pendingSync) {
        // Run the queued refresh right away; syncing stays true so callers
        // (incl. pull-to-refresh) wait for this real run.
        runForce = _pendingForce;
        runBypass = _pendingBypassThrottle;
        continue;
      }
      syncing = false;
      _activeForce = false;
      notifyListeners();
      final waiter = _pendingCompleter;
      _pendingCompleter = null;
      waiter?.complete();
      break;
    }
  }
}
