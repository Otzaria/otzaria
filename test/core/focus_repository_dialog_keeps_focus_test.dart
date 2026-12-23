import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/plugins/services/plugin_webview_focus.dart';

/// #8051: חלון החיפוש / האיתור נפתח והסמן לא בשדה.
/// כל פתיחה של חלון כזה עוברת ב-[FocusRepository.registerActiveRestorer].
/// משם המקלדת של המערכת חוזרת ל-Flutter, ובקשת מיקוד של אזור קריאה מתחת
/// לחלון מחכה עד שהחלון נסגר ולא לוקחת ממנו את הפוקוס.
void main() {
  late FocusRepository repo;
  var returned = 0;

  setUp(() {
    repo = FocusRepository();
    repo.resetForTesting();
    returned = 0;
    debugReturnKeyboardToFlutter = () => returned++;
  });
  tearDown(() => debugReturnKeyboardToFlutter = null);

  FocusRestorer openDialog({bool Function()? canRestore}) =>
      repo.registerActiveRestorer(
        restore: () {},
        canRestore: canRestore ?? () => true,
      );

  Future<void> nextFrame(WidgetTester tester) async {
    tester.binding.scheduleFrame();
    await tester.pump();
  }

  test('opening a dialog returns the keyboard from a WebView to Flutter', () {
    openDialog();
    expect(returned, 1);
  });

  testWidgets(
    'a reading area below an open dialog gets the focus only after it closes',
    (tester) async {
      var requested = 0;
      final tab = Object();
      repo.registerTabContentFocusRequester(tab, () => requested++);
      final dialog = openDialog();
      expect(repo.requestTabContentFocus(tab), isFalse);
      await nextFrame(tester);
      expect(requested, 0, reason: 'The search field keeps the focus');
      repo.unregisterActiveRestorer(dialog);
      await nextFrame(tester);
      expect(requested, 1, reason: 'A book opened from the dialog gets keys');
      expect(repo.requestTabContentFocus(tab), isTrue);
      expect(requested, 2);
    },
  );

  testWidgets(
    'a tab that finishes loading under an open dialog does not take the focus',
    (tester) async {
      var requested = 0;
      final tab = Object();
      // הטאב עוד נטען: הבקשה נזכרת עד שאזור הקריאה נרשם.
      expect(repo.requestTabContentFocus(tab), isFalse);
      final dialog = openDialog();
      repo.registerTabContentFocusRequester(tab, () => requested++);
      await nextFrame(tester);
      expect(requested, 0, reason: 'The search field keeps the focus');
      repo.unregisterActiveRestorer(dialog);
      await nextFrame(tester);
      expect(requested, 1, reason: 'The reader is focused after the dialog');
    },
  );

  test(
    'a closed dialog that is still registered does not block the reader',
    () {
      var requested = 0;
      final tab = Object();
      repo.registerTabContentFocusRequester(tab, () => requested++);
      openDialog(canRestore: () => false);
      expect(repo.requestTabContentFocus(tab), isTrue);
      expect(requested, 1);
    },
  );
}
