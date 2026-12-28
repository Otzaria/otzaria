import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/view/book_hover_preview.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/misc/hover_preview_region.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

const _almostShown = Duration(milliseconds: 390);
final _preview = find.text('תצוגה');

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  return mouse;
}

Future<void> _pumpRegion(
  WidgetTester tester, {
  bool openOnLongPress = false,
  bool hideOnPress = true,
}) async {
  addTearDown(LinkPreviewOverlay.dismiss);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: HoverPreviewRegion(
            openOnLongPress: openOnLongPress,
            hideOnPress: hideOnPress,
            previewBuilder: (_) => const Text('תצוגה'),
            child: const SizedBox(
              width: 200,
              height: 40,
              child: ColoredBox(color: Colors.grey, child: Text('ספר')),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('HoverPreviewRegion', () {
    testWidgets('התצוגה נפתחת רק אחרי שהייה, ומעבר מהיר אינו פותח אותה', (
      tester,
    ) async {
      await _pumpRegion(tester);
      final mouse = await _mouse(tester);
      final target = tester.getCenter(find.text('ספר'));

      await mouse.moveTo(target);
      await tester.pump(_almostShown);
      expect(_preview, findsNothing);
      await mouse.moveTo(const Offset(10, 500));
      await tester.pump(const Duration(seconds: 1));
      expect(_preview, findsNothing);

      await mouse.moveTo(target);
      await tester.pump(const Duration(milliseconds: 410));
      await tester.pump();
      expect(_preview, findsOneWidget);
    });

    testWidgets('לחיצה סוגרת את התצוגה, כדי שלא תסתיר את התפריט', (
      tester,
    ) async {
      await _pumpRegion(tester);
      final mouse = await _mouse(tester);
      final target = tester.getCenter(find.text('ספר'));
      await mouse.moveTo(target);
      await tester.pump(const Duration(milliseconds: 410));
      await tester.pump();
      expect(_preview, findsOneWidget);

      await tester.tapAt(
        target,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_preview, findsNothing);
    });

    testWidgets('לחיצה ארוכה פותחת תצוגה רק כשאינה שמורה לתפריט', (
      tester,
    ) async {
      for (final opens in [false, true]) {
        await _pumpRegion(tester, openOnLongPress: opens, hideOnPress: false);
        await tester.longPress(find.text('ספר'));
        await tester.pump();
        expect(_preview, opens ? findsOneWidget : findsNothing);
      }
    });
  });

  test('התצוגה של ספר טקסט היא 15 השורות הראשונות של אותו ספר', () {
    final link = BookPreviewContent.openingLinesOf(
      TextBook(
        title: 'בראשית',
        id: 7,
        categoryId: 42,
        source: BookSource.user,
      ),
    );
    expect(link.heRef, 'בראשית');
    expect((link.index2, link.index2End), (1, 15));
    // בלי המזהים היה נטען ספר אחר באותו שם.
    expect(link.targetBookId, 7);
    expect(link.targetCategoryId, 42);
    expect(link.targetSource, BookSource.user);
  });

  testWidgets('שורת ספר בחלונית פותחת תצוגה; ספר חיצוני לא', (tester) async {
    await LibraryPanelHarness.pump(
      tester,
      state: LibraryState(
        library: panelLibrary([]),
        searchQuery: 'ספר',
        searchResults: [
          TextBook(title: 'בראשית'),
          ExternalLibraryBook(
            title: 'ספר חיצוני',
            id: 5,
            link: 'https://hebrewbooks.org/5',
          ),
        ],
      ),
    );
    final region = tester.widget<HoverPreviewRegion>(
      find.byType(HoverPreviewRegion),
    );
    // לחיצה ארוכה על שורה פותחת את תפריט הספר.
    expect(region.openOnLongPress, isFalse);
    expect(region.hideOnPress, isTrue);
  });

  testWidgets('לחיצה על כותרת התצוגה פותחת את הספר, והתצוגה נעלמת', (
    tester,
  ) async {
    final (harness, _) = await _hoverBook(tester);
    await tester.tap(
      find.descendant(
        of: _bookPreview,
        matching: find.byIcon(FluentIcons.open_24_regular),
      ),
    );
    await harness.settle(tester);
    expect(harness.openedTitles, ['בראשית']);
    expect(_bookPreview, findsNothing);
    expect(harness.panels.isOpen, isFalse);
  });

  testWidgets('סגירת החלונית מסירה גם תצוגה מוצמדת', (tester) async {
    final (harness, mouse) = await _hoverBook(tester);
    await tester.tapAt(
      tester.getBottomLeft(_bookPreview) + const Offset(8, -8),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(const Offset(5, 5));
    await tester.pump(const Duration(seconds: 1));
    // מוצמדת: אינה נסגרת כשהסמן מתרחק.
    expect(_bookPreview, findsOneWidget);

    harness.panels.close();
    await tester.pump(const Duration(seconds: 1));
    await harness.settle(tester);
    expect(harness.openedTitles, isEmpty);
    expect(_bookPreview, findsNothing);
  });
}

final _bookPreview = find.byType(BookPreviewContent);

/// חלונית עם תוצאה אחת, והתצוגה המקדימה שלה פתוחה מריחוף.
Future<(LibraryPanelHarness, TestGesture)> _hoverBook(
  WidgetTester tester,
) async {
  final harness = await LibraryPanelHarness.pump(
    tester,
    state: LibraryState(
      library: panelLibrary([]),
      searchQuery: 'בראשית',
      searchResults: [TextBook(title: 'בראשית')],
    ),
  );
  final mouse = await _mouse(tester);
  await mouse.moveTo(tester.getCenter(find.byType(HoverPreviewRegion)));
  await tester.pump(const Duration(milliseconds: 410));
  await harness.settle(tester);
  expect(_bookPreview, findsOneWidget);
  return (harness, mouse);
}
