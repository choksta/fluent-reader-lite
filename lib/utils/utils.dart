import 'dart:io';

import 'package:fluent_reader_lite/generated/l10n.dart';
import 'package:fluent_reader_lite/utils/image.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:lpinyin/lpinyin.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

abstract class Utils {
  static const syncMaxId = 9007199254740991;

  /// Strip HTML tags/entities so full-text search matches visible prose,
  /// not markup (`<p>`, `class=`, `<a href=...>`). Decoding entities matters
  /// because feeds often store `&amp;` / `&nbsp;` in their content.
  static String plainText(String html) {
    final noScript = html.replaceAll(
      RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false),
      ' ',
    );
    final noTags = noScript.replaceAll(RegExp(r'<[^>]+>'), ' ');
    // Decode &amp; LAST: decoding it first turns `&amp;lt;` into `&lt;` and
    // then into `<`, corrupting the text. Also cover apos/numeric quotes.
    return noTags
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static void openExternal(String url, {BuildContext? context}) {
    if (context != null) {
      launchSafe(url, context);
      return;
    }
    launch(url, forceSafariVC: false, forceWebView: false);
  }

  /// Launch an external URL with feedback when no handler is available;
  /// fire-and-forget `launch` silently did nothing in that case.
  static Future<bool> launchSafe(String url, BuildContext context) async {
    final uri = Uri.tryParse(url);
    var ok = false;
    if (uri != null) {
      try {
        ok = await canLaunchUrl(uri) &&
            await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        ok = false;
      }
    }
    if (!ok && context.mounted) {
      showCupertinoDialog<void>(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          title: Text(S.of(dialogContext).openLinkFailed),
          content: Text(url, maxLines: 3, overflow: TextOverflow.ellipsis),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              child: Text(S.of(dialogContext).confirm),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
        ),
      );
    }
    return ok;
  }

  static int binarySearch<T>(
      List<T> sortedList, T value, int Function(T, T) compare) {
    var min = 0;
    var max = sortedList.length;
    while (min < max) {
      var mid = min + ((max - min) >> 1);
      var element = sortedList[mid];
      var comp = compare(element, value);
      if (comp == 0) return mid;
      if (comp < 0) {
        min = mid + 1;
      } else {
        max = mid;
      }
    }
    return min;
  }

  /// Pick an .opml document through the native Android document picker.
  /// Returns null when cancelled or on platforms without the channel.
  static Future<String?> pickOpmlFile() async {
    try {
      return await const MethodChannel('frlite/bgcheck')
          .invokeMethod<String>('pickOpmlText');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> validateFavicon(String url) async {
    var flag = false;
    try {
      var uri = Uri.parse(url);
      var result = await http
          .get(uri, headers: imageRequestHeaders)
          .timeout(const Duration(seconds: 8));
      if (result.statusCode == 200) {
        var contentType =
            result.headers["Content-Type"] ?? result.headers["content-type"];
        if (contentType != null && contentType.startsWith("image")) flag = true;
      }
    } catch (_) {
      return false;
    }
    return flag;
  }

  static final _urlRegex = RegExp(
    r"^https?:\/\/(www\.)?[-a-zA-Z0-9@:%._\+~#=]{1,256}\.[a-zA-Z0-9()]{1,63}\b([-a-zA-Z0-9()@:%_\+.~#?&//=]*$)",
    caseSensitive: false,
  );
  static bool testUrl(String? url) =>
      url != null && _urlRegex.hasMatch(url.trim());

  static bool notEmpty(String? text) => text != null && text.trim().length > 0;

  static void showServiceFailureDialog(BuildContext context) {
    showCupertinoDialog(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(S.of(context).serviceFailure),
        content: Text(S.of(context).serviceFailureHint),
        actions: [
          CupertinoDialogAction(
            child: Text(S.of(context).close),
            onPressed: () {
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  static int localStringCompare(String? a, String? b) {
    a = a!.toLowerCase();
    b = b!.toLowerCase();
    try {
      String ap = PinyinHelper.getShortPinyin(a);
      String bp = PinyinHelper.getShortPinyin(b);
      return ap.compareTo(bp);
    } catch (exp) {
      return a.compareTo(b);
    }
  }

  /// Workaround for flutter_cache_manager not evicting files properly.
  /// See: https://github.com/Baseflow/flutter_cache_manager/issues/476
  static Future<void> cleanupImageCache({
    Duration stalePeriod = const Duration(days: 14),
  }) async {
    final base = await getTemporaryDirectory();
    final cacheDir = Directory(join(base.path, DefaultCacheManager.key));
    if (!cacheDir.existsSync()) return;

    final staleBefore = DateTime.now().subtract(stalePeriod);

    await for (final entity in cacheDir.list()) {
      if (entity is! File) continue;

      try {
        final stat = entity.statSync();
        if (stat.modified.isBefore(staleBefore)) {
          await entity.delete();
        }
      } on FileSystemException {
        // ignore
      }
    }
  }
}
