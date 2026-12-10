import 'dart:ui' show FontVariation;

import 'package:android_system_font_weight/android_system_font_weight.dart';

/// System-wide variable-font weight (OpenType `wght` axis) configured in the
/// OEM ROM's font settings (HyperOS/MIUI, ColorOS, OriginOS, MagicOS).
///
/// Flutter's text stack ignores that setting, so native apps and this app would
/// otherwise render text at different weights. Read once at startup; null on
/// unsupported platforms/devices (the app then keeps its normal weights).
final double? systemWght = AndroidSystemFontWeight.getWght();

/// Build a `wght` variation for a logical weight while preserving hierarchy.
///
/// A global `fontVariations` wght overrides `fontWeight`, which would flatten
/// bold headings to the same weight as body text. Adding the logical delta
/// (e.g. +200 for a 600 heading over 400 body) keeps the emphasis relative to
/// the user's chosen base weight. Returns null when the device exposes no
/// system weight, so the existing [TextStyle.fontWeight] still applies.
List<FontVariation>? wghtVariations(double logicalWeight) {
  final base = systemWght;
  if (base == null) return null;
  final w = (base + (logicalWeight - 400)).clamp(100, 900).toDouble();
  return [FontVariation('wght', w)];
}
