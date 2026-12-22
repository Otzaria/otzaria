import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/external_link_work_status.dart'
    show formatLinkCount;
import 'package:otzaria/work_status/work_status_item.dart';
import 'package:seforim_search/seforim_db.dart';

/// מזהה פריט חיווי העבודה של בניית אינדקס הספרייה במנוע seforim.
const kSeforimIndexWorkStatusId = 'seforim_index';

/// פריט החיווי לשלב [progress] של בניית האינדקס; [books] - ספרים שאונדקסו
/// מתוך הכלל, כשכבר ידוע.
WorkStatusItem seforimIndexWorkStatusItem(
  IndexBuildProgress progress, {
  ({int done, int total})? books,
}) {
  final indexing = progress.stage == IndexBuildStage.indexing;
  final counting = indexing && books != null && books.total > 0;
  return WorkStatusItem(
    id: kSeforimIndexWorkStatusId,
    title: 'אינדוקס ספרים',
    message: switch (progress.stage) {
      IndexBuildStage.indexing when progress.total == 0 =>
        'בודק את מצב אינדקס החיפוש',
      IndexBuildStage.indexing => 'בונה את אינדקס החיפוש',
      IndexBuildStage.updating => 'מעדכן את אינדקס החיפוש',
      _ => 'מסיים ומאחד את קבצי האינדקס',
    },
    detail: counting
        ? 'התקדמות: ${formatLinkCount(books.done)}/${formatLinkCount(books.total)} ספרים'
        : 'החיפוש יהיה זמין בסיום',
    progress: counting ? (books.done / books.total).clamp(0.0, 1.0) : null,
  );
}

/// מציג את בניית אינדקס ה-seforim בכרטיס חיווי העבודה, ומסיר אותו בסיומה.
class SeforimIndexWorkStatusReporter {
  SeforimIndexWorkStatusReporter({
    required this.progress,
    required this.books,
    required this.upsert,
    required this.remove,
  }) : _listenable = Listenable.merge([progress, books]) {
    _listenable.addListener(_update);
    _update();
  }

  final ValueListenable<IndexBuildProgress?> progress;
  final ValueListenable<({int done, int total})?> books;
  final void Function(WorkStatusItem item) upsert;
  final void Function(String id) remove;
  final Listenable _listenable;
  bool _shown = false;

  void _update() {
    final value = progress.value;
    if (value == null || value.stage == IndexBuildStage.done) {
      if (_shown) remove(kSeforimIndexWorkStatusId);
      _shown = false;
      return;
    }
    _shown = true;
    upsert(seforimIndexWorkStatusItem(value, books: books.value));
  }

  void dispose() => _listenable.removeListener(_update);
}
