import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:otzaria/search_feedback/search_feedback_disk_queue.dart';
import 'package:otzaria/search_feedback/search_feedback_events.dart';

/// מקטע בתור: קובץ JSONL שהשורה הראשונה בו היא ה-ClientContext.
class SearchFeedbackSegment {
  SearchFeedbackSegment(this.name, {required this.events, required this.bytes});

  String name;
  int events;
  int bytes;
}

/// כשלים רצופים של מקטע מסוים, נשמרים על הדיסק כדי שיצטברו גם בין הפעלות.
class SearchFeedbackStrikeRecord {
  const SearchFeedbackStrikeRecord({
    required this.kind,
    required this.count,
    required this.firstAt,
  });

  final String kind;
  final int count;
  final DateTime firstAt;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'count': count,
    'firstAt': firstAt.toUtc().toIso8601String(),
  };

  static SearchFeedbackStrikeRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = json['kind'];
    final count = json['count'];
    final firstAt = DateTime.tryParse('${json['firstAt']}');
    if (kind is! String || count is! int || firstAt == null) return null;
    return SearchFeedbackStrikeRecord(
      kind: kind,
      count: count,
      firstAt: firstAt,
    );
  }
}

/// אצווה שנקראה מהדיסק: ה-context והאירועים כשורות JSON גולמיות.
class SearchFeedbackStoredBatch {
  const SearchFeedbackStoredBatch({
    required this.segmentName,
    required this.contextJson,
    required this.eventLines,
  });

  final String segmentName;
  final String contextJson;
  final List<String> eventLines;

  /// אותה אצווה בלי [key] ב-context.
  SearchFeedbackStoredBatch withoutContextKey(String key) {
    final context = jsonDecode(contextJson) as Map<String, dynamic>
      ..remove(key);
    return SearchFeedbackStoredBatch(
      segmentName: segmentName,
      contextJson: searchFeedbackJsonEncode(context),
      eventLines: eventLines,
    );
  }
}

/// תור משותף לחלונות. רק worker נוגע בדיסק; נעילת OS מגינה גם בין תהליכים.
class SearchFeedbackQueue {
  SearchFeedbackQueue(
    this._directory, {
    required this._clock,
    this.maxEvents = 5000,
    this.maxBytes = 5 * 1024 * 1024,
    this.segmentEvents = SearchFeedbackLimits.eventsPerBatch,
    this.segmentBytes =
        SearchFeedbackLimits.batchBytes -
        SearchFeedbackLimits.batchEnvelopeReserve,
  }) : _owner = newSearchFeedbackId();

  /// מקטעים שמקורם לא ידוע (release או debug); שתי התוכנות אינן קוראות מתת-תיקייה.
  static const String unverifiedDirName = 'unverified';

  /// קיומו מעיד שכל מקטע בתיקייה נכתב בגרסה שמסמנת נתוני פיתוח, או שכבר
  /// הוכשר במפתח שהיה קיים בעת האימוץ (כפי שגרסה קודמת הייתה שולחת אותו).
  static const String originMarkerName = 'origin_marked';

  // כל האובייקטים באותו isolate משתמשים באותו סדר; ה-OS מסנכרן תהליכים.
  static final Map<String, Future<void>> _tails = {};
  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;
  final String _owner;
  final int maxEvents, maxBytes, segmentEvents, segmentBytes;
  int _events = 0, _bytes = 0;
  Future<String>? _resolvedPath;
  int get eventCount => _events;
  int get byteCount => _bytes;
  bool get isEmpty => _events == 0;
  Future<dynamic> _run(
    String op, [
    Map<String, Object?> args = const {},
  ]) async {
    final resolving = _resolvedPath ??= _canonicalDirectory(_directory);
    late final String path;
    try {
      path = await resolving;
    } catch (_) {
      if (identical(_resolvedPath, resolving)) _resolvedPath = null;
      rethrow;
    }
    final previous = _tails[path] ?? Future<void>.value();
    final result = previous.then(
      (_) => _queueWorker(
        path,
        _owner,
        _clock(),
        maxEvents,
        maxBytes,
        segmentEvents,
        segmentBytes,
        op,
        args,
      ),
    );
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _tails[path] = tail;
    try {
      final output = await result;
      _events = output['events'] as int;
      _bytes = output['bytes'] as int;
      return output['result'];
    } finally {
      if (identical(_tails[path], tail)) _tails.remove(path);
    }
  }

  Future<void> load() async {
    await _run('load');
  }

  /// true = האירוע נכתב לתיקייה מאומצת (ראו [originMarkerName]).
  Future<bool> append(
    Map<String, Object?> event,
    Map<String, Object?> context, {
    DateTime? recordedAt,
  }) async {
    final stamp = (recordedAt ?? DateTime.now()).microsecondsSinceEpoch;
    return await _run('append', {
          'event': event,
          'context': context,
          'recordedAt': stamp,
        }) ==
        true;
  }

  Future<List<String>> sealAndList() async =>
      List<String>.from(await _run('seal'));
  Future<String?> claim(String name) async =>
      await _run('claim', {'name': name}) as String?;
  Future<SearchFeedbackStoredBatch?> read(
    String name, {
    DateTime? notBefore,
  }) async {
    final value = await _run('read', {'name': name, 'notBefore': notBefore});
    if (value == null) return null;
    return SearchFeedbackStoredBatch(
      segmentName: name,
      contextJson: value['context'] as String,
      eventLines: List<String>.from(value['lines'] as List),
    );
  }

  Future<void> remove(String name) async {
    await _run('remove', {'name': name});
  }

  Future<void> split(String name) async {
    await _run('split', {'name': name});
  }

  Future<void> purge() async {
    await _run('purge');
  }

  /// Only an explicit consent grant reopens the durable shared write gate.
  Future<void> resume() async {
    await _run('resume');
  }

  /// מאמץ את התיקייה (ראו [originMarkerName]); true = יש מקטע שאינו נושא
  /// את [contextMarker], כלומר נתונים שמותר להעביר.
  Future<bool> adopt({required String contextMarker}) async =>
      await _run('adopt', {'marker': contextMarker}) as bool;

  Future<SearchFeedbackStrikeRecord> addStrike(
    String name,
    String kind,
    DateTime now,
  ) async {
    final value = await _run('strike', {
      'name': name,
      'kind': kind,
      'now': now,
    });
    return SearchFeedbackStrikeRecord.fromJson(value)!;
  }
}

Future<String> _canonicalDirectory(
  Future<Directory> Function() directory,
) async {
  final requested = (await directory()).absolute;
  var existing = requested;
  while (!await existing.exists()) {
    existing = existing.parent;
  }
  final base = await existing.resolveSymbolicLinks();
  return p.normalize(
    p.join(base, p.relative(requested.path, from: existing.path)),
  );
}

Future<Map<String, Object?>> _queueWorker(
  String path,
  String owner,
  DateTime now,
  int maxEvents,
  int maxBytes,
  int segmentEvents,
  int segmentBytes,
  String op,
  Map<String, Object?> args,
) => Isolate.run(
  () => searchFeedbackQueueDisk(
    path,
    owner,
    now,
    maxEvents,
    maxBytes,
    segmentEvents,
    segmentBytes,
    op,
    args,
  ),
);
