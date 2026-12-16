import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_selection_actions.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../helpers/memory_settings_cache.dart';
import 'talmud_daf_test_support.dart';

const _text = 'אבגדה וזחטי כלמנס';

class _Host implements DafSelectionHost {
  int copies = 0;
  final targets = <DafMenuTarget>[];

  @override
  Future<void> copy(DafSelectionController selection) async => copies++;

  @override
  Future<SelectedTextDragContent?> dragContent(
    DafSelectionController selection,
  ) async => null;

  @override
  Future<bool> prepareContextMenu(DafSelectionController selection) async =>
      true;

  @override
  List<AppContextMenuEntry> contextMenu(
    BuildContext context,
    Offset position,
    DafMenuTarget target,
  ) {
    targets.add(target);
    return const [AppContextMenuEntry(label: 'פריט בדיקה')];
  }
}

class _SourceDafSource extends FakeDafSource {
  _SourceDafSource({this.marked = false, this.runs})
    : super({
        'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
      });

  /// אות ציון צמודה לפני המילה הראשונה.
  final bool marked;

  /// ריצות במקום [_text].
  final List<Object?>? runs;

  @override
  Future<DafPage> load(DafPageRef ref) async {
    final json = pageJson(ref.tract, ref.page);
    json['srcs'] = [
      {'ref': 'ברכות ${ref.page}', 'title': 'ברכות', 'lineIndex': 1},
    ];
    final element = (json['els'] as List<Map<String, Object?>>).single;
    element['runs'] =
        runs ??
        [
          if (marked)
            [
              'ק',
              ['mk'],
              null,
            ],
          [
            _text,
            <String>[],
            [0, 0],
          ],
        ];
    return DafPage.fromJson(json);
  }
}

void main() {
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<(TalmudDafPagerState, Offset Function(int))> open(
    WidgetTester t,
    _Host host, {
    String? Function(DafPageRef)? pageLabel,
    bool marked = false,
    List<Object?>? runs,
  }) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(
            AppSeedColors.defaultLight,
            Brightness.light,
          ),
          compactMenuMode: false,
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: TalmudDafView.withBloc(
              commands: commands,
              selectionHost: host,
              pageLabel: pageLabel,
              createBloc: () => TalmudDafBloc(
                tract: 'ברכות',
                initialStem: 'ב-ב',
                openSource: () async =>
                    _SourceDafSource(marked: marked, runs: runs),
                loadFonts: () async => fakeFonts,
              ),
            ),
          ),
        ),
      ),
    );
    await settle(t);
    final pager = t.state<TalmudDafPagerState>(find.byType(TalmudDafPager));
    expect(commands.selection, same(pager.selection));
    final view = find.byWidgetPredicate(
      (widget) => widget is DafPageView && widget.page.page.page == 'ב-ב',
    );
    final page = t.widget<DafPageView>(view).page;
    final box = t.renderObject<RenderDafPage>(view);
    Offset point(int offset) {
      final r = page.boxesForRange(0, offset, offset + 1).first;
      return box.localToGlobal(page.fromPage(r.center, box.size));
    }

    return (pager, point);
  }

  testWidgets('right click opens the host menu at the clicked segment', (
    t,
  ) async {
    final host = _Host();
    final (pager, point) = await open(t, host);
    await t.tapAt(
      point(8),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(t);
    expect(find.text('פריט בדיקה'), findsOneWidget);
    final target = host.targets.single;
    expect(target.selection, same(pager.selection));
    expect(target.sources.single.ref, 'ברכות ב-ב');
    expect(target.word, 'וזחטי');
    expect(target.sourceWord, 1);
    expect(find.text('העתק'), findsNothing);
    // סמן בנקודה, כדי שהמפרשים לקטע יאומתו לפי המקום שנלחץ.
    expect(pager.selection.hasSelection, isFalse);
    expect(pager.selection.ordered?.$1.offset, 8);
  });

  testWidgets('the menu word leaves out a reference mark next to it', (
    t,
  ) async {
    final host = _Host();
    final (_, point) = await open(t, host, marked: true);
    await t.tapAt(
      point(3),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(t);
    expect(host.targets.single.word, _text.split(' ').first);
    expect(host.targets.single.sourceWord, 0);
  });

  testWidgets('the menu has a source word only where the print follows it', (
    t,
  ) async {
    final host = _Host();
    final (_, point) = await open(
      t,
      host,
      runs: [
        [
          'אב',
          <String>[],
          [0, 0, 1],
        ],
        [
          'ק',
          ['mk'],
          null,
        ],
        [
          'גדה ',
          <String>[],
          [0, 0, 1],
        ],
        [
          'וזח ',
          <String>[],
          [0, 1, 2, 1],
        ],
        [
          'טיכ ',
          <String>[],
          [0, 3, 0, 1],
        ],
        [
          'למנס',
          <String>[],
          [0, 3, 1],
        ],
      ],
    );
    for (final (offset, word, sourceWord) in [
      (1, 'אבגדה', 0),
      (4, 'אבגדה', 0),
      (8, 'וזח', null),
      (12, 'טיכ', null),
      (16, 'למנס', 3),
    ]) {
      host.targets.clear();
      await t.tapAt(
        point(offset),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(t);
      final target = host.targets.single;
      expect(target.word, word);
      expect(target.sourceWord, sourceWord, reason: word);
      expect(target.sources.single.lineIndex, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
    }
  });

  testWidgets('closing the tab with the menu open releases the reader', (
    t,
  ) async {
    final host = _Host();
    final (pager, point) = await open(t, host);
    final selection = pager.selection;
    await t.tapAt(
      point(8),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(t);
    expect(find.text('פריט בדיקה'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('פריט בדיקה'), findsNothing);
    // הבקר נפרד מהלשונית ונסגר יחד עם הקורא.
    expect(() => selection.addListener(() {}), throwsFlutterError);
  });

  testWidgets('double click selects a word and Ctrl+C copies via the host', (
    t,
  ) async {
    final host = _Host();
    final (pager, point) = await open(t, host);
    await t.tapAt(point(1), kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(point(1), kind: PointerDeviceKind.mouse);
    await settle(t);
    expect(await pager.selection.selectedText(), 'אבגדה');
    // אחרי בחירה בעכבר לא נפתח תפריט מעצמו.
    expect(host.targets, isEmpty);

    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(host.copies, 1);
  });

  testWidgets('text shows a text cursor', (t) async {
    final (_, point) = await open(t, _Host());
    Finder textCursor() => find.byWidgetPredicate(
      (w) => w is MouseRegion && w.cursor == SystemMouseCursors.text,
    );
    expect(textCursor(), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: point(3));
    await mouse.moveTo(point(4));
    await t.pump();
    expect(textCursor(), findsOneWidget);
  });

  Future<void> keys(
    WidgetTester t,
    List<LogicalKeyboardKey> held,
    LogicalKeyboardKey key,
  ) async {
    for (final k in held) {
      await t.sendKeyDownEvent(k);
    }
    await t.sendKeyEvent(key);
    for (final k in held.reversed) {
      await t.sendKeyUpEvent(k);
    }
    await t.pump();
  }

  testWidgets('triple click selects the paragraph of the clicked source', (
    t,
  ) async {
    final (pager, point) = await open(t, _Host());
    for (var i = 0; i < 3; i++) {
      await t.tapAt(point(8), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 50));
    }
    await settle(t);
    expect(await pager.selection.selectedText(), _text);
  });

  testWidgets(
    'Shift and Ctrl+Shift arrows extend the selection in reading order',
    (
      t,
    ) async {
      final (pager, point) = await open(t, _Host());
      final selection = pager.selection;
      await t.tapAt(point(1), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(point(1), kind: PointerDeviceKind.mouse);
      await settle(t);
      expect(await selection.selectedText(), 'אבגדה');

      await keys(t, [
        LogicalKeyboardKey.shiftLeft,
      ], LogicalKeyboardKey.arrowLeft);
      expect(selection.end?.offset, 6);
      await keys(t, [
        LogicalKeyboardKey.shiftLeft,
      ], LogicalKeyboardKey.arrowRight);
      expect(selection.end?.offset, 5);
      await keys(t, [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ], LogicalKeyboardKey.arrowLeft);
      expect(await selection.selectedText(), 'אבגדה וזחטי');
      await keys(t, [LogicalKeyboardKey.shiftLeft], LogicalKeyboardKey.end);
      expect(await selection.selectedText(), _text);
      await keys(t, [LogicalKeyboardKey.shiftLeft], LogicalKeyboardKey.home);
      expect(selection.hasSelection, isFalse);
    },
  );

  testWidgets('Ctrl+A selects the stream that was clicked, else the page', (
    t,
  ) async {
    final (pager, point) = await open(t, _Host());
    final selection = pager.selection;
    await t.tapAt(point(3), kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 400));
    await keys(t, [LogicalKeyboardKey.controlLeft], LogicalKeyboardKey.keyA);
    expect(await selection.selectedText(), _text);
    expect(selection.stream, isNotNull);
    expect(selection.selectedPage, isNull);
  });

  testWidgets('Ctrl+A after turning the page selects the current page', (
    t,
  ) async {
    final (pager, point) = await open(t, _Host());
    await t.tapAt(point(3), kind: PointerDeviceKind.mouse);
    await t.pump();
    pager.context.read<TalmudDafBloc>().add(const TalmudDafPageRequested(2));
    await settle(t);
    await keys(t, [LogicalKeyboardKey.controlLeft], LogicalKeyboardKey.keyA);
    expect(pager.selection.selectedPage, 2);
  });

  testWidgets('Ctrl+A without a click selects the whole page', (t) async {
    final (pager, _) = await open(t, _Host());
    final selection = pager.selection;
    await t.tapAt(const Offset(5, 5), kind: PointerDeviceKind.mouse);
    await t.pump();
    await keys(t, [LogicalKeyboardKey.controlLeft], LogicalKeyboardKey.keyA);
    expect(selection.selectedPage, isNotNull);
    expect(selection.stream, isNull);
    expect(await selection.selectedText(), _text);
  });

  testWidgets('each page carries its tractate and daf as the semantics label', (
    t,
  ) async {
    await open(t, _Host());
    final labels = t
        .widgetList<DafSelectablePage>(find.byType(DafSelectablePage))
        .map((p) => p.semanticsLabel);
    expect(labels, contains('ברכות, דף ב עמוד ב'));
  });

  testWidgets('the tractate map label wins over the stem', (t) async {
    await open(
      t,
      _Host(),
      pageLabel: (ref) => ref.page == 'ב-ב' ? 'דף ב:' : null,
    );
    final labels = t
        .widgetList<DafSelectablePage>(find.byType(DafSelectablePage))
        .map((p) => p.semanticsLabel);
    expect(labels, contains('ברכות, דף ב:'));
  });

  /// מקשים שהתצוגה לא טיפלה בהם ממשיכים לקיצורים הגלובליים.
  List<LogicalKeyboardKey> unhandledKeys() {
    final seen = <LogicalKeyboardKey>[];
    KeyEventResult handler(KeyEvent e) {
      if (e is KeyDownEvent) seen.add(e.logicalKey);
      return KeyEventResult.ignored;
    }

    FocusManager.instance.addLateKeyEventHandler(handler);
    addTearDown(() => FocusManager.instance.removeLateKeyEventHandler(handler));
    return seen;
  }

  Future<void> doubleClick(WidgetTester t, Offset at) async {
    await t.tapAt(at, kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(at, kind: PointerDeviceKind.mouse);
    await settle(t);
  }

  testWidgets('shortcuts with extra modifiers pass through to the app', (
    t,
  ) async {
    final host = _Host();
    final (pager, point) = await open(t, host);
    final selection = pager.selection;
    await doubleClick(t, point(1));
    final seen = unhandledKeys();
    const ctrlShift = [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
    ];
    await keys(t, ctrlShift, LogicalKeyboardKey.keyA);
    await keys(t, ctrlShift, LogicalKeyboardKey.keyC);
    await keys(t, ctrlShift, LogicalKeyboardKey.keyP);
    expect(selection.selectedPage, isNull);
    expect(await selection.selectedText(), 'אבגדה');
    expect(host.copies, 0);
    expect(
      seen,
      containsAll([
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyP,
      ]),
    );
  });

  testWidgets('arrows map like the regular reader, with exact modifiers', (
    t,
  ) async {
    final (pager, point) = await open(t, _Host());
    final selection = pager.selection;
    await doubleClick(t, point(1));
    final seen = unhandledKeys();
    // Alt+Shift אינו מקש בחירה ב-Windows/Linux.
    await keys(t, [
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
    ], LogicalKeyboardKey.arrowLeft);
    expect(await selection.selectedText(), 'אבגדה');
    expect(seen, contains(LogicalKeyboardKey.arrowLeft));
    // Ctrl+חץ בלי Shift מכווץ ומזיז מילה, כמו בקורא הרגיל.
    await keys(t, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.arrowLeft);
    expect(selection.hasSelection, isFalse);
    // מסוף "אבגדה" לסוף המילה הבאה "וזחטי", לא תו אחד.
    expect(selection.end?.offset, 11);
    expect(seen.where((k) => k == LogicalKeyboardKey.arrowLeft), hasLength(1));
  });

  testWidgets('a held Ctrl+C copies once', (t) async {
    final host = _Host();
    final (_, point) = await open(t, host);
    await doubleClick(t, point(1));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyC);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(host.copies, 1);
  });

  testWidgets('double click on a selection selects the clicked word', (
    t,
  ) async {
    final (pager, point) = await open(t, _Host());
    for (var i = 0; i < 3; i++) {
      await t.tapAt(point(8), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pump(const Duration(milliseconds: 600));
    expect(await pager.selection.selectedText(), _text);
    await doubleClick(t, point(8));
    expect(await pager.selection.selectedText(), 'וזחטי');
  });

  testWidgets('on mac, Cmd+Shift arrows extend to the line and stream edge', (
    t,
  ) async {
    final (pager, point) = await open(t, _Host());
    final selection = pager.selection;
    await doubleClick(t, point(1));
    const cmdShift = [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.shiftLeft,
    ];
    await keys(t, cmdShift, LogicalKeyboardKey.arrowLeft);
    expect(await selection.selectedText(), _text);
    await keys(t, cmdShift, LogicalKeyboardKey.arrowUp);
    expect(selection.hasSelection, isFalse);
    await keys(t, cmdShift, LogicalKeyboardKey.arrowDown);
    expect(await selection.selectedText(), _text);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
