// The project uses cupertino_ui's color types throughout (Badge and other
// widgets accept that type), so tokens must come from the same package.
import 'package:cupertino_ui/cupertino_ui.dart';

/// Single source of truth for visual values shared across the app.
///
/// Values are copied verbatim from the pre-token code, so introducing this
/// file changes no pixels. Use the semantic members instead of raw values;
/// when a value must change, change it here once.
abstract final class AppColors {
  /// The app accent. In Flutter, `CupertinoColors.activeBlue == systemBlue`,
  /// so every former blue spelling resolves to the same color.
  static const CupertinoDynamicColor accent = CupertinoColors.activeBlue;

  /// Unread / starred marker. Kept as a fixed accent (it was never themed),
  /// but reached through a token so it can be themed later in one place.
  static const Color indicator = Color.fromRGBO(255, 170, 68, 1);
}

/// Semantic font sizes. Values mirror the existing hardcoded sizes exactly.
abstract final class AppText {
  static const double capsuleLabel = 11;
  static const double caption = 12;
  static const double subtitle = 13;
  static const double body = 14;
  static const double title = 16;
  static const double section = 18;
  static const double hero = 24;
}

abstract final class AppRadius {
  static const double sm = 4;
  static const double md = 8;
  static const double lg = 16;
}

/// Animation durations only. Business timing (debounce, double-tap window,
/// sync-settle grace) is deliberately not here — it is not visual motion.
abstract final class AppMotion {
  static const Duration quick = Duration(milliseconds: 150);
  static const Duration settle = Duration(milliseconds: 240);
  static const Duration reveal = Duration(milliseconds: 250);
  static const Duration slide = Duration(milliseconds: 300);
}
