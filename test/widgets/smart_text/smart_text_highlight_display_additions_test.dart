import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/view/plugin_highlight_frame_overlay.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// שורות שהתצוגה מוסיפה בהן תווים שאינם בטקסט (סמן תמונה, מספור רשימה),
/// ושורות HTML אחרות שאסור שישנו את מקום הצבע.
const _lines = {
  'plain': 'אבג דהו זחט סוף',
  'sup': 'אבג <sup>א</sup> דהו זחט סוף',
  'sup number': 'אבג<sup>12</sup> דהו זחט סוף',
  'image': 'אבג <img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="> דהו זחט סוף',
  'ordered list': '<ol><li>אבג</li><li>דהו זחט סוף</li></ol>',
  'bullets': '<ul><li>אבג</li><li>דהו זחט סוף</li></ul>',
  'table': '<table><tr><td>אבג</td><td>דהו זחט סוף</td></tr></table>',
  'entities': 'אבג &amp; דהו&nbsp;זחט סוף',
  'rlm': 'אבג \u200fדהו זחט סוף',
  'zwsp': 'אבג\u200b דהו זחט סוף',
  'heading': '<h2>אבג דהו זחט סוף</h2>',
  'comment': 'אבג <!-- הערה --> דהו זחט סוף',
  'lt in text': 'אבג &lt;דהו&gt; זחט סוף',
  'footnote i': 'אבג<sup class="footnote-marker">1</sup><i class="footnote">הערה כאן</i> דהו זחט סוף',
};

const _displays = {
  'default': RenderSettings(fontSize: 18, fontFamily: 'Roboto'),
  'names': RenderSettings(
    fontSize: 18,
    fontFamily: 'Roboto',
    replaceHolyNames: true,
  ),
};

/// מצייר [html] עם הדגשה אחת על [range], ומחזיר את מה שנצבע בפועל.
Future<String> _painted(
  WidgetTester tester, {
  required String html,
  required RenderSettings settings,
  required PluginTextRangeAnchor range,
}) async {
  PluginHighlightRegistry.instance.setHighlight(
    ownerPluginId: 'p.t',
    payload: {
      'highlightId': 'h',
      'bookId': 'ספר',
      'sectionIndex': 0,
      'range': range.toJson(),
      'style': {'backgroundColor': '#FFE066'},
    },
  );
  addTearDown(() => PluginHighlightRegistry.instance.removePlugin('p.t'));
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SmartTextWidget(
            text: html,
            settings: settings,
            highlightBookId: 'ספר',
            highlightSectionIndex: 0,
            highlightSourceText: html,
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  final overlay = find.byType(PluginHighlightFrameOverlay);
  expect(overlay, findsOneWidget);
  final render = tester.renderObject<RenderPluginHighlightFrameOverlay>(
    overlay,
  );
  // כל הפסקאות שמתחת לשכבה, גם המספור שנוסף, באותו סדר שהשכבה סופרת.
  final all = StringBuffer();
  void visit(RenderObject object) {
    if (object is RenderParagraph) {
      all.write(object.text.toPlainText());
      return;
    }
    object.visitChildren(visit);
  }

  render.visitChildren(visit);
  final shown = all.toString().characters.toList();
  return render.displayedRanges
      .map((r) => shown.sublist(r.start, r.end).join())
      .join('|');
}

void main() {
  for (final htmlWidget in [false, true]) {
    for (final display in _displays.entries) {
      for (final line in _lines.entries) {
        testWidgets('the colour stays on its word: ${line.key}, '
            '${htmlWidget ? 'HtmlWidget' : 'fast path'}, ${display.key}', (
          tester,
        ) async {
          SmartTextWidget.debugForceHtmlWidget = htmlWidget;
          addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
          final source = TextRendererService.stripHtml(line.value);
          final at = source.characters.toList().indexOf('ז');
          final range = const ReaderSelectionService().buildRangeAnchor(
            text: source,
            startGrapheme: at,
            endGrapheme: at + 3,
            layer: 'source',
          )!;
          expect(
            await _painted(
              tester,
              html: line.value,
              settings: display.value,
              range: range,
            ),
            'זחט',
          );
        });
      }
    }
  }

  testWidgets('a mark next to a replaced holy name colours the selected '
      'words, not a neighbouring name', (tester) async {
    const verse = 'יְהוָ֣ה ׀ יְהוָ֗ה אֵ֥ל רַח֖וּם וְחַנּ֑וּן';
    const settings = RenderSettings(
      fontSize: 18,
      fontFamily: 'Roboto',
      removeNikud: true,
      removeTeamim: true,
      replaceHolyNames: true,
      holyNameStyle: HolyNameStyle.hehApostrophe,
    );
    for (final selected in ["ה' אל", "ה' ה'", 'אל רחום']) {
      final shown = TextRendererService.stripHtml(
        TextRendererService.processText(verse, settings),
      );
      final range = const ReaderSelectionService()
          .buildFromRenderedSelection(
            bookId: 'ספר',
            bookTitle: 'ספר',
            sectionIndex: 0,
            rawText: verse,
            settings: settings,
            selectedText: selected,
            startHint: shown.lastIndexOf(selected),
          )!
          .sourceRange;
      expect(
        await _painted(tester, html: verse, settings: settings, range: range),
        selected,
        reason: selected,
      );
    }
  });
}
