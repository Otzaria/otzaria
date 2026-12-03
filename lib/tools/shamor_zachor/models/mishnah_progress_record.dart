import 'dart:convert';

import 'book_model.dart';
import 'progress_model.dart';

/// מצב המעקב, הסימונים והצילום שלפני ההמרה נשמרים כרשומה אחת.
/// מפתח מספרי ישן לעולם אינו מפורש כאינדקס של משנה.
class MishnahProgressRecord {
  static const format = 'mishnah-v1';

  final Map<String, dynamic> _json;

  MishnahProgressRecord._(Map<String, dynamic> json)
    : _json = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

  factory MishnahProgressRecord.fromJson(
    int bookId,
    Map<String, dynamic> json,
  ) {
    if (json['format'] != format || json['source'] is! String) {
      throw const FormatException('Unsupported Mishnah progress format');
    }
    final source = jsonDecode(json['source'] as String);
    if (source is! List ||
        source.length != 3 ||
        source[0] != bookId ||
        source[1] != 'Sefaria' ||
        source[2] is! String) {
      throw const FormatException('Mishnah progress belongs to another book');
    }
    final references = json['unitReferences'];
    final progress = json['progress'];
    final dates = json['columnCompletionDates'];
    if (references is! Map ||
        progress is! Map ||
        dates is! Map ||
        json['legacy'] is! Map ||
        (json['completionDate'] != null && json['completionDate'] is! String) ||
        (json['lastTouchedKey'] != null && json['lastTouchedKey'] is! String)) {
      throw const FormatException('Invalid Mishnah progress record');
    }
    if (json.containsKey('columns')) {
      final columns = json['columns'];
      if (columns is! List ||
          columns.isEmpty ||
          columns.any(
            (item) =>
                item is! Map ||
                item['id'] is! String ||
                item['label'] is! String,
          ) ||
          columns.map((item) => (item as Map)['id']).toSet().length !=
              columns.length) {
        throw const FormatException('Invalid Mishnah columns');
      }
    }
    for (final entry in references.entries) {
      if (entry.key is! String ||
          !_unitKey.hasMatch(entry.key as String) ||
          entry.value is! String) {
        throw const FormatException('Invalid Mishnah identity');
      }
    }
    for (final entry in progress.entries) {
      if (!references.containsKey(entry.key) ||
          entry.value is! Map ||
          (entry.value as Map).entries.any(
            (value) => value.key is! String || value.value != true,
          )) {
        throw const FormatException('Invalid Mishnah marks');
      }
    }
    if (dates.entries.any(
      (entry) => entry.key is! String || entry.value is! String,
    )) {
      throw const FormatException('Invalid Mishnah completion dates');
    }
    final last = json['lastTouchedKey'];
    if (last != null && !references.containsKey(last)) {
      throw const FormatException('Invalid Mishnah last position');
    }
    return MishnahProgressRecord._(json);
  }

  static final _unitKey = RegExp(r'^mishnah:[1-9][0-9]*$');

  factory MishnahProgressRecord.fromChapters({
    required BookDetails chapters,
    required Map<String, PageProgress> progress,
    required String? completionDate,
    required Map<String, String> columnCompletionDates,
    required int? lastTouchedIndex,
    List<ProgressColumn>? columns,
  }) {
    if (!chapters.canTrackMishnayot ||
        chapters.tracksMishnayot ||
        chapters.id == null) {
      throw StateError('Current Mishnah chapters are required');
    }
    final converted = <String, dynamic>{};
    final sections = chapters.mishnahSections!;
    for (var index = 0; index < sections.length; index++) {
      final previous = progress[index.toString()];
      if (previous == null || previous.isEmpty) continue;
      for (final unit in sections[index].children) {
        converted[unit.id] = previous.toJson();
      }
    }
    final last =
        lastTouchedIndex != null &&
            lastTouchedIndex >= 0 &&
            lastTouchedIndex < sections.length
        ? sections[lastTouchedIndex].children.first.id
        : null;
    return MishnahProgressRecord.fromJson(chapters.id!, {
      'format': format,
      'source': chapters.mishnahSource,
      'unitReferences': chapters.mishnahUnitReferences,
      'progress': converted,
      'completionDate': completionDate,
      'columnCompletionDates': columnCompletionDates,
      'lastTouchedKey': last,
      if (columns != null) 'columns': columns.map((c) => c.toJson()).toList(),
      'legacy': {
        'progress': progress.map((key, value) => MapEntry(key, value.toJson())),
        'completionDate': completionDate,
        'columnCompletionDates': columnCompletionDates,
        'lastTouchedIndex': lastTouchedIndex,
      },
    });
  }

  String get source => _json['source'] as String;
  String? get completionDate => _json['completionDate'] as String?;
  String? get lastTouchedKey => _json['lastTouchedKey'] as String?;
  Map<String, String> get columnCompletionDates =>
      Map<String, String>.from(_json['columnCompletionDates'] as Map);

  late final List<ProgressColumn>? columns = switch (_json['columns']) {
    final List values => List.unmodifiable(
      values.map(
        (item) => ProgressColumn.fromJson(item as Map<String, dynamic>),
      ),
    ),
    _ => null,
  };

  Map<String, PageProgress> get progress => {
    for (final entry in (_json['progress'] as Map).entries)
      entry.key as String: PageProgress.fromJson(
        Map<String, dynamic>.from(entry.value as Map),
      ),
  };

  bool matches(BookDetails book) =>
      book.canTrackMishnayot && book.mishnahSource == source;

  /// ספר/מקור אחרים או שורה שהועברה אינם מקבלים סימון מן הגיבוי.
  bool containsCurrentUnit(BookDetails book, String key) =>
      matches(book) &&
      book.mishnahUnitReferences.containsKey(key) &&
      (_json['unitReferences'] as Map)[key] == book.mishnahUnitReferences[key];

  bool canMarkCurrentUnit(BookDetails book, String key) =>
      matches(book) &&
      book.mishnahUnitReferences.containsKey(key) &&
      (!(_json['unitReferences'] as Map).containsKey(key) ||
          containsCurrentUnit(book, key));

  PageProgress progressForUnit(BookDetails book, String key) {
    final mark = (_json['progress'] as Map<String, dynamic>)[key];
    if (mark is Map<String, dynamic> && containsCurrentUnit(book, key)) {
      return PageProgress.fromJson(mark);
    }
    return PageProgress();
  }

  Map<String, PageProgress> currentProgress(BookDetails book) => {
    for (final entry in progress.entries)
      if (containsCurrentUnit(book, entry.key)) entry.key: entry.value,
  };

  MishnahProgressRecord replace({
    required int bookId,
    required Map<String, PageProgress> progress,
    required Map<String, String> columnCompletionDates,
    required String? completionDate,
    required String? lastTouchedKey,
    BookDetails? currentBook,
    List<ProgressColumn>? columns,
  }) => MishnahProgressRecord.fromJson(bookId, {
    ..._json,
    'unitReferences': {
      ...(_json['unitReferences'] as Map),
      if (currentBook != null)
        for (final entry in currentBook.mishnahUnitReferences.entries)
          if (canMarkCurrentUnit(currentBook, entry.key))
            entry.key: entry.value,
    },
    'progress': {
      for (final entry in progress.entries)
        if (!entry.value.isEmpty) entry.key: entry.value.toJson(),
    },
    'columnCompletionDates': columnCompletionDates,
    'completionDate': completionDate,
    'lastTouchedKey': lastTouchedKey,
    if (columns != null) 'columns': columns.map((c) => c.toJson()).toList(),
  });

  Map<String, dynamic> toJson() =>
      jsonDecode(jsonEncode(_json)) as Map<String, dynamic>;
}
