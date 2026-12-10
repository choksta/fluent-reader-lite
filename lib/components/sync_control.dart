import 'package:fluent_reader_lite/utils/global.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class SyncControl extends StatelessWidget {
  const SyncControl({super.key});

  @override
  Widget build(BuildContext context) => CupertinoSliverRefreshControl(
    // syncWithService already returns a Future that settles on success, failure
    // and the already-syncing case. The old completer/listener waited for a
    // notifyListeners that never fires when a sync was already in flight, so
    // pull-to-refresh span forever.
    onRefresh: () => Global.syncModel!.syncWithService(force: true),
  );
}
