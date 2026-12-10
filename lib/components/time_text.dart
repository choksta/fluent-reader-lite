import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:intl/intl.dart';

/// Shows the article's precise publish time instead of a relative "9m / 3h"
/// label. The year is omitted for the current year to keep the row compact,
/// and the date is included once the article is older than today.
class TimeText extends StatelessWidget {
  final DateTime? date;
  final TextStyle? style;

  TimeText(this.date, {this.style, Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final d = date;
    if (d == null) return const SizedBox.shrink();
    final locale = Localizations.localeOf(context).toString();
    final now = DateTime.now();
    final sameYear = d.year == now.year;
    final sameDay =
        d.year == now.year && d.month == now.month && d.day == now.day;

    // Today: HH:mm. This year: M/d HH:mm. Earlier: yyyy/M/d HH:mm.
    final String pattern;
    if (sameDay) {
      pattern = 'HH:mm';
    } else if (sameYear) {
      pattern = 'M/d HH:mm';
    } else {
      pattern = 'yyyy/M/d';
    }
    return Text(DateFormat(pattern, locale).format(d), style: style);
  }
}
