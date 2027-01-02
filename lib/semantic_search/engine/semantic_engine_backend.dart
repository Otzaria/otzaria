import 'package:otzaria/semantic_search/engine/keyed_semantic_backend.dart';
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

/// Serves each vectors folder by its format ([isKeyedVectorsDir], the one
/// place that decides): a keyed set on [keyed] (the otzaria_search engine),
/// any other on [other] (the app's existing backend). Search, highlights,
/// nearest, embedding and token calls go to the backend that opened the set.
class RoutingSemanticBackend implements SemanticEngineBackend {
  RoutingSemanticBackend({
    required this.keyed,
    required this.other,
    this.isKeyed = isKeyedVectorsDir,
    this.isPreviousFormat = isPreviousFormatVectorsDir,
  });

  final SemanticEngineBackend keyed;
  final SemanticEngineBackend other;

  /// The format decision ([isKeyedVectorsDir]).
  final Future<bool> Function(String dir) isKeyed;

  /// A set of the earlier format ([isPreviousFormatVectorsDir]).
  final Future<bool> Function(String dir) isPreviousFormat;

  SemanticEngineBackend? _opened;

  SemanticEngineBackend get _active => _opened ?? other;

  Future<SemanticEngineBackend> _for(String dir) async =>
      await isKeyed(dir) ? keyed : other;

  @override
  bool get supportsLongLineWindows =>
      keyed.supportsLongLineWindows || other.supportsLongLineWindows;

  @override
  Future<SemanticBackendStatus> status() => _active.status();

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) async =>
      (await _for(vectorsDir)).vectorsInfo(vectorsDir);

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async => (await _for(
    request.vectorsDir,
  )).installVectors(request, cancel: cancel);

  @override
  Future<void> verifyVectors(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async =>
      (await _for(vectorsDir)).verifyVectors(vectorsDir, cancel: cancel);

  @override
  Future<SemanticCoverageSummary> coverage(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async => (await _for(vectorsDir)).coverage(vectorsDir, cancel: cancel);

  @override
  Future<String?> coveredBooksStamp(String vectorsDir) async =>
      (await _for(vectorsDir)).coveredBooksStamp(vectorsDir);

  @override
  Future<SemanticCoveredBooksSummary> coveredBooks(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async => (await _for(vectorsDir)).coveredBooks(vectorsDir, cancel: cancel);

  @override
  Future<SemanticBackendStatus> open(SemanticOpenRequest request) async {
    final target = await _for(request.vectorsDir);
    final previous = _opened;
    if (previous != null && !identical(previous, target)) {
      await previous.disable();
    }
    _opened = null;
    final status = await target.open(request);
    _opened = target;
    return status;
  }

  @override
  Future<void> compactVectors(
    String vectorsDir, {
    int? liveLibraryVersion,
    required SemanticCancelHandle cancel,
  }) async => (await _for(vectorsDir)).compactVectors(
    vectorsDir,
    liveLibraryVersion: liveLibraryVersion,
    cancel: cancel,
  );

  @override
  Future<bool> retirePreviousGeneration(
    String vectorsDir, {
    required SemanticCancelHandle cancel,
  }) async => (await _for(
    vectorsDir,
  )).retirePreviousGeneration(vectorsDir, cancel: cancel);

  @override
  Future<void> disable() async {
    final opened = _opened;
    _opened = null;
    await (opened ?? other).disable();
  }

  @override
  Future<void> endResultSession(String id) => _active.endResultSession(id);

  @override
  Future<SemanticSearchOutcome> search(
    SemanticSearchRequest request, {
    required SemanticCancelHandle cancel,
    SemanticRankingConfig? ranking,
  }) => _active.search(request, cancel: cancel, ranking: ranking);

  @override
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets, {
    required SemanticCancelHandle cancel,
  }) => _active.passageHighlights(query, targets, cancel: cancel);

  @override
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticCancelHandle cancel,
  }) => _active.nearest(input, cancel: cancel);

  @override
  Future<SemanticQueryTokens> queryTokens(List<String> texts) =>
      _active.queryTokens(texts);

  @override
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticCancelHandle cancel,
  }) => _active.embed(texts, asPassage: asPassage, cancel: cancel);
}

/// The semantic backend: a vectors folder in the engine's keyed format is
/// served by the otzaria_search engine ([KeyedSemanticBackend]); any other
/// (Otzaria's published OXV sets) by [UnavailableSemanticEngineBackend]: the
/// engine does not read OXV sets.
SemanticEngineBackend createSemanticEngineBackend() {
  isSemanticSearchPlatformSupported();
  return RoutingSemanticBackend(
    keyed: KeyedSemanticBackend(),
    other: const UnavailableSemanticEngineBackend(),
  );
}
