import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// כותב [text] ל-[target] דרך קובץ זמני ושינוי שם, כך שקריסה באמצע אינה
/// משאירה קובץ חלקי. השם הזמני ייחודי, ולכן כותבים מקבילים אינם מתנגשים.
Future<void> writeTextAtomically(File target, String text) async {
  final suffix =
      '$pid-${DateTime.now().microsecondsSinceEpoch}-'
      '${Random().nextInt(1 << 32)}';
  final temporary = File('${target.path}.$suffix.tmp');
  try {
    await temporary.writeAsString(text, encoding: utf8, flush: true);
    await temporary.rename(target.path);
    await _deleteStaleTemporaries(target);
  } catch (_) {
    try {
      if (await temporary.exists()) await temporary.delete();
    } catch (_) {}
    rethrow;
  }
}

/// קובץ זמני יתום (קריסה באמצע כתיבה) נמחק בכתיבה הבאה לאותו יעד, כשהוא ישן
/// מספיק כדי שאינו של כותב מקביל. best-effort.
Future<void> _deleteStaleTemporaries(File target) async {
  try {
    final prefix = '${p.basename(target.path)}.';
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    await for (final entity in target.parent.list()) {
      final name = p.basename(entity.path);
      if (entity is! File ||
          !name.startsWith(prefix) ||
          !name.endsWith('.tmp')) {
        continue;
      }
      if ((await entity.lastModified()).isBefore(cutoff)) await entity.delete();
    }
  } catch (_) {}
}
