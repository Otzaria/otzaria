import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show HtmlWidget;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'inline_parity_harness.dart';

/// שורה מתלמוד עשר הספירות (issue #7617): ההפניה של ספריא נשארה ב-`href` יחסי.
const _deadLine =
    'מהו אור. <small>(<a data-ref="Talmud Eser HaSefirot, Section I, '
    'List of Answers on Terminology 1" href="/Talmud_Eser_HaSefirot,_Section_I,'
    '_List_of_Answers_on_Terminology_1">לתשובה</a>)</small>';
const _liveLink = '<a href="https://example.com">פעיל</a>';
const _html = '$_deadLine $_liveLink';

class _UrlLauncher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  _UrlLauncher({required this.supported});

  final bool supported;
  final List<String> asked = [];
  final List<String> launched = [];

  @override
  Future<bool> canLaunch(String url) async {
    asked.add(url);
    return supported;
  }

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }

  @override
  LinkDelegate? get linkDelegate => null;
}

/// הסגנון האפקטיבי של [needle] וה-recognizer של הספאן שמכיל אותו.
({TextStyle style, GestureRecognizer? recognizer}) _spanOf(
  WidgetTester tester,
  String needle,
) {
  ({TextStyle style, GestureRecognizer? recognizer})? found;
  void visit(InlineSpan span, TextStyle inherited) {
    if (found != null || span is! TextSpan) return;
    final style = inherited.merge(span.style);
    if (span.text?.contains(needle) ?? false) {
      found = (style: style, recognizer: span.recognizer);
      return;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, style);
    }
  }

  for (final paragraph in tester.renderObjectList<RenderParagraph>(
    find.byWidgetPredicate((widget) => widget is RichText),
  )) {
    visit(paragraph.text, const TextStyle());
  }
  expect(found, isNotNull, reason: needle);
  return found!;
}

void _expectOnlyLiveLink(WidgetTester tester) {
  final linkColor = AppSurfaces.readerLink(parityTheme.colorScheme);
  final surrounding = _spanOf(tester, 'מהו אור');
  final dead = _spanOf(tester, 'לתשובה');
  expect(dead.recognizer, isNull);
  expect(dead.style.color, surrounding.style.color);
  expect(dead.style.color, isNot(linkColor));
  expect(dead.style.decoration ?? TextDecoration.none, TextDecoration.none);

  final live = _spanOf(tester, 'פעיל');
  expect(live.recognizer, isNotNull);
  expect(live.style.color, linkColor);
  expect(live.style.decoration, TextDecoration.underline);
}

void _forceHtmlWidget(bool value) {
  SmartTextWidget.debugForceHtmlWidget = value;
  addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
}

void main() {
  for (final viaHtml in [false, true]) {
    final path = viaHtml ? 'HtmlWidget' : 'ספאנים';

    testWidgets('קישור בלי יעד מוצג כטקסט רגיל ($path)', (tester) async {
      _forceHtmlWidget(viaHtml);
      await tester.pumpWidget(
        parityApp(
          SmartTextWidget(
            text: _html,
            settings: const RenderSettings(fontSize: 20),
            onOpenBook: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(HtmlWidget), viaHtml ? findsOneWidget : findsNothing);
      _expectOnlyLiveLink(tester);
      expect(
        find.textContaining('(לתשובה)', findRichText: true),
        findsOneWidget,
      );
    });

    for (final supported in [false, true]) {
      testWidgets(
        'סכימה שהקורא אינו מטפל בה נפתחת רק כשהמערכת תומכת בה '
        '($path, נתמכת: $supported)',
        (tester) async {
          final original = UrlLauncherPlatform.instance;
          final launcher = _UrlLauncher(supported: supported);
          UrlLauncherPlatform.instance = launcher;
          addTearDown(() => UrlLauncherPlatform.instance = original);
          _forceHtmlWidget(viaHtml);
          await tester.pumpWidget(
            parityApp(
              SmartTextWidget(
                text: 'טלפון <a href="tel:123">חיוג</a>',
                settings: const RenderSettings(fontSize: 20),
                onOpenBook: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          final recognizer = _spanOf(tester, 'חיוג').recognizer;
          (recognizer! as TapGestureRecognizer).onTap!();
          await tester.pumpAndSettle();
          expect(launcher.asked, ['tel:123']);
          expect(launcher.launched, supported ? ['tel:123'] : isEmpty);
        },
      );
    }
  }

  testWidgets('קישור בלי יעד מוצג כטקסט רגיל (קריאה רציפה)', (tester) async {
    final state = TextBookLoaded(
      book: TextBook(title: 'ספר בדיקה'),
      showLeftPane: false,
      content: const [_html],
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
    final lineContext = ReaderLineContext(
      state: state,
      lines: const [_html],
      profile: TextDisplayProfile.defaults,
      lineHtml: (_) => _html,
      fontSize: 20,
      lineHeight: 1.5,
    );
    await tester.pumpWidget(
      parityApp(
        ReaderParagraphRun(
          specs: [buildReaderLineSpec(0, lineContext)],
          lineContext: lineContext,
          onTapUrl: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectOnlyLiveLink(tester);
  });

  testWidgets('קישור בלי יעד מוצג כטקסט רגיל (תצוגת תיקון)', (tester) async {
    await tester.pumpWidget(
      parityApp(
        const CorrectionHtml(
          html: _html,
          style: TextStyle(fontSize: 20),
          direction: TextDirection.rtl,
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectOnlyLiveLink(tester);
  });
}
