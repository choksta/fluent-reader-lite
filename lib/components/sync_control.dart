import 'package:fluent_reader_lite/generated/l10n.dart';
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
    builder: (context, state, pulledExtent, refreshTrigger, extent) {
      if (state == RefreshIndicatorMode.refresh) {
        return Center(
          child: ListenableBuilder(
            listenable: Global.syncModel!,
            builder: (context, _) {
              final m = Global.syncModel!;
              final label = m.syncTotal > 0
                  ? '${S.of(context).syncing} ${m.syncDone}/${m.syncTotal}'
                  : S.of(context).syncing;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CupertinoActivityIndicator(radius: 10),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      color: CupertinoColors.secondaryLabel.resolveFrom(
                        context,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      }
      return CupertinoSliverRefreshControl.buildRefreshIndicator(
        context,
        state,
        pulledExtent,
        refreshTrigger,
        extent,
      );
    },
  );
}
