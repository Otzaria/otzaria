import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/search_engine_gateway.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

/// אות עילית או תחתית באמצע מילה היא חלק מהמילה גם במנוע, כמו בחיפוש הפשוט
/// בתוך הספר (`cleanLineForSearch`), וגם כשתווים שקופים מפרידים ביניהן.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();
  const controls = [
    0x200B,
    0x200C,
    0x200D,
    0x200E,
    0x200F,
    0x202A,
    0x202B,
    0x202C,
    0x202D,
    0x202E,
    0x2066,
    0x2067,
    0x2068,
    0x2069,
    0xFEFF,
    0x034F,
    0xFB1E,
  ];
  final samples = <(String, String)>[
    for (final c in controls.map(String.fromCharCode)) ...[
      ('מ$c<sup>נ</sup>שה', 'מנשה'),
      ('מ<sup>$cנ</sup>שה', 'מנשה'),
      ('מ<sup>נ$c</sup>שה', 'מנשה'),
      ('מ<sup>נ</sup>$cשה', 'מנשה'),
      ('מ$c<b>$c<SUB>$c<i>$cנ$cַ$c</i>$c</SUB>$c</b>$cשה', 'מנשה'),
      ('מ$c<sup>נ</sup>$cַשה', 'מנשה'),
      ('מ$c<sup>נ$cש</sup>ה', 'מ נש ה'),
      ('מ$c <sup>נ</sup>$cשה', 'מ נ שה'),
      ('מ$c<sup>נ</sup> $cשה', 'מ נ שה'),
      ('מ$c<br><sup>נ</sup>$cשה', 'מ נ שה'),
      ('מ$c<sup>נ</sup><br>$cשה', 'מ נ שה'),
      ('מ$c<sup><b>נ<br></b></sup>$cשה', 'מ נ שה'),
      ('מ$c<sup class="footnote-marker">נ</sup>$cשה', 'מ שה'),
      ('מ$c<sup>נ</sub>$cשה', 'מ נ שה'),
      ('ַ$c<sup>נ</sup>$cשה', 'נ שה'),
    ],
  ];
  late SeforimTestLibrary fixture;

  setUpAll(() async {
    if (!ready) return;
    fixture = await SeforimTestLibrary.create([
      TestLibraryBook(1, 'ספר', [for (final (html, _) in samples) html]),
    ]);
  });

  tearDownAll(() async {
    if (ready) await fixture.dispose();
  });

  for (final word in ['מנשה', 'נש', 'שה']) {
    test('המנוע מפריד מילים כמו החיפוש הפשוט: $word', () async {
      final results = await fixture.repository.searchTexts(
        SearchEngineRequest(
          query: word,
          facets: const ['/'],
          limit: samples.length,
        ),
      );
      final found = {for (final hit in results) hit.segment.toInt()};
      for (final (index, (html, expected)) in samples.indexed) {
        expect(
          found.contains(index),
          expected.split(' ').contains(word),
          reason: '${html.codeUnits.map((c) => c.toRadixString(16))}',
        );
      }
    }, skip: ready ? false : searchEngineSkipReason);
  }
}
