// seforim-engine branch: the book stamps' fingerprints the indexing run keeps
// (title / topics / facets and the raw text), the FNV-1a of
// Otzaria's former search engine 7.2.0 (`compute_book_metadata_fingerprint`,
// `compute_content_fingerprint_bytes`) in Dart, so stamps saved before
// still compare equal.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/seforim/app_sql_connection.dart'
    show openAppSeforimConnection;
import 'package:otzaria_search/seforim_db.dart' show SeforimSqlDb;

const int _fnvOffset =
    -0x340d631b7bdddcdb; // 0xcbf29ce484222325 as a signed 64-bit int
const int _fnvPrime = 0x00000100000001b3;

class _Fnv {
  int _h = _fnvOffset;

  void feed(List<int> bytes) {
    for (final b in bytes) {
      _h ^= b & 0xff;
      _h *= _fnvPrime; // wraps at 64 bits, as Rust's wrapping_mul
    }
  }

  void feedField(List<int> bytes) {
    final len = ByteData(8)..setUint64(0, bytes.length, Endian.little);
    feed(len.buffer.asUint8List());
    feed(bytes);
  }

  /// 0 is kept for "no fingerprint".
  BigInt finish() => _h == 0 ? BigInt.one : BigInt.from(_h).toUnsigned(64);
}

int _compareBytes(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

/// The book's metadata fingerprint: title, topics and its extra facets (sorted
/// by their UTF-8 bytes and deduplicated, as Rust sorts `String`s).
BigInt computeBookMetadataFingerprint({
  required String title,
  required String topics,
  List<String>? extraFacets,
}) {
  final facets = [
    for (final f in {...?extraFacets}) utf8.encode(f),
  ]..sort(_compareBytes);
  final fnv = _Fnv()
    ..feedField(utf8.encode(title))
    ..feedField(utf8.encode(topics));
  for (final f in facets) {
    fnv.feedField(f);
  }
  return fnv.finish();
}

/// The raw text's fingerprint (invalid UTF-8 replaced, as Rust's lossy decode).
Future<BigInt> computeContentFingerprintBytes({required List<int> text}) async {
  final fnv = _Fnv()
    ..feed(utf8.encode(utf8.decode(text, allowMalformed: true)));
  return fnv.finish();
}

/// A library book's text hash (`textHash`): its rows and footnotes as
/// Otzaria's former search engine 7.2.0 hashed them (`libraryBookContentFingerprint`),
/// read off the UI isolate from the book's database (seforim.db, the user
/// books database or an attached library) and hashed by the seforim engine
/// (`libraryBookTextFingerprint`). Null when the book is gone, its title is
/// not [dbTitle], or it has no text.
Future<BigInt?> libraryBookContentFingerprint({
  required LibraryBookSource source,
  required int bookId,
  String? dbTitle,
  String? attachedSlug,
}) async {
  final String? path = switch (source) {
    LibraryBookSource.library_ => DatabaseConstants.getDatabasePath(),
    LibraryBookSource.userBooks =>
      await UserBooksDatabaseHolder.resolveDbPath(),
    LibraryBookSource.attached => [
      for (final l in AttachedLibraryRegistry.instance.libraries)
        if (l.slug == attachedSlug && l.isOk) l.path,
    ].firstOrNull,
  };
  if (path == null) return null;
  final value = await Isolate.run(() {
    final db = SeforimSqlDb(path, openAppSeforimConnection);
    try {
      return db.bookContentFingerprint(bookId, dbTitle: dbTitle);
    } finally {
      db.close();
    }
  });
  return value == null ? null : BigInt.from(value).toUnsigned(64);
}
