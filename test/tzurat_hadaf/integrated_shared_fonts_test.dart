import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/integrated_page_database.dart';

import 'integrated_page_test_support.dart';

void main() {
  late IntegratedPageFixture fixture;
  final regular = Uint8List.fromList([0, 1, 2, 3]);
  final updated = Uint8List.fromList([4, 5, 6, 7]);
  String hash(Uint8List data) => sha256.convert(data).toString();

  void shareFontData() {
    fixture.db.execute(
      'CREATE TABLE fixed_page_font_data(sha256 TEXT NOT NULL PRIMARY KEY,data BLOB NOT NULL)',
    );
    fixture.db.execute(
      'INSERT INTO fixed_page_font_data SELECT sha256,data FROM fixed_page_font GROUP BY sha256',
    );
    fixture.db.execute('ALTER TABLE fixed_page_font DROP COLUMN data');
  }

  Uint8List load(String edition, {String name = 'Face'}) {
    final face =
        fixture.index.fonts[jsonEncode([edition, 'הלכות תשובה'])]![name]!;
    return loadIntegratedFont(
      fixture.path,
      face.editionId,
      face.name,
      face.sha256,
    );
  }

  setUp(() => fixture = IntegratedPageFixture());
  tearDown(() => fixture.close());

  test('two editions resolve their bindings to one shared font blob', () {
    fixture.edition('other');
    fixture.font('Face', regular);
    fixture.font('Face', regular, edition: 'other');
    shareFontData();

    expect(
      fixture.db
          .select('SELECT COUNT(*) AS n FROM fixed_page_font_data')
          .single['n'],
      1,
    );
    expect(load('rambam'), regular);
    expect(load('other'), regular);
  });

  test(
    'the same font name can select different shared versions by edition',
    () {
      fixture.edition('other');
      fixture.font('Face', regular);
      fixture.font('Face', updated, edition: 'other');
      shareFontData();

      expect(load('rambam'), regular);
      expect(load('other'), updated);
      expect(
        () => loadIntegratedFont(fixture.path, 'other', 'Face', hash(regular)),
        throwsStateError,
      );
    },
  );

  test('bold bindings remain specific to each edition with shared data', () {
    fixture.edition('other');
    fixture.font('Face', regular, boldName: 'Bold');
    fixture.font('Bold', updated);
    fixture.font('Face', regular, edition: 'other');
    shareFontData();

    final fonts = fixture.index.fonts;
    expect(
      fonts[jsonEncode(['rambam', 'הלכות תשובה'])]!['Face']!.boldSha256,
      hash(updated),
    );
    expect(
      fonts[jsonEncode(['other', 'הלכות תשובה'])]!['Face']!.boldSha256,
      isNull,
    );
    expect(load('rambam', name: 'Bold'), updated);
  });

  test('corrupt shared bytes are rejected for all editions using the blob', () {
    fixture.edition('other');
    fixture.font('Face', regular);
    fixture.font('Face', regular, edition: 'other');
    shareFontData();
    fixture.db.execute('UPDATE fixed_page_font_data SET data=?', [updated]);

    for (final edition in ['rambam', 'other']) {
      expect(() => load(edition), throwsStateError);
    }
  });

  test('a missing shared blob is rejected without hiding the binding', () {
    fixture.font('Face', regular);
    shareFontData();
    fixture.db.execute('DELETE FROM fixed_page_font_data');

    expect(fixture.index.fonts.values.single.keys, ['Face']);
    expect(() => load('rambam'), throwsStateError);
  });

  test('legacy per-edition bytes remain readable without the shared table', () {
    fixture.font('Face', regular);
    expect(load('rambam'), regular);
  });

  test(
    'a shared table never falls back to valid legacy bytes on corruption',
    () {
      fixture.font('Face', regular);
      fixture.db.execute(
        'CREATE TABLE fixed_page_font_data(sha256 TEXT NOT NULL PRIMARY KEY,data BLOB NOT NULL)',
      );
      fixture.db.execute('INSERT INTO fixed_page_font_data VALUES(?,?)', [
        hash(regular),
        updated,
      ]);

      expect(() => load('rambam'), throwsStateError);
    },
  );

  test('shared font bytes must still be pinned in the edition recipe', () {
    fixture.font('Face', regular, pin: hash(updated));
    shareFontData();

    expect(fixture.index.fonts, isEmpty);
    expect(
      () => loadIntegratedFont(fixture.path, 'rambam', 'Face', hash(regular)),
      throwsStateError,
    );
  });
}
