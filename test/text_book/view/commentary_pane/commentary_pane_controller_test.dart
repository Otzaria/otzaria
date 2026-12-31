import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_pane/commentary_pane_controller.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// המצב המשותף של חלונית המפרשים, הקישורים וההערות בכל תצוגות הטקסט.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TextBookTab tab;
  late CommentaryPaneController pane;

  TextBookTab newTab() {
    final book = TextBook(title: 'ספר בדיקה');
    final bloc = StubTextBookBloc(
      TextBookLoaded.initial(
        book: book,
        index: 0,
        showLeftPane: false,
        splitView: true,
      ),
    );
    addTearDown(bloc.close);
    return TextBookTab(book: book, index: 0, blocOverride: bloc);
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tab = newTab();
    pane = CommentaryPaneController();
  });
  tearDown(() {
    pane.dispose();
    tab.dispose();
  });

  test('קיצור המקלדת פועל רק כשהחלונית על המסך, וחוזר ללשונית האחרונה', () {
    pane.attach(tab);
    tab.toggleCommentatorsPaneNotifier.value++;
    expect(pane.isOpen, isFalse);

    pane
      ..addView()
      ..open(kLinksTabIndex);
    tab.toggleCommentatorsPaneNotifier.value++;
    expect(pane.isOpen, isFalse);
    tab.toggleCommentatorsPaneNotifier.value++;
    expect(pane.isShowing(kLinksTabIndex), isTrue);
  });

  test('פתיחה וסגירה נשמרות בכרטיסייה רק בתצוגה שזוכרת אותן', () {
    pane
      ..attach(tab)
      ..open();
    expect(tab.commentaryPaneOpen, isNull);

    pane.rememberOpenState = true;
    pane.open();
    expect(tab.commentaryPaneOpen, isTrue);
    pane.hide();
    expect(tab.commentaryPaneOpen, isTrue, reason: 'הסתרה אינה בחירה');
    pane.close();
    expect(tab.commentaryPaneOpen, isFalse);
  });

  test('חלונית שנשארה פתוחה משוחזרת על המפרשים', () {
    tab.commentaryPaneOpen = true;
    pane
      ..rememberOpenState = true
      ..attach(tab);
    expect(pane.isShowing(kCommentaryTabIndex), isTrue);
  });

  test('הערות של מפרש מתחלפות בהערות הספר בלחיצה בטקסט ובפתיחה חוזרת', () {
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    addTearDown(notes.close);
    const target = (bookId: 'מפרש', categoryId: 3, lineNumber: 7);
    pane.attach(tab);

    pane.showNotesOf(notes, target);
    expect(pane.isShowing(kNotesTabIndex), isTrue);
    expect(pane.notesTarget, target);
    pane.focusBookNotes();
    expect(pane.notesTarget, isNull);

    pane.showNotesOf(notes, target);
    tab.openNotesTabNotifier.value++;
    expect(pane.notesTarget, isNull);
  });

  test('לחיצה חוזרת על אותו עוגן היא בקשת גלילה חדשה', () {
    var requests = 0;
    pane.scrollTarget.addListener(() => requests++);
    pane
      ..scrollToCommentary('רש"י', sourceLine: 2)
      ..scrollToCommentary('רש"י', sourceLine: 2);
    expect(requests, 2);
  });

  testWidgets('בקשות שקדמו לבניית התצוגה מטופלות פעם אחת', (tester) async {
    tab.openNotesTabNotifier.value++;
    pane.attach(tab);
    await tester.pumpWidget(const SizedBox());
    expect(pane.isShowing(kNotesTabIndex), isTrue);

    final next = CommentaryPaneController()..attach(tab);
    addTearDown(next.dispose);
    await tester.pumpWidget(const SizedBox(width: 1));
    expect(next.isOpen, isFalse);
  });

  testWidgets('מעבר בין תצוגות: הבקשות מגיעות לחלונית הפעילה בלבד', (
    tester,
  ) async {
    pane.attach(tab);
    final next = CommentaryPaneController()..attach(tab);
    addTearDown(next.dispose);
    expect(tab.commentaryPane, same(next));
    pane.dispose();
    expect(tab.commentaryPane, same(next));
    tab.openNotesTabNotifier.value++;
    expect(next.isShowing(kNotesTabIndex), isTrue);
    pane = CommentaryPaneController();
  });

  testWidgets('סינון המפרשים נשלח אחרי מעבר הלשונית, ומיד כשהיא מוצגת', (
    tester,
  ) async {
    pane
      ..attach(tab)
      ..showCommentatorsFilter();
    expect(pane.openFilterRequest.value, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(pane.openFilterRequest.value, 1);
    pane.showCommentatorsFilter();
    expect(pane.openFilterRequest.value, 2);
  });
}
