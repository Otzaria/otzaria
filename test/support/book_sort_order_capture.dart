import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const bookSortOrderCaptureKey = ValueKey('book-sort-order-capture');

/// תיעוד אופציונלי של אותם fixtures, בלי לשנות ציפיות או ליצור golden.
Future<void> captureBookSortOrder(WidgetTester tester, String name) async {
  final directory = Platform.environment['ISSUE6002_SCREENSHOT_DIR'];
  if (directory == null) return;
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(bookSortOrderCaptureKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$directory/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
