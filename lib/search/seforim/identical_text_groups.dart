import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria_search/otzaria_search.dart' as se;
import 'package:otzaria_search/seforim_db.dart' as sdb;

import 'app_seforim_db.dart';

/// The hits of one search, the lines with the same text as one group. Groups
/// come in the order of their first hit.
class IdenticalTextGroups {
  IdenticalTextGroups._(this.counts, this.truncated);

  /// Every hit is read from the database once: beyond this many the rest is
  /// left out ([truncated]), as the old engine left groups out.
  static const maxLines = 200000;

  static const _isolates = 3, _linesPerIsolate = 10000, _linesHere = 500;

  /// The hits themselves, however many were grouped.
  final se.HitCounts counts;
  final bool truncated;

  final _firsts = <int>[];
  final _sizes = <int>[];
  final _others = <int, List<int>>{};
  final _groupOf = <int, int>{};

  int get length => _firsts.length;

  /// The first line of each group from [offset] on, [limit] at most (0: all).
  List<int> firstLines(int offset, int limit) => _firsts.sublist(
    min(offset, length),
    limit > 0 ? min(offset + limit, length) : length,
  );

  /// The group whose first line is [lineId]: how many lines it has, and the
  /// first of the others.
  ({int size, List<int> others}) group(int lineId) {
    final at = _groupOf[lineId]!;
    return (size: _sizes[at], others: _others[at] ?? const []);
  }

  // "load more" asks for the same groups again
  static final _recent = Expando<Map<String, IdenticalTextGroups>>();
  static const _kept = 4;

  static Future<IdenticalTextGroups> of(
    sdb.SeforimLibrary library,
    se.SearchOptions options, {
    required String snapshot,
    se.SearchCancelToken? cancel,
  }) async {
    final recent = _recent[library] ??= {};
    // a personal book's update keeps the library open
    final personal = Object.hashAll([
      for (final d in await library.documents()) ...[d.bookId, d.stamp],
    ]);
    final key = '$snapshot $personal ${jsonEncode(options.toJson())}';
    final known = recent.remove(key) ?? await _read(library, options, cancel);
    recent[key] = known;
    if (recent.length > _kept) recent.remove(recent.keys.first);
    return known;
  }

  static Future<IdenticalTextGroups> _read(
    sdb.SeforimLibrary library,
    se.SearchOptions options,
    se.SearchCancelToken? cancel,
  ) async {
    final session = await library.worker.searchStreaming(
      options,
      cancel: cancel,
    );
    final lines = <int>[];
    final se.HitCounts counts;
    final bool capped;
    try {
      while (!session.isComplete) {
        await session.pull(session.hitCount + 65536);
      }
      final read = min(session.hitCount, maxLines);
      while (lines.length < read) {
        final hits = await session.hits(
          lines.length,
          min(65536, read - lines.length),
        );
        if (hits.isEmpty) break;
        lines.addAll([for (final h in hits) h.lineId]);
      }
      counts = await session.counts();
      capped = (await session.info()).truncated;
    } finally {
      await session.close();
    }
    final texts = await _fingerprints(library, lines, cancel);
    final groups = IdenticalTextGroups._(
      counts,
      capped || counts.total > lines.length,
    );
    final byText = <int, int>{};
    for (final line in lines) {
      final text = texts[line] ?? 0;
      final known = text == 0 ? null : byText[text];
      if (known == null) {
        if (text != 0) byText[text] = groups.length;
        groups._groupOf[line] = groups.length;
        groups._firsts.add(line);
        groups._sizes.add(1);
        continue;
      }
      groups._sizes[known]++;
      final others = groups._others[known] ??= [];
      if (others.length < sdb.mergedSiblingsCap) others.add(line);
    }
    return groups;
  }

  static Future<Map<int, int>> _fingerprints(
    sdb.SeforimLibrary library,
    List<int> lines,
    se.SearchCancelToken? cancel,
  ) async {
    final out = <int, int>{};
    final user = [
      for (final id in lines)
        if (sdb.isUserId(id)) id,
    ];
    final texts = await library.userLineTexts(user);
    for (final (i, text) in texts.indexed) {
      if (text == null) continue;
      out[user[i]] = textFingerprint(utf8.encode(se.firstLinePart(text)));
    }
    final source = (library.source as AppSeforimDb).sql;
    final own = [
      for (final id in lines)
        if (!sdb.isUserId(id) && !sdb.isVirtualId(id)) id,
    ];
    if (own.length <= _linesHere) {
      return out..addAll(_fingerprintsOf(source, own));
    }
    // neighbouring lines share database pages
    own.sort();
    var next = 0;
    Future<void> read() async {
      while (next < own.length) {
        if (cancel?.isCancelled ?? false) {
          throw se.SearchCancelledException('search cancelled');
        }
        final from = next;
        next = min(from + _linesPerIsolate, own.length);
        final part = Int64List.fromList(own.sublist(from, next));
        final prints = await _onIsolate(source.path, part);
        for (final (i, print) in prints.indexed) {
          out[part[i]] = print;
        }
      }
    }

    await Future.wait([for (var i = 0; i < _isolates; i++) read()]);
    return out;
  }

  static Future<Int64List> _onIsolate(String path, Int64List lines) =>
      DbReadWorker.runMetadataOnFreshIsolate(() {
        final db = sdb.SeforimSqlDb(path, openAppSeforimConnection);
        try {
          final out = Int64List(lines.length);
          for (var i = 0; i < lines.length; i += _linesHere) {
            final part = lines.sublist(i, min(i + _linesHere, lines.length));
            final prints = _fingerprintsOf(db, part);
            for (final (at, line) in part.indexed) {
              out[i + at] = prints[line] ?? 0;
            }
          }
          return out;
        } finally {
          db.close();
        }
      });

  static Map<int, int> _fingerprintsOf(sdb.SeforimSqlDb db, List<int> lines) {
    final malformed = <int>{};
    final bytes = db.lineBytes(lines, malformed);
    return {
      for (final e in bytes.entries) e.key: textFingerprint(e.value),
      for (final e in db.lineTexts(malformed).entries)
        e.key: textFingerprint(utf8.encode(e.value)),
    };
  }
}

/// A hash of the letters and digits of [html] (UTF-8) alone: editions that
/// differ in punctuation, spaces, nikud or tags have the same one. 0 for a
/// line of fewer than 12 Hebrew letters, which is never merged.
@visibleForTesting
int textFingerprint(Uint8List html) {
  var hash = 0xcbf29ce484222325, letters = 0;
  void feed(int byte) => hash = (hash ^ byte) * 0x100000001b3;
  final length = html.length;
  for (var i = 0; i < length;) {
    final byte = html[i];
    if (byte < 0x80) {
      if (byte == 0x3C) {
        final close = html.indexOf(0x3E, i);
        i = close < 0 ? i + 1 : close + 1;
        continue;
      }
      if (byte == 0x26) {
        var end = i + 1;
        while (end < length && end < i + 10 && html[end] != 0x3B) {
          end++;
        }
        i = end < length && html[end] == 0x3B ? end + 1 : i + 1;
        continue;
      }
      final lower = byte >= 0x41 && byte <= 0x5A ? byte + 32 : byte;
      if (lower >= 0x61 && lower <= 0x7A || lower >= 0x30 && lower <= 0x39) {
        feed(lower);
      }
      i++;
      continue;
    }
    final size = byte < 0xE0 ? 2 : (byte < 0xF0 ? 3 : 4);
    final second = i + 1 < length ? html[i + 1] : 0;
    final counted = switch (byte) {
      0xD7 => second >= 0x90 && second <= 0xB2,
      // Latin-1 signs, combining marks, Hebrew marks, punctuation, BOM
      0xC2 || 0xCC || 0xD6 || 0xE2 => false,
      0xCD => second >= 0xB0,
      0xEF => second != 0xBB,
      _ => true,
    };
    if (counted) {
      if (byte == 0xD7 && second <= 0xAA) letters++;
      for (var at = i; at < i + size && at < length; at++) {
        feed(html[at]);
      }
    }
    i += size;
  }
  if (letters < 12) return 0;
  return hash == 0 ? 1 : hash;
}
