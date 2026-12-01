import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/inline_html_document.dart';
import 'package:otzaria/widgets/smart_text/inline_html_text.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/smart_text_css.dart';

import '../../support/source_heading_fixture.dart';

const _headingColor = Color(0xFF5D5468);
const _nextHeadingColor = Color(0xFF9B5432);
const _bodyColor = Color(0xFF171717);

ThemeData _theme(Color heading) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue).copyWith(
    onSurface: _bodyColor,
    onSurfaceVariant: heading,
  ),
);

void main() {
  setUpAll(loadSourceHeadingFonts);

  test('source heading CSS accepts exact span class tokens', () {
    Map<String, String>? css(String tag, Set<String> classes) =>
        smartTextElementCss(
          tag,
          classes,
          hasHref: false,
          fontFamily: null,
          linkColorCss: '#0011aa',
          headingColorCss: '#5d5468',
        );
    expect(
      css('span', {'extra', 'mediumGrey', 'imported'})?['color'],
      '#5d5468',
      reason: 'The imported class must resolve a semantic heading color.',
    );
    expect(css('span', {'mediumGreyish'}), isNull);
    expect(css('span', {'mediumgrey'}), isNull);
    expect(css('div', {'mediumGrey'}), isNull);
  });

  test('source heading IR retains dynamic theme color and original text', () {
    const style = TextStyle(fontSize: 22);
    final line = InlineHtmlDocument.parseLine(sourceHeadingHtml, style);
    expect(line, isNotNull);
    expect(
      line!.document.hasThemeColors,
      isTrue,
      reason: 'The parsed imported heading must remain theme-dependent.',
    );
    expect(line.document.staticSpan, isNull);
    expect(line.document.plainText, sourceHeadingPlain);
    expect(InlineHtmlDocument.parseLine(sourceHeadingHtml, style), same(line));
  });

  test(
    'source heading marker and link rules keep their existing precedence',
    () {
      Map<String, String>? css(String tag, Set<String> classes) =>
          smartTextElementCss(
            tag,
            classes,
            hasHref: true,
            fontFamily: null,
            linkColorCss: '#0011aa',
            headingColorCss: '#5d5468',
          );
      for (final marker in [
        kFootnoteMarkerClass,
        kRaisedSupClass,
        'link-anchor',
      ]) {
        expect(css('span', {marker, 'mediumGrey'})?['color'], 'transparent');
      }
      expect(
        css('span', {'link-anchor-range', 'mediumGrey'})?['color'],
        '#0011aa',
      );
      expect(css('a', {'mediumGrey'})?['color'], '#0011aa');
      expect(css('span', {'subscript-text', 'mediumGrey'}), {
        'font-size': 'smaller',
      });
    },
  );

  testWidgets(
    'source heading correction preview updates theme in the same HtmlWidget',
    (tester) async {
      assertSourceHeadingIsolation();
      const key = ValueKey('source-heading-correction');
      final themes = ValueNotifier(_theme(_headingColor));
      final style = TextStyle(
        color: _bodyColor,
        fontSize: 22,
        fontFamily: sourceHeadingSettings.fontFamily,
      );
      final preview = CorrectionHtml(
        key: key,
        html: sourceHeadingHtml,
        style: style,
        direction: TextDirection.rtl,
      );
      try {
        await tester.pumpWidget(
          ValueListenableBuilder<ThemeData>(
            valueListenable: themes,
            builder: (context, theme, _) => MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: Scaffold(body: preview),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final scope = find.byKey(key);
        final htmlWidget = find.byType(HtmlWidget);
        final state = tester.state(htmlWidget);
        expect(
          sourceHeadingStyleAt(tester, sourceHeadingText, scope: scope).color,
          _headingColor,
        );
        themes.value = _theme(_nextHeadingColor);
        await tester.pumpAndSettle();
        expect(tester.state(htmlWidget), same(state));
        expect(tester.widget<HtmlWidget>(htmlWidget).textStyle, same(style));
        expect(
          sourceHeadingStyleAt(tester, sourceHeadingText, scope: scope).color,
          _nextHeadingColor,
          reason: 'The existing correction preview must resolve the new theme.',
        );
        expect(
          sourceHeadingStyleAt(tester, 'גוף הספר', scope: scope).color,
          _bodyColor,
        );
        expect(
          sourceHeadingParagraph(
            tester,
            sourceHeadingText,
            scope: scope,
          ).text.toPlainText(),
          sourceHeadingPlain,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        themes.dispose();
      }
    },
  );

  for (final renderer in SourceHeadingRenderer.values) {
    testWidgets(
      'source heading ${renderer.name} distinguishes only the marked text',
      (
        tester,
      ) async {
        await pumpSourceHeading(tester, renderer, theme: _theme(_headingColor));
        expect(
          sourceHeadingStyleAt(tester, sourceHeadingText).color,
          _headingColor,
          reason: 'The imported heading must use the current semantic color.',
        );
        for (final text in ['גוף הספר', 'רגיל', 'אחר']) {
          expect(sourceHeadingStyleAt(tester, text).color, _bodyColor);
        }
        expect(
          sourceHeadingParagraph(tester, sourceHeadingText).text.toPlainText(),
          sourceHeadingPlain,
        );
      },
    );

    testWidgets(
      'source heading ${renderer.name} updates theme in the same reader',
      (
        tester,
      ) async {
        final mounted = await pumpSourceHeading(
          tester,
          renderer,
          theme: _theme(_headingColor),
        );
        final element = tester.element(find.byKey(sourceHeadingKey));
        final initialParagraph = sourceHeadingParagraph(
          tester,
          sourceHeadingText,
        );
        final initialText = initialParagraph.text.toPlainText();
        final initialColor = sourceHeadingStyleAt(
          tester,
          sourceHeadingText,
        ).color;
        final inline = find.byType(InlineHtmlText);
        final document = inline.evaluate().isEmpty
            ? null
            : tester.widget<InlineHtmlText>(inline).document;
        mounted.theme.value = _theme(_nextHeadingColor);
        await tester.pumpAndSettle();
        expect(tester.element(find.byKey(sourceHeadingKey)), same(element));
        expect(
          sourceHeadingParagraph(tester, sourceHeadingText),
          same(initialParagraph),
        );
        expect(
          sourceHeadingParagraph(tester, sourceHeadingText).text.toPlainText(),
          initialText,
        );
        expect(
          sourceHeadingStyleAt(tester, sourceHeadingText).color,
          _nextHeadingColor,
          reason: 'The existing reader must resolve the new theme color.',
        );
        expect(
          sourceHeadingStyleAt(tester, sourceHeadingText).color,
          isNot(initialColor),
        );
        expect(sourceHeadingStyleAt(tester, 'גוף הספר').color, _bodyColor);
        if (document != null) {
          expect(
            tester.widget<InlineHtmlText>(inline).document,
            same(document),
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'source heading ${renderer.name} preserves copy markers links and overrides',
      (
        tester,
      ) async {
        final links = <String>[];
        final theme = _theme(_headingColor);
        final mounted = await pumpSourceHeading(
          tester,
          renderer,
          html: sourceHeadingPreservationHtml,
          theme: theme,
          onLink: links.add,
        );
        expect(
          sourceHeadingStyleAt(tester, 'מפורש').color,
          const Color(0xFF7B1FA2),
        );
        expect(
          sourceHeadingStyleAt(tester, 'מודגש').color,
          const Color(0xFF123456),
        );
        final highlightedStyle = sourceHeadingStyleAt(tester, 'מודגש');
        final actualBackground =
            highlightedStyle.background?.color ??
            highlightedStyle.backgroundColor;
        const expectedBackground = Color(0xFFFFEE00);
        debugPrint(
          'source-heading background ${renderer.name}: '
          'a=${actualBackground?.a} r=${actualBackground?.r} '
          'g=${actualBackground?.g} b=${actualBackground?.b} '
          'space=${actualBackground?.colorSpace} '
          'argb=${actualBackground?.toARGB32()} '
          'expectedG=${expectedBackground.g}',
        );
        expect(actualBackground?.colorSpace, expectedBackground.colorSpace);
        expect(actualBackground?.toARGB32(), expectedBackground.toARGB32());
        expect(
          sourceHeadingStyleAt(tester, 'קישור').color,
          AppSurfaces.readerLink(theme.colorScheme),
        );
        expect(sourceHeadingStyleAt(tester, '53').color, Colors.transparent);
        final overlays = tester.renderObjectList<RenderRaisedMarkerOverlay>(
          find.byType(RaisedMarkerOverlay),
        );
        final placements = overlays
            .expand((overlay) => overlay.debugPlacements())
            .toList();
        expect(placements, hasLength(1));
        expect(placements.single.text, '\u206653\u2069');
        expect(
          placements.single.paintRect.top,
          lessThan(placements.single.anchorRect.top),
        );
        await tapSourceHeadingWord(tester, 'קישור');
        expect(links, ['otzaria://anchor?ref=3_1&range=1']);

        String? copied;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
        try {
          tester
              .state<SelectableRegionState>(find.byType(SelectableRegion))
              .selectAll(SelectionChangedCause.keyboard);
          await tester.pump();
          expect(mounted.selected()?.plainText, sourceHeadingPreservationPlain);
          Actions.invoke(
            tester.element(find.byKey(sourceHeadingKey)),
            CopySelectionTextIntent.copy,
          );
          await tester.pump();
          expect(copied, sourceHeadingPreservationPlain);
        } finally {
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
