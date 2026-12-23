import 'dart:isolate';
import 'dart:ui' show FontVariation;

import 'package:android_system_font_weight/android_system_font_weight.dart';

/// System-wide variable-font weight (OpenType `wght` axis) configured in the
/// OEM ROM's font settings (HyperOS/MIUI, ColorOS, OriginOS, MagicOS).
///
/// Flutter's text stack ignores that setting, so native apps and this app would
/// otherwise render text at different weights. Read at startup and refreshed
/// when the app returns to the foreground; null on unsupported platforms or
/// devices (the app then keeps its normal weights).
double? _systemWght;

/// The device font's own mapping from logical weights (w400, w500, w600, …) to
/// actual `wght` axis values. It is NOT linear on every OEM: Xiaomi's MiSans
/// maps w400→330 but w600→450 (+120, not the CSS-assumed +200), so a fixed
/// delta made headings look far bolder than the system's own bold.
Map<int, double> _logicalAxis = const {};
bool _wghtLoaded = false;

double? get systemWght {
  _ensureLoaded();
  return _systemWght;
}

void _ensureLoaded() {
  if (_wghtLoaded) return;
  _wghtLoaded = true;
  _systemWght = AndroidSystemFontWeight.getWght();
  _logicalAxis = _parseLogicalAxis(AndroidSystemFontWeight.getRawData());
}

/// Collect the weight and font-axis data. Runs inside a short-lived isolate:
/// the JNI scan takes ~60 ms and would otherwise block the UI thread (first
/// frame at startup, a dropped frame after every resume).
({double? wght, Map<String, String> fonts}) _collectRaw() {
  AndroidSystemFontWeight.getRawData(refresh: true);
  final wght = AndroidSystemFontWeight.getWght();
  final raw = AndroidSystemFontWeight.getRawData();
  return (
    wght: wght,
    fonts: {
      for (final entry in raw.entries)
        if (entry.key.startsWith('font:')) entry.key: entry.value,
    },
  );
}

Future<void> _loadSystemWght() async {
  _wghtLoaded = true;
  try {
    final r = await Isolate.run(_collectRaw);
    _systemWght = r.wght;
    _logicalAxis = _parseLogicalAxis(r.fonts);
  } catch (_) {
    // JNI unavailable in a background isolate: fall back to a sync read.
    _wghtLoaded = false;
    _ensureLoaded();
  }
}

Map<int, double> _parseLogicalAxis(Map<String, String> raw) {
  // Raw keys look like `font:MiSansVF.ttf#0/w400` with value `wght=330.0`
  // (or `static` for fonts without a wght axis).
  final byFont = <String, Map<int, double>>{};
  for (final entry in raw.entries) {
    if (!entry.key.startsWith('font:')) continue;
    final slash = entry.key.lastIndexOf('/');
    if (slash < 0) continue;
    final weightPart = entry.key.substring(slash + 1);
    if (!weightPart.startsWith('w')) continue;
    final logical = double.tryParse(weightPart.substring(1));
    if (logical == null) continue;
    final match = RegExp(r'wght=([0-9.]+)').firstMatch(entry.value);
    if (match == null) continue;
    final axis = double.tryParse(match.group(1)!);
    if (axis == null) continue;
    final font = entry.key.substring(0, slash);
    (byFont[font] ??= <int, double>{})[logical.round()] = axis;
  }
  // Prefer the family with the most weights (the main CJK family, e.g.
  // MiSansVF) that also defines the 400 body weight.
  Map<int, double>? best;
  for (final axes in byFont.values) {
    if (!axes.containsKey(400)) continue;
    if (best == null || axes.length > best.length) best = axes;
  }
  return best ?? const <int, double>{};
}

/// Re-read the system weight and font axis table after returning to the
/// foreground: OEM font-weight sliders can change while the app is paused.
/// Returns true when the resolved base weight changed.
Future<bool> refreshSystemWght() async {
  final previous = systemWght;
  await _loadSystemWght();
  return previous != _systemWght;
}

/// Resolved `wght` axis value for a logical weight (400 = body, 600/800 = bold
/// levels), or null when the device exposes no system weight. The WebView
/// article renderer uses this too, so body text follows the same weight the
/// Flutter UI does.
///
/// The bold delta is capped (120 for w600/w700, 190 for w800): the Xiaomi
/// MiSans steps that looked right in practice. OEM fonts with a 1:1 axis
/// (ColorOS OPPO Sans: w600 = +200) made headings look bolder than the
/// system UI, so steeper mappings (and the linear fallback) are clamped to
/// the same conservative steps.
double? wghtForLogical(double logicalWeight) {
  final base = systemWght;
  if (base == null) return null;
  final bodyAxis = _logicalAxis[400];
  final targetAxis = _logicalAxis[logicalWeight.round()];
  var delta = (bodyAxis != null && targetAxis != null)
      ? targetAxis - bodyAxis
      : logicalWeight - 400;
  if (delta > 0) {
    final cap = logicalWeight >= 800 ? 190.0 : 120.0;
    if (delta > cap) delta = cap;
  }
  return (base + delta).clamp(100, 900).toDouble();
}

/// Build a `wght` variation for a logical weight while preserving hierarchy.
///
/// A global `fontVariations` wght overrides `fontWeight`, which would flatten
/// bold headings to the same weight as body text. The delta comes from the
/// device font's own axis table (e.g. MiSans w400=330 → w600=450, +120),
/// clamped to the conservative caps in [wghtForLogical]; devices without an
/// axis table fall back to the same capped linear assumption.
/// Returns null when the device exposes no system weight, so the existing
/// [TextStyle.fontWeight] still applies.
List<FontVariation>? wghtVariations(double logicalWeight) {
  final w = wghtForLogical(logicalWeight);
  return w == null ? null : [FontVariation('wght', w)];
}
