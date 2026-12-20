import 'package:bloc_test/bloc_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart';

import '../design_system/contracts/contract_harness.dart';
import '../support/golden_fonts.dart';
import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Library _library({int extraBooks = 0}) {
  final torah = Category(
    title: 'תורה',
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [],
    books: [
      TextBook(title: 'בראשית', categoryPath: '/תנ״ך/תורה'),
      TextBook(title: 'שמות', categoryPath: '/תנ״ך/תורה'),
      for (var i = 0; i < extraBooks; i++)
        TextBook(title: 'ספר $i', categoryPath: '/תנ״ך/תורה'),
    ],
    parent: null,
  );
  final tanach = Category(
    title: 'תנ״ך',
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [torah],
    books: [],
    parent: null,
  );
  torah.parent = tanach;
  final library = Library(categories: [tanach]);
  tanach.parent = library;
  return library;
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await tryInitSearchEngine();
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late Set<String> selection;
  late ValueChanged<Set<String>> changeSelection;

  Future<void> pumpMenu(
    WidgetTester tester,
    Set<String> selected, {
    Size size = const Size(360, 640),
    SettingsLanguage language = SettingsLanguage.hebrew,
    Brightness brightness = Brightness.light,
    bool white = false,
    double scale = 1.3,
    int extraBooks = 0,
  }) async {
    final bloc = _LibraryBloc();
    whenListen(
      bloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: _library(extraBooks: extraBooks)),
    );
    addTearDown(bloc.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    selection = Set.of(selected);
    // כל קריאה פותחת תפריט חדש. בלי עץ ריק באמצע, קריאה שנייה באותה בדיקה
    // מוצאת את התפריט הקודם פתוח, והלחיצה על השדה סוגרת אותו (#7265).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        // ההתנהגות של האפליקציה: רצועת פס גלילה ליד רשימה שיש בה מה לגלול.
        scrollBehavior: const EdgeScrollbarBehavior.right(),
        theme: white
            ? AppThemeData.light(
                AppThemeData.createColorScheme(
                  AppSeedColors.white,
                  Brightness.light,
                ),
                compactMenuMode: false,
              )
            : appTheme(brightness),
        builder: (context, child) => Directionality(
          textDirection: language.textDirection,
          child: SettingsTextScope(
            language: language,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
          ),
        ),
        home: BlocProvider<LibraryBloc>.value(
          value: bloc,
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 480,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      changeSelection = (next) =>
                          setState(() => selection = next);
                      return SearchScopeMenuButton(
                        selected: selection,
                        onChanged: changeSelection,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
  }

  /// קצה תחילת הטקסט (ימין ב-RTL, שמאל ב-LTR) של כיתוב בתפריט.
  double textStart(WidgetTester tester, String text, TextDirection dir) {
    // רק כיתובי התפריט, לא הטקסט שבשדה הסינון.
    final rect = tester.getRect(
      find.descendant(of: find.byType(Overlay), matching: find.text(text)).last,
    );
    return dir == TextDirection.rtl ? rect.right : rect.left;
  }

  double listTextStart(WidgetTester tester, String text) => tester
      .getRect(
        find.descendant(
          of: find.byType(SuperListView),
          matching: find.text(text),
        ),
      )
      .right;

  void testDesktopWidgets(String name, WidgetTesterCallback body) =>
      testWidgets(
        name,
        body,
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );

  group('שורת השמירה מיושרת לשאר השורות (issue #7633)', () {
    for (final language in [
      SettingsLanguage.hebrew,
      SettingsLanguage.english,
    ]) {
      final dir = language.textDirection;
      for (final height in [420.0, 900.0]) {
        testDesktopWidgets('${dir.name}, גובה $height', (tester) async {
          // בגובה 420 הרשימה גוללת ונפתחת לידה רצועת פס הגלילה; ב-900 לא.
          await pumpMenu(
            tester,
            {'/תנ״ך/תורה'},
            language: language,
            scale: 1.0,
            size: Size(360, height),
          );
          final rowStart = textStart(tester, 'כל הספרים', dir);
          final saveLabel = language == SettingsLanguage.hebrew
              ? 'שמור את הבחירה הנוכחית…'
              : 'Save current selection…';
          expect(
            textStart(tester, saveLabel, dir),
            moreOrLessEquals(rowStart, epsilon: 0.5),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }

    // בשורת השמירה אין תיבת סימון. הסמל שלה עומד בעמודת התיבות של שאר
    // השורות, ולא אחרי משבצת ריקה שדוחפת את השורה פנימה.
    for (final language in [
      SettingsLanguage.hebrew,
      SettingsLanguage.english,
    ]) {
      final dir = language.textDirection;
      for (final height in [420.0, 900.0]) {
        testDesktopWidgets(
          'סמל השמירה בעמודת התיבות, ${dir.name}, גובה $height',
          (
            tester,
          ) async {
            await pumpMenu(
              tester,
              {'/תנ״ך/תורה'},
              language: language,
              scale: 1.0,
              size: Size(360, height),
            );
            final checkbox = tester.getRect(
              find
                  .descendant(
                    of: find.byType(SuperListView),
                    matching: find.byType(Checkbox),
                  )
                  .first,
            );
            final saveIcon = tester.getRect(
              find.descendant(
                of: find.byType(Overlay),
                matching: find.byIcon(FluentIcons.save_24_regular),
              ),
            );
            expect(
              saveIcon.center.dx,
              moreOrLessEquals(checkbox.center.dx, epsilon: 0.5),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testDesktopWidgets('גם הכיתוב המשני כשאין מה לשמור', (tester) async {
      await pumpMenu(tester, const {}, scale: 1.0, size: const Size(360, 420));
      const dir = TextDirection.rtl;
      final rowStart = textStart(tester, 'כל הספרים', dir);
      for (final text in [
        'שמור את הבחירה הנוכחית…',
        'בחרו ספרים או מסנן כדי לשמור קבוצה בשם',
      ]) {
        expect(
          textStart(tester, text, dir),
          moreOrLessEquals(rowStart, epsilon: 0.5),
          reason: text,
        );
      }
    });

    testDesktopWidgets('אחרי סינון לרשימה קצרה השורה חוזרת לקצה', (
      tester,
    ) async {
      await pumpMenu(
        tester,
        {'/תנ״ך/תורה'},
        scale: 1.0,
        size: const Size(360, 420),
      );
      await tester.enterText(find.byType(TextField), 'בראשית');
      await tester.pumpAndSettle();
      const dir = TextDirection.rtl;
      expect(
        textStart(tester, 'שמור את הבחירה הנוכחית…', dir),
        moreOrLessEquals(listTextStart(tester, 'בראשית'), epsilon: 0.5),
      );
    });

    testDesktopWidgets('כשהרצועה נסגרת השורה חוזרת לקצה התפריט', (
      tester,
    ) async {
      const label = 'שמור את הבחירה הנוכחית…';
      const dir = TextDirection.rtl;
      await pumpMenu(
        tester,
        {'/תנ״ך/תורה'},
        scale: 1.0,
        size: const Size(360, 900),
      );
      final edgeStart = textStart(tester, label, dir);
      await pumpMenu(
        tester,
        {'/תנ״ך/תורה'},
        scale: 1.0,
        size: const Size(360, 420),
      );
      expect(textStart(tester, label, dir), lessThan(edgeStart - 1));
      await tester.enterText(find.byType(TextField), 'אין כזה ספר');
      await tester.pumpAndSettle();
      expect(
        textStart(tester, label, dir),
        moreOrLessEquals(edgeStart, epsilon: 0.5),
      );
    });
  });
}
