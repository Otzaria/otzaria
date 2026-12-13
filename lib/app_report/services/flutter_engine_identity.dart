import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// זהות `flutter_windows.dll` שליד התוכנה. בנייה מקומית עם מנוע לא מתוקן
/// קורסת בדרייברי GPU (#7061); ה-hash מאפשר לזהות זאת בדיווח.
class FlutterEngineIdentity {
  FlutterEngineIdentity._();

  /// ה-hash של המנוע המתוקן, שבניית ה-CI מעבירה ב-`--dart-define`.
  static const String pinnedSha256 = String.fromEnvironment(
    'OTZARIA_ENGINE_SHA256',
  );

  static Future<Map<String, dynamic>>? _cached;

  /// null מחוץ ל-Windows. ה-hash מחושב פעם אחת בתהליך, ב-isolate.
  static Future<Map<String, dynamic>?> collect() {
    if (!Platform.isWindows) return Future.value(null);
    return _cached ??=
        describe(
          p.join(p.dirname(Platform.resolvedExecutable), 'flutter_windows.dll'),
          pinnedSha256: pinnedSha256,
          buildMode: _buildMode,
        ).catchError((Object error) {
          _cached = null;
          throw error;
        });
  }

  static String get _buildMode => kReleaseMode
      ? 'release'
      : kProfileMode
      ? 'profile'
      : 'debug';

  /// `patched`: זהה למנוע המקובע; `notPatched`: שונה ממנו; `unverified`: בנייה
  /// בלי hash מקובע (מקומית), השוו ידנית ל-`.github/otzaria-engine/releases.json`.
  @visibleForTesting
  static Future<Map<String, dynamic>> describe(
    String dllPath, {
    required String pinnedSha256,
    required String buildMode,
  }) async {
    final file = File(dllPath);
    if (!await file.exists()) {
      return {'error': 'flutter_windows.dll not found', 'buildMode': buildMode};
    }
    final sha256Hex = await Isolate.run(() => _hashFile(dllPath));
    final String verdict;
    if (buildMode != 'release') {
      // Debug ו-Profile בונים בכוונה עם המנוע הרשמי (nativeModeScope).
      verdict = 'officialByDesign';
    } else if (pinnedSha256.isEmpty) {
      verdict = 'unverified';
    } else {
      verdict = sha256Hex == pinnedSha256.toLowerCase()
          ? 'patched'
          : 'notPatched';
    }
    return {
      'sha256': sha256Hex,
      'bytes': await file.length(),
      'buildMode': buildMode,
      'verdict': verdict,
      if (pinnedSha256.isNotEmpty) 'pinnedSha256': pinnedSha256,
    };
  }

  static Future<String> _hashFile(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();
}
