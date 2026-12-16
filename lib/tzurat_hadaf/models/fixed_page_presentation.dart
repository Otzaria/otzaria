import 'dart:convert';

import 'daf_reader_geometry.dart';

/// קבוצת מהדורות שמוצגת תחת שם אחד, לפי [order].
typedef FixedPageGroup = ({String id, String title, int order});

/// ההצהרה `$.presentation` של מהדורה: איך הממשק מציג אותה.
class FixedPagePresentation {
  const FixedPagePresentation({
    this.group,
    this.primaryBooks,
    this.firstSide = DafFirstSide.left,
    this.ignored = const [],
  });

  /// [json] הוא ערך המפתח במסד, או null כשאינו קיים. [books] הם ספרי המהדורה.
  /// ערך פגום או לא מוכר מדולג ונרשם ב-[ignored]; שאר המפתחות נשמרים.
  factory FixedPagePresentation.parse(String? json, {String? books}) {
    if (json == null) return const FixedPagePresentation();
    final value = jsonDecode(json);
    if (value is! Map) {
      return const FixedPagePresentation(ignored: ['presentation']);
    }
    final ignored = <String>[
      for (final key in value.keys)
        if (!const {'group', 'primaryBooks', 'firstSide'}.contains(key)) '$key',
    ];
    T? read<T extends Object>(String key, T? Function(Object? raw) parse) {
      if (!value.containsKey(key)) return null;
      final parsed = parse(value[key]);
      if (parsed == null) ignored.add(key);
      return parsed;
    }

    return FixedPagePresentation(
      group: read('group', _group),
      primaryBooks: read('primaryBooks', (raw) => _primaryBooks(raw, books)),
      firstSide:
          read(
            'firstSide',
            (raw) =>
                DafFirstSide.values.where((s) => s.name == raw).firstOrNull,
          ) ??
          DafFirstSide.left,
      ignored: List.unmodifiable(ignored),
    );
  }

  final FixedPageGroup? group;

  /// הספרים שפתיחתם מציעה את המהדורה; null — כל ספרי הכיסוי.
  final Set<int>? primaryBooks;
  final DafFirstSide firstSide;

  /// המפתחות שהושמטו בקריאה, ליומן.
  final List<String> ignored;

  bool isPrimary(int bookId) => primaryBooks?.contains(bookId) ?? true;

  static FixedPageGroup? _group(Object? raw) => switch (raw) {
    {
      'id': final String id,
      'title': final String title,
      'order': final int order,
    }
        when id.isNotEmpty && title.isNotEmpty =>
      (id: id, title: title, order: order),
    _ => null,
  };

  /// רשימה בלי אף ספר של המהדורה הייתה מסתירה אותה מכל הספרים, ולכן היא פגומה.
  static Set<int>? _primaryBooks(Object? raw, String? books) {
    if (raw is! List || raw.isEmpty || raw.any((id) => id is! int)) return null;
    final ids = raw.cast<int>().toSet();
    final known = books == null ? null : jsonDecode(books);
    if (known is List && !known.toSet().containsAll(ids)) return null;
    return Set.unmodifiable(ids);
  }
}
