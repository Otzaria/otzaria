/// ה-sha256 מתוך שדה `digest` של נכס ב-GitHub (`sha256:<64 hex>`), באותיות
/// קטנות, או `null` כשחסר או אינו בצורה הזו.
String? githubAssetSha256(Object? digest) {
  if (digest is! String || !_sha256Digest.hasMatch(digest)) return null;
  return digest.substring('sha256:'.length).toLowerCase();
}

final _sha256Digest = RegExp(r'^sha256:[0-9a-fA-F]{64}$');

/// עובר על דפי ה-releases עד דף חלקי או [maxPages]. [fetchPage] קורא דף אחד
/// וזורק בכשל; release ש-[parse] זורק עליו מדולג.
Future<List<T>> fetchGithubReleases<T>({
  required Future<List<dynamic>> Function(int page) fetchPage,
  required T Function(Map<String, dynamic> release) parse,
  required int perPage,
  required int maxPages,
}) async {
  final releases = <T>[];
  for (var page = 1; page <= maxPages; page++) {
    final list = await fetchPage(page);
    for (final json in list) {
      try {
        releases.add(parse(json as Map<String, dynamic>));
      } catch (_) {
        continue;
      }
    }
    if (list.length < perPage) break;
  }
  return releases;
}
