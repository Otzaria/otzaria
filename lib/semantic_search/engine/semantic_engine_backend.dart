import 'package:otzaria/semantic_search/repository/semantic_platform_support.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show SemanticHighlightTarget, SemanticPassageHighlight;
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';

/// החוזה של שכבת החיפוש הסמנטי מול המנוע.
///
/// כל מתודה זורקת [SemanticFailure] בכשל. [SemanticCancelHandle] שבוטל
/// מסיים את הפעולה ב-[SemanticFailureKind.cancelled], שאינו כשל.
abstract interface class SemanticEngineBackend {
  /// האם המנוע פותר חלונות נוספים של שורות ארוכות; בלי זה סט של
  /// [SemanticVectorsFamily.windows] לא נפתח, ולכן גם לא מורד.
  bool get supportsLongLineWindows;

  /// מצב ה-session; לעולם אינו זורק על "אין session".
  Future<SemanticBackendStatus> status();

  /// מה מותקן ב-[vectorsDir]; [SemanticVectorsSummary.absent] כשאין כלום.
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir);

  /// מתקין release וקטורים, באטומיות: כשל או ביטול משאירים את הסט הקודם.
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  });

  /// בדיקת שלמות מלאה של הסט (קורא את כולו).
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  });

  /// כמה משורות האינדקס הפתוח מכוסות בסט.
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  });

  /// מזהה זול של דור וקטורים תקין; null כשאי אפשר לאמת מטמון קודם.
  Future<String?> coveredBooksStamp(String vectorsDir);

  /// הספרים באינדקס הפתוח שיש להם וקטורים בסט; מעבר על כל האינדקס.
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  });

  /// פותח את הסט והמודל לקריאה ומחזיר את המצב שאחרי הפתיחה.
  Future<SemanticBackendStatus> open(SemanticOpenRequest request);

  /// מאחד את הסט ל-segment אחד כשהמדיניות מבקשת; נחוץ רק עם deltas.
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  });

  /// מפנה את הגיבוי רק אם הסשן משרת את הדור החי השלם.
  /// אימות הדור, בדיקת השלמות והפינוי מתבצעים תחת אותה נעילה.
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  });

  /// סוגר את ה-session הפתוח.
  Future<void> disable();

  /// Releases one result list while leaving other tabs and the model open.
  Future<void> endResultSession(String id);

  /// חיפוש היברידי או סמנטי. [ranking] `null` = הדירוג של המנוע.
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  });

  /// מסמן בשורה של כל יעד את הקטע הקרוב ל-[query]; תשובה אחת לכל יעד,
  /// בסדרם. יעד שלא סומן חוזר עם `isHighlighted == false`.
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  });

  /// השורות החיות הקרובות לכמה נקודות (טקסטים או וקטורים), במעבר אחד על הסט.
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  });

  /// אורך כל טקסט כשאילתה, בטוקנים, עם התקרה שבה שאילתה נחתכת.
  Future<SemanticQueryTokens> queryTokens(List<String> texts);

  /// מקודד אצווה אטומית של טקסטים במודל הפתוח, לפי תפקיד שאילתה או קטע.
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  });
}

/// מימוש למנוע שאינו תומך בזרימת הוקטורים המותקנים: הכול מדווח כלא זמין.
class UnavailableSemanticEngineBackend implements SemanticEngineBackend {
  const UnavailableSemanticEngineBackend();

  static const SemanticFailure _unavailable = SemanticFailure(
    SemanticFailureKind.featureNotInBuild,
    'Semantic search is not supported on this platform',
  );

  @override
  bool get supportsLongLineWindows => false;

  @override
  Future<SemanticBackendStatus> status() async =>
      SemanticBackendStatus.notInBuild;

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) async =>
      SemanticVectorsSummary.absent;

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<String?> coveredBooksStamp(String vectorsDir) async => null;

  @override
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) =>
      Future.error(_unavailable);

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<void> disable() async {}

  @override
  Future<void> endResultSession(String id) async {}

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) => Future.error(_unavailable);

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);

  @override
  Future<SemanticQueryTokens> queryTokens(List<String> texts) =>
      Future.error(_unavailable);

  @override
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  }) => Future.error(_unavailable);
}

/// The semantic backend. The engine opens keyed vector sets only and
/// Otzaria's releases publish OXV sets (ROADMAP-OTZARIA.md, "Semantic vectors:
/// OXV to keyed"): until keyed sets are published, semantic search reports
/// itself unavailable on every platform.
SemanticEngineBackend createSemanticEngineBackend() {
  isSemanticSearchPlatformSupported();
  return const UnavailableSemanticEngineBackend();
}
