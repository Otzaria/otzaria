import 'dart:io';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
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
  final engineReady = await tryInitSearchEngine();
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
  late GlobalKey captureKey;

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
    captureKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: white
            ? AppThemeData.light(
                AppThemeData.createColorScheme(
                  AppSeedColors.white,
                  Brightness.light,
                ),
                compactMenuMode: false,
              )
            : appTheme(brightness),
        builder: (context, child) => RepaintBoundary(
          key: captureKey,
          child: Directionality(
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

  Finder listText(String text) => find.descendant(
    of: find.byType(SuperListView),
    matching: find.text(text),
  );

  Future<void> filter(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  Future<void> save(
    WidgetTester tester,
    String name, {
    VoidCallback? whileDialogIsOpen,
  }) async {
    await tester.tap(find.text('שמור את הבחירה הנוכחית…'));
    await tester.pumpAndSettle();
    if (whileDialogIsOpen != null) {
      whileDialogIsOpen();
      await tester.pump();
    }
    await tester.enterText(
      find.descendant(
        of: find.byType(InputDialog),
        matching: find.byType(TextField),
      ),
      name,
    );
    await tester.tap(find.text('שמור'));
    await tester.pumpAndSettle();
  }

  void testDesktopWidgets(String name, WidgetTesterCallback body) =>
      testWidgets(
        name,
        body,
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );

  group('גישה לשמירת קבוצות בזמן בחירה (#2830)', () {
    testDesktopWidgets('סינון אינו מסתיר שמירה ואינו משנה את ההיקף הנשמר', (
      tester,
    ) async {
      const facets = {'/תנ״ך/תורה', '/era/ראשונים'};
      await pumpMenu(tester, facets);
      await filter(tester, 'בראשית');
      expect(listText('בראשית'), findsOneWidget);
      expect(listText('שמות'), findsNothing);
      if (Platform.environment['OTZARIA_CAPTURE_UI'] == '1') {
        await _capture(tester, captureKey);
      }
      expect(
        find.text('שמור את הבחירה הנוכחית…').hitTestable(),
        findsOneWidget,
      );
      await save(tester, 'תורה וראשונים');
      expect(SearchScopePreferences.loadSavedScopes().single.facets, facets);
      expect(selection, facets);
    });

    testDesktopWidgets('שומר את הבחירה מרגע פתיחת דיאלוג השם', (tester) async {
      const original = {'/', '/era/ראשונים'};
      const updated = {'/תנ״ך/תורה'};
      await pumpMenu(tester, original);
      await filter(tester, 'בראשית');
      await save(
        tester,
        'ראשונים בכל הספרייה',
        whileDialogIsOpen: () {
          changeSelection(updated);
        },
      );
      expect(selection, updated);
      expect(SearchScopePreferences.loadSavedScopes().single.facets, original);
    });

    testDesktopWidgets(
      'שמירה בתוך תיקייה ושחזור שתי קבוצות אחרי יצירת תפריט חדש',
      (
        tester,
      ) async {
        await SearchScopePreferences.addSavedScope('קבוצת אחרונים', {
          '/era/אחרונים',
        });
        const facets = {'/תנ״ך/תורה'};
        await pumpMenu(tester, facets);
        await tester.tap(listText('כל הספרים'));
        await tester.pumpAndSettle();
        await tester.tap(listText('תנ״ך'));
        await tester.pumpAndSettle();
        expect(listText('בראשית'), findsOneWidget);
        expect(
          find.text('שמור את הבחירה הנוכחית…').hitTestable(),
          findsOneWidget,
        );
        await save(tester, 'קבוצת תורה');

        await tester.pumpWidget(const SizedBox.shrink());
        await pumpMenu(tester, {'/'});
        for (final (name, expected) in [
          ('קבוצת אחרונים', {'/era/אחרונים'}),
          ('קבוצת תורה', facets),
        ]) {
          await tester.scrollUntilVisible(
            listText(name),
            100,
            scrollable: find
                .descendant(
                  of: find.byType(SuperListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(listText(name).hitTestable(), findsOneWidget);
          await tester.tap(listText(name));
          await tester.pumpAndSettle();
          expect(selection, expected);
        }
        expect(
          SearchScopePreferences.loadSavedScopes().map((scope) => scope.name),
          ['קבוצת אחרונים', 'קבוצת תורה'],
        );
      },
    );

    testDesktopWidgets('ללא התאמות לסינון, שמירה זמינה במקלדת', (tester) async {
      await pumpMenu(tester, {'/era/ראשונים'});
      await filter(tester, 'אין ספר כזה');
      expect(listText('בראשית'), findsNothing);
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(InputDialog), findsNothing);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue);
      expect(field.controller.text, startsWith('אין ספר כזה'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(InputDialog), findsOneWidget);
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expect(SearchScopePreferences.loadSavedScopes(), isEmpty);
      expect(selection, {'/era/ראשונים'});
    });

    testDesktopWidgets('רווח על נקה הכל משאיר את הבחירה', (tester) async {
      const facets = {'/era/ראשונים'};
      await pumpMenu(tester, facets);
      expect(listText('נקה הכל'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(selection, facets);
      expect(find.byType(InputDialog), findsNothing);
    });

    testDesktopWidgets('סיום טעינת העץ שומר את סימון פעולת השמירה', (
      tester,
    ) async {
      const facets = {'/era/ראשונים'};
      await pumpMenu(tester, facets, extraBooks: 200);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(listText('תנ״ך'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(InputDialog), findsOneWidget);
      expect(selection, facets);
    });

    testDesktopWidgets('רווח מפעיל שמירה כשהשדה ריק והפעולה מסומנת', (
      tester,
    ) async {
      await pumpMenu(tester, {'/era/ראשונים'});
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(InputDialog), findsOneWidget);
    });

    testDesktopWidgets(
      'כל הספרים ובחירה ריקה מציגים הסבר בלי לשמור היקף כללי',
      (
        tester,
      ) async {
        for (final facets in [
          <String>{'/'},
          <String>{},
        ]) {
          await pumpMenu(tester, facets);
          final action = find.text('שמור את הבחירה הנוכחית…');
          expect(action, findsOneWidget);
          expect(
            find.text('בחרו ספרים או מסנן כדי לשמור קבוצה בשם'),
            findsOneWidget,
          );
          final row = tester.widget<InkWell>(
            find.ancestor(of: action, matching: find.byType(InkWell)).first,
          );
          expect(row.onTap, isNull);
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(find.byType(InputDialog), findsNothing);
          expect(SearchScopePreferences.loadSavedScopes(), isEmpty);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }, skip: engineReady ? false : searchEngineSkipReason);

  for (final (name, language, brightness, white, size, platform) in [
    (
      'he-light-touch',
      SettingsLanguage.hebrew,
      Brightness.light,
      false,
      const Size(360, 640),
      TargetPlatform.android,
    ),
    (
      'he-dark',
      SettingsLanguage.hebrew,
      Brightness.dark,
      false,
      const Size(360, 640),
      TargetPlatform.windows,
    ),
    (
      'en-white-short',
      SettingsLanguage.english,
      Brightness.light,
      true,
      const Size(420, 500),
      TargetPlatform.windows,
    ),
    (
      'en-light-touch',
      SettingsLanguage.english,
      Brightness.light,
      false,
      const Size(360, 640),
      TargetPlatform.android,
    ),
    (
      'he-white-wide',
      SettingsLanguage.hebrew,
      Brightness.light,
      true,
      const Size(1100, 800),
      TargetPlatform.windows,
    ),
    (
      'en-dark-wide',
      SettingsLanguage.english,
      Brightness.dark,
      false,
      const Size(1100, 800),
      TargetPlatform.windows,
    ),
  ]) {
    testWidgets(
      'פעולת השמירה נשארת נגישה בגלילה: $name',
      (tester) async {
        await pumpMenu(
          tester,
          {'/era/ראשונים'},
          size: size,
          language: language,
          brightness: brightness,
          white: white,
        );
        final label = language == SettingsLanguage.hebrew
            ? 'שמור את הבחירה הנוכחית…'
            : 'Save current selection…';
        final action = find.text(label);
        expect(action.hitTestable(), findsOneWidget);
        final before = tester.getRect(action);
        await tester.drag(find.byType(SuperListView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(tester.getRect(action), before);
        expect(action.hitTestable(), findsOneWidget);
        final row = find
            .ancestor(of: action, matching: find.byType(InkWell))
            .first;
        final rect = tester.getRect(row);
        expect(
          tester.getRect(find.byType(SuperListView)).bottom,
          lessThanOrEqualTo(rect.top),
        );
        expect(rect.left, greaterThanOrEqualTo(8));
        expect(rect.right, lessThanOrEqualTo(size.width - 8));
        expect(rect.bottom, lessThanOrEqualTo(size.height - 8));
        if (platform == TargetPlatform.android) {
          expect(rect.height, greaterThanOrEqualTo(48));
        }
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.byType(InputDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.text(language == SettingsLanguage.hebrew ? 'ביטול' : 'Cancel'),
        );
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpMenu(
          tester,
          {'/'},
          size: size,
          language: language,
          brightness: brightness,
          white: white,
        );
        final explanation = find.text(
          language == SettingsLanguage.hebrew
              ? 'בחרו ספרים או מסנן כדי לשמור קבוצה בשם'
              : 'Select books or a filter to save a named group',
        );
        expect(explanation, findsOneWidget);
        expect(tester.widget<InkWell>(row).onTap, isNull);
        final disabledBounds = tester.getRect(row);
        expect(
          tester.getRect(find.byType(SuperListView)).bottom,
          lessThanOrEqualTo(disabledBounds.top),
        );
        expect(disabledBounds.bottom, lessThanOrEqualTo(size.height - 8));
        for (final text in [action, explanation]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(text.hitTestable(), findsOneWidget);
        }
        if (Platform.environment['OTZARIA_CAPTURE_UI'] == '1' &&
            name == 'en-white-short') {
          await _capture(tester, captureKey, name: 'unfiltered');
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
      skip: !engineReady,
    );
  }
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey key, {
  String? name,
}) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final stage =
          name ?? Platform.environment['OTZARIA_CAPTURE_STAGE'] ?? 'after';
      final file = File('docs/screenshots/issue-2830/$stage.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
