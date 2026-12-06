import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_display/models/text_display_policy.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/utils/file/toc_parser.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show HolyNameStyle;
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/reader_nav_center.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:provider/provider.dart';
import 'package:path/path.dart' as p;

import '../../support/reader_title_capture.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// כותרת ארוכה כמו שנוצרת מספר Word אישי: פסקת גוף שלמה שסומנה ב-Word
/// בסגנון "heading 3", ולכן הפכה לערך בתוכן העניינים.
const _longLocation =
    'בגמ\' "ומילתא אגב אורחיה קמ"ל דמועד לאדם הוה מועד לבהמה, '
    'ומועד לבהמה לא הוה מועד לאדם", וצריך להבין את החילוק שבין הדברים';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusRepository focusRepository;
  late _FakeShamorZachorDataProvider shamorZachorDataProvider;
  late _FakeShamorZachorProgressProvider shamorZachorProgressProvider;
  late _TestBookmarkBloc bookmarkBloc;
  late PersonalNotesBloc personalNotesBloc;
  late TourCubit tourCubit;

  setUp(() async {
    final root = AppPaths.debugProfileDataRootPath;
    expect(root, isNotNull, reason: 'Run under test/flutter_test_config.dart.');
    expect(p.basename(root!), startsWith('otzaria_test_data_'));
    expect(p.equals(await AppPaths.getDataRootPath(), root), isTrue);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root, 'fixture-library'),
    );
    expect(p.isWithin(root, DatabaseConstants.getDatabasePath()), isTrue);
    expect(p.isWithin(root, await AppPaths.getPerBookSettingsPath()), isTrue);
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    focusRepository = FocusRepository()..resetForTesting();
    shamorZachorDataProvider = _FakeShamorZachorDataProvider();
    shamorZachorProgressProvider = _FakeShamorZachorProgressProvider();
    bookmarkBloc = _TestBookmarkBloc();
    personalNotesBloc = PersonalNotesBloc();
    tourCubit = TourCubit();
  });

  tearDown(() async {
    await bookmarkBloc.close();
    await personalNotesBloc.close();
    await tourCubit.close();
    focusRepository.resetForTesting();
  });

  /// מרנדר את מסך הספר עם [currentTitle] ומחזיר את ה-Finder של אזור הכותרת.
  Future<void> pumpWithTitle(
    WidgetTester tester, {
    required String bookTitle,
    required String currentTitle,
    String? author,
    bool isInCombinedView = false,
    Size size = const Size(1400, 900),
    TextDisplayPolicy? displayPolicy,
    List<TocEntry> tableOfContents = const [],
    int visibleIndex = 0,
    ThemeData? theme,
    GlobalKey? captureKey,
    double? textScale,
  }) async {
    final book = TextBook(title: bookTitle, author: author);
    final bloc = StubTextBookBloc(
      _loadedState(
        book,
        currentTitle,
        displayPolicy: displayPolicy,
        tableOfContents: tableOfContents,
        visibleIndex: visibleIndex,
      ),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
    });

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: focusRepository),
          ChangeNotifierProvider<ShamorZachorDataProvider>.value(
            value: shamorZachorDataProvider,
          ),
          ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
            value: shamorZachorProgressProvider,
          ),
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<TourCubit>.value(value: tourCubit),
          ],
          child: MaterialApp(
            theme: theme,
            builder: captureKey == null && textScale == null
                ? null
                : (context, child) {
                    Widget surface = child!;
                    if (textScale != null) {
                      surface = MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          textScaler: TextScaler.linear(textScale),
                        ),
                        child: surface,
                      );
                    }
                    return captureKey == null
                        ? surface
                        : RepaintBoundary(key: captureKey, child: surface);
                  },
            // אותה תצורה כמו באפליקציה (lib/app.dart) — RTL גלובלי, שקובע
            // באיזה צד יושבים כפתורי הסרגל ולאיזה כיוון הכותרת חורגת.
            localizationsDelegates: const [
              GlobalCupertinoLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: const [Locale('he', 'IL')],
            locale: const Locale('he', 'IL'),
            home: TextBookViewerBloc(
              tab: tab,
              isInCombinedView: isInCombinedView,
              openBookCallback: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  registerReaderTitleCaptures(pumpWithTitle);

  group('כותרת מסך הספר — כותרת ארוכה (ספר Word אישי)', () {
    testWidgets('כותרת ארוכה נחתכת ואינה חורגת ממרכז הסרגל', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'שור גמל וחמור',
        currentTitle: 'שור גמל וחמור, $_longLocation',
      );

      expect(
        tester.takeException(),
        isNull,
        reason: 'חריגת RenderFlex בסרגל העליון',
      );

      final centerRect = tester.getRect(find.byType(ReaderNavCenter));
      for (final textRect in _titleTextRects(tester)) {
        expect(
          textRect.left,
          greaterThanOrEqualTo(centerRect.left - _kTolerance),
          reason: 'הכותרת חורגת משמאל ונדרסת על הכפתורים',
        );
        expect(
          textRect.right,
          lessThanOrEqualTo(centerRect.right + _kTolerance),
          reason: 'הכותרת חורגת מימין ונדרסת על הכפתורים',
        );
      }
    });

    testWidgets('כותרת ארוכה אינה דורסת את כפתורי הפעולות', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'שור גמל וחמור',
        currentTitle: 'שור גמל וחמור, $_longLocation',
      );

      final buttonRects = {
        'כפתור הניווט': tester.getRect(find.byType(NavPanelToggleButton)),
        'סרגל הפעולות': tester.getRect(find.byType(ResponsiveActionBar)),
      };

      for (final textRect in _titleTextRects(tester)) {
        buttonRects.forEach((name, buttonRect) {
          expect(
            textRect.overlaps(buttonRect.deflate(_kTolerance)),
            isFalse,
            reason: 'הכותרת דורסת את $name',
          );
        });
      }
    });

    testWidgets('בתצוגה משולבת (ללא כפתורי ניווט) הכותרת הארוכה אינה חורגת', (
      tester,
    ) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'שור גמל וחמור',
        currentTitle: 'שור גמל וחמור, $_longLocation',
        isInCombinedView: true,
        size: const Size(1000, 900),
      );

      expect(tester.takeException(), isNull);

      final leadingRect = tester.getRect(find.byType(NavPanelToggleButton));
      for (final textRect in _titleTextRects(tester)) {
        expect(
          textRect.overlaps(leadingRect.deflate(_kTolerance)),
          isFalse,
          reason: 'הכותרת דורסת את כפתור הניווט בתצוגה משולבת',
        );
      }
    });

    testWidgets('כותרת ארוכה עם מחבר — שתי השורות נחתכות בתוך הסרגל', (
      tester,
    ) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'שור גמל וחמור',
        currentTitle: 'שור גמל וחמור, $_longLocation',
        author: 'מחבר עם שם ארוך במיוחד לצורך הבדיקה הזאת',
      );

      expect(tester.takeException(), isNull);

      final centerRect = tester.getRect(find.byType(ReaderNavCenter));
      final rects = [
        ..._titleTextRects(tester),
        tester.getRect(
          find.text('מחבר עם שם ארוך במיוחד לצורך הבדיקה הזאת'),
        ),
      ];
      for (final textRect in rects) {
        expect(
          textRect.left,
          greaterThanOrEqualTo(centerRect.left - _kTolerance),
        );
        expect(
          textRect.right,
          lessThanOrEqualTo(centerRect.right + _kTolerance),
        );
      }
    });

    testWidgets('הטולטיפ מציג את הכותרת המלאה שנחתכה', (tester) async {
      const title = 'שור גמל וחמור, $_longLocation';
      await pumpWithTitle(
        tester,
        bookTitle: 'שור גמל וחמור',
        currentTitle: title,
      );

      final tooltips = tester
          .widgetList<Tooltip>(find.byType(Tooltip))
          .map((t) => t.message)
          .whereType<String>();
      expect(
        tooltips.any((m) => m.contains(_longLocation)),
        isTrue,
        reason: 'כותרת שנחתכה חייבת להיות זמינה במלואה בטולטיפ',
      );
    });
  });

  group('כותרת מסך הספר — התנהגות קיימת נשמרת', () {
    testWidgets('מיקום קצר מוצג במלואו לצד שם הספר', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'שולחן ערוך אורח חיים',
        currentTitle: 'שולחן ערוך אורח חיים, סימן א, סעיף ב',
      );

      expect(tester.takeException(), isNull);
      // המיקום נשאר גלוי במלואו — הדרישה שממנה נולד הפיצול לשני חלקים.
      expect(find.textContaining('סימן א, סעיף ב'), findsOneWidget);
    });

    testWidgets('שם ספר ארוך מתקצר כדי לפנות מקום למיקום הקצר', (tester) async {
      const longName =
          'ספר עם שם ארוך מאוד מאוד שאינו נכנס בשום אופן בתוך הסרגל העליון';
      await pumpWithTitle(
        tester,
        bookTitle: longName,
        currentTitle: '$longName, דף ב עמוד א',
      );

      expect(tester.takeException(), isNull);
      expect(find.textContaining('דף ב עמוד א'), findsOneWidget);

      final centerRect = tester.getRect(find.byType(ReaderNavCenter));
      for (final textRect in _titleTextRects(tester)) {
        expect(
          textRect.right,
          lessThanOrEqualTo(centerRect.right + _kTolerance),
        );
        expect(
          textRect.left,
          greaterThanOrEqualTo(centerRect.left - _kTolerance),
        );
      }
    });

    testWidgets('כותרת ריקה מציגה את שם הספר בלבד', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'ספר בדיקה',
        currentTitle: '',
      );

      expect(tester.takeException(), isNull);
      expect(find.text('ספר בדיקה'), findsWidgets);
    });
  });

  testWidgets('הסתרת שם השם חלה גם על הכותרת בסרגל העליון (#3543)', (
    tester,
  ) async {
    await pumpWithTitle(
      tester,
      bookTitle: 'ספר בדיקה',
      currentTitle: 'ספר בדיקה, ברכת יהוה',
      displayPolicy: TextDisplayPolicy.fromLegacy(
        defaultRemoveNikud: false,
        removeNikudFromTanach: false,
        defaultRemovePunctuation: false,
        showTeamim: true,
        replaceHolyNames: true,
        holyNameStyle: HolyNameStyle.kufKuf,
      ),
    );

    expect(find.textContaining('יהוה'), findsNothing);
    expect(find.textContaining('ברכת יקוק'), findsOneWidget);
  });

  group('combined view title alignment', () {
    testWidgets('the title is centered like in a regular tab', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'ספר בדיקה',
        currentTitle: 'ספר בדיקה, פרק א',
        isInCombinedView: true,
      );

      expect(tester.takeException(), isNull);
      final row = tester.widget<Row>(
        find.ancestor(of: find.text('פרק א'), matching: find.byType(Row)).first,
      );
      expect(row.mainAxisAlignment, MainAxisAlignment.center);
    });

    testWidgets('a title without a location is centered too', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'ספר בדיקה',
        currentTitle: '',
        isInCombinedView: true,
      );

      final title = tester.widget<Text>(find.text('ספר בדיקה').first);
      expect(title.textAlign, TextAlign.center);
    });
  });

  group('כותרת צרה שומרת את הכותרת העמוקה (issue #5712)', () {
    const bookTitle = 'שמירת שבת כהלכתה';
    const headings = ['חלק א', 'פרק כ - דיני הוצאה', 'סעיף יג'];
    final location = headings.join(', ');
    final fullTitle = '$bookTitle, $location';
    final toc = _tocChain(headings);

    /// טקסט הכותרת הגלוי שמסתיים במיקום הנוכחי, אם יש כזה.
    Text? deepestTitleText(WidgetTester tester) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(AppSelectionArea),
            matching: find.byType(Text),
          ),
        )
        .where((t) => t.data?.endsWith('סעיף יג') ?? false)
        .firstOrNull;

    // בגופן הבדיקות כל אות היא ריבוע ברוחב גודל הגופן (22px), ולכן מרכז
    // הסרגל ב-1400px (340px) צר עבור הכותרת הזאת כמו סרגל של כ-500px בגופן
    // עברי אמיתי.
    testWidgets('בסרגל צר הכותרת מסתיימת בכותרת העמוקה ואינה נחתכת', (
      tester,
    ) async {
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
      );

      expect(tester.takeException(), isNull);
      final text = deepestTitleText(tester);
      expect(text, isNotNull, reason: 'הכותרת העמוקה "סעיף יג" אינה גלויה');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byWidget(text!),
          matching: find.byType(RichText),
        ),
      );
      expect(
        paragraph.didExceedMaxLines,
        isFalse,
        reason: 'הכותרת העמוקה נחתכה',
      );
      expect(text.data, startsWith('…, '));

      final tooltips = tester
          .widgetList<Tooltip>(find.byType(Tooltip))
          .map((t) => t.message)
          .whereType<String>();
      expect(tooltips.any((m) => m.contains(fullTitle)), isTrue);
    });

    testWidgets('כשאין מקום ל"…, " — מוצגת הכותרת העמוקה לבדה', (
      tester,
    ) async {
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
        size: const Size(900, 900),
      );

      expect(tester.takeException(), isNull);
      expect(deepestTitleText(tester)?.data, 'סעיף יג');
    });

    testWidgets('כותרת שנכנסת במלואה מוצגת ללא השמטה', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'ספר',
        currentTitle: 'א, ב',
        tableOfContents: _tocChain(['א', 'ב']),
      );

      expect(find.textContaining('…'), findsNothing);
      expect(find.textContaining('א, ב'), findsOneWidget);
    });

    testWidgets('הגדלת טקסט פי 2 אינה גורמת לחריגה', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
      );

      expect(tester.takeException(), isNull);
      expect(deepestTitleText(tester), isNotNull);
    });

    test('startTruncatedTitle שומר את הסיפא הארוכה ביותר שנכנסת', () {
      bool fitsUpTo(String text, int max) => text.length <= max;
      String full(ElidedTitle e) =>
          e.omitted + e.shown.substring(e.markerLength);

      expect(startTruncatedTitle(['שם בלבד'], (_) => true), isNull);
      final cut = startTruncatedTitle([
        'א',
        'ב',
        'ג',
        'ד',
      ], (t) => fitsUpTo(t, 9))!;
      expect(cut.shown, '…, ג, ד');
      expect(full(cut), 'א, ב, ג, ד');
      expect(
        startTruncatedTitle(['א', 'ב', 'ג', 'ד'], (_) => true)!.shown,
        '…, ב, ג, ד',
      );
      final none = startTruncatedTitle(['א', 'ב', 'ג', 'ד'], (_) => false)!;
      expect(
        none.shown,
        'ד',
        reason: 'גם כשדבר אינו נכנס — הכותרת העמוקה היא שמוצגת',
      );
      expect(full(none), 'א, ב, ג, ד');
    });

    test('פסיק בתוך כותרת אינו נקודת חיתוך', () {
      const deepest = 'דין המטלטל, והמוציא מרשות לרשות';
      final elided = startTruncatedTitle([
        'ספר',
        'חלק א',
        deepest,
      ], (t) => t.length <= '…, $deepest'.length + 2)!;
      expect(elided.shown, '…, $deepest');
      expect(elided.omitted, 'ספר, חלק א');
    });

    // ב-340px נכנסות כ-15 אותיות: הכותרת העמוקה (14) נכנסת, אך לא אחרי "…, ".
    // חלוקה לפי ", " הייתה מציגה "…, ובעלי חי" — חצי כותרת.
    testWidgets('כותרת עמוקה עם פסיק בסרגל צר — אינה נחתכת בפסיק שבתוכה', (
      tester,
    ) async {
      const deepest = 'כלים, ובעלי חי';
      const deepHeadings = ['חלק א', 'פרק כ - דיני הוצאה', deepest];
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: deepHeadings.join(', '),
        tableOfContents: _tocChain(deepHeadings),
      );

      expect(tester.takeException(), isNull);
      final shown = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(AppSelectionArea),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data)
          .toList();
      expect(shown, contains(deepest));
      expect(shown.where((d) => d?.contains('…') ?? false), isEmpty);
    });

    testWidgets('לחיצה ימנית מחוץ לבחירה חלקית מזהה את הטקסט הגלוי', (
      tester,
    ) async {
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
      );
      final text = deepestTitleText(tester)!;
      expect(text.data, startsWith('…, '));
      final title = find.byWidget(text);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      Rect character(int offset) => paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: offset,
              extentOffset: offset + 1,
            ),
          )
          .single
          .toRect();
      final first = character(0);
      final gesture = await tester.startGesture(
        paragraph.localToGlobal(first.centerRight - const Offset(1, 0)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(paragraph.localToGlobal(character(5).centerLeft));
      await gesture.up();
      await tester.pump();

      final menu = tester.widget<AppContextMenuRegion>(
        find.ancestor(of: title, matching: find.byType(AppContextMenuRegion)),
      );
      final preserve = menu.shouldPreserveSelectionOnSecondaryTap!;
      expect(preserve(paragraph.localToGlobal(character(3).center)), isTrue);
      expect(preserve(paragraph.localToGlobal(character(8).center)), isFalse);
    });

    testWidgets('קורא המסך מקבל את הכותרת המלאה גם כשהתצוגה מקוצרת', (
      tester,
    ) async {
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
      );
      final text = deepestTitleText(tester)!;
      expect(text.data, startsWith('…, '));
      expect(
        tester.getSemantics(find.byWidget(text)).label,
        contains(fullTitle),
      );
    });

    List<String> trackClipboard(WidgetTester tester) {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      return copied;
    }

    SelectableRegionState titleSelection(WidgetTester tester) =>
        tester.state<SelectableRegionState>(
          find.descendant(
            of: find.byType(AppSelectionArea),
            matching: find.byType(SelectableRegion),
          ),
        );

    Future<void> copySelection(
      WidgetTester tester,
      SelectableRegionState region,
    ) async {
      region.contextMenuButtonItems
          .firstWhere((item) => item.type == ContextMenuButtonType.copy)
          .onPressed!();
      await tester.pump();
    }

    group('issue6447:', () {
      const cases = [
        (
          name: 'deduplicates the Eizehu Mekoman report',
          book: 'איזהו מקומן על עירובין',
          headings: [
            'איזהו מקומן על עירובין',
            'איזהו מקומן על עירובין',
            'פרק שלישי - בכל מערבין',
            'דף ל',
          ],
          expected: 'איזהו מקומן על עירובין, פרק שלישי - בכל מערבין, דף ל',
        ),
        (
          name: 'deduplicates the Shaarei Yosher report',
          book: 'שערי ישר חלק א - ב',
          headings: [
            'שערי ישר חלק א - ב',
            'שערי ישר חלק א - ב',
            'שער ב הלכות החזקות',
            'פרק ה',
          ],
          expected: 'שערי ישר חלק א - ב, שער ב הלכות החזקות, פרק ה',
        ),
        (
          name: 'keeps a comma inside a repeated heading',
          book: 'ספר בדיקה',
          headings: ['מבוא, מבוא', 'מבוא, מבוא', 'סעיף א'],
          expected: 'ספר בדיקה, מבוא, מבוא, סעיף א',
        ),
        (
          name: 'deduplicates a deeper heading without a book-title prefix',
          book: 'ספר בדיקה',
          headings: ['פרק ראשון', 'פרק ראשון', 'סעיף א'],
          expected: 'ספר בדיקה, פרק ראשון, סעיף א',
        ),
        (
          name: 'preserves short repeated coordinates',
          book: 'ספר בדיקה',
          headings: ['ספר בדיקה', 'א', 'א'],
          expected: 'ספר בדיקה, א, א',
        ),
        (
          name: 'preserves nonadjacent repeated headings',
          book: 'ספר בדיקה',
          headings: ['פרק ראשון', 'סעיף א', 'פרק ראשון'],
          expected: 'ספר בדיקה, פרק ראשון, סעיף א, פרק ראשון',
        ),
      ];

      for (final scenario in cases) {
        testWidgets(scenario.name, (tester) async {
          final copied = trackClipboard(tester);
          final toc = _tocChain(scenario.headings);
          final raw = refFromTocList(0, toc);
          await pumpWithTitle(
            tester,
            bookTitle: scenario.book,
            currentTitle: raw,
            tableOfContents: toc,
            size: const Size(3600, 900),
          );

          expect(tester.takeException(), isNull);
          final titleText = tester.widgetList<Text>(
            find.descendant(
              of: find.byType(AppSelectionArea),
              matching: find.byType(Text),
            ),
          );
          expect(
            titleText
                .map((text) => text.semanticsLabel ?? text.data ?? '')
                .join(),
            scenario.expected,
          );
          if (titleText.any((text) => text.semanticsLabel != null)) {
            expect(
              tester
                  .widgetList<Tooltip>(find.byType(Tooltip))
                  .map((tooltip) => tooltip.message),
              contains(scenario.expected),
            );
          }
          final region = titleSelection(tester);
          region.selectAll(SelectionChangedCause.keyboard);
          await tester.pump();
          await copySelection(tester, region);
          // Preserve native RTL Row selection order independently of title deduplication.
          final expectedCopy =
              scenario.name == 'preserves short repeated coordinates'
              ? 'א, אספר בדיקה, '
              : scenario.expected;
          expect(copied, [expectedCopy]);
          expect(refFromTocList(0, toc), raw);
          expect(headingPathFromTocList(0, toc), scenario.headings);
        });
      }

      for (final location in ['קכ״ג', '1234']) {
        testWidgets('preserves both numeric TOC levels for $location', (
          tester,
        ) async {
          const bookTitle = 'ספר בדיקה';
          final toc = TocParser.parseEntriesFromContent(
            '# $location\n## $location\nטקסט הגוף',
          );
          final raw = refFromTocList(1, toc);
          expect(raw, '$location, $location');
          await pumpWithTitle(
            tester,
            bookTitle: bookTitle,
            currentTitle: raw,
            tableOfContents: toc,
            visibleIndex: 1,
            size: const Size(3600, 900),
          );
          final titleText = tester.widgetList<Text>(
            find.descendant(
              of: find.byType(AppSelectionArea),
              matching: find.byType(Text),
            ),
          );
          expect(
            titleText.map((text) => text.semanticsLabel ?? text.data).join(),
            '$bookTitle, $raw',
          );
        });
      }

      for (final hasStaleToc in [false, true]) {
        testWidgets(
          'preserves an unmatched title with ${hasStaleToc ? 'stale' : 'empty'} TOC',
          (tester) async {
            const raw = 'ספר בדיקה, פרק ראשון, פרק ראשון';
            final copied = trackClipboard(tester);
            await pumpWithTitle(
              tester,
              bookTitle: 'ספר בדיקה',
              currentTitle: raw,
              tableOfContents: hasStaleToc ? _tocChain(['פרק אחר']) : const [],
              size: const Size(3600, 900),
            );
            final region = titleSelection(tester);
            region.selectAll(SelectionChangedCause.keyboard);
            await tester.pump();
            await copySelection(tester, region);
            expect(copied, [raw]);
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets('elides at heading boundaries and copies the unique title', (
        tester,
      ) async {
        const headings = [
          'שמירת שבת כהלכתה',
          'שמירת שבת כהלכתה',
          'חלק א',
          'פרק כ - דיני הוצאה',
          'סעיף יג',
        ];
        const expected = 'שמירת שבת כהלכתה, חלק א, פרק כ - דיני הוצאה, סעיף יג';
        final toc = _tocChain(headings);
        final copied = trackClipboard(tester);
        await pumpWithTitle(
          tester,
          bookTitle: 'שמירת שבת כהלכתה',
          currentTitle: refFromTocList(0, toc),
          tableOfContents: toc,
        );

        final shown = deepestTitleText(tester)!;
        expect(shown.data, startsWith('…, '));
        expect(
          tester.getSemantics(find.byWidget(shown)).label,
          contains(expected),
        );
        expect(
          tester
              .widgetList<Tooltip>(find.byType(Tooltip))
              .map((tooltip) => tooltip.message),
          contains(expected),
        );
        final region = titleSelection(tester);
        region.selectAll(SelectionChangedCause.keyboard);
        await tester.pump();
        await copySelection(tester, region);
        expect(copied, [expected]);
        expect(headingPathFromTocList(0, toc), headings);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('העתקת כותרת מקוצרת מחזירה את הכותרת המלאה', (tester) async {
      final copied = trackClipboard(tester);
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
      );
      expect(deepestTitleText(tester)?.data, startsWith('…, '));

      final region = titleSelection(tester);
      region.selectAll(SelectionChangedCause.keyboard);
      await tester.pump();
      await copySelection(tester, region);

      expect(copied, [fullTitle]);
    });

    testWidgets('בלי סימן השמטה, רק בחירה מלאה משחזרת את החלק שהושמט', (
      tester,
    ) async {
      final copied = trackClipboard(tester);
      await pumpWithTitle(
        tester,
        bookTitle: bookTitle,
        currentTitle: location,
        tableOfContents: toc,
        size: const Size(900, 900),
      );
      final title = find.byWidget(deepestTitleText(tester)!);
      expect(tester.widget<Text>(title).data, 'סעיף יג');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      final prefix = paragraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 3),
          )
          .single
          .toRect();
      final gesture = await tester.startGesture(
        paragraph.localToGlobal(prefix.centerRight - const Offset(1, 0)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(
        paragraph.localToGlobal(prefix.centerLeft + const Offset(1, 0)),
      );
      await gesture.up();
      await tester.pump();

      final region = titleSelection(tester);
      await copySelection(tester, region);
      expect(copied, ['סעי']);

      region.selectAll(SelectionChangedCause.keyboard);
      await tester.pump();
      await copySelection(tester, region);
      expect(copied, ['סעי', fullTitle]);
    });
  });

  group('כותרת הספר בסרגל אינה ניתנת לבחירה (issue #6776)', () {
    Finder headerText(String text) => find.descendant(
      of: find.byType(AppTopBarTitle),
      matching: find.textContaining(text),
    );

    Finder selectableAround(Finder finder) =>
        find.ancestor(of: finder, matching: find.byType(SelectableRegion));

    for (final narrow in [false, true]) {
      testWidgets(
        'שם הספר והמחבר אינם בתוך אזור בחירה${narrow ? ' (כותרת מקוצרת)' : ''}',
        (tester) async {
          const headings = ['חלק א', 'פרק כ - דיני הוצאה', 'סעיף יג'];
          await pumpWithTitle(
            tester,
            bookTitle: 'שמירת שבת כהלכתה',
            author: 'מחבר הספר',
            currentTitle: narrow ? headings.join(', ') : 'א',
            tableOfContents: narrow ? _tocChain(headings) : const [],
          );
          expect(tester.takeException(), isNull);

          final title = headerText(narrow ? 'סעיף יג' : 'שמירת שבת כהלכתה');
          expect(title, findsWidgets);
          if (narrow) {
            expect(tester.widget<Text>(title.first).data, startsWith('…, '));
          }
          expect(selectableAround(title), findsNothing);
          expect(selectableAround(headerText('מחבר הספר')), findsNothing);

          // טקסט הספר שמתחת לסרגל נשאר ניתן לבחירה כמו קודם.
          expect(
            selectableAround(find.textContaining('שורה א', findRichText: true)),
            findsWidgets,
          );
        },
      );
    }

    testWidgets('גרירה על הכותרת אינה בוחרת טקסט להעתקה', (tester) async {
      await pumpWithTitle(
        tester,
        bookTitle: 'שמירת שבת כהלכתה',
        currentTitle: 'א',
      );
      final title = headerText('שמירת שבת כהלכתה').first;
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      Rect character(int offset) => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: offset + 1),
          )
          .single
          .toRect();
      final gesture = await tester.startGesture(
        paragraph.localToGlobal(character(0).centerRight - const Offset(1, 0)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(paragraph.localToGlobal(character(5).centerLeft));
      await gesture.up();
      await tester.pump();

      expect(paragraph.selections, isEmpty);
    });
  });

  group('מקור הכותרת הארוכה: פסקת גוף שסומנה כ-heading ב-Word', () {
    test('פסקה בסגנון heading 3 הופכת לערך תוכן עניינים באורך מלא', () {
      // בדיוק המבנה של הקובץ שדווח: styleId מספרי ("3") שהוגדר ב-styles.xml
      // כ-heading 3 — ולכן פסקת גוף שלמה נכנסת לתוכן העניינים.
      final content =
          '<h1>שור גמל וחמור</h1>\n'
          '<h3>$_longLocation</h3>\n'
          'טקסט הגוף';

      final toc = TocParser.parseEntriesFromContent(content);
      final ref = refFromTocList(1, toc);

      expect(
        addBookTitleToRef(ref, 'שור גמל וחמור'),
        'שור גמל וחמור, $_longLocation',
        reason: 'זה הטקסט שמגיע לסרגל העליון — ולכן חייב להיחתך בתצוגה',
      );
    });
  });
}

const double _kTolerance = 0.5;

/// מלבני חלקי הכותרת בסרגל העליון (שם הספר והמיקום).
List<Rect> _titleTextRects(WidgetTester tester) {
  final finder = find.descendant(
    of: find.descendant(
      of: find.byType(AppTopBar),
      matching: find.byType(AppSelectionArea),
    ),
    matching: find.byType(Text),
  );
  final rects = <Rect>[];
  for (final element in finder.evaluate()) {
    final text = (element.widget as Text).data;
    if (text == null || text.trim().isEmpty) continue;
    rects.add(tester.getRect(find.byWidget(element.widget)));
  }
  expect(rects, isNotEmpty, reason: 'לא נמצא טקסט כותרת בסרגל העליון');
  return rects;
}

/// שרשרת כותרות מקוננות שכולן חלות על השורה הראשונה, כמו בספר אמיתי.
List<TocEntry> _tocChain(List<String> headings) {
  TocEntry? parent;
  final roots = <TocEntry>[];
  for (var i = 0; i < headings.length; i++) {
    final entry = TocEntry(
      text: headings[i],
      index: 0,
      level: i + 2,
      parent: parent,
    );
    (parent?.children ?? roots).add(entry);
    parent = entry;
  }
  return roots;
}

TextBookLoaded _loadedState(
  TextBook book,
  String currentTitle, {
  TextDisplayPolicy? displayPolicy,
  List<TocEntry> tableOfContents = const [],
  int visibleIndex = 0,
}) {
  return TextBookLoaded(
    displayPolicy: displayPolicy,
    book: book,
    showLeftPane: false,
    content: const ['שורה א', 'שורה ב', 'שורה ג'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: tableOfContents,
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: [visibleIndex],
    selectedIndex: 0,
    searchText: '',
    currentTitle: currentTitle,
    searchMode: SearchMode.exact,
  );
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  @override
  bool addBookmark({
    required String ref,
    required Book book,
    required int index,
    List<String>? commentatorsToShow,
    BookmarkTargetKind targetKind = BookmarkTargetKind.book,
    String? label,
  }) {
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  _FakeShamorZachorDataProvider();

  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  _FakeShamorZachorProgressProvider();

  @override
  Future<void> ensureLoaded() async {}
}
