import 'dart:convert';

import 'package:http/http.dart' as http;

/// This fork's GitHub repository, where releases are published.
const updateRepo = 'choksta/fluent-reader-lite';

/// Latest published release of [updateRepo].
class UpdateInfo {
  /// Release tag, e.g. `v2.0.3`.
  final String tag;

  /// Web page of the release (download links + notes).
  final String htmlUrl;

  const UpdateInfo({required this.tag, required this.htmlUrl});
}

/// Compares two version strings (`2.0.3`, `v2.0.3`, `2.0.3+60`…) numerically.
/// Returns > 0 when [a] is newer than [b], 0 when equal, < 0 when older.
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    final core = v.replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    return core.split('.').map((e) => int.tryParse(e.trim()) ?? 0).toList();
  }

  final pa = parts(a);
  final pb = parts(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < len; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// Fetches the latest release from the GitHub API.
/// Throws on network failure, non-2xx status or malformed payload.
Future<UpdateInfo> fetchLatestRelease() async {
  final resp = await http
      .get(
        Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest'),
        headers: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'FluentReaderLite',
        },
      )
      .timeout(const Duration(seconds: 8));
  if (resp.statusCode < 200 || resp.statusCode >= 300) {
    throw Exception('GitHub API ${resp.statusCode}');
  }
  final data = jsonDecode(resp.body) as Map<String, dynamic>;
  final tag = data['tag_name'] as String?;
  final htmlUrl = data['html_url'] as String?;
  if (tag == null || htmlUrl == null) {
    throw Exception('Malformed release payload');
  }
  return UpdateInfo(tag: tag, htmlUrl: htmlUrl);
}
