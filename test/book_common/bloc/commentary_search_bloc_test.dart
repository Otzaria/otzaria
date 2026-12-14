import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/bloc/commentary_search_bloc.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import '../../support/search_engine_test_init.dart';

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  CommentarySearchBloc build() =>
      CommentarySearchBloc(keyOf: (link) => link.path2);
  void request(
    CommentarySearchBloc bloc,
    List<Link>? links,
    String query, {
    TextDisplayProfile profile = TextDisplayProfile.defaults,
    bool includeSnippets = true,
  }) => bloc.requestSearch(
    links: links,
    query: query,
    displayProfile: profile,
    includeSnippets: includeSnippets,
  );

  group('בעלות משותפת על חיפוש מפרשים', () {
    test('מחשֵב מפתחות פעם אחת ושומר מופעים כפולים בסדר התצוגה', () async {
      var keyReads = 0;
      final bloc = CommentarySearchBloc(
        keyOf: (_) {
          keyReads++;
          return 'משותף';
        },
      );
      addTearDown(bloc.close);
      final links = [
        _Link('ראשון', Future.value('אמר אמר')),
        _Link('שני', Future.value('אמר אמר')),
      ];
      final initial = bloc.stream.firstWhere((state) => state.total == 2);
      request(bloc, links, 'אמר');
      final state = await initial;
      expect(state.countsByPath, {'שני': 2});
      expect(state.snippets.map((s) => s.path), ['ראשון', 'שני']);
      expect(state.snippets.map((s) => s.globalIndex), [0, 2]);

      final updated = bloc.stream.firstWhere((state) => state.total == 3);
      bloc.add(
        CommentarySearchReported(
          generation: bloc.generation,
          key: 'משותף',
          count: 3,
        ),
      );
      expect((await updated).snippets.map((s) => s.globalIndex), [0, 3]);

      final countsOnly = bloc.stream.firstWhere((state) => state.total == 2);
      request(bloc, links, 'אמר', includeSnippets: false);
      final countsOnlyState = await countsOnly;
      expect(countsOnlyState.countsByPath, {'שני': 2});
      expect(countsOnlyState.snippets, isEmpty);
      expect(keyReads, links.length);
    });

    test('בקשה שקולה שומרת תוצאות ותחום חדש מבטל אותן מיד', () async {
      final bloc = build();
      addTearDown(bloc.close);
      final link = _Link('ראשון', Future.value('אמר אמר'));
      final complete = bloc.stream.firstWhere(
        (state) => !state.isSearching && state.total == 2,
      );
      request(bloc, [link], 'אמר');
      expect(bloc.currentSearch, isNull);
      final first = await complete;

      request(bloc, [link], 'אמר');
      expect(bloc.currentSearch, same(first));

      final loading = bloc.stream.firstWhere((state) => state.isSearching);
      request(bloc, null, 'אמר');
      expect(bloc.currentSearch, isNull);
      expect((await loading).total, 0);

      final failedRead = Completer<String>();
      final finished = bloc.stream.firstWhere(
        (state) => !state.isSearching && state.counts.containsKey('שני'),
      );
      final read = Completer<void>();
      request(bloc, [
        _Link('שני', failedRead.future, onRead: read.complete),
      ], 'אמר');
      await read.future;
      failedRead.completeError(StateError('טעינת קישור נכשלה'));
      expect((await finished).total, 0);
    });

    blocTest<CommentarySearchBloc, CommentarySearchState>(
      'טוען גם פריטים שלא נבנו ומפרסם ספירות וקטעים עם אותם היסטים',
      build: build,
      act: (bloc) async {
        final completed = bloc.stream.firstWhere(
          (state) =>
              state.counts.containsKey('ראשון') &&
              state.counts.containsKey('שני'),
        );
        request(bloc, [
          _Link('ראשון', Future.value('<b>וַיֹּאמֶר</b> משה אמר משה')),
          _Link('שני', Future.value('אמר רבי אמר')),
        ], 'אמר');
        await completed;
      },
      verify: (bloc) {
        expect(bloc.state.counts, {'ראשון': 2, 'שני': 2});
        expect(bloc.state.total, 4);
        expect(bloc.state.countsByPath, {'ראשון': 2, 'שני': 2});
        expect(bloc.state.snippets.map((s) => s.path), ['ראשון', 'שני']);
        expect(bloc.state.snippets.map((s) => s.globalIndex), [0, 2]);
        expect(bloc.state.snippets.first.snippet, contains('וַיֹּאמֶר'));
      },
    );

    blocTest<CommentarySearchBloc, CommentarySearchState>(
      'החלפת שאילתה מבטלת await ישן כבר בזמן ה-debounce הבא',
      build: build,
      act: (bloc) async {
        final content = Completer<String>();
        final link = _Link('מושהה', content.future);
        request(bloc, [link], 'ישן');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        request(bloc, [link], 'חדש');
        await Future<void>.delayed(Duration.zero);
        content.complete('ישן ישן ישן חדש');
      },
      wait: const Duration(milliseconds: 550),
      expect: () => [
        isA<CommentarySearchState>().having((s) => s.total, 'total', 0),
        isA<CommentarySearchState>().having((s) => s.total, 'total', 0),
        isA<CommentarySearchState>().having((s) => s.total, 'total', 1),
      ],
    );

    blocTest<CommentarySearchBloc, CommentarySearchState>(
      'תחום ריק מבטל טעינה ודיווח ישנים ומנקה גם קטעי חיפוש',
      build: build,
      act: (bloc) async {
        final content = Completer<String>();
        final link = _Link('נמחק', content.future);
        request(bloc, [link], 'אמר');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final generation = bloc.generation;
        request(bloc, [], 'אמר');
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          CommentarySearchReported(
            generation: generation,
            key: link.path2,
            count: 9,
            snippets: ['ישן'],
          ),
        );
        content.complete('אמר אמר');
      },
      wait: const Duration(milliseconds: 550),
      verify: (bloc) {
        expect(bloc.state.total, 0);
        expect(bloc.state.counts, isEmpty);
        expect(bloc.state.countsByPath, isEmpty);
        expect(bloc.state.snippets, isEmpty);
      },
    );

    blocTest<CommentarySearchBloc, CommentarySearchState>(
      'שינוי פרופיל באותה שאילתה מחליף קטע גם כשמספר ההתאמות נשאר זהה',
      build: build,
      act: (bloc) async {
        final link = _Link('ניקוד', Future.value('אָמַר אָמַר'));
        request(bloc, [link], 'אמר');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(bloc.state.total, 2);
        expect(bloc.state.snippets.single.snippet, contains('אָמַר'));
        request(
          bloc,
          [link],
          'אמר',
          profile: TextDisplayProfile.defaults.copyWith(
            nikud: MarkVisibility.hide,
          ),
        );
      },
      wait: const Duration(milliseconds: 550),
      verify: (bloc) {
        expect(bloc.state.total, 2);
        expect(bloc.state.snippets.single.snippet, contains('אמר אמר'));
        expect(bloc.state.snippets.single.snippet, isNot(contains('אָמַר')));
      },
    );

    blocTest<CommentarySearchBloc, CommentarySearchState>(
      'שינוי סדר עם אותם מפתחות משנה את היסטי הקטעים',
      build: build,
      act: (bloc) async {
        final first = _Link('ראשון', Future.value('אמר אמר'));
        final second = _Link('שני', Future.value('אמר'));
        request(bloc, [first, second], 'אמר');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(bloc.state.snippets.map((s) => s.globalIndex), [0, 2]);
        request(bloc, [second, first], 'אמר');
      },
      wait: const Duration(milliseconds: 550),
      verify: (bloc) {
        expect(bloc.state.total, 3);
        expect(bloc.state.snippets.map((s) => s.path), ['שני', 'ראשון']);
        expect(bloc.state.snippets.map((s) => s.globalIndex), [0, 1]);
      },
    );

    blocTest<CommentarySearchBloc, CommentarySearchState>(
      'דיווחים מרונדרים מתפרסמים באותו flush בלי לשנות סכום כולל',
      build: build,
      act: (bloc) async {
        request(bloc, [
          _Link('ראשון', Future.value('אמר אמר')),
          _Link('שני', Future.value('אמר אמר')),
        ], 'אמר');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        bloc.add(
          CommentarySearchReported(
            generation: bloc.generation,
            key: 'ראשון',
            count: 3,
          ),
        );
        bloc.add(
          CommentarySearchReported(
            generation: bloc.generation,
            key: 'שני',
            count: 1,
          ),
        );
      },
      wait: const Duration(milliseconds: 200),
      verify: (bloc) {
        expect(bloc.state.total, 4);
        expect(bloc.state.snippets.map((s) => s.globalIndex), [0, 3]);
      },
    );

    test('סגירה מבטלת טעינה וטיימרים בלי לדווח ל-bloc סגור', () async {
      final bloc = build();
      final content = Completer<String>();
      request(bloc, [_Link('סגירה', content.future)], 'אמר');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await bloc.close();
      content.complete('אמר');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(bloc.state.total, 0);
    });

    test('חיפוש על תוכן טעון מוותר על ה-event loop באמצע הלולאה', () async {
      final unit =
          'וַיֹּאמֶר <b>משה</b> אל אהרן, אמר רבי יוחנן בשם ר\' שמעון. ';
      final text = List.filled(5 * 1024 ~/ unit.length, unit).join();
      var ticks = 0;
      final ticksAtRead = <int>[];
      final links = [
        for (var i = 0; i < 300; i++)
          _Link(
            'p$i',
            Future.value('$text$i'),
            onRead: () => ticksAtRead.add(ticks),
          ),
      ];
      final timer = Timer.periodic(Duration.zero, (_) => ticks++);
      final bloc = build();
      request(bloc, links, 'אמר');
      await bloc.stream
          .firstWhere((s) => s.counts.length == links.length)
          .timeout(const Duration(seconds: 30));
      timer.cancel();
      await bloc.close();

      expect(ticksAtRead.toSet().length, greaterThan(5));
    });

    test('ספירות זהות ללא תלות בוויתור על ה-event loop', () async {
      final links = [
        for (var i = 0; i < 40; i++)
          _Link('p$i', Future.value('אמר ' * (i % 5) + 'משה $i')),
      ];
      final bloc = build();
      request(bloc, links, 'אמר');
      final state = await bloc.stream
          .firstWhere((s) => s.counts.length == links.length)
          .timeout(const Duration(seconds: 30));
      await bloc.close();
      expect(state.counts, {for (var i = 0; i < 40; i++) 'p$i': i % 5});
    });

    test('התאמה בתוך מילה בדיבור ארוך: הקטע סביב ההתאמה ולא ראש הדיבור '
        '(issue #7100)', () async {
      final filler = List.filled(60, 'ועוד').join(' ');
      final bloc = build();
      addTearDown(bloc.close);
      final done = bloc.stream.firstWhere((s) => s.snippets.isNotEmpty);
      request(bloc, [
        _Link('רש"י', Future.value('ראש הדיבור. $filler ונטל והאתרוג בידו')),
      ], 'אתרוג');
      final state = await done.timeout(const Duration(seconds: 10));
      // נספרת כמו בהדגשה שבגוף המפרש: גם בתוך מילה.
      expect(state.total, 1);
      final snippet = state.snippets.single;
      expect(snippet.snippet, contains('והאתרוג'));
      expect(snippet.snippet, isNot(startsWith('ראש הדיבור')));
      // ההדגשה ברשימת התוצאות לפי אותו כלל.
      expect(snippet.partialWordMatch, isTrue);
    });
  }, skip: !engineReady);
}

class _Link extends Link {
  final Future<String> _content;
  final void Function()? onRead;
  _Link(String path, this._content, {this.onRead})
    : super(
        heRef: path,
        index1: 1,
        path2: path,
        index2: 1,
        connectionType: 'COMMENTARY',
      );

  @override
  Future<String> get content {
    onRead?.call();
    return _content;
  }
}
