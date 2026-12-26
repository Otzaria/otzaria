import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

/// issue #7928 בצורת הדף (כמו הטור): לחיצה ימנית מחוץ לבחירה מבטלת אותה, ולכן
/// התפריט שנפתח באותה לחיצה לא יציע חיפוש על הטקסט שכבר אינו מסומן.
/// המופע השני של "ראשונה" בשורת-תצוגה אחרת של אותה שורה: לחיצה באותה
/// שורת-תצוגה של הבחירה נחשבת עליה (issue #8269).
final lines = [
  'שורה ראשונה ועוד ${List.filled(60, 'מילה').join(' ')} ראשונה בספר',
  'שורה שנייה בספר',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(
    () =>
        BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
            null,
  );
  tearDown(BookProtectionRepository.instance.debugReset);
  tearDown(UiSnack.hide);

  testWidgets(
    'לחיצה ימנית מחוץ לבחירה: התפריט לא מציע חיפוש על הטקסט שבוטל (#7928)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final textBookBloc = StubTextBookBloc(_loadedState());
      addTearDown(textBookBloc.close);
      final personalNotesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      addTearDown(personalNotesBloc.close);
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      addTearDown(settingsBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: SimpleTextViewer(
                content: lines,
                fontSize: 18,
                openBookCallback: (_) {},
                // טור מפרש (כמו מפרשי הטור): התפריט נבנה מאותו קוד כמו בטקסט.
                isMainText: false,
                bookTitle: 'מפרש בדיקה',
                notesRepository: _FakeNotesRepository(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Offset wordCenter(String word, {bool last = false}) {
        final paragraph = tester.allRenderObjects
            .whereType<RenderParagraph>()
            .firstWhere((p) => p.text.toPlainText().contains(word));
        final text = paragraph.text.toPlainText();
        final start = last ? text.lastIndexOf(word) : text.indexOf(word);
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: start,
                extentOffset: start + word.length,
              ),
            )
            .first;
        return paragraph.localToGlobal(box.toRect().center);
      }

      final first = wordCenter('ראשונה');
      Future<void> selectFirstWord() async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: first);
        await mouse.down(first);
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 50));
        await mouse.down(first);
        await mouse.up();
        await tester.pumpAndSettle();
        await mouse.removePointer();
      }

      Future<void> rightClick(Offset at) async {
        final right = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await right.addPointer(location: at);
        await right.down(at);
        await tester.pump(const Duration(milliseconds: 200));
        await right.up();
        await tester.pumpAndSettle();
        await right.removePointer();
      }

      final selectedSearch = find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            (w.message ?? '').startsWith('חיפוש "') &&
            (w.message ?? '').endsWith('בכל הספרים'),
      );

      Future<void> closeMenu() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      Future<void> expectMenuWithoutSelection(Offset position) async {
        await rightClick(position);
        expect(find.byTooltip('חיפוש בכל הספרים'), findsOneWidget);
        expect(selectedSearch, findsNothing);
      }

      await selectFirstWord();
      await rightClick(first);
      expect(selectedSearch, findsOneWidget);
      await closeMenu();

      // issue #8269: מילה לא-מסומנת באותה שורת-תצוגה — הבחירה נשמרת.
      await rightClick(wordCenter('ועוד'));
      expect(selectedSearch, findsOneWidget);
      await closeMenu();

      await expectMenuWithoutSelection(wordCenter('ראשונה', last: true));
      await closeMenu();

      await selectFirstWord();
      await expectMenuWithoutSelection(wordCenter('שנייה'));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

class _FakeNotesRepository implements PersonalNotesRepository {
  @override
  Future<List<PersonalNote>> loadNotes(String bookId, {int? categoryId}) async {
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: lines,
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: true,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0, 1],
    selectedIndex: null,
    searchText: '',
  );
}
