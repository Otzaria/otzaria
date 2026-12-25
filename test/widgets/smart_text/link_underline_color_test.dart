import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show HtmlWidget;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

/// כותרת קטע שמקושרת לבסיס (#6011), כמו "דף טו" בספר 418.
const _heading =
    '<h3><a class="section-source" href="otzaria://anchor?sourceBook=id%3A418'
    '&amp;sourceLine=941&amp;sourceTarget=x&amp;heading=940">דף טו</a></h3>';
const _links =
    'טקסט <a href="https://example.com">קישור</a> '
    '<a href="https://example.com" style="color: #FF0000">מפורש</a>';

Widget _host(ColorScheme cs, Widget child) => MaterialApp(
  theme: AppThemeData.light(cs, compactMenuMode: false),
  themeAnimationDuration: Duration.zero,
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: child),
  ),
);

/// הסגנון האפקטיבי של הטקסט [needle], כפי שהפסקה מציירת אותו — כולל
/// DefaultTextStyle של ערכת הנושא, שממנו Flutter יורש את צבע הקו.
TextStyle _paintedStyle(WidgetTester tester, String needle) {
  TextStyle? found;
  void visit(InlineSpan span, TextStyle? inherited) {
    if (found != null || span is! TextSpan) return;
    final style = inherited?.merge(span.style) ?? span.style;
    if (span.text?.contains(needle) ?? false) {
      found = style;
      return;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  for (final paragraph in tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  )) {
    visit(paragraph.text, null);
  }
  expect(found, isNotNull, reason: needle);
  return found!;
}

/// קו תחתון בצבע הטקסט שמעליו, כמו currentcolor ב-CSS (issue #7404).
void _expectUnderlineInTextColor(TextStyle style, Color color) {
  expect(style.decoration, TextDecoration.underline);
  expect(style.color, color);
  expect(style.decorationColor ?? style.color, color);
}

void main() {
  final cs = AppThemeData.createColorScheme(
    AppSeedColors.defaultLight,
    Brightness.light,
  );

  for (final forceHtml in [false, true]) {
    testWidgets('קו בצבע השורש מתעדכן עם ערכת הנושא (HtmlWidget: $forceHtml)', (
      tester,
    ) async {
      SmartTextWidget.debugForceHtmlWidget = forceHtml;
      addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
      const child = SmartTextWidget(
        text: '<u>קו <span style="color:blue">כחול</span></u>',
        settings: RenderSettings(fontSize: 20),
      );
      for (final scheme in [
        AppThemeData.createColorScheme(AppSeedColors.white, Brightness.light),
        AppThemeData.createColorScheme(AppSeedColors.grey, Brightness.dark),
        cs,
      ]) {
        for (final width in [360.0, 800.0]) {
          for (final scale in [1.0, 1.3]) {
            await tester.pumpWidget(
              _host(
                scheme,
                MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SizedBox(width: width, child: child),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.byType(HtmlWidget),
              forceHtml ? findsOneWidget : findsNothing,
            );
            final style = _paintedStyle(tester, 'כחול');
            expect(style.color, const Color(0xFF0000FF));
            expect(style.decorationColor, scheme.onSurface);
          }
        }
      }
    });
  }

  for (final forceHtml in [false, true]) {
    testWidgets('קו הקישור בצבע הקישור, לא בצבע הטקסט '
        '(HtmlWidget: $forceHtml)', (tester) async {
      SmartTextWidget.debugForceHtmlWidget = forceHtml;
      addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
      final link = AppSurfaces.readerLink(cs);
      // הנחת הבדיקה: צבע הקו שבירושה מערכת הנושא שונה מצבע הקישור.
      expect(link, isNot(cs.onSurface));

      for (final html in [_heading, _links]) {
        await tester.pumpWidget(
          _host(
            cs,
            SmartTextWidget(
              text: html,
              settings: const RenderSettings(fontSize: 20),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(HtmlWidget),
          forceHtml ? findsOneWidget : findsNothing,
        );
      }

      await tester.pumpWidget(
        _host(
          cs,
          SmartTextWidget(
            text: _heading,
            settings: const RenderSettings(fontSize: 20),
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectUnderlineInTextColor(_paintedStyle(tester, 'דף טו'), link);

      await tester.pumpWidget(
        _host(
          cs,
          SmartTextWidget(
            text: _links,
            settings: const RenderSettings(fontSize: 20),
          ),
        ),
      );
      await tester.pumpAndSettle();
      _expectUnderlineInTextColor(_paintedStyle(tester, 'קישור'), link);
      _expectUnderlineInTextColor(
        _paintedStyle(tester, 'מפורש'),
        const Color(0xFFFF0000),
      );
    });
  }

  testWidgets('מצב רציף: קו הקישור בצבע הקישור', (tester) async {
    const html = _links;
    final state = TextBookLoaded(
      book: TextBook(title: 'ספר בדיקה'),
      showLeftPane: false,
      content: const [html],
      fontSize: 20,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      visibleIndices: const [0],
      searchText: '',
    );
    final context = ReaderLineContext(
      state: state,
      lines: const [html],
      profile: TextDisplayProfile.defaults,
      lineHtml: (_) => html,
      fontSize: 20,
      lineHeight: 1.5,
    );
    await tester.pumpWidget(
      _host(
        cs,
        ReaderParagraphRun(
          specs: [buildReaderLineSpec(0, context)],
          lineContext: context,
          onTapUrl: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectUnderlineInTextColor(
      _paintedStyle(tester, 'קישור'),
      AppSurfaces.readerLink(cs),
    );
  });
}
