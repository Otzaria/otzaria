/// Pure-Dart (no Flutter, no network) verifier of the signed library metadata document
/// (`otzaria-library-metadata.json`), issued by the dedicated ledger repository.
///
/// The document carries what changes after a release was built (the library release tag and the
/// semantic components) and is bound to ONE permanent release: its application tag, its
/// `SHA256SUMS` and its `otzaria-release-manifest.json`. The rules (ordering, renewal, rollback,
/// clock, expiry, offline) are the Python verifier's `tool/release/library_metadata.py`; both are
/// tested against the same fixtures. Trust anchors are the existing release pins
/// (`trusted_release_keys.dart`); there is no separate key or role.
///
/// Keep this file free of Flutter imports: `tool/verify/otzaria_verify.dart` compiles it with the plain
/// Dart SDK.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'release_data.dart';

export 'library_metadata_floor.g.dart' show kMinimumLibraryMetadataSequence;

/// מאגר ההנפקות ושמות הנכסים בכל הנפקה קבועה.
const String kLibraryMetadataRepository = 'Otzaria/otzaria-library-metadata';
const String kLibraryMetadataAsset = 'otzaria-library-metadata.json';
const String kLibraryMetadataSignatureAsset =
    'otzaria-library-metadata.json.asc';
const String kLibraryMetadataKeyAsset = 'otzaria-release-signing-key.asc';
const String kLibraryMetadataPermanentManifestAsset =
    'otzaria-release-manifest.json';

const int kLibraryMetadataSchemaVersion = 1;
const int kMaxLibraryMetadataBytes = 1024 * 1024;
const int kMaxLibraryMetadataComponents = 10000;
const int kMaxLibraryMetadataSequence = 9007199254740991;
const Duration kMaxLibraryMetadataLifetime = Duration(days: 30);
const Duration kLibraryMetadataFutureSkew = Duration(hours: 24);

/// Why a document was refused. [code] is the stable string shared with the Python verifier.
enum LibraryMetadataRejection {
  malformed('malformed'),
  badSignature('bad-signature'),
  wrongAppRelease('wrong-app-release'),
  wrongLibraryRelease('wrong-library-release'),
  wrongSums('wrong-sums'),
  wrongManifest('wrong-manifest'),
  wrongLedgerTag('tag-mismatch'),
  contentDigest('content-digest'),
  lifetime('lifetime'),
  futureIssuedAt('future-issued-at'),
  belowFloor('below-floor'),
  rollback('rollback'),
  equivocation('equivocation');

  const LibraryMetadataRejection(this.code);
  final String code;
}

class LibraryMetadataException implements Exception {
  LibraryMetadataException(this.rejection, this.detail);
  final LibraryMetadataRejection rejection;
  final String detail;

  String get code => rejection.code;

  @override
  String toString() => 'LibraryMetadataException($code): $detail';
}

Never _reject(LibraryMetadataRejection rejection, String detail) =>
    throw LibraryMetadataException(rejection, detail);

// --- canonical JSON ---------------------------------------------------------------------------

String _quote(String value) {
  final out = StringBuffer('"');
  for (final unit in value.runes) {
    switch (unit) {
      case 0x08:
        out.write(r'\b');
      case 0x0c:
        out.write(r'\f');
      case 0x0a:
        out.write(r'\n');
      case 0x0d:
        out.write(r'\r');
      case 0x09:
        out.write(r'\t');
      case 0x22:
        out.write(r'\"');
      case 0x5c:
        out.write(r'\\');
      default:
        if (unit < 0x20) {
          out.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(unit);
        }
    }
  }
  return (out..write('"')).toString();
}

int _compareByCodePoint(String a, String b) {
  final x = a.runes.iterator, y = b.runes.iterator;
  while (true) {
    final hasX = x.moveNext(), hasY = y.moveNext();
    if (!hasX || !hasY) return hasX == hasY ? 0 : (hasX ? 1 : -1);
    if (x.current != y.current) return x.current < y.current ? -1 : 1;
  }
}

String _canonical(Object? value) {
  if (value == null) return 'null';
  if (value is bool) return value ? 'true' : 'false';
  if (value is int) return value.toString();
  if (value is double) {
    throw const FormatException('floating point numbers are not allowed');
  }
  if (value is String) return _quote(value);
  if (value is List) return '[${value.map(_canonical).join(',')}]';
  if (value is Map) {
    final keys = value.keys.map((k) {
      if (k is! String) {
        throw const FormatException('object keys must be strings');
      }
      return k;
    }).toList()..sort(_compareByCodePoint);
    return '{${keys.map((k) => '${_quote(k)}:${_canonical(value[k])}').join(',')}}';
  }
  throw FormatException('cannot encode ${value.runtimeType}');
}

/// Sorted keys (by code point), UTF-8, no whitespace, integers only: the same bytes as Python's `canonical`.
Uint8List canonicalJsonBytes(Object? value) =>
    Uint8List.fromList(utf8.encode(_canonical(value)));

String sha256Hex(List<int> data) => crypto.sha256.convert(data).toString();

/// `sha256` of the canonical `{libraryReleaseTag, components}`.
String libraryContentDigest(
  String libraryReleaseTag,
  List<Object?> components,
) => sha256Hex(
  canonicalJsonBytes({
    'libraryReleaseTag': libraryReleaseTag,
    'components': components,
  }),
);

// --- time -----------------------------------------------------------------------------------

final RegExp _timestamp = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$');
final RegExp _tag = RegExp(r'^[A-Za-z0-9._+-]{1,128}$');
final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// מפתח מצב לזוג גרסאות; התגים אינם יכולים להכיל מפריד נתיב.
String libraryMetadataScopeKey(String appTag, String libraryTag) {
  if (!_tag.hasMatch(appTag) || !_tag.hasMatch(libraryTag)) {
    throw ArgumentError('invalid application or library release tag');
  }
  return '$appTag/$libraryTag';
}

String libraryMetadataScopePrefix(String appTag, String libraryTag) {
  libraryMetadataScopeKey(appTag, libraryTag);
  return 'meta-${sha256Hex(utf8.encode(appTag))}-${sha256Hex(utf8.encode(libraryTag))}-';
}

String libraryMetadataIssuanceTag(
  String appTag,
  String libraryTag,
  int sequence,
) {
  if (sequence < 1 || sequence > kMaxLibraryMetadataSequence) {
    throw ArgumentError.value(
      sequence,
      'sequence',
      'not a positive safe integer',
    );
  }
  return '${libraryMetadataScopePrefix(appTag, libraryTag)}$sequence';
}

int? libraryMetadataSequenceForTag(
  String tag,
  String appTag,
  String libraryTag,
) {
  final prefix = libraryMetadataScopePrefix(appTag, libraryTag);
  if (!tag.startsWith(prefix)) return null;
  final value = tag.substring(prefix.length);
  if (!RegExp(r'^[1-9][0-9]*$').hasMatch(value)) return null;
  final sequence = int.tryParse(value);
  return sequence != null && sequence <= kMaxLibraryMetadataSequence
      ? sequence
      : null;
}

String formatLibraryMetadataTime(DateTime value) {
  final t = value.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}T${two(t.hour)}:${two(t.minute)}:${two(t.second)}Z';
}

DateTime _parseTime(String value) {
  final parsed = DateTime.tryParse(value);
  if (!_timestamp.hasMatch(value) ||
      parsed == null ||
      formatLibraryMetadataTime(parsed) != value) {
    _reject(LibraryMetadataRejection.malformed, 'invalid timestamp $value');
  }
  return parsed;
}

// --- document -------------------------------------------------------------------------------

const Set<String> _fields = {
  'schemaVersion',
  'project',
  'repository',
  'appReleaseTag',
  'appSha256sumsDigest',
  'permanentManifestDigest',
  'sequence',
  'issuedAt',
  'notAfter',
  'contentDigest',
  'libraryReleaseTag',
  'components',
};

class LibraryMetadataDocument {
  LibraryMetadataDocument._(this.fields, this.issuedAt, this.notAfter);

  final Map<String, Object?> fields;
  final DateTime issuedAt;
  final DateTime notAfter;

  String get project => fields['project']! as String;
  String get repository => fields['repository']! as String;
  String get appReleaseTag => fields['appReleaseTag']! as String;
  String get appSha256sumsDigest => fields['appSha256sumsDigest']! as String;
  String get permanentManifestDigest =>
      fields['permanentManifestDigest']! as String;
  int get sequence => fields['sequence']! as int;
  String get issuedAtText => fields['issuedAt']! as String;
  String get notAfterText => fields['notAfter']! as String;
  String get contentDigest => fields['contentDigest']! as String;
  String get libraryReleaseTag => fields['libraryReleaseTag']! as String;
  List<Map<String, Object?>> get components => [
    for (final c in fields['components']! as List)
      (c as Map).cast<String, Object?>(),
  ];

  /// Strict parse: the exact field set and types, and the bytes must be the canonical form
  /// (which also refuses duplicate keys, whitespace and floating point numbers).
  static LibraryMetadataDocument parse(Uint8List data) {
    if (data.length > kMaxLibraryMetadataBytes) {
      _reject(LibraryMetadataRejection.malformed, 'the document is too large');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(data));
    } on Object catch (e) {
      _reject(LibraryMetadataRejection.malformed, 'unreadable document: $e');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.length != _fields.length ||
        !decoded.keys.every(_fields.contains)) {
      _reject(LibraryMetadataRejection.malformed, 'unexpected set of fields');
    }
    final Map<String, dynamic> map = decoded;
    void check(String name, bool Function(Object?) ok) {
      if (!ok(map[name])) {
        _reject(LibraryMetadataRejection.malformed, 'invalid $name');
      }
    }

    bool tag(Object? v) => v is String && _tag.hasMatch(v);
    bool digest(Object? v) => v is String && _hex64.hasMatch(v);
    check('schemaVersion', (v) => v == kLibraryMetadataSchemaVersion);
    check('project', (v) => v is String);
    check('repository', (v) => v is String);
    check('appReleaseTag', tag);
    check('libraryReleaseTag', tag);
    check('appSha256sumsDigest', digest);
    check('permanentManifestDigest', digest);
    check('contentDigest', digest);
    check(
      'sequence',
      (v) => v is int && v >= 1 && v <= kMaxLibraryMetadataSequence,
    );
    check('issuedAt', (v) => v is String && _timestamp.hasMatch(v));
    check('notAfter', (v) => v is String && _timestamp.hasMatch(v));
    check(
      'components',
      (v) =>
          v is List &&
          v.length <= kMaxLibraryMetadataComponents &&
          v.every((c) => c is Map),
    );
    final issued = _parseTime(map['issuedAt'] as String);
    final notAfter = _parseTime(map['notAfter'] as String);
    final Uint8List again;
    try {
      again = canonicalJsonBytes(map);
    } on FormatException catch (e) {
      _reject(LibraryMetadataRejection.malformed, e.message);
    }
    if (!_sameBytes(again, data)) {
      _reject(
        LibraryMetadataRejection.malformed,
        'the document is not in canonical form',
      );
    }
    return LibraryMetadataDocument._(
      Map<String, Object?>.unmodifiable(map),
      issued,
      notAfter,
    );
  }
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// --- client state ---------------------------------------------------------------------------

/// מצב מקומי לכל זוג תוכנה וספרייה; אינו חלק מההורדה.
class LibraryMetadataState {
  const LibraryMetadataState({
    required this.sequence,
    required this.documentDigest,
    required this.contentDigest,
    required this.notAfter,
    required this.highWaterIssuedAt,
  });

  final int sequence;
  final String documentDigest;
  final String contentDigest;
  final String notAfter;

  /// The latest `issuedAt` of any accepted document: the floor under the untrusted clock.
  final String highWaterIssuedAt;

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'documentDigest': documentDigest,
    'contentDigest': contentDigest,
    'notAfter': notAfter,
    'highWaterIssuedAt': highWaterIssuedAt,
  };

  static LibraryMetadataState? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final sequence = json['sequence'];
    final texts = [
      for (final k in [
        'documentDigest',
        'contentDigest',
        'notAfter',
        'highWaterIssuedAt',
      ])
        json[k],
    ];
    if (sequence is! int ||
        sequence < 1 ||
        sequence > kMaxLibraryMetadataSequence ||
        texts.any((t) => t is! String) ||
        !_hex64.hasMatch(texts[0] as String) ||
        !_hex64.hasMatch(texts[1] as String) ||
        !_timestamp.hasMatch(texts[2] as String) ||
        !_timestamp.hasMatch(texts[3] as String)) {
      return null;
    }
    try {
      _parseTime(texts[2] as String);
      _parseTime(texts[3] as String);
    } on LibraryMetadataException {
      return null;
    }
    return LibraryMetadataState(
      sequence: sequence,
      documentDigest: texts[0] as String,
      contentDigest: texts[1] as String,
      notAfter: texts[2] as String,
      highWaterIssuedAt: texts[3] as String,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LibraryMetadataState &&
      other.sequence == sequence &&
      other.documentDigest == documentDigest &&
      other.contentDigest == contentDigest &&
      other.notAfter == notAfter &&
      other.highWaterIssuedAt == highWaterIssuedAt;

  @override
  int get hashCode => Object.hash(
    sequence,
    documentDigest,
    contentDigest,
    notAfter,
    highWaterIssuedAt,
  );
}

enum LibraryMetadataKind { first, unchanged, renewal, update }

enum LibraryMetadataFreshness {
  /// Verified online and inside its validity window.
  fresh('fresh'),

  /// Offline: authentic, but nothing proves it is the latest.
  unverifiedOffline('unverified-offline'),

  /// Offline and past `notAfter`: shown with a warning, never refreshed or used automatically.
  staleOffline('stale-offline');

  const LibraryMetadataFreshness(this.code);
  final String code;
}

const String kLibraryMetadataStaleWarning =
    'the library metadata has expired and may not be current; the offline copy is shown, nothing is refreshed';

class LibraryMetadataVerdict {
  const LibraryMetadataVerdict.accepted({
    required LibraryMetadataKind this.kind,
    required LibraryMetadataFreshness this.freshness,
    required this.state,
    required this.document,
    this.warning,
  }) : accepted = true,
       expired = false;

  /// Online and past `notAfter`: the document must not drive anything; use the permanent manifest.
  const LibraryMetadataVerdict.expired()
    : accepted = false,
      expired = true,
      kind = null,
      freshness = null,
      state = null,
      document = null,
      warning = null;

  final bool accepted;
  final bool expired;
  final LibraryMetadataKind? kind;
  final LibraryMetadataFreshness? freshness;
  final String? warning;

  /// The state to persist, or null when nothing changes on disk.
  final LibraryMetadataState? state;
  final LibraryMetadataDocument? document;

  /// Only a document that is fresh and verified online may start an automatic update of online data.
  bool get allowAutomaticUpdate => freshness == LibraryMetadataFreshness.fresh;
}

/// The rules for an authenticated and bound document (3.4). Throws [LibraryMetadataException].
LibraryMetadataVerdict evaluateLibraryMetadata(
  LibraryMetadataDocument document,
  String documentDigest,
  LibraryMetadataState? state, {
  required DateTime now,
  bool offline = false,
  int minimumSequence = 0,
}) {
  final lifetime = document.notAfter.difference(document.issuedAt);
  if (lifetime <= Duration.zero || lifetime > kMaxLibraryMetadataLifetime) {
    _reject(
      LibraryMetadataRejection.lifetime,
      'notAfter - issuedAt must be positive and at most 30 days',
    );
  }
  final highWater = state == null ? null : _parseTime(state.highWaterIssuedAt);
  final effectiveNow = highWater != null && highWater.isAfter(now)
      ? highWater
      : now;
  if (document.issuedAt.isAfter(effectiveNow.add(kLibraryMetadataFutureSkew))) {
    _reject(
      LibraryMetadataRejection.futureIssuedAt,
      'issuedAt is more than 24 hours ahead',
    );
  }
  final sequence = document.sequence;
  if (sequence < minimumSequence) {
    _reject(
      LibraryMetadataRejection.belowFloor,
      'sequence $sequence is below the built-in minimum $minimumSequence',
    );
  }
  var kind = LibraryMetadataKind.first;
  if (state != null) {
    if (sequence < state.sequence) {
      _reject(
        LibraryMetadataRejection.rollback,
        'sequence $sequence is lower than the accepted ${state.sequence}',
      );
    }
    if (sequence == state.sequence) {
      if (documentDigest != state.documentDigest) {
        _reject(
          LibraryMetadataRejection.equivocation,
          'two different documents carry sequence $sequence',
        );
      }
      kind = LibraryMetadataKind.unchanged;
    } else {
      kind = document.contentDigest == state.contentDigest
          ? LibraryMetadataKind.renewal
          : LibraryMetadataKind.update;
    }
  }
  final expired = effectiveNow.isAfter(document.notAfter);
  if (expired && !offline) return const LibraryMetadataVerdict.expired();
  final newState = kind == LibraryMetadataKind.unchanged
      ? state!
      : LibraryMetadataState(
          sequence: sequence,
          documentDigest: documentDigest,
          contentDigest: document.contentDigest,
          notAfter: document.notAfterText,
          highWaterIssuedAt: formatLibraryMetadataTime(
            highWater != null && highWater.isAfter(document.issuedAt)
                ? highWater
                : document.issuedAt,
          ),
        );
  return LibraryMetadataVerdict.accepted(
    kind: kind,
    freshness: !offline
        ? LibraryMetadataFreshness.fresh
        : expired
        ? LibraryMetadataFreshness.staleOffline
        : LibraryMetadataFreshness.unverifiedOffline,
    warning: offline && expired ? kLibraryMetadataStaleWarning : null,
    state: newState,
    document: document,
  );
}

// --- signature chain (3.5) -------------------------------------------------------------------

/// Checks the signature of `SHA256SUMS` (permanent release) and of the document against the PINNED
/// release key, binds the document to this release and applies the rules. Never touches the network
/// or the disk. [revokedSubkeys] and [minimumKeyUpdate] come from `trusted_release_keys.dart`.
LibraryMetadataVerdict verifyLibraryMetadata({
  required Uint8List document,
  required Uint8List documentSignature,
  required Uint8List documentKey,
  required Uint8List sums,
  required Uint8List sumsSignature,
  required Uint8List sumsKey,
  required Uint8List manifest,
  required String appTag,
  required String libraryTag,
  required Iterable<String> pinnedFingerprints,
  required DateTime now,
  LibraryMetadataState? state,
  bool offline = false,
  int minimumSequence = 0,
  Iterable<String> revokedSubkeys = const [],
  DateTime? minimumKeyUpdate,
  String? ledgerTag,
}) {
  final pins = normalizePins(pinnedFingerprints);
  final Map<String, String> listed;
  try {
    listed = verifySignedSums(
      sums: sums,
      sumsSignature: sumsSignature,
      keyBlock: sumsKey,
      pinnedFingerprints: pins,
      now: now,
      revokedSubkeys: revokedSubkeys,
      minimumKeyUpdate: minimumKeyUpdate,
    ).sums;
    checkDetachedSignature(
      keyring: pinnedKeyringFromBlock(documentKey, pins),
      pinned: pins,
      data: document,
      armoredSignature: documentSignature,
      now: now,
      what: kLibraryMetadataAsset,
      revokedSubkeys: normalizePins(revokedSubkeys),
      minimumKeyUpdate: minimumKeyUpdate,
    );
  } on ReleaseVerificationException catch (e) {
    _reject(LibraryMetadataRejection.badSignature, e.detail);
  }
  final parsed = LibraryMetadataDocument.parse(document);
  if (ledgerTag != null &&
      ledgerTag !=
          libraryMetadataIssuanceTag(appTag, libraryTag, parsed.sequence)) {
    _reject(
      LibraryMetadataRejection.wrongLedgerTag,
      'the ledger tag does not match the requested scope and signed sequence',
    );
  }
  if (parsed.project != kReleaseProject ||
      parsed.repository != kReleaseRepository ||
      parsed.appReleaseTag != appTag) {
    _reject(
      LibraryMetadataRejection.wrongAppRelease,
      'the document belongs to another project, repository or release',
    );
  }
  if (parsed.libraryReleaseTag != libraryTag) {
    _reject(
      LibraryMetadataRejection.wrongLibraryRelease,
      'the document belongs to another library release',
    );
  }
  if (parsed.appSha256sumsDigest != sha256Hex(sums)) {
    _reject(
      LibraryMetadataRejection.wrongSums,
      'the document is bound to other SHA256SUMS',
    );
  }
  final actual = sha256Hex(manifest);
  if (parsed.permanentManifestDigest != actual ||
      listed[kLibraryMetadataPermanentManifestAsset] != actual) {
    _reject(
      LibraryMetadataRejection.wrongManifest,
      'the permanent manifest is not the bound, signed one',
    );
  }
  if (parsed.contentDigest !=
      libraryContentDigest(parsed.libraryReleaseTag, parsed.components)) {
    _reject(
      LibraryMetadataRejection.contentDigest,
      'contentDigest does not match the content',
    );
  }
  return evaluateLibraryMetadata(
    parsed,
    sha256Hex(document),
    state,
    now: now,
    offline: offline,
    minimumSequence: minimumSequence,
  );
}
