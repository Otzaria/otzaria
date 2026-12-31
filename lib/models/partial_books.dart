import 'package:flutter/foundation.dart';

/// הספרים הרשמיים שמסומנים כחלקיים (`book_partial` במסד): יש בהם רק חלק
/// מהסימנים שבמקור.
@immutable
class PartialBooks {
  const PartialBooks._(this._ids, this._titles);

  factory PartialBooks(Iterable<({int id, String title})> books) {
    final ids = {for (final book in books) book.id};
    if (ids.isEmpty) return none;
    return PartialBooks._(ids, {for (final book in books) book.title});
  }

  static const none = PartialBooks._({}, {});

  final Set<int> _ids;
  final Set<String> _titles;

  /// לספר שנשמר או נפתח בלי מזהה מחליטה הכותרת; במסד הרשמי היא ייחודית.
  bool contains({required int? id, required String title}) =>
      id != null && id > 0 ? _ids.contains(id) : _titles.contains(title);

  @override
  bool operator ==(Object other) =>
      other is PartialBooks &&
      setEquals(other._ids, _ids) &&
      setEquals(other._titles, _titles);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(_ids),
    Object.hashAllUnordered(_titles),
  );
}
