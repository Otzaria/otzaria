import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'library_metadata.dart';
import 'release_data.dart';

const kLibraryMetadataNetworkTimeout = Duration(seconds: 60);
const kLibraryMetadataRequestTimeout = Duration(seconds: 15);
const kMaxLibraryMetadataRefs = 512;
const kMaxLibraryMetadataReleaseLookups = 64;

class LibraryMetadataBundle {
  const LibraryMetadataBundle({
    required this.document,
    required this.signature,
    required this.key,
    this.releaseTag,
  });

  final String? releaseTag;
  final Uint8List document;
  final Uint8List signature;
  final Uint8List key;
}

class LibraryMetadataHttpResponse {
  const LibraryMetadataHttpResponse(
    this.statusCode,
    this.body, {
    this.headers = const {},
  });

  final int statusCode;
  final Uint8List body;
  final Map<String, String> headers;
}

typedef LibraryMetadataRequest = Future<LibraryMetadataHttpResponse> Function(
  Uri url, {
  required int maxBytes,
});

class LibraryMetadataDiscoveryException implements Exception {
  const LibraryMetadataDiscoveryException(this.detail);
  final String detail;

  @override
  String toString() => 'LibraryMetadataDiscoveryException: $detail';
}

class _Network {
  final client = HttpClient()
    ..connectionTimeout = kLibraryMetadataRequestTimeout;

  Future<LibraryMetadataHttpResponse> request(
    Uri url, {
    required int maxBytes,
  }) async {
    final request = await client.getUrl(url);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Otzaria-library-metadata',
    );
    request.headers.set(
      HttpHeaders.acceptHeader,
      url.host == 'api.github.com'
          ? 'application/vnd.github+json'
          : 'application/octet-stream',
    );
    final response = await request.close();
    if (response.contentLength > maxBytes) {
      throw const LibraryMetadataDiscoveryException(
        'response exceeds the size limit',
      );
    }
    final body = BytesBuilder(copy: false);
    await for (final bytes in response) {
      if (body.length + bytes.length > maxBytes) {
        throw const LibraryMetadataDiscoveryException(
          'response exceeds the size limit',
        );
      }
      body.add(bytes);
    }
    return LibraryMetadataHttpResponse(
      response.statusCode,
      body.takeBytes(),
      headers: {'link': response.headers.value('link') ?? ''},
    );
  }
}

Future<T> _withRequest<T>(
  LibraryMetadataRequest? request,
  Future<T> Function(LibraryMetadataRequest request) action,
  Duration timeout,
) async {
  final network = request == null ? _Network() : null;
  final send = request ?? network!.request;
  Future<LibraryMetadataHttpResponse> bounded(
    Uri url, {
    required int maxBytes,
  }) async {
    final response = await send(
      url,
      maxBytes: maxBytes,
    ).timeout(kLibraryMetadataRequestTimeout);
    if (response.body.length > maxBytes) {
      throw const LibraryMetadataDiscoveryException(
        'response exceeds the size limit',
      );
    }
    return response;
  }

  try {
    return await action(bounded).timeout(timeout);
  } finally {
    network?.client.close(force: true);
  }
}

void _completeResponse(LibraryMetadataHttpResponse response) {
  if (response.headers.entries.any(
    (entry) => entry.key.toLowerCase() == 'link' && entry.value.isNotEmpty,
  )) {
    throw const LibraryMetadataDiscoveryException(
      'paginated discovery is not complete',
    );
  }
}

Uri _api(String repository, String path) {
  if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repository)) {
    throw ArgumentError.value(repository, 'repository');
  }
  return Uri.https('api.github.com', '/repos/$repository/$path');
}

Object? _json(Uint8List bytes) {
  try {
    return jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const LibraryMetadataDiscoveryException('invalid discovery JSON');
  }
}

Future<String?> _resolveTag({
  required String appTag,
  required String libraryTag,
  required String repository,
  required LibraryMetadataRequest request,
}) async {
  final prefix = libraryMetadataScopePrefix(appTag, libraryTag);
  final refs = await request(
    _api(repository, 'git/matching-refs/tags/$prefix'),
    maxBytes: kMaxLibraryMetadataBytes,
  );
  _completeResponse(refs);
  if (refs.statusCode != HttpStatus.ok) {
    throw LibraryMetadataDiscoveryException(
      'reference lookup returned ${refs.statusCode}',
    );
  }
  final decoded = _json(refs.body);
  if (decoded is! List || decoded.length >= kMaxLibraryMetadataRefs) {
    throw const LibraryMetadataDiscoveryException(
      'reference listing is invalid or incomplete',
    );
  }
  final candidates = <int, String>{};
  for (final item in decoded) {
    if (item is! Map || item['ref'] is! String) {
      throw const LibraryMetadataDiscoveryException('invalid reference');
    }
    final ref = item['ref'] as String;
    if (!ref.startsWith('refs/tags/$prefix')) {
      throw const LibraryMetadataDiscoveryException(
        'reference belongs to another scope',
      );
    }
    final tag = ref.substring('refs/tags/'.length);
    final sequence = libraryMetadataSequenceForTag(tag, appTag, libraryTag);
    if (sequence == null || candidates.containsKey(sequence)) {
      throw const LibraryMetadataDiscoveryException(
        'invalid or duplicate issuance tag',
      );
    }
    candidates[sequence] = tag;
  }
  final sequences = candidates.keys.toList()..sort((a, b) => b.compareTo(a));
  var lookups = 0;
  for (final sequence in sequences) {
    if (++lookups > kMaxLibraryMetadataReleaseLookups) {
      throw const LibraryMetadataDiscoveryException(
        'release lookup limit exceeded',
      );
    }
    final tag = candidates[sequence]!;
    final release = await request(
      _api(repository, 'releases/tags/$tag'),
      maxBytes: kMaxLibraryMetadataBytes,
    );
    _completeResponse(release);
    if (release.statusCode == HttpStatus.notFound) continue;
    if (release.statusCode != HttpStatus.ok) {
      throw LibraryMetadataDiscoveryException(
        'release lookup returned ${release.statusCode}',
      );
    }
    final data = _json(release.body);
    if (data is! Map ||
        data['tag_name'] != tag ||
        data['draft'] is! bool ||
        data['prerelease'] is! bool) {
      throw const LibraryMetadataDiscoveryException('invalid release metadata');
    }
    if (data['draft'] == true || data['prerelease'] == true) continue;
    return tag;
  }
  return null;
}

/// הגילוי אינו מקור אמון; התג נבדק בהמשך מול המסמך החתום והזוג המבוקש.
Future<String?> resolveLibraryMetadataTag({
  required String appTag,
  required String libraryTag,
  String repository = kLibraryMetadataRepository,
  LibraryMetadataRequest? request,
  Duration timeout = kLibraryMetadataNetworkTimeout,
}) => _withRequest(
  request,
  (send) => _resolveTag(
    appTag: appTag,
    libraryTag: libraryTag,
    repository: repository,
    request: send,
  ),
  timeout,
);

/// כל ההורדות שייכות להנפקה אחת, תחת מגבלת זמן כוללת וביטול הלקוח בסיום.
Future<LibraryMetadataBundle?> fetchLibraryMetadataBundle({
  required String appTag,
  required String libraryTag,
  String repository = kLibraryMetadataRepository,
  LibraryMetadataRequest? request,
  LibraryMetadataBundle? cachedBundle,
  Duration timeout = kLibraryMetadataNetworkTimeout,
}) => _withRequest(request, (send) async {
  final tag = await _resolveTag(
    appTag: appTag,
    libraryTag: libraryTag,
    repository: repository,
    request: send,
  );
  if (tag == null) return null;
  if (cachedBundle?.releaseTag == tag) return cachedBundle;
  Future<Uint8List> asset(String name, int maxBytes) async {
    final response = await send(
      Uri.https('github.com', '/$repository/releases/download/$tag/$name'),
      maxBytes: maxBytes,
    );
    if (response.statusCode != HttpStatus.ok) {
      throw LibraryMetadataDiscoveryException(
        'asset download returned ${response.statusCode}',
      );
    }
    return response.body;
  }

  final files = await Future.wait([
    asset(kLibraryMetadataAsset, kMaxLibraryMetadataBytes),
    asset(kLibraryMetadataSignatureAsset, kMaxSignatureBytes),
    asset(kLibraryMetadataKeyAsset, kMaxKeyBlockBytes),
  ]);
  return LibraryMetadataBundle(
    document: files[0],
    signature: files[1],
    key: files[2],
    releaseTag: tag,
  );
}, timeout);
