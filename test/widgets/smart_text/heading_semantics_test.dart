import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

/// שורת כותרת בספר (`<h1>`–`<h6>`) צריכה להגיע לקורא המסך ככותרת עם רמה,
/// כדי שאפשר יהיה לדלג בין כותרות (H ב-NVDA, רוטור ב-VoiceOver, TalkBack).
Future<SemanticsNode> _nodeOf(
  WidgetTester tester,
  String html, {
  required String label,
  bool forceHtmlWidget = false,
}) async {
  SmartTextWidget.debugForceHtmlWidget = forceHtmlWidget;
  addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SizedBox(
            width: 400,
            child: SmartTextWidget(
              text: html,
              settings: const RenderSettings(fontSize: 20),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.getSemantics(find.bySemanticsLabel(RegExp(label)));
}

void main() {
  for (final forceHtmlWidget in [false, true]) {
    final path = forceHtmlWidget ? 'HtmlWidget' : 'fast path';

    for (final level in [1, 2, 3, 6]) {
      testWidgets('<h$level> line is a heading of level $level ($path)', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final node = await _nodeOf(
          tester,
          '<h$level>פרק ראשון</h$level>',
          label: 'פרק ראשון',
          forceHtmlWidget: forceHtmlWidget,
        );
        final data = node.getSemanticsData();
        expect(data.flagsCollection.isHeader, isTrue);
        expect(data.headingLevel, level);
        handle.dispose();
      });
    }

    // ה-Narrator מקריא header של Flutter כ"כרזה, ציון דרך" ולא ככותרת.
    testWidgets('on Windows a heading line stays plain text ($path)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final handle = tester.ensureSemantics();
      final node = await _nodeOf(
        tester,
        '<h2>סימן א</h2>',
        label: 'סימן א',
        forceHtmlWidget: forceHtmlWidget,
      );
      debugDefaultTargetPlatformOverride = null;
      expect(node.getSemanticsData().flagsCollection.isHeader, isFalse);
      handle.dispose();
    });

    testWidgets('a plain line is not a heading ($path)', (tester) async {
      final handle = tester.ensureSemantics();
      final node = await _nodeOf(
        tester,
        'והיה כי <b>יבוא</b> הדבר',
        label: 'והיה כי',
        forceHtmlWidget: forceHtmlWidget,
      );
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isHeader, isFalse);
      expect(data.headingLevel, 0);
      handle.dispose();
    });

    testWidgets('only the heading line is a heading in a list ($path)', (
      tester,
    ) async {
      SmartTextWidget.debugForceHtmlWidget = forceHtmlWidget;
      addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: ListView(
                children: [
                  for (final line in const [
                    'שורה לפני',
                    '<h2>פרק שני</h2>',
                    'שורה <b>אחרי</b>',
                  ])
                    SmartTextWidget(
                      text: line,
                      settings: const RenderSettings(fontSize: 20),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final headers = <String>[];
      void visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.flagsCollection.isHeader) headers.add(data.label);
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      expect(headers, ['פרק שני']);
      handle.dispose();
    });
  }
}
