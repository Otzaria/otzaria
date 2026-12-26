import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/embedded_text.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';

/// שורות מהספרייה (כל אחת עם שתי שכנות מכל צד) והמפתחות שהסט שפורסם
/// (`vectors-daas-p256-keyed-v44-20261218123905`) מחזיק להן.
final _published = (jsonDecode(
  File(
    'test/semantic_search/fixtures/embedded_text.json',
  ).readAsStringSync(),
) as List).cast<Map<String, dynamic>>();

void main() {
  for (final (i, sample) in _published.indexed) {
    test('the published key of a line: ${sample['kind']} $i', () {
      final lines = [
        for (final line in (sample['lines'] as List).cast<Map>())
          EmbeddedLine.of(
            lineWithInlineNotes(line['text'] as String, [
              for (final note in (line['notes'] as List? ?? const []))
                (
                  lineIndex: 0,
                  charPos: (note as List)[0] as int,
                  hasMarker: note[1] as bool,
                  body: note[2] as String,
                ),
            ]),
          ),
      ];
      expect(
        [
          for (final (window, text) in embeddedWindows(lines, 2))
            [
              window,
              BigInt.from(
                embeddedTextKey(text),
              ).toUnsigned(64).toRadixString(16).padLeft(16, '0'),
            ],
        ],
        sample['keys'],
      );
    });
  }

  test('an almost empty line has no vector', () {
    expect(embeddedWindows([EmbeddedLine.of('<b>שם:</b>')], 0), isEmpty);
  });
}
