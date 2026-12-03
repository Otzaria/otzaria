import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/history/utils/history_location_resolver.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as database_model;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

const _title = 'חזון איש, אורח חיים מועד';

Bookmark _item({
  Book? book,
  int index = 70,
  String? ref,
  String? label,
  bool isSearch = false,
  BookmarkTargetKind targetKind = BookmarkTargetKind.book,
  ReadingAnchor? anchor,
}) => Bookmark(
  book: book ?? TextBook(id: 5849, title: _title),
  ref: ref ?? '${book?.title ?? _title} ${index + 1}',
  index: index,
  label: label,
  isSearch: isSearch,
  targetKind: targetKind,
  readingAnchor: anchor,
);

class _BreadcrumbRepository extends SeforimRepository {
  _BreadcrumbRepository(super.database);
  int breadcrumbs = 0;

  @override
  Future<String?> getLineBreadcrumb(int bookId, int lineIndex) async {
    breadcrumbs++;
    return 'סימן ישן';
  }
}

Future<void> _settle() => pumpEventQueue(times: 3);

Future<void> _resolve(
  HistoryLocationResolver resolver,
  List<Bookmark> items,
) async {
  final done = Completer<void>();
  var completed = 0;
  void listener() {
    if (++completed == items.length && !done.isCompleted) done.complete();
  }

  resolver.addListener(listener);
  try {
    resolver.prepare(items);
    await done.future;
  } finally {
    resolver.removeListener(listener);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('old numeric location preserves its saved snapshot', () async {
    final saved = Bookmark(
      book: TextBook(id: 5849, title: _title, categoryId: 12),
      ref: '$_title 71',
      index: 70,
      readingAnchor: const ReadingAnchor(
        line: 70,
        intraLineFraction: 0.4,
        alignment: 0.2,
      ),
      workspaceName: 'הלכה',
      workspaceId: 'workspace-1',
      historySlot: 'slot-1',
      commentatorsToShow: const ['פירוש'],
      hasExplicitCommentators: true,
      navigationHistory: const {'version': 1},
    );
    final item = Bookmark.fromJson(
      jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>,
    );
    final before = jsonEncode(item.toJson());
    final resolver = HistoryLocationResolver(
      lookup: (book, index) async {
        expect(bookIdentity(book), bookIdentity(saved.book));
        expect(index, 70);
        return 'הלכות ציצית, סימן ג, סעיף ט';
      },
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);

    expect(resolver.referenceFor(item), '$_title 71');
    await _resolve(resolver, [item]);
    expect(
      resolver.referenceFor(item),
      '$_title, הלכות ציצית, סימן ג, סעיף ט',
    );
    expect(
      bookmarkLocationSubtitle(item, reference: resolver.referenceFor(item)),
      'הלכות ציצית, סימן ג, סעיף ט',
    );
    expect(bookmarkLocationSubtitle(item), '71');
    expect(jsonEncode(item.toJson()), before);
    expect(jsonEncode(Bookmark.fromJson(item.toJson()).toJson()), before);
  });

  test('valid refs, custom labels and other sources stay unchanged', () async {
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async {
        reads++;
        return 'wrong';
      },
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);
    final items = [
      _item(ref: '$_title, סימן ג, סעיף ט'),
      _item(label: 'המקום שלי'),
      _item(isSearch: true),
      _item(targetKind: BookmarkTargetKind.commentators),
      _item(
        book: TextBook(id: 5849, title: _title, source: BookSource.user),
      ),
      _item(
        book: TextBook(
          id: 5849,
          title: _title,
          source: BookSource.attached('fixture'),
        ),
      ),
      _item(
        book: TextBook(id: 5849, title: _title, versionTitle: 'מהדורה'),
      ),
      _item(
        book: TextBook(id: 5849, title: _title, filePath: '/fixture/book.txt'),
      ),
      _item(
        book: TextBook(id: 5849, title: _title, fileType: 'md'),
      ),
      _item(
        book: TextBook(id: 5849, title: _title, externalLibraryId: 'other'),
      ),
      _item(book: TextBook(title: _title)),
      _item(book: TextBook(id: 0, title: _title)),
      _item(
        book: PdfBook(id: 5849, title: _title, path: '/fixture/book.pdf'),
      ),
      _item(index: -1),
      _item(anchor: const ReadingAnchor(line: 71)),
    ];
    final snapshots = items.map((item) => jsonEncode(item.toJson())).toList();
    resolver.prepare(items);
    await _settle();
    expect(reads, 0);
    for (var i = 0; i < items.length; i++) {
      expect(resolver.referenceFor(items[i]), items[i].ref);
      expect(jsonEncode(items[i].toJson()), snapshots[i]);
    }
    expect(items[1].label, 'המקום שלי');
  });

  test('requests are deduplicated with at most two concurrent reads', () async {
    final gates = <int, Completer<String?>>{};
    var active = 0;
    var peak = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, index) async {
        active++;
        if (active > peak) peak = active;
        final gate = gates[index] = Completer<String?>();
        try {
          return await gate.future;
        } finally {
          active--;
        }
      },
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);
    final items = List.generate(5, (index) => _item(index: index));
    resolver.prepare([...items, items.first]);
    resolver.prepare(items);
    await _settle();
    expect(gates.keys, [0, 1]);
    for (var i = 0; i < items.length; i++) {
      gates[i]!.complete('סעיף $i');
      await _settle();
    }
    expect(gates, hasLength(5));
    expect(peak, 2);
    resolver.prepare(items);
    await _settle();
    expect(gates, hasLength(5));
    expect(resolver.referenceFor(items.last), '$_title, סעיף 4');
  });

  test('a new generation reloads the same item', () async {
    var generation = 0;
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async => 'סימן ${++reads}',
      catalogGeneration: () => generation,
    );
    addTearDown(resolver.dispose);
    final item = _item();
    await _resolve(resolver, [item]);
    expect(resolver.referenceFor(item), '$_title, סימן 1');
    generation++;
    expect(resolver.referenceFor(item), item.ref);
    await _resolve(resolver, [item]);
    expect(resolver.referenceFor(item), '$_title, סימן 2');
  });

  test('a generation change before the lookup skips the old read', () async {
    var generation = 0;
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async => 'סימן ${++reads}',
      catalogGeneration: () => generation,
    );
    addTearDown(resolver.dispose);
    final item = _item();
    resolver.prepare([item]);
    generation++;
    await _settle();
    expect(reads, 0);
    await _resolve(resolver, [item]);
    expect(resolver.referenceFor(item), '$_title, סימן 1');
  });

  test('generation changes during a read discard the old completion', () async {
    var generation = 0;
    final first = Completer<String?>();
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) {
        reads++;
        return reads == 1 ? first.future : Future.value('סימן חדש');
      },
      catalogGeneration: () => generation,
    );
    addTearDown(resolver.dispose);
    final item = _item();
    resolver.prepare([item]);
    await _settle();
    generation++;
    first.complete('סימן ישן');
    await _settle();
    expect(resolver.referenceFor(item), item.ref);
    await _resolve(resolver, [item]);
    expect(resolver.referenceFor(item), '$_title, סימן חדש');
  });

  test('a generation change during metadata skips the breadcrumb', () async {
    await QueryLoader.initialize();
    var generation = 0;
    final started = Completer<void>();
    final stored = Completer<Object?>();
    final database = MyDatabase.withPath(
      'unused',
      official: true,
      readOnly: true,
      bookReadDelegate: (operation, arguments, {required includeRelations}) {
        started.complete();
        return stored.future;
      },
    );
    addTearDown(database.close);
    final repository = _BreadcrumbRepository(database);
    final resolver = HistoryLocationResolver(
      provider: SqliteDataProvider.withRepository(repository),
      catalogGeneration: () => generation,
    );
    addTearDown(resolver.dispose);
    final item = _item();
    resolver.prepare([item]);
    await _settle();
    expect(started.isCompleted, isTrue);
    generation++;
    stored.complete(
      database_model.Book(
        id: item.book.id!,
        title: item.book.title,
        categoryId: 2,
        sourceId: 1,
      ),
    );
    await _settle();
    expect(repository.breadcrumbs, 0);
    expect(resolver.referenceFor(item), item.ref);
  });

  test('removed entries yield to the current history', () async {
    final gates = <int, Completer<String?>>{};
    final resolver = HistoryLocationResolver(
      lookup: (_, index) => (gates[index] = Completer<String?>()).future,
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);
    final old = [_item(index: 1), _item(index: 2), _item(index: 3)];
    final current = _item(index: 4);
    resolver.prepare(old);
    await _settle();
    resolver.prepare([current]);
    gates[1]!.complete('ישן');
    gates[2]!.complete('ישן');
    await _settle();
    expect(gates.keys, [1, 2, 4]);
    gates[4]!.complete('חדש');
    await _settle();
    expect(resolver.referenceFor(old.first), old.first.ref);
    expect(resolver.referenceFor(current), '$_title, חדש');
  });

  test('title and category distinguish cache entries', () async {
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async => 'כותרת ${++reads}',
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);
    final first = _item();
    await _resolve(resolver, [first]);
    final renamed = _item(book: TextBook(id: 5849, title: 'ספר אחר'));
    await _resolve(resolver, [renamed]);
    final recategorized = _item(
      book: TextBook(id: 5849, title: 'ספר אחר', categoryId: 1),
    );
    await _resolve(resolver, [recategorized]);
    expect(reads, 3);
    expect(resolver.referenceFor(recategorized), 'ספר אחר, כותרת 3');
  });

  test('official books with the same title have separate entries', () async {
    final resolver = HistoryLocationResolver(
      lookup: (book, _) async => 'סימן ${book.id}',
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);
    final first = _item(book: TextBook(id: 1, title: _title, categoryId: 2));
    final second = _item(book: TextBook(id: 2, title: _title, categoryId: 2));
    await _resolve(resolver, [first, second]);
    expect(resolver.referenceFor(first), '$_title, סימן 1');
    expect(resolver.referenceFor(second), '$_title, סימן 2');
  });

  for (final value in <String?>[null, '', '  ', _title]) {
    test('missing breadcrumb keeps fallback: "$value"', () async {
      final resolver = HistoryLocationResolver(
        lookup: (_, _) async => value,
        catalogGeneration: () => 0,
      );
      addTearDown(resolver.dispose);
      final item = _item();
      await _resolve(resolver, [item]);
      expect(resolver.referenceFor(item), item.ref);
    });
  }

  test('a synchronous lookup failure completes outside prepare', () async {
    var notified = false;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) => throw StateError('unavailable'),
      catalogGeneration: () => 0,
    );
    addTearDown(resolver.dispose);
    resolver.addListener(() => notified = true);
    final item = _item();
    resolver.prepare([item]);
    expect(notified, isFalse);
    await _settle();
    expect(notified, isTrue);
    expect(resolver.referenceFor(item), item.ref);
  });

  test('dispose drops pending work and ignores an in-flight failure', () async {
    final gate = Completer<String?>();
    var notifications = 0;
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) {
        reads++;
        return gate.future;
      },
      catalogGeneration: () => 0,
    );
    resolver.addListener(() => notifications++);
    final item = _item();
    resolver.prepare([item]);
    await _settle();
    resolver.dispose();
    gate.completeError(StateError('closed'));
    await _settle();
    expect(notifications, 0);
    expect(reads, 1);
    expect(resolver.referenceFor(item), item.ref);
  });

  test('disposing before the read starts performs no lookup', () async {
    var reads = 0;
    final resolver = HistoryLocationResolver(
      lookup: (_, _) async {
        reads++;
        return 'unused';
      },
      catalogGeneration: () => 0,
    );
    resolver.prepare([_item()]);
    resolver.dispose();
    await _settle();
    expect(reads, 0);
  });

  group('official repository identity and TOC', () {
    late Directory root;
    late MyDatabase database;
    late HistoryLocationResolver resolver;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('history-location-');
      addTearDown(() => root.deleteSync(recursive: true));
      final path = SeforimFixtureDb.create(root, SeforimFixtureVariant.full);
      final db = sqlite3.sqlite3.open(path);
      try {
        db.execute('UPDATE book SET title = ? WHERE id = 1', [_title]);
        db.execute("UPDATE tocText SET text = 'הלכות ציצית' WHERE id = 1");
        db.execute(
          "INSERT INTO tocText VALUES (3, 'סימן ג'), "
          "(4, 'סעיף ט'), (5, 'סעיף י')",
        );
        db.execute(
          'INSERT INTO tocEntry (id, bookId, parentId, textId, level, lineId) '
          'VALUES (10, 1, 1, 3, 2, 1), (11, 1, 10, 4, 3, 2), '
          '(12, 1, 10, 5, 3, 3)',
        );
        db.execute('UPDATE line_toc SET tocEntryId = 11 WHERE lineId = 2');
        db.execute('UPDATE line_toc SET tocEntryId = 12 WHERE lineId = 3');
      } finally {
        db.close();
      }
      database = MyDatabase.withPath(path, readOnly: true, official: true);
      addTearDown(database.close);
      // Open once before the resolver starts its concurrent reads.
      await database.database;
      resolver = HistoryLocationResolver(
        provider: SqliteDataProvider.withRepository(
          SeforimRepository(database),
        ),
      );
      addTearDown(resolver.dispose);
    });

    test('two places resolve their own section', () async {
      final book = TextBook(id: 1, title: _title, categoryId: 2);
      final first = _item(book: book, index: 1);
      final second = _item(
        book: TextBook(id: 1, title: _title, fileType: null),
        index: 2,
      );
      await _resolve(resolver, [first, second]);
      expect(
        resolver.referenceFor(first),
        '$_title, הלכות ציצית, סימן ג, סעיף ט',
      );
      expect(
        resolver.referenceFor(second),
        '$_title, הלכות ציצית, סימן ג, סעיף י',
      );
      expect([first.index, second.index], [1, 2]);
    });

    for (final book in [
      TextBook(id: 1, title: 'שם מיושן', categoryId: 2),
      TextBook(id: 999, title: _title, categoryId: 2),
      TextBook(id: 1, title: _title, categoryId: 999),
    ]) {
      final name = '${book.id}/${book.categoryId}/${book.title}';
      test('metadata mismatch: $name', () async {
        final item = _item(book: book, index: 1);
        await _resolve(resolver, [item]);
        expect(resolver.referenceFor(item), item.ref);
      });
    }

    test('an out-of-range line keeps the saved reference', () async {
      final item = _item(book: TextBook(id: 1, title: _title), index: 1000);
      await _resolve(resolver, [item]);
      expect(resolver.referenceFor(item), item.ref);
    });
  });
}
