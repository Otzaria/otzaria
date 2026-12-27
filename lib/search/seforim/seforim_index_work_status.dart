import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/external_link_work_status.dart'
    show formatLinkCount;
import 'package:otzaria/work_status/work_status_item.dart';
import 'package:otzaria_search/seforim_db.dart';

/// מזהה פריט חיווי העבודה של עדכון אינדקס הספרייה ברקע.
const kSeforimIndexWorkStatusId = 'seforim_index';

/// פריט החיווי לעדכון האינדקס אחרי שינוי בספרייה; [progress] סופר ספרים.
WorkStatusItem seforimIndexWorkStatusItem(IndexBuildProgress progress) {
  final counting =
      progress.stage == IndexBuildStage.updating && progress.total > 0;
  final total = formatLinkCount(progress.total);
  return WorkStatusItem(
    id: kSeforimIndexWorkStatusId,
    title: 'אינדוקס ספרים',
    message: switch (progress.stage) {
      IndexBuildStage.updating => 'מעדכן את אינדקס החיפוש',
      IndexBuildStage.merging => 'מסיים ומאחד את קבצי האינדקס',
      _ => 'ממתין לתוכנה אחרת שמעדכנת את אינדקס החיפוש',
    },
    detail: counting
        ? 'התקדמות: ${formatLinkCount(progress.done)}/$total ספרים'
        : 'אפשר להמשיך לחפש',
    progress: counting
        ? (progress.done / progress.total).clamp(0.0, 1.0)
        : null,
  );
}

/// מציג את עדכון אינדקס הספרייה בכרטיס חיווי העבודה, ומסיר אותו בסיומו.
class SeforimIndexWorkStatusReporter {
  SeforimIndexWorkStatusReporter({
    required this.progress,
    required this.upsert,
    required this.remove,
  }) {
    progress.addListener(_update);
    _update();
  }

  final ValueListenable<IndexBuildProgress?> progress;
  final void Function(WorkStatusItem item) upsert;
  final void Function(String id) remove;
  bool _shown = false;

  void _update() {
    final value = progress.value;
    if (value == null) {
      if (_shown) remove(kSeforimIndexWorkStatusId);
      _shown = false;
      return;
    }
    _shown = true;
    upsert(seforimIndexWorkStatusItem(value));
  }

  void dispose() => progress.removeListener(_update);
}
