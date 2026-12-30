import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/plugin_highlight_anchor_service.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

void main() {
  const service = PluginHighlightAnchorService();

  test('keeps an exact offset active when source hash is unchanged', () {
    const source = 'לפני מטרה אחרי';
    final result = service.resolve(
      anchor: _anchor(source, 'מטרה'),
      sourceText: source,
    );

    expect(result.status, 'active');
    expect(result.strategy, 'source-hash-offset');
    expect(result.range?.exactText, 'מטרה');
  });

  test('reanchors shifted exact text using its context', () {
    const oldSource = 'פתיחה לפני מטרה אחרי סוף';
    const newSource = 'נוסף בתחילה פתיחה לפני מטרה אחרי סוף';
    final result = service.resolve(
      anchor: _anchor(oldSource, 'מטרה'),
      sourceText: newSource,
    );

    expect(result.status, 'active');
    expect(result.strategy, 'exact-text-and-context');
    expect(
      result.range?.start.grapheme,
      newSource.characters.toList().indexOf('מ'),
    );
    expect(result.range?.sourceTextHash, isNot(_hash(oldSource)));
  });

  test('uses context to choose between repeated exact text', () {
    const oldSource = 'א לפני מטרה אחרי ב ועוד מטרה אחרת';
    const newSource = 'מטרה אחרת וגם א לפני מטרה אחרי ב';
    final result = service.resolve(
      anchor: _anchor(oldSource, 'מטרה'),
      sourceText: newSource,
    );

    expect(result.status, 'active');
    expect(result.strategy, 'exact-text-and-context');
    final start = result.range!.start.grapheme;
    expect(newSource.characters.skip(start).take(4).join(), 'מטרה');
    expect(start, greaterThan(0));
  });

  test(
    'marks repeated text stale when context and occurrence cannot decide',
    () {
      final anchor = _anchor('לפני מטרה אחרי', 'מטרה', occurrenceIndex: 9);
      final result = service.resolve(
        anchor: anchor,
        sourceText: 'מטרה וגם מטרה',
      );

      expect(result.status, 'stale');
      expect(result.range, isNull);
      expect(result.strategy, 'context-changed');
    },
  );

  test('finds one normalized match when nikud changed', () {
    const oldSource = 'אמר שָׁלוֹם לך';
    const newSource = 'נוסף אמר שלום לך';
    final result = service.resolve(
      anchor: _anchor(
        oldSource,
        'שָׁלוֹם',
        normalizationProfile: 'search',
      ),
      sourceText: newSource,
    );

    expect(result.status, 'active');
    expect(result.strategy, 'letters-and-context');
    expect(result.range?.exactText, 'שלום');
  });

  test('a mark survives a nikud change under the strict profile', () {
    final result = service.resolve(
      anchor: _anchor('תנו רבנן שָׁלוֹם רב לאוהבי תורתך', 'שָׁלוֹם'),
      sourceText: 'שנינו: תנו רבנן שלום רב לאוהבי תורתך',
    );

    expect(result.status, 'active');
    expect(result.strategy, 'letters-and-context');
    expect(result.range?.exactText, 'שלום');
  });

  test('a marked word is not the same letters inside a longer word', () {
    final result = service.resolve(
      anchor: _anchor('שנו חכמים כל ישראל', 'כל'),
      sourceText: 'שנו חכמים כלי ישראל',
    );

    expect(result.status, isNot('active'));
    expect(result.range, isNull);
  });

  test('marks missing text as failed_to_anchor', () {
    final result = service.resolve(
      anchor: _anchor('לפני מטרה אחרי', 'מטרה'),
      sourceText: 'טקסט אחר לחלוטין',
    );

    expect(result.status, 'failed_to_anchor');
    expect(result.range, isNull);
    expect(result.confidence, 0);
  });

  test(
    'keeps overlapping exact occurrences when rebuilding a moved anchor',
    () {
      final result = service.resolve(
        anchor: _anchor('🙂פתח אָ🙂אָ', 'אָ🙂אָ', occurrenceIndex: 1),
        sourceText: '#🙂אָ🙂אָ 🙂פתח אָ🙂אָ',
      );

      expect(result.status, 'active');
      expect(result.strategy, 'exact-text-and-context');
      expect(result.range?.start.toJson(), {
        'grapheme': 11,
        'codePoint': 13,
        'utf16': 16,
      });
      expect(result.range?.end.toJson(), {
        'grapheme': 14,
        'codePoint': 18,
        'utf16': 22,
      });
      expect(result.range?.exactText, 'אָ🙂אָ');
      expect(result.range?.occurrenceIndexInSection, 1);
      expect(result.range?.occurrenceCountInSection, 2);
    },
  );

  test('finds a long repeated prefix and rejects a missing suffix', () {
    final prefix = List.filled(200, 'א').join();
    final exact = '$prefixב';
    final anchor = _anchor('ג$exact', exact);
    final result = service.resolve(
      anchor: anchor,
      sourceText: '${List.filled(1000, 'א').join()}ג$exact',
    );

    expect(result.status, 'active');
    expect(result.strategy, 'exact-text-and-context');
    expect(result.range?.start.grapheme, 1001);
    expect(result.range?.end.grapheme, 1202);
    expect(result.range?.occurrenceCountInSection, 1);
    final missing = service.resolve(
      anchor: anchor,
      sourceText: List.filled(1200, 'א').join(),
    );
    expect(missing.status, 'failed_to_anchor');
    expect(missing.strategy, 'text-not-found');
  });

  test(
    'normalized candidates preserve emoji and reject overlapping ambiguity',
    () {
      final result = service.resolve(
        anchor: _anchor('פתיחה אָ🙂ב', 'אָ🙂ב', normalizationProfile: 'search'),
        sourceText: '🙃#פתיחה אַ🙂ב',
      );

      expect(result.status, 'active');
      expect(result.strategy, 'letters-and-context');
      expect(result.range?.start.toJson(), {
        'grapheme': 8,
        'codePoint': 8,
        'utf16': 9,
      });
      expect(result.range?.end.toJson(), {
        'grapheme': 11,
        'codePoint': 12,
        'utf16': 14,
      });
      expect(result.range?.exactText, 'אַ🙂ב');
      expect(result.range?.occurrenceIndexInSection, 0);
      expect(result.range?.occurrenceCountInSection, 1);
      final ambiguous = service.resolve(
        anchor: _anchor('פתיחה אָאָ', 'אָאָ', normalizationProfile: 'search'),
        sourceText: 'פתיחה אאא',
      );
      expect(ambiguous.status, isNot('active'));
    },
  );

  test('a unique positive context wins over the saved occurrence', () {
    final result = service.resolve(
      anchor: _anchor('aXb', 'X'),
      sourceText: '#cXd|aXb',
    );

    expect(result.status, 'active');
    expect(result.range?.start.grapheme, 6);
    expect(result.range?.occurrenceIndexInSection, 1);
  });

  test('מספר המופע אינו מכריע בין מקומות שווים או כשההקשר השתנה', () {
    for (final (saved, now) in [
      ('aaXbb', '#aaXbb|aaXbb'),
      ('aXb', '##X|X'),
      ('X', '#X'),
    ]) {
      for (final occurrence in [0, 1]) {
        final result = service.resolve(
          anchor: _anchor(saved, 'X', occurrenceIndex: occurrence),
          sourceText: now,
        );
        expect(result.status, 'stale', reason: '$saved → $now');
        expect(result.range, isNull);
      }
    }
  });

  test('פסקה שכולה סומנה נמצאת גם כשנוספה לה פתיחה', () {
    const text = 'מאימתי קורין את שמע בערבית';
    final result = service.resolve(
      anchor: _anchor(text, text),
      sourceText: 'משנה א: $text',
    );
    expect(result.status, 'active');
    expect(result.range?.start.grapheme, 8);
  });

  test('אותה מילה בטקסט אחר אינה ההדגשה, גם באותו מקום או באותו מספר מופע', () {
    PluginTextRangeAnchor anchor(String source, int start, int end) =>
        const ReaderSelectionService().buildRangeAnchor(
          text: source,
          startGrapheme: start,
          endGrapheme: end,
          layer: 'source',
          sourceTextHash: _hash(source),
        )!;
    const source = 'אמר רבי יוחנן אמר רב הלכה';
    for (final (range, now) in [
      (anchor(source, 14, 17), 'אמר רבי יוחנן ורב כתב כך'),
      (anchor(source, 0, 3), 'אמר אביי איסורא איכא'),
    ]) {
      final result = service.resolve(anchor: range, sourceText: now);
      expect(result.status, 'stale', reason: now);
      expect(result.range, isNull);
    }
  });
}

PluginTextRangeAnchor _anchor(
  String source,
  String exact, {
  int occurrenceIndex = 0,
  String normalizationProfile = 'strict',
}) {
  final sourceGraphemes = source.characters.toList(growable: false);
  final exactGraphemes = exact.characters.toList(growable: false);
  final start = _indexOf(sourceGraphemes, exactGraphemes);
  final end = start + exactGraphemes.length;
  final beforeStart = (start - 8).clamp(0, start).toInt();
  final afterEnd = (end + 8).clamp(end, sourceGraphemes.length).toInt();
  return PluginTextRangeAnchor(
    layer: 'source',
    sourceTextHash: _hash(source),
    start: _offset(sourceGraphemes, start),
    end: _offset(sourceGraphemes, end),
    exactText: exact,
    beforeText: PluginAnchorContext(
      raw: sourceGraphemes.sublist(beforeStart, start).join(),
      normalized: sourceGraphemes.sublist(beforeStart, start).join(),
      maxGraphemes: 8,
      actualGraphemes: start - beforeStart,
      truncatedAtBoundary: beforeStart == 0,
    ),
    afterText: PluginAnchorContext(
      raw: sourceGraphemes.sublist(end, afterEnd).join(),
      normalized: sourceGraphemes.sublist(end, afterEnd).join(),
      maxGraphemes: 8,
      actualGraphemes: afterEnd - end,
      truncatedAtBoundary: afterEnd == sourceGraphemes.length,
    ),
    occurrenceIndexInSection: occurrenceIndex,
    occurrenceCountInSection: 1,
    normalizationProfile: normalizationProfile,
  );
}

PluginTextOffset _offset(List<String> graphemes, int boundary) {
  final prefix = graphemes.take(boundary).join();
  return PluginTextOffset(
    grapheme: boundary,
    codePoint: prefix.runes.length,
    utf16: prefix.length,
  );
}

int _indexOf(List<String> source, List<String> exact) {
  for (var start = 0; start <= source.length - exact.length; start++) {
    if (source.skip(start).take(exact.length).join() == exact.join()) {
      return start;
    }
  }
  return -1;
}

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
