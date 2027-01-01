import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/selection/pen_selection_gestures.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(() {
    LinkPreviewOverlay.dismiss();
    LibraryProviderManager.instance.resetForTesting();
  });

  List<Link> links(int count, {String path2 = 'מפרש.txt'}) {
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: const {},
      providers: [_FakeProvider()],
    );
    return [
      for (var i = 1; i <= count; i++)
        Link(
          heRef: 'קטע $i',
          index1: 1,
          path2: path2,
          index2: i,
          connectionType: 'commentary',
        ),
    ];
  }

  Future<void> mount(
    WidgetTester tester,
    List<Link> links, {
    ValueChanged<Link>? onOpen,
    double height = 300,
    bool selectable = false,
    TextDirection textDirection = TextDirection.ltr,
    VoidCallback? Function(Link link)? reportActionForLink,
  }) async {
    final preview = CommentatorLinksPreview(
      reportActionForLink: reportActionForLink,
      links: links,
      onOpen: onOpen ?? (_) {},
    );
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: StubSettingsBloc(SettingsState.initial()),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 380,
                height: height,
                child: Directionality(
                  textDirection: textDirection,
                  child: selectable
                      ? AppSelectionArea(child: preview)
                      : preview,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  int built(WidgetTester tester) =>
      tester.widgetList(find.byType(LinkHoverPreviewContent)).length;

  testWidgets('קטע בודד מוצג ישירות, בלי כפתור "הצג עוד"', (tester) async {
    await mount(tester, links(1));

    expect(built(tester), 1);
    expect(find.textContaining('הצג עוד'), findsNothing);
  });

  testWidgets('מאות קטעים: נבנים רק הראשונים, והשאר נטענים בלחיצה', (
    tester,
  ) async {
    final many = [for (var i = 1; i <= 300; i++) _PreviewLink(2, i, i)];
    Iterable<int> readSegments() =>
        many.where((link) => link.reads > 0).map((link) => link.index2);
    expect(readSegments(), isEmpty);
    await mount(tester, many);

    expect(built(tester), kCommentatorPreviewInitialCount);
    expect(readSegments(), [1, 2, 3]);
    expect(find.text('הצג עוד (297)'), findsOneWidget);

    await tester.ensureVisible(find.text('הצג עוד (297)'));
    await tester.tap(find.text('הצג עוד (297)'));
    await settle(tester);

    expect(
      built(tester),
      kCommentatorPreviewInitialCount + kCommentatorPreviewStep,
    );
    expect(readSegments(), [1, 2, 3, 4, 5, 6, 7, 8]);
  });

  testWidgets('גלילה לסוף הרשימה טוענת את הקטעים הבאים בלי לחיצה (#8171)', (
    tester,
  ) async {
    await mount(tester, links(40));
    final position = tester
        .state<ScrollableState>(
          find
              .ancestor(
                of: find.textContaining('הצג עוד'),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(position.extentAfter, greaterThan(position.viewportDimension));

    // כל הגעה לסוף מוסיפה מנה אחת בלבד, גם כשהגלילה ממשיכה באותו פריים.
    for (final expected in [8, 13]) {
      position.jumpTo(position.maxScrollExtent - 1);
      position.jumpTo(position.maxScrollExtent);
      await settle(tester);
      expect(built(tester), expected);
      expect(find.text('הצג עוד (${40 - expected})'), findsOneWidget);
    }
  });

  group('הצגת עוד במקלדת ברשימה נגללת', () {
    Future<void> focusShowMore(WidgetTester tester) async {
      await mount(tester, links(40), textDirection: TextDirection.rtl);
      bool buttonFocused() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<ActionButton>()
              ?.text
              .startsWith('הצג עוד') ??
          false;

      for (var i = 0; i < 8 && !buttonFocused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester);
        expect(built(tester), 3);
      }
      expect(buttonFocused(), isTrue);
    }

    testWidgets('Tab חושף את הכפתור ו-Enter טוען מנה', (tester) async {
      await focusShowMore(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);

      expect(built(tester), 8);
    });

    testWidgets('גלגלת ו-Enter באותו פריים טוענים מנה אחת', (tester) async {
      await focusShowMore(tester);
      final scrollable = find
          .ancestor(
            of: find.text('הצג עוד (37)'),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(0);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(scrollable),
          scrollDelta: Offset(0, position.maxScrollExtent),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);

      expect(built(tester), 8);
    });
  });

  testWidgets('הרשימה גוללת בתוך גובה החלונית ואינה גדלה אחריה', (
    tester,
  ) async {
    await mount(tester, links(40));

    final panel = find.byType(CommentatorLinksPreview);
    expect(tester.getSize(panel).height, 300);
    final scrollable = tester.state<ScrollableState>(
      find
          .ancestor(
            of: find.textContaining('הצג עוד'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    await tester.tap(find.text('הצג עוד (37)'), warnIfMissed: false);
    // גלילה לסוף מוסיפה מנה בעצמה (#8171).
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await settle(tester);
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await settle(tester);

    expect(tester.getSize(panel).height, 300);
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('בחלונית התפריט האמיתית הגובה מוגבל והתוכן גולל', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final many = links(300);
    late BuildContext hostContext;
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: StubSettingsBloc(SettingsState.initial()),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );

    LinkPreviewOverlay.showBesideMenuItem(
      hostContext,
      contentBuilder: (_) =>
          CommentatorLinksPreview(links: many, onOpen: (_) {}),
      itemGlobalRect: const Rect.fromLTWH(500, 100, 120, 30),
      minWidth: 0,
    );
    await settle(tester);
    await settle(tester);

    final panel = find
        .ancestor(
          of: find.byType(CommentatorLinksPreview),
          matching: find.byType(Material),
        )
        .first;
    expect(tester.getSize(panel).height, lessThanOrEqualTo(360));
    final scrollable = tester.state<ScrollableState>(
      find
          .ancestor(
            of: find.textContaining('הצג עוד'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(built(tester), kCommentatorPreviewInitialCount);
  });

  group('העתקה בהצצת כמה קטעים', () {
    late List<String> clipboard;

    setUp(() {
      clipboard = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
      BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
          _ProtectedRepository();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      BookProtectionRepository.instance.debugReset();
    });

    Future<void> copy(WidgetTester tester, {bool selectAll = true}) async {
      final region = find.byType(SelectableRegion);
      if (selectAll) {
        tester.state<SelectableRegionState>(region).selectAll();
        await tester.pump();
      }
      Actions.invoke(tester.element(region), CopySelectionTextIntent.copy);
      await tester.pump();
    }

    testWidgets('שורה מוגנת ו־41 חופשיות מועתקות עם אותו טקסט שנבחר', (
      tester,
    ) async {
      final free = _PreviewLink(2, 1, 41);
      await mount(tester, [_PreviewLink(2, 1, 1), free], selectable: true);
      await copy(tester);
      final original = clipboard.single;
      expect(original, contains('תוכן שורה 41'));
      expect(original, contains('תוכן שורה 1'));
      clipboard.clear();
      await mount(tester, [_PreviewLink(1, 1, 1), free], selectable: true);
      await copy(tester);
      expect(clipboard, [original]);
    });

    testWidgets('בחירה חופשית בלבד מועתקת לצד טווח מוגן ארוך', (tester) async {
      await mount(tester, [
        _PreviewLink(1, 1, 41, prefix: 'מוגן'),
        _PreviewLink(2, 1, 41, prefix: 'חופשי'),
      ], selectable: true);
      final body = tester.element(find.byType(SmartTextWidget).last);
      final handler = SelectionContainer.maybeOf(body)! as SelectionHandler;
      handler.dispatchSelectionEvent(const SelectAllSelectionEvent());
      final selected = handler.getSelectedContent();
      expect(selected?.plainText, contains('חופשי שורה 40'));
      tester
          .widget<PenSelectionGestures>(find.byType(PenSelectionGestures))
          .onSelectionChanged!(selected);
      await copy(tester, selectAll: false);
      expect(clipboard.single, contains('חופשי שורה 40'));
      expect(clipboard.single, isNot(contains('מוגן')));
    });

    testWidgets('ההעתקה ממתינה למדיניות של הספר שנבחר', (tester) async {
      final policy = Completer<SeforimRepository?>();
      BookProtectionRepository.instance.debugRepositoryFor = (_) =>
          policy.future;
      await mount(tester, [
        _PreviewLink(1, 1, 1),
        _PreviewLink(2, 1, 41),
      ], selectable: true);
      await copy(tester);
      expect(clipboard, isEmpty);
      policy.complete(_ProtectedRepository());
      await tester.pump();
      expect(clipboard.single, contains('תוכן שורה 41'));
    });

    testWidgets('טווחים של אותו ספר מצטברים מעבר למכסה', (tester) async {
      await mount(tester, [
        _PreviewLink(1, 1, 21),
        _PreviewLink(1, 22, 41),
      ], selectable: true);
      await copy(tester);
      expect(clipboard, isEmpty);
    });

    testWidgets('שורות חופפות של אותו ספר נספרות פעם אחת', (tester) async {
      await mount(tester, [
        _PreviewLink(1, 1, 22),
        _PreviewLink(1, 20, 40),
      ], selectable: true);
      await copy(tester);
      expect('תוכן שורה 21'.allMatches(clipboard.single), hasLength(2));
      expect(clipboard.single, contains('תוכן שורה 40'));
    });

    testWidgets('אותו תוכן בספרים שונים שומר על המכסה של כל ספר', (
      tester,
    ) async {
      await mount(tester, [
        _PreviewLink(1, 1, 25),
        _PreviewLink(3, 1, 25),
      ], selectable: true);
      await copy(tester);
      expect('תוכן שורה 25'.allMatches(clipboard.single), hasLength(2));
    });
  });

  testWidgets('אחרי הצגת כולם הכפתור נעלם', (tester) async {
    const total = kCommentatorPreviewInitialCount + kCommentatorPreviewStep;
    await mount(tester, links(total), height: 2000);

    await tester.tap(find.textContaining('הצג עוד'));
    await settle(tester);

    expect(built(tester), total);
    expect(find.textContaining('הצג עוד'), findsNothing);
  });

  testWidgets('כותרת קטע קוראת ל-onOpen עם הקטע שלה (#8054)', (tester) async {
    final opened = <Link>[];
    final shown = links(2);
    await mount(tester, shown, onOpen: opened.add);

    await tester.tap(find.byType(InkWell).first);
    await tester.pump();

    expect(opened, [shown.first]);
  });

  // issue #7729: כל הקטעים מאותו מפרש, ולכן כפתור המעבר מופיע פעם אחת, וכותרת
  // שחוזרת על הקודמת אינה חוזרת (כמו בלשונית המפרשים, #4616).
  testWidgets('קטעים באותו מקום: כותרת אחת וכפתור מעבר אחד', (tester) async {
    const reference = 'רש"י על בראשית, א, א';
    final opened = <Link>[];
    final shown = [
      for (var i = 1; i <= 3; i++) _PreviewLink(2, i, i, reference: reference),
    ];
    await mount(tester, shown, onOpen: opened.add);

    expect(built(tester), 3);
    expect(find.text(reference), findsOneWidget);
    expect(find.byIcon(FluentIcons.open_24_regular), findsOneWidget);

    await tester.tap(find.text(reference));
    await tester.pump();
    expect(opened, [shown.first]);
  });

  // issue #8054: הכותרת פותחת את ספר המפרש בקטע שלה, ולכן גם מקום חדש
  // בהצצה של כמה קטעים פותח את הקטע שלו.
  testWidgets('מקום חדש פותח את הקטע שלו (#8054)', (tester) async {
    final opened = <Link>[];
    final shown = [
      _PreviewLink(2, 1, 1, reference: 'רש"י על בראשית, א, א'),
      _PreviewLink(2, 2, 2, reference: 'רש"י על בראשית, א, א'),
      _PreviewLink(2, 3, 3, reference: 'רש"י על בראשית, א, ב'),
    ];
    await mount(tester, shown, height: 2000, onOpen: opened.add);

    expect(find.text('רש"י על בראשית, א, א'), findsOneWidget);
    expect(find.text('רש"י על בראשית, א, ב'), findsOneWidget);
    expect(find.byIcon(FluentIcons.open_24_regular), findsNWidgets(2));

    await tester.tap(find.text('רש"י על בראשית, א, ב'));
    await tester.pump();
    expect(opened, [shown[2]]);
  });

  // issue #8169: כמו בהצצה של קטע בודד, הכותרת עם כפתור המעבר נשארת קבועה,
  // והקטעים נגללים מתחתיה.
  testWidgets('כמה קטעים: כותרת הקטע הראשון לא נגללת עם הטקסט', (tester) async {
    final opened = <Link>[];
    final shown = links(40);
    await mount(tester, shown, onOpen: opened.add);

    // כל כותרת של מקום חדש פותחת את הקטע שלה (#8054); הקבועה היא של הראשון.
    final opener = find.byIcon(FluentIcons.open_24_regular).first;
    final before = tester.getTopLeft(opener);
    final scrollable = tester.state<ScrollableState>(
      find
          .ancestor(
            of: find.textContaining('הצג עוד'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await settle(tester);

    expect(tester.getTopLeft(opener), before);
    await tester.tap(opener);
    await tester.pump();
    expect(opened, [shown.first]);
  });

  testWidgets('קטע בודד: כותרת עם כפתור מעבר, כמו קודם', (tester) async {
    await mount(tester, [_PreviewLink(2, 1, 1, reference: 'רש"י על בראשית')]);

    expect(find.text('רש"י על בראשית'), findsOneWidget);
    expect(find.byIcon(FluentIcons.open_24_regular), findsOneWidget);
  });

  // issue #8165: הקו שמתחת לכותרת שייך לכותרת. כשהכותרת מוסתרת כי היא חוזרת
  // על הקודמת, גם הקו לא מוצג, כדי שלא יופיע קו מפריד בין קטע לקטע.
  testWidgets('קטעים באותו מקום: קו אחד מתחת לכותרת, בלי קו בין קטעים', (
    tester,
  ) async {
    const reference = 'רש"י על בראשית, א, א';
    await mount(tester, [
      for (var i = 1; i <= 3; i++) _PreviewLink(2, i, i, reference: reference),
    ], height: 2000);

    expect(built(tester), 3);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('מקום חדש מקבל כותרת וקו משלו', (tester) async {
    await mount(tester, [
      _PreviewLink(2, 1, 1, reference: 'רש"י על בראשית, א, א'),
      _PreviewLink(2, 2, 2, reference: 'רש"י על בראשית, א, א'),
      _PreviewLink(2, 3, 3, reference: 'רש"י על בראשית, א, ב'),
    ], height: 2000);

    expect(find.byType(Divider), findsNWidgets(2));
  });

  // #8165 (המשך): בלי הכותרת והקו של קטע שחוזר על הקודם, המרווח בין קטע
  // לקטע נשאר רווח ריק בלבד. המתחזק ביקש שיישאר מרווח, אבל צר יותר.
  testWidgets('קטעים באותו מקום: מרווח צר בין גוף לגוף', (tester) async {
    const reference = 'רש"י על בראשית, א, א';
    await mount(tester, [
      for (var i = 1; i <= 2; i++) _PreviewLink(2, i, i, reference: reference),
    ], height: 2000);

    final bodies = find.byType(SmartTextWidget);
    expect(bodies, findsNWidgets(2));
    final gap =
        tester.getTopLeft(bodies.at(1)).dy -
        tester.getBottomLeft(bodies.at(0)).dy;
    expect(gap, greaterThan(0));
    expect(gap, lessThan(AppTokens.spaceLG));
  });

  // issue #8494: כל קטע בהצצה מדווח על הקישור שלו.
  testWidgets('כפתור "דווח על יעד הקישור" בכל קטע מדווח על הקטע שלו', (
    tester,
  ) async {
    final reported = <int>[];
    await mount(
      tester,
      links(2),
      reportActionForLink: (link) =>
          () => reported.add(link.index2),
    );

    final buttons = find.byTooltip('דווח על יעד הקישור');
    expect(buttons, findsNWidgets(2));
    await tester.tap(buttons.last);
    await tester.pump();

    expect(reported, [2]);
  });

  testWidgets('בלי פעולת דיווח אין כפתור דיווח', (tester) async {
    await mount(tester, links(2));

    expect(find.byTooltip('דווח על יעד הקישור'), findsNothing);
  });
}

// אנימציית הטעינה של התוכן אינסופית, ולכן pumpAndSettle אינו מסתיים.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

class _FakeProvider implements LibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async =>
      'תוכן הקטע ${link.index2}. ' * 30;

  @override
  String get displayName => 'Fake';
  @override
  bool get isInitialized => true;
  @override
  int get priority => 0;
  @override
  String get providerId => 'fake';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PreviewLink extends Link {
  _PreviewLink(
    int id,
    int first,
    int last, {
    this.prefix = 'תוכן',
    String? reference,
  }) : super(
         heRef: reference ?? 'קטע $first',
         index1: 1,
         path2: 'מפרש.txt',
         index2: first,
         index2End: last,
         targetBookId: id,
         connectionType: 'commentary',
       );

  final String prefix;
  int reads = 0;

  @override
  Future<List<LinkContentLine>> get contentLines async => [
    for (var line = index2; line <= index2End!; line++)
      (lineIndex: line - 1, content: '$prefix שורה $line'),
  ];

  @override
  Future<String> get content async {
    reads++;
    return (await contentLines).map((line) => line.content).join('<br>');
  }

  @override
  Future<String> get displayReference async => heRef;
}

class _ProtectedRepository extends Fake implements SeforimRepository {
  @override
  Future<BookProtectionTables> getBookProtectionTables() async => (
    levels: {1: 2, 3: 2},
    banners: <int, String>{},
    booksByTitle: <String, List<({int id, int? categoryId})>>{},
  );
}
