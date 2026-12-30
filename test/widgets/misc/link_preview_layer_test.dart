import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/misc/hover_preview_region.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../../helpers/semantics_update_recorder.dart';
import '../../test_helpers/memory_cache_provider.dart';

const _tooltipColor = Color(0xFFFF0000);
const _previewColor = Color(0xFF0000FF);
final _preview = find.byKey(const ValueKey('preview'));
final _screen = GlobalKey();

/// שורה ברוחב 200 בצד ימין, וכפתור בקצה השמאלי שלה: הרמז שלו רחב ממנו
/// וגולש אל התצוגה שלצד השורה.
Widget _app({
  bool withLayer = true,
  bool withRow = true,
  ValueChanged<ScrollNotification>? onScroll,
}) {
  final row = withRow
      ? HoverPreviewRegion(
          openOnLongPress: false,
          previewBuilder: (_) => SizedBox(
            key: const ValueKey('preview'),
            width: 300,
            height: 300,
            child: ColoredBox(
              color: _previewColor,
              child: ListView(children: const [SizedBox(height: 900)]),
            ),
          ),
          child: const SizedBox(
            width: 200,
            height: 40,
            child: Row(
              textDirection: TextDirection.ltr,
              children: [
                HoverPreviewExclusion(
                  child: Tooltip(
                    message: 'רמז ארוך שגולש אל התצוגה המקדימה',
                    decoration: BoxDecoration(color: _tooltipColor),
                    child: SizedBox.square(dimension: 40, child: Text('⋮')),
                  ),
                ),
                Expanded(
                  child: ColoredBox(color: Colors.grey, child: Text('ספר')),
                ),
              ],
            ),
          ),
        )
      : const SizedBox(width: 200, height: 40);
  final content = Align(alignment: Alignment.topRight, child: row);
  return RepaintBoundary(
    key: _screen,
    child: MaterialApp(
      home: Scaffold(
        body: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            onScroll?.call(notification);
            return false;
          },
          child: withLayer ? LinkPreviewLayer(child: content) : content,
        ),
      ),
    ),
  );
}

Future<TestGesture> _openPreview(WidgetTester tester, Widget app) async {
  addTearDown(LinkPreviewOverlay.dismiss);
  await tester.pumpWidget(app);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(5, 590));
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(find.text('ספר')));
  await tester.pump(const Duration(milliseconds: 410));
  await tester.pump();
  expect(_preview, findsOneWidget);
  return mouse;
}

Future<Color> _pixel(WidgetTester tester, Offset position) async {
  final boundary =
      _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    final i = (position.dy.toInt() * image.width + position.dx.toInt()) * 4;
    image.dispose();
    return Color.fromARGB(
      data.getUint8(i + 3),
      data.getUint8(i),
      data.getUint8(i + 1),
      data.getUint8(i + 2),
    );
  }))!;
}

void main() {
  SemanticsRecordingBinding.ensure();
  final recorder = SemanticsRecordingBinding.recorder;

  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  for (final withLayer in [true, false]) {
    final order = withLayer ? 'מעל התצוגה' : 'מתחתיה, כשאין שכבה';
    testWidgets('רמז שנפתח אחרי התצוגה מצויר $order', (tester) async {
      final mouse = await _openPreview(tester, _app(withLayer: withLayer));
      await mouse.moveTo(tester.getCenter(find.text('⋮')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final tooltip = tester.getRect(
        find
            .ancestor(
              of: find.text('רמז ארוך שגולש אל התצוגה המקדימה'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final overlap = tooltip.intersect(tester.getRect(_preview));
      expect(overlap.width, greaterThan(20));
      expect(
        await _pixel(tester, overlap.topLeft + const Offset(2, 2)),
        withLayer ? _tooltipColor : _previewColor,
      );
    });
  }

  testWidgets('עדכוני הסמנטיקה תקינים בפתיחה, עם רמז ובסגירה', (tester) async {
    final semantics = tester.ensureSemantics();
    recorder.reset();
    final mouse = await _openPreview(tester, _app());
    await mouse.moveTo(tester.getCenter(find.text('⋮')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(_preview, findsNothing);
    expect(recorder.violations, isEmpty);
    semantics.dispose();
  });

  testWidgets('שורה שהוסרה בזמן בנייה סוגרת את התצוגה שלה', (tester) async {
    await _openPreview(tester, _app());
    await tester.pumpWidget(_app(withRow: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(_preview, findsNothing);
  });

  testWidgets('הסרת השכבה כולה עם תצוגה פתוחה אינה זורקת', (tester) async {
    await _openPreview(tester, _app());
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('גלילה בתצוגה אינה נחשבת גלילה של התוכן שמתחתיה', (tester) async {
    final scrolls = <ScrollNotification>[];
    await _openPreview(tester, _app(onScroll: scrolls.add));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: _preview, matching: find.byType(Scrollable)),
        )
        .position;
    position.jumpTo(50);
    await tester.pump();
    expect(position.pixels, 50);
    expect(scrolls, isEmpty);
  });
}
