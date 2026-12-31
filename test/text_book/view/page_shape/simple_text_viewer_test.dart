import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/personal_notes/utils/create_personal_note.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/page_shape/utils/commentary_anchor_links.dart';
import 'package:otzaria/text_book/utils/reader_build_policy.dart';
import 'package:otzaria/text_book/utils/reading_segments.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/view/widgets/book_source_banner.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/text_book/view/selection/selection_persistence.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../../helpers/key_chords.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  testWidgets('PageUp ו־PageDown עוברים מסך פיזי בתוך פסקה ארוכה', (
    tester,
  ) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: [
        '${'מילה ' * 1500}סוף הפסקה',
        for (var i = 1; i < 40; i++) 'שורה $i',
      ],
      lineScroll: lines,
    );
    final position = lines.itemController.scrollController!.position;
    final before = position.pixels;
    final page = position.viewportDimension * 0.8;
    final focus = tester
        .widget<Focus>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Focus &&
                widget.focusNode?.debugLabel == 'PageShapeContentFocus',
          ),
        )
        .focusNode!;
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(position.pixels - before, closeTo(page, 0.1));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(before, 0.1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('חיצים בצורת הדף גוללים חלק בתוך פסקה ארוכה (issue #6441)', (
    tester,
  ) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: [
        '${'מילה ' * 1500}סוף הפסקה',
        for (var i = 1; i < 40; i++) 'שורה $i',
      ],
      lineScroll: lines,
    );
    final position = lines.itemController.scrollController!.position;
    final before = position.pixels;
    final focus = tester
        .widget<Focus>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Focus &&
                widget.focusNode?.debugLabel == 'PageShapeContentFocus',
          ),
        )
        .focusNode!;
    focus.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(position.pixels - before, closeTo(100, 1.0));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(before, 1.0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('חצי ימין/שמאל בצורת הדף מפעילים ניווט קטע כמו בתצוגה המשולבת '
      '(issue #7184)', (tester) async {
    final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
    addTearDown(tab.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: [for (var i = 0; i < 40; i++) 'שורה $i'],
      lineScroll: tab.lines,
      tab: tab,
    );
    final focus = tester
        .widget<Focus>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Focus &&
                widget.focusNode?.debugLabel == 'PageShapeContentFocus',
          ),
        )
        .focusNode!;
    focus.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(tab.navNextSegmentNotifier.value, 1);
    expect(tab.navPreviousSegmentNotifier.value, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(tab.navPreviousSegmentNotifier.value, 1);
    expect(tab.navNextSegmentNotifier.value, 1);

    // Shift+חץ נשאר להרחבת הבחירה.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(tab.navNextSegmentNotifier.value, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'רווח עם Ctrl, Alt או Meta שייך לקיצורים; Shift+רווח מדפדף אחורה',
    (
      tester,
    ) async {
      final lines = LineScrollController();
      addTearDown(lines.dispose);
      await _pumpMarkedViewer(
        tester,
        lines: [for (var i = 0; i < 500; i++) 'שורה $i'],
        lineScroll: lines,
      );
      final link = lines.scrollToLine(200);
      await tester.pumpAndSettle();
      await link;
      final start = lines.captureAnchor()!.line;

      for (final modifier in const [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        final reason = '${modifier.debugName}';
        expect(
          await tester.sendKeyChord(LogicalKeyboardKey.space, [modifier]),
          isFalse,
          reason: reason,
        );
        await tester.pumpAndSettle();
        expect(lines.captureAnchor()!.line, start, reason: reason);
      }

      await tester.sendKeyChord(LogicalKeyboardKey.space, const [
        LogicalKeyboardKey.shiftLeft,
      ]);
      await tester.pumpAndSettle();
      expect(lines.captureAnchor()!.line, lessThan(start));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('רווח אחרי החזקת חץ ממשיך מהמיקום הנראה ושומר חזרה אחת', (
    tester,
  ) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    final bloc = await _pumpMarkedViewer(
      tester,
      lines: [for (var i = 0; i < 500; i++) 'שורה $i'],
      lineScroll: lines,
    );
    final link = lines.scrollToLine(200);
    await tester.pumpAndSettle();
    await link;
    final beforeArrow = lines.captureAnchor()!.line;
    bloc.setVisibleSelectionForTest(beforeArrow);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 17));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final afterArrow = lines.captureAnchor()!.line;
    expect(afterArrow, greaterThan(beforeArrow + 20));

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, greaterThan(afterArrow));

    Future<int> back() async {
      final navigation = lines.goBack();
      await tester.pumpAndSettle();
      await navigation;
      return lines.captureAnchor()!.line;
    }

    expect(await back(), afterArrow);
    expect(await back(), beforeArrow);
    await tester.pumpWidget(const SizedBox());
  });

  for (final startsOutsideReader in [false, true]) {
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.pageDown,
    ]) {
      testWidgets('החזקת ${key.debugName} אחרי קישור היא נקודת חזרה אחת '
          '${startsOutsideReader ? '(התחילה מחוץ לקורא)' : ''} (issue #3909)', (
        tester,
      ) async {
        final lines = LineScrollController();
        addTearDown(lines.dispose);
        await _pumpMarkedViewer(
          tester,
          lines: [for (var i = 0; i < 1000; i++) 'שורה $i'],
          lineScroll: lines,
        );
        final beforeLink = lines.captureAnchor()!.line;
        // כך מנווט קישור בתוך הספר.
        final link = lines.scrollToLine(200);
        await tester.pumpAndSettle();
        await link;
        if (startsOutsideReader) {
          unawaited(
            showDialog<void>(
              context: tester.element(find.byType(Scaffold).first),
              builder: (_) =>
                  const AlertDialog(content: TextField(autofocus: true)),
            ),
          );
          await tester.pumpAndSettle();
          await tester.sendKeyDownEvent(key);
          Navigator.of(tester.element(find.byType(TextField))).pop();
          await tester.pumpAndSettle();
        }
        tester
            .widget<Focus>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is Focus &&
                    widget.focusNode?.debugLabel == 'PageShapeContentFocus',
              ),
            )
            .focusNode!
            .requestFocus();
        await tester.pump();

        // חזרת מקלדת של Windows: כ-30 בשנייה, שני פריימים בין חזרה לחזרה.
        if (!startsOutsideReader) await tester.sendKeyDownEvent(key);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 17));
          await tester.sendKeyRepeatEvent(key);
        }
        await tester.sendKeyUpEvent(key);
        await tester.pumpAndSettle();
        expect(lines.captureAnchor()!.line, greaterThan(200));

        Future<int> back() async {
          final navigation = lines.goBack();
          await tester.pumpAndSettle();
          await navigation;
          return lines.captureAnchor()!.line;
        }

        expect(await back(), 200);
        expect(await back(), beforeLink);
        expect(lines.history.value.back, isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('פתיחה בתוך פסקה ארוכה מציירת את העוגן המדויק מיד', (
    tester,
  ) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await lines.jumpToLine(0, intraLineFraction: 0.7, alignment: 0.2);
    await _pumpMarkedViewer(
      tester,
      lines: ['${'מילה ' * 1500}סוף הפסקה', 'המשך הספר'],
      lineScroll: lines,
      protection: BookProtection(bannerText: 'קרדיט למקור הספר ' * 80),
      settle: false,
    );
    final sliver = tester.renderObject<RenderSliverMultiBoxAdaptor>(
      find.byType(SuperSliverList).first,
    );
    final child = sliver.firstChild!;
    final extent = lines.itemBoxes.lineExtent(0, 0)!;
    expect(extent.top, greaterThan(0));
    final viewport =
        lines.itemController.scrollController!.position.viewportDimension;
    expect(
      child.localToGlobal(Offset.zero).dy +
          child.size.height * (extent.top + 0.7 * (extent.bottom - extent.top)),
      closeTo(viewport * 0.2, 0.1),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('עוגן מפורש בראש הטקסט מדלג על הבאנר כבר בפריים הראשון', (
    tester,
  ) async {
    final lines = LineScrollController(
      initialAnchor: const ReadingAnchor(line: 0, alignment: 0),
    );
    addTearDown(lines.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: ['${'מילה ' * 1500}סוף הפסקה', 'המשך הספר'],
      lineScroll: lines,
      protection: BookProtection(bannerText: 'קרדיט למקור הספר ' * 80),
      settle: false,
    );
    final box = lines.itemBoxes.boxForItem(0)!;
    final extent = lines.itemBoxes.lineExtent(0, 0)!;
    expect(extent.top, greaterThan(0));
    expect(
      box.localToGlobal(Offset.zero).dy + box.size.height * extent.top,
      closeTo(0, 0.1),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('תחילת ספר מציגה את באנר הקרדיט לפני הטקסט', (tester) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: const ['שורת המקור הראשונה', 'המשך הספר'],
      lineScroll: lines,
      protection: BookProtection(bannerText: 'קרדיט למקור הספר ' * 80),
      settle: false,
    );
    expect(
      tester.getTopLeft(find.byType(BookSourceBanner)).dy,
      greaterThanOrEqualTo(0),
    );
    expect(
      tester
          .widget<ScrollablePositionedList>(
            find.byType(ScrollablePositionedList),
          )
          .initialTargetRectResolver,
      isNull,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('רווח על כפתור קרדיט המקור מרחיב אותו בלי לגלול', (
    tester,
  ) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: [for (var i = 0; i < 100; i++) 'שורה $i'],
      lineScroll: lines,
      protection: BookProtection(
        bannerText: 'קרדיט למקור הספר\n${'תנאי הרישיון ' * 80}',
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final position = lines.itemController.scrollController!.position;
    final before = position.pixels;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('הסתר פרטים').hitTestable(), findsOneWidget);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('הסתר פרטים').hitTestable(), findsOneWidget);
    expect(position.pixels, before);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('הצג פרטים').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('החלפת ספר באותו State מנתקת את הבקר הישן ונפתחת בעוגן החדש', (
    tester,
  ) async {
    final first = TextBookTab(book: TextBook(title: 'ספר ראשון'), index: 0);
    final second = TextBookTab(
      book: TextBook(title: 'ספר שני'),
      index: 7,
      initialReadingAnchor: const ReadingAnchor(
        line: 7,
        intraLineFraction: 0.4,
        alignment: 0.3,
      ),
    );
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await _pumpMarkedViewer(
      tester,
      lines: [for (var i = 0; i < 40; i++) 'ספר ראשון שורה $i'],
      lineScroll: first.lines,
      tab: first,
    );
    final state = tester.state(find.byType(SimpleTextViewer));
    expect(first.lines.isAttached, isTrue);
    await _pumpMarkedViewer(
      tester,
      lines: [
        for (var i = 0; i < 40; i++)
          i == 7 ? 'מילה ' * 1500 : 'ספר שני שורה $i',
      ],
      lineScroll: second.lines,
      tab: second,
      settle: false,
    );
    expect(tester.state(find.byType(SimpleTextViewer)), same(state));
    expect(first.lines.isAttached, isFalse);
    expect(second.lines.isAttached, isTrue);
    final target = second.lines.itemBoxes.boxForItem(7)!;
    final extent = second.lines.itemBoxes.lineExtent(7, 7)!;
    final viewport = second
        .lines
        .itemController
        .scrollController!
        .position
        .viewportDimension;
    expect(
      target.localToGlobal(Offset.zero).dy +
          target.size.height *
              (extent.top + 0.4 * (extent.bottom - extent.top)),
      closeTo(viewport * 0.3, 0.1),
    );
    await tester.pumpAndSettle();
    await first.lines.jumpToLine(12);
    expect(first.lines.hasPendingTarget, isTrue);
    expect(second.lines.position.value!.topLine, 7);
    await tester.pumpWidget(const SizedBox());
    await second.lines.jumpToLine(15);
    expect(second.lines.hasPendingTarget, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('מעבר לקריאה רציפה משמר עוגן פנימי כבר בפריים הראשון', (
    tester,
  ) async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    await lines.jumpToLine(50, intraLineFraction: 0.6);
    final bloc = await _pumpMarkedViewer(
      tester,
      lines: [for (var i = 0; i < 1000; i++) 'שורה $i ${'מילה ' * 12}'],
      lineScroll: lines,
    );
    final before = lines.captureAnchor()!;
    expect(before.line, 50);
    expect(before.intraLineFraction, greaterThan(0));
    bloc.setContinuousForTest(true);
    await tester.pump(Duration.zero);
    final segments = readingSegmentsOf(bloc.state as TextBookLoaded);
    final item = segments.layout.itemForLine(before.line);
    final box = lines.itemBoxes.boxForItem(item)!;
    final extent = lines.itemBoxes.lineExtent(item, before.line)!;
    final point =
        box.localToGlobal(Offset.zero).dy +
        box.size.height *
            (extent.top +
                before.intraLineFraction * (extent.bottom - extent.top));
    final viewport =
        lines.itemController.scrollController!.position.viewportDimension;
    expect(point, closeTo(viewport * before.alignment, 0.1));
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, 50);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final action in ['navigate', 'tap', 'hover', 'numberedHover']) {
    testWidgets('החלפת Bloc בלבד משתמשת בספר החדש action=$action', (
      tester,
    ) async {
      final navigate = action == 'navigate';
      final hover = action == 'hover';
      final numberedHover = action == 'numberedHover';
      addTearDown(LinkPreviewOverlay.dismiss);
      final noteGate = Completer<void>();
      final noteLink = Link(
        heRef: 'הערות על ספר לפני החלפה, א',
        index1: 1,
        path2: 'הערות על ספר לפני החלפה',
        index2: 1,
        connectionType: 'commentary',
      );
      if (numberedHover) {
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: const {},
          providers: [_GatedContentProvider(noteGate, '(9) ההערה הישנה')],
        );
        addTearDown(LibraryProviderManager.instance.resetForTesting);
      }
      final lines = LineScrollController();
      addTearDown(lines.dispose);
      final oldSuffix = hover
          ? '<sup class="footnote-marker">א</sup><i class="footnote">הערה ישנה</i>'
          : numberedHover
          ? ' (9)'
          : '';
      final newSuffix = hover
          ? '<sup class="footnote-marker">א</sup><i class="footnote">הערה חדשה</i>'
          : '';
      final firstContent = [
        for (var i = 0; i < (navigate ? 20 : 500); i++)
          'ישן שורה $i${i == 0 ? oldSuffix : ''}',
      ];
      final secondContent = [
        for (var i = 0; i < 500; i++) 'חדש שורה $i${i == 0 ? newSuffix : ''}',
      ];
      final first = _RecordingTextBookBloc(
        _loadedState().copyWith(
          content: firstContent,
          clearSelectedIndex: true,
          links: [if (numberedHover) noteLink],
          linksByLine: {
            if (numberedHover) 1: [noteLink],
          },
        ),
      );
      final second = _RecordingTextBookBloc(
        _loadedState().copyWith(
          content: secondContent,
          clearSelectedIndex: true,
        ),
      );
      addTearDown(first.close);
      addTearDown(second.close);
      Widget view(TextBookBloc bloc, List<String> content) => MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>(
            create: (_) => _TestPersonalNotesBloc(
              const PersonalNotesState.initial(),
            ),
          ),
          BlocProvider<SettingsBloc>(
            create: (_) => StubSettingsBloc(SettingsState.initial()),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: content,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
              lines: lines,
            ),
          ),
        ),
      );
      await tester.pumpWidget(view(first, firstContent));
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(SimpleTextViewer));
      if (numberedHover) {
        tester
            .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
            .firstWhere((text) => text.text.contains('otzaria://note-marker'))
            .onAnchorHover!(
          'otzaria://note-marker?line=0&num=9',
          const Offset(100, 100),
        );
        await tester.pump(const Duration(milliseconds: 300));
      } else if (hover) {
        tester
            .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
            .firstWhere((text) => text.text.contains('otzaria://book-note'))
            .onAnchorHover!(
          'otzaria://book-note?line=0&note=0',
          const Offset(100, 100),
        );
        await tester.pump(const Duration(milliseconds: 100));
      } else if (!navigate) {
        await tester.tapAt(_wordBox(tester, 'ישן שורה 0').center);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpWidget(view(second, secondContent));
      expect(tester.state(find.byType(SimpleTextViewer)), same(state));
      if (navigate) {
        final navigation = lines.jumpToLine(400, intraLineFraction: 0.3);
        await tester.pumpAndSettle();
        await navigation;
        expect(lines.position.value!.topLine, 400);
      } else if (numberedHover) {
        noteGate.complete();
        await tester.pumpAndSettle();
        expect(find.byType(LinkHoverPreviewContent), findsNothing);
      } else if (hover) {
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(InlineBookNotePreviewContent), findsNothing);
      } else {
        await tester.pump(const Duration(milliseconds: 350));
        expect(second.events.whereType<UpdateSelectedIndex>(), isEmpty);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('קישור בתיבת ההערות המרחפת מנווט בתוך הספר (issue #2956)', (
    tester,
  ) async {
    addTearDown(LinkPreviewOverlay.dismiss);
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    final content = [for (var i = 1; i <= 40; i++) 'שורה $i'];
    final note = _note().copyWith(
      content: r'[{"insert":"עיין שורה 30","attributes":{"link":"otzaria://book?bookId=ספר בדיקה&line=30"}},{"insert":"\n"}]',
      contentFormat: PersonalNoteContentFormat.quillDelta,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(
              value: _TestTextBookBloc(
                _loadedState().copyWith(content: content),
              ),
            ),
            BlocProvider<PersonalNotesBloc>.value(
              value: _TestPersonalNotesBloc(
                PersonalNotesState(
                  isLoading: false,
                  bookId: 'ספר בדיקה',
                  locatedNotes: [note],
                  missingNotes: const [],
                  errorMessage: null,
                  filteredLocatedNotes: [note],
                  filteredMissingNotes: const [],
                ),
              ),
            ),
            BlocProvider<SettingsBloc>.value(
              value: StubSettingsBloc(SettingsState.initial()),
            ),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: content,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
              lines: lines,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final position = lines.itemController.scrollController!.position;
    expect(position.pixels, 0);

    tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((w) => w.onAnchorHover != null)
        .onAnchorHover!('otzaria://note?line=0', const Offset(400, 100));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, 'עיין שורה 30'));
    await tester.pumpAndSettle();

    expect(position.pixels, greaterThan(0));
  });

  testWidgets('סימון הערה inline מוזרק לטקסט ולחיצתו פותחת את טאב ההערות', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(
      _loadedState().copyWith(
        book: TextBook(title: 'ספר בדיקה', categoryId: 9),
      ),
    );
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [_note()],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: [_note()],
        filteredMissingNotes: const [],
        searchQuery: 'חיפוש קודם',
        showOnlyVisible: true,
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    int? openedTab;

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: const ['שורה א'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
              onOpenSidebarTab: (tabIndex) => openedTab = tabIndex,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(
      personalNotesBloc.receivedEvents.whereType<LoadPersonalNotes>().single,
      const LoadPersonalNotes('ספר בדיקה', categoryId: 9),
    );
    personalNotesBloc.receivedEvents.clear();

    // הסימון מוזרק כקישור inline בטקסט הראשי (otzaria://note?line=0).
    final mainText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((w) => w.onNoteTap != null);
    expect(mainText.text.contains('otzaria://note?line=0'), isTrue);

    // לחיצה על הסימון (דרך ה-callback) פותחת את טאב ההערות הפנימי.
    mainText.onNoteTap!(0);
    await tester.pumpAndSettle();

    expect(openedTab, kNotesTabIndex);
    expect(personalNotesBloc.receivedEvents, [
      const ToggleShowOnlyVisible(),
      const UpdateSearchQuery(''),
      const LoadPersonalNotes('ספר בדיקה', categoryId: 9),
      const RequestExpandNotesForLine(1),
    ]);
  });

  testWidgets('תיבת הערה מרחפת נסגרת כשקישור בה פותח טאב אחר (issue #2957)', (
    tester,
  ) async {
    addTearDown(LinkPreviewOverlay.dismiss);
    final tabs = PageController();
    addTearDown(tabs.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(
              value: _TestTextBookBloc(_loadedState()),
            ),
            BlocProvider<PersonalNotesBloc>.value(
              value: _TestPersonalNotesBloc(
                PersonalNotesState(
                  isLoading: false,
                  bookId: 'ספר בדיקה',
                  locatedNotes: [_note()],
                  missingNotes: const [],
                  errorMessage: null,
                  filteredLocatedNotes: [_note()],
                  filteredMissingNotes: const [],
                ),
              ),
            ),
            BlocProvider<SettingsBloc>.value(
              value: StubSettingsBloc(SettingsState.initial()),
            ),
          ],
          // כמו מסך העיון: כל טאב הוא עמוד PageView שנשמר חי ברקע.
          child: Scaffold(
            body: PageView(
              controller: tabs,
              children: [
                KeepAlivePage(
                  child: SimpleTextViewer(
                    content: const ['שורה א'],
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: true,
                  ),
                ),
                const KeepAlivePage(child: Text('הספר שנפתח מהקישור')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((w) => w.onAnchorHover != null)
        .onAnchorHover!('otzaria://note?line=0', const Offset(400, 100));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('תוכן'), findsOneWidget);

    // הלחיצה על הקישור שבתיבה מקבעת אותה, והקישור פותח את הספר בטאב אחר.
    await tester.tap(find.text('תוכן'));
    await tester.pump();
    tabs.jumpToPage(1);
    await tester.pump();
    await tester.pump();

    expect(find.text('תוכן'), findsNothing);
  });

  testWidgets('כניסה חוזרת לעוגן בצורת הדף אינה בונה פופאפ מחדש', (
    tester,
  ) async {
    final pointLink = Link(
      heRef: 'מפרש א, א',
      index1: 1,
      path2: 'מפרש א',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 0,
      anchorLabel: 'א',
    );
    final rangeLink = Link(
      heRef: 'מקור א, א',
      index1: 1,
      path2: 'מקור א',
      index2: 1,
      connectionType: 'linker',
      anchorStart: 2,
      anchorEnd: 5,
    );
    final loadedState = _loadedState().copyWith(
      links: [pointLink, rangeLink],
      linksByLine: {
        1: [pointLink, rangeLink],
      },
    );
    final textBookBloc = _TestTextBookBloc(loadedState);
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(LinkPreviewOverlay.dismiss);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: const ['abcdef'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final smartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.onAnchorHover != null);
    expect(smartText.text, contains('otzaria://anchor?ref=0_0'));
    expect(smartText.text, contains('otzaria://anchor?ref=0_1&range=1'));

    smartText.onAnchorHover!(
      'otzaria://anchor?ref=0_0',
      const Offset(100, 100),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
    final firstPreview = tester.element(find.byType(LinkHoverPreviewContent));

    await tester.pump();
    final activeSmartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.text.contains('link-anchor-active'));
    activeSmartText.onAnchorHoverExit!('otzaria://anchor?ref=0_0');
    activeSmartText.onAnchorHover!(
      'otzaria://anchor?ref=0_0',
      const Offset(100, 100),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.element(find.byType(LinkHoverPreviewContent)),
      same(firstPreview),
    );

    LinkPreviewOverlay.dismiss();
    smartText.onAnchorHover!(
      'otzaria://anchor?ref=0_1&range=1',
      const Offset(120, 100),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
  });

  testWidgets('עמודת מפרש עם anchorLinksByLine מזריקה סמני מפרש-על עם פופאפ', (
    tester,
  ) async {
    // עוגן של שער הציון בתוך שורת המשנה ברורה (issue #1069) — הקישורים
    // שייכים לספר המפרש עצמו, לא ל-state של הספר הראשי.
    final superLink = Link(
      heRef: 'שער הציון, לב, ה',
      index1: 1,
      path2: 'שער הציון',
      index2: 1,
      connectionType: 'SUPER_COMMENTARY',
      anchorStart: 3,
      anchorLabel: 'ה',
    );
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(LinkPreviewOverlay.dismiss);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: const ['שורת משנה ברורה'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: false,
              bookTitle: 'משנה ברורה',
              anchorLinksByLine: {
                1: [superLink],
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final smartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.onAnchorHover != null);
    expect(smartText.text, contains('otzaria://anchor?ref=0_0'));
    expect(smartText.text, contains('(ה)'));

    smartText.onAnchorHover!(
      'otzaria://anchor?ref=0_0',
      const Offset(100, 100),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
  });

  testWidgets('עמודת מפרש: ציטוט לינקר מקישורי הטווח של המפרש צבוע, מרחף '
      'ונפתח בלחיצה (issue #2530)', (tester) async {
    // קישורי הטווח של ספר המפרש כפי שהמסד מחזירם — מסוננים וממוזגים כמו בטור.
    final rangeLinks = [
      Link(
        heRef: 'בראשית, א, א',
        index1: 1,
        path2: 'בראשית',
        index2: 1,
        connectionType: 'LINKER',
        anchorStart: 0,
        anchorEnd: 4,
      ),
      Link(
        heRef: 'שולחן ערוך, א',
        index1: 1,
        path2: 'שולחן ערוך',
        index2: 1,
        connectionType: 'REFERENCE',
        anchorStart: 5,
      ),
    ];
    final opened = <OpenedTab>[];
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(LinkPreviewOverlay.dismiss);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: const ['שורת מפרש'],
              fontSize: 18,
              openBookCallback: opened.add,
              isMainText: false,
              bookTitle: 'מפרש בדיקה',
              anchorLinksByLine: mergeAnchorLinksByLine(
                const {},
                filterCommentaryAnchorLinks(rangeLinks),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const url = 'otzaria://anchor?ref=0_0&range=1';
    final smartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.onAnchorHover != null);
    expect(smartText.text, contains('class="link-anchor-range" href="$url"'));

    smartText.onAnchorHover!(url, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinkHoverPreviewContent), findsOneWidget);

    smartText.onAnchorTap!(url);
    await tester.pumpAndSettle();
    expect(opened.map((tab) => (tab as TextBookTab).book.title), ['בראשית']);
  });

  testWidgets(
    'לחיצה כפולה בעמודת מפרש פותחת את הקטע כשהוא נבחר (issue #8412)',
    (
      tester,
    ) async {
      final opened = <OpenedTab>[];
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        const PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SimpleTextViewer(
                content: const ['שורה ראשונה', 'שורה שנייה', 'שורה שלישית'],
                fontSize: 18,
                openBookCallback: opened.add,
                isMainText: false,
                bookTitle: 'מפרש בדיקה',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final line = find.textContaining('שורה שנייה', findRichText: true).first;
      await tester.tap(line);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(line);
      await tester.pumpAndSettle();

      final tab = opened.single as TextBookTab;
      expect(tab.book.title, 'מפרש בדיקה');
      expect(tab.linkSelectedLine, isNotNull);
      expect(tab.linkSelectedLine, tab.index);
    },
  );

  // הסמן בתוך התצוגה המקדימה כשעמודת המפרש יוצאת מהעץ (החלפת מפרש).
  testWidgets('כותרת התצוגה המקדימה בעמודת מפרש אחרי שהעמודה הוסרה', (
    tester,
  ) async {
    final superLink = Link(
      heRef: 'שער הציון, לב, ה',
      index1: 1,
      path2: 'שער הציון',
      index2: 1,
      connectionType: 'SUPER_COMMENTARY',
      anchorStart: 3,
      anchorLabel: 'ה',
    );
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(LinkPreviewOverlay.dismiss);
    Widget app(Widget home) => MultiBlocProvider(
      providers: [
        BlocProvider<TextBookBloc>.value(value: textBookBloc),
        BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
      ],
      child: MaterialApp(home: Scaffold(body: home)),
    );
    await tester.pumpWidget(
      app(
        SimpleTextViewer(
          content: const ['שורת משנה ברורה'],
          fontSize: 18,
          openBookCallback: (_) {},
          isMainText: false,
          bookTitle: 'משנה ברורה',
          anchorLinksByLine: {
            1: [superLink],
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.onAnchorHover != null)
        .onAnchorHover!('otzaria://anchor?ref=0_0', const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(app(const SizedBox()));
    expect(find.byType(SimpleTextViewer), findsNothing);

    await tester.tap(find.byIcon(FluentIcons.open_24_regular));
    await tester.pumpAndSettle();
    expect(find.byType(LinkHoverPreviewContent), findsNothing);
  });

  testWidgets('עמודת מפרש בלי anchorLinksByLine נשארת ללא סמנים', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: const ['שורת מפרש רגילה'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: false,
              bookTitle: 'מפרש רגיל',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final smartTexts = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .toList();
    expect(smartTexts, isNotEmpty);
    for (final widget in smartTexts) {
      expect(widget.onAnchorHover, isNull);
      expect(widget.text, isNot(contains('otzaria://anchor')));
    }
  });

  group('ריחוף על סמן-מספר', () {
    tearDown(() {
      LinkPreviewOverlay.dismiss();
      LibraryProviderManager.instance.resetForTesting();
    });

    /// מרימה את התצוגה עם סמן "(9)" בשורה וספר "הערות" מקושר, ומחזירה את
    /// ה-SmartTextWidget של הטקסט הראשי יחד עם השער שמעכב את טעינת ההערה.
    Future<({SmartTextWidget text, Completer<void> gate})> pumpMarkerViewer(
      WidgetTester tester, {
      required String notesTitle,
    }) async {
      final gate = Completer<void>();
      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: const {},
        providers: [_GatedContentProvider(gate, '(9) ההערה התשיעית')],
      );
      final noteLink = Link(
        heRef: '$notesTitle, א',
        index1: 1,
        path2: notesTitle,
        index2: 1,
        connectionType: 'commentary',
      );
      const line = 'שורה א (9) המשך';
      final loadedState = _loadedState().copyWith(
        content: const [line],
        links: [noteLink],
        linksByLine: {
          1: [noteLink],
        },
      );

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(
              value: _TestTextBookBloc(loadedState),
            ),
            BlocProvider<PersonalNotesBloc>.value(
              value: _TestPersonalNotesBloc(
                const PersonalNotesState(
                  isLoading: false,
                  bookId: 'ספר בדיקה',
                  locatedNotes: [],
                  missingNotes: [],
                  errorMessage: null,
                  filteredLocatedNotes: [],
                  filteredMissingNotes: [],
                ),
              ),
            ),
            BlocProvider<SettingsBloc>.value(
              value: StubSettingsBloc(SettingsState.initial()),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SimpleTextViewer(
                content: const [line],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final smartText = tester
          .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
          .firstWhere((widget) => widget.onAnchorHover != null);
      expect(smartText.text, contains('otzaria://note-marker?line=0&num=9'));
      return (text: smartText, gate: gate);
    }

    testWidgets('ריחוף מתמשך מציג את ההערה שמספרה תואם', (tester) async {
      final harness = await pumpMarkerViewer(tester, notesTitle: 'הערות על א');

      harness.text.onAnchorHover!(
        'otzaria://note-marker?line=0&num=9',
        const Offset(100, 100),
      );
      await tester.pump(const Duration(milliseconds: 300));
      harness.gate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
    });

    testWidgets('יציאת הסמן בזמן טעינת ההערה אינה מציגה חלונית', (
      tester,
    ) async {
      final harness = await pumpMarkerViewer(tester, notesTitle: 'הערות על ב');
      const url = 'otzaria://note-marker?line=0&num=9';

      harness.text.onAnchorHover!(url, const Offset(100, 100));
      // ה-Timer פג והטעינה יצאה לדרך — ביטולו לבדו לא יעצור אותה.
      await tester.pump(const Duration(milliseconds: 300));
      harness.text.onAnchorHoverExit!(url);
      harness.gate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(LinkHoverPreviewContent), findsNothing);
    });
  });

  testWidgets('מהדורה חלופית אינה מזריקה עוגני-מילה לגוף הטקסט', (
    tester,
  ) async {
    final pointLink = Link(
      heRef: 'מפרש א, א',
      index1: 1,
      path2: 'מפרש א',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 0,
      anchorLabel: 'א',
    );
    final loadedState = _loadedState().copyWith(
      book: TextBook(title: 'ספר בדיקה', versionTitle: 'מהדורה חלופית'),
      links: [pointLink],
      linksByLine: {
        1: [pointLink],
      },
    );
    final textBookBloc = _TestTextBookBloc(loadedState);
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: const ['abcdef'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final texts = tester.widgetList<SmartTextWidget>(
      find.byType(SmartTextWidget),
    );
    expect(texts, isNotEmpty);
    expect(
      texts.every((w) => !w.text.contains('otzaria://anchor')),
      isTrue,
    );
  });

  testWidgets('בצורת הדף ריחוף על Linker מסוג start/end מציג פופאפ', (
    tester,
  ) async {
    final inlineLink = Link(
      heRef: 'מקור א, א',
      index1: 1,
      path2: 'מקור א',
      index2: 1,
      connectionType: 'linker',
      start: 0,
      end: 6,
    );
    final textBookBloc = _TestTextBookBloc(
      _loadedState().copyWith(
        links: [inlineLink],
        linksByLine: {
          1: [inlineLink],
        },
      ),
    );
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    addTearDown(LinkPreviewOverlay.dismiss);

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SimpleTextViewer(
              content: const ['abcdef'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final smartText = tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.onAnchorHover != null);
    const url =
        'otzaria://inline-link?path=%D7%9E%D7%A7%D7%95%D7%A8%20%D7%90&index=1&ref=%D7%9E%D7%A7%D7%95%D7%A8%20%D7%90%2C%20%D7%90';
    expect(smartText.text, contains(url));

    smartText.onAnchorHover!(url, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
  });

  testWidgets('ריחוף על הסרגל בצורת הדף מציג תווית יעד מתוך labelForIndex', (
    tester,
  ) async {
    // תוכן ארוך כדי שהסרגל הפנימי יוצג (יש מה לגלול).
    final content = List<String>.generate(200, (i) => 'שורה $i');
    final textBookBloc = _TestTextBookBloc(
      _loadedState().copyWith(content: content),
    );
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: content,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
              labelForIndex: (index) => 'יעד $index',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // הסרגל יושב בקצה (LTR בבדיקה) ברוחב 12; מרחפים פנימה אליו.
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(400, 300));
    addTearDown(() => gesture.removePointer());
    await tester.pump();
    await gesture.moveTo(const Offset(6, 300));
    await tester.pump();

    expect(find.textContaining('יעד'), findsOneWidget);
  });

  testWidgets(
    'הוספת הערה ממפרש כשחלונית ההערות סגורה פותחת דיאלוג עצמאי',
    (tester) async {
      // רגרסיה: בצורת הדף המפרש חולק את ה-TextBookBloc של הספר הראשי. הוספת הערה
      // ממפרש חייבת להישמר תחת ספר המפרש (דרך דיאלוג עצמאי), ולא לשלוח
      // StartCreatingPersonalNote — שהיה שומר תחת הספר הראשי במספר שורה שגוי.
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: SimpleTextViewer(
                content: const ['שורת מפרש'],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: false, // מפרש — לא הטקסט הראשי
                bookTitle: 'רש"י',
                reportBook: TextBook(title: 'רש"י'),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // פתיחת תפריט ההקשר בלחיצה ימנית על שורת המפרש
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      final regionCenter = tester.getCenter(
        find.byType(AppContextMenuRegion).first,
      );
      await gesture.moveTo(regionCenter);
      await gesture.down(regionCenter);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      final addNoteFinder = find.text('הערה');
      expect(
        addNoteFinder,
        findsOneWidget,
        reason: 'תפריט ההקשר במפרש חייב לכלול את אייקון "הערה"',
      );

      await tester.tap(addNoteFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // נפתח דיאלוג עורך עצמאי לשמירה תחת ספר המפרש
      expect(
        find.byType(PersonalNoteEditorDialog),
        findsOneWidget,
        reason: 'הוספת הערה ממפרש צריכה לפתוח דיאלוג עצמאי',
      );

      // ה-bloc של הספר הראשי לא קיבל StartCreatingPersonalNote
      expect(
        personalNotesBloc.receivedEvents.whereType<StartCreatingPersonalNote>(),
        isEmpty,
        reason: 'הערה על מפרש לא צריכה לעבור דרך הסיידבר של הספר הראשי',
      );

      // ניקוי: סגירת הדיאלוג כדי לא להשאיר טיימרים של העורך פתוחים
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'דיאלוג ההערה ממפרש מכוון לספר המפרש ולשורה הנכונה (bookId + draftLineNumber)',
    (tester) async {
      // מאמת את היעד של השמירה: הדיאלוג חייב לקבל את ה-bookId של המפרש ואת מספר
      // השורה המקומי בתוך תוכן המפרש — אותם ערכים שמועברים גם ל-addNote.
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: SimpleTextViewer(
                // שלוש שורות — נבחר את השנייה כדי לוודא lineNumber=2 ולא 1
                content: const ['שורה ראשונה', 'שורה שנייה', 'שורה שלישית'],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: false,
                bookTitle: 'רש"י',
                reportBook: TextBook(title: 'רש"י'),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      // ה-regions מסודרים לפי סדר השורות; השני (index 1) = שורה שנייה = lineNumber 2
      final regions = find.byType(AppContextMenuRegion);
      expect(regions, findsNWidgets(3));
      final secondLineCenter = tester.getCenter(regions.at(1));
      await gesture.moveTo(secondLineCenter);
      await gesture.down(secondLineCenter);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      await tester.tap(find.text('הערה'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final dialog = tester.widget<PersonalNoteEditorDialog>(
        find.byType(PersonalNoteEditorDialog),
      );
      expect(
        dialog.bookId,
        'רש"י',
        reason: 'הדיאלוג חייב לכוון לספר המפרש, לא לספר הראשי',
      );
      expect(
        dialog.draftLineNumber,
        2,
        reason: 'מספר השורה חייב להתאים לשורה שנבחרה בתוך תוכן המפרש',
      );

      // ניקוי: סגירת הדיאלוג כדי לא להשאיר טיימרים של העורך פתוחים
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
    },
  );

  for (final panelOpen in [false, true]) {
    testWidgets('מפרש משתמש בפאנל הקרוב שפתוח=$panelOpen ומכוון לספר המפרש', (
      tester,
    ) async {
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final notesBloc = _TestPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final targets = <(String, int?, int)>[];
      var outerCalls = 0;
      addTearDown(textBookBloc.close);
      addTearDown(notesBloc.close);
      addTearDown(settingsBloc.close);
      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: _NotesPanelOwner(
                isOpen: true,
                onReveal: (_, _, _) => outerCalls++,
                child: _NotesPanelOwner(
                  isOpen: panelOpen,
                  onReveal: (book, category, line) =>
                      targets.add((book, category, line)),
                  child: SimpleTextViewer(
                    content: const ['שורת מפרש'],
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: false,
                    bookTitle: 'מפרש בדיקה',
                    reportBook: TextBook(title: 'מפרש בדיקה', categoryId: 42),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final region = tester.widget<AppContextMenuRegion>(
        find.byType(AppContextMenuRegion).first,
      );
      final context = tester.element(find.byType(AppContextMenuRegion).first);
      final entries = region.menuBuilder(
        context,
        tester.getCenter(find.byType(AppContextMenuRegion).first),
      );
      entries
          .expand((entry) => entry.iconRowActions ?? const [])
          .singleWhere((action) => action.label == 'הערה')
          .onTap!();
      await tester.pumpAndSettle();
      expect(outerCalls, 0);
      if (panelOpen) {
        expect(targets, [('מפרש בדיקה', 42, 1)]);
        final request = notesBloc.receivedEvents
            .whereType<StartCreatingPersonalNote>()
            .single;
        expect(request.bookId, 'מפרש בדיקה');
        expect(request.lineNumber, 1);
        expect(
          notesBloc.receivedEvents
              .whereType<LoadPersonalNotes>()
              .last
              .categoryId,
          42,
        );
        expect(find.byType(PersonalNoteEditorDialog), findsNothing);
      } else {
        expect(targets, isEmpty);
        expect(
          notesBloc.receivedEvents.whereType<StartCreatingPersonalNote>(),
          isEmpty,
        );
        final dialog = tester.widget<PersonalNoteEditorDialog>(
          find.byType(PersonalNoteEditorDialog),
        );
        expect(dialog.bookId, 'מפרש בדיקה');
        expect(dialog.categoryId, 42);
        expect(dialog.onSave, isNotNull);
        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('מפרש בצורת הדף מציג סימון הערה ופותח אותה בלחיצה', (
    tester,
  ) async {
    String? openedBookId;
    int? openedCategoryId;
    int? openedLine;
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: [],
        missingNotes: [],
        errorMessage: null,
        filteredLocatedNotes: [],
        filteredMissingNotes: [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: const ['שורת מפרש'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: false,
              bookTitle: 'רש"י',
              reportBook: TextBook(title: 'רש"י', categoryId: 9),
              notesRepository: _CommentaryNotesRepository([_note()]),
              onOpenCommentaryPersonalNote: (bookId, categoryId, lineNumber) {
                openedBookId = bookId;
                openedCategoryId = categoryId;
                openedLine = lineNumber;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final smartText = tester.widget<SmartTextWidget>(
      find.byType(SmartTextWidget).first,
    );
    expect(smartText.text, contains('otzaria://note?line=0'));
    expect(smartText.onNoteTap, isNotNull);

    smartText.onNoteTap!(0);
    expect(openedBookId, 'רש"י');
    expect(openedCategoryId, 9);
    expect(openedLine, 1);
    expect(find.text('הערה אישית'), findsNothing);
  });

  test('שומר בחירה אחרונה רק כאשר הטקסט הנבחר אינו ריק', () {
    expect(shouldPersistSelectedText('טקסט נבחר'), isTrue);
    expect(shouldPersistSelectedText('  טקסט עם רווחים  '), isTrue);
    expect(shouldPersistSelectedText(''), isFalse);
    expect(shouldPersistSelectedText('   '), isFalse);
    expect(shouldPersistSelectedText(null), isFalse);
  });

  test('בחירה ריקה לא דורסת את הטקסט האחרון שנשמר', () {
    expect(
      resolvePersistedSelectedText(
        previousSelectedText: 'טקסט קודם',
        latestSelectedText: '',
      ),
      'טקסט קודם',
    );
    expect(
      resolvePersistedSelectedText(
        previousSelectedText: 'טקסט קודם',
        latestSelectedText: null,
      ),
      'טקסט קודם',
    );
    expect(
      resolvePersistedSelectedText(
        previousSelectedText: 'טקסט קודם',
        latestSelectedText: 'טקסט חדש',
      ),
      'טקסט חדש',
    );
  });

  test('ניווט מקלדת בצורת הדף נופל חזרה למיקום הנראה ולא לתחילת הספר', () {
    expect(
      resolvePageShapeNavigationBaseIndex(
        selectedIndex: null,
        liveVisibleIndices: const [48, 49, 50],
        stateVisibleIndices: const [47, 48, 49],
      ),
      48,
    );

    expect(
      resolvePageShapeNavigationBaseIndex(
        selectedIndex: 49,
        liveVisibleIndices: const [48, 49, 50],
        stateVisibleIndices: const [47, 48, 49],
      ),
      49,
    );

    expect(
      resolvePageShapeNavigationBaseIndex(
        selectedIndex: 12,
        liveVisibleIndices: const [48, 49, 50],
        stateVisibleIndices: const [47, 48, 49],
      ),
      48,
    );

    // הקטע הנבחר מתחת לחלון הנראה (השהיית גלילה בלחיצה רציפה על חץ-למטה):
    // ממשיכים מהקצה התחתון ולא קופצים לראש החלון (issue: גלילה בחיצים).
    expect(
      resolvePageShapeNavigationBaseIndex(
        selectedIndex: 51,
        liveVisibleIndices: const [48, 49, 50],
        stateVisibleIndices: const [47, 48, 49],
      ),
      50,
    );
  });

  test('אירועי החזקה של מקש מוכרים לצורך גלילה רציפה', () {
    expect(
      shouldHandlePageShapeNavigationKeyEvent(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowDown,
          logicalKey: LogicalKeyboardKey.arrowDown,
          timeStamp: Duration.zero,
        ),
      ),
      isTrue,
    );
    expect(
      shouldHandlePageShapeNavigationKeyEvent(
        KeyRepeatEvent(
          physicalKey: PhysicalKeyboardKey.arrowDown,
          logicalKey: LogicalKeyboardKey.arrowDown,
          timeStamp: Duration.zero,
        ),
      ),
      isTrue,
    );
    expect(
      shouldHandlePageShapeNavigationKeyEvent(
        KeyUpEvent(
          physicalKey: PhysicalKeyboardKey.arrowDown,
          logicalKey: LogicalKeyboardKey.arrowDown,
          timeStamp: Duration.zero,
        ),
      ),
      isFalse,
    );
  });

  test('Shift+Space מורשה לעבור כדי לאפשר גלילה אחורה', () {
    final spaceDown = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.space,
      logicalKey: LogicalKeyboardKey.space,
      timeStamp: Duration.zero,
    );

    // Shift+Space — חריג: מורשה לעבור (גלילה מסך אחד אחורה)
    expect(
      shouldHandlePageShapeNavigationKeyEvent(spaceDown, isShiftPressed: true),
      isTrue,
    );

    // Shift+חץ — עדיין חסום
    final arrowDown = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.arrowDown,
      logicalKey: LogicalKeyboardKey.arrowDown,
      timeStamp: Duration.zero,
    );
    expect(
      shouldHandlePageShapeNavigationKeyEvent(arrowDown, isShiftPressed: true),
      isFalse,
    );
  });

  group('resolveCommentaryKeyAction', () {
    setUp(() => ShortcutHelper.isMacForTesting = false);
    tearDown(() => ShortcutHelper.isMacForTesting = null);

    KeyDownEvent keyDown(
      PhysicalKeyboardKey physical,
      LogicalKeyboardKey logical,
    ) => KeyDownEvent(
      physicalKey: physical,
      logicalKey: logical,
      timeStamp: Duration.zero,
    );

    final addNoteEvent = keyDown(
      PhysicalKeyboardKey.keyN,
      LogicalKeyboardKey.keyN,
    );

    test('קיצור הוסף-הערה במפרש הפעיל עם בחירה ושורה ידועה → addNote', () {
      expect(
        resolveCommentaryKeyAction(
          event: addNoteEvent,
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: true,
        ),
        CommentaryKeyAction.addNote,
      );
    });

    test('הוסף-הערה כשהמפרש אינו הפעיל → none (לא מטפלים מכאן)', () {
      expect(
        resolveCommentaryKeyAction(
          event: addNoteEvent,
          isActiveCommentary: false,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: true,
        ),
        CommentaryKeyAction.none,
      );
    });

    test('הוסף-הערה בלי טקסט מסומן → none', () {
      expect(
        resolveCommentaryKeyAction(
          event: addNoteEvent,
          isActiveCommentary: true,
          hasSelection: false,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: true,
        ),
        CommentaryKeyAction.none,
      );
    });

    test('הוסף-הערה בלי שורת מקור ידועה לבחירה → none', () {
      expect(
        resolveCommentaryKeyAction(
          event: addNoteEvent,
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: false,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: true,
        ),
        CommentaryKeyAction.none,
      );
    });

    test('Ctrl+C במפרש הפעיל עם בחירה → copy', () {
      expect(
        resolveCommentaryKeyAction(
          event: keyDown(PhysicalKeyboardKey.keyC, LogicalKeyboardKey.keyC),
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: true,
        ),
        CommentaryKeyAction.copy,
      );
    });

    for (final (name, shift, alt) in [
      ('Ctrl+Shift+C', true, false),
      ('Ctrl+Alt+C', false, true),
    ]) {
      test('$name במפרש אינו העתקה', () {
        expect(
          resolveCommentaryKeyAction(
            event: keyDown(PhysicalKeyboardKey.keyC, LogicalKeyboardKey.keyC),
            isActiveCommentary: true,
            hasSelection: true,
            hasSelectedIndex: true,
            addNoteShortcut: 'ctrl+n',
            isControlPressed: true,
            isShiftPressed: shift,
            isAltPressed: alt,
          ),
          CommentaryKeyAction.none,
        );
      });
    }

    test('ב-Mac Cmd+C במפרש מעתיק, גם בפריסה עברית', () {
      ShortcutHelper.isMacForTesting = true;
      expect(
        resolveCommentaryKeyAction(
          event: keyDown(
            PhysicalKeyboardKey.keyC,
            const LogicalKeyboardKey(0x05d1),
          ),
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isMetaPressed: true,
        ),
        CommentaryKeyAction.copy,
      );
    });

    test('קיצור דיווח-טעות במפרש הפעיל עם בחירה → reportError', () {
      expect(
        resolveCommentaryKeyAction(
          event: keyDown(PhysicalKeyboardKey.keyR, LogicalKeyboardKey.keyR),
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          reportErrorShortcut: 'ctrl+shift+r',
          isControlPressed: true,
          isShiftPressed: true,
        ),
        CommentaryKeyAction.reportError,
      );
    });

    test('דיווח-טעות בלי טקסט מסומן → none', () {
      expect(
        resolveCommentaryKeyAction(
          event: keyDown(PhysicalKeyboardKey.keyR, LogicalKeyboardKey.keyR),
          isActiveCommentary: true,
          hasSelection: false,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          reportErrorShortcut: 'ctrl+shift+r',
          isControlPressed: true,
          isShiftPressed: true,
        ),
        CommentaryKeyAction.none,
      );
    });

    test('דיווח-טעות במפרש של ספר משתמש → none', () {
      expect(
        resolveCommentaryKeyAction(
          event: keyDown(PhysicalKeyboardKey.keyR, LogicalKeyboardKey.keyR),
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          reportErrorShortcut: 'ctrl+shift+r',
          isReportUnavailable: true,
          isControlPressed: true,
          isShiftPressed: true,
        ),
        CommentaryKeyAction.none,
      );
    });

    test('דיווח-טעות כשהקיצור לא הוגדר → none', () {
      expect(
        resolveCommentaryKeyAction(
          event: keyDown(PhysicalKeyboardKey.keyR, LogicalKeyboardKey.keyR),
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: true,
          isShiftPressed: true,
        ),
        CommentaryKeyAction.none,
      );
    });

    test('מקש ללא modifier מתאים → none (לא מיירטים מקלדת רגילה)', () {
      expect(
        resolveCommentaryKeyAction(
          event: addNoteEvent,
          isActiveCommentary: true,
          hasSelection: true,
          hasSelectedIndex: true,
          addNoteShortcut: 'ctrl+n',
          isControlPressed: false,
        ),
        CommentaryKeyAction.none,
      );
    });
  });

  testWidgets('פוקוס על MenuItemButton מזוהה כתפריט', (tester) async {
    final focusNode = FocusNode();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MenuItemButton(
            focusNode: focusNode,
            onPressed: () {},
            child: const Text('פריט'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    focusNode.requestFocus();
    await tester.pump();

    expect(isMenuFocusNode(focusNode), isTrue);

    focusNode.dispose();
  });

  testWidgets('פוקוס על SubmenuButton מזוהה כתפריט', (tester) async {
    final focusNode = FocusNode();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SubmenuButton(
            focusNode: focusNode,
            menuChildren: const [],
            child: const Text('תת-תפריט'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    focusNode.requestFocus();
    await tester.pump();

    expect(isMenuFocusNode(focusNode), isTrue);

    focusNode.dispose();
  });

  testWidgets('פוקוס שאינו על תפריט אינו מזוהה כתפריט', (tester) async {
    final focusNode = FocusNode();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextButton(
            focusNode: focusNode,
            onPressed: () {},
            child: const Text('כפתור רגיל'),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    focusNode.requestFocus();
    await tester.pump();

    expect(isMenuFocusNode(focusNode), isFalse);

    focusNode.dispose();
  });

  testWidgets(
    'פוקוס על תת-תפריט בתפריט הקשר אינו נגנב חזרה לטקסט הראשי בצורת הדף',
    (tester) async {
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final menuItemFocusNode = FocusNode(debugLabel: 'TestMenuItem');

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    height: 200,
                    child: SimpleTextViewer(
                      content: const ['שורה א'],
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: true,
                    ),
                  ),
                  MenuItemButton(
                    focusNode: menuItemFocusNode,
                    onPressed: () {},
                    child: const Text('פריט תת-תפריט'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // initState של SimpleTextViewer גורם ל-_requestKeyboardFocus
      // שמציב _shouldPreserveKeyboardFocus = true.
      await tester.pumpAndSettle();

      // המשתמש פותח תת-תפריט (החלף מפרש / קישורים) - הפוקוס עובר אליו.
      menuItemFocusNode.requestFocus();
      await tester.pump();
      // postFrame שלאחר איבוד הפוקוס - לפני התיקון היה גוזל את הפוקוס בחזרה.
      await tester.pump();
      await tester.pump();

      expect(
        menuItemFocusNode.hasFocus,
        isTrue,
        reason: 'תת-התפריט אמור להישאר פתוח: הטקסט הראשי לא צריך לגנוב פוקוס מתפריט פעיל',
      );

      menuItemFocusNode.dispose();
    },
  );

  testWidgets('אחרי סגירת תת-תפריט הפוקוס חוזר לטקסט הראשי בצורת הדף', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final menuItemFocusNode = FocusNode(debugLabel: 'TestMenuItem');

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 200,
                  child: SimpleTextViewer(
                    content: const ['שורה א'],
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: true,
                  ),
                ),
                MenuItemButton(
                  focusNode: menuItemFocusNode,
                  onPressed: () {},
                  child: const Text('פריט תת-תפריט'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // הטקסט הראשי קיבל פוקוס באתחול (autofocus + _requestKeyboardFocus)
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'PageShapeContentFocus',
    );

    // משתמש פותח תת-תפריט - הפוקוס עובר אליו
    menuItemFocusNode.requestFocus();
    await tester.pump();
    await tester.pump();
    expect(menuItemFocusNode.hasFocus, isTrue);

    // משתמש סוגר את התפריט - הפוקוס יוצא ממנו
    menuItemFocusNode.unfocus();
    await tester.pump();
    await tester.pump();

    // הפוקוס צריך לחזור לטקסט הראשי כדי שמקשי החיצים יעבדו
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'PageShapeContentFocus',
      reason: 'אחרי סגירת תפריט, מקשי החיצים צריכים להמשיך לעבוד בטקסט הראשי',
    );

    menuItemFocusNode.dispose();
  });

  group('חיצי המקלדת בחלונית מפרש (issue #1373)', () {
    test('מקשי גלילה ממופים להיסט, שאר המקשים לא', () {
      expect(commentaryKeyScrollOffset(LogicalKeyboardKey.arrowDown, 500), 50);
      expect(commentaryKeyScrollOffset(LogicalKeyboardKey.arrowUp, 500), -50);
      expect(commentaryKeyScrollOffset(LogicalKeyboardKey.pageDown, 500), 400);
      expect(commentaryKeyScrollOffset(LogicalKeyboardKey.pageUp, 500), -400);
      expect(commentaryKeyScrollOffset(LogicalKeyboardKey.keyA, 500), isNull);
    });

    testWidgets('לחיצה במפרש מפנה אליו את החיצים, ולחיצה בטקסט הראשי מחזירה', (
      tester,
    ) async {
      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());
      final commentaryPositions = ItemPositionsListener.create();

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: Row(
                children: [
                  Expanded(
                    child: SimpleTextViewer(
                      content: const ['שורה א'],
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: true,
                    ),
                  ),
                  Expanded(
                    child: SimpleTextViewer(
                      content: List.generate(60, (i) => 'פירוש $i'),
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: false,
                      bookTitle: 'רש"י',
                      positionsListener: commentaryPositions,
                      scrollOffsetController: ScrollOffsetController(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        isOtherSelectionFocusNode(FocusManager.instance.primaryFocus),
        isFalse,
      );

      double firstLeadingEdge() => commentaryPositions.itemPositions.value
          .reduce((a, b) => a.index < b.index ? a : b)
          .itemLeadingEdge;
      final edgeBefore = firstLeadingEdge();

      await tester.tap(
        find.textContaining('פירוש 1', findRichText: true).first,
      );
      await tester.pumpAndSettle();
      expect(
        isOtherSelectionFocusNode(FocusManager.instance.primaryFocus),
        isTrue,
        reason: 'הטקסט הראשי אסור לו לחטוף בחזרה את הפוקוס מהמפרש שנלחץ',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(firstLeadingEdge(), lessThan(edgeBefore));

      await tester.tap(find.textContaining('שורה א', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'PageShapeContentFocus',
      );
      expect(
        isOtherSelectionFocusNode(FocusManager.instance.primaryFocus),
        isFalse,
      );
      // ממתינים לטיימר זיהוי הלחיצה הכפולה.
      await tester.pump(const Duration(milliseconds: 500));
    });
  });

  testWidgets('Shift+חץ אחרי גרירה במפרש משנה את בחירת המפרש (issue #2367)', (
    tester,
  ) async {
    final controller = SelectionSyncController();
    addTearDown(controller.dispose);
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final mainKey = GlobalKey();
    final commentaryKey = GlobalKey();
    final mainLines = LineScrollController();

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Row(
                children: [
                  Expanded(
                    child: KeyedSubtree(
                      key: mainKey,
                      child: SimpleTextViewer(
                        content: const ['שורה א'],
                        fontSize: 18,
                        openBookCallback: (_) {},
                        isMainText: true,
                        lines: mainLines,
                        selectionSyncController: controller,
                      ),
                    ),
                  ),
                  Expanded(
                    child: KeyedSubtree(
                      key: commentaryKey,
                      child: SimpleTextViewer(
                        content: List.generate(
                          30,
                          (i) => 'פירוש ארוך מאוד על הפסוק הזה מספר $i',
                        ),
                        fontSize: 18,
                        openBookCallback: (_) {},
                        isMainText: false,
                        bookTitle: 'רש"י',
                        selectionSyncController: controller,
                        scrollOffsetController: ScrollOffsetController(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    SelectableRegionState regionIn(GlobalKey key) => tester.state(
      find.descendant(
        of: find.byKey(key),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SelectableRegion &&
              w.key is GlobalKey<SelectableRegionState>,
        ),
      ),
    );

    final line = find.descendant(
      of: find.byKey(commentaryKey),
      matching: find.textContaining('מספר 1', findRichText: true),
    );
    final rect = tester.getRect(line.first);
    final y = rect.center.dy;
    final gesture = await tester.startGesture(
      Offset(rect.right - 4, y),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(Offset(rect.center.dx, y));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final commentary = regionIn(commentaryKey);
    final before = commentary.selectionEndpoints.map((e) => e.point).toList();
    expect(before, isNotEmpty, reason: 'הגרירה לא יצרה בחירה במפרש');
    final mainAnchorBefore = mainLines.captureAnchor();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    final after = commentary.selectionEndpoints.map((e) => e.point).toList();
    expect(
      after,
      isNot(equals(before)),
      reason: 'Shift+חץ לא שינה את בחירת המפרש',
    );
    // בלי בחירה selectionEndpoints זורק — הטקסט הראשי לא אמור להיבחר.
    expect(() => regionIn(mainKey).selectionEndpoints, throwsA(anything));
    final mainAnchorAfter = mainLines.captureAnchor();
    expect(mainAnchorAfter?.line, mainAnchorBefore?.line);
    expect(
      mainAnchorAfter?.intraLineFraction,
      mainAnchorBefore?.intraLineFraction,
    );
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('Home/End לבד קופצים לקצות הספר בצורת הדף (issue #2140)', (
    tester,
  ) async {
    final content = List.generate(60, (i) => 'שורה $i');
    final textBookBloc = _RecordingTextBookBloc(
      _loadedState().copyWith(content: content),
    );
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: content,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('שורה 1', findRichText: true).first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'PageShapeContentFocus',
    );

    List<int?> selected() => textBookBloc.events
        .whereType<UpdateSelectedIndex>()
        .map((event) => event.index)
        .toList();
    textBookBloc.events.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(selected(), [59, 0]);

    // Alt+End אינו קיצור הניווט.
    textBookBloc.events.clear();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(selected(), isEmpty);
  });

  testWidgets('"העתק" בתפריט ההקשר מנוטרל כשאין טקסט נבחר בעת פתיחת התפריט', (
    tester,
  ) async {
    // ——————————————————————————————————————————————————————————————————————
    // מבדק זה מוודא שה-capturedText שנלכד ב-_buildLine (ב-savedTextAtBuild)
    // הוא null כשאין בחירה, ולכן "העתק" מנוטרל — גם אחרי שתוקן הבאג שגרם
    // ל-capturedText לקרוא את _savedSelectedText בזמן הקליק ולא בזמן הבנייה.
    // ——————————————————————————————————————————————————————————————————————
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: const ['שורה א'],
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    // AppContextMenuRegion נמצא בתוך כל item ברשימה — מטרגטים אותו ישירות
    final regionFinder = find.byType(AppContextMenuRegion);
    expect(
      regionFinder,
      findsWidgets,
      reason: 'SimpleTextViewer חייב לרנדר AppContextMenuRegion לכל שורה',
    );

    final regionCenter = tester.getCenter(regionFinder.first);
    await gesture.moveTo(regionCenter);
    await gesture.down(regionCenter);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    // בטקסט ראשי "העתק" הוא אייקון בשורה העליונה (כיתוב "העתקה").
    expect(
      find.text('העתקה'),
      findsOneWidget,
      reason: 'שורת האייקונים חייבת להכיל את אייקון ההעתקה',
    );

    final copyInkWell = tester.widget<InkWell>(
      find
          .ancestor(
            of: find.text('העתקה'),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(
      copyInkWell.onTap,
      isNull,
      reason:
          'אייקון ההעתקה חייב להיות מנוטרל כשאין בחירה — '
          'capturedText=null בזמן הבנייה',
    );
  });

  testWidgets('אחרי סגירת תפריט, פוקוס שהמשתמש העביר לכפתור אחר אינו נגנב', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final menuItemFocusNode = FocusNode(debugLabel: 'TestMenuItem');
    final otherButtonFocusNode = FocusNode(debugLabel: 'OtherButton');

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 200,
                  child: SimpleTextViewer(
                    content: const ['שורה א'],
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: true,
                  ),
                ),
                MenuItemButton(
                  focusNode: menuItemFocusNode,
                  onPressed: () {},
                  child: const Text('פריט תת-תפריט'),
                ),
                TextButton(
                  focusNode: otherButtonFocusNode,
                  onPressed: () {},
                  child: const Text('כפתור אחר'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // משתמש פותח תת-תפריט - הפוקוס עובר אליו
    menuItemFocusNode.requestFocus();
    await tester.pump();
    expect(menuItemFocusNode.hasFocus, isTrue);

    // משתמש סוגר את התפריט ומיד מעביר פוקוס לכפתור אחר
    // (למשל ע"י Tab, או לחיצה על widget אחר)
    otherButtonFocusNode.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.pump();

    // הפוקוס צריך להישאר בכפתור שהמשתמש בחר במכוון
    expect(
      otherButtonFocusNode.hasFocus,
      isTrue,
      reason: 'אסור לגנוב פוקוס מ-widget שהמשתמש בחר בו במכוון',
    );

    menuItemFocusNode.dispose();
    otherButtonFocusNode.dispose();
  });

  testWidgets('דיאלוג שנפתח מעל צורת הדף שומר על הפוקוס, ו-Escape סוגר אותו', (
    tester,
  ) async {
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final dialogFocusNode = FocusNode(debugLabel: 'DialogBody');
    addTearDown(dialogFocusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SizedBox(
              height: 200,
              child: SimpleTextViewer(
                content: const ['שורה א'],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'PageShapeContentFocus',
    );

    // כמו מסך ההדפסה: לא נסגר בלחיצה בחוץ, והפוקוס בגוף הדיאלוג.
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(SimpleTextViewer)),
        barrierDismissible: false,
        builder: (_) => Actions(
          actions: {
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) => Navigator.of(
                tester.element(find.byType(SimpleTextViewer)),
              ).maybePop(),
            ),
          },
          child: Focus(
            focusNode: dialogFocusNode,
            autofocus: true,
            child: const Dialog(child: Text('דיאלוג')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      dialogFocusNode.hasFocus,
      isTrue,
      reason: 'הקורא שמתחת לדיאלוג אינו מחזיר אליו את הפוקוס',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('דיאלוג'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'PageShapeContentFocus',
      reason: 'אחרי הסגירה הפוקוס חוזר לטקסט',
    );
  });

  testWidgets(
    'SelectableRegion לא נבנה מחדש כשאזור חיצוני נעשה פעיל ואין לנו בחירה משלנו '
    '(מונע טעינה מחדש של תוכן בעת בחירה במפרש בצורת הדף)',
    (tester) async {
      // רגרסיה: לפני התיקון, כל הפעלה של אזור חיצוני גרמה לבנייה מחדש של
      // ה-SelectionArea — מה שהשמיד את עץ הצאצאים (ScrollablePositionedList)
      // וגרם לאיפוס מצב פנימי/קפיצות גלילה. אם אין לנו בחירה משלנו אין מה
      // לנקות, ולכן אסור לבנות מחדש.
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      final otherOwner = Object();

      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: SimpleTextViewer(
                content: const ['שורה א'],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: true,
                selectionSyncController: controller,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final elementBefore = _findSelectableRegionElement(tester);
      expect(elementBefore, isNotNull);

      controller.activate(otherOwner);
      await tester.pump();

      final elementAfter = _findSelectableRegionElement(tester);
      expect(
        elementAfter,
        same(elementBefore),
        reason:
            'בלי בחירה משלנו, הפעלת אזור חיצוני אסור שתגרום ל-rebuild — '
            'אחרת עץ הצאצאים נהרס לחינם',
      );
    },
  );

  testWidgets(
    'SelectableRegion לא נבנה מחדש כשהבחירה התנקתה (activeOwner הופך ל-null)',
    (tester) async {
      // רגרסיה: לפני התיקון, ניקוי בחירה גרם להחלפת ה-key של ה-SelectionArea
      // ולבנייה מחדש של ה-ScrollablePositionedList — והגלילה קפצה לתחילת הקטע.
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      final otherOwner = Object();

      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: SimpleTextViewer(
                content: const ['שורה א'],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: true,
                selectionSyncController: controller,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // האזור החיצוני מפעיל ומיד מנקה — דמוי משתמש שבחר ושחרר את הבחירה.
      controller.activate(otherOwner);
      await tester.pump();
      final elementAfterActivate = _findSelectableRegionElement(tester);

      controller.clear(otherOwner);
      await tester.pump();
      final elementAfterClear = _findSelectableRegionElement(tester);

      expect(
        elementAfterClear,
        same(elementAfterActivate),
        reason: 'ניקוי בחירה (activeOwner=null) אסור שיגרום ל-rebuild — אחרת הגלילה קופצת',
      );
    },
  );

  testWidgets(
    'SelectableRegion במפרש לא נהרס כשאזור חיצוני (טקסט ראשי) נעשה פעיל — '
    'מונע קפיצת גלילה לתחילת הספר בצורת הדף',
    (tester) async {
      // רגרסיה: כשבחרו טקסט במפרש ואחר כך בטקסט הראשי, ה-SelectionArea של
      // המפרש נבנה מחדש עם מפתח חדש (כדי לנקות בחירה ויזואלית). הבנייה מחדש
      // השמידה את ה-ScrollablePositionedList ואיפסה את מיקום הגלילה לשורה 0.
      // התיקון: שימוש ב-SelectableRegion עם GlobalKey יציב + clearSelection()
      // ישיר — ללא שינוי מפתח ולכן ללא קפיצה.
      final controller = SelectionSyncController();
      addTearDown(controller.dispose);
      final mainTextOwner = Object();

      final textBookBloc = _TestTextBookBloc(_loadedState());
      final personalNotesBloc = _TestPersonalNotesBloc(
        PersonalNotesState(
          isLoading: false,
          bookId: 'ספר בדיקה',
          locatedNotes: const [],
          missingNotes: const [],
          errorMessage: null,
          filteredLocatedNotes: const [],
          filteredMissingNotes: const [],
        ),
      );
      final settingsBloc = StubSettingsBloc(SettingsState.initial());

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: SimpleTextViewer(
                content: const ['שורה א', 'שורה ב', 'שורה ג'],
                fontSize: 18,
                openBookCallback: (_) {},
                isMainText: false, // מפרש — כאן התרחש הבאג
                selectionSyncController: controller,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final elementBefore = _findSelectableRegionElement(tester);
      expect(
        elementBefore,
        isNotNull,
        reason: 'SimpleTextViewer חייב לרנדר SelectableRegion',
      );

      // דמוי בחירת טקסט בטקסט הראשי (הפעלת אזור חיצוני) —
      // לפני התיקון זה היה גורם לבנייה מחדש של SelectionArea של המפרש
      controller.activate(mainTextOwner);
      await tester.pump();

      final elementAfter = _findSelectableRegionElement(tester);
      expect(
        elementAfter,
        same(elementBefore),
        reason:
            'SelectableRegion של המפרש לא אמור להיהרס ולהיווצר מחדש — '
            'הרס כזה היה מאפס את ScrollablePositionedList לשורה 0 וגורם לקפיצה',
      );
    },
  );

  testWidgets(
    'בולד בצורת הדף: הטקסט הראשי לפי fontBold והמפרש לפי commentatorsFontBold',
    (tester) async {
      // רגרסיה ל-issue #848: בולד הטקסט חל על המפרשים ובולד המפרשים לא פעל.
      Future<FontWeight?> pumpAndGetFontWeight({
        required bool isMainText,
        required SettingsState settings,
      }) async {
        final textBookBloc = _TestTextBookBloc(_loadedState());
        final personalNotesBloc = _TestPersonalNotesBloc(
          PersonalNotesState(
            isLoading: false,
            bookId: 'ספר בדיקה',
            locatedNotes: const [],
            missingNotes: const [],
            errorMessage: null,
            filteredLocatedNotes: const [],
            filteredMissingNotes: const [],
          ),
        );
        final settingsBloc = StubSettingsBloc(settings);

        await tester.pumpWidget(
          MaterialApp(
            home: MultiBlocProvider(
              providers: [
                BlocProvider<TextBookBloc>.value(value: textBookBloc),
                BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
              ],
              child: Scaffold(
                body: SimpleTextViewer(
                  content: const ['שורה א'],
                  fontSize: 18,
                  openBookCallback: (_) {},
                  isMainText: isMainText,
                  bookTitle: isMainText ? null : 'רש"י',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final smartText = tester
            .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
            .first;
        return smartText.settings.fontWeight;
      }

      final mainBold = SettingsState.initial().copyWith(
        fontBold: true,
        commentatorsFontBold: false,
      );
      expect(
        await pumpAndGetFontWeight(isMainText: true, settings: mainBold),
        FontWeight.bold,
      );
      expect(
        await pumpAndGetFontWeight(isMainText: false, settings: mainBold),
        isNull,
        reason: 'בולד גופן הטקסט לא אמור לחול על מפרש בצורת הדף',
      );

      final commentatorsBold = SettingsState.initial().copyWith(
        fontBold: false,
        commentatorsFontBold: true,
      );
      expect(
        await pumpAndGetFontWeight(
          isMainText: true,
          settings: commentatorsBold,
        ),
        isNull,
      );
      expect(
        await pumpAndGetFontWeight(
          isMainText: false,
          settings: commentatorsBold,
        ),
        FontWeight.bold,
        reason: 'בולד גופן המפרשים חייב לחול על מפרש בצורת הדף',
      );
    },
  );

  testWidgets('פוקוס בתוך עורך Quill מזוהה כשדה קלט', (tester) async {
    final focusNode = FocusNode();
    final scrollController = ScrollController();
    final controller = quill.QuillController(
      document: quill.Document()..insert(0, 'שלום\n'),
      selection: const TextSelection.collapsed(offset: 0),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: quill.QuillEditor(
            controller: controller,
            focusNode: focusNode,
            scrollController: scrollController,
            config: const quill.QuillEditorConfig(
              autoFocus: true,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(isTextInputFocusNode(focusNode), isTrue);

    scrollController.dispose();
    focusNode.dispose();
  });

  test('שינוי טקסט הבחירה להערה אינו בונה מחדש את אזור הבחירה', () {
    final previous = _loadedState();
    final current = previous.copyWith(
      selectedTextForNote: 'טקסט נבחר',
      selectedTextSectionIndex: 0,
      selectedTextStart: 0,
      selectedTextEnd: 10,
    );

    expect(
      shouldRebuildReader(previous, current),
      isFalse,
    );
  });

  test('שינוי תוכן אמיתי עדיין בונה מחדש את הקורא', () {
    final previous = _loadedState();
    final current = previous.copyWith(content: const ['שורה חדשה']);

    expect(
      shouldRebuildReader(previous, current),
      isTrue,
    );
  });

  testWidgets('גרירת עכבר לבחירה שורדת את פליטת ה-state של הבחירה', (
    tester,
  ) async {
    const lines = [
      'ראש השנה הוא יום הדין לכל באי עולם ובו נחתמים הדברים',
      'ובמוצאי היום הזה מתחילים ימי התשובה עד יום הכיפורים',
      'וכל המרבה בתפילה ובצדקה הרי זה משובח מאוד מאוד',
    ];
    final textBookBloc = _SelectionEmittingTextBookBloc(
      _loadedState().copyWith(content: lines, visibleIndices: const [0, 1, 2]),
    );
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: SimpleTextViewer(
              content: lines,
              fontSize: 18,
              openBookCallback: (_) {},
              isMainText: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final regionElement = _findSelectableRegionElement(tester);
    expect(regionElement, isNotNull, reason: 'SelectableRegion לא נוצר');
    final regionKey =
        (regionElement!.widget as SelectableRegion).key
            as GlobalKey<SelectableRegionState>;
    final stateBefore = regionKey.currentState;
    expect(stateBefore, isNotNull);

    final rect = tester.getRect(find.byWidget(regionElement.widget));
    final y = rect.top + 14;
    // גרירה בכיוון קריאה עברי: מימין לשמאל.
    final gesture = await tester.startGesture(
      Offset(rect.right - 12, y),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();

    for (var step = 1; step <= 6; step++) {
      await gesture.moveTo(
        Offset(rect.right - 12 - (rect.width - 24) * step / 6, y),
      );
      await tester.pump();

      // ליבת הרגרסיה: אזור הבחירה חייב לשרוד את כל אירועי ה-state
      // שנפלטים תוך כדי הגרירה — אחרת הבחירה מתאפסת באמצע.
      expect(
        identical(regionKey.currentState, stateBefore),
        isTrue,
        reason: 'SelectableRegionState נבנה מחדש בצעד $step של הגרירה',
      );
    }

    await gesture.up();
    await tester.pumpAndSettle();

    expect(identical(regionKey.currentState, stateBefore), isTrue);
    // בלי זה הבדיקה ריקה מתוכן: גרירה שלא ייצרה בחירה כלל "עוברת" תמיד.
    expect(
      textBookBloc.selectionEvents.whereType<String>(),
      isNotEmpty,
      reason:
          'הגרירה לא ייצרה בחירה כלל — הבדיקה אינה מדמה בחירה אמיתית. '
          'events=${textBookBloc.selectionEvents}',
    );
    // אירוע ניקוי באמצע הגרירה מבטל את הבחירה בפועל.
    final mid = textBookBloc.selectionEvents.length > 1
        ? textBookBloc.selectionEvents.sublist(
            0,
            textBookBloc.selectionEvents.length - 1,
          )
        : const <String?>[];
    expect(
      mid.where((text) => text == null),
      isEmpty,
      reason:
          'התקבל UpdateSelectedTextForNote(null) באמצע הגרירה: '
          '${textBookBloc.selectionEvents}',
    );
  });

  // #7666: בחלונית צרה, גרירה שיוצאת מעט שמאלה מהטקסט קפצה לתחילת הפסקה.
  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.stylus]) {
    testWidgets('גרירת בחירה שיוצאת שמאלה מחלונית צרה נשארת בשורה '
        '(issue #7666, ${kind.name})', (tester) async {
      const lines = [
        'ראש השנה הוא יום הדין לכל באי עולם ובו נחתמים הדברים',
        'ובמוצאי היום הזה מתחילים ימי התשובה עד יום הכיפורים',
      ];
      final textBookBloc = _TestTextBookBloc(
        _loadedState().copyWith(content: lines, visibleIndices: const [0, 1]),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(
                value: _TestPersonalNotesBloc(
                  PersonalNotesState(
                    isLoading: false,
                    bookId: 'ספר בדיקה',
                    locatedNotes: const [],
                    missingNotes: const [],
                    errorMessage: null,
                    filteredLocatedNotes: const [],
                    filteredMissingNotes: const [],
                  ),
                ),
              ),
              BlocProvider<SettingsBloc>.value(
                value: StubSettingsBloc(SettingsState.initial()),
              ),
            ],
            child: Scaffold(
              // חלונית צדדית צרה בקצה הימני, ומשמאלה שאר הדף.
              body: Row(
                children: [
                  const Expanded(child: SizedBox.expand()),
                  SizedBox(
                    width: 220,
                    child: SimpleTextViewer(
                      content: lines,
                      fontSize: 18,
                      openBookCallback: (_) {},
                      isMainText: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final paragraph = tester.getRect(
        find.textContaining('ראש השנה', findRichText: true).first,
      );
      final panel = tester.getRect(find.byType(SimpleTextViewer));
      final start = Offset(paragraph.center.dx, paragraph.top + 10);
      // השורה השנייה של הפסקה (שורות של כ-27 פיקסלים).
      final rowY = start.dy + 40;

      // מסמן מאמצע השורה הראשונה לאורך [path], ומשחרר בנקודה האחרונה.
      Future<String?> dragTo(List<Offset> path) async {
        final gesture = await tester.startGesture(start, kind: kind);
        await tester.pump(const Duration(milliseconds: 50));
        for (final point in path) {
          await gesture.moveTo(point);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        final registrar =
            SelectionContainer.maybeOf(
                  tester.element(find.byType(SuperSliverList).first),
                )!
                as SelectionHandler;
        return registrar.getSelectedContent()?.plainText;
      }

      final inside = <Offset>[
        Offset(start.dx - 20, start.dy + 20),
        Offset(start.dx - 20, rowY),
        Offset(paragraph.left + 2, rowY),
      ];
      final expected = await dragTo(inside);
      expect(
        expected?.trim(),
        contains('השנה הוא יום'),
        reason: 'הגרירה בתוך הטקסט לא הגיעה לסוף השורה השנייה',
      );

      // אותה גרירה, אבל ממשיכה מעט מעבר לקצה השמאלי של החלונית.
      final selected = await dragTo([
        ...inside,
        Offset(paragraph.left - 6, rowY),
        Offset(panel.left - 6, rowY),
      ]);
      expect(
        selected,
        expected,
        reason: 'יציאה שמאלה מהחלונית כיווצה את הבחירה',
      );
    });
  }

  // #1859: ציון המפרש מוזרק לתצוגה ולכן נבחר עם הטקסט, אך אינו בשורת המקור.
  testWidgets('בחירה שחוצה ציון מפרש מאותרת בשורת המקור', (tester) async {
    final bloc = await _pumpMarkedViewer(tester);
    await _dragSelect(tester, 'רבי', 'יוחנן');
    final last = bloc.noteEvents.last;
    expect(last.text, 'רבי יוחנן');
    expect(last.sectionIndex, 0);
    expect(last.start, 4);
    expect(last.end, 4 + 'רבי יוחנן'.length);
  });

  testWidgets('בחירה אחרי ציון מפרש מקבלת את עמודת המקור', (tester) async {
    final bloc = await _pumpMarkedViewer(tester);
    await _dragSelect(tester, 'יוחנן', 'הלכה');
    final last = bloc.noteEvents.last;
    expect(last.text, 'יוחנן הלכה');
    expect(last.start, 8);
  });

  testWidgets('Ctrl+C בצורת הדף לפי ערוץ ההעתקה', (tester) async {
    final copied = <String>[];
    debugSelectedTextCopyHandler = (content) => copied.add(content.plainText);
    addTearDown(() => debugSelectedTextCopyHandler = null);
    await _pumpMarkedViewer(
      tester,
      line: 'אמר רבי יוחנן הֲלָכָה',
      displayPolicy: TextDisplayPolicy.empty.merged(
        TextDisplayBookClass.general,
        const TextDisplaySlot(
          target: TextTarget.body,
          view: TextView.regular,
          channel: TextChannel.copy,
        ),
        const TextDisplayPatch(
          anchorMarkers: MarkVisibility.hide,
          nikud: MarkVisibility.hide,
        ),
      ),
    );
    await _dragSelect(tester, 'רבי', 'הֲלָכָה');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(copied, ['רבי יוחנן הלכה']);
  });

  testWidgets('Ctrl+C בחלונית צפה מעתיק את מה שסומן בה (issue #2764)', (
    tester,
  ) async {
    // ספר בלי הגבלת מו"ל — בלי לפתוח את מסד הספרייה.
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
    addTearDown(BookProtectionRepository.instance.debugReset);
    final link = Link(
      heRef: 'שער הציון, א',
      index1: 1,
      path2: 'שער הציון',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 0,
      anchorLabel: 'א',
    );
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
    addTearDown(LinkPreviewOverlay.dismiss);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(
            value: _TestTextBookBloc(
              _loadedState().copyWith(
                content: const ['abcdef'],
                linksByLine: {
                  1: [link],
                },
              ),
            ),
          ),
          BlocProvider<PersonalNotesBloc>.value(
            value: _TestPersonalNotesBloc(const PersonalNotesState.initial()),
          ),
          BlocProvider<SettingsBloc>.value(
            value: StubSettingsBloc(SettingsState.initial()),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: SimpleTextViewer(
                    content: const ['abcdef'],
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: true,
                  ),
                ),
                const SelectionArea(child: Text('פאנל צד')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // אזור בחירה באותו מסך (פאנל צד) — הטקסט הראשי ממשיך להחזיר אליו את
    // הפוקוס, כדי שהחיצים ימשיכו לגלול אותו.
    await tester.tap(find.text('פאנל צד'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'PageShapeContentFocus',
    );
    tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.onAnchorHover != null)
        .onAnchorHover!('otzaria://anchor?ref=0_0', const Offset(300, 100));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final word = _wordBox(tester, 'שער הציון');
    final gesture = await tester.startGesture(
      Offset(word.right - 1, word.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(Offset(word.left + 1, word.center.dy));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    expect(copied, ['שער הציון']);
  });

  testWidgets('גלילה של יותר ממסך וחזרה שומרת את הבחירה (issue #2014)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final lineScroll = LineScrollController();
    addTearDown(lineScroll.dispose);
    final offsetController = lineScroll.offsetController;
    await _pumpMarkedViewer(
      tester,
      lines: [
        for (var i = 0; i < 80; i++)
          // צמד האותיות של כל שורה ייחודי לה ('טא' בשורה 8).
          'פסקה ${List.filled(6, 'מילה${String.fromCharCodes([0x5D0 + i % 22, 0x5D0 + i ~/ 22])}').join(' ')}',
      ],
      lineScroll: lineScroll,
    );
    String selectedText() =>
        (SelectionContainer.maybeOf(
                  tester.element(find.byType(SuperSliverList).first),
                )!
                as MultiSelectableSelectionContainerDelegate)
            .selectables
            .map((s) => s.getSelectedContent()?.plainText ?? '')
            .join();
    Future<void> scrollBy(double offset) async {
      unawaited(
        offsetController.animateScroll(
          offset: offset,
          duration: const Duration(milliseconds: 100),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(_scrollRest * 2);
    }

    final line = tester.allRenderObjects
        .whereType<RenderParagraph>()
        .firstWhere((p) => p.text.toPlainText().contains('מילהטא'));
    final rect = line.localToGlobal(Offset.zero) & line.size;
    final drag = await tester.startGesture(
      rect.centerRight - const Offset(2, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(rect.centerLeft + const Offset(2, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    final selected = selectedText();
    expect(selected, contains('טא'));

    await scrollBy(520);
    await scrollBy(-520);

    expect(selectedText(), selected);
  });

  testWidgets('מפרש בטאב רקע אינו חוטף את קיצורי הטאב הפעיל (issue #7051)', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final textBookBloc = _TestTextBookBloc(_loadedState());
    final personalNotesBloc = _TestPersonalNotesBloc(
      PersonalNotesState(
        isLoading: false,
        bookId: 'ספר בדיקה',
        locatedNotes: const [],
        missingNotes: const [],
        errorMessage: null,
        filteredLocatedNotes: const [],
        filteredMissingNotes: const [],
      ),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final commentaryKey = GlobalKey();
    final otherTabFocus = FocusNode(debugLabel: 'other-tab');
    addTearDown(otherTabFocus.dispose);
    var firstTabActive = true;
    late StateSetter switchTab;

    // כמו reading_screen: טאב רקע עטוף ב-ExcludeFocus וב-TickerMode כבוי.
    Widget tabSlot({required bool active, required Widget child}) =>
        ExcludeFocus(
          excluding: !active,
          child: TickerMode(enabled: active, child: child),
        );

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  switchTab = setState;
                  return Row(
                    children: [
                      Expanded(
                        child: tabSlot(
                          active: firstTabActive,
                          child: KeyedSubtree(
                            key: commentaryKey,
                            child: SimpleTextViewer(
                              content: const ['פירוש על הפסוק בבראשית'],
                              fontSize: 18,
                              openBookCallback: (_) {},
                              isMainText: false,
                              bookTitle: 'רש"י על בראשית',
                              scrollOffsetController: ScrollOffsetController(),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: tabSlot(
                          active: !firstTabActive,
                          child: Focus(
                            focusNode: otherTabFocus,
                            onKeyEvent: (node, event) => KeyEventResult.handled,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // טאב 1: בחירת טקסט במפרש.
    final line = find.descendant(
      of: find.byKey(commentaryKey),
      matching: find.textContaining('בבראשית', findRichText: true),
    );
    final rect = tester.getRect(line.first);
    final drag = await tester.startGesture(
      rect.centerRight - const Offset(2, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(rect.centerLeft + const Offset(2, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    final region = tester.state<SelectableRegionState>(
      find.descendant(
        of: find.byKey(commentaryKey),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SelectableRegion &&
              w.key is GlobalKey<SelectableRegionState>,
        ),
      ),
    );
    expect(region.selectionEndpoints, isNotEmpty);

    // מעבר לטאב 2; הבחירה של טאב 1 נשמרת בו (KeepAlive).
    switchTab(() => firstTabActive = false);
    await tester.pump();
    otherTabFocus.requestFocus();
    await tester.pumpAndSettle();

    Future<void> pressWithModifiers(
      List<LogicalKeyboardKey> modifiers,
      LogicalKeyboardKey key,
    ) async {
      for (final m in modifiers) {
        await tester.sendKeyDownEvent(m);
      }
      await tester.sendKeyEvent(key);
      for (final m in modifiers.reversed) {
        await tester.sendKeyUpEvent(m);
      }
      await tester.pump();
    }

    // דיווח טעות (Ctrl+Shift+R) שייך לטאב הפעיל.
    await pressWithModifiers([
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
    ], LogicalKeyboardKey.keyR);
    expect(SimpleTextViewer.commentaryReportHandledRecently, isFalse);
    await tester.pump(const Duration(milliseconds: 500));
  });
}

class _NotesPanelOwner extends StatefulWidget {
  const _NotesPanelOwner({
    required this.isOpen,
    required this.onReveal,
    required this.child,
  });
  final bool isOpen;
  final void Function(String, int?, int) onReveal;
  final Widget child;

  @override
  State<_NotesPanelOwner> createState() => _NotesPanelOwnerState();
}

class _NotesPanelOwnerState extends State<_NotesPanelOwner>
    implements PersonalNotesPanelVisibility {
  @override
  bool get isPersonalNotesPanelOpen => widget.isOpen;

  @override
  void revealPersonalNotesTarget(
    String bookId,
    int? categoryId,
    int lineNumber,
  ) => widget.onReveal(bookId, categoryId, lineNumber);

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<_SelectionEmittingTextBookBloc> _pumpMarkedViewer(
  WidgetTester tester, {
  String line = 'אמר רבי יוחנן הלכה',
  List<String>? lines,
  TextDisplayPolicy? displayPolicy,
  LineScrollController? lineScroll,
  TextBookTab? tab,
  BookProtection protection = BookProtection.none,
  bool settle = true,
}) async {
  lines ??= [line];
  final anchorLink = Link(
    heRef: 'מפרש בדיקה א, ב',
    index1: 1,
    path2: 'מפרש בדיקה',
    index2: 1,
    connectionType: 'commentary',
    anchorStart: 7,
    anchorLabel: 'ב',
  );
  final textBookBloc = _SelectionEmittingTextBookBloc(
    _loadedState().copyWith(
      book: tab?.book,
      protection: protection,
      content: lines,
      clearSelectedIndex: true,
      displayPolicy: displayPolicy,
      linksByLine: {
        1: [anchorLink],
      },
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(
            value: _TestPersonalNotesBloc(const PersonalNotesState.initial()),
          ),
          if (tab != null)
            BlocProvider<NavigationBloc>(
              create: (_) => _TestNavigationBloc(
                const NavigationState(currentScreen: Screen.settings),
              ),
            ),
          BlocProvider<SettingsBloc>.value(
            value: StubSettingsBloc(SettingsState.initial()),
          ),
        ],
        child: Scaffold(
          body: SimpleTextViewer(
            content: lines,
            fontSize: 18,
            openBookCallback: (_) {},
            isMainText: true,
            lines: lineScroll,
            tab: tab,
          ),
        ),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return textBookBloc;
}

Rect _wordBox(WidgetTester tester, String text) {
  final paragraph = tester.allRenderObjects
      .whereType<RenderParagraph>()
      .firstWhere((p) => p.text.toPlainText().contains(text));
  final offset = paragraph.text.toPlainText().indexOf(text);
  final rect = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + text.length),
      )
      .first
      .toRect();
  return Rect.fromPoints(
    paragraph.localToGlobal(rect.topLeft),
    paragraph.localToGlobal(rect.bottomRight),
  );
}

Future<void> _dragSelect(WidgetTester tester, String from, String to) async {
  expect(_wordBox(tester, '(ב)'), isNotNull);
  final first = _wordBox(tester, from);
  final last = _wordBox(tester, to);
  final gesture = await tester.startGesture(
    Offset(first.right - 1, first.center.dy),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await gesture.moveTo(Offset(last.left + 1, last.center.dy));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// BLoC שמתנהג כמו הייצור: כל [UpdateSelectedTextForNote] פולט
/// `TextBookLoaded` חדש. בלי זה בדיקת הגרירה לא מדמה את מה שקורה באפליקציה.
class _SelectionEmittingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _SelectionEmittingTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {
      if (event is! UpdateSelectedTextForNote) return;
      selectionEvents.add(event.text);
      noteEvents.add(event);
      final current = state;
      if (current is! TextBookLoaded) return;
      emit(
        current.copyWith(
          selectedTextForNote: event.text,
          selectedTextSectionIndex: event.sectionIndex,
          selectedTextStart: event.start,
          selectedTextEnd: event.end,
          clearSelectedText: event.text == null,
        ),
      );
    });
  }

  final List<String?> selectionEvents = [];
  final List<UpdateSelectedTextForNote> noteEvents = [];

  void setVisibleSelectionForTest(int line) {
    emit(
      (state as TextBookLoaded).copyWith(
        selectedIndex: line,
        visibleIndices: [line],
      ),
    );
  }

  void setContinuousForTest(bool enabled) {
    emit(
      (state as TextBookLoaded).copyWith(
        supportsContinuousReadingMode: true,
        continuousReadingMode: enabled,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מחזירה את ה-Element של SelectableRegion שנוצר על-ידי SimpleTextViewer.
/// SimpleTextViewer משתמש ב-`GlobalKey<SelectableRegionState>` — מה שמאפשר
/// לזהות אותו בין שאר ה-SelectableRegion שעשויים להימצא בעץ.
Element? _findSelectableRegionElement(WidgetTester tester) {
  for (final element in tester.elementList(
    find.bySubtype<SelectableRegion>(),
  )) {
    if ((element.widget as SelectableRegion).key
        is GlobalKey<SelectableRegionState>) {
      return element;
    }
  }
  return null;
}

/// ספק שמחזיר תוכן קישור רק לאחר פתיחת השער — כדי לשלוט בזמן שבו טעינת
/// ההערה מסתיימת ביחס ליציאת הסמן מהעוגן.
class _GatedContentProvider implements LibraryProvider {
  _GatedContentProvider(this.gate, this.content);

  final Completer<void> gate;
  final String content;

  @override
  Future<String> getLinkContent(Link link) async {
    await gate.future;
    return content;
  }

  @override
  String get displayName => 'Fake';
  @override
  bool get isInitialized => true;
  @override
  int get priority => 0;
  @override
  String get providerId => 'fake';
  @override
  Future<void> initialize() async {}
  @override
  Future<Set<String>> getAvailableBookTitles() async => const {};
  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      false;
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
  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) => throw UnimplementedError();
  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];
  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
}

class _CommentaryNotesRepository extends PersonalNotesRepository {
  _CommentaryNotesRepository(this.notes);

  final List<PersonalNote> notes;

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) async => notes;
}

PersonalNote _note() {
  final now = DateTime(2026, 3, 15);
  return PersonalNote(
    id: '1',
    bookId: 'ספר בדיקה',
    lineNumber: 1,
    displayTitle: 'שורה א',
    lastKnownLineNumber: 1,
    status: PersonalNoteStatus.located,
    content: 'תוכן',
    contentPlain: 'תוכן',
    contentFormat: PersonalNoteContentFormat.plain,
    createdAt: now,
    updatedAt: now,
  );
}

TextBookLoaded _loadedState() {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: true,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const [],
    visibleLinks: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = _NoLinksTextBookRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingTextBookBloc extends _TestTextBookBloc {
  _RecordingTextBookBloc(super.initialState);

  final List<TextBookEvent> events = [];

  @override
  void add(TextBookEvent event) {
    events.add(event);
    super.add(event);
  }
}

/// שאילתת הפסקה של תפריט ההקשר בלי IO אמיתי (שנתקע תחת FakeAsync).
class _NoLinksTextBookRepository extends TextBookRepository {
  _NoLinksTextBookRepository() : super(fileSystem: FileSystemData());

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];
}

class _TestPersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  final List<PersonalNotesEvent> receivedEvents = [];

  _TestPersonalNotesBloc(super.initialState) {
    on<PersonalNotesEvent>((event, emit) {
      receivedEvents.add(event);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestNavigationBloc extends Bloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  _TestNavigationBloc(super.initialState) {
    on<NavigationEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// רגיעה אחרי גלילה, כמו בין פעולות של משתמש.
const _scrollRest = Duration(milliseconds: 350);
