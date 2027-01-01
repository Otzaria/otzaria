import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/utils/file/system_font_locator_io.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/ttc_fixture.dart';

/// ה-uid האמיתי של התהליך, נקרא ישירות מהקרנל ולא דרך קוד האפליקציה.
String _linuxUid() =>
    File('/proc/self/status')
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('Uid:'))
        .split(RegExp(r'\s+'))[1];

String _expected(String name) =>
    Platform.isLinux ? '$name-${_linuxUid()}' : name;

// בלינוקס /tmp משותף לכל המשתמשים. תיקייה בשם קבוע שמשתמש אחר יצר (0755)
// אינה ניתנת לכתיבה למשתמש השני.
void main() {
  test('גיבוי ה-DB בזמן עדכון ספרייה בתיקייה פרטית למשתמש', () {
    // משתמש שני: העברת seforim.db לגיבוי נכשלה ב-Permission denied, וכל
    // התקנה או עדכון שמגבים את ה-DB נכשלו.
    expect(
      p.dirname(EmptyLibraryBloc.dbBackupDirPath),
      Directory.systemTemp.path,
    );
    expect(
      p.basename(EmptyLibraryBloc.dbBackupDirPath),
      _expected('otzaria_db_backup'),
    );
  });

  test('מטמון ה-faces של אוספי גופנים בתיקייה פרטית למשתמש', () async {
    // משתמש שני: החילוץ נכשל בשקט, והוחזר נתיב האוסף — כלומר ה-face הראשון
    // באוסף במקום הגופן שנבחר.
    final directory = Directory.systemTemp.createTempSync('otzaria-ttc-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/user-temp.ttc';
    File(path).writeAsBytesSync(
      buildCollection([
        File('fonts/Tinos-Regular.ttf').readAsBytesSync(),
        File('fonts/ShofarRegular.ttf').readAsBytesSync(),
      ]),
    );
    final extracted = await faceFilePath(path, 1);
    expect(extracted, isNot(path));
    expect(p.dirname(p.dirname(extracted)), Directory.systemTemp.path);
    expect(p.basename(p.dirname(extracted)), _expected('otzaria_font_faces'));
  });
}
