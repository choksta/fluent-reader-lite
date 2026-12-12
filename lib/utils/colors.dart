import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:fluent_reader_lite/utils/design_tokens.dart';
import 'package:material_ui/material_ui.dart';

class MyColors {
  static const background = CupertinoDynamicColor.withBrightness(
    color: CupertinoColors.extraLightBackgroundGray,
    darkColor: CupertinoColors.black,
  );

  static const tileBackground = CupertinoDynamicColor.withBrightness(
    color: CupertinoColors.white,
    darkColor: CupertinoColors.darkBackgroundGray,
  );

  static const barDivider = CupertinoDynamicColor.withBrightness(
    color: CupertinoColors.systemGrey2,
    darkColor: CupertinoColors.black,
  );

  static const dynamicBlack = CupertinoDynamicColor.withBrightness(
    color: CupertinoColors.black,
    darkColor: CupertinoColors.white,
  );

  static const dynamicDarkGrey = CupertinoDynamicColor.withBrightness(
    color: Colors.black87,
    darkColor: Colors.white70,
  );

  /// Alias kept for compatibility; the value lives in AppColors.
  static const indicatorOrange = AppColors.indicator;
}