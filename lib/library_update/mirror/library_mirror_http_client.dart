import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:path/path.dart' as p;

import 'library_mirror.dart';

/// לקוח HTTP שעונה מהמראה שבכונן כאילו היה GitHub: נקודות ה-API של releases
/// והורדת נכסים, כולל Range ו-If-Range שמנגנון ההמשך של ההורדה נשען עליהם.
///
/// כתובת שאינה במראה מקבלת 404 — הלקוח לעולם אינו פונה לרשת.
class LibraryMirrorHttpClient extends http.BaseClient
    implements LocalSourceClient {
  LibraryMirrorHttpClient(this.mirror);

  final LibraryMirror mirror;
  final _releases = <String, Future<List<Map<String, dynamic>>>>{};

  @override
  bool get isLocalSource => true;

  static const _githubApiHost = 'api.github.com';
  static const _defaultPerPage = 30;
  static const _maxPerPage = 100;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await request.finalize().drain<void>();
    final head = request.method == 'HEAD';
    if (!head && request.method != 'GET') return _status(request, 405);
    if (request.url.host.toLowerCase() == _githubApiHost) {
      return _api(request, head: head);
    }
    final file = mirror.file(request.url);
    if (file == null) return _status(request, 404);
    return _file(request, file, head: head);
  }

  // ----- API -----

  Future<http.StreamedResponse> _api(
    http.BaseRequest request, {
    required bool head,
  }) async {
    final segments = request.url.pathSegments
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.length < 4 ||
        segments[0] != 'repos' ||
        segments[3] != 'releases') {
      return _status(request, 404);
    }
    final repository = mirror.repository(segments[1], segments[2]);
    if (repository == null) return _status(request, 404);
    final path = repository.releasesPath;
    final List<Map<String, dynamic>> releases;
    if (path == null) {
      releases = [...?repository.releases?.map(_withFileDigests)];
    } else {
      try {
        releases = await (_releases[path] ??= _readReleases(path));
      } on LibraryMirrorException {
        // קריאה שנכשלה לא נשמרת: ניסיון חוזר קורא שוב מהכונן.
        _releases.remove(path);
        rethrow;
      }
    }

    final rest = segments.sublist(4);
    final Object? body = switch (rest) {
      [] => _page(releases, request.url.queryParameters),
      ['latest'] => _latest(releases, repository.latestTag),
      ['tags', final tag] => _byTag(releases, tag),
      _ => null,
    };
    if (body == null) return _status(request, 404);
    return _json(request, body, head: head);
  }

  static List<Map<String, dynamic>> _page(
    List<Map<String, dynamic>> releases,
    Map<String, String> query,
  ) {
    final perPage = (int.tryParse(query['per_page'] ?? '') ?? _defaultPerPage)
        .clamp(1, _maxPerPage);
    final page = math.max(1, int.tryParse(query['page'] ?? '') ?? 1);
    final start = (page - 1) * perPage;
    if (start >= releases.length) return const [];
    return releases.sublist(start, math.min(start + perPage, releases.length));
  }

  static Map<String, dynamic>? _latest(
    List<Map<String, dynamic>> releases,
    String? latestTag,
  ) {
    if (latestTag != null) return _byTag(releases, latestTag);
    for (final release in releases) {
      if (release['draft'] != true && release['prerelease'] != true) {
        return release;
      }
    }
    return null;
  }

  static Map<String, dynamic>? _byTag(
    List<Map<String, dynamic>> releases,
    String tag,
  ) {
    for (final release in releases) {
      if (release['tag_name'] == tag) return release;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> _readReleases(String path) async {
    final String text;
    try {
      text = await (await mirror.readableFile(path)).readAsString();
    } on FileSystemException {
      throw LibraryMirrorException(
        LibraryMessages.mirrorFileUnavailable(p.basename(path)),
      );
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is List && decoded.every((r) => r is Map<String, dynamic>)) {
        return [
          for (final release in decoded.cast<Map<String, dynamic>>())
            _withFileDigests(release),
        ];
      }
    } on FormatException {
      // נופל לחריגה המשותפת למטה.
    }
    throw const LibraryMirrorException(LibraryMessages.mirrorIndexInvalid);
  }

  /// נכס בלי `digest` מקבל את ה-sha256 של הקובץ שבאינדקס, כפי ש-GitHub מדווח.
  Map<String, dynamic> _withFileDigests(Map<String, dynamic> release) {
    final assets = release['assets'];
    if (assets is! List) return release;
    return {
      ...release,
      'assets': [for (final asset in assets) _withFileDigest(asset)],
    };
  }

  Object? _withFileDigest(Object? asset) {
    if (asset is! Map<String, dynamic> || asset['digest'] is String) {
      return asset;
    }
    final url = switch (asset['browser_download_url']) {
      final String url => Uri.tryParse(url),
      _ => null,
    };
    final sha256 = url == null ? null : mirror.file(url)?.sha256;
    return sha256 == null ? asset : {...asset, 'digest': 'sha256:$sha256'};
  }

  // ----- קבצים -----

  Future<http.StreamedResponse> _file(
    http.BaseRequest request,
    LibraryMirrorFile file, {
    required bool head,
  }) async {
    final source = await mirror.readableFile(file.path);
    final stat = await source.stat();
    // קובץ קטוע נחשב חסר: ההורדה הייתה ממשיכה ממנו ונכשלת רק באימות שבסוף.
    if (stat.type != FileSystemEntityType.file || stat.size != file.size) {
      throw LibraryMirrorException(
        LibraryMessages.mirrorFileUnavailable(p.basename(file.path)),
      );
    }
    final length = stat.size;
    final etag = file.sha256 != null
        ? '"${file.sha256}"'
        : '"$length-${stat.modified.microsecondsSinceEpoch}"';
    final headers = {
      'accept-ranges': 'bytes',
      'content-type': 'application/octet-stream',
      'etag': etag,
    };

    final ifRange = request.headers['if-range'];
    final rangeHeader = ifRange == null || ifRange == etag
        ? request.headers['range']
        : null;
    switch (_ByteRange.parse(rangeHeader, length)) {
      case _WholeFile():
        return _body(request, source, 0, length, 200, headers, head: head);
      case _Unsatisfiable():
        return http.StreamedResponse(
          const Stream.empty(),
          416,
          contentLength: 0,
          request: request,
          headers: {...headers, 'content-range': 'bytes */$length'},
        );
      case _Partial(:final start, :final end):
        return _body(
          request,
          source,
          start,
          end + 1,
          206,
          {...headers, 'content-range': 'bytes $start-$end/$length'},
          head: head,
        );
    }
  }

  static http.StreamedResponse _body(
    http.BaseRequest request,
    File source,
    int start,
    int endExclusive,
    int status,
    Map<String, String> headers, {
    required bool head,
  }) => http.StreamedResponse(
    head ? const Stream.empty() : source.openRead(start, endExclusive),
    status,
    contentLength: endExclusive - start,
    request: request,
    headers: headers,
  );

  // ----- עזר -----

  static http.StreamedResponse _json(
    http.BaseRequest request,
    Object body, {
    required bool head,
  }) {
    final bytes = utf8.encode(jsonEncode(body));
    return http.StreamedResponse(
      head ? const Stream.empty() : Stream.value(bytes),
      200,
      contentLength: bytes.length,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  static http.StreamedResponse _status(http.BaseRequest request, int status) {
    final bytes = utf8.encode(jsonEncode({'message': 'Not available offline'}));
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

/// כותרת `Range` עם טווח יחיד. כותרת חסרה או שאינה תקינה מחזירה את הקובץ
/// כולו, כמו שרת HTTP; טווח שמתחיל אחרי סוף הקובץ מחזיר 416.
sealed class _ByteRange {
  const _ByteRange();

  static final _pattern = RegExp(r'^bytes=(\d*)-(\d*)$');

  static _ByteRange parse(String? header, int length) {
    final match = header == null ? null : _pattern.firstMatch(header.trim());
    if (match == null) return const _WholeFile();
    final first = int.tryParse(match.group(1)!);
    final last = int.tryParse(match.group(2)!);
    if (first == null) {
      // bytes=-N: N הבתים האחרונים.
      if (last == null) return const _WholeFile();
      if (last == 0 || length == 0) return const _Unsatisfiable();
      return _Partial(math.max(0, length - last), length - 1);
    }
    if (last != null && last < first) return const _WholeFile();
    if (first >= length) return const _Unsatisfiable();
    return _Partial(first, math.min(last ?? length - 1, length - 1));
  }
}

class _WholeFile extends _ByteRange {
  const _WholeFile();
}

class _Unsatisfiable extends _ByteRange {
  const _Unsatisfiable();
}

class _Partial extends _ByteRange {
  const _Partial(this.start, this.end);

  final int start;

  /// כולל, כמו בכותרת `Content-Range`.
  final int end;
}
