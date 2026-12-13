import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bridge/plugin_reader_copy_api.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

void main() {
  test('missing options inherit the native copy profile and headers', () {
    final options = parseReaderSelectionCopyOptions({});
    expect(options.profile, TextDisplayPatch.empty);
    expect(options.headers, isNull);
    expect(options.plainTextOnly, isFalse);
  });

  test('explicit options are request-local partial profile values', () {
    final options = parseReaderSelectionCopyOptions({
      'profile': {
        'nikud': 'hide',
        'teamim': 'followNikud',
        'punctuation': 'hide',
        'holyName': 'doubleYod',
        'anchorMarkers': 'hide',
        'divineNames': 'substitute',
      },
      'headers': 'none',
      'plainTextOnly': true,
    });
    expect(
      options.profile,
      const TextDisplayPatch(
        nikud: MarkVisibility.hide,
        teamim: TeamimVisibility.followNikud,
        punctuation: MarkVisibility.hide,
        holyName: HolyNameDisplay.doubleYod,
        anchorMarkers: MarkVisibility.hide,
        divineNames: DivineNamesDisplay.substitute,
      ),
    );
    expect(options.headers, 'none');
    expect(options.plainTextOnly, isTrue);
  });

  for (final headers in ['none', 'book_name', 'book_and_path']) {
    test('accepts native header choice $headers', () {
      expect(
        parseReaderSelectionCopyOptions({'headers': headers}).headers,
        headers,
      );
    });
  }

  for (final entry in <String, Map<String, dynamic>>{
    'caller text': {'text': 'untrusted'},
    'caller range': {'startLine': 0, 'endLine': 10},
    'caller book': {'bookId': 7},
    'null profile': {'profile': null},
    'list profile': {'profile': []},
    'non-string profile key': {
      'profile': {1: 'hide'},
    },
    'unknown profile field': {
      'profile': {'unknown': 'hide'},
    },
    'unknown visibility': {
      'profile': {'nikud': 'none'},
    },
    'null visibility': {
      'profile': {'nikud': null},
    },
    'boolean visibility': {
      'profile': {'nikud': false},
    },
    'unknown header': {'headers': 'custom'},
    'null header': {'headers': null},
    'string boolean': {'plainTextOnly': 'true'},
    'null boolean': {'plainTextOnly': null},
  }.entries) {
    test('rejects ${entry.key} instead of silently changing policy', () {
      expect(
        () => parseReaderSelectionCopyOptions(entry.value),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'code',
            contains('error.invalid_params'),
          ),
        ),
      );
    });
  }
}
