import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/app_paths.dart';

/// ספרים שסימוניהם ממתינים לבדיקה: מפתחות, או [all] לכל הספרים.
typedef MarkerPendingBooks = ({Set<String> keys, bool all});

/// הבדיקות שנרשמו ועוד לא הסתיימו, בקובץ קטן ליד מסד המרקר: בדיקה שנקטעה
/// רצה בהפעלה הבאה. נקרא רק כשיש בו צורך, ולא בעליית התוכנה.
class MarkerPendingChecks {
  MarkerPendingChecks({Future<String> Function()? path})
    : _path = path ?? _defaultPath;

  final Future<String> Function() _path;

  /// כתיבות בזו אחר זו, כדי שהישנה לא תדרוס את החדשה.
  Future<void> _writes = Future.value();

  /// נקבע פעם אחת: בדיקת התיקייה כותבת קובץ ניסיון.
  static Future<String>? _resolvedPath;
  static Future<String> _defaultPath() => _resolvedPath ??=
      AppPaths.resolveNotesDbPath('marker_pending_checks.json');

  /// מה שנשמר; קובץ חסר או פגום — אין דבר.
  Future<MarkerPendingBooks> read() async {
    await _writes;
    try {
      final file = File(await _path());
      if (!await file.exists()) return (keys: <String>{}, all: false);
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return (keys: <String>{}, all: false);
      final keys = decoded['keys'];
      return (
        keys: {
          if (keys is List)
            for (final key in keys)
              if (key is String) key,
        },
        all: decoded['all'] == true,
      );
    } catch (error) {
      debugPrint('MarkerPendingChecks: reading failed: $error');
      return (keys: <String>{}, all: false);
    }
  }

  /// שומר את [pending]; כשאין דבר הקובץ נמחק.
  Future<void> write(MarkerPendingBooks pending) {
    final keys = pending.all
        ? const <String>[]
        : (pending.keys.toList()..sort());
    final all = pending.all;
    return _writes = _writes.then((_) async {
      try {
        final file = File(await _path());
        if (!all && keys.isEmpty) {
          if (await file.exists()) await file.delete();
          return;
        }
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(
          jsonEncode({'all': all, 'keys': keys}),
          flush: true,
        );
        await temp.rename(file.path);
      } catch (error) {
        debugPrint('MarkerPendingChecks: saving failed: $error');
      }
    });
  }
}
