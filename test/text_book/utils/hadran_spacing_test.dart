import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/text_book/utils/hadran_spacing.dart';
import 'package:otzaria/text_book/utils/reading_extent_estimates.dart';
import 'package:otzaria/text_book/utils/reading_segments.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

const _hadran =
    '<br><br><big><strong>הֲדַרַן עֲלָךְ הַמֵּבִיא</strong></big><br>';
const _metrics = ReadingExtentMetrics(lineExtent: 30, charWidth: 10);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('רק שורת סיום עצמאית במבנה הספרייה מקבלת ריווח הדרן', () {
    for (final source in [
      _hadran,
      ' <BR/> <BIG><B>הדרן עלך יום־טוב</B></BIG> <br /> <br>',
      '<big><strong>הדרן עלך מסכת ביצה.</strong></big>',
      '<strong><big>הֲדַרַן עֲלָךְ שְׁנַיִם אוֹחֲזִין </big></strong>',
      '<br><br><big><strong>הֲדַרַן עֲלָךְ גֵּט פָּשׁוּט, '
          'וּסְלִיקָא לַהּ מַסֶּכֶת בָּבָא בָּתְרָא</strong></big><br>',
    ]) {
      expect(isStandaloneHadran(source), isTrue, reason: source);
    }
    for (final source in [
      'הדרן עלך המביא',
      '<big><strong>פירוש הדרן עלך המביא</strong></big>',
      '<big><strong>״הדרן עלך המביא״</strong></big>',
      '<big><strong>הדרן עלך המביא</strong></big> וזה פירושו',
      '<blockquote><big><strong>הדרן עלך המביא</strong></big></blockquote>',
      '<br><br><big><strong>כותרת אחרת</strong></big><br>',
      '<big><big>הדרן עלך המביא</big></big>',
      '<big><strong>הדרן עלך המביא</big></b>',
      '<big><strong>הדרן עלך המביא, וזה פירושו</strong></big>',
      '<big><strong>הדרן עלך שמנה<br>שרצים</strong></big>',
    ]) {
      expect(isStandaloneHadran(source), isFalse, reason: source);
    }
  });

  test('הריווח אינו משנה טקסט, הדגשות וקישורים בתוך שורת הסיום', () {
    const display =
        '<br><br><big><strong><span class="highlight">הדרן</span> '
        'עלך <a href="otzaria://book/109">המביא</a></strong></big><br>';
    expect(
      hadranDisplayHtml(display, source: _hadran),
      '<big><strong><span class="highlight">הדרן</span> '
      'עלך <a href="otzaria://book/109">המביא</a></strong></big>',
    );
    expect(
      hadranDisplayHtml(
        '<a href="otzaria://note?line=1061">$_hadran</a>',
        source: _hadran,
      ),
      '<a href="otzaria://note?line=1061">'
      '<big><strong>הֲדַרַן עֲלָךְ הַמֵּבִיא</strong></big></a>',
    );
    expect(hadranDisplayHtml(display, source: 'פירוש הדרן עלך'), isNull);
  });

  test('בחירה והדגשת תוסף מעוגנות לאותו מקור לאחר הסרת רווחי הקצוות', () {
    final sourceText = TextRendererService.stripHtml(_hadran);
    for (final removeNikud in [false, true]) {
      final settings = RenderSettings(removeNikud: removeNikud);
      final processed = TextRendererService.processText(_hadran, settings);
      final display = hadranDisplayHtml(processed, source: _hadran)!;
      final visibleText = TextRendererService.stripHtml(display);
      final selection = const ReaderSelectionService()
          .buildFromRenderedSelection(
            bookId: 'ביצה',
            bookTitle: 'ביצה',
            sectionIndex: 1061,
            rawText: _hadran,
            settings: settings,
            selectedText: visibleText,
          )!;
      expect(selection.sectionIndex, 1061);
      expect(selection.sourceSelectedText, 'הֲדַרַן עֲלָךְ הַמֵּבִיא');
      expect(selection.renderedSelectedText, visibleText);
      expect(selection.sourceRange.start.grapheme, 2);
      final marked = const PluginHighlightRenderer().renderWithRanges(
        bookId: 'ביצה',
        sectionIndex: 1061,
        rawText: _hadran,
        processedHtml: display,
        highlights: [
          PluginHighlight(
            highlightId: 'hadran',
            ownerPluginId: 'test',
            bookId: 'ביצה',
            sectionIndex: 1061,
            range: selection.sourceRange,
            style: const PluginHighlightStyle(backgroundColor: '#FFFF00'),
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
        ],
      );
      expect(
        html
            .parseFragment(marked.html)
            .querySelector('[data-highlight-id="hadran"]')!
            .text,
        visibleText,
      );
      expect(marked.ranges.single.start, 0);
      expect(marked.ranges.single.end, visibleText.characters.length);
      expect(TextRendererService.stripHtml(_hadran), sourceText);
    }
  });

  test('קריאה רציפה מפרידה את ההדרן בלי לשנות אינדקסי מקור', () {
    const lines = ['סיום הפרק', _hadran, 'תחילת הפרק הבא', 'המשך'];
    final layout = ReadingLayout.continuous(
      lineCount: lines.length,
      breakLines: const [],
    );
    expect(layout.itemCount, 1);
    final parts = readerItemParts(
      [0, 1, 2, 3],
      (line) => isReaderBlockLine(lines[line]),
    );
    expect(
      parts.map((part) => part.lines),
      [
        [0],
        [1],
        [2, 3],
      ],
    );
    expect(parts.map((part) => part.isBlock), [false, true, false]);
    final selection = readerSelectionParagraphs(
      layout: layout,
      lines: lines,
      baseIndex: 0,
    )!;
    expect(
      [for (var line = 0; line < 3; line++) selection.joinsNext(line)],
      [false, false, true],
    );
    expect(layout.lastLineOf(0), 3);
  });

  test('גובה כולל שורת רווח בכל מצב, גם לאחר שחרור התוכן מהזיכרון', () async {
    for (final continuous in [false, true]) {
      final identity = Object();
      final content = ['סיום הפרק', _hadran, 'תחילת הפרק הבא'];
      ReadingSegments snapshot(List<String> text, {List<bool>? loaded}) =>
          ReadingSegments(
            layout: continuous
                ? ReadingLayout.continuous(
                    lineCount: text.length,
                    breakLines: const [],
                  )
                : ReadingLayout.identity(text.length),
            content: text,
            loadedLineFlags: loaded,
            readerIdentity: identity,
          );
      final data = ReadingExtentEstimates(snapshot(content));
      final control = ReadingExtentEstimates(
        snapshot(
          content.map((text) => text.replaceAll('הֲדַרַן', 'אחרת')).toList(),
        ),
      );
      addTearDown(data.dispose);
      addTearDown(control.dispose);
      data.initializeSynchronously();
      control.initializeSynchronously();
      final item = continuous ? 0 : 1;
      final before = data.estimate(item, 1000, _metrics);
      expect(before - control.estimate(item, 1000, _metrics), 30);
      data.update(snapshot(['', '', ''], loaded: [false, false, false]));
      expect((await data.refresh()).ranges, isEmpty);
      expect(data.estimate(item, 1000, _metrics), before);
    }
  });

  test('עדכון חלקי ממפה רווחי סיום חזרה לאינדקסים הנכונים', () async {
    final identity = Object();
    final original = List.filled(8, 'סיום הפרק');
    ReadingSegments snapshot(List<String> text, int version) => ReadingSegments(
      layout: ReadingLayout.identity(text.length),
      content: text,
      readerIdentity: identity,
      contentVersion: version,
      contentChanges: version == 2
          ? ContentLineChanges(
              fromVersion: 1,
              ranges: [(first: 2, last: 3), (first: 6, last: 6)],
            )
          : null,
    );
    final data = ReadingExtentEstimates(snapshot(original, 1));
    addTearDown(data.dispose);
    data.initializeSynchronously();
    final changed = List<String>.of(original)
      ..[3] = _hadran
      ..[6] = _hadran;
    data.update(snapshot(changed, 2));
    expect((await data.refresh()).full, isFalse);
    for (var line = 0; line < original.length; line++) {
      expect(
        data.estimate(line, 1000, _metrics),
        line == 3 || line == 6 ? 64 : 34,
      );
    }
  });

  test(
    'שינוי סיווג ללא שינוי אורך מרענן את הגובה; ספר חדש מנקה את הרווח',
    () async {
      final identity = Object();
      ReadingSegments snapshot(String text, {Object? reader}) =>
          ReadingSegments(
            layout: const ReadingLayout.identity(1),
            content: [text],
            readerIdentity: reader ?? identity,
          );
      final data = ReadingExtentEstimates(snapshot(_hadran));
      addTearDown(data.dispose);
      await data.refresh();
      expect(data.estimate(0, 1000, _metrics), 64);
      final plain = _hadran.replaceAll('הֲדַרַן', 'אחרת');
      expect(visibleReadingCharCount(plain), visibleReadingCharCount(_hadran));
      data.update(snapshot(plain));
      expect((await data.refresh()).full, isTrue);
      expect(data.estimate(0, 1000, _metrics), 34);
      data.update(snapshot(_hadran));
      await data.refresh();
      expect(data.estimate(0, 1000, _metrics), 64);
      data.update(snapshot('טקסט אחר', reader: Object()));
      await data.refresh();
      expect(data.estimate(0, 1000, _metrics), 34);
    },
  );
}
