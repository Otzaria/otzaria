import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';

import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/migration/sync/background_db_sync_worker.dart';
import 'package:otzaria/migration/sync/background_sync_initializer.dart';
import 'package:otzaria/migration/sync/file_sync_service.dart'
    show FileSyncResult;
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/user_content_import/services/user_import_library.dart';

part 'custom_folders_event.dart';
part 'custom_folders_state.dart';

typedef LoadCustomFoldersFn = List<CustomFolder> Function();
typedef SaveCustomFoldersFn = Future<void> Function(List<CustomFolder> folders);
typedef SyncCustomFoldersFn = Future<FileSyncResult> Function(
  List<CustomFolder> folders, {
  String? onlyFolderPath,
});
typedef DeleteCustomFolderFromDbFn = Future<void> Function(CustomFolder folder);

class CustomFoldersBloc extends Bloc<CustomFoldersEvent, CustomFoldersState> {
  static int _lastUiScanRequestId = 0;

  /// מזהה שלילי, נפרד ממזהי התוספים ובקשות האינדוקס.
  static int nextUiScanRequestId() => --_lastUiScanRequestId;

  int _fullScansInProgress = 0;

  /// האם אחת הסריקות הפעילות סורקת את כל התיקיות האישיות.
  bool get isScanningAllFolders => _fullScansInProgress > 0;

  // תלות צרה במקום LibraryBloc מלא — בנייתו מאתחלת את כל ספקי הספרייה,
  // מה שמכביד על בדיקות ומרחיב את משטח התלויות שלא לצורך.
  final void Function(LibraryEvent event) _addLibraryEvent;
  final LoadCustomFoldersFn? _loadFoldersOverride;
  final SaveCustomFoldersFn? _saveFoldersOverride;
  final SyncCustomFoldersFn? _syncFoldersOverride;
  final DeleteCustomFolderFromDbFn? _deleteFolderFromDbOverride;
  final Object _userContentChangeSource = Object();
  StreamSubscription<Object?>? _userImportChangesSubscription;

  CustomFoldersBloc({
    required this._addLibraryEvent,
    LoadCustomFoldersFn? loadFolders,
    SaveCustomFoldersFn? saveFolders,
    SyncCustomFoldersFn? syncFolders,
    DeleteCustomFolderFromDbFn? deleteFolderFromDb,
  }) : _loadFoldersOverride = loadFolders,
       _saveFoldersOverride = saveFolders,
       _syncFoldersOverride = syncFolders,
       _deleteFolderFromDbOverride = deleteFolderFromDb,
       super(const CustomFoldersState()) {
    on<LoadCustomFolders>(_onLoad);
    on<AddCustomFolder>(_onAdd);
    on<RemoveCustomFolder>(_onRemove);
    on<ToggleAddToDatabase>(_onToggleAddToDatabase);
    on<SetFolderMergeMode>(_onSetFolderMergeMode);
    on<SetFolderHidden>(_onSetFolderHidden);
    on<RescanCustomFolders>(_onRescan);
    on<ImportUserContentFiles>(_onImportUserFiles);
    on<ClearUserContent>(_onClearUserContent);
    on<LoadUserImportFiles>(_onLoadUserImportFiles);
    on<SetUserImportFileEnabled>(_onSetUserImportFileEnabled);
    on<RemoveUserImportFile>(_onRemoveUserImportFile);
  }

  @override
  Future<void> close() {
    final closing = super.close();
    final subscription = _userImportChangesSubscription;
    _userImportChangesSubscription = null;
    if (subscription == null) return closing;
    return Future.wait<void>([closing, subscription.cancel()]);
  }

  void _onLoad(LoadCustomFolders event, Emitter<CustomFoldersState> emit) {
    emit(state.copyWith(folders: _loadFolders()));
  }

  /// רענון הספרייה בעקבות סריקת תיקיות אישיות שהסתיימה, בדילוג על prune
  /// מיותר. רק סריקה שכיסתה את כל התיקיות מייתרת את סנכרון הרקע של הסשן —
  /// סריקה ממוקדת (תיקייה אחת) לא מכסה תיקיות אחרות וקובצי links.
  void _refreshLibraryAfterScan(
    Set<String> changedBookKeys, {
    bool coversAllFolders = false,
    Set<int> requestIds = const {},
  }) {
    if (coversAllFolders) {
      BackgroundSyncInitializer.markCustomFoldersSyncedThisSession();
    }
    _addLibraryEvent(
      RefreshLibrary(
        changedBookKeys: changedBookKeys,
        source: RefreshSource.customFoldersScan,
        requestIds: requestIds,
      ),
    );
  }

  Future<void> _onAdd(
    AddCustomFolder event,
    Emitter<CustomFoldersState> emit,
  ) async {
    final currentFolders = _loadFolders();
    final newFolders = CustomFoldersManager.addFolder(
      currentFolders,
      event.path,
    );
    await _saveFolders(newFolders);
    emit(
      state.copyWith(
        folders: newFolders,
        isSyncing: true,
        activePath: event.path,
        message: null,
        error: null,
      ),
    );

    try {
      final repository = await UserBooksDatabaseHolder.instance.repository;
      final folderName = event.path.split(RegExp(r'[/\\]')).last;
      final result = await DatabaseLibraryProvider.instance
          .scanAndAddExternalBooksFromFolder(
            event.path,
            folderName,
            repository,
          );

      if (result.isSuccess) {
        _refreshLibraryAfterScan({
          for (final id in result.updatedBookIds) BookIdentity.userBookKey(id),
        });
        if (result.hasPartialFailure) {
          final failedMsg = result.failedDetails.isNotEmpty
              ? SettingsMessages.errorLines([
                  for (final (title, reason) in result.failedDetails)
                    '"$title": $reason',
                ])
              : SettingsMessages.customFolderFailedCount(result.failedBooks);
          emit(
            state.copyWith(
              isSyncing: false,
              error: [
                SettingsMessages.customFolderBooksChanged(
                  result.addedBooks,
                  result.updatedBooks,
                ),
                if (failedMsg.isNotEmpty) failedMsg,
              ].join('\n'),
            ),
          );
        } else {
          emit(
            state.copyWith(
              isSyncing: false,
              message: result.hasChanges
                  ? SettingsMessages.customFolderBooksChanged(
                      result.addedBooks,
                      result.updatedBooks,
                    )
                  : SettingsMessages.customFolderAddedNoNewBooks,
            ),
          );
        }
      } else {
        emit(
          state.copyWith(
            isSyncing: false,
            error: 'שגיאת סריקה: ${result.fatalError}',
          ),
        );
      }
    } catch (e) {
      emit(state.copyWith(isSyncing: false, error: 'שגיאה בסריקת התיקייה: $e'));
    }
  }

  Future<void> _onRemove(
    RemoveCustomFolder event,
    Emitter<CustomFoldersState> emit,
  ) async {
    try {
      final currentFolders = _loadFolders();
      final newFolders = CustomFoldersManager.removeFolder(
        currentFolders,
        event.folder.path,
      );
      await _saveFolders(newFolders);
      emit(state.copyWith(folders: newFolders, message: null, error: null));

      if (event.deleteFromDb) {
        emit(state.copyWith(isSyncing: true, message: null, error: null));
        await _deleteFolderFromDb(event.folder);
        emit(
          state.copyWith(
            isSyncing: false,
            message: SettingsMessages.customFolderRemovedWithBooks,
          ),
        );
      } else {
        emit(
          state.copyWith(
            message: SettingsMessages.customFolderRemovedKeptBooks,
          ),
        );
      }
      _addLibraryEvent(RefreshLibrary());
      event.completer?.complete(null);
    } catch (e) {
      final error = 'שגיאה בהסרת הספרים מהתוכנה: $e';
      emit(state.copyWith(isSyncing: false, error: error));
      event.completer?.complete(error);
    }
  }

  /// שינוי מיקום התיקייה בעץ בלבד — הספרים כבר ב-DB, לכן רק בונים מחדש
  /// את הספרייה ולא סורקים את הדיסק.
  Future<void> _onSetFolderMergeMode(
    SetFolderMergeMode event,
    Emitter<CustomFoldersState> emit,
  ) async {
    final newFolders = CustomFoldersManager.updateFolderMergeSetting(
      _loadFolders(),
      event.folder.path,
      event.value,
    );
    await _saveFolders(newFolders);
    emit(state.copyWith(folders: newFolders, message: null, error: null));
    _addLibraryEvent(
      const RefreshLibrary(source: RefreshSource.customFoldersScan),
    );
  }

  /// כמו שינוי מיקום — הספרים כבר ב-DB, רק העץ נבנה מחדש.
  Future<void> _onSetFolderHidden(
    SetFolderHidden event,
    Emitter<CustomFoldersState> emit,
  ) async {
    final newFolders = CustomFoldersManager.updateFolderHiddenSetting(
      _loadFolders(),
      event.folder.path,
      event.hidden,
    );
    await _saveFolders(newFolders);
    emit(state.copyWith(folders: newFolders, message: null, error: null));
    _addLibraryEvent(
      const RefreshLibrary(source: RefreshSource.customFoldersScan),
    );
  }

  Future<void> _onToggleAddToDatabase(
    ToggleAddToDatabase event,
    Emitter<CustomFoldersState> emit,
  ) async {
    final currentFolders = _loadFolders();
    final newFolders = CustomFoldersManager.updateFolderDbSetting(
      currentFolders,
      event.folder.path,
      event.value,
    );
    await _saveFolders(newFolders);
    emit(
      state.copyWith(
        folders: newFolders,
        isSyncing: true,
        activePath: event.folder.path,
        message: null,
        error: null,
      ),
    );

    try {
      // סריקה ממוקדת לתיקייה שהוחלפה בלבד — שינוי תיקייה אחת לא צריך לסרוק
      // מחדש את כל התיקיות ולהריץ prune מלא על כל הספרים האישיים.
      final result = await _syncCustomFolders(
        newFolders,
        onlyFolderPath: event.folder.path,
      );
      final hasErrors = result.errors.isNotEmpty;
      if (!event.value) {
        emit(
          state.copyWith(
            isSyncing: false,
            message: hasErrors
                ? null
                : SettingsMessages.customFolderContentRescanned,
            error: hasErrors
                ? SettingsMessages.customFolderScanErrors(result.errors)
                : null,
          ),
        );
      } else {
        final hasChanges = result.addedBooks > 0 || result.updatedBooks > 0;
        emit(
          state.copyWith(
            isSyncing: false,
            message: !hasErrors && hasChanges
                ? SettingsMessages.customFolderScanDone(
                    result.addedBooks,
                    result.updatedBooks,
                  )
                : null,
            error: hasErrors
                ? SettingsMessages.customFolderScanErrors(result.errors)
                : null,
          ),
        );
      }
      _refreshLibraryAfterScan({
        for (final id in result.updatedBookIds) BookIdentity.userBookKey(id),
      });
    } catch (e, stackTrace) {
      debugPrint('⚠️ [CustomFoldersBloc] סנכרון תיקייה נכשל: $e\n$stackTrace');
      emit(
        state.copyWith(
          isSyncing: false,
          error: SettingsMessages.customFolderSyncFailed,
        ),
      );
    }
  }

  Future<void> _onRescan(
    RescanCustomFolders event,
    Emitter<CustomFoldersState> emit,
  ) async {
    final currentFolders = _loadFolders();
    final onlyFolderPath =
        event.onlyFolderPath ??
        _folderContaining(currentFolders, event.folderOfFile);
    emit(
      state.copyWith(
        folders: currentFolders,
        isSyncing: true,
        message: null,
        error: null,
        completedScan: null,
      ),
    );
    if (onlyFolderPath == null) _fullScansInProgress++;
    try {
      // בלי תיקיות אין מה לסרוק, והסנכרון פותח שני מסדים ומעכב את הרענון.
      final skipSync = currentFolders.isEmpty;
      final result = skipSync
          ? const FileSyncResult()
          : await _syncCustomFolders(
              currentFolders,
              onlyFolderPath: onlyFolderPath,
            );
      final hasChanges = result.addedBooks > 0 || result.updatedBooks > 0;
      final hasErrors = result.errors.isNotEmpty;
      final message = !hasErrors && hasChanges
          ? SettingsMessages.customFolderScanDone(
              result.addedBooks,
              result.updatedBooks,
            )
          : !hasErrors && event.showNoChangesMessage
          ? SettingsMessages.customFolderScanNoNewBooks
          : null;
      // הרענון נשלח לפני דיווח התוצאה, כדי שקורא שמחכה ל-completedScan לא
      // יראה "הסתיים" לפני ש-RefreshLibrary בכלל נכנס לתור.
      _refreshLibraryAfterScan(
        {
          for (final id in result.updatedBookIds) BookIdentity.userBookKey(id),
        },
        // כשל חלקי לא מסומן כהשלמה — סנכרון הרקע יקבל הזדמנות לנסות שוב.
        coversAllFolders:
            !skipSync && onlyFolderPath == null && result.errors.isEmpty,
        requestIds: event.requestId == null ? const {} : {event.requestId!},
      );
      emit(
        state.copyWith(
          isSyncing: false,
          message: message,
          error: hasErrors && event.requestId == null
              ? SettingsMessages.customFolderScanErrors(result.errors)
              : null,
          completedScan: event.requestId == null
              ? null
              : CustomFoldersScanOutcome(
                  requestId: event.requestId!,
                  addedBooks: result.addedBooks,
                  updatedBooks: result.updatedBooks,
                  errors: result.errors,
                ),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint('⚠️ [CustomFoldersBloc] סריקת תיקיות נכשלה: $e\n$stackTrace');
      emit(
        state.copyWith(
          isSyncing: false,
          error: event.requestId == null
              ? SettingsMessages.customFolderSyncFailed
              : null,
          completedScan: event.requestId == null
              ? null
              : CustomFoldersScanOutcome(
                  requestId: event.requestId!,
                  failureMessage: '$e',
                ),
        ),
      );
    } finally {
      if (onlyFolderPath == null) _fullScansInProgress--;
    }
  }

  /// מייבא דורות וקישורים מקבצים שהמשתמש בחר — לצמיתות, בדריסה מצטברת. מנקה
  /// את מטמוני הדור כדי שהשינוי ייכנס לתוקף מיד.
  Future<void> _onImportUserFiles(
    ImportUserContentFiles event,
    Emitter<CustomFoldersState> emit,
  ) async {
    if (event.paths.isEmpty) return;
    emit(state.copyWith(isSyncing: true, message: null, error: null));
    try {
      final userDb =
          (await UserBooksDatabaseHolder.instance.repository).database;
      final library = UserImportLibrary(
        userDb,
        changeSource: _userContentChangeSource,
      );
      // הקבצים נשמרים בספרייה ואז הנתונים נבנים מחדש מכל הפעילים, כדי
      // שהמשתמש יוכל לנהל אותם אחר כך (השהיה/ייצוא/מחיקה).
      final outcome = await library.addFiles(event.paths);
      final r = outcome.added;
      final importFiles = await library.list();
      // ⚠️ תמיד, גם כשיובא אפס: הבנייה מחדש כתבה את הטבלאות, ומטמון ישן היה
      // מציג דורות ומפרשים שכבר אינם במסד.
      _invalidateUserContentCaches();
      final imp = (
        generations: r.generationsApplied,
        links: r.linksApplied,
        headings: r.headingsApplied,
        versions: r.versionsApplied,
        errors: outcome.allErrors,
      );
      emit(
        state.copyWith(
          isSyncing: false,
          importFiles: importFiles,
          hasUserContent: await library.hasContent(),
          message:
              _importSummary(imp) ??
              (imp.errors.isEmpty
                  ? 'לא נמצאו נתונים לייבוא בקבצים שנבחרו.'
                  : null),
          error: _importErrorText(imp),
        ),
      );
    } catch (e) {
      emit(state.copyWith(isSyncing: false, error: 'שגיאה בייבוא הקבצים: $e'));
    }
  }

  /// טוען את רשימת קובצי הייבוא השמורים, לתצוגה במסך ההגדרות.
  Future<void> _onLoadUserImportFiles(
    LoadUserImportFiles event,
    Emitter<CustomFoldersState> emit,
  ) async {
    if (!isClosed) {
      _userImportChangesSubscription ??= UserImportLibrary.changes.listen(
        (source) {
          if (!isClosed && !identical(source, _userContentChangeSource)) {
            add(const LoadUserImportFiles());
          }
        },
      );
    }
    try {
      final userDb =
          (await UserBooksDatabaseHolder.instance.repository).database;
      final library = UserImportLibrary(userDb);
      emit(
        state.copyWith(
          importFiles: await library.list(),
          hasUserContent: await library.hasContent(),
        ),
      );
    } catch (e) {
      emit(state.copyWith(error: 'טעינת רשימת קובצי הייבוא נכשלה: $e'));
    }
  }

  /// תוכן קובץ ייבוא לייצוא. שאילתה ולא אירוע: התוצאה נכתבת לקובץ שהמשתמש
  /// בוחר, ואינה חלק ממצב המסך.
  Future<String?> importFileContent(int id) async {
    final userDb = (await UserBooksDatabaseHolder.instance.repository).database;
    return UserImportLibrary(userDb).contentOf(id);
  }

  /// משהה/מחזיר קובץ ייבוא ובונה מחדש את נתוני-המשתמש.
  Future<void> _onSetUserImportFileEnabled(
    SetUserImportFileEnabled event,
    Emitter<CustomFoldersState> emit,
  ) => _applyLibraryChange(
    emit,
    (library) => library.setEnabled(event.id, event.enabled),
    successMessage: event.enabled
        ? 'הקובץ הוחזר לשימוש.'
        : 'הקובץ הושהה — הנתונים שלו אינם מוצגים כעת.',
    failurePrefix: event.enabled ? 'החזרת הקובץ נכשלה' : 'השהיית הקובץ נכשלה',
  );

  /// מסיר קובץ ייבוא בודד ובונה מחדש בלעדיו.
  Future<void> _onRemoveUserImportFile(
    RemoveUserImportFile event,
    Emitter<CustomFoldersState> emit,
  ) => _applyLibraryChange(
    emit,
    (library) => library.remove(event.id),
    successMessage: 'הקובץ והנתונים שהגיעו ממנו נמחקו.',
    failurePrefix: 'מחיקת הקובץ נכשלה',
  );

  /// המסלול המשותף לכל שינוי בספרייה: מפעיל את הפעולה, מרענן את הרשימה
  /// ומנקה את המטמונים כדי שהתצוגה תתעדכן מיד.
  Future<void> _applyLibraryChange(
    Emitter<CustomFoldersState> emit,
    Future<UserImportLibraryResult> Function(UserImportLibrary) action, {
    required String successMessage,
    required String failurePrefix,
  }) async {
    emit(state.copyWith(isSyncing: true, message: null, error: null));
    try {
      final userDb =
          (await UserBooksDatabaseHolder.instance.repository).database;
      final library = UserImportLibrary(
        userDb,
        changeSource: _userContentChangeSource,
      );
      final outcome = await action(library);
      _invalidateUserContentCaches();
      emit(
        state.copyWith(
          isSyncing: false,
          importFiles: await library.list(),
          hasUserContent: await library.hasContent(),
          message: outcome.ok ? successMessage : null,
          error: outcome.ok
              ? (outcome.skipped.isEmpty
                    ? null
                    : 'קבצים שלא נקלטו:\n${outcome.skipped.take(10).join('\n')}')
              : '$failurePrefix:\n${outcome.allErrors.take(10).join('\n')}',
        ),
      );
    } catch (e) {
      emit(state.copyWith(isSyncing: false, error: '$failurePrefix: $e'));
    }
  }

  /// נתוני-המשתמש מוזנים לכמה מטמונים; בנייה מחדש מחייבת לפנות את כולם.
  void _invalidateUserContentCaches() {
    GenerationCache.instance.clear();
    CommentaryService.clearEraCache();
    TargetLineLinksService.instance.clearCache();
    _addLibraryEvent(const RefreshLibrary(userContentChanged: true));
  }

  /// מוחק את כל הדורות והקישורים המיובאים ומנקה את מטמוני הדור. מרוקן גם את
  /// ספריית הקבצים — אחרת הקבצים היו נשארים ומחזירים את הנתונים בבנייה הבאה.
  Future<void> _onClearUserContent(
    ClearUserContent event,
    Emitter<CustomFoldersState> emit,
  ) => _applyLibraryChange(
    emit,
    (library) => library.removeAll(),
    successMessage: 'הנתונים המיובאים נמחקו.',
    failurePrefix: 'שגיאה במחיקת הנתונים',
  );

  /// תקציר ייבוא להודעה, או null אם לא יובא דבר.
  String? _importSummary(
    ({
      int generations,
      int links,
      int headings,
      int versions,
      List<String> errors,
    })
    imp,
  ) {
    final parts = <String>[];
    if (imp.generations > 0) parts.add('${imp.generations} דורות');
    if (imp.links > 0) parts.add('${imp.links} קישורים');
    if (imp.headings > 0) parts.add('כותרות ל-${imp.headings} ספרים');
    if (imp.versions > 0) parts.add('${imp.versions} גרסאות');
    return parts.isEmpty ? null : 'יובאו ${parts.join(' ו-')}';
  }

  String? _importErrorText(
    ({
      int generations,
      int links,
      int headings,
      int versions,
      List<String> errors,
    })
    imp,
  ) {
    if (imp.errors.isEmpty) return null;
    return 'שגיאות בייבוא הקבצים:\n${SettingsMessages.errorLines(imp.errors)}';
  }

  static String? _folderContaining(List<CustomFolder> folders, String? file) {
    if (file == null) return null;
    final normalizedFile = CustomFolderSource.normalizePath(file);
    final matches = folders
        .map((folder) => folder.path)
        .where(
          (folder) => p.isWithin(
            CustomFolderSource.normalizePath(folder),
            normalizedFile,
          ),
        )
        .take(2)
        .toList();
    // תיקיות מקוננות יכולות לייצר רשומות שונות לאותו קובץ.
    return matches.length == 1 ? matches.single : null;
  }

  List<CustomFolder> _loadFolders() {
    final override = _loadFoldersOverride;
    if (override != null) {
      return override();
    }

    final jsonString = Settings.getValue<String>(
      SettingsRepository.keyCustomFolders,
    );
    return CustomFoldersManager.loadFolders(jsonString);
  }

  Future<FileSyncResult> _syncCustomFolders(
    List<CustomFolder> folders, {
    String? onlyFolderPath,
  }) {
    final override = _syncFoldersOverride;
    if (override != null) {
      return override(folders, onlyFolderPath: onlyFolderPath);
    }

    return _runSync(folders, onlyFolderPath: onlyFolderPath);
  }

  Future<void> _deleteFolderFromDb(CustomFolder folder) {
    final override = _deleteFolderFromDbOverride;
    if (override != null) {
      return override(folder);
    }

    return _deleteFromDatabase(folder);
  }

  Future<FileSyncResult> _runSync(
    List<CustomFolder> folders, {
    String? onlyFolderPath,
  }) async {
    final sqliteProvider = SqliteDataProvider.instance;
    if (!sqliteProvider.isInitialized) await sqliteProvider.initialize();
    if (!sqliteProvider.isInitialized) throw Exception('מסד הנתונים לא זמין');

    final dbPath = sqliteProvider.dbPath;
    final libraryPath = Settings.getValue<String>(
      SettingsRepository.keyLibraryPath,
    );
    if (libraryPath == null || libraryPath.isEmpty) {
      throw Exception('נתיב הספרייה לא מוגדר');
    }

    final userBooksDbPath = await UserBooksDatabaseHolder.resolveDbPath();

    // הסנכרון כותב אך ורק ל-user_books.db ופותח את seforim.db read-only,
    // ולכן אין צורך לסגור את חיבור ה-RO הראשי.
    return await runCustomFoldersDbSyncInIsolate(
      dbPath: dbPath,
      userBooksDbPath: userBooksDbPath,
      customFolders: folders,
      onlyFolderPath: onlyFolderPath,
    );
  }

  Future<void> _deleteFromDatabase(CustomFolder folder) async {
    final sqliteProvider = SqliteDataProvider.instance;
    if (!sqliteProvider.isInitialized) await sqliteProvider.initialize();

    final userBooksDbPath = await UserBooksDatabaseHolder.resolveDbPath();

    // הזיהוי הוא לפי נתיב התיקייה (שם ה-source הייחודי), לא לפי שם
    // הקטגוריה — כך הסרת תיקייה לא תפגע בספרי תיקייה אחרת בעלת אותו
    // basename שממוזגת לאותה קטגוריה.
    // המחיקה כותבת רק ל-user_books.db, ולכן חיבור ה-RO ל-seforim.db נשאר פתוח.
    // ההגדרות כבר נשמרו בלי התיקייה — _loadFolders מחזיר את הנשארות, כדי
    // שספרי legacy של תיקיית-בן מקוננת לא יימחקו עם האב.
    await runDeleteFolderFromDbInIsolate(
      dbPath: sqliteProvider.dbPath,
      userBooksDbPath: userBooksDbPath,
      folderPath: folder.path,
      otherConfiguredFolderPaths: [
        for (final other in _loadFolders())
          if (other.path != folder.path) other.path,
      ],
    );
  }

  Future<void> _saveFolders(List<CustomFolder> folders) async {
    final override = _saveFoldersOverride;
    if (override != null) {
      await override(folders);
      return;
    }

    await Settings.setValue(
      SettingsRepository.keyCustomFolders,
      CustomFoldersManager.saveFolders(folders),
    );
  }
}
