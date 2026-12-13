import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/view/split_pane_view.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../../test_helpers/toc_target_menu_harness.dart';

const _longCaption =
    'כותרת ארוכה לתוכן העניינים של ספר הבדיקה בחלונית הניווט הצרה '
    'עם המשך הכותרת מעבר לגבולות השורה';

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late TocTargetMenuHarness harness;
  late LineScrollController lines;
  late int closeRequests;

  Future<void> mount(
    WidgetTester tester,
    int target, {
    bool splitSource = false,
    String targetCaption = 'יעד אחר',
    Future<OpenedTab> Function(OpenedTab)? withCompanion,
  }) async {
    final book = TextBook(
      title: 'ספר ניווט',
      id: 2817,
      versionTitle: 'מהדורת בדיקה',
    );
    harness = await TocTargetMenuHarness.create(
      tester,
      book: book,
      target: target,
      splitSource: splitSource,
      withCompanion: withCompanion,
    );
    final bloc = _TextBookBloc(
      TextBookLoaded(
        book: book,
        content: List.generate(20, (i) => 'שורת ספר $i'),
        fontSize: 18,
        showSplitView: false,
        showLeftPane: true,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: [
          TocEntry(text: 'תחילת הספר', index: 0, level: 1),
          TocEntry(text: targetCaption, index: 3, level: 1),
          TocEntry(text: 'מקום הקריאה', index: 7, level: 1),
        ],
        removeNikud: false,
        visibleIndices: const [7],
        selectedIndex: 7,
        searchText: '',
      ),
    );
    final focus = FocusNode();
    lines = LineScrollController();
    closeRequests = 0;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
      focus.dispose();
      lines.dispose();
    });
    final viewer = BlocProvider<TextBookBloc>.value(
      value: bloc,
      child: TocViewer(
        lines: lines,
        closeLeftPaneCallback: () => closeRequests++,
        focusNode: focus,
      ),
    );
    await tester.pumpWidget(
      harness.wrap(
        splitSource
            ? SplitPaneView(
                root: harness.sourceTab,
                paneBuilder: (pane) =>
                    identical(pane, harness.source) ? viewer : const SizedBox(),
                onRatioChanged: (_) {},
              )
            : viewer,
        fullWidth: splitSource,
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(int target) => find.widgetWithText(
    NavTreeTile,
    target == 0 ? 'תחילת הספר' : 'יעד אחר',
  );

  for (final target in [0, 3]) {
    testWidgets(
      'text TOC opens independent target $target in a background tab',
      (tester) async {
        await mount(tester, target);
        final epoch = lines.navigationEpoch.value;
        await openTocTargetMenu(tester, row(target));
        await chooseTocTargetAction(tester, 'פתח בכרטיסייה חדשה');
        harness.expectNewTabAt(target);
        final opened = harness.tabs.state.tabs[1] as TextBookTab;
        expect(opened.book, same(harness.book));
        expect(opened.book.versionTitle, 'מהדורת בדיקה');
        expect(opened.commentators, ['מפרש שמור']);
        expect(lines.navigationEpoch.value, epoch);
        expect(closeRequests, 0);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('text TOC opens explicit target $target in a new window', (
      tester,
    ) async {
      await mount(tester, target);
      final epoch = lines.navigationEpoch.value;
      await openTocTargetMenu(tester, row(target));
      await chooseTocTargetAction(tester, 'פתח בחלון חדש');
      expect(harness.windows.checks, 1);
      expect(harness.windows.failures, 0);
      final opened =
          OpenedTab.fromJson(harness.windows.payload!) as TextBookTab;
      addTearDown(opened.dispose);
      expect(opened.index, target);
      expect(opened.book.versionTitle, 'מהדורת בדיקה');
      expect(opened.historySlot, isNot('source'));
      expect(harness.tabs.state.tabs, hasLength(2));
      harness.expectOriginalPreserved();
      expect(lines.navigationEpoch.value, epoch);
      expect(closeRequests, 0);
      expect(
        () => (harness.windows.supplied! as TextBookTab).currentTitle
            .addListener(() {}),
        throwsFlutterError,
        reason: 'the opener receives a copy, so the temporary tab is disposed',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  for (final closeSource in [false, true]) {
    testWidgets(
      'a split TOC anchors the insertion while another tab is selected '
      '(source closed: $closeSource)',
      (tester) async {
        final pending = Completer<OpenedTab>();
        TextBookTab? requested;
        await mount(
          tester,
          3,
          splitSource: true,
          withCompanion: (tab) {
            requested = tab as TextBookTab;
            return pending.future;
          },
        );
        addTearDown(() {
          if (!pending.isCompleted && requested != null) {
            pending.complete(requested);
          }
        });
        final source = harness.sourceTab;
        final other = harness.existing;
        await openTocTargetMenu(tester, row(3));
        await chooseTocTargetAction(tester, 'פתח בכרטיסייה חדשה');
        final target = requested!;
        expect(harness.tabs.state.tabs, [source, other]);

        harness.tabs.add(const SetCurrentTab(1));
        if (closeSource) harness.tabs.add(RemoveTab(source));
        await tester.pumpAndSettle();
        expect(harness.tabs.state.currentTab, same(other));

        pending.complete(target);
        await tester.pumpAndSettle();
        expect(harness.tabs.state.currentTab, same(other));
        if (closeSource) {
          expect(harness.tabs.state.tabs, [other]);
          expect(
            () => target.currentTitle.addListener(() {}),
            throwsFlutterError,
          );
        } else {
          expect(harness.tabs.state.tabs, [source, target, other]);
          expect(TocTargetMenuHarness.indexOf(harness.source), 7);
          expect(target.index, 3);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('text TOC normal click keeps existing in-place navigation', (
    tester,
  ) async {
    await mount(tester, 3);
    final epoch = lines.navigationEpoch.value;
    await tester.tap(row(3));
    await tester.pumpAndSettle();
    expect(lines.navigationEpoch.value, epoch + 1);
    expect(closeRequests, 1);
    expect(harness.tabs.state.tabs, hasLength(2));
    expect(harness.windows.supplied, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('text TOC context menu is available from the keyboard', (
    tester,
  ) async {
    await mount(tester, 3);
    await tester.tap(row(3));
    await tester.pumpAndSettle();
    final epoch = lines.navigationEpoch.value;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    harness.expectNewTabAt(3);
    expect(lines.navigationEpoch.value, epoch);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('text TOC long press opens actions without navigating', (
    tester,
  ) async {
    await mount(tester, 3);
    final epoch = lines.navigationEpoch.value;
    await tester.longPress(row(3));
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
    expect(lines.navigationEpoch.value, epoch);
    expect(closeRequests, 0);
  });

  testWidgets('text TOC long press on a truncated caption opens actions', (
    tester,
  ) async {
    await mount(tester, 3, targetCaption: _longCaption);
    expect(find.byTooltip(_longCaption), findsOneWidget);
    final epoch = lines.navigationEpoch.value;
    await tester.longPress(find.text(_longCaption));
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
    expect(lines.navigationEpoch.value, epoch);
    expect(closeRequests, 0);
  });

  testWidgets('text TOC truncated caption still shows its tooltip on hover', (
    tester,
  ) async {
    await mount(tester, 3, targetCaption: _longCaption);
    final caption = find.text(_longCaption, findRichText: true);
    expect(caption, findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(caption));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(caption, findsNWidgets(2));
  });

  testWidgets('text TOC hides new-window action without window capability', (
    tester,
  ) async {
    await mount(tester, 3);
    RunnerWindowChannel.debugSupportedOverride = false;
    await openTocTargetMenu(tester, row(3));
    expect(find.text('פתח בחלון חדש'), findsNothing);
    await chooseTocTargetAction(tester, 'פתח בכרטיסייה חדשה');
    harness.expectNewTabAt(3);
  });

  for (final allow in [false, true]) {
    testWidgets('text TOC window failure preserves source, allowance=$allow', (
      tester,
    ) async {
      await mount(tester, 3);
      harness.windows.allowed = allow;
      harness.windows.succeeds = false;
      await openTocTargetMenu(tester, row(3));
      await chooseTocTargetAction(tester, 'פתח בחלון חדש');
      expect(harness.windows.failures, 1);
      expect(harness.windows.supplied != null, allow);
      expect(harness.tabs.state.tabs, hasLength(2));
      harness.expectOriginalPreserved();
      if (allow) {
        expect(
          () => (harness.windows.supplied! as TextBookTab).currentTitle
              .addListener(() {}),
          throwsFlutterError,
        );
      }
    });
  }
}
