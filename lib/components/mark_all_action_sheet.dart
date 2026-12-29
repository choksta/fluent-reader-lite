import 'package:fluent_reader_lite/components/my_action_sheet_action.dart';
import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/utils/global.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class MarkAllActionSheet extends StatelessWidget {
  final Set<String?>? sids;

  MarkAllActionSheet(this.sids, {Key? key}) : super(key: key);

  DateTime _offset(int days) {
    return DateTime.now().subtract(Duration(days: days));
  }

  Future<void> _markAll(BuildContext context, {DateTime? date}) async {
    Navigator.of(context, rootNavigator: true).pop();
    if (date == null) {
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          content: Text(S.of(dialogContext).markAllConfirm),
          actions: [
            CupertinoDialogAction(
              child: Text(S.of(dialogContext).cancel),
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              child: Text(S.of(dialogContext).confirm),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    Global.itemsModel!.markAllRead(sids!, date: date);
  }

  @override
  Widget build(BuildContext context) {
    final sheet = CupertinoActionSheet(
      title: Text(S.of(context).markAll),
      actions: [
        MyActionSheetAction(
          isDestructiveAction: true,
          child: Text(S.of(context).allArticles),
          onPressed: () { _markAll(context); },
        ),
        MyActionSheetAction(
          child: Text(S.of(context).daysAgo(1)),
          onPressed: () { _markAll(context, date: _offset(1)); },
        ),
        MyActionSheetAction(
          child: Text(S.of(context).daysAgo(3)),
          onPressed: () { _markAll(context, date: _offset(3)); },
        ),
        MyActionSheetAction(
          child: Text(S.of(context).daysAgo(7)),
          onPressed: () { _markAll(context, date: _offset(7)); },
        ),
      ],
      cancelButton: MyActionSheetAction(
        child: Text(S.of(context).cancel),
        onPressed: () { 
          Navigator.of(context, rootNavigator: true).pop();
        },
      ),
    ); 
    return sheet;
  }
}
