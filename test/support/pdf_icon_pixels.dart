import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Measures the real icon in a mounted application surface. The surrounding
/// surface supplies its background; no replacement icon is rendered here.
Future<Map<String, double>> measurePdfIconPixels(
  WidgetTester tester, {
  required GlobalKey boundaryKey,
  required Finder iconFinder,
}) async {
  expect(iconFinder, findsOneWidget);
  final icon = tester.widget<Icon>(iconFinder);
  final foreground =
      icon.color ??
      tester
          .widget<RichText>(
            find.descendant(of: iconFinder, matching: find.byType(RichText)),
          )
          .text
          .style
          ?.color;
  expect(foreground, isNotNull);
  final boundaryFinder = find.byKey(boundaryKey);
  final boundary = tester.renderObject<RenderRepaintBoundary>(boundaryFinder);
  final surface = tester.getRect(boundaryFinder);
  final iconRect = tester.getRect(iconFinder).shift(-surface.topLeft);
  expect(iconRect.width, greaterThan(0));
  expect(iconRect.height, closeTo(iconRect.width, 0.01));
  expect(iconRect.left, greaterThanOrEqualTo(0));
  expect(iconRect.top, greaterThanOrEqualTo(0));
  expect(iconRect.right, lessThanOrEqualTo(surface.width));
  expect(iconRect.bottom, lessThanOrEqualTo(surface.height));

  final result = await tester.runAsync(() async {
    const pixelRatio = 4.0;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw StateError('The actual PDF action has no rendered pixels.');
      }
      final pixels = _ActualIconPixels(
        data.buffer.asUint8List(),
        image.width,
        iconRect,
        pixelRatio,
        foreground!,
      );
      return <String, double>{
        'leftCorner': pixels.inkIn(const Rect.fromLTRB(4.1, 2.8, 7.0, 5.2)),
        'rightCorner': pixels.inkIn(const Rect.fromLTRB(17.0, 2.8, 19.9, 5.2)),
        'fStem': pixels.inkIn(const Rect.fromLTRB(14.5, 15.6, 15.3, 16.6)),
        'fFoot': pixels.inkIn(const Rect.fromLTRB(16.1, 15.6, 17.0, 16.6)),
        'size': iconRect.width,
      };
    } finally {
      image.dispose();
    }
  });
  expect(result, isNotNull);
  expect(tester.takeException(), isNull);
  return result!;
}

void expectLeftFoldAndUprightPdf(Map<String, double> pixels) {
  expect(
    pixels['rightCorner']!,
    greaterThan(pixels['leftCorner']! + 0.2),
    reason: 'The actual PDF action must show the page fold on the left.',
  );
  expect(
    pixels['fStem']! - pixels['fFoot']!,
    greaterThan(0.6),
    reason: 'The actual PDF action must keep its lettering upright.',
  );
}

class _ActualIconPixels {
  _ActualIconPixels(
    this.bytes,
    this.imageWidth,
    this.rect,
    this.pixelRatio,
    Color foreground,
  ) : foregroundRgb = _rgb(foreground.toARGB32()) {
    backgroundRgb = _sample(
      ((rect.left + 0.5 * rect.width / 24) * pixelRatio).round(),
      ((rect.top + 0.5 * rect.height / 24) * pixelRatio).round(),
    );
    final contrast = List.generate(
      3,
      (i) => foregroundRgb[i] - backgroundRgb[i],
    );
    squaredContrast = contrast.fold(0.0, (sum, value) => sum + value * value);
    expect(squaredContrast, greaterThan(1000));
  }

  final Uint8List bytes;
  final int imageWidth;
  final Rect rect;
  final double pixelRatio;
  final List<double> foregroundRgb;
  late final List<double> backgroundRgb;
  late final double squaredContrast;

  static List<double> _rgb(int argb) => [
    ((argb >> 16) & 255).toDouble(),
    ((argb >> 8) & 255).toDouble(),
    (argb & 255).toDouble(),
  ];

  List<double> _sample(int x, int y) {
    final offset = (y * imageWidth + x) * 4;
    expect(
      bytes[offset + 3],
      255,
      reason: 'The actual icon surface is opaque.',
    );
    return List.generate(3, (i) => bytes[offset + i].toDouble());
  }

  double inkIn(Rect region) {
    final scale = rect.width * pixelRatio / 24;
    final left = rect.left * pixelRatio;
    final top = rect.top * pixelRatio;
    var ink = 0.0;
    var samples = 0;
    for (
      var y = (top + region.top * scale).ceil();
      y < (top + region.bottom * scale).floor();
      y++
    ) {
      for (
        var x = (left + region.left * scale).ceil();
        x < (left + region.right * scale).floor();
        x++
      ) {
        final rgb = _sample(x, y);
        var projection = 0.0;
        for (var channel = 0; channel < 3; channel++) {
          projection +=
              (rgb[channel] - backgroundRgb[channel]) *
              (foregroundRgb[channel] - backgroundRgb[channel]);
        }
        ink += (projection / squaredContrast).clamp(0.0, 1.0);
        samples++;
      }
    }
    expect(samples, greaterThan(0));
    return ink / samples;
  }
}
