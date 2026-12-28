import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';
import 'package:otzaria/settings/dialogs/change_location_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';
import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';
const _line2 = 'והארץ היתה תהו ובהו וחשך על פני תהום';

/// כתיבה ברקע שמחזיקה את נעילת הכתיבה: מסמנת ב-[signal] שהנעילה נתפסה וממתינה.
int _slowWrite(MarkerDatabase writer, Database db, String signal) {
  writer.upsert(db, highlightFor('background', [segmentFor(0, _line, 'ברא')]));
  File(signal).writeAsStringSync('');
  sleep(const Duration(seconds: 2));
  return 1;
}

/// מחזור החיים של [MarkerDatabase.instance] מול קובץ אמיתי בתיקיית המסדים.
void main() {
  late Directory root;
  late Directory databases;
  late MarkerRepository repository;
  String? previousDataRoot;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('marker_db_lifecycle_');
    databases = await Directory(p.join(root.path, 'old')).create();
    previousDataRoot = AppPaths.cachedDataRootPath;
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(p.join(root.path, 'data'));
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      databases.path,
    );
    repository = MarkerRepository(changes: MarkerChanges());
  });

  tearDown(() async {
    await MarkerDatabase.instance.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    await root.delete(recursive: true);
  });

  int countIn(String path) {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      return db.select('SELECT count(*) AS c FROM marker_highlights').first['c']
          as int;
    } finally {
      db.close();
    }
  }

  test('reading creates no file; the first mark does', () async {
    final file = File(p.join(databases.path, 'marker.db'));

    expect(await repository.loadBook(bookTitle: 'בראשית'), isEmpty);
    expect(await repository.countAll(), 0);
    expect(
      (await repository.loadPage(const MarkerQuery(), limit: 10)).items,
      isEmpty,
    );
    expect(
      (await repository.backupSection({'format': 'x'}))['highlights'],
      isEmpty,
    );
    expect(await MarkerDatabase.instance.existingDatabase, isNull);
    expect(MarkerDatabase.instance.openDatabase, isNull);
    expect(await file.exists(), isFalse);

    await repository.create(
      draftFor([segmentFor(0, _line, 'ברא')]),
      colorOf('yellow'),
    );
    expect(await file.exists(), isTrue);
    expect(await repository.countAll(), 1);
    expect(
      MarkerDatabase.instance.openDatabase!
          .select('PRAGMA user_version')
          .first
          .values
          .first,
      MarkerDatabase.schemaVersion,
    );
  });

  for (final commits in [true, false]) {
    test('a library move closes the database after its background work and '
        'reopens it where the move ended (success: $commits)', () async {
      await repository.create(
        draftFor([segmentFor(0, _line, 'ברא')]),
        colorOf('yellow'),
      );
      final oldPath = p.join(databases.path, 'marker.db');
      final import = repository.importHighlights([
        for (var i = 0; i < 2000; i++)
          highlightFor('m$i', [segmentFor(i + 10, _line, 'את')]),
      ]);
      // הייבוא כבר רץ ב-isolate כשההעברה מתחילה.
      await Future<void>.delayed(Duration.zero);
      final moveDone = Completer<void>();
      addTearDown(() {
        if (!moveDone.isCompleted) moveDone.complete();
      });

      await closeUserDatabasesForMove(moveDone.future);
      expect((await import).added, 2000);
      expect(MarkerDatabase.instance.openDatabase, isNull);

      // סימון שנשמר באמצע ההעברה ממתין למיקום החדש ואינו נכתב לקובץ הישן.
      var saved = false;
      final during = repository
          .create(
            draftFor([segmentFor(1, _line2, 'תהו')]),
            colorOf('yellow'),
          )
          .whenComplete(() => saved = true);
      final reading = repository.countAll();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(saved, isFalse);

      final newDatabases = await Directory(p.join(root.path, 'new')).create();
      await File(oldPath).copy(p.join(newDatabases.path, 'marker.db'));
      final destination = commits ? newDatabases : databases;
      await Settings.setValue(
        SettingsRepository.keyDatabasesPath,
        destination.path,
      );
      moveDone.complete();
      await during;

      expect(await reading, greaterThanOrEqualTo(2001));
      expect(await repository.countAll(), 2002);
      await MarkerDatabase.instance.close();
      expect(countIn(p.join(destination.path, 'marker.db')), 2002);
      if (commits) expect(countIn(oldPath), 2001);
    });
  }

  test('a write on the main isolate waits for a background write '
      'without blocking the thread or failing as busy', () async {
    final path = p.join(root.path, 'busy.db');
    final db = MarkerDatabase.withDatabase(
      openWritableDatabase(path, 'MarkerDatabaseTest'),
      path: path,
    );
    addTearDown(db.close);
    final signal = p.join(root.path, 'locked');
    final background = db.writeInBackground(_slowWrite, signal);
    while (!File(signal).existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    // כתיבה שאפשר לוותר עליה אינה ממתינה כלל.
    expect(await db.tryTransaction((_) {}), isFalse);

    final clock = Stopwatch()..start();
    var last = clock.elapsed;
    var longestStall = Duration.zero;
    void tick([Timer? _]) {
      final now = clock.elapsed;
      if (now - last > longestStall) longestStall = now - last;
      last = now;
    }

    final ticker = Timer.periodic(const Duration(milliseconds: 10), tick);
    final sawBackground = await db.transaction((raw) {
      db.upsert(raw, highlightFor('main', [segmentFor(1, _line2, 'תהו')]));
      return db.get(raw, 'background') != null;
    });
    tick();
    ticker.cancel();

    expect(await background, 1);
    expect(sawBackground, isTrue);
    expect(longestStall, lessThan(const Duration(milliseconds: 800)));
    expect(db.getMany(await db.database, ['background', 'main']), hasLength(2));
  });
}
