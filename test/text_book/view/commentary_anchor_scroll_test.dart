// ניווט לקטע מפרש מדויק נשמר גם בטעינה מאוחרת ובהחלפת סדר הקבוצות.
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/commentary_scroll_request.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// די מפרשים כדי שהיעד יהיה מחוץ למסך — זה התנאי של הבאג.
const int _commentatorCount = 6;

/// כמה קטעים לכל מפרש על אותה שורת מקור. שניים ומעלה הם התנאי לבאג הראשון.
const int _segmentsPerCommentator = 3;

final List<String> _commentators = [
  for (var i = 0; i < _commentatorCount; i++) 'מפרש $i',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (final title in _commentators)
          BookCompositeKey.create(
            title: title,
            categoryId: 1,
            fileType: 'txt',
          ): _FakeLibraryProvider(),
      },
      providers: [_FakeLibraryProvider()],
    );
  });

  tearDown(() => LibraryProviderManager.instance.resetForTesting());

  group('המפרש הבא (#6183)', () {
    testWidgets('עובר בסדר המוצג וחוזר מהאחרון לראשון (#7157)', (tester) async {
      await _pump(tester, surfaceSize: const Size(360, 600));
      await _settleAnchorScroll(tester);
      final next = find.byTooltip('המפרש הבא');
      expect(next, findsOneWidget);
      for (var i = 1; i < _commentatorCount; i++) {
        await tester.tap(next);
        await _settleAnchorScroll(tester);
        expect(_isNearTop(tester, find.text('מפרש $i')), isTrue);
      }
      await tester.tap(next);
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, find.text('מפרש 0')), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('המפרש הקודם עובר מהראשון לאחרון ואחורה בסדר המוצג', (
      tester,
    ) async {
      await _pump(tester, surfaceSize: const Size(360, 600));
      await _settleAnchorScroll(tester);
      final previous = find.byTooltip('המפרש הקודם');
      expect(previous, findsOneWidget);
      for (var i = _commentatorCount - 1; i >= 0; i--) {
        await tester.tap(previous);
        await _settleAnchorScroll(tester);
        expect(_isNearTop(tester, find.text('מפרש $i')), isTrue);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('פותח את הקבוצה הבאה אחרי כיווץ של כולן', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);
      key.currentState!.toggleAllExpanded();
      await _settleAnchorScroll(tester);
      await tester.tap(find.byTooltip('המפרש הבא'));
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, find.text('מפרש 1')), isTrue);
      expect(
        find.byKey(
          ValueKey(commentaryLinkKey(_link(title: 'מפרש 1', segment: 0))),
        ),
        findsWidgets,
      );
    });

    testWidgets('סינון וסדר אישי קובעים את הקבוצה הבאה', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);
      _lastBloc!.emitState(
        _loadedState(commentatorsOrder: ['מפרש 4', 'מפרש 1']),
      );
      await _settleAnchorScroll(tester);
      // שינוי הסינון שומר את עוגן הגלילה; מתחילים במפרש הראשון בסדר החדש.
      key.currentState!.scrollToCommentator('מפרש 4');
      await _settleAnchorScroll(tester);
      final before = _offsetOf(tester, find.text('מפרש 1'))!;
      await tester.tap(find.byTooltip('המפרש הבא'));
      await _settleAnchorScroll(tester);
      final after = _offsetOf(tester, find.text('מפרש 1'))!;
      expect(after, allOf(greaterThanOrEqualTo(0), lessThan(before)));
      // הקבוצה האחרונה קצרה מגובה החלונית: הניווט מגיע לסוף הרשימה,
      // והכותרת נשארת גלויה גם כשאין די תוכן להצמיד אותה לראש.
      final list = tester.widget<ScrollablePositionedList>(_listFinder);
      final positions = list.itemPositionsListener!.itemPositions.value;
      final targetHeader = positions.singleWhere(
        (position) => position.index == _segmentsPerCommentator + 1,
      );
      expect(targetHeader.itemLeadingEdge, greaterThanOrEqualTo(0));
      expect(targetHeader.itemTrailingEdge, lessThanOrEqualTo(1));
      final last = positions.singleWhere(
        (position) => position.index == list.itemCount - 1,
      );
      expect(last.itemTrailingEdge, closeTo(1, 0.01));
      final next = find.ancestor(
        of: find.byTooltip('המפרש הבא'),
        matching: find.byType(IconButton),
      );
      // מהמפרש האחרון הכפתור חוזר לראשון בסדר המוצג (#7157).
      expect(tester.widget<IconButton>(next).onPressed, isNotNull);
      expect(find.text('מפרש 2'), findsNothing);
      _lastBloc!.emitState(_loadedState(commentatorsOrder: ['מפרש 4']));
      await _settleAnchorScroll(tester);
      expect(tester.widget<IconButton>(next).onPressed, isNull);
    });

    testWidgets('גלילה ידנית משחררת את יעד הניווט הקודם', (tester) async {
      final key = await _pump(tester, surfaceSize: const Size(360, 600));
      await _settleAnchorScroll(tester);
      key.currentState!.scrollToCommentator('מפרש 4');
      await _settleAnchorScroll(tester);
      final list = tester.widget<ScrollablePositionedList>(_listFinder);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: tester.getCenter(_listFinder));
      await gesture.down(tester.getCenter(_listFinder));
      await gesture.up();
      await gesture.removePointer();
      list.itemScrollController!.jumpTo(index: 0);
      await _settleAnchorScroll(tester);
      await tester.tap(find.byTooltip('המפרש הבא'));
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, find.text('מפרש 1')), isTrue);
    });

    testWidgets('גלילת משטח מגע מחזירה את המפרש הבא לפעולה', (
      tester,
    ) async {
      final key = await _pump(tester, surfaceSize: const Size(360, 600));
      await _settleAnchorScroll(tester);
      key.currentState!.scrollToCommentator(_commentators.last);
      await _settleAnchorScroll(tester);
      final next = find.ancestor(
        of: find.byTooltip('המפרש הבא'),
        matching: find.byType(IconButton),
      );
      expect(_isNearTop(tester, find.text(_commentators.first)), isFalse);

      final at = tester.getCenter(_listFinder);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(at);
      for (var step = 1; step <= 20; step++) {
        await pad.panZoomUpdate(
          at,
          pan: Offset(0, 80.0 * step),
          timeStamp: Duration(milliseconds: 16 * step),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await pad.panZoomEnd(timeStamp: const Duration(milliseconds: 336));
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, find.text(_commentators.first)), isTrue);
      // היעד הקודם (האחרון) שוחרר: הבא הוא השני, לא חזרה לראשון (#7157).
      await tester.tap(next);
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, find.text(_commentators[1])), isTrue);
    });
  });

  group('commentaryLinkKey', () {
    test('index2 מבדיל בין שני קטעים של אותו מפרש על אותה שורה', () {
      expect(
        commentaryLinkKey(_link(title: 'רש"י', segment: 0)),
        isNot(commentaryLinkKey(_link(title: 'רש"י', segment: 1))),
      );
      expect(
        commentaryLinkKey(_link(title: 'רש"י', segment: 0)),
        commentaryLinkKey(_link(title: 'רש"י', segment: 0)),
      );
    });

    test('מפרשים שונים על אותה שורה אינם חולקים מפתח', () {
      expect(
        commentaryLinkKey(_link(title: 'רש"י', segment: 0)),
        isNot(commentaryLinkKey(_link(title: 'תוספות', segment: 0))),
      );
    });
  });

  group('CommentaryScrollRequest', () {
    test('מזהה בקשה שונה = בקשה שונה, גם עם אותו יעד', () {
      const first = CommentaryScrollRequest(
        title: 'רש"י',
        linkKey: 'k',
        requestId: 1,
      );

      expect(
        first,
        isNot(
          const CommentaryScrollRequest(
            title: 'רש"י',
            linkKey: 'k',
            requestId: 2,
          ),
        ),
      );
      expect(
        first,
        const CommentaryScrollRequest(
          title: 'רש"י',
          linkKey: 'k',
          requestId: 1,
        ),
      );
    });
  });

  group('scrollToCommentator — הקטע המדויק', () {
    testWidgets('קטע שני של אותו מפרש מוצג, ולא הראשון', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      const title = 'מפרש 2';
      final target = _link(title: title, segment: 1);
      key.currentState!.scrollToCommentator(
        title,
        linkKey: commentaryLinkKey(target),
      );
      await _settleAnchorScroll(tester);

      expect(
        _isNearTop(tester, ValueKey(commentaryLinkKey(target))),
        isTrue,
        reason: 'הקטע השני של $title אמור להיות בראש הרשימה',
      );
      // הקטע הראשון נשאר מעל אזור הגלילה — לא הוא היעד.
      final firstSegment = _offsetOf(
        tester,
        ValueKey(commentaryLinkKey(_link(title: title, segment: 0))),
      );
      expect(firstSegment, anyOf(isNull, lessThan(0.0)));
    });

    testWidgets('קטע שלישי מוצג — לא רק "אחד אחרי הראשון"', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      const title = 'מפרש 1';
      final target = _link(title: title, segment: 2);
      key.currentState!.scrollToCommentator(
        title,
        linkKey: commentaryLinkKey(target),
      );
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, ValueKey(commentaryLinkKey(target))), isTrue);
    });

    testWidgets('הקטע הראשון גולל לכותרת, כדי ששם המפרש יישאר גלוי', (
      tester,
    ) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      const title = 'מפרש 3';
      key.currentState!.scrollToCommentator(
        title,
        linkKey: commentaryLinkKey(_link(title: title, segment: 0)),
      );
      await _settleAnchorScroll(tester);

      expect(
        _isNearTop(tester, find.text(title)),
        isTrue,
        reason: 'כותרת הקבוצה אמורה להיות בראש, לא הקטע שמתחתיה',
      );
    });

    testWidgets('בלי linkKey — התנהגות הכותרת נשמרת', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      const title = 'מפרש 3';
      key.currentState!.scrollToCommentator(title);
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, find.text(title)), isTrue);
    });

    testWidgets('linkKey שאינו ברשימה נופל לכותרת המפרש', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      const title = 'מפרש 2';
      key.currentState!.scrollToCommentator(title, linkKey: 'לא_קיים');
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, find.text(title)), isTrue);
    });

    testWidgets('מפרש שאינו קיים כלל אינו מזיז את הרשימה', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);
      final before = _offsetOf(tester, find.text(_commentators.first));

      key.currentState!.scrollToCommentator('מפרש שלא נבחר');
      await _settleAnchorScroll(tester);

      expect(_offsetOf(tester, find.text(_commentators.first)), before);
    });
  });

  group('scrollToCommentator — התייצבות', () {
    testWidgets('בקשה בזמן שתוכן המפרשים עדיין נטען מגיעה ליעד', (
      tester,
    ) async {
      // בלי המתנה מראש: `link.content` של הקטעים עדיין לא נפתר, וגובהם
      // ישתנה תוך כדי — בדיוק המצב שבו ניסיון גלילה יחיד נעצר לפני היעד.
      final key = await _pump(tester);

      const title = 'מפרש 2';
      final target = _link(title: title, segment: 1);
      key.currentState!.scrollToCommentator(
        title,
        linkKey: commentaryLinkKey(target),
      );
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, ValueKey(commentaryLinkKey(target))), isTrue);
    });

    testWidgets('יעד בסוף הרשימה מגיע לתצוגה, לא נעצר לפניו', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      final title = _commentators[_commentatorCount - 3];
      final target = _link(title: title, segment: 2);
      key.currentState!.scrollToCommentator(
        title,
        linkKey: commentaryLinkKey(target),
      );
      await _settleAnchorScroll(tester);

      final offset = _offsetOf(tester, ValueKey(commentaryLinkKey(target)));
      expect(offset, isNotNull, reason: 'היעד לא נבנה כלל — לא הייתה גלילה');
      expect(
        offset!,
        lessThan(tester.getRect(_listFinder).height),
        reason: 'היעד נשאר מתחת לתחתית אזור הגלילה',
      );
    });

    testWidgets('גלילת משתמש מבטלת יעד שממתין לפריים', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);
      key.currentState!.scrollToCommentator('מפרש 4');
      final rect = tester.getRect(_listFinder);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: rect.center,
          scrollDelta: const Offset(0, 120),
        ),
      );
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, find.text('מפרש 4')), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('בקשת איפוס ישנה אינה דורסת ניווט משתמש לפני הפריים', (
      tester,
    ) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);
      key.currentState!.scrollToCommentator('מפרש 2');
      await _settleAnchorScroll(tester);
      key.currentState!.scrollToTop();
      final rect = tester.getRect(_listFinder);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: rect.center,
          scrollDelta: const Offset(0, 80),
        ),
      );
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, find.text(_commentators.first)), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('בקשה שנייה גוברת על הראשונה', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      final first = _link(title: 'מפרש 1', segment: 2);
      final second = _link(title: 'מפרש 3', segment: 1);
      key.currentState!
        ..scrollToCommentator('מפרש 1', linkKey: commentaryLinkKey(first))
        ..scrollToCommentator('מפרש 3', linkKey: commentaryLinkKey(second));
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, ValueKey(commentaryLinkKey(second))), isTrue);
    });
  });

  testWidgets('בנייה על אותם קישורים אינה גוזרת את מפתחות כל המפרשים (perf)', (
    tester,
  ) async {
    await _pump(tester, surfaceSize: const Size(800, 300));
    await _settleAnchorScroll(tester);
    final state = _lastBloc!.state as TextBookLoaded;
    final offscreen = [
      for (final link in state.links.cast<_CountingLink>())
        if (link.path2 == '${_commentators.last}.txt' &&
            link.index2 <= _segmentsPerCommentator)
          link,
    ];
    expect(offscreen, hasLength(_segmentsPerCommentator));
    expect(find.text(_commentators.last, skipOffstage: false), findsNothing);

    for (final link in offscreen) {
      link.index1Reads = 0;
    }
    _lastBloc!.emitState(state.copyWith(fontSize: state.fontSize + 1));
    await tester.pump();
    await tester.pump();

    expect(find.text(_commentators.first), findsOneWidget);
    expect([for (final link in offscreen) link.index1Reads], everyElement(0));
  });

  testWidgets('בניית UI שומרת מיפוי ומיקום; שינוי הרחבה מעדכן אותם', (
    tester,
  ) async {
    final key = await _pump(tester, surfaceSize: const Size(800, 300));
    await _settleAnchorScroll(tester);
    final target = _link(title: 'מפרש 3', segment: 1);
    final targetKey = ValueKey(commentaryLinkKey(target));
    key.currentState!.scrollToCommentator(
      'מפרש 3',
      linkKey: commentaryLinkKey(target),
    );
    await _settleAnchorScroll(tester);
    final revision = key.currentState!.debugFlatItemsRevision;
    final offset = _offsetOf(tester, targetKey);
    final state = _lastBloc!.state as TextBookLoaded;
    _lastBloc!.emitState(state.copyWith(fontSize: state.fontSize + 1));
    await _settleAnchorScroll(tester);
    expect(key.currentState!.debugFlatItemsRevision, revision);
    expect(_offsetOf(tester, targetKey), closeTo(offset!, .1));
    key.currentState!.toggleAllExpanded();
    await _settleAnchorScroll(tester);
    expect(key.currentState!.debugFlatItemsRevision, greaterThan(revision));
    expect(
      tester.widget<ScrollablePositionedList>(_listFinder).itemCount,
      _commentatorCount,
    );
    final next = _link(title: 'מפרש 2', segment: 1);
    key.currentState!.scrollToCommentator(
      'מפרש 2',
      linkKey: commentaryLinkKey(next),
    );
    await _settleAnchorScroll(tester);
    expect(_isNearTop(tester, ValueKey(commentaryLinkKey(next))), isTrue);
    expect(
      tester.widget<ScrollablePositionedList>(_listFinder).itemCount,
      _commentatorCount + _segmentsPerCommentator,
    );
  });

  testWidgets('שינוי סדר מפרשים שומר את הרשימה ואת מצב הקטעים', (tester) async {
    await _pump(tester);
    await _settleAnchorScroll(tester);
    final listState = tester.state(_listFinder);
    final item = find.byKey(
      ValueKey(
        commentaryLinkKey(
          _link(title: _commentators.first, segment: 0),
        ),
      ),
    );
    final itemState = tester.state(item.first);
    _lastBloc!.emitState(
      _loadedState(
        commentatorsOrder: [
          _commentators[1],
          _commentators[0],
          ..._commentators.skip(2),
        ],
      ),
    );
    await tester.pump();
    expect(tester.state(_listFinder), same(listState));
    await _settleAnchorScroll(tester);
    expect(tester.state(_listFinder), same(listState));
    expect(tester.state(item.first), same(itemState));
    expect(tester.takeException(), isNull);
  });

  group('מרוץ מול איפוס הקטע', () {
    // לחיצה על עוגן-אות שולחת קודם `UpdateSelectedIndex(sourceLine)`. שינוי
    // הקטע גורם ל-`_syncSectionScroll` (שרץ בתוך ה-build) לתזמן `scrollToTop`,
    // וזה קופץ ל-index 0 *אחרי* הגלילה לעוגן ומוחק אותה. בממשק זה נראה
    // כאילו נפתח הקטע הראשון של המפרש — שהוא גם הקטע שהעוגן הראשון (א)
    // מצביע אליו, ומכאן הרושם ש"רק א עובד".
    //
    // הכלל נבדק כפונקציה טהורה, בלי תלות בתזמון הגלילה בזמן החלפת הקטע.
    test('בקשת עוגן ממתינה מבטלת את איפוס הקטע', () {
      expect(
        shouldResetScrollForSectionChange(hasPendingAnchorScroll: true),
        isFalse,
      );
    });

    test('בלי בקשת עוגן — האיפוס נשאר (issue #846)', () {
      expect(
        shouldResetScrollForSectionChange(hasPendingAnchorScroll: false),
        isTrue,
      );
    });

    testWidgets('מעבר קטע בלי בקשת עוגן עדיין מציג מתחילת הרשימה', (
      tester,
    ) async {
      // בקרה חיובית: ההתנהגות של issue #846 לא נשברה.
      await _pump(tester);
      await _settleAnchorScroll(tester);
      await tester.drag(_listFinder, const Offset(0, -300));
      await _settleAnchorScroll(tester);

      _lastBloc!.emitState(_loadedState(selectedLine: 1));
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, find.text(_commentators.first)), isTrue);
    });
  });

  group('רצף לחיצות', () {
    testWidgets('לחיצות רצופות ממשיכות להיענות', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      // סדרת יעדים, כמו משתמש שמדלג בין אותיות. אחרי הראשונה כל אחת מהן
      // חייבת עדיין להגיע ליעדה — זו בדיוק הנקודה שבה הרץ נתקע בשדה.
      for (final spec in const [
        ('מפרש 1', 1),
        ('מפרש 2', 2),
        ('מפרש 1', 2),
        ('מפרש 3', 1),
      ]) {
        final target = _link(title: spec.$1, segment: spec.$2);
        key.currentState!.scrollToCommentator(
          spec.$1,
          linkKey: commentaryLinkKey(target),
        );
        await _settleAnchorScroll(tester);

        expect(
          _isNearTop(tester, ValueKey(commentaryLinkKey(target))),
          isTrue,
          reason: 'הבקשה ל-${spec.$1} קטע ${spec.$2} לא נענתה',
        );
      }
    });

    testWidgets('החלפת סדר המפרשים באמצע הגלילה אינה תוקעת את הרץ', (
      tester,
    ) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      const promoted = 'מפרש 3';
      final target = _link(title: promoted, segment: 1);
      key.currentState!.scrollToCommentator(
        promoted,
        linkKey: commentaryLinkKey(target),
      );
      // הסדר משתנה בזמן שהניווט לקטע עדיין מתבצע.
      await tester.pump(const Duration(milliseconds: 60));
      _lastBloc!.emitState(
        _loadedState(
          commentatorsOrder: [
            promoted,
            ..._commentators.where((c) => c != promoted),
          ],
        ),
      );
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, ValueKey(commentaryLinkKey(target))), isTrue);

      // הדרישה: בקשה *נוספת* אחרי ההחלפה עדיין נענית. אם הרץ נתקע, שום
      // לחיצה לא תעבוד יותר — וזה מה שנצפה בשדה.
      final next = _link(title: 'מפרש 1', segment: 2);
      key.currentState!.scrollToCommentator(
        'מפרש 1',
        linkKey: commentaryLinkKey(next),
      );
      await _settleAnchorScroll(tester);

      expect(
        _isNearTop(tester, ValueKey(commentaryLinkKey(next))),
        isTrue,
        reason: 'הרץ נתקע — בקשה שאחרי החלפת הרשימה אינה נענית',
      );
    });

    testWidgets('בקשה שנרשמת תוך כדי ריצה נאספת ולא נבלעת', (tester) async {
      final key = await _pump(tester);
      await _settleAnchorScroll(tester);

      final first = _link(title: 'מפרש 1', segment: 1);
      final second = _link(title: 'מפרש 3', segment: 2);

      key.currentState!.scrollToCommentator(
        'מפרש 1',
        linkKey: commentaryLinkKey(first),
      );
      // באמצע הסבב הראשון, לפני שהספיק להסתיים.
      await tester.pump(const Duration(milliseconds: 120));
      key.currentState!.scrollToCommentator(
        'מפרש 3',
        linkKey: commentaryLinkKey(second),
      );
      await _settleAnchorScroll(tester);

      expect(
        _isNearTop(tester, ValueKey(commentaryLinkKey(second))),
        isTrue,
        reason: 'הבקשה השנייה נבלעה בסבב שכבר רץ',
      );
    });
  });

  group('scrollTargetListenable — מסלול "מפרשים בצד"', () {
    testWidgets('בקשה דרך הנוטיפייר גוללת לקטע המדויק', (tester) async {
      final notifier = ValueNotifier<CommentaryScrollRequest?>(null);
      addTearDown(notifier.dispose);
      await _pump(tester, scrollTarget: notifier);
      await _settleAnchorScroll(tester);

      final target = _link(title: 'מפרש 2', segment: 1);
      notifier.value = CommentaryScrollRequest(
        title: 'מפרש 2',
        linkKey: commentaryLinkKey(target),
        requestId: 1,
      );
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, ValueKey(commentaryLinkKey(target))), isTrue);
    });

    testWidgets('בקשה שנקבעה לפני בניית הרשימה אינה אובדת', (tester) async {
      // הפאנל נפתח בעקבות אותה לחיצה, ולכן הרשימה עשויה להיבנות רק אחרי
      // שהבקשה כבר נרשמה — ואז אין שינוי ערך ש-listener יתפוס.
      final target = _link(title: 'מפרש 2', segment: 2);
      final notifier = ValueNotifier<CommentaryScrollRequest?>(
        CommentaryScrollRequest(
          title: 'מפרש 2',
          linkKey: commentaryLinkKey(target),
          requestId: 1,
        ),
      );
      addTearDown(notifier.dispose);

      await _pump(tester, scrollTarget: notifier);
      await _settleAnchorScroll(tester);

      expect(_isNearTop(tester, ValueKey(commentaryLinkKey(target))), isTrue);
    });

    testWidgets(
      'מפרש מתפריט של פסקה אחרת: נפתח גלול אליו גם אחרי מעבר הקטע (#4798)',
      (tester) async {
        final notifier = ValueNotifier<CommentaryScrollRequest?>(null);
        addTearDown(notifier.dispose);
        await _pump(tester, scrollTarget: notifier);
        await _settleAnchorScroll(tester);

        // הבחירה בתפריט נרשמת לפני שה-bloc מעביר את הבחירה לפסקה שנלחצה.
        notifier.value = const CommentaryScrollRequest(
          title: 'מפרש 4',
          sourceLine: 1,
          requestId: 1,
        );
        await tester.pump();
        _lastBloc!.emitState(_loadedState(selectedLine: 1));
        await _settleAnchorScroll(tester);

        expect(_isNearTop(tester, find.text('מפרש 4')), isTrue);
        expect(
          _offsetOf(
            tester,
            ValueKey(
              commentaryLinkKey(
                _link(
                  title: 'מפרש 4',
                  segment: 0,
                  line: 1,
                ),
              ),
            ),
          ),
          isNotNull,
          reason: 'מוצגים קטעי המפרש של הפסקה שנבחרה',
        );
      },
    );

    testWidgets('לחיצה חוזרת על אותו עוגן גוללת שוב', (tester) async {
      final notifier = ValueNotifier<CommentaryScrollRequest?>(null);
      addTearDown(notifier.dispose);
      await _pump(tester, scrollTarget: notifier);
      await _settleAnchorScroll(tester);

      final target = _link(title: 'מפרש 2', segment: 1);
      final linkKey = commentaryLinkKey(target);
      notifier.value = CommentaryScrollRequest(
        title: 'מפרש 2',
        linkKey: linkKey,
        requestId: 1,
      );
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, ValueKey(linkKey)), isTrue);

      // המשתמש גולל הלאה, ואז לוחץ שוב על אותו עוגן.
      await tester.drag(_listFinder, const Offset(0, -300));
      await _settleAnchorScroll(tester);
      expect(_isNearTop(tester, ValueKey(linkKey)), isFalse);

      notifier.value = CommentaryScrollRequest(
        title: 'מפרש 2',
        linkKey: linkKey,
        requestId: 2,
      );
      await _settleAnchorScroll(tester);

      expect(
        _isNearTop(tester, ValueKey(linkKey)),
        isTrue,
        reason: 'מזהה בקשה חדש חייב להפעיל גלילה נוספת',
      );
    });
  });
}

final Finder _listFinder = find.byType(ScrollablePositionedList);

/// מאפשר גם לתוכן אסינכרוני לשנות גובה לאחר הניווט.
Future<void> _settleAnchorScroll(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.pumpAndSettle();
}

/// ההיסט האנכי של הפריט ביחס לראש אזור הגלילה, או null אם אינו בנוי.
double? _offsetOf(WidgetTester tester, Object target) {
  if (_listFinder.evaluate().isEmpty) return null;
  final finder = target is Finder ? target : find.byKey(target as Key);
  if (finder.evaluate().isEmpty) return null;
  return tester.getTopLeft(finder.first).dy - tester.getRect(_listFinder).top;
}

/// האם הפריט נמצא בראש אזור הגלילה. הסבילות מכסה גובה מפריד/ריפוד.
bool _isNearTop(WidgetTester tester, Object target) {
  final offset = _offsetOf(tester, target);
  return offset != null && offset >= -8 && offset < 48;
}

/// ה-bloc של ההרצה האחרונה, כדי שבדיקה תוכל לדחוף מצב חדש (מעבר קטע).
EmittingStubTextBookBloc? _lastBloc;

Future<GlobalKey<CommentaryListBaseState>> _pump(
  WidgetTester tester, {
  ValueListenable<CommentaryScrollRequest?>? scrollTarget,
  Size? surfaceSize,
}) async {
  if (surfaceSize != null) {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }
  final key = GlobalKey<CommentaryListBaseState>();
  final bloc = EmittingStubTextBookBloc(_loadedState());
  _lastBloc = bloc;
  addTearDown(() => _lastBloc = null);
  final settingsBloc = StubSettingsBloc(SettingsState.initial());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    await bloc.close();
    await settingsBloc.close();
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CommentaryListBase(
              key: key,
              openBookCallback: (_) {},
              fontSize: 18,
              showSearch: true,
              shrinkWrap: false,
              scrollTargetListenable: scrollTarget,
              onSelectedCommentatorsOverrideChanged: (_) {},
            ),
          ),
        ),
      ),
    ),
  );

  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return key;
}

/// שורות המקור בבדיקה. שתיים ומעלה נדרשות כדי לדמות "מעבר קטע", שהוא
/// מה שלחיצה על עוגן גורמת לו דרך `UpdateSelectedIndex`.
const int _lineCount = 2;

/// קישור לקטע [segment] של [title] על שורת המקור [line].
///
/// כל הקישורים של אותה שורה חולקים `index1` ונבדלים ב-`index2` — בדיוק
/// המצב שבו מפרש אחד מופיע כמה פעמים על אותו סעיף.
Link _link({required String title, required int segment, int line = 0}) =>
    _CountingLink(
      heRef: 'קטע ${segment + 1}',
      index1: line + 1,
      path2: '$title.txt',
      index2: line * _segmentsPerCommentator + segment + 1,
      connectionType: LinkTypes.commentary,
      targetCategoryId: 1,
      targetFileType: 'txt',
    );

List<Link> _linksForLine(int line) => [
  for (final title in _commentators)
    for (var segment = 0; segment < _segmentsPerCommentator; segment++)
      _link(title: title, segment: segment, line: line),
];

List<Link> _allLinks() => [
  for (var line = 0; line < _lineCount; line++) ..._linksForLine(line),
];

/// [commentatorsOrder] מדמה את `activatePreviewCommentator`, שמביא את המפרש
/// שנלחץ לראש הרשימה — וזה מחליף את ה-`key` של `ScrollablePositionedList`.
TextBookLoaded _loadedState({
  int selectedLine = 0,
  List<String>? commentatorsOrder,
}) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: commentatorsOrder ?? _commentators,
  commentatorGroups: [
    CommentatorGroup(title: 'ראשונים', commentators: _commentators),
  ],
  availableCommentators: _commentators,
  links: _allLinks(),
  visibleLinks: const [],
  linksByLine: {
    for (var line = 0; line < _lineCount; line++) line + 1: _linksForLine(line),
  },
  linksLoading: false,
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: [selectedLine],
  selectedIndex: selectedLine,
  selectedIndices: {selectedLine},
  searchText: '',
);

/// סופר קריאות של [index1], שממנו נגזר מפתח הפריט.
class _CountingLink extends Link {
  _CountingLink({
    required super.heRef,
    required super.index1,
    required super.path2,
    required super.index2,
    required super.connectionType,
    super.targetCategoryId,
    super.targetFileType,
  });

  int index1Reads = 0;

  @override
  int get index1 {
    index1Reads++;
    return super.index1;
  }
}

class _FakeLibraryProvider implements LibraryProvider {
  @override
  String get displayName => 'Fake';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'fake';

  @override
  String get sourceIndicator => 'T';

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async => throw UnimplementedError();

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in _commentators) '$title|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => null;

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  /// תוכן ארוך ומזוהה: האורך מייצר רשימה גלילה, והמספר מאפשר לזהות איזה
  /// קטע מוצג בפועל.
  @override
  Future<String> getLinkContent(Link link) async =>
      'קטע ${link.index2} של ${link.path2}. ' * 4;

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
}
