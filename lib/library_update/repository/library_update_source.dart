import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';

/// המקור שממנו ריצת עדכון קוראת: שירות הספרייה והקבצים הנלווים שלו.
///
/// אישור הורדה מלאה או המשך הורדה נשארים במקור שבו נמצאה התוכנית.
class LibraryUpdateSource {
  const LibraryUpdateSource({
    required this.library,
    this.companions,
    required this.fromNetwork,
  });

  final LibraryUpdateService library;

  /// `null` — מקור שאינו מעדכן את הקבצים הנלווים.
  final CompanionAssetsService? companions;

  /// `false` למראה שבכונן: הגדרות הרשת אינן חלות עליו, וכשל בו אינו ניתוק.
  final bool fromNetwork;
}
