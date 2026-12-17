import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

// אורקלים: המימושים מבוססי-הרגקס, שהמימוש הנוכחי חייב להחזיר בדיוק כמוהם.
final RegExp _oracleCantillation = RegExp('[֑-֯]');
final RegExp _oracleVowels = RegExp('[ְ-ׇּֿׁׂׅׄ]');

final RegExp _oraclePasekRun = RegExp(
  '[ \u00A0\u2009׀]*׀[ \u00A0\u2009׀]*',
);
final RegExp _oracleRegularSpace = RegExp('[ \u00A0]');

/// רצף רווחים עם פסק (#6935) הופך לרווח יחיד: הרווח הרגיל הראשון, או ' '.
String _oracleCollapsePasek(String s) => s.replaceAllMapped(
  _oraclePasekRun,
  (m) => _oracleRegularSpace.firstMatch(m[0]!)?[0] ?? ' ',
);

String _oracleRemoveTeamim(String s) => _oracleCollapsePasek(
  s
      .replaceAll('־', ' ')
      .replaceAll('ֽ', '')
      .replaceAll(_oracleCantillation, ''),
);

String _oracleRemoveNikudOnly(String s) => s.replaceAll(_oracleVowels, '');

const _vocalizedLine =
    '<b>בְּרֵאשִׁ֖ית</b> בָּרָ֣א אֱלֹהִ֑ים אֵ֥ת הַשָּׁמַ֖יִם, וְאֵ֥ת הָאָֽרֶץ׃ '
    'וַיֹּ֥אמֶר יְהוָ֖ה אֶל־מֹשֶׁ֣ה לֵּאמֹ֑ר ׀ דַּבֵּ֞ר אֶל־בְּנֵ֣י יִשְׂרָאֵ֗ל | '
    'רש"י: אין המקרא הזה אומר אלא דרשני (ע"ש.) וכו\' 😀 abc.';

void main() {
  final functions =
      <String, (String Function(String), String Function(String))>{
        'removeTeamim': (removeTeamim, _oracleRemoveTeamim),
        'removeNikudOnly': (removeNikudOnly, _oracleRemoveNikudOnly),
      };

  for (final MapEntry(key: name, value: (current, oracle))
      in functions.entries) {
    group(name, () {
      test('identical to the regex oracle on edge and random input', () {
        final inputs = <String>[
          '',
          _vocalizedLine,
          oracle(_vocalizedLine),
          // כל הרצף — רווחים, מקפים, פסקים וטעם שנמחק — הופך לרווח יחיד.
          ' ׀ ׀׀־׀־ ׀ ֑׀׀',
          // ניקוד נשאר ומפריד בין רצפים; | אינו רווח כאן.
          'א ׀ְ׀ ב|׀|',
          'א\u2009\u00A0׀ ב',
          'א\u2009ב ׀',
          '֐ְּֽ֑֯־ֿ׀׃׆ׇ׈',
          'a\u{1F600}bְ',
        ];
        final random = Random(7);
        const pool = [
          0x20, 0x7C, 0x41, 0x00A0, 0x2009, 0x05BE, 0x05C0, 0x05D0, //
          0xD83D,
        ];
        for (var i = 0; i < 5000; i++) {
          final length = random.nextInt(40);
          inputs.add(
            String.fromCharCodes([
              for (var j = 0; j < length; j++)
                random.nextBool()
                    ? 0x0588 + random.nextInt(0x48)
                    : pool[random.nextInt(pool.length)],
            ]),
          );
        }
        for (final input in inputs) {
          expect(current(input), oracle(input), reason: '${input.codeUnits}');
        }
      });

      test('clean text retains the original instance', () {
        for (final input in [
          '',
          String.fromCharCodes(List.generate(256, (i) => i)),
          'café | plain text ÿ' * 30000,
          oracle(_vocalizedLine),
          'עברית 😀 \uD800',
        ]) {
          expect(identical(current(input), input), isTrue);
        }
      });

      test('all UTF16 code units are identical to the regex oracle', () {
        final input = String.fromCharCodes(List.generate(0x10000, (i) => i));
        expect(current(input), oracle(input));
      });
    });
  }
}
