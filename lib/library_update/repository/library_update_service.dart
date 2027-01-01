import 'package:seforim_library_updater/seforim_library_updater.dart'
    show LibraryUpdatePlan;

import 'library_delta_apply_result.dart';
import 'library_update_progress.dart';

/// נורה סינכרונית ברגע שבו ה-DB המלא החדש כבר החליף את הישן ואין עוד נקודת
/// ביטול בטוחה. המאזין חייב לבצע עבודה סינכרונית וקלה בלבד.
typedef FullDbReplacedCallback = void Function();

/// ממשק שירות עדכון הספרייה — מאפשר ל-BLoC להיבדק מול מימוש מזויף.
abstract interface class LibraryUpdateService {
  Future<LibraryUpdatePlan> checkForUpdate({required bool allowPrerelease});

  /// מחזיר את השינויים שהוחלו — לריענון הספרייה ואינדקס החיפוש.
  Future<LibraryDeltaApplyResult> applyDeltaPlan(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    bool Function()? isCancelled,
  });
  Future<void> applyFullDownload(
    LibraryUpdatePlan plan, {
    LibraryUpdateProgressCallback? onProgress,
    FullDbReplacedCallback? onDbReplaced,
    bool Function()? isCancelled,
  });

  /// האם נשמר קובץ חלקי שהורדה חוזרת של [plan] תמשיך ממנו.
  Future<bool> hasResumableDownload(LibraryUpdatePlan plan);
}
