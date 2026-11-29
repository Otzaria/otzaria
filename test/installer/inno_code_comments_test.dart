import 'dart:io';

import 'package:test/test.dart';

/// בקוד Pascal של Inno Setup הערה `{ ... }` נסגרת בסוגר המסולסל הראשון. הערה
/// שמזכירה קבוע כמו `({tmp}\x)` נסגרת באמצע, והשאר הוא שגיאת תחביר: ISCC נופל
/// ב-"Compiling [Code] section" בלי שום קשר לחתימה (download_assistant.iss, שורה 545).
/// הבדיקה סורקת את מקטע [Code] בכל סקריפט ומחפשת הערה כזאת: סוגר פותח בתוך
/// הערה שאחרי הסוגר הסוגר שלה נשאר טקסט על אותה שורה.
List<String> _brokenBraceComments(String name, String text) {
  final codeStart = text.indexOf('[Code]');
  if (codeStart < 0) return const [];
  final problems = <String>[];
  var line = '\n'.allMatches(text.substring(0, codeStart)).length + 1;
  var p = codeStart;
  while (p < text.length) {
    final c = text[p];
    if (c == '\n') {
      line++;
      p++;
    } else if (c == "'") {
      // מחרוזת: אינה חוצה שורות ב-Pascal.
      p++;
      while (p < text.length && text[p] != "'" && text[p] != '\n') {
        p++;
      }
      p++;
    } else if (text.startsWith('//', p)) {
      while (p < text.length && text[p] != '\n') {
        p++;
      }
    } else if (text.startsWith('(*', p)) {
      final end = text.indexOf('*)', p + 2);
      if (end < 0) break;
      line += '\n'.allMatches(text.substring(p, end)).length;
      p = end + 2;
    } else if (c == '{' && !text.startsWith('{#', p)) {
      final end = text.indexOf('}', p + 1);
      if (end < 0) break;
      final body = text.substring(p + 1, end);
      final lineEnd = text.indexOf('\n', end);
      final rest = text
          .substring(end + 1, lineEnd < 0 ? text.length : lineEnd)
          .trim();
      if (body.contains('{') && rest.isNotEmpty && !rest.startsWith('//')) {
        problems.add(
          '$name:$line: הערה נסגרת באמצע ("${body.trim()}}") ואחריה "$rest"',
        );
      }
      line += '\n'.allMatches(body).length;
      p = end + 1;
    } else {
      p++;
    }
  }
  return problems;
}

void main() {
  test(
    'הערות {…} במקטע [Code] אינן מכילות סוגר מסולסלים פנימי שסוגר אותן באמצע',
    () {
      final problems = <String>[];
      final files =
          Directory('installer')
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.iss'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);
      for (final f in files) {
        final text = f.readAsStringSync().replaceAll('\r\n', '\n');
        problems.addAll(_brokenBraceComments(f.uri.pathSegments.last, text));
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
    },
  );

  test('הסורק מזהה את הדפוס שהפיל את download_assistant.iss', () {
    const broken =
        '[Code]\nvar\n  { חלקים: ({tmp}\\Zmanenu) נכתב. }\n  X: Integer;\n';
    const fine = "[Code]\nvar\n  { ObjPos הוא '{'. }\n  X: Integer; // {tmp}\n";
    expect(_brokenBraceComments('t.iss', broken), hasLength(1));
    expect(_brokenBraceComments('t.iss', fine), isEmpty);
  });
}
