import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

const _tags = ['h1', 'h2', 'h3', 'h4', 'h5', 'h6'];
const _settings = RenderSettings(fontSize: 20, fontFamily: 'FrankRuhlCLM');

ColorScheme _scheme(Brightness brightness) =>
    ColorScheme.fromSeed(seedColor: Colors.brown, brightness: brightness);

/// הצבע שבו [needle] מצויר בפועל, אחרי ירושה מכל הספאנים שמעליו.
Future<Color?> _colorOf(
  WidgetTester tester,
  String html,
  String needle, {
  Brightness brightness = Brightness.light,
  ColorScheme? scheme,
  bool forceHtmlWidget = false,
}) async {
  SmartTextWidget.debugForceHtmlWidget = forceHtmlWidget;
  addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
  await tester.pumpWidget(
    MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: ThemeData(colorScheme: scheme ?? _scheme(brightness)),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SmartTextWidget(text: html, settings: _settings),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (forceHtmlWidget) expect(find.byType(HtmlWidget), findsOneWidget);
  Color? found;
  void visit(InlineSpan span, Color? inherited) {
    if (span is! TextSpan) return;
    final color = span.style?.color ?? inherited;
    if (span.text?.contains(needle) ?? false) found = color;
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, color);
    }
  }

  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    visit(rich.text, null);
  }
  return found;
}

void main() {
  for (final force in [false, true]) {
    final path = force ? 'HtmlWidget' : 'המסלול המהיר';

    testWidgets('$path: כל רמה מ-h3 ומטה בגוון שלה, ו-h1–h2 בצבע הטקסט', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        final cs = _scheme(brightness);
        final body = await _colorOf(
          tester,
          'שורת גוף',
          'גוף',
          brightness: brightness,
          forceHtmlWidget: force,
        );
        for (final tag in _tags) {
          expect(
            await _colorOf(
              tester,
              '<$tag>כותרת</$tag>',
              'כותרת',
              brightness: brightness,
              forceHtmlWidget: force,
            ),
            isSameColorAs(AppSurfaces.headingTone(cs, tag) ?? body!),
            reason: '$tag, $brightness',
          );
        }
      }
    });

    testWidgets('$path: הגוון מתעדכן כשרק צבע אחד בערכה מתחלף', (
      tester,
    ) async {
      final base = _scheme(Brightness.light);
      for (final scheme in [
        base,
        base.copyWith(primary: const Color(0xFF505050)),
        base.copyWith(onSurface: const Color(0xFF303030)),
        base.copyWith(surface: const Color(0xFFD0D0D0)),
      ]) {
        expect(
          await _colorOf(
            tester,
            '<h3>כותרת</h3>',
            'כותרת',
            scheme: scheme,
            forceHtmlWidget: force,
          ),
          isSameColorAs(AppSurfaces.headingTone(scheme, 'h3')!),
        );
      }
    });

    testWidgets('$path: צבע שנכתב בטקסט הספר גובר', (tester) async {
      const red = Color(0xFFFF0000);
      for (final html in [
        '<h4>לפני <span style="color: #ff0000">כותרת</span></h4>',
        '<h4 style="color: #ff0000">כותרת</h4>',
      ]) {
        expect(
          await _colorOf(tester, html, 'כותרת', forceHtmlWidget: force),
          isSameColorAs(red),
          reason: html,
        );
      }
    });
  }

  test('כותרת נבדלת בצבעה מקישור, בכל ערכות הנושא', () {
    double distance(Color a, Color b) {
      double sq(double x, double y) => math.pow((x - y) * 255, 2).toDouble();
      return math.sqrt(sq(a.r, b.r) + sq(a.g, b.g) + sq(a.b, b.b));
    }

    for (final seed in AppSeedColors.options) {
      for (final brightness in Brightness.values) {
        final cs = AppThemeData.createColorScheme(seed.color, brightness);
        for (final tag in _tags.skip(2)) {
          expect(
            distance(
              AppSurfaces.headingTone(cs, tag)!,
              AppSurfaces.readerLink(cs),
            ),
            greaterThan(24),
            reason: '${seed.name}, ${brightness.name}, $tag',
          );
        }
      }
    }
  });

  test('ההדרגה: כל רמה בהירה מן הרמה שמעליה', () {
    final cs = _scheme(Brightness.light);
    double luminance(String tag) =>
        (AppSurfaces.headingTone(cs, tag) ?? cs.onSurface).computeLuminance();
    expect(luminance('h2'), lessThan(luminance('h3')));
    expect(luminance('h3'), lessThan(luminance('h4')));
    expect(luminance('h4'), lessThan(luminance('h5')));
  });
}
