import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/view/plugin_highlight_frame_overlay.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// עוגן מקור למופע היחיד של [phrase] ב-[source].
Map<String, dynamic> _anchorFor(String source, String phrase) {
  final graphemes = source.characters.toList();
  final length = phrase.characters.length;
  var start = 0;
  while (graphemes.sublist(start, start + length).join() != phrase) {
    start++;
  }
  final end = start + length;
  Map<String, int> offset(int boundary) {
    final prefix = graphemes.take(boundary).join();
    return {
      'grapheme': boundary,
      'codePoint': prefix.runes.length,
      'utf16': prefix.length,
    };
  }

  Map<String, dynamic> context(int from, int to) {
    final raw = graphemes.sublist(from, to).join();
    return {
      'raw': raw,
      'normalized': raw,
      'maxGraphemes': 30,
      'actualGraphemes': to - from,
      'truncatedAtBoundary': true,
    };
  }

  return {
    'type': 'text-range-v1',
    'schemaVersion': 1,
    'layer': 'source',
    'start': offset(start),
    'end': offset(end),
    'exactText': phrase,
    'beforeText': context(0, start),
    'afterText': context(end, graphemes.length),
    'occurrenceIndexInSection': 0,
    'occurrenceCountInSection': 1,
  };
}

/// המילוי נצבע על הטקסט המוצג, שבו ה-HTML מכווץ רווחים ו-`<br>` הוא מעבר
/// שורה, ועדיין חייב לנחות בדיוק על הטקסט המודגש.
void main() {
  const lines = {
    'שורה פשוטה': 'אבג דהו זחט סוף',
    'אחרי <br>': 'אבג<br>דהו זחט סוף',
    'אחרי רווח כפול': 'אבג דהו  זחט סוף',
    'אחרי תגית ורווח כפול': 'אבג <b>דהו</b>  זחט סוף',
    'אחרי <br> ורווחים': 'אבג <br>  דהו   זחט סוף',
  };

  for (final forceHtmlWidget in [false, true]) {
    for (final MapEntry(key: name, value: raw) in lines.entries) {
      testWidgets(
        'the fill lands on the marked text: $name, HtmlWidget=$forceHtmlWidget',
        (tester) async {
          SmartTextWidget.debugForceHtmlWidget = forceHtmlWidget;
          addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
          PluginHighlightRegistry.instance.setHighlight(
            ownerPluginId: 'whitespace.test',
            payload: {
              'highlightId': 'h',
              'bookId': 'ספר',
              'sectionIndex': 0,
              'range': _anchorFor(TextRendererService.stripHtml(raw), 'זחט'),
              'style': {'backgroundColor': '#FFE066'},
            },
          );
          addTearDown(
            () => PluginHighlightRegistry.instance.removePlugin(
              'whitespace.test',
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: SmartTextWidget(
                    text: raw,
                    settings: const RenderSettings(fontSize: 20),
                    highlightBookId: 'ספר',
                    highlightSectionIndex: 0,
                  ),
                ),
              ),
            ),
          );

          final overlay = tester
              .renderObject<RenderPluginHighlightFrameOverlay>(
                find.byType(PluginHighlightFrameOverlay),
              );
          final displayed = tester
              .renderObjectList<RenderParagraph>(
                find.descendant(
                  of: find.byType(PluginHighlightFrameOverlay),
                  matching: find.byType(RichText),
                ),
              )
              .map((paragraph) => paragraph.text.toPlainText())
              .join()
              .characters
              .toList();
          final range = overlay.displayedRanges.single;
          expect(displayed.sublist(range.start, range.end).join(), 'זחט');
        },
      );
    }
  }
}
