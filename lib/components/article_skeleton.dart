import 'package:cupertino_ui/cupertino_ui.dart';

/// First-open placeholder for the reader while the WebView boots: shows the
/// real title/source plus grey skeleton bars instead of a bare spinner.
class ArticleSkeleton extends StatelessWidget {
  const ArticleSkeleton({super.key, required this.title, this.sourceName});

  final String title;
  final String? sourceName;

  @override
  Widget build(BuildContext context) {
    final top =
        MediaQuery.paddingOf(context).top + kMinInteractiveDimensionCupertino;
    final grey = CupertinoColors.systemGrey5.resolveFrom(context);
    final greyStrong = CupertinoColors.systemGrey4.resolveFrom(context);
    Widget line(double widthFactor) => FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: widthFactor,
          child: Container(
            height: 13,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: grey,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        );
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(24, top + 8, 24, 24),
      children: [
        if (sourceName != null && sourceName!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              sourceName!,
              style: TextStyle(
                fontSize: 13,
                color: CupertinoColors.secondaryLabel.resolveFrom(context),
              ),
            ),
          ),
        Text(
          title,
          style: TextStyle(
            fontSize: 22,
            height: 1.35,
            fontWeight: FontWeight.w700,
            color: CupertinoColors.label.resolveFrom(context),
          ),
        ),
        const SizedBox(height: 12),
        Container(
          width: 120,
          height: 11,
          margin: const EdgeInsets.only(bottom: 24),
          decoration: BoxDecoration(
            color: grey,
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        Container(
          height: 180,
          margin: const EdgeInsets.only(bottom: 24),
          decoration: BoxDecoration(
            color: greyStrong.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        line(1.0),
        line(0.94),
        line(0.98),
        line(0.72),
        const SizedBox(height: 12),
        line(1.0),
        line(0.9),
        line(0.96),
        line(0.6),
      ],
    );
  }
}
