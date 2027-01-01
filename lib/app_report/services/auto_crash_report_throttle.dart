import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:path/path.dart' as p;

/// מגביל דיווחי קריסה אוטומטיים: פעם אחת לכל חתימה בכל גרסה, ועד 3 ביום.
class AutoCrashReportThrottle {
  AutoCrashReportThrottle({required this.filePath, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// קובץ ברירת המחדל, ליד errors.txt.
  factory AutoCrashReportThrottle.defaultLocation({
    DateTime Function()? clock,
  }) => AutoCrashReportThrottle(
    filePath: p.join(
      p.dirname(ErrorLogFile.resolvePath()),
      'app_report_throttle.json',
    ),
    clock: clock,
  );

  static const int maxPerDay = 3;

  final String filePath;
  final DateTime Function() _clock;

  /// האם מותר לשלוח דיווח אוטומטי על [signatureHash] בגרסה [appVersion].
  Future<bool> canReport({
    required String signatureHash,
    required String appVersion,
  }) async {
    final state = await _read();
    final sent = (state['signatures'] as Map)[appVersion];
    if (sent is List && sent.contains(signatureHash)) return false;
    final today = (state['days'] as Map)[_today()];
    return !(today is int && today >= maxPerDay);
  }

  /// רושם דיווח אוטומטי שנשלח (או נשמר בתור).
  Future<void> recordReported({
    required String signatureHash,
    required String appVersion,
  }) async {
    final state = await _read();
    // רק הגרסה הנוכחית והיום הנוכחי רלוונטיים; השאר נזרק כדי שהקובץ לא יגדל.
    final signatures = state['signatures'] as Map;
    final list = <String>{
      ...((signatures[appVersion] as List?) ?? const []).whereType<String>(),
      signatureHash,
    }.toList();
    final days = state['days'] as Map;
    final today = _today();
    final count = (days[today] is int ? days[today] as int : 0) + 1;
    final updated = {
      'signatures': {appVersion: list},
      'days': {today: count},
    };
    try {
      final file = File(filePath);
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(updated), flush: true);
    } catch (error) {
      debugPrint('AutoCrashReportThrottle: write failed: $error');
    }
  }

  String _today() {
    final now = _clock();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  Future<Map<String, dynamic>> _read() async {
    try {
      final file = File(filePath);
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map && json['signatures'] is Map && json['days'] is Map) {
          return Map<String, dynamic>.from(json);
        }
      }
    } catch (_) {
      // קובץ פגום מתנהג כריק.
    }
    return {'signatures': <String, dynamic>{}, 'days': <String, dynamic>{}};
  }
}
