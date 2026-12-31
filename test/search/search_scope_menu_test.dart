import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';
import 'scope_menu_harness.dart';
import '../helpers/key_chords.dart';

const _torahPath = '/תנ״ך/תורה';
const _halachaPath = '/הלכה';

final _bereshit = TextBook(title: 'בראשית', categoryPath: _torahPath);
final _shemot = TextBook(title: 'שמות', categoryPath: _torahPath);
final _berura = TextBook(title: 'משנה ברורה', categoryPath: _halachaPath);
final _graHalacha = TextBook(
  title: 'ביאור הגר"א על שלחן ערוך',
  categoryPath: _halachaPath,
);
final _graTorah = TextBook(
  title: 'ביאור הגר"א על התורה',
  categoryPath: _torahPath,
);

String _facet(String path, Book book) => FacetHelper.buildBookFacet(path, book);
final _bereshitFacet = _facet(_torahPath, _bereshit);
final _shemotFacet = _facet(_torahPath, _shemot);
final _beruraFacet = _facet(_halachaPath, _berura);
final _gra = {
  _facet(_halachaPath, _graHalacha),
  _facet(_torahPath, _graTorah),
};

Library _library({List<Book> more = const []}) => scopeLibrary([
  scopeCategory(
    'תנ״ך',
    children: [
      scopeCategory('תורה', books: [_bereshit, _shemot, _graTorah, ...more]),
    ],
  ),
  scopeCategory('הלכה', books: [_berura, _graHalacha]),
]);

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  // הקלדה בשדה הסינון מנורמלת במנוע ה-Rust.
  final engineReady = await tryInitSearchEngine();
  final skip = engineReady ? false : searchEngineSkipReason;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('כללי הבחירה', () {
    testWidgets('כשהכול מסומן, הסימון הראשון בוחר רק אותו', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      expect(scopeCheck(tester, 'כל הספרים'), isTrue);
      expect(scopeSummary(tester), 'כל הספרים');

      await openScope(tester, 'כל הספרים');
      expect(scopeCheck(tester, 'הלכה'), isFalse);
      await tapScope(tester, 'הלכה');

      expect(page.selection, {_halachaPath});
      expect(scopeCheck(tester, 'הלכה'), isTrue);
      expect(scopeCheck(tester, 'תנ״ך'), isFalse);
      expect(scopeSummary(tester), 'הלכה');
    });

    testWidgets('אותו כלל בתיבה עצמה ובספר בודד', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await openScope(tester, 'תנ״ך');
      await tester.tap(scopeCheckbox('שמות'));
      await tester.pumpAndSettle();
      expect(page.selection, {_shemotFacet});
    });

    testWidgets('"בחירת הכול" ואז ביטול של קטגוריה מוציא רק אותה', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await tapScope(tester, 'בחירת הכול');
      expect(page.selection, {'/'});
      expect(scopeCheck(tester, 'תנ״ך'), isTrue);
      expect(scopeCheck(tester, 'הלכה'), isTrue);

      await tapScope(tester, 'הלכה');
      expect(page.selection, {'/תנ״ך'});
      expect(scopeCheck(tester, 'תנ״ך'), isTrue);
      expect(scopeCheck(tester, 'הלכה'), isFalse);
      expect(scopeCheck(tester, 'בחירת הכול'), isNull);
    });

    testWidgets('"בחירת הכול" בתוך תיקייה פועלת עליה בלבד', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await openScope(tester, 'תנ״ך');
      await tapScope(tester, 'בחירת הכול');
      expect(page.selection, isNot(contains('/')));
      expect(scopeCheck(tester, 'בראשית'), isTrue);

      await tapScope(tester, 'בראשית');
      expect(page.selection, {_shemotFacet, _facet(_torahPath, _graTorah)});
    });

    testWidgets('ביטול הסימון האחרון חוזר לכל הספרים', (tester) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_halachaPath},
      );
      await openScope(tester, 'כל הספרים');
      await tapScope(tester, 'הלכה');
      expect(page.selection, {'/'});
      expect(scopeSummary(tester), 'כל הספרים');
    });

    testWidgets('בחירה חלקית: סימן ביניים בשורש ובתיקייה', (tester) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_bereshitFacet},
      );
      expect(scopeCheck(tester, 'כל הספרים'), isNull);
      await openScope(tester, 'כל הספרים');
      expect(scopeCheck(tester, 'תנ״ך'), isNull);

      page.select({_beruraFacet});
      await tester.pumpAndSettle();
      expect(scopeCheck(tester, 'תנ״ך'), isFalse);

      page.select({_bereshitFacet, '/base'});
      await tester.pumpAndSettle();
      expect(scopeCheck(tester, 'תנ״ך'), isNull);
      await tapScope(tester, 'תנ״ך');
      expect(scopeCheck(tester, 'תנ״ך'), isTrue);
      expect(page.selection, contains('/base'));
    });

    testWidgets('תקופה אינה מבטלת את כל הספרים, ואינה מזיזה את השורה', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      final before = tester.getTopLeft(scopeCheckbox('חז"ל'));
      await tester.tap(scopeCheckbox('חז"ל'));
      await tester.pumpAndSettle();
      expect(page.selection, {'/', FacetHelper.buildEraFacet('חז"ל')});
      expect(scopeCheck(tester, 'חז"ל'), isTrue);
      expect(tester.getTopLeft(scopeCheckbox('חז"ל')), before);
      expect(scopeSummary(tester), 'חז"ל');

      await tester.tap(scopeCheckbox('חז"ל'));
      await tester.pumpAndSettle();
      expect(page.selection, {'/'});
      expect(tester.getTopLeft(scopeCheckbox('חז"ל')), before);
    });

    testWidgets('ביטול הספר המוצג היחיד במדף אינו מרחיב לכל הספרייה', (
      tester,
    ) async {
      TextBook book(int id, String title, BookListing listing) => TextBook(
        id: id,
        title: title,
        categoryPath: _torahPath,
        listing: listing,
      );
      final library = scopeLibrary([
        scopeCategory(
          'תנ״ך',
          children: [
            scopeCategory(
              'תורה',
              books: [book(1, 'בראשית', BookListing.listed)],
            ),
          ],
        ),
        scopeCategory('הלכה', books: [_berura]),
      ])..offTreeBooks = [book(2, 'הגהות', BookListing.unlisted)];
      final page = await ScopeMenuHarness.pump(
        tester,
        library: library,
        selected: {_torahPath},
      );
      await filterScope(tester, 'בראשית');
      await tapScope(tester, 'בראשית');
      expect(page.selection, {'$_torahPath/id:2'});
      expect(scopeSummary(tester), 'הגהות');

      await tester.tap(find.byKey(const ValueKey('search-scope-clear')));
      await tester.pumpAndSettle();
      expect(page.selection, {'/'});
    }, skip: !engineReady);

    testWidgets('"ניקוי" מוצג רק כשיש מה לנקות', (tester) async {
      final clear = find.byKey(const ValueKey('search-scope-clear'));
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      expect(clear, findsNothing);
      page.select({_halachaPath, '/era/אחרונים'});
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(page.selection, {'/'});
      expect(clear, findsNothing);
    });

    testWidgets('שורה עם כמה פריטים מסוכמת במספר', (tester) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_bereshitFacet, _shemotFacet},
      );
      expect(scopeSummary(tester), 'בראשית, שמות');
      page.select({_bereshitFacet, _shemotFacet, _beruraFacet, '/base'});
      await tester.pumpAndSettle();
      expect(scopeSummary(tester), '3 פריטים, ספרי יסוד');
    });

    // #8451: "תנ"ך" ברשימת ספרי היסוד בחר את התיקייה כולה, עם המפרשים.
    testWidgets('תיקייה בספרי יסוד בוחרת רק את ספרי היסוד שבה', (tester) async {
      final rashi = TextBook(
        title: 'רש"י על התורה',
        categoryPath: '/תנ״ך/ראשונים',
      );
      final page = await ScopeMenuHarness.pump(
        tester,
        library: scopeLibrary([
          scopeCategory(
            'תנ״ך',
            children: [
              scopeCategory('תורה', books: [_bereshit, _shemot]),
              scopeCategory('ראשונים', books: [rashi]),
            ],
          ),
          scopeCategory('הלכה', books: [_berura]),
        ]),
      );
      await openScope(tester, 'ספרי יסוד');
      await tapScope(tester, 'תנ״ך');

      expect(page.selection, isNotEmpty);
      expect(
        page.selection.every((facet) => facet.startsWith(_torahPath)),
        isTrue,
        reason: '${page.selection}',
      );
      expect(scopeCheck(tester, 'תנ״ך'), isTrue);

      await tapScope(tester, 'תנ״ך');
      expect(
        page.selection.where((facet) => facet.startsWith('/תנ״ך')),
        isEmpty,
      );
    });

    // #8451 QA: מצב חלקי, בחירה ישנה של התיקייה כולה, ו"רק" בשורת תיקייה.
    testWidgets('תיקייה בספרי יסוד: מצב חלקי, בחירה ישנה ו"רק"', (
      tester,
    ) async {
      final rashi = TextBook(
        title: 'רש"י על התורה',
        categoryPath: '/תנ״ך/ראשונים',
      );
      final library = scopeLibrary([
        scopeCategory(
          'תנ״ך',
          children: [
            scopeCategory('תורה', books: [_bereshit, _shemot]),
            scopeCategory('ראשונים', books: [rashi]),
          ],
        ),
        scopeCategory('הלכה', books: [_berura]),
      ]);
      // בחירה שנשמרה לפני התיקון (לשונית או היקף שמור): התיקייה כולה.
      final page = await ScopeMenuHarness.pump(
        tester,
        library: library,
        selected: {'/תנ״ך'},
      );
      await openScope(tester, 'ספרי יסוד');
      expect(scopeCheck(tester, 'תנ״ך'), isTrue);
      // הביטול מסיר את ספרי היסוד, והמפרשים שנבחרו במפורש נשארים.
      await tapScope(tester, 'תנ״ך');
      expect(page.selection, {'/תנ״ך/ראשונים'});
      expect(scopeCheck(tester, 'תנ״ך'), isFalse);

      // ספר יסוד אחד מתוך התיקייה: מצב חלקי.
      page.select({_bereshitFacet, _beruraFacet});
      await tester.pumpAndSettle();
      expect(scopeCheck(tester, 'תנ״ך'), isNull);

      // "רק" בוחר את ספרי היסוד שבתיקייה בלבד.
      await tester.tap(
        find.descendant(of: scopeRow('תנ״ך'), matching: find.text('רק')),
      );
      await tester.pumpAndSettle();
      expect(page.selection, {_bereshitFacet, _shemotFacet});
    });

    testWidgets('כניסה לספרי יסוד מציגה את ספרי היסוד', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'ספרי יסוד');
      await openScope(tester, 'תנ״ך');
      expect(scopeText('בראשית'), findsOneWidget);
      await tapScope(tester, 'בראשית');
      expect(page.selection, {_bereshitFacet});
    });
  });

  group('חזרה', () {
    testWidgets('החץ עולה רמה אחת, ובשורש אינו מוצג', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await openScope(tester, 'תנ״ך');
      expect(scopeText('בראשית'), findsOneWidget);

      await tester.tap(find.byTooltip('חזרה'));
      await tester.pumpAndSettle();
      expect(scopeText('הלכה'), findsOneWidget);
      await tester.tap(find.byTooltip('חזרה'));
      await tester.pumpAndSettle();
      expect(scopeText('ספרי יסוד'), findsOneWidget);
      expect(page.closes, 0);
      expect(find.byTooltip('חזרה'), findsNothing);
    });

    testWidgets('שביל הניווט חוזר ישר לכל הספרים', (tester) async {
      await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await openScope(tester, 'תנ״ך');
      await tester.tap(find.text('כל הספרים').first);
      await tester.pumpAndSettle();
      expect(scopeText('הלכה'), findsOneWidget);
    });

    testWidgets('Escape מנקה סינון, עולה רמה, ורק אז סוגר (#2528)', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await filterScope(tester, 'בראשית');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(scopeText('הלכה'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(scopeText('ספרי יסוד'), findsOneWidget);
      expect(page.closes, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(page.closes, 1);
    }, skip: !engineReady);
  });

  group('תוצאות הסינון (issues #933, #6944)', () {
    testWidgets('הקלדת רבינו בח מציעה את הספר רבנו בחיי (#5502)', (
      tester,
    ) async {
      final cache = AcronymsCache.instance;
      cache.setAcronymsForTesting({
        3560: ['רבינו בחיי'],
      });
      addTearDown(cache.clear);
      await ScopeMenuHarness.pump(
        tester,
        library: _library(
          more: [
            TextBook(
              id: 3560,
              title: 'רבנו בחיי',
              author: 'רבנו בחיי אבן חלאווה',
              categoryPath: _torahPath,
            ),
          ],
        ),
      );
      await filterScope(tester, 'רבינו בח');
      expect(scopeText('רבנו בחיי'), findsOneWidget);
    });

    testWidgets('רשימת הכיסוי של החיפוש החכם מתעדכנת בסינון ובתיקייה', (
      tester,
    ) async {
      final coverage = ValueNotifier<Set<String>?>(null);
      addTearDown(coverage.dispose);
      await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        coverage: coverage,
      );
      await openScope(tester, 'כל הספרים');
      await openScope(tester, 'תנ״ך');
      expect(scopeText('בראשית'), findsOneWidget);
      expect(scopeText('שמות'), findsOneWidget);

      final book = _library().getAllBooks().singleWhere(
        (book) => book.title == 'שמות',
      );
      coverage.value = {BookIdentity.indexedFilePath(book)};
      await tester.pumpAndSettle();
      expect(scopeText('בראשית'), findsNothing);
      expect(scopeText('שמות'), findsOneWidget);

      await filterScope(tester, 'בראשית');
      expect(scopeText('בראשית'), findsNothing);
      await filterScope(tester, 'שמות');
      expect(scopeText('שמות'), findsOneWidget);

      await filterScope(tester, '');
      coverage.value = {};
      await tester.pumpAndSettle();
      expect(scopeText('שמות'), findsNothing);
    });

    testWidgets('שורה אחת מסמנת את כל מה שנמצא ומבטלת אותו', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await filterScope(tester, 'הגר"א');
      expect(scopeText('משנה ברורה'), findsNothing);

      await tapScope(tester, 'בחירת כל מה שנמצא');
      expect(page.selection, _gra);
      expect(scopeText('בחירת כל מה שנמצא'), findsNothing);

      await tapScope(tester, 'ביטול הסימון של מה שנמצא');
      expect(page.selection, {'/'});
      expect(scopeText('בחירת כל מה שנמצא'), findsOneWidget);
    });

    testWidgets('ביטול מה שנמצא משאיר את מה שסומן מחוץ לתוצאות', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_gra.first, _beruraFacet, '/era/אחרונים'},
      );
      await filterScope(tester, 'הגר"א');
      await tapScope(tester, 'ביטול הסימון של מה שנמצא');
      expect(page.selection, {_beruraFacet, '/era/אחרונים'});
    });

    testWidgets('אחרי "בחירת הכול", ביטול מה שנמצא מוציא רק אותו', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await openScope(tester, 'כל הספרים');
      await tapScope(tester, 'בחירת הכול');
      await filterScope(tester, 'הגר"א');
      await tapScope(tester, 'ביטול הסימון של מה שנמצא');
      expect(page.selection, {_bereshitFacet, _shemotFacet, _beruraFacet});
    });

    testWidgets('"רק" בוחר את השורה בלבד: תמיד במגע, ובעכבר בריחוף', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_halachaPath, '/era/אחרונים'},
      );
      await openScope(tester, 'כל הספרים');
      // בלי עכבר מחובר "רק" מוצג בכל השורות (DD-31).
      expect(find.text('רק'), findsNWidgets(2));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(scopeText('הלכה')));
      addTearDown(mouse.removePointer);
      await mouse.moveBy(const Offset(1, 0));
      await tester.pump();
      expect(find.text('רק'), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(find.text('רק'), findsNothing);

      // ריחוף אינו בונה מחדש את הרשימה.
      final label = tester.widget<Text>(scopeText('תנ״ך'));
      await mouse.moveTo(tester.getCenter(scopeText('תנ״ך')));
      await tester.pump();
      expect(tester.widget<Text>(scopeText('תנ״ך')), same(label));

      await tester.tap(find.text('רק'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(page.selection, {'/תנ״ך'});
    });

    testWidgets('חיצים, רווח ו-Enter אינם סורקים שוב את העץ', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await filterScope(tester, 'תורה');
      final scans = ScopeTree.debugSearchScans;

      // הראשונה מסומנת מיד: "בחירת כל מה שנמצא".
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(page.selection, isNot({'/'}));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(page.selection, {'/'});
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(ScopeTree.debugSearchScans, scans);

      await filterScope(tester, 'בראשית');
      expect(ScopeTree.debugSearchScans, greaterThan(scans));
    });

    testWidgets('כשאין התאמות מוצג מצב ריק', (tester) async {
      await ScopeMenuHarness.pump(tester, library: _library());
      await filterScope(tester, 'אין ספר כזה');
      expect(find.text('לא נמצאו ספרים'), findsOneWidget);
    });

    testWidgets('קפיצה לסוף אלפי תוצאות בונה רק את שורות היעד (#4766)', (
      tester,
    ) async {
      await ScopeMenuHarness.pump(
        tester,
        library: scopeLibrary([
          scopeCategory(
            'תיקייה',
            books: [
              for (var i = 0; i < 3000; i++)
                TextBook(
                  id: i + 1,
                  title: 'ספר $i',
                  categoryPath: '/תיקייה',
                  order: i,
                ),
            ],
          ),
        ]),
      );
      await filterScope(tester, 'ספר');

      var rowBuilds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is Checkbox) rowBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(SuperListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      expect(position.maxScrollExtent, greaterThan(50000));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(rowBuilds, lessThan(200));
    });
  }, skip: skip);

  group('מקלדת ברשימה', () {
    testWidgets('רווח מסמן, Enter נכנס, ו-Backspace עולה', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(scopeText('הלכה'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(page.selection, {'/תנ״ך'});

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(scopeText('ספרי יסוד'), findsOneWidget);
    });

    testWidgets('צירופי מקשים אינם מזיזים את הסימון ואינם מפעילים שורה', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      final navigation = [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
        LogicalKeyboardKey.space,
      ];
      // אחרי חץ אחד מסומנת שורת התיקייה, ש-Enter או רווח היו מפעילים.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      for (final modifier in const [
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        for (final key in navigation) {
          final sent = '${modifier.debugName}+${key.debugName}';
          await tester.sendKeyChord(key, [modifier]);
          await tester.pumpAndSettle();
          expect(page.selection, {'/'}, reason: sent);
          expect(page.closes, 0, reason: sent);
          expect(scopeText('הלכה'), findsNothing, reason: sent);
        }
      }

      // הסימון נשאר על התיקייה: Enter חשוף נכנס אליה.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(scopeText('הלכה'), findsOneWidget);
    });

    testWidgets('Shift+חץ למעלה בוחר טקסט בשדה הסינון', (tester) async {
      await ScopeMenuHarness.pump(tester, library: _library());
      await filterScope(tester, 'תורה');
      final controller = tester
          .widget<EditableText>(find.byType(EditableText))
          .controller;

      await tester.sendKeyChord(LogicalKeyboardKey.arrowUp, const [
        LogicalKeyboardKey.shiftLeft,
      ]);
      await tester.pumpAndSettle();

      expect(
        controller.selection,
        const TextSelection(baseOffset: 4, extentOffset: 0),
      );
    });

    testWidgets('Enter בלי שורה מסומנת מאשר', (tester) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(page.closes, 1);
      expect(page.selection, {'/'});
    });

    testWidgets('שורת שמירה מושבתת נדלגת, והקפיצה לסוף נשארת בתחום', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(InputDialog), findsNothing);
      expect(page.selection.length, 2, reason: 'התקופה האחרונה סומנה');
    });
  }, skip: skip);

  group('היקפים שמורים (issues #1083, #2830, #3852)', () {
    const saveLabel = 'שמור את הבחירה הנוכחית…';
    final saveButton = find.byKey(const ValueKey('search-scope-save'));

    Future<void> nameScope(WidgetTester tester, String name) async {
      await tester.pumpAndSettle();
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

    Future<void> reveal(WidgetTester tester, String label) async {
      await tester.scrollUntilVisible(
        scopeText(label),
        100,
        scrollable: find
            .descendant(
              of: find.byType(SuperListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('בלי צמצום השמירה מושבתת ומוסברת', (tester) async {
      await ScopeMenuHarness.pump(tester, library: _library());
      await reveal(tester, saveLabel);
      expect(
        scopeText('בחרו ספרים או מסנן כדי לשמור קבוצה בשם'),
        findsOneWidget,
      );
      await tapScope(tester, saveLabel);
      expect(find.byType(InputDialog), findsNothing);
      expect(saveButton, findsNothing);
    });

    testWidgets('שמירה בשם, והיקף שנשמר מוצג כמסומן', (tester) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_torahPath, '/era/ראשונים'},
      );
      await reveal(tester, saveLabel);
      await tester.tap(scopeText(saveLabel));
      await nameScope(tester, 'המאגר שלי');

      final saved = SearchScopePreferences.loadSavedScopes().single;
      expect(saved.name, 'המאגר שלי');
      expect(saved.facets, {_torahPath, '/era/ראשונים'});
      await reveal(tester, 'המאגר שלי');
      expect(scopeCheck(tester, 'המאגר שלי'), isTrue);
      expect(page.selection, {_torahPath, '/era/ראשונים'});
    });

    testWidgets('השמירה זמינה בתוך תיקייה ובזמן סינון, גם בלי תוצאות', (
      tester,
    ) async {
      final page = await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {_torahPath},
      );
      await openScope(tester, 'כל הספרים');
      expect(saveButton.hitTestable(), findsOneWidget);
      await filterScope(tester, 'אין ספר כזה');
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      // הנשמר הוא הבחירה מרגע הפתיחה של דיאלוג השם.
      page.select({_halachaPath});
      await nameScope(tester, 'תורה');
      expect(
        SearchScopePreferences.loadSavedScopes().single.facets,
        {_torahPath},
      );
      expect(page.selection, {_halachaPath});
    }, skip: !engineReady);

    testWidgets('לחיצה מחילה, ומחיקה אינה משנה את הבחירה', (tester) async {
      await SearchScopePreferences.addSavedScope('מאגר', {
        '/ראשונים',
        '/קבלה',
      });
      final page = await ScopeMenuHarness.pump(tester, library: _library());
      addTearDown(UiSnack.hide);
      await reveal(tester, 'מאגר');
      await tapScope(tester, 'מאגר');
      expect(page.selection, {'/ראשונים', '/קבלה'});

      await tester.tap(find.byTooltip('מחק היקף שמור'));
      await tester.pumpAndSettle();
      expect(SearchScopePreferences.loadSavedScopes(), isEmpty);
      expect(scopeText('מאגר'), findsNothing);
      expect(page.selection, {'/ראשונים', '/קבלה'});
    });

    testWidgets('עדכון לפי הבחירה הנוכחית שומר שם ומיקום', (tester) async {
      await SearchScopePreferences.addSavedScope('מאגר', {'/ראשונים'});
      await SearchScopePreferences.addSavedScope('אחר', {'/קבלה'});
      await ScopeMenuHarness.pump(
        tester,
        library: _library(),
        selected: {'/ראשונים', '/אחרונים'},
      );
      final update = find.byTooltip('עדכן לפי הבחירה הנוכחית');
      await reveal(tester, 'אחר');
      expect(update, findsNWidgets(2));
      await tester.tap(
        find.descendant(of: scopeRow('מאגר'), matching: update),
      );
      await tester.pumpAndSettle();

      final saved = SearchScopePreferences.loadSavedScopes();
      expect([for (final s in saved) s.name], ['מאגר', 'אחר']);
      expect(saved.first.facets, {'/ראשונים', '/אחרונים'});
      expect(saved.last.facets, {'/קבלה'});
      expect(scopeCheck(tester, 'מאגר'), isTrue);
      expect(update, findsOneWidget);
    });

    for (final change in [
      'none',
      'update',
      'add',
      'remove',
      'same name',
      'unmount',
      'remove preceding',
    ]) {
      testWidgets('מחיקת היקף שמור ניתנת לביטול: $change', (tester) async {
        await SearchScopePreferences.addSavedScope('ראשון', {'/א'});
        await SearchScopePreferences.addSavedScope('שני', {'/ב'});
        final deletedName = change == 'remove preceding' ? 'שני' : 'ראשון';
        await ScopeMenuHarness.pump(tester, library: _library());
        addTearDown(UiSnack.hide);
        await reveal(tester, deletedName);
        await tester.tap(
          find
              .descendant(
                of: scopeRow(deletedName),
                matching: find.byType(AppIconButton),
              )
              .hitTestable(),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          SearchScopePreferences.loadSavedScopes().map((s) => s.name),
          change == 'remove preceding' ? ['ראשון'] : ['שני'],
        );

        switch (change) {
          case 'update':
            await SearchScopePreferences.addSavedScope('שני', {'/חדש'});
          case 'add':
            await SearchScopePreferences.addSavedScope('שלישי', {'/ג'});
          case 'remove':
            await SearchScopePreferences.removeSavedScope('שני');
          case 'same name':
            await SearchScopePreferences.addSavedScope('ראשון', {'/חדש'});
          case 'remove preceding':
            await SearchScopePreferences.removeSavedScope('ראשון');
          case 'unmount':
            await tester.pumpWidget(
              MaterialApp(
                navigatorKey: navigatorKey,
                home: const Scaffold(),
              ),
            );
            await tester.pump();
          default:
            break;
        }
        await tester.tap(find.text('בטל'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final scopes = SearchScopePreferences.loadSavedScopes();
        expect(
          scopes.map((s) => s.name),
          switch (change) {
            'add' => ['ראשון', 'שני', 'שלישי'],
            'remove' => ['ראשון'],
            'remove preceding' => ['שני'],
            'same name' => ['שני', 'ראשון'],
            _ => ['ראשון', 'שני'],
          },
        );
        expect(
          scopes.singleWhere((s) => s.name == deletedName).facets,
          switch (change) {
            'same name' => {'/חדש'},
            'remove preceding' => {'/ב'},
            _ => {'/א'},
          },
        );
        if (change == 'update') {
          expect(scopes.singleWhere((s) => s.name == 'שני').facets, {'/חדש'});
        }
        if (change == 'add') expect(scopes.last.facets, {'/ג'});
      });
    }
  });

  group('מיקום הרשימה בחלונית', () {
    Rect place(Rect row, Size panel, {TextDirection? direction}) {
      final layout = SearchScopeMenuLayout(
        row: row,
        textDirection: direction ?? TextDirection.rtl,
      );
      final size = layout
          .getConstraintsForChild(BoxConstraints.tight(panel))
          .biggest;
      return layout.getPositionForChild(panel, size) & size;
    }

    const panel = Size(440, 900);
    const row = Rect.fromLTWH(16, 200, 408, 44);

    test('מתחת לשורה ומיושרת לסופה, צרה מהחלונית', () {
      expect(place(row, panel), const Rect.fromLTWH(16, 248, 360, 440));
      expect(place(row, panel, direction: TextDirection.ltr).right, row.right);
    });

    test('בלי מקום מתחת היא נפתחת מעל, ובחלונית נמוכה נשארת בתוכה', () {
      final low = row.shift(const Offset(0, 550));
      expect(place(low, panel).bottom, low.top - 4);

      const short = Size(300, 330);
      final squeezed = place(row, short);
      expect(squeezed.width, 268);
      expect(squeezed.top, greaterThanOrEqualTo(16));
      expect(squeezed.bottom, lessThanOrEqualTo(short.height - 16));
    });
  });
}
