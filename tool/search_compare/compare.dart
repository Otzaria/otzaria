// Compares two recordings of test/manual/search_compare_test.dart:
//
//   dart tool/search_compare/compare.dart <old.json> <new.json>
//     [--allow <allowed.json>]  {"<case id>": "<why the difference is accepted>"}
//     [--results-only]          ignore time and memory
//
// Exit code 1 when a case differs without a reason, or is too slow.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// שורות שסדרן חייב להיות זהה; מעבר להן הבדל רק מדווח.
const _firstRows = 50;
const _alwaysFastMs = 100;
const _noticeableMs = 300;
const _slowFactor = 1.5;
const _memoryFactor = 1.5;

void main(List<String> arguments) {
  final files = <String>[];
  var allowed = <String, dynamic>{};
  var resultsOnly = false;
  for (var i = 0; i < arguments.length; i++) {
    switch (arguments[i]) {
      case '--allow':
        allowed = _read(arguments[++i]);
      case '--results-only':
        resultsOnly = true;
      case final file:
        files.add(file);
    }
  }
  if (files.length != 2) {
    stderr.writeln('usage: compare.dart <old.json> <new.json> [options]');
    exit(64);
  }
  final [old, fresh] = files.map(_read).toList();
  final relevance = _relevanceCases();
  final oldCases = old['cases'] as Map<String, dynamic>;
  final newCases = fresh['cases'] as Map<String, dynamic>;

  final failed = <String>[];
  final accepted = <String>[];
  final cards = <String>[];
  final slow = <String>[];
  final slowFirst = <String>[];
  final warm = <(num, num)>[];
  final cold = <(num, num)>[];
  var equal = 0;
  for (final MapEntry(key: id, value: before) in oldCases.entries) {
    final after = newCases[id];
    if (after == null) {
      failed.add('$id: not recorded');
      continue;
    }
    if (before['sameAs'] != null) continue;
    final a = before['data'] as Map<String, dynamic>;
    final b = _resolve(newCases, id)['data'] as Map<String, dynamic>;
    final differences = _compare(a, b, byRelevance: relevance.contains(id));
    if (before['unstable'] == true || after['unstable'] == true) {
      differences.add('results change between identical runs');
    }
    if (differences.isEmpty) {
      equal++;
      final soft = _compareCards(a, b);
      if (soft != null) cards.add('$id: $soft');
    } else {
      final reason = allowed[id] ?? _completed(a, b);
      final line = '$id: ${differences.join('; ')}';
      reason == null ? failed.add(line) : accepted.add('$line  [$reason]');
    }

    final now = _resolve(newCases, id)['timing'] as Map<String, dynamic>;
    if ((before['timing']['coldMs'], now['coldMs']) case (num a, num b)) {
      cold.add((a, b));
      if (b > max(_noticeableMs, _slowFactor * a)) {
        slowFirst.add(
          '$id: ${a.toStringAsFixed(0)} -> ${b.toStringAsFixed(0)} ms',
        );
      }
    }
    final wasMs = before['timing']['warmMs'] as num?;
    final isMs = now['warmMs'] as num?;
    if (wasMs == null || isMs == null) continue;
    warm.add((wasMs, isMs));
    if (isMs > max(_alwaysFastMs, _slowFactor * wasMs)) {
      slow.add(
        '$id: ${wasMs.toStringAsFixed(1)} -> ${isMs.toStringAsFixed(1)} ms',
      );
    }
  }

  _section('DIFFERENT', failed);
  _section('accepted differences', accepted);
  _section('same rows, another card (title, reference, highlight)', cards);
  if (!resultsOnly) {
    _section('TOO SLOW', slow);
    _section('slower the first time a query is typed', slowFirst);
    _times('first time a query is typed', cold);
    _times('the same query again (what the limit checks)', warm);
    final wasMb = old['environment']['peakRssMb'] as int;
    final isMb = fresh['environment']['peakRssMb'] as int;
    stdout.writeln(
      'peak memory: $wasMb -> $isMb MB'
      '${isMb > wasMb * _memoryFactor ? '  INVESTIGATE' : ''}',
    );
  }
  final unused = allowed.keys.where(
    (id) => !accepted.any((line) => line.startsWith('$id: ')),
  );
  if (unused.isNotEmpty) {
    stdout.writeln('allowed but equal: ${unused.join(', ')}');
  }
  stdout.writeln(
    '$equal equal, ${accepted.length} accepted, ${failed.length} different'
    '${resultsOnly ? '' : ', ${slow.length} too slow'}',
  );
  if (failed.isNotEmpty || (!resultsOnly && slow.isNotEmpty)) exitCode = 1;
}

Map<String, dynamic> _read(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Set<String> _relevanceCases() {
  final queries = _read(
    Platform.script.resolve('queries.json').toFilePath(),
  );
  return {
    for (final c in queries['cases'] as List)
      if (c['order'] == 'relevance') c['id'] as String,
  };
}

Map<String, dynamic> _resolve(Map<String, dynamic> cases, String id) {
  final value = cases[id] as Map<String, dynamic>;
  final twin = value['sameAs'] as String?;
  return twin == null ? value : cases[twin] as Map<String, dynamic>;
}

/// המנוע הישן חתך את התוצאות, והחדש מחזיר את כולן.
String? _completed(Map<String, dynamic> a, Map<String, dynamic> b) =>
    a['truncated'] == true &&
        b['truncated'] == false &&
        (b['total'] as int) >= (a['total'] as int)
    ? 'the old results were cut'
    : null;

List<String> _compare(
  Map<String, dynamic> a,
  Map<String, dynamic> b, {
  required bool byRelevance,
}) {
  final differences = <String>[];
  for (final field in const [
    'outcome',
    'error',
    'total',
    'fetched',
    'groupCount',
    'truncated',
    'repeatedRows',
    'cancelled',
  ]) {
    if (a[field] != b[field]) {
      differences.add('$field ${a[field]} -> ${b[field]}');
    }
  }
  final books = _compareBooks(a['bookCounts'], b['bookCounts']);
  if (books != null) differences.add(books);
  final rows = _compareRows(a, b, byRelevance: byRelevance);
  if (rows != null) differences.add(rows);
  final searches = a['searches'] as Map<String, dynamic>? ?? const {};
  for (final MapEntry(key: query, :value) in searches.entries) {
    final inner = _compare(
      value as Map<String, dynamic>,
      (b['searches']?[query] ?? const <String, dynamic>{})
          as Map<String, dynamic>,
      byRelevance: byRelevance,
    );
    if (inner.isNotEmpty) differences.add('$query: ${inner.join(', ')}');
  }
  return differences;
}

String? _compareBooks(Object? a, Object? b) {
  final before = a as Map<String, dynamic>? ?? const {};
  final after = b as Map<String, dynamic>? ?? const {};
  final changed = {
    ...before.keys,
    ...after.keys,
  }.where((book) => before[book] != after[book]).toList();
  if (changed.isEmpty) return null;
  final examples = changed
      .take(3)
      .map((book) => '$book ${before[book] ?? 0}->${after[book] ?? 0}');
  return '${changed.length} books count differently (${examples.join(', ')})';
}

String? _compareRows(
  Map<String, dynamic> a,
  Map<String, dynamic> b, {
  required bool byRelevance,
}) {
  List<String> rows(Map<String, dynamic> data) =>
      (data['rows'] as List? ?? const []).map(jsonEncode).toList();
  var before = rows(a);
  var after = rows(b);
  // בחיפוש רגיל נשמר עמוד של 100; בגלילה, בייצוא ובספר כל השורות מחייבות.
  final all = a['total'] == null || a['repeatedRows'] != null;
  if (!all || byRelevance) {
    before = before.take(_firstRows).toList();
    after = after.take(_firstRows).toList();
  }
  if (byRelevance) {
    final missing = before.toSet().difference(after.toSet());
    if (missing.isEmpty && before.length == after.length) return null;
    return '${missing.length} of ${before.length} rows replaced '
        '(${missing.take(2).join(', ')})';
  }
  for (var i = 0; i < max(before.length, after.length); i++) {
    final was = i < before.length ? before[i] : 'nothing';
    final now = i < after.length ? after[i] : 'nothing';
    if (was != now) return 'row ${i + 1}: $was -> $now';
  }
  return null;
}

String? _compareCards(Map<String, dynamic> a, Map<String, dynamic> b) {
  final before = a['cards'] as List? ?? const [];
  final after = b['cards'] as List? ?? const [];
  for (var i = 0; i < min(before.length, after.length); i++) {
    if (jsonEncode(before[i]) != jsonEncode(after[i])) {
      return 'row ${i + 1}: ${jsonEncode(before[i])} -> ${jsonEncode(after[i])}';
    }
  }
  return null;
}

void _times(String title, List<(num, num)> pairs) {
  if (pairs.isEmpty) return;
  String of(Iterable<num> values) {
    final sorted = values.toList()..sort();
    return [
      for (final part in const [0.5, 0.9, 0.99])
        sorted[(sorted.length * part).floor()].toStringAsFixed(1),
    ].join(' / ');
  }

  stdout.writeln(
    '$title, ms (median / 90% / 99%): '
    '${of(pairs.map((p) => p.$1))} -> ${of(pairs.map((p) => p.$2))}',
  );
}

void _section(String title, List<String> lines) {
  if (lines.isEmpty) return;
  stdout.writeln('$title (${lines.length})');
  for (final line in lines) {
    stdout.writeln('  $line');
  }
  stdout.writeln();
}
