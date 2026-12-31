import 'package:flutter/foundation.dart';

/// הספרים הרשמיים שמסומנים כחלקיים (`book_partial` במסד): יש בהם רק חלק
/// מהסימנים שבמקור.
@immutable
class PartialBooks {
  const PartialBooks._(this._titlesById, this._titles, this._uniqueTitles);

  factory PartialBooks(
    Iterable<({int id, String title})> books, {
    required Iterable<String> catalogTitles,
  }) {
    final titlesById = {for (final book in books) book.id: book.title};
    if (titlesById.isEmpty) return none;
    final titles = titlesById.values.toSet();
    final uniqueTitles = <String>{};
    final duplicateTitles = <String>{};
    for (final title in catalogTitles) {
      if (titles.contains(title) && !uniqueTitles.add(title)) {
        duplicateTitles.add(title);
      }
    }
    return PartialBooks._(
      titlesById,
      titles,
      uniqueTitles..removeAll(duplicateTitles),
    );
  }

  static const none = PartialBooks._({}, {}, {});

  final Map<int, String> _titlesById;
  final Set<String> _titles;
  final Set<String> _uniqueTitles;

  /// לספר שנשמר או נפתח בלי מזהה מחליטה הכותרת; במסד הרשמי היא ייחודית.
  bool contains({required int? id, required String title}) =>
      id != null && id > 0
      ? _titlesById.containsKey(id)
      : _titles.contains(title);

  /// כרטיסייה שנפתחה לפני החלפת המסד יכולה להחזיק מזהה של ספר אחר.
  /// בכותרת כפולה דרושה התאמה גם למזהה הנוכחי.
  bool containsReaderBook({required int? id, required String title}) =>
      _titlesById[id] == title || _uniqueTitles.contains(title);

  @override
  bool operator ==(Object other) =>
      other is PartialBooks &&
      mapEquals(other._titlesById, _titlesById) &&
      setEquals(other._uniqueTitles, _uniqueTitles);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(
      _titlesById.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    Object.hashAllUnordered(_uniqueTitles),
  );
}
