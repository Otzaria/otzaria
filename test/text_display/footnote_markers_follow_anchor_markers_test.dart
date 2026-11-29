import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

void main() {
  group('ציוני הערות שוליים הולכים אחרי "ציוני המפרשים" (issue #4389)', () {
    const hidden = TextDisplayProfile(anchorMarkers: MarkVisibility.hide);

    String shown(String line, TextDisplayProfile profile) =>
        TextRendererService.stripHtml(
          TextRendererService.processText(
            line,
            RenderSettings.fromProfile(profile, formatParentheses: false),
          ),
        );

    test('ברירת המחדל: הציונים מוצגים', () {
      final numbered = addNumberedNoteMarkerLinks(
        'טקסט (9) המשך',
        lineIndex: 0,
      );
      expect(shown(numbered, TextDisplayProfile.defaults), 'טקסט (9) המשך');
      expect(
        shown(
          'טקסט<sup class="footnote-marker">(1)</sup> המשך',
          TextDisplayProfile.defaults,
        ),
        contains('(1)'),
      );
    });

    test('מוסתרים — הסמן המודפס (9) והסמן המקודד אינם מוצגים', () {
      final numbered = addNumberedNoteMarkerLinks(
        'טקסט (9) המשך',
        lineIndex: 0,
      );
      expect(shown(numbered, hidden), 'טקסט המשך');
      expect(
        shown('טקסט<sup class="footnote-marker">(1)</sup> המשך', hidden),
        'טקסט המשך',
      );
      final inline = addInlineNotePreviewLinks(
        'טקסט<sup class="footnote-marker">12</sup><i class="footnote">גוף</i>',
        lineIndex: 0,
      );
      expect(shown(inline, hidden), 'טקסט');
    });

    test('מספר רגיל בסוגריים שאינו מזוהה כציון נשאר', () {
      expect(shown('טקסט (9) המשך', hidden), 'טקסט (9) המשך');
    });

    test('הסתרת הסמן אינה מחברת מילים, בשני כיווני הריווח', () {
      for (final line in [
        'אב <sup class="footnote-marker">א</sup>גד',
        'אב<sup class="footnote-marker">א</sup> גד',
        'אב <sup class="footnote-marker">א</sup> גד',
      ]) {
        expect(shown(line, hidden), 'אב גד', reason: line);
      }
      expect(shown('אב <sup class="footnote-marker">א</sup>', hidden), 'אב');
    });

    test('העתקה, ייצוא והדפסה: הסמן המקודד אינו נכלל', () {
      const line =
          'טקסט<sup class="footnote-marker">12</sup><i class="footnote">גוף</i>';
      expect(applyTextDisplayProfile(line, hidden), isNot(contains('12')));
      expect(
        applyTextDisplayProfile(line, TextDisplayProfile.defaults),
        contains('12'),
      );
    });

    test('שורת הבחירה זהה לתצוגה כשהציונים מוסתרים בה', () {
      final settings = RenderSettings.fromProfile(hidden);
      for (final line in [
        'אמר <sup class="footnote-marker">(1)</sup> רבי יוחנן',
        addNumberedNoteMarkerLinks('טקסט (9) המשך', lineIndex: 0),
      ]) {
        expect(
          renderSelectionLineWithMarkers(
            rawText: line,
            settings: settings,
          ).text,
          renderSelectionLine(rawText: line, settings: settings),
        );
      }
    });
  });
}
