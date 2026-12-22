import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../data/data_providers/database_library_provider.dart';
import '../database/daos/database.dart';
import '../database/line_content_encoder.dart';
import '../database/repository/seforim_repository.dart';
import '../database/query_loader.dart';
import '../../settings/services/custom_folders/custom_folder.dart';
import '../../user_content_import/services/user_content_importer.dart';
import '../../user_content_import/services/user_link_ref_resolver.dart';
import 'file_sync_service.dart';

/// חלון "אין התקדמות" — האיזולייט נהרג רק אם לא דווחה שום התקדמות אמיתית
/// (שלב או ספר) במשך פרק זמן זה. גדול דיו כדי לכסות insert סינכרוני של ספר
/// גדול יחיד שחוסם את לולאת האירועים; רק תקיעה שמעֵברת אותו נחשבת אמיתית.
/// ההריגה (`Isolate.kill`) חיונית: בלעדיה האיזולייט היה ממשיך לכתוב אחרי
/// שה-RO נפתח מחדש — כותב יתום במרוץ.
const Duration _isolateNoProgressTimeout = Duration(minutes: 8);

/// תקרת-זמן כוללת קשיחה: גם אם ההתקדמות נמשכת, סנכרון שחורג ממנה נהרג.
/// גיבוי אחרון מפני לולאה פתולוגית שמדווחת התקדמות אך לעולם אינה מסתיימת.
const Duration _isolateTotalCeiling = Duration(minutes: 45);

/// סמן פינג-ההתקדמות שנשלח על ה-SendPort. מחרוזת (לא Map), כדי להבחין בבירור
/// ממפת התוצאה הסופית.
const String _workerHeartbeat = 'otzaria.sync.progress';

/// Runs a full custom-folders DB sync inside a background isolate.
///
/// All calls are serialised through [DatabaseLibraryProvider.operationQueue]
/// so that concurrent writes to the same SQLite file are impossible,
/// regardless of which call site invokes this function.
///
/// [QueryLoader] is pre-initialised on the main isolate and its cache is
/// forwarded in the payload, avoiding any [rootBundle] access inside the
/// worker isolate.
///
/// [dbPath] — נתיב `seforim.db`, נפתח read-only (קריאות dedup בלבד).
/// [userBooksDbPath] — נתיב `user_books.db` (יעד הכתיבה של התיקיות המותאמות).
/// [attachedLibraries] — ברירת המחדל נקראת כאן: ב-worker אין הגדרות טעונות.
/// [rememberNewScanFailures] — לסריקה שאינה מציגה את תוצאתה יש להעביר false.
Future<FileSyncResult> runCustomFoldersDbSyncInIsolate({
  required String dbPath,
  required String userBooksDbPath,
  required List<CustomFolder> customFolders,
  String? onlyFolderPath,
  List<AttachedLinkLibrary>? attachedLibraries,
  bool rememberNewScanFailures = true,
}) async {
  Map<String, Object?> buildPayload() => <String, Object?>{
    'queryCache': QueryLoader.cacheSnapshot,
    'dbPath': dbPath,
    'userBooksDbPath': userBooksDbPath,
    'customFolders': customFolders.map((f) => f.toJson()).toList(),
    'onlyFolderPath': onlyFolderPath,
    'rememberNewScanFailures': rememberNewScanFailures,
  };

  // כתיבת הספרים האישיים ל-user_books.db בלבד. seforim.db נפתח read-only
  // (קריאות dedup בלבד), ולכן החיבור הראשי אינו נסגר.
  return DatabaseLibraryProvider.operationQueue.enqueue(() async {
    await QueryLoader.initialize();
    final libraries = attachedLibraries ?? await _attachedLibrariesOrNull();
    final payload = buildPayload()
      ..['attachedLibraries'] = libraries == null
          ? null
          : [
              for (final library in libraries)
                <String, Object?>{
                  'slug': library.slug,
                  'path': library.path,
                  'immutable': library.immutable,
                  'visible': library.visible,
                },
            ];
    final resultMap = await _runWorkerIsolate(payload, isDelete: false);
    return _resultFromMap(resultMap);
  });
}

/// null כשהרשימה לא זמינה (למשל נתיבים שממתינים להעברה): אז הקבצים הנלווים
/// מדולגים, כי רשימה ריקה הייתה משנה את חותמתם וקולטת אותם בלי המסדים.
Future<List<AttachedLinkLibrary>?> _attachedLibrariesOrNull() async {
  try {
    return await UserContentImporter.attachedLinkLibraries();
  } catch (e) {
    debugPrint('⚠️ [sync worker] attached libraries unavailable: $e');
    return null;
  }
}

FileSyncResult _resultFromMap(Map<String, Object?> resultMap) => FileSyncResult(
  addedBooks: resultMap['addedBooks'] as int,
  updatedBooks: resultMap['updatedBooks'] as int,
  addedCategories: resultMap['addedCategories'] as int,
  skippedFiles: resultMap['skippedFiles'] as int,
  errors: List<String>.from(resultMap['errors'] as List),
  duration: Duration(milliseconds: resultMap['durationMs'] as int),
  updatedBookIds: List<int>.from(
    (resultMap['updatedBookIds'] as List?) ?? const [],
  ),
);

/// מטען ההודעה לאיזולייט. נושא רק ערכים שליחים (SendPort + מפת payload + דגל),
/// כך ש-[_workerIsolateMain] נשאר top-level וסוגר על כלום — ולעולם לא "סוחב"
/// את ה-SqliteDataProvider/FfiDatabase הלא-שליח של הפונקציה הקוראת
/// (Illegal argument in isolate message: object is unsendable).
class _WorkerMessage {
  final SendPort responsePort;
  final Map<String, Object?> payload;
  final bool isDelete;
  const _WorkerMessage(this.responsePort, this.payload, this.isDelete);
}

/// נקודת הכניסה לאיזולייט. שולחת בחזרה את מפת התוצאה (ריקה עבור מחיקה); חריגה
/// מנותבת אוטומטית ל-onError port (`errorsAreFatal`).
Future<void> _workerIsolateMain(_WorkerMessage message) async {
  final Map<String, Object?> result;
  if (message.isDelete) {
    await _deleteWorkerEntryPoint(message.payload);
    result = const <String, Object?>{};
  } else {
    // כל התקדמות אמיתית (שלב/ספר) שולחת פינג שמאפס את ה-watchdog בצד הקורא —
    // כך תקיעה אמיתית (ללא התקדמות) נהרגת, אך ייבוא איטי שמתקדם לא.
    result = await _syncWorkerEntryPoint(
      message.payload,
      onProgress: () => message.responsePort.send(_workerHeartbeat),
    );
  }
  message.responsePort.send(result);
}

/// מריץ worker באיזולייט עם watchdog מבוסס-התקדמות שמסוגל *להרוג* אותו בפועל.
/// כל פינג-התקדמות מאפס את שעון "אין-התקדמות"; רק היעדר התקדמות ל-
/// [_isolateNoProgressTimeout] רצוף (תקיעה אמיתית), או חריגה מ-
/// [_isolateTotalCeiling] הכולל, הורגים את האיזולייט לפני שה-finally של הקורא
/// פותח מחדש את ה-RO, כך שלא נשאר כותב יתום. ההריגה ב-finally רצה גם בנתיב
/// ההצלחה — איזולייט מ-[Isolate.spawn] אינו מסתיים מעצמו (בניגוד ל-Isolate.run).
Future<Map<String, Object?>> _runWorkerIsolate(
  Map<String, Object?> payload, {
  required bool isDelete,
}) async {
  final responsePort = ReceivePort();
  final errorPort = ReceivePort();
  final completer = Completer<Map<String, Object?>>();

  Timer? noProgressWatchdog;
  void armNoProgressWatchdog() {
    noProgressWatchdog?.cancel();
    noProgressWatchdog = Timer(_isolateNoProgressTimeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException(
            'sync worker hang: no progress',
            _isolateNoProgressTimeout,
          ),
        );
      }
    });
  }

  responsePort.listen((message) {
    // פינג-התקדמות — מאפס את שעון "אין-התקדמות" ואינו מסיים את הפעולה. כל
    // הודעה אחרת היא מפת התוצאה הסופית.
    if (message == _workerHeartbeat) {
      armNoProgressWatchdog();
      return;
    }
    if (!completer.isCompleted) {
      completer.complete((message as Map).cast<String, Object?>());
    }
  });
  errorPort.listen((error) {
    if (!completer.isCompleted) {
      final parts = error as List;
      completer.completeError(
        Exception('sync worker failed: ${parts.first}'),
        StackTrace.fromString('${parts.length > 1 ? parts[1] : ''}'),
      );
    }
  });

  final isolate = await Isolate.spawn(
    _workerIsolateMain,
    _WorkerMessage(responsePort.sendPort, payload, isDelete),
    onError: errorPort.sendPort,
    errorsAreFatal: true,
  );

  armNoProgressWatchdog();
  // תקרה כוללת קשיחה — לא מתאפסת בהתקדמות, גיבוי אחרון לסנכרון שלא נגמר.
  final totalCeiling = Timer(_isolateTotalCeiling, () {
    if (!completer.isCompleted) {
      completer.completeError(
        TimeoutException(
          'sync worker exceeded total ceiling',
          _isolateTotalCeiling,
        ),
      );
    }
  });
  try {
    return await completer.future;
  } finally {
    noProgressWatchdog?.cancel();
    totalCeiling.cancel();
    isolate.kill(priority: Isolate.immediate);
    responsePort.close();
    errorPort.close();
  }
}

/// Runs a folder-delete operation inside a background isolate.
///
/// [folderPath] הוא הנתיב המלא של התיקייה — ממנו נגזר שם ה-`source`
/// הייחודי שלפיו מזוהים ספרי התיקייה למחיקה. זיהוי לפי source (ולא לפי שם
/// קטגוריה) מונע פגיעה בתיקייה אחרת בעלת אותו basename.
/// Serialised through the same [DatabaseLibraryProvider.operationQueue].
///
/// [userBooksDbPath] — נתיב `user_books.db` (שם נמצאות התיקיות המותאמות).
/// [dbPath] — נתיב `seforim.db`. נדרש כי `FileSyncService` מצפה לשני repos.
///
/// [otherConfiguredFolderPaths] — נתיבי התיקיות שנשארות מוגדרות: ספר legacy
/// בתיקיית-בן מקוננת לא יימחק יחד עם תיקיית-האב.
Future<void> runDeleteFolderFromDbInIsolate({
  required String dbPath,
  required String userBooksDbPath,
  required String folderPath,
  List<String> otherConfiguredFolderPaths = const [],
}) {
  return DatabaseLibraryProvider.operationQueue.enqueue(() async {
    await QueryLoader.initialize();
    // Build payload on the main isolate so cacheSnapshot is evaluated here,
    // not lazily inside the worker closure.
    final payload = <String, Object?>{
      'queryCache': QueryLoader.cacheSnapshot,
      'dbPath': dbPath,
      'userBooksDbPath': userBooksDbPath,
      'folderPath': folderPath,
      'otherConfiguredFolderPaths': otherConfiguredFolderPaths,
    };
    // המחיקה כותבת אך ורק ל-user_books.db ופותחת את seforim.db read-only,
    // ולכן אין צורך לסגור את חיבור ה-RO הראשי.
    await _runWorkerIsolate(payload, isDelete: true);
  });
}

// ── worker entry points (top-level so they're transferable) ──────────────────

Future<Map<String, Object?>> _syncWorkerEntryPoint(
  Map<String, Object?> payload, {
  void Function()? onProgress,
}) async {
  final onlyFolderPath = payload['onlyFolderPath'] as String?;
  final rawFolders = (payload['customFolders'] as List)
      .cast<Map<String, dynamic>>();
  final customFolders = rawFolders.map(CustomFolder.fromJson).toList();
  final rawLibraries = payload['attachedLibraries'] as List?;
  final attachedLibraries = <AttachedLinkLibrary>[
    for (final raw in (rawLibraries ?? const []).cast<Map<String, Object?>>())
      (
        slug: raw['slug'] as String,
        path: raw['path'] as String,
        immutable: raw['immutable'] as bool,
        visible: raw['visible'] as bool,
      ),
  ];

  return _withWorkerSyncService(payload, (service) async {
    final result = await service.syncCustomFoldersWithInputs(
      customFolders: customFolders,
      onlyFolderPath: onlyFolderPath,
      attachedLibraries: attachedLibraries,
      skipSidecars: rawLibraries == null,
      rememberNewScanFailures: payload['rememberNewScanFailures'] as bool,
      onProgress: onProgress == null ? null : (_, _) => onProgress(),
    );
    return {
      'addedBooks': result.addedBooks,
      'updatedBooks': result.updatedBooks,
      'addedCategories': result.addedCategories,
      'skippedFiles': result.skippedFiles,
      'errors': result.errors,
      'durationMs': result.duration.inMilliseconds,
      'updatedBookIds': result.updatedBookIds,
    };
  });
}

Future<void> _deleteWorkerEntryPoint(Map<String, Object?> payload) async {
  final folderPath = payload['folderPath'] as String;
  final otherConfiguredFolderPaths =
      ((payload['otherConfiguredFolderPaths'] as List?) ?? const [])
          .cast<String>();

  await _withWorkerSyncService(
    payload,
    (service) => service.deleteFolderFromDatabase(
      folderPath,
      otherConfiguredFolderPaths: otherConfiguredFolderPaths,
    ),
  );
}

/// פותח ב-worker את שני המסדים, מריץ את [body] וסוגר אותם.
Future<T> _withWorkerSyncService<T>(
  Map<String, Object?> payload,
  Future<T> Function(FileSyncService service) body,
) async {
  QueryLoader.seedCache(
    (payload['queryCache'] as Map).cast<String, Map<String, String>>(),
  );

  // הכתיבה היא רק ל-user_books.db. seforim.db נפתח read-only כדי לא להפוך
  // אותו ל-WAL ולא להריץ עליו DDL (CREATE TABLE) שמזהם את ה-DB הרשמי.
  final database = MyDatabase.withPath(
    payload['dbPath'] as String,
    readOnly: true,
  );
  final repository = SeforimRepository(database);
  await repository.ensureInitialized();

  final userBooksDatabase = MyDatabase.withPath(
    payload['userBooksDbPath'] as String,
  );
  final userBooksRepository = SeforimRepository(userBooksDatabase);
  await userBooksRepository.ensureInitialized();
  // השורות החדשות נדחסות במילון של הספרייה, אם יש בה כזה.
  final lineWriter = LineContentWriter(await database.database);
  userBooksRepository.lineContentWriter = lineWriter;

  final service = FileSyncService.createForWorker(
    repository,
    userBooksRepository: userBooksRepository,
  );

  try {
    return await body(service);
  } finally {
    lineWriter.dispose();
    database.close();
    userBooksDatabase.close();
  }
}
