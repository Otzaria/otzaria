part of '../main.dart';

// Native device-info handlers may block the platform thread (including macOS).
// Never invoke them before reveal, even if revealing the window is slow.
Future<void> _runDeferredOsVersion() async {
  await _mainWindowRevealedCompleter.future;
  await warmUpOsVersion();
}

/// מעברי הפוקוס שקדמו לפתיחת טופס הדיווח — לתקלות "אי אפשר להקליד".
Future<void> _runDeferredInputFocusHistory() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ההיסטוריה לא תירשם כלל.
  }
  InputFocusDiagnostics.instance.install();
}

/// ההקשר שדוח על קריסה או תקיעה של ההפעלה הזו יצרף בהפעלה הבאה.
Future<void> _runDeferredSessionContextSnapshot() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ההקשר לא יישמר כלל.
  }
  try {
    await SessionContextSnapshot.instance.start();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Session context', error, stackTrace);
  }
}

// דגימות המגמה כוללות קריאות FFI, ולכן ממתינים לחשיפה גם בעלייה איטית.
Future<void> _runDeferredMemoryTrend() async {
  await _mainWindowRevealedCompleter.future;
  try {
    MemoryTrend.instance.start();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Memory trend', error, stackTrace);
  }
}

/// מחמם WebView ברקע אחרי חשיפת האפליקציה, ב-Windows וב-Android.
Future<void> _runDeferredWebViewPrewarm() async {
  if (!WebViewEnvironmentHolder.supportsPrewarm) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת החימום לא ירוץ כלל.
  }
  try {
    await WebViewEnvironmentHolder.prewarm(
      hasEnabledPlugin: PluginRegistryRepository().hasEnabledPlugin,
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('WebView prewarm', error, stackTrace);
  }
}

Future<void> _runDeferredSqliteMemoryObserver() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת המשקיף לא יירשם כלל.
  }
  WidgetsBinding.instance.addObserver(SqliteMemoryPressureObserver());
}

Future<void> _runDeferredNotificationService() async {
  await _initializeTimeZonesOnly();

  // קריאת אירועי התוספים נוגעת ב-SQLite סינכרוני; אין לעקוף את החשיפה.
  await _mainWindowRevealedCompleter.future;

  try {
    // הבעלים מאתחל את התוסף רק אם יש מה לתזמן או לבטל, ומאריך את החלון.
    await CalendarAlertsOwner.instance.restoreIfNeeded();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Notification service', error, stackTrace);
  }
}

Future<void> _runDeferredErrorReportFlush() async {
  // נעילת ה-VFS של SQLite משותפת גם ל-isolates ב-Windows.
  await _mainWindowRevealedCompleter.future;
  try {
    // המופע הארוך-טווח: רץ עם Timer.periodic של 5 דקות, מחזיק http.Client
    // עם connection pool שעלול לתקוע את היציאה ב-Windows admin install.
    // רק המופע הזה נרשם ב-HttpClientRegistry; מופעים קצרי-טווח אחרים שנוצרים
    // לפי דרישה (בדיאלוגים/הגדרות) אינם נרשמים כדי למנוע memory leak.
    final reportService = DirectErrorReportService();
    HttpClientRegistry.register(reportService.closeHttpClient);
    await reportService.startAutomaticFlush();
    // תור דיווחי התוספים משתמש ב-client סטטי שכבר רשום ב-HttpClientRegistry.
    await PluginReportService().startAutomaticFlush();
    await AppReportService().startAutomaticFlush();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Direct error report queue',
      error,
      stackTrace,
    );
  }
}

Future<void> _runDeferredPdfrxCacheInit() async {
  try {
    final cacheDir = await getTemporaryDirectory();
    Pdfrx.cacheDirectoryPath = cacheDir.path;
    debugPrint('Pdfrx cache directory set to: ${cacheDir.path}');
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Pdfrx cache directory', error, stackTrace);
  }
}

Future<void> _runDeferredAutoBackup() async {
  // קריאות SQLite וקידוד ה-JSON רצים ב-main isolate ומתחרים בפריים הראשון.
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הגיבוי לא ירוץ כלל.
  }
  try {
    if (await BackupService.shouldPerformAutoBackup()) {
      await BackupService.performAutoBackup();
    }
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Automatic backup', error, stackTrace);
  }
}

/// אזהרות על שורש הנתונים: חסום לכתיבה, או מסדים אישיים שנמחקו. ממתינה
/// לחשיפת החלון — דיאלוג לפניה אינו מוצג כי עדיין אין Navigator.
Future<void> _runDeferredDataRootWritabilityWarning() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 15),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אם ה-Navigator עדיין חסר, ההצגה תדולג בשקט.
  }
  await DataRootWritabilityWarning.showIfNeeded();
  try {
    await PersonalDataMissingWarning.showIfNeeded();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Personal data warning', error, stackTrace);
  }
}

/// עותק נייד שקיצור הדרך של המחשב הזה שייך לו: אחרי העברת התיקייה או עדכון
/// התוכנה, הקיצור מתעדכן כאן.
Future<void> _runDeferredPortableShortcut() async {
  final shortcut = PortableHostShortcut.forCurrentProcess();
  if (shortcut == null) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הקיצור לא יתעדכן.
  }
  try {
    if (await shortcut.isAvailable()) await shortcut.refreshIfNeeded();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Portable shortcut', error, stackTrace);
  }
}

/// זיהוי קריסה של ההפעלה הקודמת ופתיחת נעילת ההפעלה הנוכחית. הנעילה נכתבת
/// רק אחרי החשיפה, כדי לא להוסיף קריאת לוג למסלול העלייה; תהליך שמת לפניה
/// מזוהה מנעילת העלייה שה-runner כותב (`crash_record.cpp`).
Future<void> _runDeferredCrashCheck() async {
  if (!AppCrashSession.isSupported) {
    _markCrashScanDone();
    return;
  }
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת הנעילה לא תיכתב כלל.
  }
  try {
    final candidate = await AppCrashSession.detectAndStartSession(
      version: ErrorLogFile.appVersion,
    ).whenComplete(_markCrashScanDone);
    if (candidate == null) return;
    await CrashReportFlow(
      showPrompt: showCrashPromptOnNavigator,
      collector: AppReportCollector(
        includeCurrentContext: false,
        previousRunContext: () => SessionContextSnapshot.instance.previousFor(
          candidate.previousSession,
        ),
      ),
    ).handle(candidate);
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Crash report check', error, stackTrace);
  }
}

Future<void> _runDeferredAndroidHangMonitor() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {},
    );
    await AndroidHangMonitor().start();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Hang monitor', error, stackTrace);
  }
}

/// ANR של הפעלה קודמת באנדרואיד, מ-ApplicationExitInfo של המערכת.
Future<void> _runDeferredAnrCheck() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת ה-ANR לא ידווח כלל.
  }
  try {
    if (CrashReportFlow.currentMode() == AppCrashReportMode.never) return;
    final anr = await AndroidAnrSource().takeNewAnr();
    if (anr == null) return;
    await CrashReportFlow(
      showPrompt: showCrashPromptOnNavigator,
      collector: AppReportCollector(includeCurrentContext: false),
    ).handle(
      CrashCandidate.hang(
        signature: anr.signature,
        details: anr.details,
        occurredInPreviousRun: true,
      ),
    );
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('ANR report check', error, stackTrace);
  }
}

Future<void> _runDeferredPluginSafeMode(Future<void> previousDecision) async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // טעינת התוספים אינה תלויה בהצלחת חשיפת החלון.
  }
  try {
    await previousDecision;
    await _timedPhase(
      'pluginSafeMode',
      () => PluginSafeMode.initializeSession(
        onError: (error, stackTrace) => _logNonFatalInitializationError(
          'Plugin safe mode',
          error,
          stackTrace,
        ),
      ),
    );
  } catch (error, stackTrace) {
    PluginSafeMode.active.value = true;
    _logNonFatalInitializationError('Plugin safe mode', error, stackTrace);
  }
}

/// Clears the startup crash count once the app has run stably, and explains
/// a safe mode that was entered because of it.
Future<void> _runDeferredStartupStability() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // Continue anyway, or a slow reveal would count as a crash.
  }
  try {
    await PluginSafeMode.ready;
    if (PluginSafeMode.enteredAfterCrashes) {
      final context = navigatorKey.currentContext;
      // Not awaited: a dialog left open must not keep the run from counting
      // as stable.
      if (context != null && context.mounted) {
        unawaited(showSafeModeAfterCrashesDialog(context));
      }
    }
    // Mobile has no window close event; leaving the app shows it ran fine.
    final lifecycle = AppLifecycleListener(
      onPause: () => unawaited(StartupCrashCounter.markStable()),
    );
    await Future<void>.delayed(StartupCrashCounter.stableAfter);
    lifecycle.dispose();
    await StartupCrashCounter.markStable();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Startup stability', error, stackTrace);
  }
}

/// "מה חדש בספרים" שממתין מעדכון קודם (גם מהמעדכן הלא-מקוון), וניסיון חוזר
/// להערות שעוד לא פורסמו.
Future<void> _runDeferredLibraryChangesNotes() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — בלי Navigator ההערות פשוט נשארות לפעם הבאה.
  }
  try {
    await LibraryChangesNotes.instance.onStartup();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Library changes notes', error, stackTrace);
  }
}

/// סריקת תיקיות המסדים ובדיקת המסדים המצורפים (קובץ שנעלם, שהשתנה או
/// שנוסף). שינוי משודר ל-AttachedLibrariesBloc, שמרענן את עץ הספרייה.
Future<void> _runDeferredAttachedLibraries() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת מסדים חדשים לא ייקלטו עד סריקה ידנית.
  }
  try {
    await AttachedLibrariesRepository.instance.recoverInterruptedUpdates();
    await AttachedLibrariesRepository.instance.rescan();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Attached libraries scan',
      error,
      stackTrace,
    );
  }
  // ללא await: בנייה ארוכה (או מושהית) אינה חוסמת את עדכוני המסדים וההאזנה.
  // המשך אוטומטי של בנייה שנקטעה — רק כאן, בהפעלה, ולא באירועי שינוי.
  unawaited(_syncExternalLinkIndex(autoResume: true));
  unawaited(_runDeferredAttachedLibraryUpdates());
  AttachedLibrariesRepository.instance.changes.listen(
    (_) => unawaited(_syncExternalLinkIndex()),
  );
}

Future<void> _runDeferredCapabilitiesWrite() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — אחרת המעדכן הלא-מקוון לא יראה את היכולות.
  }
  try {
    await OtzariaCapabilities.writeForCurrentProcess();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('Capabilities file', error, stackTrace);
  }
}

/// Runs after the attached-library scan so every pinned source is known. The
/// service itself applies the official gates (offline, updates, cadence).
Future<void> _runDeferredAttachedLibraryUpdates() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 20),
    );
  } on TimeoutException {
    // Continue anyway, or the check never runs.
  }
  final updates = AttachedLibraryUpdateService.instance;
  try {
    // חבילה במיקום האיסוף מותקנת גם במצב לא מקוון — אין בה פנייה לרשת.
    final dropped = await updates.importDroppedPackages();
    for (final MapEntry(key: entry, value: result) in dropped.entries) {
      if (result == OfficialPackageResult.installed) {
        UiSnack.show(
          SettingsMessages.officialLibraryInstalled(entry.displayName),
        );
      } else if (result != OfficialPackageResult.alreadyInstalled) {
        UiSnack.showError(
          SettingsMessages.droppedOfficialPackageRejected(
            entry.offlinePackageName!,
            AttachedLibrariesBloc.packageMessage(result),
          ),
        );
      }
    }
    await updates.adoptManualCopies();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Official library packages',
      error,
      stackTrace,
    );
  }
  try {
    await updates.runScheduledCheck();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Attached library updates',
      error,
      stackTrace,
    );
  }
}

/// אינדקס הקישורים ההפוכים של מסדים מצורפים (cache.db) — נבנה רק למסד שהשתנה.
Future<void> _syncExternalLinkIndex({bool autoResume = false}) async {
  try {
    await ExternalLinkRepository.instance.sync(autoResume: autoResume);
  } catch (error, stackTrace) {
    _logNonFatalInitializationError('External link index', error, stackTrace);
  }
}

Future<void> _runDeferredProtocolRegistration() async {
  // הכתיבה עצמה ב-isolate; ההמתנה רק כדי שהפעלתו לא תתחרה בעלייה.
  await _mainWindowRevealedCompleter.future;
  await Future<void>.delayed(const Duration(seconds: 2));
  try {
    await PluginProtocolRegistrationService().ensureRegistered();
  } catch (error, stackTrace) {
    _logNonFatalInitializationError(
      'Plugin protocol registration',
      error,
      stackTrace,
    );
  }
}

/// חימומי מטמון שאינם חיוניים להצגת המסך הראשי (איתור מקורות, מילון, גופני
/// מערכת, היברובוקס מקומי). ממתינים לחשיפת החלון ([presentMainWindow]) לפני
/// שמתחילים — אחרת השאילתות הכבדות על seforim.db והעיבוד על ה-main isolate
/// (BooksCache/AcronymsCache סורקים עשרות אלפי שורות) מתחרים בטעינת תוכן
/// הספר הפעיל ומעכבים את הופעתו. ה-timeout הוא רשת ביטחון בלבד: בזרימה רגילה
/// החשיפה קורית תוך שניות (כולל failsafe של 8 שניות ב-MainWindowScreen).
Future<void> _runDeferredCacheWarmups() async {
  try {
    await _mainWindowRevealedCompleter.future.timeout(
      const Duration(seconds: 15),
    );
  } on TimeoutException {
    // ממשיכים בכל זאת — עדיף חימום מאוחר מאשר אף פעם.
    StartupTimeline.instance.mark('warmupsStartedBeforeReveal');
  }
  // רץ לפני החימומים: ה-warmUp של ReferenceBooksCache מנקה את מטמון ה-PDF
  // ב-cache.db, וכתיבת מטמון שנתקלת ב-VACUUM נכשלת.
  await StartupTimeline.instance.phase(
    'compactCacheDb',
    () => CacheDatabaseHolder.instance.compactIfFragmented().catchError((
      Object e,
    ) {
      if (kDebugMode) debugPrint('Failed to compact cache.db: $e');
      return false;
    }),
  );
  unawaited(
    DictionaryLookupRepository.instance.ensureLoaded().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up dictionary: $e');
    }),
  );
  unawaited(
    BooksCache.instance.warmUp().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up BooksCache: $e');
    }),
  );
  unawaited(
    AcronymsCache.instance.warmUp().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up AcronymsCache: $e');
    }),
  );
  unawaited(
    GenerationCache.instance.warmUp().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up GenerationCache: $e');
    }),
  );
  unawaited(
    AppFonts.warmUpSystemFontsCache().catchError((e) {
      if (kDebugMode) debugPrint('Failed to warm up system fonts: $e');
    }),
  );
  unawaited(
    ReferenceBooksCache.instance.warmUp().catchError((e) {
      if (kDebugMode) {
        debugPrint('Failed to warm up ReferenceBooksCache: $e');
      }
    }),
  );
  // פרי-וורם של ספרי היברובוקס המקומיים (אם הוגדרה תיקייה): סריקת
  // התיקייה וטעינת המטא-דאטה מהקטלוג מבוצעות ברקע כדי שהחיפוש הראשון
  // לא ישלם עבורן. כשאין תיקייה — הקריאה מתקצרת מיד ללא עלות.
  unawaited(() async {
    try {
      await DataRepository.instance.localHebrewBooks;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to warm up local HebrewBooks: $e');
      }
    }
  }());
}
