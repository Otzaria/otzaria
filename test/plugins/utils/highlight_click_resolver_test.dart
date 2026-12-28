import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/utils/highlight_click_resolver.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

void main() {
  List<String> chars(String text) => text.characters.toList(growable: false);

  group('displayTextOccurrence', () {
    test('מזהה את המופע השני של מילה חוזרת לפי מיקום ההדגשה', () {
      const rendered = 'מילה באמצע מילה בסוף';
      final occurrence = displayTextOccurrence(
        renderedChars: chars(rendered),
        startGrapheme: 11,
        displayText: 'מילה',
      );

      expect(occurrence, (index: 1, count: 2));
    });

    test('מופע ראשון של מילה חוזרת', () {
      const rendered = 'מילה באמצע מילה בסוף';
      final occurrence = displayTextOccurrence(
        renderedChars: chars(rendered),
        startGrapheme: 0,
        displayText: 'מילה',
      );

      expect(occurrence, (index: 0, count: 2));
    });

    test('מופע יחיד — אינדקס 0 בלי חישוב מיקום', () {
      final occurrence = displayTextOccurrence(
        renderedChars: chars('שלום עולם'),
        startGrapheme: 5,
        displayText: 'עולם',
      );

      expect(occurrence, (index: 0, count: 1));
    });

    test('טקסט שאינו קיים מחזיר null', () {
      final occurrence = displayTextOccurrence(
        renderedChars: chars('שלום עולם'),
        startGrapheme: 0,
        displayText: 'אחר',
      );

      expect(occurrence, isNull);
    });

    test('רווחים כפולים לפני ההדגשה לא מסיטים את בחירת המופע', () {
      // המרחב המכווץ קצר מהמקורי — הקרבה למיקום המכווץ עדיין בוחרת נכון.
      const rendered = 'מילה  באמצע  מילה';
      final occurrence = displayTextOccurrence(
        renderedChars: chars(rendered),
        startGrapheme: 13,
        displayText: 'מילה',
      );

      expect(occurrence, (index: 1, count: 2));
    });
  });

  // סמן שהתצוגה הוסיפה בתוך ההדגשה, ואות ציון שזהה לאות שאחריו.
  for (final mode in ['text-background', 'underline']) {
    testWidgets('לחיצה על הדגשה שיש בתוכה אות ציון ($mode)', (tester) async {
      const raw = 'תנו רבנן הלכה למשה מסיני';
      const shown =
          'תנו רבנן <a class="link-anchor link-anchor-0" '
          'href="otzaria://anchor?ref=0_0">ה</a>הלכה למשה מסיני';
      const settings = RenderSettings(fontSize: 18, fontFamily: 'Roboto');
      final start = raw.indexOf('רבנן'), end = raw.indexOf(' מסיני');
      final range = const ReaderSelectionService().buildRangeAnchor(
        text: raw,
        startGrapheme: start,
        endGrapheme: end,
        layer: 'source',
      )!;
      PluginHighlightRegistry.instance.setHighlight(
        ownerPluginId: 'p.click',
        payload: {
          'highlightId': 'h',
          'bookId': 'ספר',
          'sectionIndex': 0,
          'range': range.toJson(),
          'style': {'backgroundColor': '#FFE066', 'markerMode': mode},
        },
      );
      addTearDown(
        () => PluginHighlightRegistry.instance.removePlugin('p.click'),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SmartTextWidget(
                text: shown,
                settings: settings,
                highlightBookId: 'ספר',
                highlightSectionIndex: 0,
                highlightSourceText: raw,
              ),
            ),
          ),
        ),
      );
      final paragraph = tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .singleWhere((p) => p.text.toPlainText().contains('למשה'));
      final text = paragraph.text.toPlainText();
      List<String> clickOn(String word) {
        final at = text.indexOf(word);
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: at, extentOffset: at + word.length),
            )
            .first;
        return [
          for (final h in resolveClickedHighlights(
            root: tester.renderObject(find.byType(SmartTextWidget)),
            globalPosition: paragraph.localToGlobal(box.toRect().center),
            bookId: 'ספר',
            sectionIndex: 0,
            rawText: raw,
            settings: settings,
          ))
            h.highlightId,
        ];
      }

      for (final word in ['רבנן', 'הלכה', 'למשה']) {
        expect(clickOn(word), ['h'], reason: word);
      }
      expect(clickOn('תנו'), isEmpty);
      expect(clickOn('מסיני'), isEmpty);
    });
  }
}
