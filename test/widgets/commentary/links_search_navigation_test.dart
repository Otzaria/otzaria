import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_settings_bloc.dart';

class _ContentLink extends Link {
  _ContentLink({
    required super.heRef,
    required super.index1,
    required super.path2,
    required super.index2,
    required this._content,
  }) : super(connectionType: LinkTypes.quotation);

  final String _content;

  @override
  Future<String> get content => Future.value(_content);

  @override
  Future<String> get displayReference => Future.value(fallbackDisplayReference);
}

class _DeferredLink extends Link {
  _DeferredLink(String title, this.pending)
    : super(
        heRef: 'הפניה',
        index1: 1,
        path2: title,
        index2: 1,
        connectionType: LinkTypes.quotation,
      );

  final Future<String> Function() pending;
  @override
  Future<String> get content => pending();
  @override
  Future<String> get displayReference => Future.value(fallbackDisplayReference);
}

List<Link> _links() => [
  for (var i = 0; i < 3; i++)
    _ContentLink(
      heRef: 'הפניה $i',
      index1: i + 1,
      path2: 'ספר$i',
      index2: 1,
      content: 'תוכן עם המילה שלום מספר $i',
    ),
];

Future<void> _pump(WidgetTester tester) async {
  await _pumpLinks(tester, _links());
  await tester.enterText(find.byType(RtlTextField), 'שלום');
  await tester.pumpAndSettle();
  await tester.tap(find.byType(Checkbox));
  await tester.pumpAndSettle();
}

Future<void> _pumpLinks(
  WidgetTester tester,
  List<Link> links, {
  bool reducedMotion = false,
  ValueChanged<KeyEvent>? onOuterKey,
}) async {
  // בלי דורות במטמון, המיון לפי דורות פונה למסד שאינו קיים בבדיקה.
  CommentaryService.seedEraCache({
    for (final link in links) link.path2: CommentaryEra.acharonim,
  });
  addTearDown(CommentaryService.clearEraCache);
  final settings = StubSettingsBloc();
  addTearDown(settings.close);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: BlocProvider<SettingsBloc>.value(
        value: settings,
        child: Scaffold(
          body: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              onOuterKey?.call(event);
              return KeyEventResult.ignored;
            },
            child: LinksListView(
              displayProfile: TextDisplayProfile.defaults,
              links: links,
              chipSourceLinks: links,
              openBookTitle: 'שבת',
              selectedLinkTypes: const {},
              onSelectedLinkTypesChanged: (_) {},
              openBookCallback: (_) {},
              fontSize: 16,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// ממקד את שורת הכותרת של הקישור שזה שמו.
void _focusLink(String title) =>
    Focus.of(find.text(title).evaluate().first).requestFocus();

int? _currentResult(WidgetTester tester) => tester
    .widget<SearchResultNavigator>(find.byType(SearchResultNavigator))
    .current;

/// מספרי הקישורים הפתוחים, לפי הטקסט שהם מרנדרים.
List<int> _openLinks(WidgetTester tester) => [
  for (final widget in tester.widgetList<SmartTextWidget>(
    find.byType(SmartTextWidget),
  ))
    int.parse(RegExp(r'מספר (\d)').firstMatch(widget.text)!.group(1)!),
];

/// מיקום המילה [word] על המסך, לפי הפסקה המרונדרת שמכילה אותה.
Rect? _wordRect(WidgetTester tester, String word) {
  final paragraphs = <RenderParagraph>[];
  void collect(RenderObject child) {
    if (child is RenderParagraph) paragraphs.add(child);
    child.visitChildren(collect);
  }

  collect(tester.renderObject(find.byType(Scaffold)));
  for (final paragraph in paragraphs) {
    final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
    final start = text.indexOf(word);
    if (start < 0) continue;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + word.length),
    );
    if (boxes.isEmpty) continue;
    return MatrixUtils.transformRect(
      paragraph.getTransformTo(null),
      boxes.first.toRect(),
    );
  }
  return null;
}

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets('הקישור הראשון עם תוצאה נפתח, וההתאמה מודגשת כמו בחיפוש בספר', (
    tester,
  ) async {
    await _pump(tester);

    expect(_openLinks(tester), [0]);
    final widget = tester.widget<SmartTextWidget>(find.byType(SmartTextWidget));
    expect(
      TextRendererService.processText(widget.text, widget.settings),
      contains('<span style="color: otzaria-search-hit">שלום</span>'),
    );
  });

  testWidgets('Enter עובר לקישור הבא ופותח אותו', (tester) async {
    await _pump(tester);

    await tester.tap(find.byType(RtlTextField));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(_openLinks(tester), [0, 1]);
  });

  testWidgets('Enter בקישור האחרון נשאר בו', (tester) async {
    await _pump(tester);

    for (var i = 0; i < 5; i++) {
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    expect(_openLinks(tester), [0, 1, 2]);
  });

  testWidgets(
    'F3 ו-Shift+F3 מקישור ממוקד עוברים בין תוצאות החיפוש בקישורים',
    (tester) async {
      await _pump(tester);
      _focusLink('ספר0');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pumpAndSettle();
      expect(_openLinks(tester), [0, 1]);
      expect(_currentResult(tester), 2);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      await tester.pumpAndSettle();
      expect(_currentResult(tester), 1);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('F3 מקישור ממוקד בלי שאילתה עולה לקורא שמסביב', (tester) async {
    var reachedReader = 0;
    await _pumpLinks(
      tester,
      _links(),
      onOuterKey: (event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.f3) {
          reachedReader++;
        }
      },
    );
    _focusLink('ספר0');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.pumpAndSettle();
    expect(reachedReader, 1);
  });

  testWidgets('הקלדת השאילתה וניקויה משאירים את הפוקוס ואת הקישור הפתוח', (
    tester,
  ) async {
    await _pumpLinks(tester, _links());
    await tester.tap(find.text('ספר2'));
    await tester.pumpAndSettle();
    expect(_openLinks(tester), [2]);
    await tester.tap(find.byType(RtlTextField));
    await tester.pump();
    final field = FocusManager.instance.primaryFocus;

    for (final text in ['ס', '']) {
      tester.testTextInput.enterText(text);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, field);
      expect(_openLinks(tester), [2]);
    }
  });

  testWidgets('ניווט פותח שוב תוצאה שהמשתמש סגר, גם בפעם השנייה', (
    tester,
  ) async {
    await _pump(tester);
    for (var repeat = 0; repeat < 2; repeat++) {
      await tester.tap(find.text('ספר0'));
      await tester.pumpAndSettle();
      expect(_openLinks(tester), isNot(contains(0)));
      await tester.tap(find.byTooltip('תוצאה הבאה'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('תוצאה קודמת'));
      await tester.pumpAndSettle();
      expect(_openLinks(tester), contains(0));
    }
  });

  for (final finishOldFirst in [false, true]) {
    testWidgets(
      'השלמת חיפוש ישן אינה משנה ניווט חדש (לפי הסדר: $finishOldFirst)',
      (tester) async {
        final pending = Completer<String>();
        var calls = 0;
        await _pumpLinks(tester, [
          _DeferredLink('ספר0', () {
            calls++;
            return pending.future;
          }),
          _DeferredLink('ספר1', () async => 'תוכן1'),
          _DeferredLink('ספר2', () async => 'תוכן אחר'),
        ]);
        await tester.enterText(find.byType(RtlTextField), 'ישן');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Checkbox));
        await tester.pump();
        await tester.pump();
        expect(calls, 1);
        if (finishOldFirst) {
          pending.complete('ספר');
          await tester.pump();
          await tester.pump();
          await tester.pumpAndSettle();
        }
        await tester.enterText(find.byType(RtlTextField), 'ספר');
        await tester.pumpAndSettle();
        if (!finishOldFirst) {
          pending.complete('ספר');
          await tester.pump();
          await tester.pump();
          await tester.pumpAndSettle();
        }
        expect(find.byType(ExpansionTile), findsNWidgets(3));
        expect(find.byType(SearchResultNavigator), findsOneWidget);
        expect(
          tester
              .widget<SearchResultNavigator>(find.byType(SearchResultNavigator))
              .total,
          3,
        );
        // התאמות בכותרת בלבד: Enter הראשון פותח את הראשון, השני את הבא.
        for (var i = 0; i < 2; i++) {
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await tester.pumpAndSettle();
        }
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SmartTextWidget && widget.text.contains('תוכן1'),
          ),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('חיפוש A ישן אינו גובר על חיפוש A חדש אחרי B', (tester) async {
    final pending = Completer<String>();
    var calls = 0;
    await _pumpLinks(tester, [
      _DeferredLink(
        'ספר0',
        () => calls++ == 0 ? pending.future : Future.value('אחר'),
      ),
      _DeferredLink('ספר1 ישן', () async => 'תוכן1'),
      _DeferredLink('ספר2', () async => 'ישן'),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'ישן');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
    await tester.enterText(find.byType(RtlTextField), 'ספר');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(RtlTextField), 'ישן');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SearchResultNavigator>(find.byType(SearchResultNavigator))
          .total,
      2,
    );
    pending.complete('ישן');
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(ExpansionTile), findsNWidgets(2));
    expect(
      tester
          .widget<SearchResultNavigator>(find.byType(SearchResultNavigator))
          .total,
      2,
    );
  });

  testWidgets('השלמת חיפוש אחרי התרוקנות הקישורים אינה מחזירה ניווט ישן', (
    tester,
  ) async {
    final pending = Completer<String>();
    await _pumpLinks(tester, [
      _DeferredLink('ספר0', () => pending.future),
      _DeferredLink('ספר1', () async => 'ישן'),
      _DeferredLink('ספר2', () async => 'ישן'),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'ישן');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.pump();
    await _pumpLinks(tester, const []);
    pending.complete('ישן');
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.byType(SearchResultNavigator), findsNothing);
  });

  // issue #6550: כמו בחלונית המפרשים (#6152) — מונה גם ל-0/1 תוצאות,
  // "נמצאו N תוצאות" לפני ניווט, ו-Enter הראשון מגיע לתוצאה הראשונה.
  String? navigatorText(WidgetTester tester) {
    final navigator = find.byType(SearchResultNavigator);
    if (navigator.evaluate().isEmpty) return null;
    return tester
        .widgetList<Text>(
          find.descendant(of: navigator, matching: find.byType(Text)),
        )
        .map((text) => text.data)
        .join();
  }

  testWidgets('חיפוש בלי תוצאות מציג "אין תוצאות" בשדה (#6550)', (
    tester,
  ) async {
    await _pumpLinks(tester, _links());
    await tester.enterText(find.byType(RtlTextField), 'אין כזה');
    await tester.pumpAndSettle();

    expect(navigatorText(tester), 'אין תוצאות');
  });

  testWidgets('תוצאה אחת: מונה, ו-Enter פותח אותה (#6550)', (tester) async {
    await _pumpLinks(tester, _links());
    await tester.enterText(find.byType(RtlTextField), 'ספר1');
    await tester.pumpAndSettle();

    expect(navigatorText(tester), 'נמצאו 1 תוצאות');
    expect(_openLinks(tester), isEmpty);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(_openLinks(tester), [1]);
    expect(navigatorText(tester), '1/1');
  });

  testWidgets('F3 ו-Shift+F3 מנווטים בין התוצאות מתוך השדה (#7440)', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byType(RtlTextField));
    await tester.pump();
    expect(navigatorText(tester), '1/3');

    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.pumpAndSettle();
    expect(_openLinks(tester), [0, 1]);
    expect(navigatorText(tester), '2/3');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(navigatorText(tester), '1/3');
  });

  testWidgets('התאמות בכותרת בלבד: Enter הראשון פותח את הראשונה (#6550)', (
    tester,
  ) async {
    await _pumpLinks(tester, _links());
    await tester.enterText(find.byType(RtlTextField), 'ספר');
    await tester.pumpAndSettle();

    expect(navigatorText(tester), 'נמצאו 3 תוצאות');

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(_openLinks(tester), [0]);
    expect(navigatorText(tester), '1/3');
  });

  testWidgets('ניווט גלוי מתאפס כשהקישורים מתרוקנים', (tester) async {
    await _pump(tester);
    expect(find.byType(SearchResultNavigator), findsOneWidget);
    await _pumpLinks(tester, const []);
    expect(find.byType(SearchResultNavigator), findsNothing);
  });

  testWidgets('התאמה יחידה בעומק קישור נגללת לתצוגה עם השלמת החיפוש', (
    tester,
  ) async {
    await _pumpLinks(tester, reducedMotion: true, [
      _ContentLink(
        heRef: 'הפניה',
        index1: 1,
        path2: 'ספר0',
        index2: 1,
        content: '${'מילוי ' * 9000}התאמהיחידה ${'מילוי ' * 1000}',
      ),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'התאמהיחידה');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(navigatorText(tester), '1/1');
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final hit = _wordRect(tester, 'התאמהיחידה');
    expect(hit, isNotNull);
    expect(hit!.top, greaterThanOrEqualTo(viewport.top));
    expect(hit.bottom, lessThanOrEqualTo(viewport.bottom));
  });

  testWidgets('התאמת כותרת נשארת תוצאה אחת גם כשהתוכן תואם', (
    tester,
  ) async {
    await _pumpLinks(tester, [
      _ContentLink(
        heRef: 'הפניה',
        index1: 1,
        path2: 'שלום',
        index2: 1,
        content: 'שלום ראשון שלום שני',
      ),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'שלום');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    expect(navigatorText(tester), 'נמצאו 1 תוצאות');
    expect(find.byType(SmartTextWidget), findsNothing);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(navigatorText(tester), '1/1');
    expect(find.byType(SmartTextWidget), findsOneWidget);
  });

  testWidgets('הבא מגיע להתאמה השנייה בתוך אותו קישור ומביא אותה לתצוגה', (
    tester,
  ) async {
    await _pumpLinks(tester, [
      _ContentLink(
        heRef: 'הפניה 0',
        index1: 1,
        path2: 'ספר0',
        index2: 1,
        content: 'שלום בהתחלה ${'מילוי ' * 3000}שלום סוףהתוכן',
      ),
      _ContentLink(
        heRef: 'הפניה 1',
        index1: 2,
        path2: 'ספר1',
        index2: 1,
        content: 'תוכן ${'מילוי ' * 3000}עם המילה שלום מספר 1',
      ),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'שלום');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();

    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    final before = _wordRect(tester, 'סוףהתוכן');
    expect(before == null || before.top > viewport.bottom, isTrue);

    await tester.tap(find.byTooltip('תוצאה הבאה'));
    await tester.pumpAndSettle();

    final hit = _wordRect(tester, 'סוףהתוכן');
    expect(hit, isNotNull);
    expect(hit!.top, greaterThanOrEqualTo(viewport.top));
    expect(hit.bottom, lessThanOrEqualTo(viewport.bottom));
    expect(
      tester
          .widget<SearchResultNavigator>(find.byType(SearchResultNavigator))
          .total,
      3,
    );
    // הקישור השני לא נפתח: הניווט נשאר בתוך הראשון.
    expect(
      find.byWidgetPredicate(
        (widget) => widget is SmartTextWidget && widget.text.contains('מספר 1'),
      ),
      findsNothing,
    );

    // קישור שנפתח רק עכשיו: גם בו מגיעים להתאמה ולא לראשו.
    await tester.tap(find.byTooltip('תוצאה הבאה'));
    await tester.pumpAndSettle();
    final second = _wordRect(tester, 'מספר');
    expect(second, isNotNull);
    expect(second!.top, greaterThanOrEqualTo(viewport.top));
    expect(second.bottom, lessThanOrEqualTo(viewport.bottom));

    await tester.tap(find.byTooltip('תוצאה קודמת'));
    await tester.pumpAndSettle();
    final back = _wordRect(tester, 'סוףהתוכן');
    expect(back, isNotNull);
    expect(back!.top, greaterThanOrEqualTo(viewport.top));
    expect(back.bottom, lessThanOrEqualTo(viewport.bottom));
  });

  testWidgets('בשורה ארוכה מאוד הבא מגיע להתאמה השנייה, ואחריה לקישור הבא', (
    tester,
  ) async {
    await _pumpLinks(tester, [
      _ContentLink(
        heRef: 'הפניה 0',
        index1: 1,
        path2: 'ספר0',
        index2: 1,
        // מעל kLongLineMinChars: השורה נבנית במקטעים, פריים אחר פריים.
        content: 'שלום ${'מילוי ' * 60000}שלום שנייהבשורה ${'מילוי ' * 20000}',
      ),
      _ContentLink(
        heRef: 'הפניה 1',
        index1: 2,
        path2: 'ספר1',
        index2: 1,
        content: 'תוכן עם המילה שלום מספר 1',
      ),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'שלום');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));
    Future<void> next() async {
      await tester.tap(find.byTooltip('תוצאה הבאה'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 16),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 30),
      );
    }

    await next();
    final hit = _wordRect(tester, 'שנייהבשורה');
    expect(hit, isNotNull);
    expect(hit!.top, greaterThanOrEqualTo(viewport.top));
    expect(hit.bottom, lessThanOrEqualTo(viewport.bottom));

    await next();
    final last = _wordRect(tester, 'מספר');
    expect(last, isNotNull);
    expect(last!.top, greaterThanOrEqualTo(viewport.top));
    expect(last.bottom, lessThanOrEqualTo(viewport.bottom));
  });

  testWidgets('בלי אנימציה, התאמה עמוק בקישור ארוך שנפתח עכשיו מגיעה לתצוגה', (
    tester,
  ) async {
    await _pumpLinks(tester, reducedMotion: true, [
      _ContentLink(
        heRef: 'הפניה 0',
        index1: 1,
        path2: 'ספר0',
        index2: 1,
        content: 'תוכן עם המילה שלום מספר 0',
      ),
      _ContentLink(
        heRef: 'הפניה 1',
        index1: 2,
        path2: 'ספר1',
        index2: 1,
        // מעל kLongLineMinChars, וההתאמה במקטע מאוחר.
        content: '${'מילוי ' * 60000}שלום רחוקבשורה ${'מילוי ' * 2000}',
      ),
    ]);
    await tester.enterText(find.byType(RtlTextField), 'שלום');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(ScrollablePositionedList));

    await tester.tap(find.byTooltip('תוצאה הבאה'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 16),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 30),
    );
    final hit = _wordRect(tester, 'רחוקבשורה');
    expect(hit, isNotNull);
    expect(hit!.top, greaterThanOrEqualTo(viewport.top));
    expect(hit.bottom, lessThanOrEqualTo(viewport.bottom));
  });
}
