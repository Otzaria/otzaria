import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_source_links.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

/// ספר מפרש (תוספות על עירובין) שכותרותיו וסמניו מקושרים לבסיס (#6011).
const _lines = ['<h2>דף יא.</h2>', 'מתני׳ צורת הפתח וכו׳', 'דיבור המתחיל'];

Link _base(int line) => Link(
  heRef: 'עירובין יא.',
  index1: line + 1,
  path2: 'עירובין',
  index2: 40,
  connectionType: LinkTypes.source,
  targetCategoryId: 3,
  targetBookId: 100,
  targetFileType: 'text',
  baseProvenance: 2,
);

/// השורה כפי שמסך הספר מכין אותה: כותרת מקושרת, או סמן "[סימן א]" מקושר.
String _decorated(int lineIndex, {String? marker}) => decorateSectionSource(
  html: _lines[lineIndex],
  lines: _lines,
  lineIndex: lineIndex,
  marker: marker,
  sourceBookKey: 'id:7888',
  sourceAt: _base,
);

Widget _host(ThemeData theme, Widget child) => MaterialApp(
  theme: theme,
  themeAnimationDuration: Duration.zero,
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: child),
  ),
);

/// הסגנון האפקטיבי של [needle] כפי שהפסקה מציירת אותו, כולל הירושה.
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

void _expectUnderlineInLinkColor(TextStyle style, Color link, String what) {
  expect(style.decoration, TextDecoration.underline, reason: what);
  expect(style.color, link, reason: what);
  expect(style.decorationColor ?? style.color, link, reason: what);
}

void main() {
  for (final brightness in Brightness.values) {
    final cs = AppThemeData.createColorScheme(
      brightness == Brightness.light
          ? AppSeedColors.defaultLight
          : AppSeedColors.defaultDark,
      brightness,
    );
    final theme = brightness == Brightness.light
        ? AppThemeData.light(cs, compactMenuMode: false)
        : AppThemeData.dark(cs, compactMenuMode: false);
    final link = AppSurfaces.readerLink(cs);
    final cases = {
      'כותרת מפרש מקושרת': (_decorated(0), 'דף יא.'),
      'סמן סימן מקושר': (_decorated(1, marker: 'סימן א'), '[סימן א]'),
    };

    test('הנחת הבדיקה ($brightness): הכותרת והסמן מקושרים', () {
      for (final (html, _) in cases.values) {
        expect(html, contains('class="section-source"'));
      }
      expect(link, isNot(cs.onSurface));
    });

    for (final forceHtml in [false, true]) {
      testWidgets('קו הקישור בצבע הקישור בכותרות ובסמני מפרש '
          '($brightness, HtmlWidget: $forceHtml)', (tester) async {
        SmartTextWidget.debugForceHtmlWidget = forceHtml;
        addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
        for (final MapEntry(key: what, value: (html, needle))
            in cases.entries) {
          await tester.pumpWidget(
            _host(
              theme,
              SmartTextWidget(
                text: html,
                settings: const RenderSettings(fontSize: 20),
              ),
            ),
          );
          await tester.pumpAndSettle();
          _expectUnderlineInLinkColor(
            _paintedStyle(tester, needle),
            link,
            what,
          );
        }
      });
    }

    testWidgets('מצב רציף: קו הקישור בצבע הקישור בכותרות ובסמני מפרש '
        '($brightness)', (tester) async {
      for (final MapEntry(key: what, value: (html, needle)) in cases.entries) {
        final state = TextBookLoaded(
          book: TextBook(title: 'תוספות על עירובין'),
          showLeftPane: false,
          content: [html],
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
          lines: [html],
          profile: TextDisplayProfile.defaults,
          lineHtml: (_) => html,
          fontSize: 20,
          lineHeight: 1.5,
        );
        await tester.pumpWidget(
          _host(
            theme,
            ReaderParagraphRun(
              specs: [buildReaderLineSpec(0, context)],
              lineContext: context,
              onTapUrl: (_) async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        _expectUnderlineInLinkColor(_paintedStyle(tester, needle), link, what);
      }
    });
  }
}
