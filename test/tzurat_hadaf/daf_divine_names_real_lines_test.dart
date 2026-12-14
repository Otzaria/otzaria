import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/book_common/utils/link_anchor_markers.dart'
    show visibleCharCount;
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_divine_names.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

typedef _Line = ({
  String title,
  int line,
  int charCount,
  String stored,
  String visible,
  List<DivineNameSpan> spans,
});

// שורות אמיתיות מ-seforim.db: ברכות ב. עם רש"י ותוספות, ושורות שיש בהן שמות.
List<_Line> _lines() {
  final json = jsonDecode(
    File(
      'test/tzurat_hadaf/fixtures/berakhot_source_lines.json',
    ).readAsStringSync(),
  );
  return [
    for (final l in json['lines'] as List)
      (
        title: l['title'] as String,
        line: l['line'] as int,
        charCount: l['charCount'] as int,
        stored: l['html'] as String,
        visible: html.parseFragment(l['html'] as String).text ?? '',
        spans: [
          for (final s in l['spans'] as List)
            () {
              final start = (s as List)[0] as int;
              final d = decodeDivineNameSpan(start, s[1] as int);
              return (start: start, end: d.end, kind: d.kind);
            }(),
        ],
      ),
  ];
}

DafPage _page(List<List<DafRun>> elements, int sources) => DafPage(
  tract: 'ברכות',
  page: 'ב-א',
  width: 1000,
  height: 1500,
  boldEm: 1,
  leadEm: 1,
  sources: [for (var i = 0; i < sources; i++) 'src$i'],
  sourceDetails: [
    for (var i = 0; i < sources; i++) DafTextSource(ref: 'src$i'),
  ],
  elements: [
    for (final runs in elements)
      DafElement(classes: const ['line', 'g'], runs: runs),
  ],
);

/// המילה של כל תו ב-[text] כפי שהחבילה סופרת אותה מ-firstWord (רווח: null).
List<int?> _packageWords(String text) {
  final index = DafTextIndex(
    _page([
      [DafRun(text, const [], const DafRunSource(0, 0))],
    ], 1),
  );
  final out = List<int?>.filled(text.length, null);
  for (var w = 0; ; w++) {
    final ranges = index.rangesForSource(
      sourceIndex: 0,
      wordStart: w,
      wordEnd: w + 1,
    );
    if (ranges.isEmpty) return out;
    for (final r in ranges) {
      for (var i = r.start; i < r.end; i++) {
        out[i] = w;
      }
    }
  }
}

void main() {
  final lines = _lines();

  test('הטקסט הגלוי תואם את line.charCount ואת ספירת התווים של המסד', () {
    for (final l in lines) {
      expect(l.visible.length, l.charCount, reason: '${l.title} ${l.line}');
      expect(visibleCharCount(l.stored), l.charCount);
    }
  });

  test('המילים של הטקסט הגלוי של הקורא זהות לספירת החבילה', () {
    var checked = 0;
    for (final l in lines) {
      final package = _packageWords(l.visible);
      final expected = <String>[];
      for (var i = 0; i < package.length; i++) {
        final w = package[i];
        if (w == null) continue;
        if (w == expected.length) expected.add('');
        expected[w] += l.visible[i];
      }
      final ours = RegExp(r'\S+')
          .allMatches(text.stripHtmlIfNeeded(l.stored))
          .map((m) => m[0]!)
          .toList();
      expect(ours, expected, reason: '${l.title} ${l.line}');
      checked += expected.length;
    }
    expect(checked, greaterThan(1000));
  });

  test('מופעי המסד נופלים על השם, במילה ובאות הנכונות', () {
    var names = 0;
    for (final l in lines.where((l) => l.spans.isNotEmpty)) {
      final package = _packageWords(l.visible);
      final found = divineNameWords(l.stored, l.spans);
      expect(found, hasLength(l.spans.length));
      for (var k = 0; k < l.spans.length; k++) {
        final span = l.spans[k], word = found[k];
        expect(word.word, package[span.start]);
        final wordStart = package.indexOf(word.word);
        final before = l.visible
            .substring(wordStart, span.start)
            .codeUnits
            .where(isHebrewLetter);
        expect(word.letter, before.length, reason: '${l.title} ${l.line}');
        names++;
      }
    }
    expect(names, 10);
  });

  test('בעמוד שריצותיו נחתכות כמו במחולל, השם מוחלף במקומו בלבד', () {
    const profile = TextDisplayProfile(
      holyName: HolyNameDisplay.asIs,
      divineNames: DivineNamesDisplay.substitute,
    );
    final opening = lines.first.visible;
    for (final l in lines.where((l) => l.spans.isNotEmpty)) {
      final package = _packageWords(l.visible);
      // ריצות של שלוש מילים, ריצה מודגשת שנחתכת באמצע המילה הראשונה,
      // ושבירת שורה באמצע; לפניהן שורה ממקור אחר.
      final cuts = <int>{0, 2};
      final starts = [
        for (var i = 0; i < l.visible.length; i++)
          if (package[i] != null && (i == 0 || package[i - 1] == null)) i,
      ];
      for (var k = 3; k < starts.length; k += 3) {
        cuts.add(starts[k]);
      }
      final sorted = (cuts..add(l.visible.length)).toList()..sort();
      final runs = <DafRun>[];
      for (var c = 0; c + 1 < sorted.length; c++) {
        final a = sorted[c], b = sorted[c + 1];
        if (a >= b) continue;
        final first = package.indexed
            .skip(a)
            .firstWhere((e) => e.$2 != null, orElse: () => (a, 0))
            .$2!;
        runs.add(
          DafRun(l.visible.substring(a, b), [
            if (c == 0) 'b',
          ], DafRunSource(1, first)),
        );
      }
      final half = runs.length ~/ 2;
      final page = _page([
        [DafRun(opening, const [], const DafRunSource(0, 0))],
        runs.sublist(0, half),
        runs.sublist(half),
      ], 2);

      final shown = applyDafTextProfile(
        page,
        profile,
        divineNames: {1: divineNameWords(l.stored, l.spans)},
      );

      var expected = l.visible;
      for (final span in l.spans.reversed) {
        final inner = expected.substring(span.start, span.end);
        final form = resolveDivineNameMarkers(
          '${divineNameMarkerOpen(span.kind)}$inner</span>',
          substituteOtherNames: true,
        );
        expect(form, isNot(inner));
        expected = expected.replaceRange(span.start, span.end, form);
      }
      final texts = [
        for (final e in shown.elements.skip(1))
          for (final r in e.runs) r.text,
      ];
      expect(texts.join(), expected, reason: '${l.title} ${l.line}');
      expect(shown.elements.first.runs.single.text, opening);
      for (var r = 0; r < runs.length; r++) {
        expect(
          RegExp(r'\S+').allMatches(texts[r]).length,
          RegExp(r'\S+').allMatches(runs[r].text).length,
        );
      }
    }
  });
}
