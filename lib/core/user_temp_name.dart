import 'dart:io';

/// שם לתיקייה או לקובץ בטמפ' של המערכת, משותף לכל התהליכים של המשתמש (חלון
/// משני, ניקוי שאריות מריצה שקרסה) — ורק שלו.
///
/// בלינוקס `/tmp` משותף לכל המשתמשים, ותיקייה בשם קבוע שמשתמש אחר יצר (0755)
/// אינה ניתנת לכתיבה; לכן השם נושא את ה-uid. בשאר המערכות תיקיית הטמפ' כבר
/// פרטית למשתמש או לאפליקציה, והשם לא משתנה.
String userTempName(String name) =>
    _linuxUid == null ? name : '$name-$_linuxUid';

final String? _linuxUid = () {
  if (!Platform.isLinux) return null;
  try {
    return File('/proc/self/status')
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('Uid:'))
        .split(RegExp(r'\s+'))[1];
  } catch (_) {
    return null;
  }
}();
