import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

import '../../test_helpers/commentator_preview_harness.dart';
import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  tearDown(() {
    LinkPreviewOverlay.dismiss();
  });

  Finder content(String value) => find.byWidgetPredicate(
    (widget) => widget is SmartTextWidget && widget.text == value,
  );

  for (final pageShape in [false, true]) {
    final reader = pageShape ? 'צורת הדף' : 'מפרשים בצד';

    testWidgets('$reader: ריחוף מציג את כל קטעי המפרש בלי לשנות בחירה', (
      tester,
    ) async {
      final first = PreviewFixtureLink(targetIndex: 1, text: 'קטע ראשון');
      final second = PreviewFixtureLink(
        targetIndex: 8,
        targetEndIndex: 10,
        text: 'קטע שני בטווח נפרד',
      );
      final other = PreviewFixtureLink(
        targetIndex: 1,
        title: selectedCommentator,
        text: 'פירוש שאינו בריחוף',
      );
      final harness = CommentatorPreviewHarness(
        pageShape: pageShape,
        localLinks: {
          1: [first],
        },
        linksForParagraph: (_) async => [first, second, other],
      );
      await harness.mount(tester);
      final mouse = await harness.openMenu(tester);
      expect(first.contentReads, 0);
      expect(second.contentReads, 0);
      await harness.hover(tester, mouse);

      expect(find.byType(LinkHoverPreviewContent), findsNWidgets(2));
      expect(content('קטע ראשון'), findsOneWidget);
      expect(content('קטע שני בטווח נפרד'), findsOneWidget);
      expect(content('פירוש שאינו בריחוף'), findsNothing);
      expect(other.contentReads, 0);
      expect(harness.queries, [0]);
      expect(harness.bloc.received.whereType<UpdateCommentators>(), isEmpty);
      expect(harness.bloc.received.whereType<UpdateSelectedIndex>(), isEmpty);
      expect(harness.openedPane, 0);
      final state = harness.bloc.state as TextBookLoaded;
      expect(state.activeCommentators, [selectedCommentator]);
      expect(state.selectedIndex, 1);

      await tester.tap(find.text(previewCommentator));
      await previewPumpFrames(tester);
      expect(
        harness.bloc.received
            .whereType<UpdateCommentators>()
            .single
            .commentators,
        [selectedCommentator, previewCommentator],
      );
      expect(harness.openedPane, 1);
      expect(find.byType(LinkHoverPreviewContent), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: desktop);

    testWidgets('$reader: סיום טעינה ישנה אינו מחזיר תצוגת פסקה קודמת', (
      tester,
    ) async {
      final oldContent = Completer<String>();
      final old = PreviewFixtureLink(
        targetIndex: 2,
        contentFuture: oldContent.future,
      );
      final current = PreviewFixtureLink(
        paragraphIndex: 1,
        targetIndex: 9,
        text: 'תוכן הפסקה השנייה',
      );
      final harness = CommentatorPreviewHarness(
        pageShape: pageShape,
        linksForParagraph: (index) async => [index == 0 ? old : current],
      );
      await harness.mount(tester);
      final firstMouse = await harness.openMenu(tester);
      await harness.hover(tester, firstMouse);
      expect(find.byType(LinkHoverPreviewContent), findsOneWidget);
      expect(old.contentReads, greaterThan(0));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await previewPumpFrames(tester);
      expect(find.byType(LinkHoverPreviewContent), findsNothing);
      final nextMouse = await harness.openMenu(tester, paragraphIndex: 1);
      await harness.hover(tester, nextMouse);
      expect(content('תוכן הפסקה השנייה'), findsOneWidget);
      oldContent.complete('תוכן ישן שהגיע באיחור');
      await previewPumpFrames(tester);
      expect(content('תוכן ישן שהגיע באיחור'), findsNothing);
      expect(content('תוכן הפסקה השנייה'), findsOneWidget);
      expect(harness.bloc.received.whereType<UpdateCommentators>(), isEmpty);
      expect(harness.openedPane, 0);
      expect(tester.takeException(), isNull);
    }, variant: desktop);

    testWidgets('$reader: ריחוף בזמן השאילתה מציג גם קטע שטרם נטען בחלון', (
      tester,
    ) async {
      final first = PreviewFixtureLink(targetIndex: 1, text: 'קטע מהחלון');
      final second = PreviewFixtureLink(targetIndex: 8, text: 'קטע מהשאילתה');
      final pending = Completer<List<PreviewFixtureLink>>();
      final harness = CommentatorPreviewHarness(
        pageShape: pageShape,
        localLinks: {
          1: [first],
        },
        linksForParagraph: (_) => pending.future,
      );
      await harness.mount(tester);
      final mouse = await harness.openMenu(tester);
      await harness.hover(tester, mouse);
      expect(find.byType(LinkHoverPreviewContent), findsNothing);
      expect(first.contentReads, 0);
      pending.complete([first, second]);
      await previewPumpFrames(tester);
      await previewPumpFrames(tester);
      expect(find.byType(LinkHoverPreviewContent), findsNWidgets(2));
      expect(content('קטע מהחלון'), findsOneWidget);
      expect(content('קטע מהשאילתה'), findsOneWidget);
      expect(harness.queries, [0]);
      expect(harness.bloc.received.whereType<UpdateCommentators>(), isEmpty);
      expect(harness.openedPane, 0);
      expect(tester.takeException(), isNull);
    }, variant: desktop);

    testWidgets('$reader: גלילה מגיעה לקטע הבא בלי לבחור את המפרש', (
      tester,
    ) async {
      final first = PreviewFixtureLink(
        targetIndex: 1,
        text: List.filled(40, 'שורה בפירוש הארוך').join('<br>'),
      );
      final second = PreviewFixtureLink(targetIndex: 8, text: 'סוף הקטע השני');
      final harness = CommentatorPreviewHarness(
        pageShape: pageShape,
        linksForParagraph: (_) async => [first, second],
      );
      await harness.mount(tester);
      final mouse = await harness.openMenu(tester);
      await harness.hover(tester, mouse);
      expect(find.byType(LinkHoverPreviewContent), findsNWidgets(2));
      final scrollable = find
          .ancestor(
            of: find.byType(LinkHoverPreviewContent).first,
            matching: find.byType(Scrollable),
          )
          .first;
      expect(
        tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
        greaterThan(0),
      );
      await tester.scrollUntilVisible(
        content('סוף הקטע השני'),
        300,
        scrollable: scrollable,
      );
      await previewPumpFrames(tester);
      final viewport = tester.getRect(scrollable);
      expect(
        viewport.contains(tester.getCenter(content('סוף הקטע השני'))),
        isTrue,
      );
      expect(harness.bloc.received.whereType<UpdateCommentators>(), isEmpty);
      expect(harness.openedPane, 0);
      expect(tester.takeException(), isNull);
    }, variant: desktop);

    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      final keyName = key == LogicalKeyboardKey.enter ? 'Enter' : 'Space';
      testWidgets('$reader: $keyName משמר הוספת מפרש בלי להסיר בחירה', (
        tester,
      ) async {
        final harness = CommentatorPreviewHarness(
          pageShape: pageShape,
          linksForParagraph: (_) async => [PreviewFixtureLink(targetIndex: 1)],
        );
        await harness.mount(tester);
        final mouse = await harness.openMenu(tester);
        // Enter the submenu using the keyboard's virtual cursor: opening it
        // with a touch tap does not move that cursor out of the root menu.
        await mouse.moveTo(tester.getCenter(find.text('מפרשים על פסקה זו')));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        // The final entry is the single available commentator.
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyEvent(key);
        await previewPumpFrames(tester);
        expect(
          harness.bloc.received
              .whereType<UpdateCommentators>()
              .single
              .commentators,
          [selectedCommentator, previewCommentator],
        );
        expect(harness.openedPane, 1);
        expect(tester.takeException(), isNull);
      }, variant: desktop);
    }
  }
}
