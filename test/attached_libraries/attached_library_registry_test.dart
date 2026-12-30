import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

AttachedLibrary _library(
  String slug,
  String path, {
  int priority = 0,
  bool hidden = false,
  AttachedLibraryStatus status = AttachedLibraryStatus.ok,
}) => AttachedLibrary(
  slug: slug,
  displayName: slug,
  path: path,
  priority: priority,
  hidden: hidden,
  status: status,
  addedAt: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  const store = AttachedLibraryStore();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_registry');
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('AttachedLibraryStore', () {
    test('שמירה וקריאה חוזרת של מסדים ותיקיות', () async {
      final library = _library('a', r'C:\db\a.db', priority: 2).copyWith(
        fingerprint: const AttachedLibraryFingerprint(
          size: 10,
          modifiedMs: 20,
          dbVersion: '3',
        ),
        capabilities: {AttachedLibraryCapability.toc},
        bookCount: 4,
      );
      await store.saveLibraries([library]);
      await store.saveFolders([r'C:\dbs']);

      expect(store.loadLibrariesOrNull(), [library]);
      expect(store.loadFolders(), [r'C:\dbs']);
    });

    test('רשומה פגומה אינה מאבדת את שאר המסדים', () async {
      final good = _library('good', r'C:\db\good.db');
      await Settings.setValue<String>(
        SettingsRepository.keyAttachedLibraries,
        '[{"displayName": "בלי slug"}, ${jsonEncode(good.toJson())}]',
      );
      expect(store.loadLibrariesOrNull(), [good]);
    });

    test('JSON שבור — רשימה ריקה', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyAttachedLibraries,
        '{not json',
      );
      await Settings.setValue<String>(
        SettingsRepository.keyAttachedLibraryFolders,
        '[1, "", "C:/ok"]',
      );
      expect(store.loadLibrariesOrNull(), isNull);
      expect(store.loadFolders(), ['C:/ok']);
    });

    test('JSON שבור — הרשימה "לא ידועה" ברישום עד update', () async {
      await Settings.setValue<String>(
        SettingsRepository.keyAttachedLibraries,
        '{"not": "a list"}',
      );
      final registry = AttachedLibraryRegistry(store: store, idleTimeout: null);
      expect(registry.libraries, isEmpty);
      expect(registry.librariesIfKnown, isNull);

      registry.update(const []);
      expect(registry.librariesIfKnown, isEmpty);
    });

    test('ערך חסר — רשימה ריקה וידועה', () {
      final registry = AttachedLibraryRegistry(store: store, idleTimeout: null);
      expect(registry.librariesIfKnown, isEmpty);
    });

    test('תיקייה נשמרת ב-origin ומשוחזרת', () {
      final json = _library('f', '/x/f.db').toJson()..['origin'] = 'folder:/x';
      final restored = AttachedLibrary.fromJson(json);
      expect(restored.folderPath, '/x');
      expect(restored.isImported, isFalse);
    });
  });

  group('AttachedLibraryRegistry', () {
    late String pathA;
    late String pathB;

    setUp(() {
      final dirA = Directory(p.join(tempDir.path, 'a'))..createSync();
      final dirB = Directory(p.join(tempDir.path, 'b'))..createSync();
      pathA = SeforimFixtureDb.create(dirA, SeforimFixtureVariant.full);
      pathB = SeforimFixtureDb.create(dirB, SeforimFixtureVariant.minimal);
    });

    for (final closeAll in [false, true]) {
      test('שחרור ממתין לקריאת רקע, closeAll=$closeAll', () async {
        final registry = AttachedLibraryRegistry(idleTimeout: null)
          ..update([_library('a', pathA)]);
        final repository = (await registry.repositoryFor('a'))!;
        final unblock = Completer<int>();
        final result = registry.trackRead(
          'a',
          repository,
          () => unblock.future,
        );
        var released = false;
        final closing = (closeAll ? registry.closeAll() : registry.close('a'))
            .then((_) => released = true);

        expect(await registry.repositoryFor('a'), isNull);
        expect(released, isFalse);
        await expectLater(
          registry.trackRead('a', repository, () async => 2),
          throwsStateError,
        );

        unblock.complete(1);
        expect(await result, 1);
        await closing;
        final reopened = await registry.repositoryFor('a');
        expect(reopened, isNotNull);
        expect(reopened, isNot(same(repository)));
        await registry.closeAll();
      });
    }

    test('הרשימה נטענת מההגדרות וממוינת לפי עדיפות', () async {
      await store.saveLibraries([
        _library('b', pathB, priority: 1),
        _library('a', pathA),
        _library('h', pathA, priority: 2, hidden: true),
      ]);
      final registry = AttachedLibraryRegistry(idleTimeout: null);

      expect([for (final l in registry.libraries) l.slug], ['a', 'b', 'h']);
      expect([for (final l in registry.visibleLibraries) l.slug], ['a', 'b']);
      expect(registry.pathFor(BookSource.attached('b')), pathB);
      expect(registry.pathFor(BookSource.official), isNull);
    });

    test('פתיחה עצלה, מאגר משותף, ושחרור הקובץ', () async {
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([_library('a', pathA)]);
      expect(registry.isOpen('a'), isFalse);

      final first = await registry.repositoryFor('a');
      final second = await registry.repositoryForSource(
        BookSource.attached('a'),
      );
      expect(first, isNotNull);
      expect(second, same(first));
      expect(registry.isOpen('a'), isTrue);
      expect(await first!.getBook(SeforimFixtureIds.bereshitId), isNotNull);

      await registry.close('a');
      expect(registry.isOpen('a'), isFalse);
      // ללא נעילה — מחיקה מצליחה גם ב-Windows.
      File(pathA).deleteSync();
      expect(await registry.repositoryFor('a'), isNull);
    });

    test('מאגר שהוחזק אחרי שחרור אינו פותח את הקובץ מחדש', () async {
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([_library('a', pathA)]);
      final stale = (await registry.repositoryFor('a'))!;
      await registry.close('a');

      await expectLater(stale.database.database, throwsStateError);
      expect(stale.database.isOpen, isFalse);
      // דרך ה-registry נפתח חיבור חדש.
      final fresh = await registry.repositoryFor('a');
      expect(fresh, isNot(same(stale)));
      expect(await fresh!.getBook(SeforimFixtureIds.bereshitId), isNotNull);
      await registry.closeAll();
    });

    test('הפתיחה הראשונה ממתינה לשער העלייה', () async {
      final gate = Completer<void>();
      final previous = AttachedLibraryRegistry.startupGate;
      AttachedLibraryRegistry.startupGate = () => gate.future;
      addTearDown(() => AttachedLibraryRegistry.startupGate = previous);
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([_library('a', pathA)]);

      var opened = false;
      final pending = registry.repositoryFor('a').then((r) => opened = true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(opened, isFalse);
      expect(registry.isOpen('a'), isFalse);

      gate.complete();
      await pending;
      expect(registry.isOpen('a'), isTrue);
      await registry.closeAll();
    });

    test('בדיקת פתיחה שלא הסתיימה בזמן — אין מאגר', () async {
      final previous = AttachedLibraryRegistry.openTimeout;
      final previousCheck = AttachedLibraryRegistry.openCheck;
      AttachedLibraryRegistry.openTimeout = Duration.zero;
      // בדיקה אמיתית ב-isolate עלולה להסתיים לפני טיימר האפס כשהמעבד עמוס.
      AttachedLibraryRegistry.openCheck = (_, _) => Completer<bool>().future;
      addTearDown(() {
        AttachedLibraryRegistry.openTimeout = previous;
        AttachedLibraryRegistry.openCheck = previousCheck;
      });
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([_library('a', pathA)]);
      expect(await registry.repositoryFor('a'), isNull);
      expect(registry.isOpen('a'), isFalse);
    });

    test('מסד לא תקין, לא נגיש או לא רשום — אין מאגר', () async {
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([
          _library(
            'dup',
            pathA,
            status: AttachedLibraryStatus.duplicateSlug,
          ),
          _library('gone', p.join(tempDir.path, 'gone.db')),
        ]);
      expect(await registry.repositoryFor('dup'), isNull);
      expect(await registry.repositoryFor('gone'), isNull);
      expect(await registry.repositoryFor('nope'), isNull);
    });

    test('סגירה אחרי זמן סרק; הגישה הבאה פותחת מחדש', () async {
      final registry = AttachedLibraryRegistry(
        idleTimeout: const Duration(minutes: 5),
      )..update([_library('a', pathA)]);
      addTearDown(registry.closeAll);
      final repository = await registry.repositoryFor('a');
      expect(registry.isOpen('a'), isTrue);

      await registry.closeIdle(now: DateTime.now());
      expect(registry.isOpen('a'), isTrue);

      final closing = registry.closeIdle(
        now: DateTime.now().add(const Duration(minutes: 6)),
      );
      expect(registry.isOpen('a'), isFalse);
      await closing;

      expect(await registry.repositoryFor('a'), same(repository));
      expect(
        await repository!.getBook(SeforimFixtureIds.bereshitId),
        isNotNull,
      );
    });

    test('close ממתין לסגירת סרק שעוד רצה ומשחרר את הקובץ', () async {
      final registry = AttachedLibraryRegistry(
        idleTimeout: const Duration(minutes: 5),
      )..update([_library('a', pathA)]);
      addTearDown(registry.closeAll);
      await registry.repositoryFor('a');

      unawaited(
        registry.closeIdle(now: DateTime.now().add(const Duration(minutes: 6))),
      );
      await registry.close('a');

      // ב-Windows קובץ עם חיבור פתוח אינו נמחק.
      File(pathA).deleteSync();
    });

    for (final closeAll in [false, true]) {
      for (final firstFinishesFirst in [false, true]) {
        test(
          '${closeAll ? 'closeAll' : 'close'} ממתין לשתי סגירות סרק '
          'כשהסגירה ${firstFinishesFirst ? 'הראשונה' : 'השנייה'} מסתיימת קודם',
          () async {
            final gates = <Completer<void>>[];
            final registry = AttachedLibraryRegistry(
              idleTimeout: const Duration(minutes: 5),
              closeIdleDatabase: (database) async {
                final gate = Completer<void>();
                gates.add(gate);
                await database.closeInBackground();
                await gate.future;
              },
            )..update([_library('a', pathA)]);
            Future<void>? first;
            Future<void>? second;
            try {
              final repository = (await registry.repositoryFor('a'))!;
              first = registry.closeIdle(
                now: DateTime.now().add(const Duration(minutes: 6)),
              );
              expect(registry.isOpen('a'), isFalse);
              expect(await registry.repositoryFor('a'), same(repository));
              expect(
                await repository.getBook(SeforimFixtureIds.bereshitId),
                isNotNull,
              );
              second = registry.closeIdle(
                now: DateTime.now().add(const Duration(minutes: 6)),
              );
              expect(gates, hasLength(2));
              final completed = firstFinishesFirst ? 0 : 1;
              gates[completed].complete();
              await (firstFinishesFirst ? first : second);

              var finished = false;
              final explicit =
                  (closeAll ? registry.closeAll() : registry.close('a')).then(
                    (_) => finished = true,
                  );
              await Future<void>.delayed(Duration.zero);
              expect(finished, isFalse);

              gates[1 - completed].complete();
              await explicit;
              expect(finished, isTrue);
              File(pathA).deleteSync();
            } finally {
              for (final gate in gates) {
                if (!gate.isCompleted) gate.complete();
              }
              await first;
              await second;
              await registry.closeAll();
            }
          },
        );
      }
    }

    test('שינוי נתיב ב-update סוגר את החיבור הישן', () async {
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([_library('a', pathA)]);
      final before = await registry.repositoryFor('a');
      registry.update([_library('a', pathB)]);
      expect(registry.isOpen('a'), isFalse);
      final after = await registry.repositoryFor('a');
      expect(after, isNot(same(before)));
      expect(registry.pathFor(BookSource.attached('a')), pathB);
      await registry.closeAll();
    });

    test('reset שוכח את הרשימה וקורא אותה שוב מההגדרות', () async {
      final registry = AttachedLibraryRegistry(idleTimeout: null)
        ..update([_library('a', pathA)]);
      await registry.repositoryFor('a');
      await registry.reset();
      expect(registry.isOpen('a'), isFalse);
      expect(registry.libraries, isEmpty);
    });
  });
}
