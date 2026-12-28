// מדידת debug ב־flutter_test: הזמנים יחסיים ורועשים, והגבולות רחבים בכוונה.
// המטרה: עבודה לפי פסקה אינה גדלה עם מספר הסימונים בספר.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';

import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';
const _book = 'בראשית';
const _uid = 'id:1';
const _marks = 50000;
const _sections = 5000;

/// מאגר שמחזיר רשימה מוכנה, כדי למדוד את המטמון בלבד.
class _ListRepository extends MarkerRepository {
  _ListRepository(this.marks, MarkerChanges changes)
    : super(
        database: MarkerDatabase.withDatabase(sqlite3.openInMemory()),
        changes: changes,
      );

  final List<MarkerHighlight> marks;

  @override
  Future<List<MarkerHighlight>> loadBook({
    required String bookTitle,
    String? bookUid,
    bool pdf = false,
  }) async => marks;

  @override
  Future<Set<String>> allImportedLegacyIds() async => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('50k marks in one book: per-section work stays small', () async {
    final anchor = anchorFor(_line, 'השמים');
    final start = DateTime.utc(2026);
    MarkerHighlight markAt(int i, int section) => highlightFor('m$i', [
      MarkerSegment(sectionIndex: section, range: anchor),
    ], createdAt: start.add(Duration(seconds: i)));
    final marks = [
      for (var i = 0; i < _marks; i++) markAt(i, i * _sections ~/ _marks),
    ];
    final changes = MarkerChanges();
    final cache = MarkerBookCache(
      repository: _ListRepository(marks, changes),
      changes: changes,
    );
    addTearDown(cache.dispose);

    double millis(Stopwatch watch, [int runs = 1]) =>
        watch.elapsedMicroseconds / runs / 1000;

    final load = Stopwatch()..start();
    await cache.ensureLoaded(_book, _uid);
    load.stop();

    const runs = 500;
    final lookup = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      final found = cache.marksInSection(
        bookTitle: _book,
        bookUid: _uid,
        sectionIndex: (i * 7) % _sections,
      );
      expect(found, hasLength(_marks ~/ _sections));
    }
    lookup.stop();

    final paint = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      cache.paint(
        bookTitle: _book,
        bookUid: _uid,
        sectionIndex: i,
        brightness: Brightness.light,
      );
    }
    paint.stop();

    var fired = 0;
    final section = cache.sectionListenable(
      bookTitle: _book,
      bookUid: _uid,
      sectionIndex: 42,
    );
    void listener() => fired++;
    section.addListener(listener);
    addTearDown(() => section.removeListener(listener));

    final added = markAt(_marks, 42);
    final add = Stopwatch()..start();
    changes.notify(MarkerChange.saved([added]));
    add.stop();
    final remove = Stopwatch()..start();
    changes.notify(MarkerChange.removed([added]));
    remove.stop();
    expect(fired, 2);

    debugPrint(
      'MarkerBookCache 50k/${_sections}s: '
      'load ${millis(load).toStringAsFixed(1)}ms, '
      'marksInSection ${millis(lookup, runs).toStringAsFixed(3)}ms, '
      'paint ${millis(paint, runs).toStringAsFixed(3)}ms, '
      'add ${millis(add).toStringAsFixed(2)}ms, '
      'delete ${millis(remove).toStringAsFixed(2)}ms',
    );
    expect(millis(load), lessThan(3000));
    expect(millis(lookup, runs), lessThan(2));
    expect(millis(paint, runs), lessThan(5));
    expect(millis(add), lessThan(100));
    expect(millis(remove), lessThan(100));
  });
}
