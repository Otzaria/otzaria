import 'dart:async';

import 'package:otzaria/marker/models/marker_highlight.dart';

/// שינוי בסימונים. [bookKeys] הם כותרות הספרים ומזהיהם היציבים; ריק
/// פירושו "כל הספרים" (ייבוא), ואז נטען מחדש כל מה שבזיכרון.
class MarkerChange {
  final Set<String> bookKeys;

  /// מזהי הסימונים שנשמרו; null — לא ידוע מה השתנה, וטוענים את הספר מחדש.
  final Set<String>? savedIds;
  final Set<String> removedIds;

  /// הסימונים שנשמרו; null כשהשינוי ידוע רק לפי מזהים.
  final List<MarkerHighlight>? saved;

  const MarkerChange(
    this.bookKeys, {
    this.savedIds,
    this.removedIds = const {},
  }) : saved = null;

  const MarkerChange.all()
    : bookKeys = const {},
      savedIds = null,
      removedIds = const {},
      saved = null;

  MarkerChange.saved(List<MarkerHighlight> highlights)
    : bookKeys = _keysOf(highlights),
      savedIds = {for (final highlight in highlights) highlight.id},
      removedIds = const {},
      saved = highlights;

  MarkerChange.removed(Iterable<MarkerHighlight> highlights)
    : bookKeys = _keysOf(highlights),
      savedIds = const {},
      removedIds = {for (final highlight in highlights) highlight.id},
      saved = const [];

  static Set<String> _keysOf(Iterable<MarkerHighlight> highlights) => {
    for (final highlight in highlights) ...[
      highlight.bookTitle,
      ?highlight.bookUid,
    ],
  };

  bool get isAll => bookKeys.isEmpty;

  bool affects(String bookTitle, String? bookUid) =>
      isAll ||
      bookKeys.contains(bookTitle) ||
      (bookUid != null && bookKeys.contains(bookUid));
}

/// מפיץ שינויים בסימונים לכל המאזינים בתהליך: כל החלונות הם תצוגות באותו
/// isolate. סינכרוני, כדי שהמטמון יתעדכן לפני שהכותב ממשיך.
class MarkerChanges {
  static final MarkerChanges instance = MarkerChanges();

  final StreamController<MarkerChange> _controller =
      StreamController<MarkerChange>.broadcast(sync: true);

  Stream<MarkerChange> get stream => _controller.stream;

  void notify(MarkerChange change) => _controller.add(change);
}
