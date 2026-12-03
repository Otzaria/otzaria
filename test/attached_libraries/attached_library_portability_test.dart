import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_source.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/portable_paths.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/user_content_import/services/user_content_importer.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

const _oldRoot = r'E:\Otzaria\otzaria_data';
const _newRoot = r'F:\Otzaria\otzaria_data';
const _oldFile = r'E:\Books\extra.db';
const _newFile = r'F:\Books\extra.db';
const _oldFolder = r'E:\Books';
const _newFolder = r'F:\Books';
const _librariesKey = SettingsRepository.keyAttachedLibraries;
const _foldersKey = SettingsRepository.keyAttachedLibraryFolders;
const _fingerprint = AttachedLibraryFingerprint(
  size: 4096,
  modifiedMs: 123456,
  dbVersion: '4',
);
final _pin = AttachedLibraryUpdateSource(
  libraryId: 'extra',
  manifestUrl: 'https://example.com/manifest.json',
  publicKey: base64Encode(List.filled(32, 1)),
);

AttachedLibraryProbeResult _matching({bool immutable = false}) =>
    AttachedLibraryProbeResult(
      slug: 'extra',
      fingerprint: _fingerprint,
      bookCount: 2,
      capabilities: const {AttachedLibraryCapability.toc},
      updateSource: _pin,
      immutable: immutable,
    );

Map<String, dynamic> _entry({
  String path = _oldFile,
  String? folder,
  bool hidden = true,
}) => {
  ...AttachedLibrary(
    slug: 'extra',
    displayName: 'ספרים אישיים',
    path: path,
    folderPath: folder,
    fingerprint: _fingerprint,
    bookCount: 2,
    capabilities: const {AttachedLibraryCapability.toc},
    hidden: hidden,
    priority: 7,
    placement: AttachedLibraryPlacement.mergeIntoLibrary,
    addedAt: DateTime(2026, 1, 2),
    updateSource: _pin,
    updateSourceProbed: true,
    rootFolderProbed: true,
    official: const AttachedOfficialInstall(
      libraryId: 'extra',
      dbVersion: 4,
      sha256: 'saved-digest',
    ),
  ).toJson(),
  'futureMetadata': {'path': _oldFile},
};

List<dynamic> _savedLibraries() =>
    jsonDecode(Settings.getValue<String>(_librariesKey)!) as List;

List<dynamic> _savedFolders() =>
    jsonDecode(Settings.getValue<String>(_foldersKey)!) as List;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final previousPortability = AttachedLibraryPortability.instance;
  final previousRegistry = AttachedLibraryRegistry.instance;
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousGate = AttachedLibraryRegistry.startupGate;
  final previousMigrationGate =
      AttachedLibrariesRepository.portableMigrationGate;
  final previousEngine = AttachedLibraryRegistry.configureEngineSource;
  final previousOpenCheck = AttachedLibraryRegistry.openCheck;
  late _FailingCache cache;
  late AttachedLibraryPortability portability;
  late AttachedLibraryRegistry registry;
  late AttachedLibrariesRepository repository;
  late Completer<void> revealed;
  late Set<String> existing;
  late List<String> checked;
  late List<String> probed;
  late Future<AttachedLibraryProbeResult> Function(String) probe;
  late List<(String, String?)> configured;

  Future<void> save({
    List<Map<String, dynamic>>? entries,
    List<String> folders = const [],
  }) async {
    await Settings.setValue(_librariesKey, jsonEncode(entries ?? [_entry()]));
    await Settings.setValue(_foldersKey, jsonEncode(folders));
  }

  AttachedLibraryPortability newPortability() => AttachedLibraryPortability(
    pathExists: (path) async {
      checked.add(path);
      return existing.contains(path);
    },
  );

  void newRepository() {
    repository = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async {
        probed.add(path);
        return probe(path);
      },
      copyByDefault: false,
    );
    AttachedLibrariesRepository.instance = repository;
  }

  setUp(() async {
    cache = _FailingCache();
    await Settings.init(cacheProvider: cache);
    existing = {_newFile, _newFolder};
    checked = [];
    probed = [];
    configured = [];
    probe = (_) async => _matching();
    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    newRepository();
    revealed = Completer<void>()..complete();
    AttachedLibrariesRepository.portableMigrationGate = () => revealed.future;
    AttachedLibraryRegistry.startupGate = () async {
      await revealed.future;
      await repository.preparePortablePaths();
    };
    AttachedLibraryRegistry.configureEngineSource =
        ({required slug, dbPath, required immutable}) async {
          configured.add((slug, dbPath));
        };
  });

  tearDown(() async {
    if (!revealed.isCompleted) revealed.complete();
    cache.failures = 0;
    await registry.closeAll();
    await repository.dispose();
    AttachedLibraryPortability.instance = previousPortability;
    AttachedLibraryRegistry.instance = previousRegistry;
    AttachedLibrariesRepository.instance = previousRepository;
    AttachedLibraryRegistry.startupGate = previousGate;
    AttachedLibrariesRepository.portableMigrationGate = previousMigrationGate;
    AttachedLibraryRegistry.configureEngineSource = previousEngine;
    AttachedLibraryRegistry.openCheck = previousOpenCheck;
  });

  test('רישום המעבר וחשיפת החלון אינם ממתינים ל-probe', () async {
    await save();
    revealed = Completer<void>();
    final started = Completer<void>();
    final release = Completer<AttachedLibraryProbeResult>();
    probe = (_) {
      if (!started.isCompleted) started.complete();
      return release.future;
    };
    addTearDown(() {
      if (!release.isCompleted) release.complete(_matching());
    });

    await portability.recordMove(_oldRoot, _newRoot);
    final preparing = repository.preparePortablePaths();
    await Future<void>.delayed(Duration.zero);
    expect(checked, isEmpty);
    expect(probed, isEmpty);
    expect(registry.visibleLibraries, isEmpty);
    expect(registry.librariesIfKnown, isNull);
    expect(registry.libraries.single.path, _oldFile);
    await registry.enableEngineSources();
    expect(configured, isEmpty);

    revealed.complete();
    await started.future.timeout(const Duration(seconds: 2));
    expect(revealed.isCompleted, isTrue);
    expect(portability.hasPending, isTrue);
    expect(_savedLibraries().single['path'], _oldFile);
    release.complete(_matching());
    await preparing;
    await registry.engineSourcesSettled;
    expect(registry.libraries.single.path, _newFile);
    expect(configured, contains(('extra', _newFile)));
    expect(portability.hasPending, isFalse);
  });

  test('תיקייה, מקור וכל המטא-נתונים נשמרים יחד', () async {
    final original = _entry(folder: r'e:/Books');
    await save(entries: [original], folders: [_oldFolder]);
    await portability.recordMove(_oldRoot, _newRoot);
    await repository.preparePortablePaths();

    expect(_savedLibraries(), [
      {...original, 'path': _newFile, 'origin': 'folder:$_newFolder'},
    ]);
    expect(_savedFolders(), [_newFolder]);
    expect(registry.libraries.single.folderPath, _newFolder);
    expect(registry.libraries.single.official?.verified, isTrue);
    expect(portability.hasPending, isFalse);
  });

  test('כשל בכתיבה השנייה שומר journal ומשלים גם אחרי הפעלה חוזרת', () async {
    final original = _entry(folder: _oldFolder);
    await save(entries: [original], folders: [_oldFolder]);
    await portability.recordMove(_oldRoot, _newRoot);
    final events = <Set<String>>[];
    final subscription = repository.changes.listen(events.add);
    addTearDown(subscription.cancel);
    cache.arm(_foldersKey);

    await expectLater(repository.preparePortablePaths(), throwsStateError);
    expect(_savedLibraries().single['path'], _newFile);
    expect(_savedLibraries().single['origin'], 'folder:$_newFolder');
    expect(_savedFolders(), [_oldFolder]);
    expect(portability.hasPending, isTrue);
    expect(events, isEmpty);

    await repository.dispose();
    await registry.closeAll();
    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    newRepository();
    probe = (_) => throw StateError('prepared journal must not probe again');
    await repository.preparePortablePaths();

    expect(_savedFolders(), [_newFolder]);
    expect(registry.libraries.single.path, _newFile);
    expect(registry.libraries.single.folderPath, _newFolder);
    expect(_savedLibraries(), [
      {...original, 'path': _newFile, 'origin': 'folder:$_newFolder'},
    ]);
    expect(probed, [_newFile]);
    expect(portability.hasPending, isFalse);
    final snapshot = cache.snapshot();
    await repository.preparePortablePaths();
    expect(cache.snapshot(), snapshot);
  });

  for (final failKey in [
    AttachedLibraryPortability.journalKey,
    _librariesKey,
    _foldersKey,
  ]) {
    for (final persisted in [false, true]) {
      test('כשל כתיבה ב-$failKey אחרי שמירה=$persisted נשאר עקבי', () async {
        await save(
          entries: [_entry(folder: _oldFolder)],
          folders: [_oldFolder],
        );
        expect(registry.libraries.single.path, _oldFile);
        await portability.recordMove(_oldRoot, _newRoot);
        cache.arm(failKey, afterWrite: persisted);
        final events = <Set<String>>[];
        final subscription = repository.changes.listen(events.add);
        addTearDown(subscription.cancel);

        await expectLater(repository.preparePortablePaths(), throwsStateError);
        expect(registry.libraries.single.path, _oldFile);
        expect(registry.librariesIfKnown, isNull);
        expect(events, isEmpty);
        await repository.preparePortablePaths();
        await Future<void>.delayed(Duration.zero);
        expect(registry.libraries.single.path, _newFile);
        expect(_savedFolders(), [_newFolder]);
        expect(events, hasLength(1));
      });
    }
  }

  for (final persisted in [false, true]) {
    test('כשל ניקוי journal (persisted=$persisted) נשאר בר התאוששות', () async {
      await save(
        entries: [_entry(folder: _oldFolder)],
        folders: [_oldFolder],
      );
      await portability.recordMove(_oldRoot, _newRoot);
      cache.arm(
        AttachedLibraryPortability.journalKey,
        valueMatches: (value) => value is String && value.startsWith('root:'),
        afterWrite: persisted,
      );

      await expectLater(repository.preparePortablePaths(), throwsStateError);
      expect(_savedLibraries().single['path'], _newFile);
      expect(_savedFolders(), [_newFolder]);
      expect(portability.hasPending, isTrue);
      expect(registry.librariesIfKnown, isNull);
      await repository.preparePortablePaths();
      expect(portability.hasPending, isFalse);
      expect(registry.libraries.single.path, _newFile);
      expect(probed, [_newFile]);
    });
  }

  test('כשל ברישום אינו משחרר קוראים ומסתיים בניסיון הבא', () async {
    await save();
    cache.arm(AttachedLibraryPortability.journalKey);
    await expectLater(
      portability.recordMove(_oldRoot, _newRoot),
      throwsStateError,
    );
    expect(
      Settings.containsKey(AttachedLibraryPortability.journalKey),
      isFalse,
    );
    expect(portability.hasPending, isTrue);
    expect(registry.visibleLibraries, isEmpty);
    expect(registry.librariesIfKnown, isNull);
    await repository.preparePortablePaths();
    expect(registry.libraries.single.path, _newFile);
    expect(portability.hasPending, isFalse);
  });

  test('עריכה זרה אחרי כתיבה חלקית אינה נדרסת בשחזור', () async {
    await save(
      entries: [_entry(folder: _oldFolder)],
      folders: [_oldFolder],
    );
    await portability.recordMove(_oldRoot, _newRoot);
    cache.arm(_foldersKey);
    await expectLater(repository.preparePortablePaths(), throwsStateError);
    const foreign = r'G:\Unrelated';
    await Settings.setValue(_foldersKey, jsonEncode([_oldFolder, foreign]));

    await repository.preparePortablePaths();
    expect(_savedFolders(), [_newFolder, foreign]);
    expect(registry.librariesIfKnown!.single.path, _newFile);
    expect(portability.hasPending, isFalse);
  });

  test('שחזור שומר עריכת רשומה שהועברה, הסרה והוספה גם אם נכשל שוב', () async {
    final original = _entry(folder: _oldFolder);
    final removed = {
      ..._entry(path: r'H:\Deleted\other.db'),
      'slug': 'removed',
    };
    await save(entries: [original, removed], folders: [_oldFolder]);
    await portability.recordMove(_oldRoot, _newRoot);
    cache.arm(_foldersKey);
    await expectLater(repository.preparePortablePaths(), throwsStateError);

    final updatedPin = AttachedLibraryUpdateSource(
      libraryId: 'extra',
      manifestUrl: 'https://backup.example.com/manifest.json',
      publicKey: base64Encode(List.filled(32, 2)),
    );
    final edited = {
      ..._savedLibraries().first as Map<String, dynamic>,
      'hidden': false,
      'priority': 13,
      'updateSource': updatedPin.toJson(),
    };
    final added = {..._entry(path: r'H:\Added\other.db'), 'slug': 'new'};
    await save(entries: [edited, added], folders: [_oldFolder]);
    probe = (_) async => AttachedLibraryProbeResult(
      slug: 'extra',
      fingerprint: _fingerprint,
      bookCount: 2,
      capabilities: const {AttachedLibraryCapability.toc},
      updateSource: updatedPin,
    );
    cache.arm(_librariesKey, afterWrite: true);

    await expectLater(repository.preparePortablePaths(), throwsStateError);
    expect(portability.hasPending, isTrue);
    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    await repository.preparePortablePaths();

    expect(_savedLibraries(), [edited, added]);
    expect(_savedFolders(), [_newFolder]);
    expect(portability.hasPending, isFalse);
  });

  test('רשומה פגומה באותו הנתיב נשמרת ומשחררת את התור', () async {
    await save(
      entries: [_entry(folder: _oldFolder)],
      folders: [_oldFolder],
    );
    await portability.recordMove(_oldRoot, _newRoot);
    cache.arm(_foldersKey);
    await expectLater(repository.preparePortablePaths(), throwsStateError);
    final replacement = {
      ..._savedLibraries().single as Map<String, dynamic>,
      'fingerprint': {'size': 4096, 'modifiedMs': 123456, 'dbVersion': 4},
    };
    await save(entries: [replacement], folders: [_oldFolder]);

    await repository.preparePortablePaths();

    expect(_savedLibraries(), [replacement]);
    expect(_savedFolders(), [_oldFolder]);
    expect(portability.hasPending, isFalse);
  });

  test('מעבר שהושלם משמש בסיס גם כשסמן השורש נשאר ישן', () async {
    await save(
      entries: [_entry(folder: _oldFolder)],
      folders: [_oldFolder],
    );
    await portability.recordMove(_oldRoot, _newRoot);
    await repository.preparePortablePaths();

    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    existing = {r'G:\Books\extra.db', r'G:\Books'};
    expect(portability.hasPending, isFalse);
    await portability.recordMove(_oldRoot, r'G:\Otzaria\otzaria_data');
    await repository.preparePortablePaths();

    expect(registry.libraries.single.path, r'G:\Books\extra.db');
    expect(_savedFolders(), [r'G:\Books']);
  });

  test('נרשם שורש גם כשהמסד מצורף רק לאחר ההעברה', () async {
    await save(entries: []);
    await portability.recordMove(_oldRoot, _newRoot);
    await repository.preparePortablePaths();
    expect(portability.hasPending, isFalse);
    await save(entries: [_entry(path: _newFile)]);

    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    existing = {r'G:\Books\extra.db'};
    await portability.recordMove(_oldRoot, r'G:\Otzaria\otzaria_data');
    await repository.preparePortablePaths();

    expect(registry.libraries.single.path, r'G:\Books\extra.db');
  });

  test('שורש מיושב בהפעלה ראשונה ונקרא בלי כתיבה בהפעלה הבאה', () async {
    await portability.recordMove(null, _newRoot);
    expect(portability.hasPending, isFalse);
    expect(portability.knownRoots, [_newRoot]);

    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    cache.arm(AttachedLibraryPortability.journalKey);
    await portability.recordMove(null, _newRoot);

    expect(portability.hasPending, isFalse);
    expect(cache.failures, 1);
  });

  test('מעברים שלא נבדקו מורכבים ישר לכונן האחרון', () async {
    await save(
      entries: [_entry(folder: _oldFolder)],
      folders: [_oldFolder],
    );
    existing = {r'G:\Books\extra.db', r'G:\Books'};
    await portability.recordMove(_oldRoot, _newRoot);
    await portability.recordMove(_newRoot, r'G:\Otzaria\otzaria_data');
    await repository.preparePortablePaths();

    expect(probed, [r'G:\Books\extra.db']);
    expect(checked, isNot(contains(_newFile)));
    expect(registry.libraries.single.path, r'G:\Books\extra.db');
    expect(_savedFolders(), [r'G:\Books']);
  });

  test('מעבר נוסף משלים plan שמור לפני בדיקת הכונן האחרון', () async {
    await save(
      entries: [_entry(folder: _oldFolder)],
      folders: [_oldFolder],
    );
    await portability.recordMove(_oldRoot, _newRoot);
    cache.arm(_foldersKey);
    await expectLater(repository.preparePortablePaths(), throwsStateError);
    existing = {r'G:\Books\extra.db', r'G:\Books'};
    await portability.recordMove(_newRoot, r'G:\Otzaria\otzaria_data');
    await repository.preparePortablePaths();

    expect(probed, [_newFile, r'G:\Books\extra.db']);
    expect(registry.libraries.single.path, r'G:\Books\extra.db');
    expect(registry.libraries.single.folderPath, r'G:\Books');
    expect(_savedFolders(), [r'G:\Books']);
    expect(portability.redirectedPath(_oldFile), r'G:\Books\extra.db');
  });

  test('פעולה שנשלחה בזמן probe משתמשת ברשומה ובהרשאות החדשות', () async {
    await save(entries: [_entry(hidden: false)]);
    final selected = registry.libraries.single;
    final started = Completer<void>();
    final release = Completer<AttachedLibraryProbeResult>();
    probe = (_) {
      if (!started.isCompleted) started.complete();
      return release.future;
    };
    addTearDown(() {
      if (!release.isCompleted) release.complete(_matching(immutable: true));
    });
    await portability.recordMove(_oldRoot, _newRoot);
    final preparing = repository.preparePortablePaths();
    await started.future.timeout(const Duration(seconds: 2));
    final hidden = repository.setHidden(selected, true);
    release.complete(_matching(immutable: true));
    await preparing;
    await hidden;

    final current = registry.libraries.single;
    expect(current.path, _newFile);
    expect(current.hidden, isTrue);
    expect(current.immutable, isTrue);
    expect(current.fingerprint, selected.fingerprint);
    expect(current.updateSource, selected.updateSource);
  });

  test('בחירה ישנה אינה מוחקת מסד אחר שצורף לנתיב שהתפנה', () async {
    await save(entries: [_entry(hidden: false)]);
    final selected = registry.libraries.single;
    final started = Completer<void>();
    final release = Completer<AttachedLibraryProbeResult>();
    const replacement = AttachedLibraryProbeResult(
      slug: 'replacement',
      fingerprint: _fingerprint,
      bookCount: 2,
      capabilities: {AttachedLibraryCapability.toc},
    );
    probe = (path) {
      if (path == _oldFile) return Future.value(replacement);
      if (!started.isCompleted) started.complete();
      return release.future;
    };
    addTearDown(() {
      if (!release.isCompleted) release.complete(_matching());
    });
    await portability.recordMove(_oldRoot, _newRoot);
    final preparing = repository.preparePortablePaths();
    await started.future.timeout(const Duration(seconds: 2));
    final importing = repository.importFile(_oldFile);
    final removing = repository.remove(selected);
    release.complete(_matching());
    await preparing;
    final imported = await importing;
    await removing;

    expect(imported.isOk, isTrue);
    expect(registry.libraries.single.path, _oldFile);
    expect(registry.libraries.single.slug, 'replacement');
  });

  test('בחירה חדשה בנתיב הישן עדיין פועלת על המסד החדש', () async {
    await save(entries: [_entry(hidden: false)]);
    await portability.recordMove(_oldRoot, _newRoot);
    await repository.preparePortablePaths();
    probe = (_) async => const AttachedLibraryProbeResult(
      slug: 'replacement',
      fingerprint: _fingerprint,
      bookCount: 2,
      capabilities: {AttachedLibraryCapability.toc},
    );
    final imported = await repository.importFile(_oldFile);
    expect(imported.isOk, isTrue);

    await repository.setHidden(imported.library!, true);

    expect(
      registry.libraries.singleWhere((l) => l.slug == 'extra').hidden,
      isFalse,
    );
    final replacement = registry.libraries.singleWhere(
      (l) => l.slug == 'replacement',
    );
    expect(replacement.path, _oldFile);
    expect(replacement.hidden, isTrue);
  });

  test('בחירה ישנה שיעדה הוסר אינה נופלת למסד חדש בנתיב הישן', () async {
    await save(entries: [_entry(hidden: false)]);
    final selected = registry.libraries.single;
    await portability.recordMove(_oldRoot, _newRoot);
    await repository.preparePortablePaths();
    final migrated = registry.libraries.single;
    probe = (_) async => const AttachedLibraryProbeResult(
      slug: 'replacement',
      fingerprint: _fingerprint,
      bookCount: 2,
      capabilities: {AttachedLibraryCapability.toc},
    );
    final imported = await repository.importFile(_oldFile);
    expect(imported.isOk, isTrue);
    await repository.remove(migrated);
    await repository.remove(selected);

    expect(registry.libraries.single.path, _oldFile);
    expect(registry.libraries.single.slug, 'replacement');
  });

  test('הסרת תיקייה שנשלחה עם הנתיב הישן פועלת על הנתיב המחודש', () async {
    await save(
      entries: [_entry(folder: _oldFolder)],
      folders: [_oldFolder],
    );
    await portability.recordMove(_oldRoot, _newRoot);
    await repository.removeFolder(_oldFolder);
    expect(registry.libraries, isEmpty);
    expect(_savedFolders(), isEmpty);
  });

  test('פתיחת מסד ממתינה להעברה ופותרת מחדש את ה-path לאחר השער', () async {
    await save();
    expect(registry.libraries.single.path, _oldFile);
    revealed = Completer<void>();
    await portability.recordMove(_oldRoot, _newRoot);
    final openedPaths = <String>[];
    AttachedLibraryRegistry.openCheck = (path, immutable) async {
      openedPaths.add(path);
      return false;
    };
    final opening = registry.repositoryFor('extra');
    await Future<void>.delayed(Duration.zero);
    expect(openedPaths, isEmpty);
    revealed.complete();
    expect(await opening, isNull);
    expect(openedPaths, [_newFile]);
    expect(probed, [_newFile]);
  });

  test('ייבוא וסנכרון קישורים מצלמים את הרשימה רק אחרי ההעברה', () async {
    await save();
    revealed = Completer<void>();
    await portability.recordMove(_oldRoot, _newRoot);
    final pathsAtSync = <String>[];
    final links = ExternalLinkRepository(
      registry: registry,
      cacheDbPath: () {
        pathsAtSync.add(registry.libraries.single.path);
        throw StateError('stop before opening cache fixture');
      },
    );
    final importLibraries = UserContentImporter.attachedLinkLibraries();
    final sync = expectLater(links.sync(), throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(pathsAtSync, isEmpty);
    expect(probed, isEmpty);
    revealed.complete();
    expect((await importLibraries).single.path, _newFile);
    await sync;
    expect(pathsAtSync, [_newFile]);
  });

  test('נתיבים פנימיים מועברים גם ב-POSIX בלי probe ובגבולות תיקייה', () async {
    final original = _entry(
      path: '/old/data/db/extra.db',
      folder: '/old/data/db',
    );
    final sibling = _entry(path: '/old/data2/other.db');
    await save(entries: [original, sibling], folders: ['/old/data/db']);
    probe = (_) => throw StateError('internal move must not probe');
    await portability.recordMove('/old/data', '/new/data');
    await repository.preparePortablePaths();

    expect(_savedLibraries(), [
      {
        ...original,
        'path': '/new/data/db/extra.db',
        'origin': 'folder:/new/data/db',
      },
      sibling,
    ]);
    expect(_savedFolders(), ['/new/data/db']);
    expect(checked, isEmpty);
    expect(probed, isEmpty);
  });

  test('אימות זהות נכשל, כונן אחר או מקור קיים אינם משנים נתיבים', () async {
    for (final scenario in [
      (path: _oldFile, existing: <String>{}, result: _matching()),
      (
        path: _oldFile,
        existing: {_oldFile, _newFile},
        result: _matching(),
      ),
      (
        path: r'G:\Books\extra.db',
        existing: {_newFile},
        result: _matching(),
      ),
      (
        path: r'E:Books\extra.db',
        existing: {_newFile},
        result: _matching(),
      ),
      (
        path: r'\\server\Books\extra.db',
        existing: {_newFile},
        result: _matching(),
      ),
      (
        path: _oldFile,
        existing: {_newFile},
        result: const AttachedLibraryProbeResult(
          slug: 'another',
          fingerprint: _fingerprint,
          bookCount: 2,
          capabilities: {AttachedLibraryCapability.toc},
        ),
      ),
      (
        path: _oldFile,
        existing: {_newFile},
        result: const AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: AttachedLibraryFingerprint(
            size: 4097,
            modifiedMs: 123456,
            dbVersion: '4',
          ),
          bookCount: 2,
          capabilities: {AttachedLibraryCapability.toc},
        ),
      ),
      (
        path: _oldFile,
        existing: {_newFile},
        result: const AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: _fingerprint,
          bookCount: 3,
          capabilities: {AttachedLibraryCapability.toc},
        ),
      ),
      (
        path: _oldFile,
        existing: {_newFile},
        result: const AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: _fingerprint,
          bookCount: 2,
          capabilities: {},
        ),
      ),
      (
        path: _oldFile,
        existing: {_newFile},
        result: const AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: _fingerprint,
          bookCount: 2,
          capabilities: {AttachedLibraryCapability.toc},
        ),
      ),
      (
        path: _oldFile,
        existing: {_newFile},
        result: const AttachedLibraryProbeResult.failure(
          AttachedLibraryProblem.notSqlite,
        ),
      ),
    ]) {
      final original = _entry(path: scenario.path);
      await save(entries: [original]);
      existing = scenario.existing;
      probe = (_) async => scenario.result;
      await portability.recordMove(_oldRoot, _newRoot);
      await repository.preparePortablePaths();
      expect(_savedLibraries(), [original], reason: scenario.toString());
    }
  });

  test('תיקייה לא מזוהה במלואה ומועמד כפול נשארים ללא שינוי', () async {
    for (final scenario in [
      (
        entries: [
          _entry(folder: _oldFolder),
          _entry(path: r'E:\Books\missing.db', folder: _oldFolder),
        ],
        folders: [_oldFolder],
      ),
      (
        entries: [
          _entry(),
          _entry(path: _newFile),
        ],
        folders: <String>[],
      ),
      (
        entries: [_entry(folder: _oldFolder)],
        folders: [_oldFolder, _newFolder],
      ),
      (
        entries: [
          _entry(folder: _oldFolder),
          <String, dynamic>{'origin': 'folder:$_oldFolder', 'broken': true},
        ],
        folders: [_oldFolder],
      ),
    ]) {
      await save(entries: scenario.entries, folders: scenario.folders);
      await portability.recordMove(_oldRoot, _newRoot);
      await repository.preparePortablePaths();
      expect(_savedLibraries(), scenario.entries);
      expect(_savedFolders(), scenario.folders);
    }
  });

  test('JSON פגום אינו נדרס או מתפרש כהסרת מסדים', () async {
    await Settings.setValue(_librariesKey, '{"broken": true}');
    await Settings.setValue(_foldersKey, jsonEncode([_oldFolder]));
    await portability.recordMove(_oldRoot, _newRoot);
    await expectLater(repository.preparePortablePaths(), throwsFormatException);
    expect(Settings.getValue<String>(_librariesKey), '{"broken": true}');
    expect(registry.librariesIfKnown, isNull);
    expect(portability.hasPending, isTrue);
  });

  test('מיגרציה ניידת רושמת כשל ושומרת root ישן עד שיומן נשמר', () async {
    final root = await Directory.systemTemp.createTemp('portable-journal');
    final executable = p.join(root.path, 'otzaria.exe');
    final previousDataRoot = AppPaths.cachedDataRootPath;
    await File(executable).writeAsString('test');
    await File(p.join(root.path, AppPaths.portableMarkerFileName))
        .writeAsString('');
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(executable);
    final dataRoot = await AppPaths.getDataRootPath();
    await Directory(dataRoot).create(recursive: true);
    final rootRecord = File(p.join(dataRoot, '.otzaria_portable_root'));
    final oldRoot = p.join(root.path, 'previous-data');
    await rootRecord.writeAsString(oldRoot);
    addTearDown(() async {
      AppPaths.debugOverrideResolvedExecutable(null);
      AppPaths.debugOverrideDataRootPath(previousDataRoot);
      await root.delete(recursive: true);
    });
    await save(entries: [_entry(path: p.join(oldRoot, 'extra.db'))]);
    final libraryPath = p.join(oldRoot, 'library');
    await Settings.setValue(SettingsRepository.keyLibraryPath, libraryPath);
    cache.arm(AttachedLibraryPortability.journalKey);

    await PortablePaths.migrateIfMoved();
    expect(await rootRecord.readAsString(), oldRoot);
    expect(portability.hasPending, isTrue);
    expect(checked, isEmpty);
    expect(
      Settings.getValue<String>(SettingsRepository.keyLibraryPath),
      libraryPath,
    );
    final lastRoot = p.join(root.path, 'last-data');
    await Directory(dataRoot).rename(lastRoot);
    AppPaths.debugOverrideDataRootPath(lastRoot);
    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    await PortablePaths.migrateIfMoved();
    expect(
      await File(p.join(lastRoot, '.otzaria_portable_root')).readAsString(),
      lastRoot,
    );
    expect(registry.libraries.single.path, p.join(oldRoot, 'extra.db'));
    await repository.preparePortablePaths();
    expect(registry.libraries.single.path, p.join(lastRoot, 'extra.db'));
    expect(
      Settings.getValue<String>(SettingsRepository.keyLibraryPath),
      p.join(lastRoot, 'library'),
    );
  });

  test('retry שומר שורש מהזיכרון כשהסמן נעלם אחרי כשל כתיבה', () async {
    final root = await Directory.systemTemp.createTemp('portable-memory-root');
    final executable = p.join(root.path, 'otzaria.exe');
    final previousDataRoot = AppPaths.cachedDataRootPath;
    await File(p.join(root.path, AppPaths.portableMarkerFileName))
        .writeAsString('');
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(executable);
    addTearDown(() async {
      AppPaths.debugOverrideResolvedExecutable(null);
      AppPaths.debugOverrideDataRootPath(previousDataRoot);
      await root.delete(recursive: true);
    });
    final currentRoot = await AppPaths.getDataRootPath();
    await Directory(currentRoot).create(recursive: true);
    final oldRoot = p.join(root.path, 'previous-data');
    final rootRecord = File(p.join(currentRoot, '.otzaria_portable_root'));
    await rootRecord.writeAsString(oldRoot);
    await save(entries: [_entry(path: p.join(oldRoot, 'extra.db'))]);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(oldRoot, 'library'),
    );
    await Settings.setValue(
      SettingsRepository.keyIndexPath,
      p.join(oldRoot, 'index'),
    );
    cache.arm(AttachedLibraryPortability.journalKey);

    await PortablePaths.migrateIfMoved();
    expect(portability.hasPending, isTrue);
    expect(portability.knownRoots, isEmpty);
    expect(await rootRecord.readAsString(), oldRoot);
    await rootRecord.delete();

    await PortablePaths.retryFailedStartupMigration();

    expect(await rootRecord.readAsString(), currentRoot);
    expect(
      Settings.getValue<String>(SettingsRepository.keyLibraryPath),
      p.join(currentRoot, 'library'),
    );
    expect(
      Settings.getValue<String>(SettingsRepository.keyIndexPath),
      p.join(currentRoot, 'index'),
    );
    expect(_savedLibraries().single['path'], p.join(oldRoot, 'extra.db'));
    expect(checked, isEmpty);
    expect(probed, isEmpty);
    await repository.preparePortablePaths();
    expect(registry.libraries.single.path, p.join(currentRoot, 'extra.db'));
    expect(portability.hasPending, isFalse);
  });

  test('יומן ממתין מתעדכן לכונן האחרון גם בלי סמן שורש', () async {
    final root = await Directory.systemTemp.createTemp('portable-no-marker');
    final executable = p.join(root.path, 'otzaria.exe');
    final previousDataRoot = AppPaths.cachedDataRootPath;
    await File(p.join(root.path, AppPaths.portableMarkerFileName))
        .writeAsString('');
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(executable);
    addTearDown(() async {
      AppPaths.debugOverrideResolvedExecutable(null);
      AppPaths.debugOverrideDataRootPath(previousDataRoot);
      await root.delete(recursive: true);
    });
    final previousRoot = p.join(root.path, 'previous');
    final intermediateRoot = p.join(root.path, 'intermediate');
    final currentRoot = await AppPaths.getDataRootPath();
    await save(entries: [_entry(path: p.join(previousRoot, 'extra.db'))]);
    await portability.recordMove(previousRoot, intermediateRoot);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(intermediateRoot, 'library'),
    );
    await Settings.setValue(
      SettingsRepository.keyIndexPath,
      p.join(previousRoot, 'index'),
    );

    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    cache.failFlush = true;
    await PortablePaths.migrateIfMoved();
    expect(
      Settings.getValue<String>(SettingsRepository.keyLibraryPath),
      p.join(intermediateRoot, 'library'),
    );
    expect(
      Settings.getValue<String>(SettingsRepository.keyIndexPath),
      p.join(previousRoot, 'index'),
    );

    cache.arm(SettingsRepository.keyLibraryPath);
    await expectLater(
      PortablePaths.retryFailedStartupMigration(),
      throwsStateError,
    );
    expect(portability.hasPending, isTrue);
    expect(registry.librariesIfKnown, isNull);
    expect(
      Settings.getValue<String>(SettingsRepository.keyLibraryPath),
      p.join(intermediateRoot, 'library'),
    );

    final originalGate = AttachedLibrariesRepository.portableMigrationGate;
    AttachedLibrariesRepository.portableMigrationGate = () async {
      await originalGate();
      await PortablePaths.retryFailedStartupMigration();
    };
    await repository.preparePortablePaths();

    expect(registry.libraries.single.path, p.join(currentRoot, 'extra.db'));
    expect(
      Settings.getValue<String>(SettingsRepository.keyLibraryPath),
      p.join(currentRoot, 'library'),
    );
    expect(
      Settings.getValue<String>(SettingsRepository.keyIndexPath),
      p.join(currentRoot, 'index'),
    );
  });

  test('root שכבר עודכן אינו מאבד שחזור של כתיבת תיקיות שנכשלה', () async {
    final root = await Directory.systemTemp.createTemp('portable-restart');
    final executable = p.join(root.path, 'otzaria.exe');
    final previousDataRoot = AppPaths.cachedDataRootPath;
    await File(executable).writeAsString('test');
    await File(p.join(root.path, AppPaths.portableMarkerFileName))
        .writeAsString('');
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(executable);
    final currentRoot = await AppPaths.getDataRootPath();
    await Directory(currentRoot).create(recursive: true);
    final oldRoot = p.join(root.path, 'previous-data');
    final rootRecord = File(p.join(currentRoot, '.otzaria_portable_root'));
    await rootRecord.writeAsString(oldRoot);
    addTearDown(() async {
      AppPaths.debugOverrideResolvedExecutable(null);
      AppPaths.debugOverrideDataRootPath(previousDataRoot);
      await root.delete(recursive: true);
    });
    final oldFolder = p.join(oldRoot, 'books');
    final newFolder = p.join(currentRoot, 'books');
    await save(
      entries: [_entry(path: p.join(oldFolder, 'extra.db'), folder: oldFolder)],
      folders: [oldFolder],
    );

    await PortablePaths.migrateIfMoved();
    expect(await rootRecord.readAsString(), currentRoot);
    cache.arm(_foldersKey);
    await expectLater(repository.preparePortablePaths(), throwsStateError);
    expect(_savedLibraries().single['path'], p.join(newFolder, 'extra.db'));
    expect(_savedFolders(), [oldFolder]);

    portability = newPortability();
    AttachedLibraryPortability.instance = portability;
    await PortablePaths.migrateIfMoved();
    expect(portability.hasPending, isTrue);
    await repository.preparePortablePaths();
    expect(_savedFolders(), [newFolder]);
    expect(registry.libraries.single.folderPath, newFolder);
    expect(portability.hasPending, isFalse);
  });
}

class _FailingCache extends MemoryCacheProvider {
  String? failKey;
  int failures = 0;
  bool failFlush = false;

  bool Function(Object?)? valueMatches;
  bool afterWrite = false;

  void arm(
    String key, {
    bool Function(Object?)? valueMatches,
    bool afterWrite = false,
  }) {
    failKey = key;
    failures = 1;
    this.valueMatches = valueMatches;
    this.afterWrite = afterWrite;
  }

  bool _fails(String key, Object? value) {
    if (failures == 0 || failKey != key || valueMatches?.call(value) == false) {
      return false;
    }
    failures--;
    return true;
  }

  @override
  Future<void> flush() async {
    if (!failFlush) return;
    failFlush = false;
    throw StateError('injected flush failure');
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    final fail = _fails(key, value);
    if (!fail || afterWrite) await super.setObject(key, value);
    if (fail) throw StateError('injected failure: $key');
  }

  @override
  Future<void> remove(String key) async {
    final fail = _fails(key, null);
    if (!fail || afterWrite) await super.remove(key);
    if (fail) throw StateError('injected remove failure: $key');
  }

  Map<String, Object?> snapshot() => {
    for (final key in getKeys().cast<String>()) key: getValue<Object?>(key),
  };
}
