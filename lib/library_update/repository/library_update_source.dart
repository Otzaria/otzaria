import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';

/// המקור שממנו ריצת עדכון קוראת: שירות הספרייה והקבצים הנלווים שלו.
///
/// אישור הורדה מלאה או המשך הורדה נשארים במקור שבו נמצאה התוכנית.
class LibraryUpdateSource {
  const LibraryUpdateSource({
    required this.library,
    this.companions,
    this.fetchChangesNotes,
    this.pendingSourceReads,
    required this.fromNetwork,
  });

  final LibraryUpdateService library;

  /// `null` — מקור שאינו מעדכן את הקבצים הנלווים.
  final CompanionAssetsService? companions;

  /// מוריד את "מה חדש" של התגים שהוחלו, בזמן שהמקור עוד מחובר; זורק
  /// [CompanionSourceUnreadable] כשהמקור נכשל. `null` — יורדות מהרשת אחרי העדכון.
  final Future<void> Function(
    List<String> releaseTags, {
    bool Function()? isCancelled,
  })?
  fetchChangesNotes;

  /// ממתין לסיום הקריאות הפתוחות בכונן. מחזיר `null` כשהכונן פנוי.
  final Future<void>? Function()? pendingSourceReads;

  /// `false` למראה שבכונן: הגדרות הרשת אינן חלות עליו, וכשל בו אינו ניתוק.
  final bool fromNetwork;
}
