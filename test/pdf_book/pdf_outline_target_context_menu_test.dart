import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_outlines_screen.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:pdfrx/pdfrx.dart';

import '../test_helpers/toc_target_menu_harness.dart';

const _longCaption =
    'כותרת ארוכה לתוכן העניינים של הספר הסרוק בחלונית הניווט הצרה '
    'עם המשך הכותרת מעבר לגבולות השורה';

class _PageController extends PdfViewerController {
  final goToPageRequests = <int>[];

  @override
  bool get isReady => true;

  @override
  int? get pageNumber => 7;

  @override
  Future<void> goToPage({
    required int pageNumber,
    PdfPageAnchor? anchor,
    Duration duration = const Duration(milliseconds: 200),
  }) async {
    goToPageRequests.add(pageNumber);
  }
}

PdfOutlineNode _node(String title, int? page) => PdfOutlineNode(
  title: title,
  dest: page == null ? null : PdfDest(page, PdfDestCommand.fit, null),
  children: const [],
);

void main() {
  late TocTargetMenuHarness harness;
  late _PageController controller;
  late List<int> navigations;

  Future<void> mount(
    WidgetTester tester,
    int target, {
    bool withBook = true,
    bool withNavigationCallback = true,
    String targetCaption = 'יעד אחר',
  }) async {
    final book = PdfBook(title: 'ספר סרוק', path: '/fixtures/source-book.pdf');
    harness = await TocTargetMenuHarness.create(
      tester,
      book: book,
      target: target,
    );
    controller = _PageController();
    navigations = [];
    final focus = FocusNode();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
    });
    await tester.pumpWidget(
      harness.wrap(
        OutlineView(
          book: withBook ? book : null,
          title: book.title,
          outline: [
            _node('תחילת הספר', 1),
            _node(targetCaption, 4),
            _node('כותרת ללא יעד', null),
            _node('מקום הקריאה', 7),
          ],
          controller: controller,
          focusNode: focus,
          onNavigateToPage: withNavigationCallback
              ? (page) async {
                  navigations.add(page);
                }
              : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(int page) => find.widgetWithText(
    NavTreeTile,
    page == 1 ? 'תחילת הספר' : 'יעד אחר',
  );

  void expectNoNavigation() {
    expect(navigations, isEmpty);
    expect(controller.goToPageRequests, isEmpty);
    expect(controller.pageNumber, 7);
    harness.expectOriginalPreserved();
  }

  for (final page in [1, 4]) {
    testWidgets(
      'PDF outline opens independent page $page in a background tab',
      (tester) async {
        await mount(tester, page);
        await openTocTargetMenu(tester, row(page));
        await chooseTocTargetAction(tester, 'פתח בכרטיסייה חדשה');
        harness.expectNewTabAt(page);
        final opened = harness.tabs.state.tabs[1] as PdfBookTab;
        expect(opened.book, same(harness.book));
        expect(opened.book.path, '/fixtures/source-book.pdf');
        expect(
          opened.pdfViewerController,
          isNot(same((harness.source as PdfBookTab).pdfViewerController)),
        );
        expectNoNavigation();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('PDF outline opens explicit page $page in a new window', (
      tester,
    ) async {
      await mount(tester, page);
      await openTocTargetMenu(tester, row(page));
      await chooseTocTargetAction(tester, 'פתח בחלון חדש');
      final opened = OpenedTab.fromJson(harness.windows.payload!) as PdfBookTab;
      addTearDown(opened.dispose);
      expect(opened.pageNumber, page);
      expect(opened.book.path, '/fixtures/source-book.pdf');
      expect(opened.historySlot, isNot(anyOf('source', 'existing')));
      expect(harness.tabs.state.tabs, hasLength(2));
      expect(harness.windows.failures, 0);
      expectNoNavigation();
      expect(
        () => (harness.windows.supplied! as PdfBookTab).currentTitle
            .addListener(() {}),
        throwsFlutterError,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('PDF outline normal click preserves its navigation callback', (
    tester,
  ) async {
    await mount(tester, 4);
    await tester.tap(row(4));
    await tester.pumpAndSettle();
    expect(navigations, [4]);
    expect(controller.goToPageRequests, isEmpty);
    expect(harness.tabs.state.tabs, hasLength(2));
  });

  testWidgets('PDF outline normal click preserves controller navigation', (
    tester,
  ) async {
    await mount(tester, 4, withNavigationCallback: false);
    await tester.tap(row(4));
    await tester.pumpAndSettle();
    expect(controller.goToPageRequests, [4]);
    expect(harness.tabs.state.tabs, hasLength(2));
  });

  testWidgets('PDF outline context-menu key opens the focused target', (
    tester,
  ) async {
    await mount(tester, 4);
    await tester.tap(row(4));
    await tester.pumpAndSettle();
    expect(navigations, [4]);
    navigations.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    harness.expectNewTabAt(4);
    expectNoNavigation();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('PDF outline long press opens actions without navigating', (
    tester,
  ) async {
    await mount(tester, 4);
    await tester.longPress(row(4));
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
    expectNoNavigation();
  });

  testWidgets('PDF outline long press on a truncated caption opens actions', (
    tester,
  ) async {
    await mount(tester, 4, targetCaption: _longCaption);
    expect(find.byTooltip(_longCaption), findsOneWidget);
    await tester.longPress(find.text(_longCaption));
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsOneWidget);
    expectNoNavigation();
  });

  testWidgets('PDF heading without a destination has no opening actions', (
    tester,
  ) async {
    await mount(tester, 4);
    await tester.longPress(find.widgetWithText(NavTreeTile, 'כותרת ללא יעד'));
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsNothing);
    expect(find.text('פתח בחלון חדש'), findsNothing);
    expectNoNavigation();
  });

  testWidgets('PDF outline without book metadata keeps legacy navigation', (
    tester,
  ) async {
    await mount(tester, 4, withBook: false);
    await tester.longPress(row(4));
    await tester.pumpAndSettle();
    expect(find.text('פתח בכרטיסייה חדשה'), findsNothing);
    expect(navigations, [4]);
    expect(controller.goToPageRequests, isEmpty);
    expect(harness.tabs.state.tabs, hasLength(2));
    harness.expectOriginalPreserved();
    navigations.clear();
    await tester.tap(row(4));
    await tester.pumpAndSettle();
    expect(navigations, [4]);
  });
}
