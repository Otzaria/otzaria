part of 'my_update_widget.dart';

/// מנסה את מסלול העדכון המצומצם ומחזיר `null` בכל כשל או חוסר זמינות.
///
/// הבליעה היא העיקר: המסלול הזה הוא אופטימיזציה, וכל כשל בו חייב להחזיר
/// את המשתמש למתקין המלא בדיוק כפי שפעל עד כה.
@visibleForTesting
Future<PreparedDifferentialUpdate?> tryPrepareDifferentialUpdate(
  Future<PreparedDifferentialUpdate?> Function() prepare,
) async {
  try {
    return await prepare();
  } catch (error, stackTrace) {
    debugPrint('[Update] small update unavailable: $error\n$stackTrace');
    return null;
  }
}

@visibleForTesting
bool shouldLaunchInstallerOnExit({
  required UpdatStatus status,
  required bool hasInstallerFile,
}) {
  if (!hasInstallerFile) return false;
  return status == UpdatStatus.readyToInstall ||
      status == UpdatStatus.dismissed;
}

/// כשל בשיגור המתקין חייב להשאיר את אוצריא פתוחה עם מצב שגיאה לניסיון חוזר —
/// סגירה בכל מקרה (ההתנהגות הישנה) תוקעת את המשתמש בלי מתקין רץ ובלי אוצריא.
@visibleForTesting
bool shouldDestroyWindowAfterInstallNow({required bool installerLaunched}) =>
    installerLaunched;

/// בוחר את קובץ העדכון המתאים ל-Windows מתוך נכסי ה-release.
///
/// בהתקנה רגילה (exe) נבחר המתקין הרגיל — הוא מזהה שדרוג מגרסה קיימת
/// ומתקין את עצמו ברקע ללא אשף, משמר את ההגדרות ומפעיל את אוצריא מחדש
/// בסיום — כך שהעדכון מתבצע כולו מתוך התוכנה. קבצי `full` (עם ספרייה
/// מצורפת) לעולם אינם נבחרים לעדכון.
///
/// [isArmMachine] — המעבד (לא התהליך) קובע את הארכיטקטורה: במחשב ARM
/// מועדף נכס `arm64` וגם התקנת x64 קיימת תשודרג אליו (זה מסלול המעבר
/// היחיד מהאמולציה); בהיעדרו נופלים ל-x64 שעובד באמולציה. במחשב x64
/// נכסי `arm64` לעולם אינם נבחרים.
@visibleForTesting
String? pickWindowsAssetUrl(
  List<Map<String, dynamic>> assets, {
  required String preferredFormat, // 'exe' | 'zip'
  required bool isArmMachine,
}) {
  String? exe;
  String? zip;
  String? armExe;
  String? armZip;

  for (final asset in assets) {
    final name = (asset['name'] as String).toLowerCase();
    final url = asset['browser_download_url'] as String;
    final isWindowsAsset =
        name.contains('win') ||
        name.contains('windows') ||
        name.endsWith('.exe');
    if (!isWindowsAsset) continue;
    if (name.contains('full')) continue;
    if (isDownloadAssistantAsset(name)) continue;
    // חבילת עדכון דיפרנציאלי היא zip חלקי באותו release, לא גרסה ניידת.
    if (name.startsWith('otzaria-update-')) continue;

    final isArmAsset = _windowsAssetArchitecture(name) == 'arm64';
    if (name.endsWith('.exe')) {
      if (isArmAsset) {
        armExe ??= url;
      } else {
        exe ??= url;
      }
    } else if (name.endsWith('.zip')) {
      if (isArmAsset) {
        armZip ??= url;
      } else {
        zip ??= url;
      }
    }
  }

  if (isArmMachine) {
    if (preferredFormat == 'zip') {
      return armZip ?? armExe ?? zip ?? exe;
    }
    return armExe ?? armZip ?? exe ?? zip;
  }

  if (preferredFormat == 'zip') {
    return zip ?? exe;
  }
  return exe ?? zip;
}

String _windowsAssetArchitecture(String assetName) {
  final name = assetName.toLowerCase();
  return name.contains('arm64') || name.contains('aarch64') ? 'arm64' : 'x64';
}

/// טוען את מניפסט הקבצים של ה-ZIP שנבחר מאותה רשימת נכסים חתומה.
@visibleForTesting
Future<({String architecture, Map<String, String>? signedFileHashes})>
prepareWindowsPortableUpdate(
  ReleaseVerifier verifier,
  String assetName,
) async {
  final architecture = _windowsAssetArchitecture(assetName);
  final bytes = await verifier.fetchVerifiedAsset(
    'otzaria-app-files-windows-$architecture.json',
    maxBytes: kMaxSignedListBytes,
    platforms: const ['windows'],
    architectures: [architecture],
  );
  return (
    architecture: architecture,
    signedFileHashes: bytes == null ? null : parseSignedAppFileHashes(bytes),
  );
}

/// בוחר את נכס העדכון המתאים ל-macOS מתוך נכסי ה-release.
///
/// כשהאפליקציה מסוגלת לעדכון עצמי ([selfUpdateCapable], כלומר רצה מ-bundle
/// רגיל — לא Translocation ולא DMG; הרשאת הכתיבה בפועל נבדקת בסקריפט העדכון
/// בזמן ההחלפה) — מעדיפים את ה-zip של האפליקציה בלבד
/// (`otzaria-macos.zip`), שמוחלף ברקע על ידי סקריפט העדכון. אחרת בוחרים
/// **רק** DMG, שנפתח להתקנה ידנית בגרירה: zip ללא עדכון עצמי הוא נתיב
/// שבור — הוא אינו מחולץ ב-Dart במאק (ראה `downloadReleaseFile`) ולכן
/// `openInstaller` ייכשל עליו. קבצי `full` לעולם אינם נבחרים — הם חבילות
/// ספרייה מלאות ולא עדכוני תוכנה.
@visibleForTesting
String? pickMacAssetUrl(
  List<Map<String, dynamic>> assets, {
  required bool selfUpdateCapable,
}) {
  String? zip;
  String? dmg;

  for (final asset in assets) {
    final name = (asset['name'] as String).toLowerCase();
    final url = asset['browser_download_url'] as String;
    final isMacAsset =
        name.contains('macos') ||
        name.contains('darwin') ||
        name.contains('mac');
    if (!isMacAsset) continue;
    if (name.contains('full')) continue;
    if (isDownloadAssistantAsset(name)) continue;

    if (name.endsWith('.zip')) zip ??= url;
    if (name.endsWith('.dmg')) dmg ??= url;
  }

  if (selfUpdateCapable) {
    return zip ?? dmg;
  }
  return dmg;
}

/// בוחר את נכס העדכון ל-Linux: חבילת DEB, אחריה RPM, ובהיעדר שתיהן ZIP
/// של Linux — רק בארכיטקטורה של המכונה. מסייע ההורדה לעולם אינו נבחר.
///
/// הנכס ל-x64 אינו מסומן בשמו, ולכן ARM מזוהה לפי `arm64`/`aarch64` בלבד.
/// בהתקנה ניידת ([isPortableInstall]) אין נכס כזה: deb היה מתקין עותק
/// נפרד ב-/opt, והעותק שהמשתמש מריץ לא היה מתעדכן לעולם.
@visibleForTesting
String? pickLinuxAssetUrl(
  List<Map<String, dynamic>> assets, {
  required bool isArm64,
  bool isPortableInstall = false,
}) {
  if (isPortableInstall) return null;
  String? firstWhere(bool Function(String name) matches) {
    for (final asset in assets) {
      final name = (asset['name'] as String).toLowerCase();
      if (isDownloadAssistantAsset(name)) continue;
      final isArmAsset = name.contains('arm64') || name.contains('aarch64');
      if (isArmAsset != isArm64) continue;
      if (matches(name)) return asset['browser_download_url'] as String;
    }
    return null;
  }

  return firstWhere((n) => n.endsWith('.deb')) ??
      firstWhere((n) => n.endsWith('.rpm')) ??
      firstWhere(
        (n) => (n.contains('linux') || n.contains('gnu')) && n.endsWith('.zip'),
      );
}

/// האם ה-URL מצביע על מתקין Windows שמתקין שדרוג בשקט.
///
/// כל מתקיני ה-exe מזהים שדרוג מגרסה קיימת ומתקינים ברקע, והעדכון תמיד
/// לגרסה חדשה מהנוכחית — לכן כל exe שנבחר הוא כזה. ההכרעה לפי ה-URL
/// (שמשמר את שם הנכס ב-release) ולא לפי הקובץ שהורד, כי שם הקובץ המקומי
/// אחיד (`otzaria-<version>.exe`).
@visibleForTesting
bool isSilentWindowsInstallerUrl(String url) {
  final name = url.split('/').last.toLowerCase();
  return name.endsWith('.exe');
}

/// מחליף את הורדת קובצי החתימה בבדיקות (ללא רשת).
@visibleForTesting
ReleaseFileFetcher? releaseFileFetcherForTesting;

/// מחליף את הטביעות המקובעות בבדיקות — כך אפשר להריץ את כל זרימת העדכון עם מפתח בדיקה
/// בלי לקבע מפתח ייצור.
@visibleForTesting
List<String>? releasePinsForTesting;

/// מה הקובץ שהורד חייב להיות לפי הסיווג **החתום**: מערכת ההפעלה והארכיטקטורה. נכס x64 שהוגש
/// להתקנת ARM64 (או להפך) נדחה גם כשהוא חתום כהלכה. ב-Windows על ARM מותר גם x64 (אמולציה);
/// ב-macOS הנכס universal.
@visibleForTesting
({List<String> platforms, List<String> architectures}) releaseAssetConstraints({
  required String operatingSystem,
  required bool isArm64Machine,
}) => switch (operatingSystem) {
  'windows' => (
    platforms: const ['windows'],
    architectures: isArm64Machine ? const ['arm64', 'x64'] : const ['x64'],
  ),
  'linux' => (
    platforms: const ['linux'],
    architectures: [isArm64Machine ? 'arm64' : 'x64'],
  ),
  'macos' => (platforms: const ['macos'], architectures: const ['universal']),
  _ => (platforms: [operatingSystem], architectures: const ['x64']),
};

/// שומר את הריליס שנבחר מ-Latest כדי שהיומן והמתקין יתייחסו לאותה בנייה.
@visibleForTesting
final Map<String, Map<String, dynamic>> releaseCacheForTesting = {};

/// מקור העדכון היחיד; ריליסים אחרים אינם מועמדים גם כשמספרם גבוה יותר.
@visibleForTesting
Future<Map<String, dynamic>?> fetchLatestAppRelease() async {
  final response = await http
      .get(
        Uri.parse(
          'https://api.github.com/repos/$_githubOwner/$_githubRepository/releases/latest',
        ),
      )
      .timeout(_kGithubTimeout);
  if (response.statusCode == 404) return null;
  if (response.statusCode != 200) {
    throw StateError('Latest release request failed (${response.statusCode})');
  }
  final release = (jsonDecode(response.body) as Map).cast<String, dynamic>();
  final tag = release['tag_name'];
  if (release['draft'] == true ||
      release['prerelease'] == true ||
      tag is! String ||
      !RegExp(
        r'^v?\d+\.\d+\.\d+(?:\.\d+)?(?:\+\d{1,9})?$',
      ).hasMatch(tag)) {
    throw const FormatException('Invalid latest release');
  }
  return release;
}

Future<Map<String, dynamic>> _fetchRelease(String version) async {
  final cached = releaseCacheForTesting[version];
  if (cached != null) return cached;
  final release = await fetchLatestAppRelease();
  if (release == null ||
      _normalizeVersion(release['tag_name'] as String) != version) {
    throw StateError('Release is no longer Latest');
  }
  releaseCacheForTesting[version] = release;
  return release;
}

/// בונה URL לקובץ raw בריפו, צמוד לתג הספציפי של ה-release.
/// שימוש ב-`pathSegments` שומר על מספר הבנייה ועל תווי יוניקוד בנתיב.
@visibleForTesting
Uri rawAssetUrlForTag(String tagName, String relativePath) {
  final segments = <String>[
    _githubOwner,
    _githubRepository,
    'refs',
    'tags',
    tagName,
    ...relativePath.split('/'),
  ];
  return Uri(
    scheme: 'https',
    host: 'raw.githubusercontent.com',
    pathSegments: segments,
  );
}

final _changelogHeadingPattern = RegExp(
  r'^\s*(?:(?:#{1,6}|[*-])\s*)?\*{0,2}v?(\d+(?:\.\d+){1,3}(?:[-+][^\s*]+)?)\*{0,2}\s*$',
);

class _ParsedVersion implements Comparable<_ParsedVersion> {
  final int major;
  final int minor;
  final int patch;
  final int hotfix;

  const _ParsedVersion(this.major, this.minor, this.patch, this.hotfix);

  @override
  int compareTo(_ParsedVersion other) {
    final majorCompare = major.compareTo(other.major);
    if (majorCompare != 0) return majorCompare;

    final minorCompare = minor.compareTo(other.minor);
    if (minorCompare != 0) return minorCompare;

    final patchCompare = patch.compareTo(other.patch);
    if (patchCompare != 0) return patchCompare;

    return hotfix.compareTo(other.hotfix);
  }

  bool operator >(_ParsedVersion other) => compareTo(other) > 0;

  bool operator <=(_ParsedVersion other) => compareTo(other) <= 0;

  @override
  String toString() =>
      hotfix > 0 ? '$major.$minor.$patch.$hotfix' : '$major.$minor.$patch';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ParsedVersion &&
          runtimeType == other.runtimeType &&
          major == other.major &&
          minor == other.minor &&
          patch == other.patch &&
          hotfix == other.hotfix;

  @override
  int get hashCode => Object.hash(major, minor, patch, hotfix);
}

/// בוחר פורמט עדכון לפי סוג ההתקנה: מתקין (`exe`) לאפליקציה מותקנת, או
/// חבילה ניידת (`zip`) לחילוץ ידני.
@visibleForTesting
String preferredWindowsFormatForInstall({required bool isInstalledApp}) =>
    isInstalledApp ? 'exe' : 'zip';

/// זיהוי פורמט העדכון ב-Windows. אם הוגדר INSTALL_KIND בזמן build - משתמש בו;
/// אחרת לפי האות האחיד [AppPaths.isPortable] (קובץ portable.marker ליד ה-EXE):
/// נייד → zip, מותקן (admin או per-user) → מתקין exe.
String _preferredWindowsFormat() {
  if (!Platform.isWindows) return 'unknown';
  if (_kInstallKind != 'auto') return _kInstallKind; // 'exe' | 'zip'
  return preferredWindowsFormatForInstall(isInstalledApp: !AppPaths.isPortable);
}

String _normalizeVersion(String version) {
  var normalized = version.trim();
  if (normalized.startsWith('v')) {
    normalized = normalized.substring(1);
  }

  final plusIndex = normalized.indexOf('+');
  if (plusIndex != -1) {
    normalized = normalized.substring(0, plusIndex);
  }

  return normalized;
}

_ParsedVersion? _tryParseVersion(String version) {
  final core = _normalizeVersion(version).split('-').first;
  final parts = core.split('.');
  if (parts.length < 2 || parts.length > 4) return null;

  final major = int.tryParse(parts[0]);
  final minor = int.tryParse(parts[1]);
  final patch = parts.length >= 3 ? int.tryParse(parts[2]) : 0;
  final hotfix = parts.length == 4 ? int.tryParse(parts[3]) : 0;
  if (major == null || minor == null || patch == null || hotfix == null) {
    return null;
  }

  return _ParsedVersion(major, minor, patch, hotfix);
}

/// האם [latestVersion] חדשה מ-[currentVersion]; גרסה שאינה ניתנת לפענוח אינה עדכון.
@visibleForTesting
bool isNewerReleaseVersion({
  required String latestVersion,
  required String currentVersion,
}) {
  final latest = _tryParseVersion(latestVersion);
  final current = _tryParseVersion(currentVersion);
  return latest != null && current != null && latest > current;
}

/// מחזירה את פריטי יומן השינויים שבין הגרסה הנוכחית לגרסה הזמינה.
@visibleForTesting
String changelogBetweenVersionsForUpdateDialog({
  required String changelog,
  required String currentVersion,
  required String latestVersion,
}) {
  final current = _tryParseVersion(currentVersion);
  final latest = _tryParseVersion(latestVersion);
  if (current == null || latest == null || latest <= current) {
    return changelog;
  }

  final lines = changelog.split('\n');
  final selected = <String>[];
  var includeCurrentSection = false;
  var sawVersionHeading = false;

  for (final line in lines) {
    final match = _changelogHeadingPattern.firstMatch(line);
    if (match != null) {
      sawVersionHeading = true;
      final headingVersion = _tryParseVersion(match.group(1)!);
      includeCurrentSection =
          headingVersion != null &&
          headingVersion > current &&
          headingVersion <= latest;

      if (includeCurrentSection) {
        if (selected.isNotEmpty && selected.last.trim().isNotEmpty) {
          selected.add('');
        }
        selected.add(line);
      }
      continue;
    }

    if (!sawVersionHeading) {
      continue;
    }

    if (includeCurrentSection) {
      selected.add(line);
    }
  }

  final result = selected.join('\n').trim();
  if (result.isEmpty) {
    return 'לא נמצאו פריטי יומן שינויים בין גרסה $currentVersion לגרסה $latestVersion.';
  }
  return result;
}

/// תיקיית העבודה של מנגנון העדכון. קובץ ההתקנה הוא קובץ זמני של אוצריא ולא
/// הורדה של המשתמש — הורדה לתיקיית ההורדות שלו הותירה שם קבצי מתקין כבדים
/// שאיש אינו מנקה.
@visibleForTesting
Directory updateWorkingDirectory() =>
    _privateUpdateDirectory ??
    Directory(p.join(Directory.systemTemp.path, 'otzaria_update'));

/// נקבע כשהשם הקבוע בתיקיית ה-temp אינו שלנו (תיקייה שנוצרה מראש בידי משתמש אחר, קישור):
/// אז העדכון עובד בתיקייה אקראית פרטית ולא ב-/tmp/otzaria_update שמישהו אחר שולט בה.
Directory? _privateUpdateDirectory;

@visibleForTesting
void resetPrivateUpdateDirectoryForTesting() => _privateUpdateDirectory = null;

/// מחזירה נתיב חדש לקובץ העדכון, ומנקה תחילה שאריות מהורדות קודמות.
@visibleForTesting
Future<File> prepareUpdateInstallerFile({
  required String version,
  required String extension,
}) async {
  var dir = updateWorkingDirectory();
  if (FileSystemEntity.isLinkSync(dir.path)) {
    // קישור בשם הקבוע (התקפת symlink ב-/tmp): מוחקים את הקישור בלבד, לא את היעד.
    try {
      Link(dir.path).deleteSync();
    } catch (_) {}
  } else if (dir.existsSync()) {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // שארית נעולה (מתקין קודם שעדיין רץ) אינה סיבה להכשיל את העדכון.
    }
  }
  await dir.create(recursive: true);
  if (!await isPrivateDirectory(dir)) {
    if (!Platform.isWindows) await Process.run('chmod', ['700', dir.path]);
    if (!await isPrivateDirectory(dir)) {
      // התיקייה אינה שלנו ואי אפשר לנעול אותה: עובדים בתיקייה אקראית פרטית (mkdtemp, 0700).
      dir = _privateUpdateDirectory = await createPrivateDirectory(
        Directory.systemTemp,
      );
    }
  }
  return File(p.join(dir.path, 'otzaria-$version.$extension'));
}

/// האם בדיקת עדכונים חסומה כרגע (מצב מנותק או שעדכוני תוכנה כובו בהגדרות).
bool updateCheckBlocked({
  required bool isOfflineMode,
  required bool updatesEnabled,
}) => isOfflineMode || !updatesEnabled;

/// הודעת הכשל להצגה אחרי בדיקת עדכון שנכשלה, או `null` כשאין להציג דבר:
/// כששרת העדכונים אינו נגיש (אין רשת, או שהרשת מסננת אותו) זו אינה תקלה של
/// אוצריא ואין למשתמש מה לעשות איתה.
@visibleForTesting
String? updateCheckFailureMessage({
  required bool isNetworkError,
  required bool isSourceReachable,
}) {
  if (!isSourceReachable) return null;
  return isNetworkError
      ? LibraryMessages.updateCheckNetworkError
      : LibraryMessages.updateCheckError;
}

/// השהיה עד הניסיון החוזר ה-[attempt] אחרי בדיקה שנכשלה בהיעדר אינטרנט;
/// `null` = די בניסיונות.
@visibleForTesting
Duration? offlineRecheckDelay(int attempt) => switch (attempt) {
  0 => const Duration(minutes: 2),
  1 => const Duration(minutes: 5),
  2 => const Duration(minutes: 15),
  _ => null,
};

/// המרווח המזערי בין בדיקות עדכון שמופעלות בחזרת החלון ממיזעור או מהשינה
/// (issue #7351): מי שמשאיר את אוצריא פתוחה ימים יקבל עדכון בלי להפעיל
/// מחדש, בלי שכל מעבר בין חלונות ישלח בקשה.
@visibleForTesting
const resumeUpdateCheckInterval = Duration(hours: 6);

/// השעון של מנגנון הבדיקה בחזרה; מוחלף בבדיקות.
@visibleForTesting
DateTime Function() updateCheckNow = DateTime.now;

/// האם הגיעה בדיקה אוטומטית כשהחלון חוזר לפעילות, בלי להפריע לעדכון קיים.
@visibleForTesting
bool shouldCheckForUpdateOnResume({
  required UpdatStatus status,
  required bool autoCheckDue,
  required DateTime? lastCheckAttempt,
  required DateTime now,
}) {
  if (!autoCheckDue ||
      (status != UpdatStatus.upToDate && status != UpdatStatus.error)) {
    return false;
  }
  if (lastCheckAttempt == null) return true;
  final elapsed = now.difference(lastCheckAttempt);
  // שעון שהוזז אחורה אסור שיחסום בדיקות לתמיד.
  return elapsed.isNegative || elapsed >= resumeUpdateCheckInterval;
}

/// האם להריץ בדיקת עדכון מחדש לאחר שינוי הגדרות: רק במעבר מחסימה לזמינות,
/// וכשאין בדיקה/הורדה/התקנה בעיצומן (upToDate הוא גם המצב שנקבע בעת חסימה).
@visibleForTesting
bool shouldRecheckAfterUnblock({
  required bool wasBlocked,
  required bool isBlocked,
  required UpdatStatus status,
}) => wasBlocked && !isBlocked && status == UpdatStatus.upToDate;
