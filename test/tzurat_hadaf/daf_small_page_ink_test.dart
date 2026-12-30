import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_small_page_ink.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_test_support.dart';

void main() {
  /// הפיקסלים של העמוד ברוחב 400, עם חיזוק הדיו לפי [screenWidth] או בלעדיו.
  Future<Uint8List> pixels(
    WidgetTester tester,
    DafPreparedPage page, {
    double? screenWidth,
  }) async {
    final key = GlobalKey();
    final view = DafPageView(page: page);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 400,
              height: 600,
              child: screenWidth == null
                  ? view
                  : DafSmallPageInk(
                      page: page,
                      screenWidth: screenWidth,
                      child: view,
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
  });
}
