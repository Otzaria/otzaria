import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

enum SourceHeadingRenderer { fast, html, continuous }

const sourceHeadingKey = ValueKey('source-heading-renderer');
const sourceHeadingText = 'כותרת משנה';
const sourceHeadingHtml =
    '<span class="extra mediumGrey imported">כותרת משנה</span><br>'
    'גוף הספר <span class="mediumGreyish">רגיל</span> '
    '<span class="mediumgrey">אחר</span>.';
const sourceHeadingPlain = 'כותרת משנה\nגוף הספר רגיל אחר.';
const sourceHeadingPreservationHtml =
    '<span class="mediumGrey extra">כותרת משנה</span><br>'
    '<sup>53</sup> גוף הספר '
    '<span class="mediumGrey" style="color:#7b1fa2">מפורש</span> '
    '<a class="mediumGrey link-anchor-range" '
    'href="otzaria://anchor?ref=3_1&amp;range=1">קישור</a> '
    '<span class="mediumGrey" '
    'style="background-color:#ffee00;color:#123456">מודגש</span>.';
const sourceHeadingPreservationPlain =
    'כותרת משנה\n\u206653\u2069 גוף הספר מפורש קישור מודגש.';
const sourceHeadingSettings = RenderSettings(
  fontSize: 22,
  fontFamily: AppFonts.defaultFont,
  lineHeight: 1.6,
  justifyText: false,
  formatParentheses: false,
);

Future<void> loadSourceHeadingFonts() async {
  await (FontLoader(AppFonts.defaultFont)
        ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))
        ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Bold.ttf')))
      .load();
}

void assertSourceHeadingIsolation() {
  final root = AppPaths.debugProfileDataRootPath;
  expect(root, isNotNull);
  expect(root, contains('otzaria_test_data_'));
  expect(AppPaths.cachedDataRootPath, root);
}

Map<String, Object> sourceHeadingFontWitness() {
  double width(String family, FontWeight weight) {
    final painter = TextPainter(
      text: TextSpan(
        text: 'כותרת משנה 53',
        style: TextStyle(fontFamily: family, fontSize: 22, fontWeight: weight),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final result = painter.width;
    painter.dispose();
    return result;
  }

  final regular = width(AppFonts.defaultFont, FontWeight.normal);
  final bold = width(AppFonts.defaultFont, FontWeight.bold);
  final ahem = width('Ahem', FontWeight.normal);
  expect((regular - ahem).abs(), greaterThan(1));
  expect((bold - ahem).abs(), greaterThan(1));
  return {
    'family': AppFonts.defaultFont,
    'regularWidth': regular,
    'boldWidth': bold,
    'ahemWidth': ahem,
  };
}

Widget sourceHeadingReader(
  SourceHeadingRenderer renderer, {
  String html = sourceHeadingHtml,
  Key key = sourceHeadingKey,
  void Function(String)? onLink,
}) {
  if (renderer != SourceHeadingRenderer.continuous) {
    return SmartTextWidget(
      key: key,
      text: html,
      settings: sourceHeadingSettings,
      onAnchorTap: onLink,
    );
  }
  return Builder(
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      final style = TextStyle(
        color: scheme.onSurface,
        fontSize: sourceHeadingSettings.fontSize,
        fontFamily: AppFonts.renderFontFamily(sourceHeadingSettings.fontFamily),
        height: sourceHeadingSettings.lineHeight,
      );
      return ContinuousReadingParagraph(
        key: key,
        lines: [
          ContinuousReadingParagraphLine(
            lineIndex: 639,
            htmlText: TextRendererService.processText(
              html,
              sourceHeadingSettings,
            ),
            style: style,
          ),
        ],
        baseStyle: style,
        headingColor: scheme.onSurfaceVariant,
        linkStyle: TextStyle(color: AppSurfaces.readerLink(scheme)),
        textAlign: TextAlign.right,
        onTapUrl: (url) async {
          onLink?.call(url);
          return true;
        },
      );
    },
  );
}

Future<({ValueNotifier<ThemeData> theme, SelectedContent? Function() selected})>
pumpSourceHeading(
  WidgetTester tester,
  SourceHeadingRenderer renderer, {
  String html = sourceHeadingHtml,
  required ThemeData theme,
  void Function(String)? onLink,
}) async {
  assertSourceHeadingIsolation();
  final previous = SmartTextWidget.debugForceHtmlWidget;
  SmartTextWidget.debugForceHtmlWidget = renderer == SourceHeadingRenderer.html;
  addTearDown(() => SmartTextWidget.debugForceHtmlWidget = previous);
  final themes = ValueNotifier(theme);
  addTearDown(themes.dispose);
  SelectedContent? selection;
  final child = Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: SizedBox(
          width: 640,
          child: SelectionArea(
            onSelectionChanged: (value) => selection = value,
            child: sourceHeadingReader(renderer, html: html, onLink: onLink),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    ValueListenableBuilder<ThemeData>(
      valueListenable: themes,
      builder: (context, value, _) => MaterialApp(
        theme: value,
        themeAnimationDuration: Duration.zero,
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(
    find.byType(HtmlWidget),
    renderer == SourceHeadingRenderer.html ? findsOneWidget : findsNothing,
  );
  sourceHeadingFontWitness();
  return (theme: themes, selected: () => selection);
}

List<RenderParagraph> sourceHeadingParagraphs(
  WidgetTester tester, {
  Finder? scope,
}) {
  final result = <RenderParagraph>[];
  void visit(RenderObject object) {
    if (object is RenderParagraph) result.add(object);
    object.visitChildren(visit);
  }

  visit(tester.renderObject(scope ?? find.byKey(sourceHeadingKey)));
  return result;
}

RenderParagraph sourceHeadingParagraph(
  WidgetTester tester,
  String text, {
  Finder? scope,
}) => sourceHeadingParagraphs(tester, scope: scope).singleWhere(
  (paragraph) => paragraph.text.toPlainText().contains(text),
);

TextStyle sourceHeadingStyleAt(
  WidgetTester tester,
  String text, {
  Finder? scope,
}) {
  final paragraph = sourceHeadingParagraph(tester, text, scope: scope);
  final target = paragraph.text.toPlainText().indexOf(text);
  var offset = 0;
  TextStyle? found;
  void visit(InlineSpan span, TextStyle inherited) {
    if (span is! TextSpan) {
      offset++;
      return;
    }
    final style = inherited.merge(span.style);
    final end = offset + (span.text?.length ?? 0);
    if (target >= offset && target < end) found = style;
    offset = end;
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  visit(paragraph.text, const TextStyle());
  return found!;
}

Future<void> tapSourceHeadingWord(WidgetTester tester, String text) async {
  final paragraph = sourceHeadingParagraph(tester, text);
  final start = paragraph.text.toPlainText().indexOf(text);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + text.length),
  );
  expect(boxes, isNotEmpty);
  final point = paragraph.localToGlobal(boxes.first.toRect().center);
  final gesture = await tester.startGesture(
    point,
    kind: PointerDeviceKind.mouse,
  );
  await gesture.up();
  await gesture.removePointer();
  await tester.pump(const Duration(milliseconds: 400));
}
