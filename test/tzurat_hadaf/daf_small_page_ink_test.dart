import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_inked_page.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_small_page_ink.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

void main() {
  /// הפיקסלים של העמוד ברוחב 400, עם חיזוק הדיו לפי [screenWidth] או בלעדיו.
  Future<Uint8List> pixels(
    WidgetTester tester,
    DafPreparedPage page, {
    double? screenWidth,
    bool covered = false,
  }) async {
    final key = GlobalKey();
    Widget view(DafPreparedPage page) => Stack(
      children: [
        DafPageView(page: page),
        if (covered)
          const Positioned.fill(child: ColoredBox(color: Colors.red)),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 400,
              height: 600,
              child: screenWidth == null
                  ? view(page)
                  : DafSmallPageInk(
                      page: page,
                      screenWidth: screenWidth,
                      builder: view,
                    ),
            ),
          ),
        ),
      ),
    );
    return (await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
  }

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('a small page is inked darker, only where it already has ink', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = DafPreparedPage.prepare(
      DafPage.fromJson(pageJson('ברכות', 'ב.')),
    );
    addTearDown(page.dispose);
    final plain = await pixels(tester, page);
    final small = await pixels(tester, page, screenWidth: 400);
    final large = await pixels(tester, page, screenWidth: 1200);

    expect(large, plain);
    final paper = plain[(300 * 400 + 200) * 4];
    var darker = 0;
    for (var i = 0; i < plain.length; i += 4) {
      expect(small[i], lessThanOrEqualTo(plain[i]));
      if (plain[i] == paper) expect(small[i], paper);
      if (small[i] < plain[i]) darker++;
    }
    expect(darker, greaterThan(0));
  }, variant: windows);

  testWidgets('the second ink stays under what covers the page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = DafPreparedPage.prepare(
      DafPage.fromJson(pageJson('ברכות', 'ב.')),
    );
    addTearDown(page.dispose);
    expect(
      await pixels(tester, page, screenWidth: 400, covered: true),
      await pixels(tester, page, covered: true),
    );
  }, variant: windows);

  testWidgets('drawing only the visible part misses no second ink', (
    tester,
  ) async {
    final page = DafPreparedPage.prepare(
      DafPage.fromJson(pageJson('ברכות', 'ב.')),
    );
    addTearDown(page.dispose);
    const dst = Rect.fromLTWH(30, 50, 400, 600);
    Future<Uint8List> painted(Rect clip, {Rect? visible}) async =>
        (await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)..clipRect(clip);
          DafInkedPage(page).paintPage(canvas, dst, visible: visible);
          final picture = recorder.endRecording();
          final image = await picture.toImage(460, 700);
          picture.dispose();
          final data = await image.toByteData();
          image.dispose();
          return data!.buffer.asUint8List();
        }))!;

    final ink = page.drawnElements.map(page.elementRect).nonNulls;
    expect(ink, isNotEmpty);
    for (final rect in ink) {
      final box = MatrixUtils.transformRect(page.paintTransform(dst), rect);
      // פיקסלים שלמים: בקצה של שבר פיקסל הנייר מתערבב אחרת.
      final part = Rect.fromLTRB(
        box.left.ceilToDouble(),
        box.top.ceilToDouble(),
        box.right.floorToDouble(),
        box.bottom.floorToDouble(),
      );
      expect(await painted(part, visible: part), await painted(part));
    }
  });

  Future<void> expectUnchanged(WidgetTester tester, DafStyle? style) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = DafPreparedPage.prepare(
      DafPage.fromJson(pageJson('ברכות', 'ב.')),
      style: style ?? const DafStyle(),
    );
    addTearDown(page.dispose);
    final plain = await pixels(tester, page);
    expect(await pixels(tester, page, screenWidth: 400), plain);
  }

  testWidgets(
    'light text on dark paper is not thickened',
    (tester) => expectUnchanged(
      tester,
      const DafStyle(paper: Color(0xFF1C1B1F), ink: Color(0xFFE6E1E5)),
    ),
    variant: windows,
  );

  testWidgets(
    'other platforms are left as they are',
    (tester) => expectUnchanged(tester, null),
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
