import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:otzaria/widgets/text/otzaria_search_field_button.dart';

import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// מצב "מצומצם" מצמצם גם את הריווח של חלונית המפרשים (#6023): רווחי הכלים,
/// כותרת הקבוצה והמרווח סביב פריט המפרש. גודל טקסט התוכן אינו משתנה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StubTextBookBloc textBookBloc;
  late _TestSettingsBloc settingsBloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    LibraryProviderManager.instance.resetForTesting();
    final provider = FakeCommentaryLibraryProvider();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): provider,
      },
      providers: [provider],
    );
    textBookBloc = StubTextBookBloc(_loadedState());
    settingsBloc = _TestSettingsBloc(SettingsState.initial());
  });

  tearDown(() async {
    await textBookBloc.close();
    await settingsBloc.close();
    LibraryProviderManager.instance.resetForTesting();
  });

  Future<void> pumpPanel(
    WidgetTester tester, {
    required bool compact,
    required bool pdf,
    double scale = 1,
    Size? size,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    settingsBloc.emitStateForTest(
      settingsBloc.state.copyWith(compactMenuMode: compact),
    );
    final notes = _FakePersonalNotesBloc();
    addTearDown(notes.close);
    final tab = PdfBookTab(
      book: PdfBook(title: 'ספר בדיקה', path: '/tmp/test.pdf'),
      pageNumber: 1,
    );
    tab.currentTextLineNumber = 1;
    tab.links = _loadedState().links;
    tab.activeCommentators = {'מפרש בדיקה'};
    addTearDown(tab.dispose);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
        ],
        child: MaterialApp(
          theme: AppThemeData.light(
            ColorScheme.fromSeed(seedColor: Colors.blue),
            compactMenuMode: compact,
          ),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('he', 'IL')],
          locale: const Locale('he', 'IL'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: pdf
                ? PdfCommentaryPanel(
                    tab: tab,
                    linksCount: tab.links.length,
                    isFullScreen: true,
                    openBookCallback: _noopOpenBook,
                    fontSize: 18,
                    onClose: () {},
                  )
                : CommentaryListBase(
                    openBookCallback: _noopOpenBook,
                    fontSize: 18,
                    showSearch: true,
                    shrinkWrap: false,
                    onOpenInNewTab: () {},
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect buttonRect(WidgetTester tester, String tooltip) => tester.getRect(
    find.ancestor(
      of: find.byTooltip(tooltip),
      matching: find.byType(IconButton),
    ),
  );

  /// הרווח האופקי בין שני כפתורי הסרגל הסמוכים.
  double toolGap(WidgetTester tester, String first, String second) {
    final a = buttonRect(tester, first);
    final b = buttonRect(tester, second);
    return a.left >= b.right ? a.left - b.right : b.left - a.right;
  }

  Finder headerFinder() => find
      .ancestor(of: find.text('מפרש בדיקה'), matching: find.byType(InkWell))
      .first;

  /// הגובה מראש כותרת הקבוצה ועד תחתית תוכן המפרש: כולל את ריווח הכותרת,
  /// את ריווח הפריט ואת כותרת ההפניה שבו.
  double stackHeight(WidgetTester tester) {
    final header = tester.getRect(headerFinder());
    final content = tester.getRect(find.byType(CommentaryContent));
    return content.bottom - header.top;
  }

  const platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  });
  bool touch(WidgetTester tester) {
    final platform = Theme.of(tester.element(find.byTooltip('חיפוש'))).platform;
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  double minTarget(WidgetTester tester) =>
      AppDensity.minTapTarget(tester.element(find.byTooltip('חיפוש')));

  for (final pdf in [false, true]) {
    final name = pdf ? 'PDF' : 'טקסט';
    testWidgets('רווח הכלים מצטמצם במצומצם — $name', (tester) async {
      const adjacent = [
        ('בחירת מפרשים', 'כווץ את כל המפרשים'),
        ('כווץ את כל המפרשים', 'פתח כרטיסיית מפרשים'),
        ('פתח כרטיסיית מפרשים', 'המפרש הקודם'),
        ('המפרש הבא', 'חיפוש'),
      ];
      await pumpPanel(tester, compact: false, pdf: pdf);
      final regular = [
        for (final (first, second) in adjacent) toolGap(tester, first, second),
      ];
      await pumpPanel(tester, compact: true, pdf: pdf);
      final compact = [
        for (final (first, second) in adjacent) toolGap(tester, first, second),
      ];
      expect(regular, everyElement(16));
      expect(compact, everyElement(8));
      // הקודם והבא זוג צמוד, בלי רווח הכלים ביניהם (#7157).
      await pumpPanel(tester, compact: false, pdf: pdf);
      expect(toolGap(tester, 'המפרש הקודם', 'המפרש הבא'), 0);
    }, variant: platforms);

    testWidgets('כפתורי הסרגל מוקטנים בדסקטופ ובמגע ללא שינוי — $name', (
      tester,
    ) async {
      const tooltips = [
        'חיפוש',
        'בחירת מפרשים',
        'כווץ את כל המפרשים',
        'פתח כרטיסיית מפרשים',
        'המפרש הבא',
      ];
      Future<List<(Size, Size)>> measure(bool compact) async {
        await pumpPanel(tester, compact: compact, pdf: pdf);
        return [
          for (final tooltip in tooltips)
            (
              buttonRect(tester, tooltip).size,
              tester.getSize(
                find.descendant(
                  of: find.ancestor(
                    of: find.byTooltip(tooltip),
                    matching: find.byType(IconButton),
                  ),
                  matching: find.byType(Icon),
                ),
              ),
            ),
        ];
      }

      final regular = await measure(false);
      final compact = await measure(true);
      final slim = OtzariaSearchActionSize.slim;
      if (touch(tester)) {
        expect(compact, regular);
        for (final (button, _) in compact) {
          expect(button.height, greaterThanOrEqualTo(40));
        }
      } else {
        for (final (button, icon) in regular) {
          expect(button, const Size.square(40));
          expect(icon, const Size.square(24));
        }
        for (final (button, icon) in compact) {
          // בגודל כפתורי שורת החיפוש של הספר.
          expect(button, Size.square(slim.button));
          expect(icon, Size.square(slim.icon));
        }
      }
    }, variant: platforms);

    testWidgets('כותרת קבוצה ופריט מפרש מצטמצמים — $name', (tester) async {
      await pumpPanel(tester, compact: false, pdf: pdf);
      final regularHeader = tester.getSize(headerFinder()).height;
      final regularStack = stackHeight(tester);
      final regularContent = tester.getSize(find.byType(CommentaryContent));
      await pumpPanel(tester, compact: true, pdf: pdf);
      final compactHeader = tester.getSize(headerFinder()).height;
      final compactStack = stackHeight(tester);
      final compactContent = tester.getSize(find.byType(CommentaryContent));
      final min = minTarget(tester);

      // יעד הלחיצה של הכותרת לא יורד מהמינימום של הפלטפורמה: 40 בדסקטופ,
      // 48 במגע (סעיף 2.5.6).
      expect(min, touch(tester) ? 48 : 40);
      expect(compactHeader, greaterThanOrEqualTo(min));
      if (!touch(tester)) {
        expect(compactHeader, math.max(regularHeader - 8, min));
        expect(compactStack, lessThanOrEqualTo(regularStack - 12));
      }
      // גודל הטקסט של התוכן נשאר בשליטת המשתמש.
      expect(compactContent, regularContent);
    }, variant: platforms);

    testWidgets('הגדלת טקסט וחלון צר לא שוברים — $name', (tester) async {
      await pumpPanel(
        tester,
        compact: true,
        pdf: pdf,
        scale: 2,
        size: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('חיפוש'), findsOneWidget);
      expect(find.byType(CommentaryContent), findsOneWidget);
    }, variant: platforms);

    testWidgets('חמש פעולות נשארות גלויות ברוחב המזערי של החלונית — $name', (
      tester,
    ) async {
      final width = pdf ? 250.0 : 200.0;
      await pumpPanel(
        tester,
        compact: false,
        pdf: pdf,
        scale: 1.3,
        size: Size(width, 640),
      );
      for (final tooltip in [
        'בחירת מפרשים',
        'כווץ את כל המפרשים',
        'פתח כרטיסיית מפרשים',
        'המפרש הבא',
        'חיפוש',
      ]) {
        expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
        final rect = buttonRect(tester, tooltip);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(rect.height, greaterThanOrEqualTo(minTarget(tester)));
      }
      expect(tester.takeException(), isNull);
    }, variant: platforms);
  }
}

void _noopOpenBook(dynamic _) {}

TextBookLoaded _loadedState() {
  final link = Link(
    heRef: 'בראשית א',
    index1: 1,
    path2: 'מפרש בדיקה.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );

  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א', 'שורה ב'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const ['מפרש בדיקה'],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה'],
    links: [link],
    visibleLinks: const [],
    linksByLine: {
      1: [link],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  void emitStateForTest(SettingsState state) => emit(state);
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
