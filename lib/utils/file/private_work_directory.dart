import 'dart:io';

import 'package:meta/meta.dart';
import 'package:otzaria/update/private_directory_check.dart';
import 'package:otzaria/update/verified_artifact.dart';
import 'package:path/path.dart' as p;

/// תיקיית עבודה קבועה של אוצריא בשם [name]: קבצים זמניים ומטמונים שחלון משני
/// וההרצה הבאה צריכים למצוא באותו מקום (ניקוי שאריות מריצה שקרסה, grants של
/// תוסף ששמורים בין הרצות, מטמון גופנים).
///
/// ב-Windows, macOS ו-Android תיקיית הטמפ' של המערכת כבר פרטית למשתמש או
/// לאפליקציה, והתיקייה נשארת בה. בלינוקס `/tmp` משותף לכל המשתמשים, ושם קבוע
/// שם שייך למי שיצר אותו ראשון; לכן בלינוקס התיקייה במטמון של המשתמש
/// (`$XDG_CACHE_HOME/otzaria`, ובלעדיו `~/.cache/otzaria`). לפני שימוש יש לעבור
/// ב-[ensurePrivateWorkDirectory].
Directory privateWorkDirectory(String name) {
  final base =
      debugPrivateWorkDirectoryBase ?? (_isLinux ? _linuxCacheBase() : null);
  return Directory(p.join(base ?? Directory.systemTemp.path, name));
}

/// יוצרת את [dir] אם חסרה, ובלינוקס מוודאת שרק המשתמש הנוכחי נכנס אליה:
/// מצב 0700, בבעלותו ולא קישור. תיקייה שמישהו אחר יצר לפני כן לעולם אינה
/// בשימוש: נזרקת [FileSystemException] ואין חזרה בשקט לשם משותף.
Future<Directory> ensurePrivateWorkDirectory(
  Directory dir, {
  @visibleForTesting PosixOwnerSource owner = const StatOwnerSource(),
}) async {
  if (!_isLinux) return dir.create(recursive: true);
  // הבדיקה מריצה שלושה תהליכים (chmod, id, stat), ולכן פעם אחת לתיקייה;
  // קריאות מקבילות ממתינות לאותה בדיקה (קובץ הבדיקה של isPrivateDirectory משותף).
  if (_verified.contains(dir.path) && await dir.exists()) return dir;
  return _checking[dir.path] ??= _makePrivate(dir, owner).whenComplete(() {
    _checking.remove(dir.path);
  });
}

Future<Directory> _makePrivate(Directory dir, PosixOwnerSource owner) async {
  if (!await FileSystemEntity.isLink(dir.path)) {
    await dir.create(recursive: true);
    try {
      await Process.run('chmod', ['700', dir.path]);
    } on ProcessException {
      // isPrivateDirectory שלמטה דוחה תיקייה שלא ננעלה.
    }
  }
  if (!await isOwnedByCurrentUser(dir, owner: owner) ||
      !await isPrivateDirectory(dir)) {
    throw FileSystemException(
      'the directory is not private to the current user',
      dir.path,
    );
  }
  _verified.add(dir.path);
  return dir;
}

final Set<String> _verified = {};
final Map<String, Future<Directory>> _checking = {};

String? _linuxCacheBase() {
  final environment = Platform.environment;
  final xdg = environment['XDG_CACHE_HOME'];
  if (xdg != null && p.isAbsolute(xdg)) return p.join(xdg, 'otzaria');
  final home = environment['HOME'];
  if (home == null || home.isEmpty) return null;
  return p.join(home, '.cache', 'otzaria');
}

bool get _isLinux => debugPrivateWorkDirectoryIsLinux ?? Platform.isLinux;

/// בדיקות: שורש במקום המטמון של המשתמש.
@visibleForTesting
String? debugPrivateWorkDirectoryBase;

/// בדיקות: מסלול לינוקס גם במערכת אחרת, ולהפך.
@visibleForTesting
bool? debugPrivateWorkDirectoryIsLinux;

@visibleForTesting
void resetPrivateWorkDirectoryForTesting() {
  debugPrivateWorkDirectoryBase = null;
  debugPrivateWorkDirectoryIsLinux = null;
  _verified.clear();
  _checking.clear();
}
