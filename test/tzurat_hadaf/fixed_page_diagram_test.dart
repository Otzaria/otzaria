import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'integrated_page_test_support.dart';

void main() {
  late IntegratedPageFixture fixture;
  setUp(() => fixture = IntegratedPageFixture());
  tearDown(() => fixture.close());

  void storeDiagram({bool corrupt = false}) {
    final payload = fixture.payload()..['v'] = 2;
    final element = (payload['els'] as List).single as Map<String, Object>;
    element.addAll({
      'c': ['diagram'],
      'l': 10,
      'diagram': {
        'w': 3,
        'h': 2,
        'bits': corrupt ? '????' : 'oOA=',
        'source': 'https://hebrewbooks.org/pdfpager.aspx?req=40448&pgnum=67',
      },
    });
    final text = jsonEncode(payload);
    fixture.db.execute('UPDATE fixed_page_page SET payload=?,payloadSha256=?', [
      text,
      DafSourceCoverage.textHash(text),
    ]);
  }

  test('integrated repository loads a v2 figure with unchanged verified source coverage', () async {
    storeDiagram();
    final repository = await TalmudDafRepository.acquire(fixture.path);
    addTearDown(repository.release);
    final ref = repository.pages(repository.tracts.single.name).single;
    final page = await repository.load(ref);
    expect(page.elements.single.diagram!.bits, [160, 224]);
    expect(repository.coverage!.verify(page), hasLength(3));
    expect(DafTextIndex(page).fragments, isEmpty);
    final prepared = DafPreparedPage.prepare(page);
    addTearDown(prepared.dispose);
    expect(prepared.semanticsText, page.elements.single.text);
  });

  test(
    'a corrupt figure is rejected even when its payload hash matches',
    () async {
      storeDiagram(corrupt: true);
      final repository = await TalmudDafRepository.acquire(fixture.path);
      addTearDown(repository.release);
      final ref = repository.pages(repository.tracts.single.name).single;
      await expectLater(
        repository.load(ref),
        throwsA(isA<DafFormatException>()),
      );
    },
  );
}
