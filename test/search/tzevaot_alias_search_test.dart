import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

import '../support/recording_search_engine.dart';
import '../support/search_engine_test_init.dart';

const _alias = 'צבקות';
const _original = '\u05E6\u05D1\u05D0\u05D5\u05EA';
const _sourceLine = 'כה אמר $_original שובו אלי $_original';

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  test('tzevaot alias preserves vowels and usage letters', () {
    expect(holyNameForPlaceholderWord(_alias), _original);
    expect(holyNameForPlaceholderWord('וב$_alias'), 'וב$_original');
    expect(
      holyNameForPlaceholderWord('לִצְבָקוֹת'),
      'לִ\u05E6ְ\u05D1ָ\u05D0\u05D5ֹ\u05EA',
    );
  });

  test('tzevaot alias does not reinterpret ordinary or longer words', () {
    for (final word in [
      'אבג$_alias',
      '$_aliasים',
      '${_alias}2',
      'קל',
      'קה',
    ]) {
      expect(holyNameForPlaceholderWord(word), isNull, reason: word);
    }
  });

  group('tzevaot search consumers', () {
    test('alternatives preserve existing words and are idempotent', () {
      const existing = {
        0: ['דבר'],
        1: ['מלאכים'],
      };
      final expanded = withHolyNameAlternatives('אמר $_alias', existing);
      expect(expanded, {
        0: ['דבר'],
        1: ['מלאכים', _original],
      });
      expect(existing[1], ['מלאכים']);
      expect(withHolyNameAlternatives('אמר $_alias', expanded), expanded);
    });

    test('advanced alternatives retain the typed vocalization', () {
      expect(withHolyNameAlternatives('לִצְבָקוֹת', const {}), {
        0: ['לִ\u05E6ְ\u05D1ָ\u05D0\u05D5ֹ\u05EA'],
      });
    });

    test(
      'exact gateway request retains its query and adds the source word',
      () async {
        final engine = RecordingSearchEngine();
        await const SearchEngineGateway().search(
          engine,
          const SearchEngineRequest(query: _alias, facets: ['/']),
        );
        expect(engine.lastRequest!.query, _alias);
        expect(engine.lastRequest!.searchMode, SearchMode.advanced);
        expect(engine.lastRequest!.alternativeWords, {
          0: [_original],
        });
      },
    );

    test(
      'negative and positive aliases retain advanced search options',
      () async {
        final engine = RecordingSearchEngine();
        await const SearchEngineGateway().search(
          engine,
          const SearchEngineRequest(
            query: 'אמר $_alias',
            negativeQuery: 'ל$_alias',
            facets: ['/'],
            searchMode: SearchMode.advanced,
            distance: 3,
            anyOrder: true,
          ),
        );
        final request = engine.lastRequest!;
        expect(request.query, 'אמר $_alias');
        expect(request.negativeQuery, 'ל$_alias');
        expect(request.alternativeWords, {
          1: [_original],
        });
        expect(request.negativeAlternativeWords, {
          0: ['ל$_original'],
        });
        expect(request.distance, 3);
        expect(request.anyOrder, isTrue);
      },
    );

    test(
      'fuzzy requests and ordinary short words keep their meaning',
      () async {
        final engine = RecordingSearchEngine();
        for (final request in const [
          SearchEngineRequest(
            query: _alias,
            facets: ['/'],
            searchMode: SearchMode.fuzzy,
          ),
          SearchEngineRequest(query: 'קל קה', facets: ['/']),
        ]) {
          await const SearchEngineGateway().search(engine, request);
          expect(identical(engine.lastRequest, request), isTrue);
        }
      },
    );

    for (final wholeWord in [true, false]) {
      test('literal alias reaches both spellings wholeWord=$wholeWord', () {
        final pattern = buildLiteralPattern('ל$_alias', wholeWord: wholeWord)!;
        expect(pattern.regExp.hasMatch('אמר ל$_original'), isTrue);
        expect(pattern.regExp.hasMatch('אמר ל$_alias'), isTrue);
        expect(pattern.regExp.hasMatch('אמר למלך'), isFalse);
      });
    }

    test('literal word boundaries reject suffixes and unrelated prefixes', () {
      final whole = buildLiteralPattern(_alias)!;
      expect(whole.regExp.hasMatch('$_originalים'), isFalse);
      expect(whole.regExp.hasMatch('אבג$_original'), isFalse);
      final longer = buildLiteralPattern('$_aliasים', wholeWord: false)!;
      expect(longer.regExp.hasMatch('$_originalים'), isFalse);
      expect(longer.regExp.hasMatch('$_aliasים'), isTrue);
    });

    test('qere and repeated aliases retain their individual offsets', () {
      final pattern = buildLiteralPattern('($_alias) [מלך] $_alias $_alias')!;
      expect(
        pattern.regExp.hasMatch('($_alias) [מלך] $_original $_alias'),
        isTrue,
      );
      expect(
        pattern.regExp.hasMatch('($_alias) [מלך] $_alias $_original'),
        isTrue,
      );
      expect(
        pattern.regExp.hasMatch('($_original) [מלך] $_original $_original'),
        isFalse,
      );
    });

    test(
      'in-book alias scan retains occurrence offsets and source snippets',
      () async {
        final results = await searchInContent(
          content: const [_sourceLine, _alias, '$_aliasים', 'קל'],
          query: _alias,
        );
        expect(
          results.map((r) => (r.index, r.matchOffset)),
          [(0, 7), (0, 22), (1, 0)],
          reason: 'The alias must find both original occurrences and retain their source offsets.',
        );
        expect(
          results.take(2).every((r) => r.snippet.contains(_original)),
          isTrue,
        );
        expect(results.every((r) => r.query == _alias), isTrue);
        expect(results.first.lineLength, 27);
      },
    );

    test('alias highlighter selects both original word ranges', () {
      expect(computeHighlightRanges(_sourceLine, _alias), [
        [7, 12],
        [22, 27],
      ], reason: 'The alias must highlight the two original source ranges.');
    });

    List<String> highlightedDisplayWords(String query) {
      final spans =
          (DivineNameSpansBuilder()
                ..add(0, 7, 12, DivineNameKind.tzevaot)
                ..add(0, 22, 27, DivineNameKind.tzevaot))
              .build();
      final output = TextRendererService.processText(
        injectDivineNameMarkers(_sourceLine, spans, 0),
        RenderSettings(
          searchText: query,
          substituteDivineNames: true,
          formatParentheses: false,
        ),
      );
      return html
          .parseFragment(output)
          .querySelectorAll('span')
          .where(
            (span) =>
                (span.attributes['style'] ?? '').contains('otzaria-search-hit'),
          )
          .map((span) => span.text)
          .toList();
    }

    test('alias highlights the marked names after display substitution', () {
      expect(
        highlightedDisplayWords(_alias),
        [_alias, _alias],
        reason:
            'The alias highlights must survive marked display substitution.',
      );
    });

    test('original query still highlights the substituted display', () {
      expect(highlightedDisplayWords(_original), [_alias, _alias]);
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}
