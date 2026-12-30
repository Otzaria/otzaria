import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// כל פתיחת קישור מחוץ לאוצריא עוברת ב-launchExternalUrl, שדורש סיסמה במצב
/// סייפר (issue #7990). קריאה ישירה ל-launchUrl עוקפת את מצב סייפר.
void main() {
  test('אין קריאה ישירה ל-launchUrl מחוץ ל-external_link_launcher', () {
    final direct = RegExp(r'(?<![\w.])launchUrl(String)?\(');
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path == 'lib/core/external_link_launcher.dart') continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();
        if (line.startsWith('//')) continue;
        // תוכנת אוצר החכמה המקומית במק (OtzarBook://) — לא דפדפן.
        if (line.contains('macBookUri(')) continue;
        if (direct.hasMatch(line)) offenders.add('$path:${i + 1}');
      }
    }
    expect(offenders, isEmpty);
  });
}
