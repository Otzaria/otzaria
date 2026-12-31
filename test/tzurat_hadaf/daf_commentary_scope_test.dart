import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_commentary_scope.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// "לפי עמוד" מול "לפי קטע" בלשונית המפרשים של צורת הדף.
void main() {
  DafCoveredTextSource source(int bookId, int line) => DafCoveredTextSource(
    DafCoveredSource(bookId, 'ברכות', line, line, 'x'),
    line,
    'ברכות ב., $line',
  );

  late List<int?> selected;
  late List<List<DafTextSource>> loads;
  late Future<List<Link>> Function() result;
  late DafCommentaryScope scope;

  setUp(() {
    selected = [];
    loads = [];
    result = () async => const [];
    scope = DafCommentaryScope(
      isOwnLine: (s) => s is DafCoveredTextSource && s.bookId == 7,
      loadLinks: (sources) {
        loads.add(sources);
        return result();
      },
      selectLine: selected.add,
      onSourcesChanged: (_) {},
    );
  });
  tearDown(() => scope.dispose());

  test('לחיצה מציגה את הקטע, אלא אם נבחר במפורש "לפי עמוד"', () {
    scope.showTapped([source(7, 3)]);
    expect(scope.bySegment, isTrue);
    expect(selected.last, 3);

    scope.choose(bySegment: false);
    expect(selected.last, isNull);
    scope.showTapped([source(7, 4)]);
    expect(scope.bySegment, isFalse);
    expect(selected.last, 4);
  });

  test('קטע מעורב מופרד לשורות הספר ולמקורות זרים', () {
    final own = source(7, 3), foreign = source(8, 3);
    scope.showTapped([own, foreign]);
    expect(scope.segmentLines, [3]);
    expect(scope.foreignSources, [foreign]);
  });

  test('טעינה אחת לכל קבוצת מקורות, וטעינה שנכשלה חוזרת', () async {
    scope.showTapped([source(8, 3)]);
    await scope.foreignLinks;
    await scope.foreignLinks;
    expect(loads, hasLength(1));

    result = () async => throw StateError('busy');
    scope.setSources([source(8, 4)]);
    await expectLater(scope.foreignLinks, throwsStateError);
    result = () async => const [];
    expect(await scope.foreignLinks, isEmpty);
    expect(loads, hasLength(3));
  });

  test('מעבר לכרך אחר מנקה את העמוד ואת הקטע', () {
    scope
      ..showPageLines([1, 2])
      ..setSources([source(7, 1)])
      ..clear();
    expect(scope.pageLines, isEmpty);
    expect(scope.sources, isEmpty);
  });
}
