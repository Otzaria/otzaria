import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/peri_megadim_location_registry.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _sourceId = 10;
const _eshelId = 20;
const _start = 6;
const _count = 10;
final _ids = List<int>.generate(_count, (index) => 1000 + index * 17);
String _hash(Iterable<int> ids) => sha256
    .convert(
      utf8.encode(ids.map((id) => '$id\n').join()),
    )
    .toString();
Map<String, dynamic> _metadata() => {
  'version': 1,
  'source': 'Sefaria',
  'sourceBookId': _sourceId,
  'sourceTitle': periMegadimOriginalTitle,
  'sourceLineCount': _count,
  'sourceLineIdsSha256': _hash(_ids),
  'parts': [
    {
      'bookId': _sourceId,
      'title': periMegadimMishbezotTitle,
      'sourceStart': 0,
      'lineCount': _start,
      'lineIdsSha256': _hash(_ids.take(_start)),
    },
    {
      'bookId': _eshelId,
      'title': periMegadimEshelTitle,
      'sourceStart': _start,
      'lineCount': _count - _start,
      'lineIdsSha256': _hash(_ids.skip(_start)),
    },
  ],
};

sqlite.Database _database({bool split = true}) {
  final db = sqlite.sqlite3.openInMemory();
  addTearDown(db.close);
  db.execute('CREATE TABLE source(id INTEGER PRIMARY KEY,name TEXT)');
  db.execute(
    'CREATE TABLE book(id INTEGER PRIMARY KEY,title TEXT,categoryId INTEGER,totalLines INTEGER,heRef TEXT,sourceId INTEGER)',
  );
  db.execute(
    'CREATE TABLE line(id INTEGER PRIMARY KEY,bookId INTEGER,lineIndex INTEGER)',
  );
  db.execute('CREATE TABLE book_version(bookId INTEGER,versionTitle TEXT)');
  db.execute('CREATE TABLE schema_meta(key TEXT PRIMARY KEY,value TEXT)');
  db.execute("INSERT INTO source VALUES(1,'Sefaria')");
  db.execute('INSERT INTO book VALUES(?,?,?,?,?,1)', [
    _sourceId,
    split ? periMegadimMishbezotTitle : periMegadimOriginalTitle,
    7,
    split ? _start : _count,
    periMegadimOriginalTitle,
  ]);
  if (split) {
    db.execute('INSERT INTO book VALUES(?,?,?,?,?,1)', [
      _eshelId,
      periMegadimEshelTitle,
      8,
      _count - _start,
      '$periMegadimOriginalTitle, אשל אברהם',
    ]);
    db.execute('INSERT INTO schema_meta VALUES(?,?)', [
      periMegadimSplitMetadataKey,
      jsonEncode(_metadata()),
    ]);
  }
  for (var index = 0; index < _count; index++) {
    final moved = split && index >= _start;
    db.execute('INSERT INTO line VALUES(?,?,?)', [
      _ids[index],
      moved ? _eshelId : _sourceId,
      moved ? index - _start : index,
    ]);
  }
  for (final id in [_sourceId, if (split) _eshelId]) {
    db.execute('INSERT INTO book_version VALUES(?,?)', [
      id,
      'Complete edition',
    ]);
  }
  return db;
}

Map<String, Object> _anchor(int index) => ReadingAnchor(
  line: index,
  intraLineFraction: .37,
  alignment: .21,
).toJson();
Map<String, dynamic> _saved(int index) => {
  'type': 'TextBookTab',
  'book': TextBook(
    id: _sourceId,
    title: periMegadimOriginalTitle,
    categoryId: 7,
    versionTitle: 'Complete edition',
  ).toJson(),
  'initalIndex': index,
  'readingAnchor': _anchor(index),
  'historySlot': 'keep-this-slot',
  'navigationHistory': {
    'back': [_anchor(1), _anchor(8), _anchor(3), _anchor(7)],
    'forward': [_anchor(2), _anchor(9)],
    'at': _anchor(index),
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  tearDown(() {
    PeriMegadimLocationRegistry.current =
        const PeriMegadimLocationRegistry.empty();
    LibraryProviderManager.instance.resetForTesting();
  });

  for (final missing in [
    ('book', 'heRef'),
    ('book', 'totalLines'),
    ('source', 'name'),
    ('line', 'lineIndex'),
    ('book_version', 'versionTitle'),
    ('source', null),
  ]) {
    for (final split in [false, true]) {
      test(
        'missing ${missing.$1}.${missing.$2} keeps legacy usable and split strict: $split',
        () {
          final db = _database(split: split);
          final column = missing.$2;
          db.execute(
            column == null
                ? 'DROP TABLE ${missing.$1}'
                : 'ALTER TABLE ${missing.$1} DROP COLUMN $column',
          );
          if (split) {
            expect(
              () => PeriMegadimLocationRegistry.fromDatabase(db),
              throwsFormatException,
            );
          } else {
            final migrated = PeriMegadimLocationRegistry.fromDatabase(
              _database(),
            ).normalize(_saved(8), indexKey: 'initalIndex');
            final registry = PeriMegadimLocationRegistry.fromDatabase(db);
            final saved = _saved(8);
            expect(
              registry.normalize(saved, indexKey: 'initalIndex'),
              same(saved),
            );
            expect(
              registry.normalize(migrated, indexKey: 'initalIndex'),
              same(migrated),
            );
            expect(migrated[periMegadimRecoveryKey]['original'], isNotNull);
          }
        },
      );
    }
  }

  test('advertised split without a metadata value is rejected', () {
    final db = _database();
    db.execute('ALTER TABLE schema_meta DROP COLUMN value');
    expect(
      () => PeriMegadimLocationRegistry.fromDatabase(db),
      throwsFormatException,
    );
  });

  test(
    'legacy catalog without split metadata still restores verified locations',
    () {
      final migrated = PeriMegadimLocationRegistry.fromDatabase(
        _database(),
      ).normalize(_saved(8), indexKey: 'initalIndex');
      final db = _database(split: false);
      db.execute('DROP TABLE schema_meta');
      final registry = PeriMegadimLocationRegistry.fromDatabase(db);
      final restored = registry.normalize(migrated, indexKey: 'initalIndex');
      expect(restored['book']['id'], _sourceId);
      expect(restored['initalIndex'], 8);
      expect(restored['readingAnchor'], _anchor(8));
      expect(restored['navigationHistory'], _saved(8)['navigationHistory']);
    },
  );

  for (var index = 0; index < _count; index++) {
    test(
      'old index $index reaches the same line ID in the correct dense book',
      () {
        final db = _database();
        final registry = PeriMegadimLocationRegistry.fromDatabase(db);
        final before = _saved(index);
        final after = registry.normalize(before, indexKey: 'initalIndex');
        final moved = index >= _start;
        final targetId = moved ? _eshelId : _sourceId;
        final targetIndex = moved ? index - _start : index;
        expect(after['book']['id'], targetId);
        expect(
          after['book']['title'],
          moved ? periMegadimEshelTitle : periMegadimMishbezotTitle,
        );
        expect(after['book']['versionTitle'], 'Complete edition');
        expect(after['initalIndex'], targetIndex);
        expect(after['readingAnchor'], _anchor(targetIndex));
        expect(after['historySlot'], 'keep-this-slot');
        expect(
          db.select('SELECT id FROM line WHERE bookId=? AND lineIndex=?', [
            targetId,
            targetIndex,
          ]).single['id'],
          _ids[index],
        );
        expect(before, _saved(index));
        expect(
          after[periMegadimRecoveryKey]['original']['navigationHistory'],
          before['navigationHistory'],
        );
        expect(registry.normalize(after, indexKey: 'initalIndex'), same(after));
      },
    );
  }

  test(
    'all line-based highlights and only this part of both stacks are moved',
    () {
      final registry = PeriMegadimLocationRegistry.fromDatabase(_database());
      final before = _saved(8)
        ..addAll({
          'highlightRange': {
            'startLine': 7,
            'endLine': 9,
            'startOffset': 2,
            'endOffset': 4,
          },
          'permanentHighlightLine': 8,
          'pinpointHighlight': 'selected',
          'pinpointHighlightSectionIndex': 9,
          'linkSelectedLine': 7,
          'initialSearchResultLines': [1, 5, 6, 8, 9],
        });
      final after = registry.normalize(before, indexKey: 'initalIndex');
      expect(after['highlightRange'], {
        'startLine': 1,
        'endLine': 3,
        'startOffset': 2,
        'endOffset': 4,
      });
      expect(after['permanentHighlightLine'], 2);
      expect(after['pinpointHighlightSectionIndex'], 3);
      expect(after['linkSelectedLine'], 1);
      expect(after['initialSearchResultLines'], [0, 2, 3]);
      expect(after['navigationHistory'], {
        'back': [_anchor(2), _anchor(1)],
        'forward': [_anchor(3)],
        'at': _anchor(2),
      });
    },
  );

  test(
    'a range or explicit pinpoint crossing into another book is not misapplied',
    () {
      final registry = PeriMegadimLocationRegistry.fromDatabase(_database());
      final before = _saved(8)
        ..addAll({
          'highlightRange': {
            'startLine': 5,
            'endLine': 7,
            'startOffset': 0,
            'endOffset': 3,
          },
          'pinpointHighlight': 'other part',
          'pinpointHighlightSectionIndex': 3,
          'permanentHighlightLine': 2,
        });
      final after = registry.normalize(before, indexKey: 'initalIndex');
      expect(after['highlightRange'], isNull);
      expect(after['pinpointHighlight'], isNull);
      expect(after['pinpointHighlightSectionIndex'], isNull);
      expect(after['permanentHighlightLine'], isNull);
      expect(
        after[periMegadimRecoveryKey]['original']['highlightRange'],
        before['highlightRange'],
      );
    },
  );

  for (final kind in [
    'user',
    'attached',
    'external',
    'file',
    'version',
    'id',
    'title',
    'pdf',
    'search',
    'out-of-range',
  ]) {
    test('$kind is outside this exact catalog migration', () {
      final registry = PeriMegadimLocationRegistry.fromDatabase(_database());
      final saved = _saved(8);
      final book = saved['book'] as Map<String, dynamic>;
      switch (kind) {
        case 'user':
          book['source'] = BookSource.user.wireKey;
        case 'attached':
          book['source'] = BookSource.attached('private').wireKey;
        case 'external':
          book['externalLibraryId'] = 'other-library';
        case 'file':
          book['filePath'] = '/private/book.txt';
        case 'version':
          book['versionTitle'] = 'unknown edition';
        case 'id':
          book['id'] = 99;
        case 'title':
          book['title'] = 'another source';
        case 'pdf':
          book['type'] = 'PdfBook';
        case 'search':
          saved['isSearch'] = true;
        case 'out-of-range':
          saved['readingAnchor'] = _anchor(_count);
      }
      expect(registry.normalize(saved, indexKey: 'initalIndex'), same(saved));
    });
  }

  for (final index in [3, 8]) {
    test(
      'unchanged part $index rolls back with every original navigation anchor',
      () {
        final split = PeriMegadimLocationRegistry.fromDatabase(_database());
        final old = PeriMegadimLocationRegistry.fromDatabase(
          _database(split: false),
        );
        final before = _saved(index);
        final moved = split.normalize(before, indexKey: 'initalIndex');
        final restored = old.normalize(moved, indexKey: 'initalIndex');
        expect(restored['book'], before['book']);
        expect(restored['readingAnchor'], before['readingAnchor']);
        expect(restored['navigationHistory'], before['navigationHistory']);
        expect(
          restored[periMegadimRecoveryKey]['original']['navigationHistory'],
          before['navigationHistory'],
        );
      },
    );
  }

  test(
    'navigation after splitting survives rollback without a stale before-image',
    () {
      final split = PeriMegadimLocationRegistry.fromDatabase(_database());
      final old = PeriMegadimLocationRegistry.fromDatabase(
        _database(split: false),
      );
      final before = _saved(8);
      final moved = split.normalize(before, indexKey: 'initalIndex')
        ..['initalIndex'] = 3
        ..['readingAnchor'] = _anchor(3)
        ..['navigationHistory'] = {
          'back': [_anchor(2)],
          'forward': [],
          'at': _anchor(3),
        };
      final restored = old.normalize(moved, indexKey: 'initalIndex');
      expect(restored['initalIndex'], 9);
      expect(restored['readingAnchor'], _anchor(9));
      expect(restored['navigationHistory'], {
        'back': [_anchor(8)],
        'forward': [],
        'at': _anchor(9),
      });
      expect(
        restored[periMegadimRecoveryKey]['original']['navigationHistory'],
        before['navigationHistory'],
      );
      final splitAgain = split.normalize(restored, indexKey: 'initalIndex');
      expect(splitAgain['initalIndex'], 3);
      expect(
        splitAgain[periMegadimRecoveryKey]['original'],
        moved[periMegadimRecoveryKey]['original'],
      );
    },
  );

  test('a same-title legacy catalog with different line identities cannot restore a backup', () {
    final split = PeriMegadimLocationRegistry.fromDatabase(_database());
    final db = _database(split: false);
    db.execute('UPDATE line SET id=id+90000');
    final old = PeriMegadimLocationRegistry.fromDatabase(db);
    final moved = split.normalize(_saved(8), indexKey: 'initalIndex');
    expect(old.normalize(moved, indexKey: 'initalIndex'), same(moved));
  });

  for (final mutation in ['hash', 'order', 'title', 'source', 'boundary']) {
    test(
      'a mismatched split $mutation is rejected before exposing the catalog',
      () {
        final db = _database();
        final metadata = _metadata();
        switch (mutation) {
          case 'hash':
            metadata['sourceLineIdsSha256'] = '0' * 64;
          case 'order':
            db.execute('UPDATE line SET lineIndex=lineIndex+1 WHERE bookId=20');
          case 'title':
            db.execute("UPDATE book SET title='unreviewed' WHERE id=20");
          case 'source':
            db.execute("UPDATE source SET name='other'");
          case 'boundary':
            (metadata['parts'] as List)[1]['sourceStart'] = 5;
        }
        db.execute('UPDATE schema_meta SET value=?', [jsonEncode(metadata)]);
        expect(
          () => PeriMegadimLocationRegistry.fromDatabase(db),
          throwsFormatException,
        );
      },
    );
  }

  test(
    'tab restore and clone retain edition, anchors, search ranges and recovery',
    () {
      PeriMegadimLocationRegistry.current =
          PeriMegadimLocationRegistry.fromDatabase(_database());
      final saved = _saved(8)..['initialSearchResultLines'] = [1, 7, 8];
      final tab = TextBookTab.fromJson(saved);
      addTearDown(tab.dispose);
      final clone = tab.clone() as TextBookTab;
      addTearDown(clone.dispose);
      final restored = TextBookTab.fromJson(
        jsonDecode(jsonEncode(clone.toJson())),
      );
      addTearDown(restored.dispose);
      for (final item in [tab, clone, restored]) {
        expect(item.book.id, _eshelId);
        expect(item.book.versionTitle, 'Complete edition');
        expect(item.index, 2);
        expect(item.readingAnchor, ReadingAnchor.tryFromJson(_anchor(2)));
        expect(item.initialSearchResultLines, {1, 2});
        expect(item.historySlot, 'keep-this-slot');
        expect(
          item.bookSplitRecovery!['original']['navigationHistory'],
          saved['navigationHistory'],
        );
        expect(item.lines.historyToJson()!['back'], [_anchor(2), _anchor(1)]);
      }
    },
  );

  test('live catalog refresh replaces only affected tabs and also reverses newer positions', () {
    final source = TextBookTab.fromJson(_saved(8));
    final other = TextBookTab(book: TextBook(id: 99, title: 'other'), index: 2);
    addTearDown(source.dispose);
    addTearDown(other.dispose);
    PeriMegadimLocationRegistry.current =
        PeriMegadimLocationRegistry.fromDatabase(_database());
    final repository = TabsRepository();
    final refreshed = repository.refreshCatalogTitles([source, other]);
    final moved = refreshed.first as TextBookTab;
    addTearDown(moved.dispose);
    expect(moved, isNot(same(source)));
    expect(refreshed.last, same(other));
    expect(moved.book.id, _eshelId);
    expect(moved.index, 2);
    expect(repository.refreshCatalogTitles(refreshed).first, same(moved));
    // This is a real saved tab after a later reading position, not the original snapshot.
    final newerJson = moved.toJson()
      ..['initalIndex'] = 3
      ..['readingAnchor'] = _anchor(3);
    final newer = TextBookTab.fromJson(newerJson);
    addTearDown(newer.dispose);
    PeriMegadimLocationRegistry.current =
        PeriMegadimLocationRegistry.fromDatabase(_database(split: false));
    final rolledBack =
        repository.refreshCatalogTitles([newer]).single as TextBookTab;
    addTearDown(rolledBack.dispose);
    expect(rolledBack.book.title, periMegadimOriginalTitle);
    expect(rolledBack.index, 9);
    expect(rolledBack.bookSplitRecovery!['original']['index'], 8);
  });

  for (final index in [3, 8]) {
    test(
      'bookmark/history $index keeps label, slot and original anchors across a live split',
      () {
        final source = _saved(index);
        final bookmark = Bookmark(
          ref: 'original reference',
          label: 'my label',
          book: TextBook.fromJson(source['book']),
          index: index,
          readingAnchor: ReadingAnchor.tryFromJson(source['readingAnchor']),
          navigationHistory: Map<String, dynamic>.from(
            source['navigationHistory'],
          ),
          historySlot: 'slot',
          workspaceName: 'workspace',
        );
        PeriMegadimLocationRegistry.current =
            PeriMegadimLocationRegistry.fromDatabase(_database());
        final current = bookmark.forCurrentCatalog;
        expect(current.label, 'my label');
        expect(current.ref, 'original reference');
        expect(current.historySlot, 'slot');
        expect(current.workspaceName, 'workspace');
        final saved = Bookmark.fromJson(
          jsonDecode(jsonEncode(current.copyWith(label: 'edited').toJson())),
        );
        expect(saved.label, 'edited');
        final tab = tabFromBookmark(saved) as TextBookTab;
        addTearDown(tab.dispose);
        expect(tab.book.id, index >= _start ? _eshelId : _sourceId);
        expect(tab.index, index >= _start ? index - _start : index);
        expect(
          tab.bookSplitRecovery!['original']['navigationHistory'],
          source['navigationHistory'],
        );
        final splitTab =
            jsonDecode(jsonEncode(tab.toJson())) as Map<String, dynamic>;
        PeriMegadimLocationRegistry.current =
            PeriMegadimLocationRegistry.fromDatabase(_database(split: false));
        final restored = TextBookTab.fromJson(splitTab);
        addTearDown(restored.dispose);
        expect(restored.book.id, _sourceId);
        expect(restored.book.title, periMegadimOriginalTitle);
        expect(restored.index, index);
        expect(
          restored.readingAnchor,
          ReadingAnchor.tryFromJson(_anchor(index)),
        );
        expect(restored.lines.historyToJson(), source['navigationHistory']);

        final newerPosition = tab.index + 1;
        final newer = TextBookTab.fromJson({
          ...splitTab,
          'initalIndex': newerPosition,
          'readingAnchor': _anchor(newerPosition),
        });
        addTearDown(newer.dispose);
        expect(newer.index, index + 1);
        expect(
          newer.readingAnchor,
          ReadingAnchor.tryFromJson(_anchor(index + 1)),
        );
        expect(
          newer.bookSplitRecovery!['original']['navigationHistory'],
          source['navigationHistory'],
        );
        expect(newer.lines.historyToJson(), isNot(source['navigationHistory']));
      },
    );
  }
}
