@Tags(['manual'])
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/data/biographies_codec.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/utils/biography_life_event_formatter.dart';

/// Public v0.3.1 biographies-app.json.gz; pass --tags manual --dart-define=BIO_FILE=...
/// https://github.com/Otzaria/toldot-gedolei-yisrael/releases/tag/v0.3.1
void main() {
  const path = String.fromEnvironment('BIO_FILE');
  test('public biography corpus preserves every source and converts supported precision', () {
    final bytes = File(path).readAsBytesSync();
    expect(
      sha256.convert(bytes).toString(),
      '6e2659c6518e6537a77ec2879f5c237de433d92ad9f50d5b433a016e1abc0cb6',
    );
    final bundle = BiographiesCodec.decode(bytes);
    expect(bundle.entries, hasLength(4305));
    var gregorianOnly = 0;
    var converted = 0;
    var retainedHebrew = 0;
    final unconverted = <String>[];
    for (final biography in bundle.entries) {
      for (final event in [
        biography.born,
        biography.died,
      ].whereType<LifeEvent>()) {
        final before = (
          event.hebrew,
          event.gregorian,
          event.place,
          event.display,
        );
        final displayed = formatBiographyLifeEvent(event);
        expect((
          event.hebrew,
          event.gregorian,
          event.place,
          event.display,
        ), before);
        if (event.hebrew != null) {
          retainedHebrew++;
          expect(displayed, event.display, reason: biography.id);
        } else if (event.gregorian != null) {
          gregorianOnly++;
          if (displayed == event.display) {
            unconverted.add(event.gregorian!);
          } else {
            converted++;
            expect(displayed, startsWith('${event.gregorian} (עברית מחושבת'));
            expect(displayed, contains('לפי שנה בלבד'));
            if (event.place != null) {
              expect(displayed, endsWith(', ${event.place}'));
            }
          }
        } else {
          expect(displayed, event.display);
        }
      }
    }
    expect(gregorianOnly, 567);
    expect(converted, 561);
    expect(retainedHebrew, 5255);
    expect(
      unconverted,
      unorderedEquals([
        'אחרי 982',
        '1345 (או: אחרי 1340)',
        'אחרי 1484',
        'לפני 1489',
        '1580 (או: אחרי 1574)',
        'אחרי 1810 (או: 1815)',
      ]),
    );
  }, skip: path.isEmpty ? 'BIO_FILE for public v0.3.1 not supplied' : false);
}
