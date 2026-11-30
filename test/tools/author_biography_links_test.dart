import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';

void main() {
  const ids = {'מחבר א': 'Q1', 'מחבר ב': 'Q2'};
  const record = {
    'fullName': 'רבי מחבר ב״ר אביו [כינוי]',
    'years': 'ה׳תק״ס–ה׳תר״ל',
    'sourceKey': 'explicit-person-key',
  };

  String mapping({Object? details}) => jsonEncode({
    'version': 1,
    'authors': ids,
    'displayDetails': ?details,
  });

  test('v1 without display records keeps the original ID map', () {
    final catalog = AuthorBiographyLinks.decodeCatalog(mapping());
    expect(catalog.biographyIds, ids);
    expect(catalog.displayDetails, isEmpty);
    expect(AuthorBiographyLinks.decode(mapping()), ids);
  });

  test('the extension changes neither IDs nor exact name matching', () {
    final text = mapping(details: {'מחבר א': record});
    final catalog = AuthorBiographyLinks.decodeCatalog(text);
    expect(AuthorBiographyLinks.decode(text), ids);
    expect(catalog.displayDetails.keys, ['מחבר א']);
    final author = catalog.displayDetails['מחבר א']!;
    expect(author.fullName, record['fullName']);
    expect(author.years, record['years']);
    expect(author.sourceKey, record['sourceKey']);
    expect(catalog.displayDetails['מחבר'], isNull);
    expect(catalog.displayDetails['explicit-person-key'], isNull);
  });

  test('a display record may omit years', () {
    final noYears = Map<String, Object>.from(record)..remove('years');
    final catalog = AuthorBiographyLinks.decodeCatalog(
      mapping(details: {'מחבר א': noYears}),
    );
    expect(catalog.displayDetails['מחבר א']?.fullName, record['fullName']);
    expect(catalog.displayDetails['מחבר א']?.years, isNull);
  });

  test('incomplete optional records leave valid biography IDs usable', () {
    for (final broken in [
      {'sourceKey': 'person'},
      {'fullName': 'name'},
      {...record, 'fullName': ''},
      {...record, 'sourceKey': '  '},
      {...record, 'years': 5777},
      'not an object',
    ]) {
      final catalog = AuthorBiographyLinks.decodeCatalog(
        mapping(details: {'מחבר א': broken, 'מחבר ב': record}),
      );
      expect(catalog.biographyIds, ids);
      expect(catalog.displayDetails.keys, ['מחבר ב']);
    }
  });

  test('an unreadable optional field leaves the original format usable', () {
    final catalog = AuthorBiographyLinks.decodeCatalog(mapping(details: 1));
    expect(catalog.biographyIds, ids);
    expect(catalog.displayDetails, isEmpty);
  });

  test('invalid required ID data still fails validation', () {
    for (final invalid in [
      {'version': 2, 'authors': ids},
      {'version': 1},
      {
        'version': 1,
        'authors': {'מחבר א': 1},
      },
    ]) {
      expect(
        () => AuthorBiographyLinks.decodeCatalog(jsonEncode(invalid)),
        throwsFormatException,
      );
    }
  });
}
