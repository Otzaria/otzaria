import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/android_update/view/android_update_host.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/update_check_frequency.dart';
import 'package:otzaria/core/update_source_reachability.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/window_listener.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/services/windows_arch_info.dart';
import 'package:otzaria/utils/file/archive_extractor.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';

import 'updat_compat.dart';

import 'package:http/http.dart' as http;

import 'dart:convert';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/app_quit.dart';
import 'package:otzaria/app_scope/process_duties.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

import 'app_release_version.dart';
import 'latest_release_redirect.dart';
import 'differential/differential_update_service.dart';
import 'differential/swap_plan.dart' show kSwapBackupDirName;
import 'differential/swap_recovery.dart';
import 'differential/update_engine.dart'
    show fullPackageSwapPlan, writeSwapPlanFile;
import 'differential/installed_release.dart';
import 'differential/zstd_runner.dart';
import 'hebrew_update_widgets.dart';
import 'linux_installer.dart';
import 'macos_installer.dart';
import 'signature/release_verification.dart';
import 'signature/trusted_release_keys.dart';
import 'signed_app_files.dart';
import 'tree_swap.dart';
import 'verified_artifact.dart';
import 'windows_installer.dart';

import 'package:otzaria/settings/settings_exports.dart';

export 'differential/swap_recovery.dart' show differentialWorkDirectory;

part 'managed_update_views.dart';
part 'update_release_resolution.dart';

/// סוג ההתקנה המוגדר בזמן build (אופציונלי)
/// להגדרה: --dart-define=INSTALL_KIND=exe/zip
const _kInstallKind = String.fromEnvironment(
  'INSTALL_KIND',
  defaultValue: 'auto',
);

const _githubOwner = 'Otzaria';
const _githubRepository = 'otzaria';
const _changelogAssetPath = 'assets/יומן שינויים.md';
const _kGithubTimeout = Duration(seconds: 15);
const _kDownloadConnectTimeout = Duration(seconds: 20);
const _kDownloadStallTimeout = Duration(seconds: 30);

@visibleForTesting
bool supportsManagedUpdatePlatform({
  required bool isWeb,
  required String operatingSystem,
}) {
  if (isWeb) return false;
  return operatingSystem == 'windows' ||
      operatingSystem == 'macos' ||
      operatingSystem == 'linux';
}

/// האם החלון הזה מריץ את מסלול העדכון — בדיקה, הורדה, ו-hook סגירת החלון.
///
/// ⚠️ הפרדיקט חשוף כדי שיהיה **ניתן לבדיקה**. בתוך `build` הוא היה מגודר
/// ב-[kDebugMode], שהוא `true` בכל הרצת בדיקה — כלומר כל מה שהעוטף מתקין
/// קיים ב-release בלבד, ואף בדיקה לא יכלה לגעת בו.
@visibleForTesting
bool managesUpdatesInThisWindow({
  required bool isDebug,
  required bool isSecondaryWindow,
  required bool isWeb,
  required String operatingSystem,
}) {
  if (isDebug) return false;
  // בדיקה, הורדה והתקנה הן פר-תהליך: חלון נוסף היה בודק, מוריד לאותו נתיב
  // ומתקין במקביל לראשון.
  if (isSecondaryWindow) return false;
  return supportsManagedUpdatePlatform(
    isWeb: isWeb,
    operatingSystem: operatingSystem,
  );
}

@visibleForTesting
class InitialSoftwareCheck {
  Completer<bool> _current = Completer<bool>();

  Future<bool> get result => _current.future;

  Completer<bool> begin() {
    if (!_current.isCompleted) _current.complete(false);
    return _current = Completer<bool>();
  }

  void resolve(Completer<bool> check, {required bool updateAvailable}) {
    if (!check.isCompleted) check.complete(updateAvailable);
  }
}

final _initialSoftwareCheck = InitialSoftwareCheck();

@visibleForTesting
Future<bool> get initialSoftwareUpdateResultForTesting =>
    _initialSoftwareCheck.result;

/// האם בדיקת התוכנה של העלייה מצאה גרסה חדשה.
/// `false` כשהבדיקה לא רצה (תדירות, מנותק) או נכשלה; בזמן סיור ממתינה לסופו.
Future<bool> initialSoftwareUpdateAvailable() =>
    managesUpdatesHere() ? _initialSoftwareCheck.result : Future.value(false);

/// [managesUpdatesInThisWindow] עבור החלון הזה; הבעלות נקבעת ב-[ProcessDuties].
@visibleForTesting
bool managesUpdatesHere({bool isDebug = kDebugMode, ProcessDuties? duties}) =>
    managesUpdatesInThisWindow(
      isDebug: isDebug,
      isSecondaryWindow: !(duties ?? ProcessDuties.current).isProcessOwner,
      isWeb: kIsWeb,
      operatingSystem: Platform.operatingSystem,
    );

/// האם הנכס הוא אשף ההורדות (`Otzaria-Download-Assistant-windows.exe`).
///
/// הוא exe שאינו מתקין, ושיגורו עם מתגי Inno השקטים היה מריץ אשף אקראי
/// במקום לעדכן — ולכן הוא מוחרג מבחירת נכס העדכון.
@visibleForTesting
bool isDownloadAssistantAsset(String assetName) {
  final name = assetName.toLowerCase();
  return name.contains('download-assistant') ||
      name.contains('download_assistant');
}

class MyUpdatWidget extends StatelessWidget {
  const MyUpdatWidget({super.key, required this.child});

  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && Platform.isAndroid) return AndroidUpdateHost(child: child);
    // אסור שצורת העץ תלויה בהגדרות משתנות (מנותק/עדכונים) — החלפת העוטף
    // בזמן ריצה בונה מחדש את כל תת-העץ וה-PageView מאבד את העמוד הפעיל.
    if (!managesUpdatesHere(duties: ProcessDuties.of(context))) return child;
    return ManagedUpdateHost(child: child);
  }
}

@visibleForTesting
class ManagedUpdateHost extends StatefulWidget {
  const ManagedUpdateHost({super.key, required this.child});

  final Widget child;

  @override
  State<ManagedUpdateHost> createState() => _ManagedUpdateHostState();
}

typedef _PreparedInstaller = ({
  File file,
  VerifiedArtifact? artifact,
  bool isSilent,
  ({String architecture, Map<String, String>? signedFileHashes})? portable,
});

class _ManagedUpdateHostState extends State<ManagedUpdateHost> {
  late final Completer<bool> _softwareCheck;
  UpdatStatus _status = UpdatStatus.checking;
  Future<UpdatStatus?>? _updateCheck;
  String? _currentVersion;
  String? _latestVersion;
  String? _changelog;
  _PreparedInstaller? _installer;
  Future<bool>? _installerLaunch;

  /// עדכון מצומצם שכבר נבנה ואומת ב-staging. קיומו מסיט את ההתקנה
  /// למעדכן העצמאי במקום למתקין המלא.
  PreparedDifferentialUpdate? _differentialUpdate;

  /// ההתקנה החלה; הכפתור נעול בזמן השיגור ועד לסגירת החלונות.
  bool _awaitingCloseForUpdate = false;

  /// פעיל רק כל עוד המעדכן המצומצם ממתין ליציאת התהליך.
  Timer? _updaterGiveUpWatch;

  /// מנוי על מצב הסיור המודרך, פעיל רק כל עוד אנו ממתינים לסיומו לפני
  /// בדיקת העדכון הראשונית.
  StreamSubscription<TourState>? _tourSubscription;

  /// מסמן שהבדיקה האוטומטית הראשונית כבר הופעלה, כדי שלא תופעל פעמיים.
  bool _initialCheckTriggered = false;

  StreamSubscription<SettingsState>? _settingsSubscription;
  late bool _updateCheckWasBlocked;

  /// ניסיונות חוזרים לבדיקה שנכשלה בהיעדר אינטרנט — ראה [_scheduleOfflineRecheck].
  Timer? _offlineRecheckTimer;
  int _offlineRecheckAttempt = 0;

  /// חזרה ממיזעור, מהסתרה או מהשינה — ראה [_checkForUpdateOnResume].
  late final AppLifecycleListener _lifecycle;
  DateTime? _lastCheckAttempt;

  /// נתפס פעם אחת ולא נשלף בזמן הסגירה: `_handleWindowClose` רץ כשהעץ כבר
  /// מתפרק, ו-`controllerOf` הוא חיפוש בעץ ה-widgets.
  late AppWindowController _appWindow;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _appWindow = AppWindowScope.controllerOf(context);
  }

  @override
  void initState() {
    super.initState();
    _softwareCheck = _initialSoftwareCheck.begin();
    AppWindowListener.prepareUpdateForClose = _handleWindowClose;
    _listenForUpdateUnblock();
    _lifecycle = AppLifecycleListener(onResume: _checkForUpdateOnResume);
    // דוחים את הבדיקה הראשונית ל-post-frame כדי שהסיור המודרך (שמופעל אף הוא
    // ב-post-frame, מוקדם יותר באותו פריים) יספיק לעדכן את מצבו לפני שנחליט.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startInitialUpdateCheckRespectingTour();
    });
  }

  /// כשהבדיקה נחסמה (מנותק/עדכונים כבויים) המצב נקבע ל-upToDate ואיש לא
  /// יבדוק שוב — לכן מאזינים ל-SettingsBloc ובודקים מחדש במעבר לזמינות.
  void _listenForUpdateUnblock() {
    final settingsBloc = context.read<SettingsBloc>();
    _updateCheckWasBlocked = !settingsBloc.state.canUseSoftwareAndBookUpdates;
    _settingsSubscription = settingsBloc.stream.listen((settingsState) {
      final isBlocked = !settingsState.canUseSoftwareAndBookUpdates;
      final shouldRecheck = shouldRecheckAfterUnblock(
        wasBlocked: _updateCheckWasBlocked,
        isBlocked: isBlocked,
        status: _status,
      );
      _updateCheckWasBlocked = isBlocked;
      if (shouldRecheck && _initialCheckTriggered && mounted) {
        _checkForUpdate();
      }
    });
  }

  /// מי שאינו סוגר את אוצריא נבדק רק בעלייה; כשהחלון חוזר לפעילות (ממיזעור,
  /// או אחרי שינה) בודקים שוב — בכפוף לתדירות ולמרווח המזערי.
  void _checkForUpdateOnResume() {
    if (!mounted || !_initialCheckTriggered) return;
    final now = updateCheckNow();
    if (!shouldCheckForUpdateOnResume(
      status: _status,
      autoCheckDue: isAutoUpdateCheckDue(
        SettingsRepository.keyLastSoftwareUpdateCheck,
        now: now,
      ),
      lastCheckAttempt: _lastCheckAttempt,
      now: now,
    )) {
      return;
    }
    _checkForUpdate();
  }

  /// מפעיל את בדיקת העדכון הראשונית רק כשהסיור המודרך אינו פעיל. אם הסיור פעיל,
  /// מאזין למצבו וממתין עד שיסתיים (סיום או דילוג) לפני הבדיקה.
  void _startInitialUpdateCheckRespectingTour() {
    if (_initialCheckTriggered) return;
    final tourCubit = context.read<TourCubit>();
    if (!tourCubit.state.isActive) {
      _initialCheckTriggered = true;
      _runInitialCheckIfDue();
      return;
    }
    _tourSubscription ??= tourCubit.stream.listen((tourState) {
      if (tourState.isActive || _initialCheckTriggered) return;
      _initialCheckTriggered = true;
      _tourSubscription?.cancel();
      _tourSubscription = null;
      if (mounted) _runInitialCheckIfDue();
    });
  }

  /// הבדיקה האוטומטית בעלייה כפופה לתדירות שנבחרה בהגדרות; בדיקה יזומה
  /// (הצ'יפ בשורת הכותרת) קוראת ל-[_checkForUpdate] ישירות ואינה מושפעת.
  void _runInitialCheckIfDue() {
    void resolve() => _initialSoftwareCheck.resolve(
      _softwareCheck,
      updateAvailable: const {
        UpdatStatus.available,
        UpdatStatus.availableWithChangelog,
        UpdatStatus.downloading,
        UpdatStatus.readyToInstall,
      }.contains(_status),
    );
    if (!isAutoUpdateCheckDue(SettingsRepository.keyLastSoftwareUpdateCheck) &&
        _updateCheck == null) {
      resolve();
      if (_status == UpdatStatus.checking) {
        setState(() => _status = UpdatStatus.upToDate);
      }
      return;
    }
    _checkForUpdate().whenComplete(resolve);
  }

  @override
  void dispose() {
    _initialSoftwareCheck.resolve(_softwareCheck, updateAvailable: false);
    _tourSubscription?.cancel();
    _settingsSubscription?.cancel();
    _offlineRecheckTimer?.cancel();
    _lifecycle.dispose();
    _updaterGiveUpWatch?.cancel();
    if (AppWindowListener.prepareUpdateForClose == _handleWindowClose) {
      AppWindowListener.prepareUpdateForClose = null;
    }
    super.dispose();
  }

  void _showUpdateError(
    String message, {
    UpdatStatus status = UpdatStatus.dismissed,
  }) {
    if (!mounted) return;
    setState(() {
      _status = status;
    });
    UiSnack.showError(message);
  }

  Future<void> _handleWindowClose() async {
    // שיגור שכבר התחיל חייב להסתיים לפני שהכיבוי מסיים את התהליך.
    final pending = _installerLaunch;
    if (pending != null) {
      await pending;
      return;
    }
    if (!shouldLaunchInstallerOnExit(
      status: _status,
      hasInstallerFile: _installer != null || _differentialUpdate != null,
    )) {
      return;
    }
    // המשתמש סוגר את התוכנה — העדכון מותקן ברקע, אך אין להפעיל את
    // אוצריא מחדש בסיום בניגוד לכוונתו.
    final launched = await _launchInstaller(relaunchApp: false);
    if (launched) {
      _installer = null;
      _differentialUpdate = null;
    }
  }

  /// משגר את העדכון ביוזמת המשתמש וסוגר את אוצריא רק אם השיגור הצליח.
  Future<void> _installNow() async {
    if (_awaitingCloseForUpdate || _installerLaunch != null) return;
    if (_installer == null && _differentialUpdate == null) return;
    setState(() => _awaitingCloseForUpdate = true);
    final differential = _differentialUpdate;
    final installer = _installer;
    final launched = await _launchInstaller(relaunchApp: true);
    if (!launched && mounted) {
      setState(() => _awaitingCloseForUpdate = false);
    }
    if (shouldDestroyWindowAfterInstallNow(installerLaunched: launched)) {
      // איפוס המקורות מונע שיגור כפול כשאירוע הסגירה יגיע ל-hook.
      _installer = null;
      _differentialUpdate = null;
      final updaterWorkRoot =
          differential?.staged.workRoot ??
          (installer?.portable != null ? differentialWorkDirectory() : null);
      if (updaterWorkRoot != null) {
        _updaterGiveUpWatch?.cancel();
        _updaterGiveUpWatch = watchForUpdaterGiveUp(
          updaterWorkRoot,
          () => _restorePreparedUpdate(
            differential: differential,
            installer: installer,
          ),
        );
      }
      // ⚠️ המעדכן מחליף קבצים רק אחרי שהתהליך יצא. חלון שיסרב להיסגר
      // (שינויים שלא נשמרו) פשוט משאיר את המעדכן ממתין — אי-אירוע.
      await AppQuit.quitAll(AppQuitReason.update, window: _appWindow);
    }
  }

  /// המעדכן ויתר לפני שנגע בהתקנה — חוזרים ל"מוכן להתקנה" עם אותו staging.
  void _restorePreparedUpdate({
    PreparedDifferentialUpdate? differential,
    _PreparedInstaller? installer,
  }) {
    if (!mounted) return;
    setState(() {
      _differentialUpdate = differential;
      _installer = installer;
      _awaitingCloseForUpdate = false;
      _status = UpdatStatus.readyToInstall;
    });
    UiSnack.showError(LibraryMessages.smallUpdateGaveUp);
  }

  /// התוצאה, או null כשהבדיקה לא נתנה תשובה (חסומה, או נכשלה).
  Future<UpdatStatus?> _checkForUpdate() {
    if (_status == UpdatStatus.downloading ||
        _status == UpdatStatus.readyToInstall ||
        _awaitingCloseForUpdate ||
        _installerLaunch != null) {
      return Future.value(null);
    }
    return _updateCheck ??= _performUpdateCheck().whenComplete(
      () => _updateCheck = null,
    );
  }

  Future<UpdatStatus?> _performUpdateCheck() async {
    if (updateCheckBlocked(
      isOfflineMode:
          Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false,
      updatesEnabled:
          Settings.getValue<bool>(
            SettingsRepository.keySoftwareAndBookUpdatesEnabled,
            defaultValue: true,
          ) ??
          true,
    )) {
      setState(() {
        _status = UpdatStatus.upToDate;
      });
      return null;
    }

    final failureStatus = _status == UpdatStatus.dismissed
        ? UpdatStatus.dismissed
        : UpdatStatus.error;
    _lastCheckAttempt = updateCheckNow();
    setState(() {
      _status = UpdatStatus.checking;
    });

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = appReleaseVersion(packageInfo);
      final latestVersion = await _getLatestVersion(currentVersion);

      if (!mounted) return null;
      // הבדיקה עברה — מבטלים ניסיון ממתין ומאפסים את המכסה.
      _offlineRecheckTimer?.cancel();
      _offlineRecheckAttempt = 0;
      unawaited(
        recordSuccessfulUpdateCheck(
          SettingsRepository.keyLastSoftwareUpdateCheck,
        ),
      );

      if (latestVersion == null) {
        setState(() {
          _currentVersion = currentVersion;
          _status = UpdatStatus.upToDate;
        });
        return _status;
      }

      if (isNewerReleaseVersion(
        latestVersion: latestVersion,
        currentVersion: currentVersion,
      )) {
        final changelog = await _getChangelog(latestVersion, currentVersion);
        if (!mounted) return null;
        setState(() {
          _currentVersion = currentVersion;
          _latestVersion = latestVersion;
          _changelog = changelog;
          _status = UpdatStatus.availableWithChangelog;
        });
        return _status;
      }

      setState(() {
        _currentVersion = currentVersion;
        _latestVersion = latestVersion;
        _status = UpdatStatus.upToDate;
      });
      return _status;
    } catch (e, st) {
      debugPrint('[Update] update check failed: $e\n$st');
      // כשל רשת ≠ כשל parsing של תשובת GitHub — הודעת 'רשת' על באג parsing
      // הסתירה את הבעיה האמיתית.
      final isNetwork =
          e is SocketException ||
          e is TimeoutException ||
          e is http.ClientException;
      // נבדקת נגישות GitHub עצמו ולא "יש אינטרנט": ברשת מסוננת החיבור הכללי
      // עובד, אך העדכון נכשל בכל עלייה — והשגיאה היא רעש שאין לו מענה.
      final message = updateCheckFailureMessage(
        isNetworkError: isNetwork,
        isSourceReachable: await isUpdateSourceReachable(),
      );
      if (!mounted) return null;
      if (message == null) {
        setState(() {
          _status = UpdatStatus.upToDate;
        });
        _scheduleOfflineRecheck();
        return null;
      }
      _showUpdateError(message, status: failureStatus);
      return null;
    }
  }

  /// מנותק בפתיחה אינו סוף פסוק: בודקים שוב בהשהיות עולות, כדי שמי שהתחבר
  /// אחרי הפתיחה יקבל את העדכון בלי להפעיל מחדש את אוצריא.
  void _scheduleOfflineRecheck() {
    final delay = offlineRecheckDelay(_offlineRecheckAttempt);
    if (delay == null) return;
    _offlineRecheckAttempt++;
    _offlineRecheckTimer?.cancel();
    _offlineRecheckTimer = Timer(delay, () {
      // upToDate הוא המצב שנקבע בכשל המנותק — כל מצב אחר מסמן בדיקה/הורדה
      // חדשה שאין להפריע לה.
      if (mounted && _status == UpdatStatus.upToDate) _checkForUpdate();
    });
  }

  Future<String?> _getLatestVersion(String currentVersion) async {
    releaseCacheForTesting.clear();
    // ההפניה לא נספרת במכסת ה-API; גוף ה-release נחוץ רק כשיש גרסה חדשה.
    final client = http.Client();
    try {
      final tag = await fetchLatestStableTagViaRedirect(
        owner: _githubOwner,
        repository: _githubRepository,
        client: client,
        timeout: _kGithubTimeout,
      );
      final tagVersion = tag == null ? null : _normalizeVersion(tag);
      if (tagVersion != null &&
          !isNewerReleaseVersion(
            latestVersion: tagVersion,
            currentVersion: currentVersion,
          )) {
        return tagVersion;
      }
    } catch (e) {
      debugPrint('[Update] redirect check failed, using API: $e');
    } finally {
      client.close();
    }
    final release = await fetchLatestAppRelease();
    if (release == null) return null;
    final version = _normalizeVersion(release['tag_name'] as String);
    releaseCacheForTesting[version] = release;
    return version;
  }

  Future<String> _getBinaryUrl(String version) async {
    final release = await _fetchRelease(version).timeout(_kGithubTimeout);
    final assets = (release["assets"] as List).cast<Map<String, dynamic>>();
    final platform = Platform.operatingSystem.toLowerCase();

    String? assetUrl;

    if (platform == 'windows') {
      assetUrl = pickWindowsAssetUrl(
        assets,
        preferredFormat: _preferredWindowsFormat(),
        isArmMachine: WindowsArchInfo.isWindowsOnArm,
      );
    } else if (platform == 'macos') {
      assetUrl = pickMacAssetUrl(
        assets,
        selfUpdateCapable: findInstalledMacAppBundlePath() != null,
      );
    } else if (platform == 'linux') {
      assetUrl = pickLinuxAssetUrl(
        assets,
        isArm64: Abi.current() == Abi.linuxArm64,
        isPortableInstall: _isLinuxPortableInstall(),
      );
    }

    if (assetUrl == null) {
      throw Exception('No suitable binary found for $platform');
    }
    return assetUrl;
  }

  Future<String> _getChangelog(String latestVersion, String appVersion) async {
    try {
      final release = await _fetchRelease(latestVersion);
      final tagName = release['tag_name'] as String;
      final url = rawAssetUrlForTag(tagName, _changelogAssetPath);
      final response = await http.get(url).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return changelogBetweenVersionsForUpdateDialog(
          changelog: response.body,
          currentVersion: appVersion,
          latestVersion: latestVersion,
        );
      }
      return 'שגיאה בטעינת יומן השינויים.\nקוד שגיאה: ${response.statusCode}';
    } catch (e) {
      return 'שגיאה בטעינת יומן השינויים: $e';
    }
  }

  /// החלפה קודמת שנקטעה חוסמת עדכון חדש עד שהשחזור שלה הסתיים: הגיבוי שלה הוא ההתקנה
  /// היחידה שאפשר לשחזר. מבקשים מהמעדכן להשלים אותה (הוא ממתין ליציאת אוצריא) ומודיעים.
  bool _blockedByInterruptedSwap() {
    final planFile = pendingInterruptedSwapPlan(differentialWorkDirectory());
    if (planFile == null) return false;
    if (Platform.isWindows) {
      try {
        requestInterruptedSwapRecovery(
          planFile: planFile,
          installRoot: Directory(p.dirname(Platform.resolvedExecutable)),
          waitForPid: pid,
        );
      } catch (error, stackTrace) {
        debugPrint(
          '[Update] swap recovery request failed: $error\n$stackTrace',
        );
      }
    }
    UiSnack.showError(LibraryMessages.updateBlockedByInterruptedSwap);
    return true;
  }

  Future<void> _startUpdate() async {
    if (_latestVersion == null) {
      return;
    }

    if (_status == UpdatStatus.readyToInstall) {
      return _installNow();
    }

    if (_status != UpdatStatus.available &&
        _status != UpdatStatus.availableWithChangelog) {
      return;
    }
    if (_blockedByInterruptedSwap()) return;

    setState(() {
      _status = UpdatStatus.downloading;
    });

    // המסלול המצומצם קודם; כל כשל בו נבלע וממשיכים למתקין המלא כרגיל.
    final differential = await tryPrepareDifferentialUpdate(
      _prepareDifferentialUpdate,
    );
    if (differential != null) {
      if (!mounted) return;
      setState(() {
        _differentialUpdate = differential;
        _status = UpdatStatus.readyToInstall;
      });
      return;
    }

    if (Platform.isLinux && _isLinuxPortableInstall()) {
      await _openReleasePageForManualUpdate();
      return;
    }
    if (Platform.isWindows &&
        _preferredWindowsFormat() == 'zip' &&
        !_canSwapWindowsPortable()) {
      await _openReleasePageForManualUpdate();
      return;
    }

    try {
      final url = await _getBinaryUrl(_latestVersion!).timeout(_kGithubTimeout);
      final verifier = await _releaseVerifier();
      await verifier.verifyRelease();
      final installerFile = await prepareUpdateInstallerFile(
        version: _latestVersion!,
        extension: url.split('.').last,
      );
      // החתימה נבדקת על הקובץ שהורד לפני שהוא משנה שם או נפרס: קובץ שאינו תואם
      // לרשימה החתומה של הגרסה לא מגיע לדיסק כמתקין (signature/release_verification.dart).
      final constraints = releaseAssetConstraints(
        operatingSystem: Platform.operatingSystem,
        isArm64Machine: Platform.isWindows
            ? WindowsArchInfo.isWindowsOnArm
            : Abi.current() == Abi.linuxArm64,
      );
      final assetName = Uri.parse(url).pathSegments.last;
      final portable =
          Platform.isWindows && assetName.toLowerCase().endsWith('.zip')
          ? await prepareWindowsPortableUpdate(verifier, assetName)
          : null;
      VerifiedFile? verified;
      await downloadReleaseFile(
        installerFile,
        url,
        'otzaria',
        verify: (file) async {
          verified = await verifier.verifyFile(
            file,
            assetName,
            platforms: constraints.platforms,
            architectures: portable == null
                ? constraints.architectures
                : [portable.architecture],
          );
        },
      );

      if (!mounted) return;
      setState(() {
        _installer = (
          file: installerFile,
          artifact: verified == null
              ? null
              : VerifiedArtifact(installerFile, verified!),
          isSilent: isSilentWindowsInstallerUrl(url),
          portable: portable,
        );
        _status = UpdatStatus.readyToInstall;
      });
    } on ReleaseVerificationException catch (e, st) {
      debugPrint('[Update] release verification failed: $e\n$st');
      if (!mounted) return;
      _showUpdateError(
        Localizations.localeOf(context).languageCode == 'he'
            ? e.userMessageHe
            : e.userMessageEn,
      );
    } catch (e, st) {
      debugPrint('[Update] download failed: $e\n$st');
      _showUpdateError(LibraryMessages.updateDownloadError);
    }
  }

  /// בונה מאמת לפי המטא־דאטה השמור של הגרסה שנבחרה.
  Future<ReleaseVerifier> _releaseVerifier() async {
    final release = await _fetchRelease(_latestVersion!)
        .timeout(_kGithubTimeout);
    return _newVerifier(release);
  }

  ReleaseVerifier _newVerifier(Map<String, dynamic> release) => ReleaseVerifier(
    releaseTag: release['tag_name'] as String,
    releaseAssets: (release['assets'] as List).cast<Map<String, dynamic>>(),
    fetch: releaseFileFetcherForTesting ?? fetchSmallFile,
    pinnedFingerprints: releasePinsForTesting ?? kTrustedReleaseKeyFingerprints,
    // גרסה שאינה חדשה מהמותקנת (rollback/replay) נדחית גם כשהחתימה תקינה.
    installedVersion: _currentVersion,
  );

  /// האם זו התקנת Linux ניידת — `portable.marker`, או עותק מחבילת ה-FULL
  /// (חותם שחרור מחוץ לנתיבי מנהל החבילות).
  bool _isLinuxPortableInstall() {
    if (AppPaths.isPortable) return true;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    return isLinuxPortableInstall(
      executableDirectory: exeDir,
      hasReleaseStamp:
          readInstalledReleaseTag(
            Directory(exeDir),
            platform: 'linux',
            architecture: Abi.current() == Abi.linuxArm64 ? 'arm64' : 'x64',
          ) !=
          null,
    );
  }

  /// להתקנה ניידת אין מתקין: דף ההורדות נפתח, והמשתמש פורס את החבילה.
  Future<void> _openReleasePageForManualUpdate() async {
    try {
      final release = await _fetchRelease(
        _latestVersion!,
      ).timeout(_kGithubTimeout);
      final url = release['html_url'];
      if (url is! String || !await launchExternalUrl(Uri.parse(url))) {
        throw Exception('the release page could not be opened');
      }
      if (!mounted) return;
      setState(() => _status = UpdatStatus.dismissed);
      UiSnack.show(LibraryMessages.portableUpdateOpenedReleasePage);
    } catch (e, st) {
      debugPrint('[Update] release page failed: $e\n$st');
      _showUpdateError(LibraryMessages.updateDownloadError);
    }
  }

  /// עדכון עץ (macOS, Linux נייד): עותק של ההתקנה לצידה, החבילה מוחלת
  /// עליו ומאומתת מול העץ החדש, וההחלפה היא שינוי שם אחרי היציאה.
  Future<PreparedDifferentialUpdate?> _prepareTreeUpdate() async {
    final target = treeInstallTargetFor(
      isMacOS: Platform.isMacOS,
      executablePath: Platform.resolvedExecutable,
      isArm64: Abi.current() == Abi.linuxArm64,
      macBundlePath: Platform.isMacOS ? findInstalledMacAppBundlePath() : null,
    );
    if (target == null) return null;
    final installTarget = target;
    final installedReleaseTag = readInstalledReleaseTag(
      Directory(target.stampDirectory),
      platform: target.platform,
      architecture: target.architecture,
    );
    if (installedReleaseTag == null) return null;
    if (Platform.isLinux &&
        !isLinuxPortableInstall(
          executableDirectory: target.installRoot,
          hasReleaseStamp: true,
        )) {
      return null;
    }

    final installRoot = Directory(target.installRoot);
    if (!treeUpdateSupported(
      installRootWritable: isDirectoryWritable(installRoot),
      parentWritable: isDirectoryWritable(installRoot.parent),
      zstdAvailable: await const ZstdRunner.bundled().isAvailable,
      swapHelperAvailable: atomicTreeSwapHelperFor(
        Platform.resolvedExecutable,
      ).existsSync(),
      hasUserData: installRootHasUserData(installRoot),
    )) {
      return null;
    }
    if (!await atomicTreeSwapSupported(
      installRoot,
      atomicTreeSwapHelperFor(Platform.resolvedExecutable),
    )) {
      return null;
    }

    final release = await _fetchRelease(
      _latestVersion!,
    ).timeout(_kGithubTimeout);
    final toReleaseTag = release['tag_name'] as String;
    final verifier = _newVerifier(release);

    final work = await createDifferentialWorkDirectory();

    final service = DifferentialUpdateService(
      installRoot: installRoot,
      workRoot: work,
      platform: target.platform,
      architecture: target.architecture,
      installedReleaseTag: installedReleaseTag,
      preparedRoot: preparedTreeDirectoryFor(installRoot),
      allowUnmanagedFiles: Platform.isLinux,
      download: (url, target, {int? expectedSize}) async {
        await verifier.verifyRelease();
        await downloadReleaseFile(
          target,
          url,
          'otzaria-small-update',
          expectedSize: expectedSize,
          verify: verifier.downloadVerifierFor(
            url,
            platforms: [installTarget.platform],
            architectures: [installTarget.architecture],
          ),
        );
        return target;
      },
    );
    return await service.prepare(toReleaseTag);
  }

  /// בונה את העדכון המצומצם: איתור החבילה, הורדתה ובנייה מאומתת ב-staging.
  /// מחזיר `null` כשהמסלול אינו זמין בהתקנה הזאת.
  Future<PreparedDifferentialUpdate?> _prepareDifferentialUpdate() async {
    if (_latestVersion == null) return null;
    if (Platform.isMacOS || Platform.isLinux) return _prepareTreeUpdate();
    if (!Platform.isWindows) return null;

    final installRoot = Directory(p.dirname(Platform.resolvedExecutable));
    final architecture = installedWindowsArchitecture(
      isWindowsOnArm: WindowsArchInfo.isWindowsOnArm,
      isEmulatedOnArm: WindowsArchInfo.isEmulatedOnArm,
    );
    // תג השחרור המותקן נקרא מהחותם שבתיקיית ההתקנה: PackageInfo מחזיר
    // `0.9.97` בעוד התג האמיתי הוא `0.9.97+789`, ואין חבילה בשם כזה.
    final installedReleaseTag = readInstalledReleaseTag(
      installRoot,
      platform: 'windows',
      architecture: architecture,
    );
    if (installedReleaseTag == null) return null;

    final helper = File(p.join(installRoot.path, 'otzaria_updater.exe'));
    if (!differentialUpdateSupported(
      isWindows: Platform.isWindows,
      installRootWritable: isDirectoryWritable(installRoot),
      zstdAvailable: await const ZstdRunner.bundled().isAvailable,
      hasUpdaterHelper: helper.existsSync(),
    )) {
      return null;
    }

    final release = await _fetchRelease(_latestVersion!).timeout(
      _kGithubTimeout,
    );
    final toReleaseTag = release['tag_name'] as String;
    final verifier = _newVerifier(release);

    final work = differentialWorkDirectory();
    assertNoInterruptedSwap(work);
    clearDifferentialWorkDirectory(work);

    final service = DifferentialUpdateService(
      installRoot: installRoot,
      workRoot: work,
      architecture: architecture,
      installedReleaseTag: installedReleaseTag,
      download: (url, target, {int? expectedSize}) async {
        await verifier.verifyRelease();
        await downloadReleaseFile(
          target,
          url,
          'otzaria-small-update',
          expectedSize: expectedSize,
          verify: verifier.downloadVerifierFor(
            url,
            platforms: ['windows'],
            architectures: [architecture],
          ),
        );
        return target;
      },
    );
    return await service.prepare(toReleaseTag);
  }

  /// משגר את המעדכן העצמאי עם תוכנית ההחלפה, אחרי שהמשתמש אישר את סגירת
  /// אוצריא. מחזיר `true` רק אם התהליך נוצר בפועל.
  Future<bool> _launchDifferentialSwap({required bool relaunchApp}) async {
    final prepared = _differentialUpdate;
    if (prepared == null) return false;

    // בסגירת התוכנה המשתמש כבר הכריע לצאת — שאלה נוספת שם היא קפיצה
    // מיותרת בדרך החוצה.
    if (relaunchApp) {
      if (!mounted) return false;
      final confirmed = await showTwoActionsDialog(
        context: context,
        title: LibraryMessages.smallUpdateDialogTitle,
        content: LibraryMessages.smallUpdateDialogContent,
        cancelText: LibraryMessages.smallUpdateDialogCancel,
        confirmText: LibraryMessages.smallUpdateDialogConfirm,
      );
      if (confirmed != true) return false;
    }

    try {
      final staged = prepared.staged;
      if (staged.isTree) {
        await launchTreeSwap(
          installRoot: staged.installRoot,
          preparedRoot: staged.stagingRoot,
          workRoot: staged.workRoot,
          relaunchApp: relaunchApp,
        );
        return true;
      }
      final plan = await prepared.staged.writeSwapPlan(
        relaunchExecutable: relaunchApp ? Platform.resolvedExecutable : null,
        waitForPid: pid,
      );
      final helper = File(
        p.join(p.dirname(Platform.resolvedExecutable), 'otzaria_updater.exe'),
      );
      if (!launchWindowsDetachedProcess(
        helper.absolute.path,
        arguments: [
          '--plan',
          plan.absolute.path,
          '--plan-sha256',
          await sha256Hex(plan),
        ],
      )) {
        throw Exception('Failed to launch the updater helper');
      }
      return true;
    } on InterruptedSwapPendingException {
      rethrow;
    } catch (error, stackTrace) {
      debugPrint('[Update] small update launch failed: $error\n$stackTrace');
      _showUpdateError(LibraryMessages.updateInstallerLaunchError);
      return false;
    }
  }

  /// משגר את המתקין ומחזיר `true` אם השיגור הצליח. כשל בשיגור נבלע,
  /// מציג הודעת שגיאה רגילה ומחזיר `false`.
  ///
  /// [relaunchApp] — האם אוצריא תופעל מחדש בסיום ההתקנה (רלוונטי למתקין
  /// השקט ב-Windows): `true` בעדכון יזום ("התקן כעת"), `false` בעדכון
  /// בעת סגירת התוכנה.
  Future<bool> _launchInstaller({required bool relaunchApp}) =>
      _installerLaunch ??= _launchInstallerOnce(
        relaunchApp: relaunchApp,
      ).whenComplete(() => _installerLaunch = null);

  Future<bool> _launchInstallerOnce({required bool relaunchApp}) async {
    try {
      if (_differentialUpdate != null) {
        return await _launchDifferentialSwap(relaunchApp: relaunchApp);
      }
      final installer = _installer;
      if (installer == null) return false;
      await _launchInstallerDirect(installer, relaunchApp: relaunchApp);
      return true;
    } on InterruptedSwapPendingException {
      _blockedByInterruptedSwap();
      return false;
    } on ReleaseVerificationException catch (e, st) {
      debugPrint('[Update] the installer changed after verification: $e\n$st');
      // קובץ שנכשל באימות אינו מוכן עוד: בלי איפוס, סגירת התוכנה הייתה מנסה להתקין אותו שוב.
      _installer = null;
      _differentialUpdate = null;
      _showUpdateError(
        mounted && Localizations.localeOf(context).languageCode == 'he'
            ? e.userMessageHe
            : e.userMessageEn,
      );
      return false;
    } catch (_) {
      _showUpdateError(LibraryMessages.updateInstallerLaunchError);
      return false;
    }
  }

  Future<void> _launchInstallerDirect(
    _PreparedInstaller prepared, {
    required bool relaunchApp,
  }) async {
    final installer = prepared.file;
    // גבול האמון: הקובץ שעומדים להריץ/לפרוס/להתקין מגובב שוב. שונה מאז שאומת = לא מריצים.
    final artifact = prepared.artifact;
    await artifact?.assertUnchanged();
    final signedSha256 = artifact?.sha256;

    // המתקין השקט נוצר ב-CreateProcess עם breakaway (ולא Process.start) כדי
    // שישרוד את סגירת אוצריא — ראה launchWindowsSilentInstaller.
    if (Platform.isWindows && prepared.isSilent) {
      if (!launchWindowsSilentInstaller(
        installerPath: installer.absolute.path,
        relaunchApp: relaunchApp,
      )) {
        throw Exception('Failed to launch the silent installer');
      }
      return;
    }

    // macOS: zip + bundle בר-החלפה = עדכון עצמי בסקריפט; אחרת openInstaller
    // מעגן (mount) את ה-DMG להתקנה ידנית בגרירה.
    if (Platform.isMacOS && installer.path.toLowerCase().endsWith('.zip')) {
      final appBundlePath = findInstalledMacAppBundlePath();
      if (appBundlePath != null) {
        await installMacUpdate(
          zipFile: installer,
          appBundlePath: appBundlePath,
          relaunchApp: relaunchApp,
          expectedSha256: signedSha256,
        );
        return;
      }
    }

    // ב-Linux חבילות deb/rpm מותקנות בטרמינל עם pkexec והפעלה מחדש לפי
    // [relaunchApp]. אם אין מנהל חבילות נתמך — נופלים לפתיחת הקובץ
    // במתקין הגרפי של המערכת (ההתנהגות הקודמת).
    final lowerPath = installer.path.toLowerCase();
    if (Platform.isLinux &&
        (lowerPath.endsWith('.deb') || lowerPath.endsWith('.rpm'))) {
      try {
        await installLinuxUpdate(
          packageFile: installer,
          relaunchApp: relaunchApp,
          expectedSha256: signedSha256,
        );
        return;
      } on NoSupportedPackageManagerException {
        // רק היעדר מנהל חבילות נופל למתקין הגרפי; כשל אחר מגיע ל-_launchInstallerOnce.
      }
    }

    final portable = prepared.portable;
    if (portable != null) {
      await _launchWindowsPortableSwap(
        installer,
        architecture: portable.architecture,
        signedFileHashes: portable.signedFileHashes,
        relaunchApp: relaunchApp,
      );
      return;
    }

    await openInstaller(installer, 'otzaria');
  }

  /// מחליף את קובצי התיקייה הניידת בקבצים שחולצו מה-zip, דרך המעדכן העצמאי
  /// ואחרי יציאת אוצריא — כמו העדכון המצומצם.
  Future<void> _launchWindowsPortableSwap(
    File zipFile, {
    required String architecture,
    required Map<String, String>? signedFileHashes,
    required bool relaunchApp,
  }) async {
    final installRoot = Directory(p.dirname(Platform.resolvedExecutable));
    final work = differentialWorkDirectory();
    final plan = await fullPackageSwapPlan(
      signedFileHashes: signedFileHashes,
      installRoot: installRoot,
      stagingRoot: Directory(p.join(p.dirname(zipFile.path), 'otzaria')),
      backupRoot: Directory(p.join(work.path, kSwapBackupDirName)),
      platform: 'windows',
      architecture: architecture,
      fromReleaseTag: _currentVersion ?? 'unknown',
      toReleaseTag: _latestVersion ?? 'unknown',
      relaunchExecutable: relaunchApp ? Platform.resolvedExecutable : null,
      waitForPid: pid,
    );
    final planFile = await writeSwapPlanFile(plan, work);
    final helper = File(p.join(installRoot.path, kUpdaterHelperFileName));
    if (!launchWindowsDetachedProcess(
      helper.absolute.path,
      arguments: [
        '--plan',
        planFile.absolute.path,
        '--plan-sha256',
        await sha256Hex(planFile),
      ],
    )) {
      throw Exception('Failed to launch the updater helper');
    }
  }

  /// בהתקנה ניידת ב-Windows העדכון מוחל במקום רק דרך המעדכן העצמאי.
  bool _canSwapWindowsPortable() {
    final installRoot = Directory(p.dirname(Platform.resolvedExecutable));
    return File(
          p.join(installRoot.path, kUpdaterHelperFileName),
        ).existsSync() &&
        isDirectoryWritable(installRoot);
  }

  void _dismissUpdate() {
    if (!mounted) return;
    setState(() {
      _status = UpdatStatus.dismissed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ManagedUpdateScope(
      latestVersion: _latestVersion,
      appVersion: _currentVersion ?? 'unknown',
      status: _status,
      changelog: _changelog,
      awaitingClose: _awaitingCloseForUpdate,
      checkForUpdate: _checkForUpdate,
      startUpdate: _startUpdate,
      launchInstaller: _installNow,
      dismissUpdate: _dismissUpdate,
      child: widget.child,
    );
  }
}
