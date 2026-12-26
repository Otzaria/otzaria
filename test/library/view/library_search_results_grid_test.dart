import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  @override
  final navigationHistory = LibraryNavigationHistory();
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryUpdateBloc
    extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

/// מספק CalendarState קבוע בלי להריץ את אתחול ה-cubit האמיתי.
class _StubCalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _StubCalendarCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Category _category(
  String title,
  Category parent, {
  String description = '',
  String shortDescription = '',
  bool isOfficial = false,
}) {
  final category = Category(
    title: title,
    description: description,
    shortDescription: shortDescription,
    order: 0,
    subCategories: [],
    books: [],
    parent: parent,
    isOfficial: isOfficial,
  );
  parent.subCategories.add(category);
  return category;
}

Future<void> _pumpLibraryBrowser(
  WidgetTester tester,
  LibraryState state, {
  required Size size,
  double? textScale,
  bool showPreview = true,
  bool isLibraryEmpty = false,
  String viewMode = 'grid',
  Stream<LibraryState> states = const Stream.empty(),
}) async {
  final libraryBloc = _MockLibraryBloc();
  final settingsBloc = _MockSettingsBloc();
  final navigationBloc = _MockNavigationBloc();
  final libraryUpdateBloc = _MockLibraryUpdateBloc();
  final calendarCubit = _StubCalendarCubit(CalendarState.initial());

  whenListen(libraryBloc, states, initialState: state);
  whenListen(
    settingsBloc,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial().copyWith(
      libraryShowPreview: showPreview,
      libraryViewMode: viewMode,
    ),
  );
  whenListen(
    navigationBloc,
    const Stream<NavigationState>.empty(),
    initialState: NavigationState(
      currentScreen: Screen.library,
      isLibraryEmpty: isLibraryEmpty,
    ),
  );
  whenListen(
    libraryUpdateBloc,
    const Stream<LibraryUpdateState>.empty(),
    initialState: const LibraryUpdateState(),
  );

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.reset();
    await libraryBloc.close();
    await settingsBloc.close();
    await navigationBloc.close();
    await libraryUpdateBloc.close();
    await calendarCubit.close();
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(),
      locale: const Locale('he', 'IL'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: textScale == null ? null : TextScaler.linear(textScale),
        ),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
      home: MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: FocusRepository()),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<LibraryUpdateBloc>.value(value: libraryUpdateBloc),
          BlocProvider<CalendarCubit>.value(value: calendarCubit),
          BlocProvider<CustomFoldersBloc>(
            create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
          ),
        ],
        child: const LibraryBrowser(),
      ),
    ),
  );
  await tester.pump();
  // כפתור הדף היומי גולש עם CalendarState מדומה — לא נושא הבדיקה.
  tester.takeException();
}

ThemeData _theme() => AppThemeData.light(
  ColorScheme.fromSeed(seedColor: Colors.blue),
  compactMenuMode: false,
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  testWidgets('רשת תוצאות החיפוש במסך צר אינה מייצרת כרטיסים גבוהים', (
    tester,
  ) async {
    final library = Library(categories: []);
    await _pumpLibraryBrowser(
      tester,
      LibraryState(
        library: library,
        currentCategory: library,
        searchResults: [
          TextBook(title: 'משנה ברורה', author: 'החפץ חיים'),
          TextBook(title: 'שולחן ערוך', author: 'מרן הבית יוסף'),
        ],
        searchQuery: 'ברורה',
      ),
      size: const Size(411, 731),
    );

    expect(find.byType(BookGridItem), findsWidgets);
    expect(
      tester.getSize(find.byType(BookGridItem).first).height,
      lessThanOrEqualTo(130),
    );
  });

  testWidgets('search shows installed and personal Bavli PDFs beside text', (
    tester,
  ) async {
    final library = Library(categories: []);
    final bavli = _category(DatabaseConstants.talmudBavliFolderName, library);
    final seder = _category('סדר זרעים', bavli);
    final text = TextBook(title: 'ברכות', category: seder);
    final installed = PdfBook(
      title: text.title,
      path: r'C:\books\תלמוד בבלי\ברכות.pdf',
      externalLibraryId: DatabaseConstants.talmudBavliPdfExternalLibraryId(
        text.title,
      ),
      category: bavli,
    );
    final personal = PdfBook(
      title: text.title,
      path: '/personal/ברכות.PDF',
      source: BookSource.user,
    );
    seder.books.add(text);
    bavli.books.addAll([installed, personal]);

    await _pumpLibraryBrowser(
      tester,
      LibraryState(
        library: library,
        currentCategory: library,
        searchResults: [text, installed, personal],
        searchQuery: text.title,
      ),
      size: const Size(1000, 800),
    );

    expect(
      tester
          .widgetList<BookGridItem>(find.byType(BookGridItem))
          .map(
            (card) => card.book,
          ),
      unorderedEquals([same(text), same(installed), same(personal)]),
    );
  });

  testWidgets(
    'תיקיות באותו שם בתוצאות החיפוש ברשת מציגות את נתיב האב (issue #1718)',
    (tester) async {
      final library = Library(categories: []);
      final shasCommentaries = _category(
        'מפרשים',
        _category('תלמוד בבלי', library),
      );
      final shulchanAruchCommentaries = _category(
        'מפרשים',
        _category('שולחן ערוך', _category('הלכה', library)),
      );
      await _pumpLibraryBrowser(
        tester,
        LibraryState(
          library: library,
          currentCategory: library,
          searchResults: const [],
          searchCategoryResults: [
            _category('בית מאיר', shasCommentaries),
            _category('בית מאיר', shulchanAruchCommentaries),
          ],
          searchQuery: 'בית מאיר',
        ),
        size: const Size(1200, 800),
      );

      final cards = find.byType(CategoryGridItem);
      expect(cards, findsNWidgets(2));
      Finder inCard(int index, String text) =>
          find.descendant(of: cards.at(index), matching: find.text(text));
      expect(inCard(0, 'תלמוד בבלי, מפרשים'), findsOneWidget);
      expect(inCard(1, 'הלכה, שולחן ערוך, מפרשים'), findsOneWidget);
    },
  );

  group('מדפים רשמיים לפני הספרים ובמשבצת מצומצמת (issue #2691)', () {
    LibraryState mishnaSearch({bool nestedOfficial = false}) {
      final library = Library(categories: []);
      final parent = nestedOfficial
          ? _category('מדף האב', library, isOfficial: true)
          : library;
      final official = _category(
        'משנה',
        parent,
        isOfficial: true,
        description: nestedOfficial ? 'תיאור המדף' : '',
      );
      final personal = _category(
        'משנה - סיכומים',
        _category('ספרים אישיים', library),
      );
      return LibraryState(
        library: library,
        currentCategory: library,
        searchResults: [
          TextBook(title: 'משנה ברורה', author: 'החפץ חיים'),
          TextBook(title: 'משניות', author: 'רבי יהודה הנשיא'),
        ],
        // סדר הבלוק: הספרים הרשמיים והאישיים מעורבבים.
        searchCategoryResults: [personal, official],
        searchQuery: 'משנה',
      );
    }

    for (final (size, scale) in [
      (const Size(1200, 800), 1.0),
      (const Size(1200, 800), 2.0),
      (const Size(411, 731), 1.0),
    ]) {
      testWidgets('רשת ברוחב ${size.width} ובהגדלה $scale', (tester) async {
        await _pumpLibraryBrowser(
          tester,
          mishnaSearch(),
          size: size,
          textScale: scale,
          showPreview: false,
        );
        expect(tester.takeException(), isNull);

        final officialCard = find.widgetWithText(CategoryGridItem, 'משנה');
        final personalCard = find.widgetWithText(
          CategoryGridItem,
          'משנה - סיכומים',
        );
        final books = find.byType(BookGridItem);
        expect(officialCard, findsOneWidget);
        expect(personalCard, findsOneWidget);
        expect(books, findsNWidgets(2));

        final officialRect = tester.getRect(officialCard);
        final bookRect = tester.getRect(books.first);
        // המדף הרשמי בשורה משלו לפני הספרים; האישי אחרי הספרים.
        expect(officialRect.bottom, lessThan(bookRect.top));
        expect(
          tester.getRect(personalCard).top,
          greaterThan(tester.getRect(books.last).bottom),
        );
        expect(tester.widget<CategoryGridItem>(officialCard).compact, isTrue);
        expect(tester.widget<CategoryGridItem>(personalCard).compact, isFalse);
        if (scale == 1.0) {
          // לפחות שליש מכרטיס ספר; בטלפון רצפת שתי השורות (שם ונתיב,
          // #6893) מגביהה אותה, אבל היא עדיין נמוכה בהרבה מכרטיס ספר.
          expect(
            officialRect.height,
            inInclusiveRange(bookRect.height / 3 - 4, bookRect.height / 2),
            reason: 'משבצת המדף נמוכה מכרטיס ספר',
          );
        }
        // שום טקסט אינו חורג מהמשבצת.
        final bounds = officialRect.inflate(0.01);
        for (final text
            in find
                .descendant(of: officialCard, matching: find.byType(Text))
                .evaluate()) {
          final rect = tester.getRect(find.byWidget(text.widget));
          expect(rect.top, greaterThanOrEqualTo(bounds.top));
          expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
        }
      });
    }

    // issue #6893: שם מדף ארוך לא נחתך בגלל הנתיב שלצידו. הנתיב בשורה שנייה,
    // כמו שורת המחבר בכרטיס ספר.
    for (final (size, scale) in [
      (const Size(1200, 800), 1.0),
      (const Size(1200, 800), 2.0),
      (const Size(411, 731), 1.0),
    ]) {
      testWidgets(
        'שם המדף ברוחב מלא והנתיב מתחתיו ברוחב ${size.width} ובהגדלה $scale',
        (tester) async {
          const title = 'באר היטב (על התורה)';
          final library = Library(categories: []);
          final parent = _category(
            'תנ״ך, מפרשים, מפרשים נוספים',
            _category('ספרי מפרשים', library, isOfficial: true),
            isOfficial: true,
          );
          await _pumpLibraryBrowser(
            tester,
            LibraryState(
              library: library,
              currentCategory: library,
              searchResults: [TextBook(title: 'באר היטב', author: 'מחבר')],
              searchCategoryResults: [
                _category(title, parent, isOfficial: true),
              ],
              searchQuery: 'באר היטב',
            ),
            size: size,
            textScale: scale,
            showPreview: false,
          );
          expect(tester.takeException(), isNull);

          final shelf = find.widgetWithText(CategoryGridItem, title);
          expect(tester.widget<CategoryGridItem>(shelf).compact, isTrue);
          final titleText = find.descendant(
            of: shelf,
            matching: find.text(title),
          );
          final pathText = find.descendant(
            of: shelf,
            matching: find.textContaining(parent.title),
          );
          final titleParagraph = tester.renderObject<RenderParagraph>(
            titleText,
          );
          expect(
            titleParagraph.didExceedMaxLines,
            isFalse,
            reason: 'שם המדף אינו נחתך ב-"..."',
          );
          final titleRect = tester.getRect(titleText);
          final pathRect = tester.getRect(pathText);
          expect(
            pathRect.top,
            greaterThanOrEqualTo(titleRect.bottom - 0.01),
            reason: 'הנתיב בשורה שנייה, מתחת לשם',
          );
          final bounds = tester.getRect(shelf).inflate(0.01);
          for (final rect in [titleRect, pathRect]) {
            expect(rect.top, greaterThanOrEqualTo(bounds.top));
            expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
          }
          expect(
            bounds.bottom,
            lessThan(tester.getTopLeft(find.byType(BookGridItem).first).dy),
          );
        },
      );
    }

    testWidgets('המדף מתאים עצמו להגדלת טקסט ולשינוי גודל החלון', (
      tester,
    ) async {
      await _pumpLibraryBrowser(
        tester,
        mishnaSearch(nestedOfficial: true),
        size: const Size(1200, 800),
        showPreview: false,
      );
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(822, 1462);
      await tester.pump();

      final shelf = find.widgetWithText(CategoryGridItem, 'משנה');
      final initialHeight = tester.getSize(shelf).height;
      final platform = tester.platformDispatcher;
      addTearDown(platform.clearTextScaleFactorTestValue);
      platform.textScaleFactorTestValue = 2;
      await tester.pump();

      expect(tester.takeException(), isNull);
      final bounds = tester.getRect(shelf);
      expect(bounds.height, greaterThan(initialHeight));
      for (final item in [find.text('מדף האב'), find.byTooltip('תיאור המדף')]) {
        final rect = tester.getRect(item);
        expect(rect.top, greaterThanOrEqualTo(bounds.top));
        expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
      }
      expect(
        bounds.bottom,
        lessThan(tester.getTopLeft(find.byType(BookGridItem).first).dy),
      );
    });

    testWidgets('המדף הרשמי מקבל את המיקוד הראשון וחץ מטה עובר לספרים', (
      tester,
    ) async {
      await _pumpLibraryBrowser(
        tester,
        mishnaSearch(),
        size: const Size(1200, 800),
        showPreview: false,
      );
      final officialCard = find.widgetWithText(CategoryGridItem, 'משנה');
      final focusNode = tester.widget<CategoryGridItem>(officialCard).focusNode;
      expect(focusNode, isNotNull);
      focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        focused.findAncestorWidgetOfExactType<BookGridItem>(),
        isNotNull,
      );
    });

    testWidgets('רשימה: המדף הרשמי ראשון, התיקייה האישית אחרי הספרים', (
      tester,
    ) async {
      await _pumpLibraryBrowser(
        tester,
        mishnaSearch(),
        size: const Size(1200, 800),
        showPreview: false,
        viewMode: 'list',
      );
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('משנה'), lessThan(top('משנה ברורה')));
      expect(top('משניות'), lessThan(top('משנה - סיכומים')));
    });

    // issue #8277: 'פלא' מצא 25 מדפים 'ספר הפלאה' (פלא רק בתוך מילה), והם
    // הוצגו לפני 'פלא יועץ'. מדף רשמי קודם לספרים רק כשהשאילתה פותחת מילה בשמו.
    LibraryState peleSearch() {
      final library = Library(categories: []);
      final mishneTorah = _category('משנה תורה', library, isOfficial: true);
      return LibraryState(
        library: library,
        currentCategory: library,
        searchResults: [TextBook(title: 'פלא יועץ', author: 'רבי אליעזר פאפו')],
        searchCategoryResults: [
          _category('ספר הפלאה', mishneTorah, isOfficial: true),
          _category('פלאי הכנסת', library, isOfficial: true),
        ],
        searchQuery: 'פלא',
      );
    }

    for (final viewMode in ['grid', 'list']) {
      testWidgets('$viewMode: מדף שבו השאילתה רק בתוך מילה בא אחרי הספרים', (
        tester,
      ) async {
        await _pumpLibraryBrowser(
          tester,
          peleSearch(),
          size: const Size(1200, 800),
          showPreview: false,
          viewMode: viewMode,
        );
        double top(String text) => tester.getTopLeft(find.text(text)).dy;
        expect(top('פלאי הכנסת'), lessThan(top('פלא יועץ')));
        expect(top('פלא יועץ'), lessThan(top('ספר הפלאה')));
      });
    }

    // כתיב אחר של אותה מילה ('זוהר' ל'זהר') מוצא את המדף כמו את הספרים, והמדף
    // נשאר לפניהם כמו ב-dev: רק שאילתה שבאמצע מילה מורידה מדף אחרי הספרים.
    testWidgets('מדף שנמצא בכתיב אחר של מילה בשמו קודם לספרים', (
      tester,
    ) async {
      final library = Library(categories: []);
      await _pumpLibraryBrowser(
        tester,
        LibraryState(
          library: library,
          currentCategory: library,
          searchResults: [TextBook(title: 'תיקוני זהר', author: '')],
          searchCategoryResults: [_category('זהר', library, isOfficial: true)],
          searchQuery: 'זוהר',
        ),
        size: const Size(1200, 800),
        showPreview: false,
      );
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('זהר'), lessThan(top('תיקוני זהר')));
    });
  });

  testWidgets('סינון לפי קטגוריה מסנן גם את התיקיות בתוצאות (issue #2070)', (
    tester,
  ) async {
    final library = Library(categories: []);
    await _pumpLibraryBrowser(
      tester,
      LibraryState(
        library: library,
        currentCategory: library,
        searchResults: [TextBook(title: 'דברי תורה', topics: 'קבלה, רמח"ל')],
        searchCategoryResults: [
          _category(
            'דברי חיים',
            _category('שות', _category('אחרונים', library)),
          ),
          _category('דברי שלום', _category('קבלה', library)),
        ],
        selectedTopics: const ['קבלה'],
        searchQuery: 'דברי',
      ),
      size: const Size(1200, 800),
    );

    expect(find.byType(CategoryGridItem), findsOneWidget);
    expect(find.text('דברי חיים'), findsNothing);
  });

  testWidgets('בלי ספרייה אין כפתור עדכון ספרייה (issue #2028)', (
    tester,
  ) async {
    final library = Library(categories: []);
    for (final empty in [false, true]) {
      await _pumpLibraryBrowser(
        tester,
        LibraryState(library: library, currentCategory: library),
        size: const Size(1200, 800),
        isLibraryEmpty: empty,
      );
      // בלי seforim.db העדכון נכשל ב-SqliteException(14); ההורדה במסך ההגדרה.
      expect(
        find.byIcon(FluentIcons.arrow_sync_24_regular),
        empty ? findsNothing : findsOneWidget,
      );
    }
  });

  for (final width in [
    320.0,
    411.0,
    600.0,
    799.0,
    800.0,
    999.0,
    1000.0,
    1099.0,
    1100.0,
    1249.0,
    1250.0,
    1400.0,
  ]) {
    for (final scale in [1.0, 1.5, 2.0, 2.25]) {
      testWidgets('נתיבי תיקיות נראים ללא גלישה ברוחב $width ובהגדלה $scale', (
        tester,
      ) async {
        final library = Library(categories: []);
        const title = 'הגהות מהר״ם די לונזאנו על תלמוד ירושלמי';
        final parent = _category(
          'תלמוד ירושלמי, מפרשים, הגהות מהר״ם די לונזאנו על תלמוד ירושלמי',
          library,
        );
        await _pumpLibraryBrowser(
          tester,
          LibraryState(
            library: library,
            currentCategory: library,
            searchResults: const [],
            searchCategoryResults: [
              _category(
                title,
                parent,
                description: 'תיאור מלא של הקטגוריה',
                shortDescription: 'תיאור קצר של הקטגוריה',
              ),
              _category(title, parent),
              _category(title, library),
            ],
            searchQuery: 'הגהות',
          ),
          size: Size(width, 900),
          textScale: scale,
          showPreview: false,
        );

        final cards = find.byType(CategoryGridItem);
        expect(cards, findsNWidgets(3));
        for (var index = 0; index < 3; index++) {
          final card = cards.at(index);
          final texts = find.descendant(of: card, matching: find.byType(Text));
          final bounds = tester.getRect(card).deflate(10);
          for (final text in texts.evaluate()) {
            final rect = tester.getRect(find.byWidget(text.widget));
            expect(rect.top, greaterThanOrEqualTo(bounds.top - 0.01));
            expect(rect.bottom, lessThanOrEqualTo(bounds.bottom + 0.01));
            expect(Directionality.of(text), TextDirection.rtl);
            expect(MediaQuery.textScalerOf(text).scale(16), 16 * scale);
          }
          expect(
            tester
                .widget<LibraryItemTitle>(
                  find.descendant(
                    of: card,
                    matching: find.byType(LibraryItemTitle),
                  ),
                )
                .maxLines,
            2,
          );
        }
        expect(find.text(parent.title), findsNWidgets(2));
        for (final text in tester.widgetList<Text>(find.text(parent.title))) {
          expect(text.maxLines, 1);
          expect(text.overflow, TextOverflow.ellipsis);
        }
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == parent.title,
          ),
          findsNWidgets(2),
        );
      });
    }
  }

  for (final scale in [1.0, 2.25]) {
    testWidgets('דפדוף ותוצאות ללא נתיב שומרים על גובה הכרטיס בהגדלה $scale', (
      tester,
    ) async {
      final library = Library(categories: []);
      final category = _category(
        'הגהות מהר״ם די לונזאנו על תלמוד ירושלמי',
        library,
      )..books.add(TextBook(title: 'ספר'));
      await _pumpLibraryBrowser(
        tester,
        LibraryState(library: library, currentCategory: library),
        size: const Size(800, 900),
        textScale: scale,
        showPreview: false,
      );
      final browsingHeight = tester
          .getSize(find.byType(CategoryGridItem))
          .height;
      final ratio = scale == 1 ? 1.8 : 1.45;
      expect(browsingHeight, closeTo((800 - 60 - 28) / 3 / ratio, 0.001));
      expect(
        tester.widget<MyGridView>(find.byType(MyGridView)).minItemHeight,
        0,
      );
      expect(
        (tester.widget<GridView>(find.byType(GridView)).gridDelegate
                as SliverGridDelegateWithFixedCrossAxisCount)
            .mainAxisExtent,
        isNull,
      );
      await _pumpLibraryBrowser(
        tester,
        LibraryState(
          library: library,
          currentCategory: library,
          searchResults: const [],
          searchCategoryResults: [category],
          searchQuery: 'הגהות',
        ),
        size: const Size(800, 900),
        textScale: scale,
        showPreview: false,
      );
      expect(
        tester.getSize(find.byType(CategoryGridItem)).height,
        browsingHeight,
      );
      expect(
        tester.widget<MyGridView>(find.byType(MyGridView)).minItemHeight,
        0,
      );
      expect(find.byType(LibraryOverflowTooltipText), findsOneWidget);
    });
  }

  testWidgets('הקלדה בשדה אינה בונה מחדש את כרטיסי התוצאות (perf)', (
    tester,
  ) async {
    final library = Library(categories: []);
    final results = [for (var i = 0; i < 5; i++) TextBook(title: 'ספר $i')];
    final state = LibraryState(
      library: library,
      currentCategory: library,
      searchResults: results,
      searchQuery: 'ספר',
    );
    final states = StreamController<LibraryState>.broadcast();
    addTearDown(states.close);
    await _pumpLibraryBrowser(
      tester,
      state,
      size: const Size(1200, 800),
      states: states.stream,
    );
    final card = tester.widget(find.byType(BookGridItem).first);

    states.add(state.copyWith(searchQuery: 'ספר ', searchResults: results));
    await tester.pump();
    await tester.pump();

    expect(tester.widget(find.byType(BookGridItem).first), same(card));
  });

  testWidgets('הודעת המצב הריק מתעדכנת בכל הקלדה', (tester) async {
    final controller = FocusRepository().librarySearchController..text = 'אבג';
    addTearDown(controller.clear);
    final library = Library(categories: []);
    final state = LibraryState(
      library: library,
      currentCategory: library,
      searchResults: const [],
      searchQuery: 'אבג',
    );
    final states = StreamController<LibraryState>.broadcast();
    addTearDown(states.close);
    await _pumpLibraryBrowser(
      tester,
      state,
      size: const Size(1200, 800),
      states: states.stream,
    );
    expect(find.text('אין תוצאות עבור "אבג"'), findsOneWidget);

    controller.text = 'אבגד';
    states.add(state.copyWith(searchQuery: 'אבגד', searchResults: const []));
    await tester.pump();
    await tester.pump();

    expect(find.text('אין תוצאות עבור "אבגד"'), findsOneWidget);
  });

  for (final inSubCategory in [true, false]) {
    testWidgets(
      'הרמז "לחפש בתיקייה אחרת" מוצג רק כשהחיפוש נשמר (בתת-תיקייה: $inSubCategory)',
      (tester) async {
        final controller = FocusRepository().librarySearchController
          ..text = 'אבג';
        addTearDown(controller.clear);
        final library = Library(categories: []);
        final sub = _category('תנ"ך', library);
        await _pumpLibraryBrowser(
          tester,
          LibraryState(
            library: library,
            currentCategory: inSubCategory ? sub : library,
            searchResults: const [],
            searchQuery: 'אבג',
          ),
          size: const Size(1200, 800),
        );

        expect(find.text('אין תוצאות עבור "אבג"'), findsOneWidget);
        expect(
          find.text('ניתן לנסות לחפש בתיקייה אחרת'),
          inSubCategory ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  testWidgets(
    '"פתח חיפוש טקסט" מהמצב הריק מכבד את ברירות המחדל (issue #2360)',
    (
      tester,
    ) async {
      SearchDefaults.saveModeDefault(SearchMode.exact);
      SearchDefaults.saveDistanceDefault(3, mode: SearchMode.exact);
      addTearDown(
        () => SearchDefaults.saveDistanceDefault(0, mode: SearchMode.exact),
      );
      final searchController = FocusRepository().librarySearchController
        ..text = 'בראשית';
      addTearDown(searchController.clear);

      final library = Library(categories: []);
      await _pumpLibraryBrowser(
        tester,
        LibraryState(
          library: library,
          currentCategory: library,
          searchResults: const [],
          searchQuery: 'בראשית',
        ),
        size: const Size(1200, 800),
      );

      await tester.tap(find.text('פתח חיפוש טקסט'));
      await tester.pump();
      tester.takeException();

      final dialog = tester.widget<SearchDialog>(find.byType(SearchDialog));
      expect(dialog.existingTab!.queryController.text, 'בראשית');
      expect(dialog.existingTab!.searchBloc.state.distance, 3);
    },
  );
}
