import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_location_result.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_source.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

typedef _Moved = ({AttachedLibrary library, String target, List<int> bytes});

const _librariesKey = SettingsRepository.keyAttachedLibraries;
const _foldersKey = SettingsRepository.keyAttachedLibraryFolders;
const _store = AttachedLibraryStore();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final previousPortability = AttachedLibraryPortability.instance;
  final previousRegistry = AttachedLibraryRegistry.instance;
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousStartupGate = AttachedLibraryRegistry.startupGate;
  final previousMigrationGate =
      AttachedLibrariesRepository.portableMigrationGate;
  final previousEngine = AttachedLibraryRegistry.configureEngineSource;
  late Directory temporary;
  late _FailingCache cache;
  late AttachedLibraryPortability portability;
  late _Registry registry;
  late AttachedLibrariesRepository repository;
  late Future<AttachedLibraryProbeResult> Function(String) probe;
  late List<String> probed;

  setUp(() async {
    cache = _FailingCache();
    await Settings.init(cacheProvider: cache);
    temporary = await Directory.systemTemp.createTemp('attached_location_');
    portability = AttachedLibraryPortability();
    registry = _Registry();
    probed = [];
    probe = (path) async => AttachedLibraryProbe.probeSync(path);
    repository = AttachedLibrariesRepository(
      registry: registry,
      copyByDefault: false,
      copyDirectory: () async => p.join(temporary.path, 'copies'),
      probe: (path) {
        probed.add(path);
        return probe(path);
      },
    );
    AttachedLibraryPortability.instance = portability;
    AttachedLibraryRegistry.instance = registry;
    AttachedLibrariesRepository.instance = repository;
    AttachedLibrariesRepository.portableMigrationGate = () async {};
    AttachedLibraryRegistry.startupGate = repository.preparePortablePaths;
    AttachedLibraryRegistry.configureEngineSource = ({
      required slug,
      dbPath,
      required immutable,
    }) async {};
  });

  tearDown(() async {
    cache.resetFaults();
    registry
      ..failClose = false
      ..beforeClose = null;
    try {
      try {
        await repository.preparePortablePaths();
      } finally {
        try {
          await registry.closeAll();
        } finally {
          await repository.dispose();
        }
      }
    } finally {
      AttachedLibraryPortability.instance = previousPortability;
      AttachedLibraryRegistry.instance = previousRegistry;
      AttachedLibrariesRepository.instance = previousRepository;
      AttachedLibraryRegistry.startupGate = previousStartupGate;
      AttachedLibrariesRepository.portableMigrationGate = previousMigrationGate;
      AttachedLibraryRegistry.configureEngineSource = previousEngine;
      await temporary.delete(recursive: true);
    }
  });

  String fixture(String directory, {String slug = 'extra'}) {
    final root = Directory(p.join(temporary.path, directory))
      ..createSync(recursive: true);
    final created = SeforimFixtureDb.create(root, SeforimFixtureVariant.full);
    final path = p.join(root.path, '$slug.db');
    File(created).renameSync(path);
    final database = sqlite3.sqlite3.open(path);
    try {
      for (final entry in {
        'library_id': slug,
        'library_name': 'ספרייה נשמרת',
        'library_folder': 'תוספות',
        'db_version': '7',
        AttachedLibraryUpdateSource.metaManifestUrlKey:
            'https://example.com/library.json',
        AttachedLibraryUpdateSource.metaPublicKeyKey: base64Encode(
          List.filled(32, 1),
        ),
      }.entries) {
        database.execute('INSERT OR REPLACE INTO schema_meta VALUES (?, ?)', [
          entry.key,
          entry.value,
        ]);
      }
    } finally {
      database.close();
    }
    File(path).setLastModifiedSync(DateTime.utc(2026, 1, 2));
    return path;
  }

  Future<_Moved> moved() async {
    final original = fixture('old');
    final imported = await repository.importFile(original);
    expect(imported.isOk, isTrue);
    final preferences = imported.library!.copyWith(
      displayName: 'שם אישי',
      hidden: true,
      priority: 7,
      placement: AttachedLibraryPlacement.mergeIntoLibrary,
    );
    await _store.saveLibraries([preferences]);
    registry.update([preferences]);
    final bytes = File(original).readAsBytesSync();
    final targetDirectory = Directory(p.join(temporary.path, 'new'))
      ..createSync(recursive: true);
    final target = p.join(targetDirectory.path, p.basename(original));
    File(original).renameSync(target);
    await repository.rescan();
    final selected = registry.libraries.single;
    expect(selected.status, AttachedLibraryStatus.unreachable);
    probed.clear();
    return (library: selected, target: target, bytes: bytes);
  }

  List<AttachedLibrary> saved() => _store.loadLibrariesOrNull()!;

  test('מיקום נבחר שומר זהות, העדפות, נעיצת עדכון וקובץ SQLite', () async {
    final input = await moved();
    final foldersBefore = Settings.getValue<String>(_foldersKey);
    final source = BookSource.attached(input.library.slug);
    final result = await repository.selectNewLocation(
      input.library,
      input.target,
    );
    expect(result.isOk, isTrue, reason: result.problem.toString());
    final expected = input.library.copyWith(
      path: input.target,
      status: AttachedLibraryStatus.ok,
      clearProblem: true,
    );
    expect(result.library!.toJson(), expected.toJson());
    expect(saved().single.toJson(), expected.toJson());
    expect(registry.pathFor(source), input.target);
    expect(registry.libraries.single.addedAt, input.library.addedAt);
    expect(registry.libraries.single.updateSource, input.library.updateSource);
    expect(Settings.getValue<String>(_foldersKey), foldersBefore);
    expect(File(input.target).readAsBytesSync(), input.bytes);
    expect(File(input.library.path).existsSync(), isFalse);
    expect(portability.hasPending, isFalse);
    final opened = await registry.repositoryFor(input.library.slug);
    try {
      expect(opened, isNotNull);
      expect(registry.isOpen(input.library.slug), isTrue);
    } finally {
      await opened?.database.closeInBackground();
    }
    probed.clear();
    expect(await repository.rescan(), isFalse);
    expect(probed, isEmpty);
  });

  for (final mode in ['before write', 'after write', 'flush']) {
    test('כשל $mode נשאר מושהה עד פרסום ומאפשר ניסיון אידמפוטנטי', () async {
      final input = await moved();
      if (mode == 'flush') {
        cache.failFlush = true;
      } else {
        cache.failWrite = true;
        cache.afterWrite = mode == 'after write';
      }
      await expectLater(
        repository.selectNewLocation(input.library, input.target),
        throwsStateError,
      );
      expect(portability.hasPending, isTrue);
      expect(registry.librariesIfKnown, isNull);
      expect(registry.pathFor(BookSource.attached(input.library.slug)), isNull);
      expect(registry.libraries.single.path, input.library.path);
      expect(
        saved().single.path,
        mode == 'before write' ? input.library.path : input.target,
      );

      await repository.preparePortablePaths();
      expect(portability.hasPending, isFalse);
      expect(
        registry.libraries.single.path,
        mode == 'before write' ? input.library.path : input.target,
      );
      final writesBefore = cache.libraryWrites;
      probed.clear();
      final retried = await repository.selectNewLocation(
        input.library,
        input.target,
      );
      expect(retried.isOk, isTrue);
      expect(registry.libraries.single.path, input.target);
      expect(saved(), hasLength(1));
      if (mode != 'before write') {
        expect(cache.libraryWrites, writesBefore);
        expect(probed, isEmpty);
      }
    });
  }

  test('כשל סגירה משחרר השהיה רק דרך פרסום חוזר של הרשימה הישנה', () async {
    final input = await moved();
    registry.failClose = true;
    await expectLater(
      repository.selectNewLocation(input.library, input.target),
      throwsStateError,
    );
    expect(portability.hasPending, isTrue);
    expect(registry.librariesIfKnown, isNull);
    expect(saved().single.path, input.library.path);
    registry.failClose = false;
    await repository.preparePortablePaths();
    expect(portability.hasPending, isFalse);
    expect(registry.libraries.single.path, input.library.path);
    expect(
      (await repository.selectNewLocation(input.library, input.target)).isOk,
      isTrue,
    );
  });

  test('יעד שנעלם אחרי probe אינו משנה נתיב או משאיר שער סגור', () async {
    final input = await moved();
    registry.beforeClose = () => File(input.target).deleteSync();
    final result = await repository.selectNewLocation(
      input.library,
      input.target,
    );
    expect(result.problem, AttachedLibraryLocationProblem.targetUnavailable);
    expect(saved().single.path, input.library.path);
    expect(registry.libraries.single.path, input.library.path);
    expect(portability.hasPending, isFalse);
  });

  test('בחירה באותו נתיב חסר אינה דיווח הצלחה', () async {
    final input = await moved();
    final result = await repository.selectNewLocation(
      input.library,
      input.library.path,
    );
    expect(result.problem, AttachedLibraryLocationProblem.targetUnavailable);
    expect(saved().single.path, input.library.path);
    expect(registry.libraries.single.status, AttachedLibraryStatus.unreachable);
    expect(portability.hasPending, isFalse);
  });

  test('המקור עדיין זמין: אין העתקה, דריסה או probe של יעד', () async {
    final original = fixture('old');
    final selected = (await repository.importFile(original)).library!;
    final target = fixture('other');
    probed.clear();
    final result = await repository.selectNewLocation(selected, target);
    expect(result.problem, AttachedLibraryLocationProblem.originalAvailable);
    expect(probed, isEmpty);
    expect(saved().single.path, original);
    expect(File(original).existsSync(), isTrue);
  });

  test('מסד אחר או נתיב של רשומה אחרת אינם מחליפים את הבחירה', () async {
    final input = await moved();
    final foreign = fixture('foreign', slug: 'foreign');
    final mismatch = await repository.selectNewLocation(input.library, foreign);
    expect(mismatch.problem, AttachedLibraryLocationProblem.identityMismatch);
    final other = (await repository.importFile(foreign)).library!;
    final occupied = await repository.selectNewLocation(
      input.library,
      other.path,
    );
    expect(occupied.problem, AttachedLibraryLocationProblem.targetInUse);
    expect(saved().first.path, input.library.path);
    expect(saved().last.path, foreign);
  });

  test('קובץ יעד שהשתנה אחרי probe נדחה לפני שמירת המיקום', () async {
    final input = await moved();
    probe = (path) async {
      final result = AttachedLibraryProbe.probeSync(path);
      File(path).setLastModifiedSync(DateTime.utc(2030));
      return result;
    };
    final result = await repository.selectNewLocation(
      input.library,
      input.target,
    );
    expect(result.problem, AttachedLibraryLocationProblem.identityMismatch);
    expect(saved().single.path, input.library.path);
    expect(portability.hasPending, isFalse);
  });

  test('העדפה שממתינה ל-probe משתמשת ברשומה וב-immutable החדשים', () async {
    final input = await moved();
    final result = _immutable(AttachedLibraryProbe.probeSync(input.target));
    final started = Completer<void>();
    final release = Completer<AttachedLibraryProbeResult>();
    addTearDown(() {
      if (!release.isCompleted) release.complete(result);
    });
    probe = (_) {
      started.complete();
      return release.future;
    };
    final relocation = repository.selectNewLocation(
      input.library,
      input.target,
    );
    await started.future;
    final preference = repository.setHidden(input.library, false);
    release.complete(result);
    expect((await relocation).isOk, isTrue);
    await preference;
    expect(saved().single.path, input.target);
    expect(saved().single.hidden, isFalse);
    expect(saved().single.immutable, isTrue);
  });

  test('בחירה שהוסרה במהלך probe אינה קמה מחדש', () async {
    final input = await moved();
    final result = AttachedLibraryProbe.probeSync(input.target);
    final started = Completer<void>();
    final release = Completer<AttachedLibraryProbeResult>();
    addTearDown(() {
      if (!release.isCompleted) release.complete(result);
    });
    probe = (_) {
      started.complete();
      return release.future;
    };
    final relocation = repository.selectNewLocation(
      input.library,
      input.target,
    );
    await started.future;
    await _store.saveLibraries([]);
    registry.update([]);
    release.complete(result);
    expect(
      (await relocation).problem,
      AttachedLibraryLocationProblem.selectionChanged,
    );
    expect(saved(), isEmpty);
    expect(registry.libraries, isEmpty);
    expect(portability.hasPending, isFalse);
  });

  test('alias שומר פעולות ישנות בנפרד ממסד חדש בנתיב הישן', () async {
    final input = await moved();
    expect(
      (await repository.selectNewLocation(input.library, input.target)).isOk,
      isTrue,
    );
    final foreignPath = fixture('replacement', slug: 'foreign');
    File(foreignPath).renameSync(input.library.path);
    final foreign = (await repository.importFile(input.library.path)).library!;
    expect(foreign.slug, 'foreign');

    await repository.setHidden(input.library, false);
    expect(registry.libraryFor(input.library.slug)!.hidden, isFalse);
    expect(registry.libraryFor(foreign.slug)!.hidden, isFalse);
    await repository.setHidden(foreign, true);
    expect(registry.libraryFor(input.library.slug)!.hidden, isFalse);
    expect(registry.libraryFor(foreign.slug)!.hidden, isTrue);

    await repository.remove(input.library);
    final afterRemoval = saved().map((library) => library.toJson()).toList();
    await repository.setHidden(input.library, false);
    expect(saved().map((library) => library.toJson()).toList(), afterRemoval);
    expect(saved().single.path, input.library.path);
    expect(saved().single.hidden, isTrue);
    expect(File(input.target).existsSync(), isTrue);
  });

  test('הסרה אחרי כתיבה שנכשלה אינה משוחזרת מהבקשה המושהית', () async {
    final input = await moved();
    cache
      ..failWrite = true
      ..afterWrite = true;
    await expectLater(
      repository.selectNewLocation(input.library, input.target),
      throwsStateError,
    );
    await _store.saveLibraries([]);
    await repository.preparePortablePaths();
    expect(saved(), isEmpty);
    expect(registry.libraries, isEmpty);
    expect(portability.hasPending, isFalse);
    final foreignPath = fixture('replacement', slug: 'foreign');
    File(foreignPath).renameSync(input.library.path);
    final foreign = (await repository.importFile(input.library.path)).library!;
    await repository.setHidden(input.library, true);
    expect(registry.libraryFor(foreign.slug)!.hidden, isFalse);
    expect(saved(), hasLength(1));
  });

  test('runtime חדש קורא את הרשומה האטומית שנכתבה לפני שגיאת השמירה', () async {
    final input = await moved();
    cache
      ..failWrite = true
      ..afterWrite = true;
    await expectLater(
      repository.selectNewLocation(input.library, input.target),
      throwsStateError,
    );
    final fresh = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryPortability.instance = AttachedLibraryPortability();
    try {
      expect(fresh.libraries, hasLength(1));
      expect(fresh.libraries.single.path, input.target);
      expect(fresh.libraries.single.addedAt, input.library.addedAt);
      expect(fresh.libraries.single.updateSource, input.library.updateSource);
      expect(
        fresh.pathFor(BookSource.attached(input.library.slug)),
        input.target,
      );
    } finally {
      await fresh.closeAll();
      AttachedLibraryPortability.instance = portability;
    }
  });

  test('עותק מנוהל וחבר בתיקייה אינם נתמכים במסלול קובץ יחיד', () async {
    final original = fixture('old');
    final copied = (await repository.importFile(
      original,
      mode: AttachedLibraryMode.copy,
    )).library!;
    expect(
      (await repository.selectNewLocation(copied, original)).problem,
      AttachedLibraryLocationProblem.unsupported,
    );
    final path = fixture('folder', slug: 'folder');
    await repository.addFolder(p.dirname(path));
    final member = registry.libraries.singleWhere(
      (library) => library.path == path,
    );
    expect(
      (await repository.selectNewLocation(member, path)).problem,
      AttachedLibraryLocationProblem.unsupported,
    );
  });
}

AttachedLibraryProbeResult _immutable(AttachedLibraryProbeResult result) =>
    AttachedLibraryProbeResult(
      slug: result.slug,
      displayName: result.displayName,
      rootFolder: result.rootFolder,
      bookCount: result.bookCount,
      capabilities: result.capabilities,
      fingerprint: result.fingerprint,
      immutable: true,
      updateSource: result.updateSource,
    );

class _Registry extends AttachedLibraryRegistry {
  _Registry() : super(idleTimeout: null);

  bool failClose = false;
  void Function()? beforeClose;

  @override
  Future<void> close(String slug) async {
    final callback = beforeClose;
    beforeClose = null;
    callback?.call();
    if (failClose) throw StateError('injected close failure');
    await super.close(slug);
  }
}

class _FailingCache extends MemoryCacheProvider {
  bool failWrite = false;
  bool afterWrite = false;
  bool failFlush = false;
  int libraryWrites = 0;

  void resetFaults() {
    failWrite = false;
    failFlush = false;
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (key == _librariesKey) {
      libraryWrites++;
      if (failWrite) {
        failWrite = false;
        if (afterWrite) await super.setObject(key, value);
        throw StateError('injected library write failure');
      }
    }
    await super.setObject(key, value);
  }

  @override
  Future<void> flush() async {
    if (!failFlush) return;
    failFlush = false;
    throw StateError('injected flush failure');
  }
}
