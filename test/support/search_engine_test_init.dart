import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';


/// מאתר את שורש חבילת המנוע דרך package_config.json (תחת `flutter test`
/// Isolate.resolvePackageUri מחזיר null, ולכן קוראים את הקובץ ישירות;
/// ה-CWD של flutter test הוא שורש הפרויקט).
String? searchEnginePackageRoot() {
  final configFile = File('.dart_tool/package_config.json');
  if (!configFile.existsSync()) return null;
  final config = jsonDecode(configFile.readAsStringSync());
  final packages = config['packages'] as List<dynamic>;
  for (final package in packages) {
    if (package['name'] == 'otzaria_search_engine') {
      final rootUri = Uri.parse(package['rootUri'] as String);
      final resolved = rootUri.hasScheme
          ? rootUri
          : configFile.absolute.parent.uri.resolveUri(rootUri);
      return resolved.toFilePath();
    }
  }
  return null;
}

/// כל בניות המנוע הזמינות, ממוינות מהחדשה לישנה — קוד ה-FRB המחולל חייב
/// להתאים לספרייה (בדיקת content hash באתחול), ובנייה ישנה אסור שתסתיר עדכנית.
///
/// `flutter test` מריץ את ה-build hook של החבילה ומניח את הספרייה תחת
/// build/native_assets; נסרקים גם בניית cargo ידנית ופלטי הבנייה של האפליקציה.
List<String> searchEngineLibraryCandidates() {
  final explicitPath =
      Platform.environment['OTZARIA_SEARCH_ENGINE_LIBRARY_PATH'];
  if (explicitPath != null) return [explicitPath];
  const names = [
    'search_engine.dll',
    'libsearch_engine.so',
    'libsearch_engine.dylib',
  ];
  final packageRoot = searchEnginePackageRoot();
  final roots = <String>[
    for (final os in ['windows', 'linux', 'macos']) 'build/native_assets/$os',
    for (final profile in ['release', 'debug'])
      if (packageRoot != null) '$packageRoot/rust/target/$profile',
    for (final profile in ['Release', 'Debug'])
      'build/windows/x64/runner/$profile',
    for (final profile in ['release', 'debug'])
      'build/linux/x64/$profile/bundle/lib',
  ];

  // במק הספרייה נארזת ב-framework בתוך האפליקציה, והבינארי שבו חסר סיומת.
  final macFrameworks = [
    for (final profile in ['Release', 'Debug'])
      if (Directory('build/macos/Build/Products/$profile').existsSync())
        for (final app
            in Directory(
              'build/macos/Build/Products/$profile',
            ).listSync().whereType<Directory>().where(
              (d) => d.path.endsWith('.app'),
            ))
          '${app.path}/Contents/Frameworks/search_engine.framework/search_engine',
  ];

  final candidates = <File>[];
  for (final root in roots) {
    for (final name in names) {
      final path = '$root/$name'.replaceAll('\\', '/').replaceAll('//', '/');
      final file = File(path);
      if (file.existsSync()) {
        candidates.add(file);
      }
    }
  }
  candidates.addAll(macFrameworks.map(File.new).where((f) => f.existsSync()));
  candidates.sort(
    (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
  );
  return [for (final file in candidates) file.path];
}

/// תיקיית העותקים שהטסטים טוענים ממנה. הבנייה לעולם אינה כותבת לכאן.
const String _testLoadDir = 'build/test_engine';

String _fileName(String path) {
  final separator = path.lastIndexOf(RegExp(r'[/\\]'));
  return separator < 0 ? path : path.substring(separator + 1);
}

/// מעתיק את הספרייה לנתיב פרטי לטסטים ומחזיר אותו. tester שנשאר תלוי אחרי
/// ריצה מחזיק נעול את הקובץ שטען, ועל פלט הבנייה זה מפיל כל בנייה הבאה.
String? _testLoadCopy(String source) {
  try {
    final file = File(source);
    final stat = file.statSync();
    final fileName = _fileName(source);
    final dot = fileName.lastIndexOf('.');
    final base = dot < 0 ? fileName : fileName.substring(0, dot);
    final extension = dot < 0 ? '' : fileName.substring(dot);
    // גרסת הבנייה בשם הקובץ: עותק חדש נוצר לצד הישן במקום לדרוס אותו נעול.
    final stamp = '${stat.modified.millisecondsSinceEpoch}_${stat.size}';
    final targetName = '${base}_$stamp$extension';
    final target = File('$_testLoadDir/$targetName');
    if (target.existsSync()) return target.path;

    Directory(_testLoadDir).createSync(recursive: true);
    final temp = File('$_testLoadDir/$base.$pid$extension.tmp');
    file.copySync(temp.path);
    try {
      temp.renameSync(target.path);
    } catch (_) {
      // tester מקביל הקדים אותנו — העותק שלו זהה בתוכנו.
      try {
        temp.deleteSync();
      } catch (_) {}
    }
    return target.existsSync() ? target.path : null;
  } catch (_) {
    return null;
  }
}

/// מוחק עותקים של בניות קודמות, מכל מקור (cargo או framework של מק). קובץ
/// שטוען אותו כרגע tester אחר אינו נמחק.
void _pruneStaleCopies(String keepName) {
  final copyName = RegExp(r'^(?:lib)?search_engine_\d+_\d+(?:\.\w+)?$');
  for (final entity in Directory(_testLoadDir).listSync()) {
    if (entity is! File) continue;
    final name = _fileName(entity.path);
    if (name == keepName || !copyName.hasMatch(name)) continue;
    try {
      entity.deleteSync();
    } catch (_) {}
  }
}

/// אותו בינארי לכל isolates של טסט, כדי שישתפו את מצב המנוע התהליכי.
String? searchEngineLoadedLibraryPath;
import 'package:seforim_search/seforim_search.dart' show SeforimNative;

bool? _initResult;
Object? _lastInitError;

/// The native search engine's version once loaded, or null.
String? searchEngineLoadedLibraryPath;

/// Loads the native search engine (package:seforim_search, through its native
/// asset). Helpers such as `sanitizeQuery` / `splitQueryWords` and the
/// highlight matchers call into it, so their tests need the library; without
/// a build this returns `false` and those groups skip. Idempotent per isolate.
Future<bool> tryInitSearchEngine() async {
  if (_initResult != null) return _initResult!;
  try {
    searchEngineLoadedLibraryPath = SeforimNative.instance.nativeVersion;
    return _initResult = true;
  } catch (error) {
    _lastInitError = error;
    return _initResult = false;
  }
}

/// The skip message of test groups that need the native engine.
String get searchEngineSkipReason => _lastInitError == null
    ? 'the native search engine (seforim_search) was not found'
    : 'the native search engine (seforim_search) did not load: $_lastInitError';
