import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/services/marker_export.dart';
import 'package:otzaria/marker/services/marker_text_format.dart';
import 'package:otzaria/marker/view/widgets/marker_marked_text.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

import 'marker_test_helpers.dart';

String? formatted(String raw, String phrase, [RenderSettings? settings]) =>
    markerSegmentHtml(
      bookId: 'ספר',
      sectionIndex: 0,
      rawText: raw,
      processedHtml: TextRendererService.processText(
        raw,
        settings ?? const RenderSettings(formatParentheses: false),
      ),
      range: anchorFor(TextRendererService.stripHtml(raw), phrase),
    );

void main() {
  test('keeps bold, italic and headings of the marked words only', () {
    expect(
      formatted('<b>אמר רבי</b> יוחנן <i>משום</i> רבי', 'רבי יוחנן משום'),
      '<b>רבי</b> יוחנן <i>משום</i>',
    );
    expect(
      formatted('<h2>פרק ראשון</h2>', 'פרק ראשון'),
      '<b><big>פרק ראשון</big></b>',
    );
  });

  test('drops every other tag and escapes the text', () {
    expect(
      formatted(
        '<span style="color:red">א &lt; ב</span> <a href="x">ג</a>',
        'א < ב ג',
      ),
      'א &lt; ב ג',
    );
  });

  test('the text is as it was shown, without nikud when it was hidden', () {
    expect(
      formatted(
        '<b>בְּרֵאשִׁית</b> בָּרָא',
        'בְּרֵאשִׁית בָּרָא',
        const RenderSettings(removeNikud: true, formatParentheses: false),
      ),
      '<b>בראשית</b> ברא',
    );
  });

  test('a long mark keeps only its beginning', () {
    final raw = List.filled(200, 'מילה').join(' ');
    expect(
      markerSegmentHtml(
        bookId: 'ספר',
        sectionIndex: 0,
        rawText: raw,
        processedHtml: raw,
        range: anchorFor(raw, raw),
        maxChars: 20,
      )!.length,
      lessThanOrEqualTo(20),
    );
  });

  test('a mark is shown formatted only when it has formatting', () {
    expect(markerFormattedText(['<b>א</b>', 'ב']), '<b>א</b> ב');
    expect(markerFormattedText(['א', 'ב']), isNull);
    expect(markerFormattedText(['<b>א</b>', null]), isNull);
  });

  test('the spans carry the formatting', () {
    const base = TextStyle(fontSize: 20);
    final spans = markerTextSpans(
      '<b>א</b> <big>ב</big> <i>ג</i>',
      base,
    ).cast<TextSpan>();
    expect(spans.map((s) => s.text).join(), 'א ב ג');
    expect(spans.first.style!.fontWeight, FontWeight.bold);
    expect(spans.elementAt(2).style!.fontSize, closeTo(23, 0.01));
    expect(spans.last.style!.fontStyle, FontStyle.italic);
    final cut = markerTextSpans(
      '<b>אבגד</b>הוז',
      base,
      maxChars: 2,
    ).cast<TextSpan>();
    expect(cut.map((s) => s.text).join(), 'אב…');
  });

  test('print blocks group the marks by book, each in its colour', () {
    final palette = MarkerPalette.defaults();
    final yellow = palette.colorById('yellow')!;
    final blocks = markerPrintBlocks([
      highlightFor('a', [], text: 'א < ב', tags: ['עיון'], favorite: true),
      highlightFor('b', [], book: 'שמות', text: 'שני'),
      highlightFor(
        'c',
        [],
        text: 'שלישי',
        note: const MarkerNote(
          content: 'הערה ראשונה\nהערה שנייה',
          plain: 'הערה ראשונה\nהערה שנייה',
          format: PersonalNoteContentFormat.plain,
        ),
      ),
    ], palette: palette);

    expect(blocks.first.text, startsWith('3 סימונים · '));
    final headings = [
      for (final block in blocks)
        if (block.kind == PrintBlockKind.heading) block.text,
    ];
    // הספרים לפי הסימון הראשון שלהם, וכל סימוני הספר יחד.
    expect(headings, ['בראשית', 'שמות']);
    final marks = [
      for (final block in blocks)
        if (block.accent?.style == PrintAccentStyle.filled) block.text,
    ];
    expect(marks, ['א &lt; ב', 'שלישי', 'שני']);
    expect(
      blocks.where((b) => b.accent != null).map((b) => b.accent!.argb).toSet(),
      {yellow.argb},
    );
    final details = blocks
        .firstWhere((b) => b.accent?.style == PrintAccentStyle.detail)
        .text;
    expect(details, contains(yellow.label));
    expect(details, contains('מועדף'));
    expect(details, contains('תגיות: עיון'));
    expect(
      [
        for (final block in blocks)
          if (block.accent?.style == PrintAccentStyle.body) block.text,
      ],
      ['הערה ראשונה', 'הערה שנייה'],
    );
  });
}
