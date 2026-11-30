import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_location_result.dart';
import 'package:otzaria/attached_libraries/models/attached_library_folder_location_result.dart';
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

typedef _Folder = ({
  AttachedLibraryFolderSelection selection,
  String target,
  List<Map<String, dynamic>> before,
  Map<String, List<int>> bytes,
});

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
  late _FaultCache cache;
  late AttachedLibraryPortability portability;
  late _Registry registry;
  late AttachedLibrariesRepository repository;
  late Future<AttachedLibraryProbeResult> Function(String) probe;
  late List<String> probed;

  setUp(() async {
    cache = _FaultCache();
    await Settings.init(cacheProvider: cache);
    temporary = await Directory.systemTemp.createTemp(
      'attached_folder_location_',
    );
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
      ..beforeClose = null
      ..onPublish = null;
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

  List<Map<String, dynamic>> rawLibraries() => [
    for (final value
        in jsonDecode(Settings.getValue<String>(_librariesKey)!) as List)
      Map<String, dynamic>.from(value as Map),
  ];

  Future<_Folder> folder({bool move = true}) async {
    final first = fixture('old', slug: 'alpha');
    fixture('old', slug: 'beta');
    final unrelated = fixture('unrelated', slug: 'gamma');
    expect((await repository.importFile(unrelated)).isOk, isTrue);
    final original = p.dirname(first);
    await repository.addFolder(original);
    await _store.saveLibraries([
      for (final library in registry.libraries)
        library.copyWith(
          displayName: 'שם אישי ${library.slug}',
          hidden: library.slug == 'alpha',
          priority: library.slug == 'alpha' ? 17 : 23,
          placement: AttachedLibraryPlacement.mergeIntoLibrary,
        ),
    ]);
    registry.update(_store.loadLibrariesOrNull()!);
    final bytes = {
      for (final library in registry.libraries)
        library.slug: File(library.path).readAsBytesSync(),
    };
    final target = p.join(temporary.path, 'new');
    if (move) {
      Directory(original).renameSync(target);
      await repository.rescan();
    }
    // שדות עתידיים אינם עוברים דרך toJson מצמצם בזמן שינוי הנתיב.
    final raw = rawLibraries();
    for (final entry in raw) {
      entry['futurePreference'] = {
        'value': entry['slug'],
        'nested': [true, 7],
      };
    }
    await Settings.setValue(_librariesKey, jsonEncode(raw));
    final items = _store.loadLibrariesOrNull()!;
    registry.update(items);
    final selection = AttachedLibraryFolderSelection(
      path: original,
      libraries: items.where((library) => library.folderPath == original),
    );
    expect(selection.libraries, hasLength(2));
    expect(
      selection.libraries.every(
        (library) =>
            library.status ==
            (move
                ? AttachedLibraryStatus.unreachable
                : AttachedLibraryStatus.ok),
      ),
      isTrue,
    );
    probed.clear();
    cache.resetCounts();
    registry.closed.clear();
    return (
      selection: selection,
      target: target,
      before: rawLibraries(),
      bytes: bytes,
    );
  }

  void expectOriginal(_Folder input) {
    expect(rawLibraries(), input.before);
    expect(_store.loadFolders(), [input.selection.path]);
    expect(
      registry.libraries
          .where((library) => library.folderPath != null)
          .map((library) => library.folderPath),
      everyElement(input.selection.path),
    );
  }

  void expectMoved(_Folder input) {
    expect(_store.loadFolders(), [input.target]);
    final actual = rawLibraries();
    final expected = [
      for (final entry in input.before)
        if (entry['origin'] == 'folder:${input.selection.path}')
          ({
            ...entry,
            'path': p.join(input.target, p.basename(entry['path'] as String)),
            'origin': 'folder:${input.target}',
            'immutable': false,
            'status': AttachedLibraryStatus.ok.name,
          }..remove('problem'))
        else
          entry,
    ];
    expect(actual, expected);
    expect(portability.hasPending, isFalse);
    for (final library in input.selection.libraries) {
      final path = p.join(input.target, p.basename(library.path));
      expect(registry.pathFor(BookSource.attached(library.slug)), path);
      expect(File(path).readAsBytesSync(), input.bytes[library.slug]);
    }
  }

  test('כל המסדים מתפרסמים יחד עם ההעדפות, הסדר והשדות הלא מוכרים', () async {
    final input = await folder();
    var publications = 0;
    registry.onPublish = (libraries) {
      publications++;
      expect(_store.loadFolders(), [input.target]);
      expect(
        libraries
            .where((library) => library.folderPath != null)
            .map((library) => library.folderPath),
        everyElement(input.target),
      );
      expect(registry.librariesIfKnown, isNull);
    };
    final result = await repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    expect(result.isOk, isTrue, reason: result.problem.toString());
    expect(result.selection!.path, input.target);
    expect(
      result.selection!.libraries.map((library) => library.slug),
      unorderedEquals(['alpha', 'beta']),
    );
    expect(registry.closed, ['alpha', 'beta']);
    expect(publications, 1);
    expectMoved(input);
    final opened = await registry.repositoryFor('alpha');
    try {
      expect(opened, isNotNull);
      expect(registry.isOpen('alpha'), isTrue);
      await registry.close('alpha');
      expect(registry.isOpen('alpha'), isFalse);
      expect(Directory(input.selection.path).existsSync(), isFalse);
    } finally {
      await opened?.database.closeInBackground();
    }
  });

  test('צילום הבחירה מעתיק את הרשימה ואוסר שינוי שלה', () async {
    final input = await folder();
    final members = [...input.selection.libraries];
    final selected = AttachedLibraryFolderSelection(
      path: input.selection.path,
      libraries: members,
    );
    members.clear();
    expect(selected.libraries, hasLength(2));
    expect(() => selected.libraries.clear(), throwsUnsupportedError);
    expect(
      (await repository.selectNewFolderLocation(selected, input.target)).isOk,
      isTrue,
    );
  });

  test('קבצים מוסתרים ותיקיות פנימיות אינם חברים בסריקה או ביומן', () async {
    final input = await folder();
    final hidden = File(p.join(input.target, '.hidden.db'))
      ..writeAsStringSync('not a database');
    File(p.join(input.target, 'notes.txt')).writeAsStringSync('unchanged');
    final nested = Directory(p.join(input.target, 'nested'))..createSync();
    File(p.join(nested.path, 'foreign.db')).writeAsStringSync('ignored');
    expect(
      (await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      )).isOk,
      isTrue,
    );
    expectMoved(input);
    expect(hidden.readAsStringSync(), 'not a database');
    expect(probed.any((path) => p.basename(path).startsWith('.')), isFalse);
    expect(probed.any((path) => p.dirname(path) == nested.path), isFalse);
  });

  for (final mismatch in [
    'missing member',
    'extra database',
    'different identity',
    'changed fingerprint',
  ]) {
    test('בחירת תיקייה נדחית לפני כתיבה: $mismatch', () async {
      final input = await folder();
      final target = p.join(input.target, 'beta.db');
      switch (mismatch) {
        case 'missing member':
          File(target).deleteSync();
        case 'extra database':
          fixture('new', slug: 'extra');
        case 'different identity':
          File(target).deleteSync();
          final other = fixture('foreign', slug: 'other');
          File(other).renameSync(target);
        case 'changed fingerprint':
          File(target).setLastModifiedSync(DateTime.utc(2030));
      }
      final beforeJournal = Settings.getValue<String>(
        AttachedLibraryPortability.journalKey,
      );
      final result = await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      );
      expect(result.problem, AttachedLibraryLocationProblem.identityMismatch);
      expectOriginal(input);
      expect(cache.pathWrites, 0);
      expect(
        Settings.getValue<String>(AttachedLibraryPortability.journalKey),
        beforeJournal,
      );
      expect(portability.hasPending, isFalse);
    });
  }

  test('תיקייה ישנה שקיימת אינה מועתקת או מוחלפת', () async {
    final input = await folder(move: false);
    Directory(input.target).createSync();
    final result = await repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    expect(result.problem, AttachedLibraryLocationProblem.originalAvailable);
    expectOriginal(input);
    expect(probed, isEmpty);
    expect(cache.pathWrites, 0);
  });

  test('תיקייה חסרה או נתיב יחסי אינם נשמרים', () async {
    final input = await folder();
    for (final target in [p.join(temporary.path, 'missing'), 'relative']) {
      final result = await repository.selectNewFolderLocation(
        input.selection,
        target,
      );
      expect(result.problem, AttachedLibraryLocationProblem.targetUnavailable);
      expectOriginal(input);
    }
    expect(cache.pathWrites, 0);
  });

  test('תיקייה רשומה או תיקיית קובץ אחר אינן יעד פנוי', () async {
    final input = await folder();
    final unrelated = _store.loadLibrariesOrNull()!.singleWhere(
      (library) => library.slug == 'gamma',
    );
    final occupied = await repository.selectNewFolderLocation(
      input.selection,
      p.dirname(unrelated.path),
    );
    expect(occupied.problem, AttachedLibraryLocationProblem.targetInUse);
    await _store.saveFolders([input.selection.path, input.target]);
    final registered = await repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    expect(registered.problem, AttachedLibraryLocationProblem.targetInUse);
    expect(rawLibraries(), input.before);
  });

  for (final unsupported in [
    'empty',
    'copy',
    'no fingerprint',
    'duplicate slug',
  ]) {
    test('קבוצת תיקייה ללא זהות מלאה אינה נתמכת: $unsupported', () async {
      final input = await folder();
      final originals = input.selection.libraries;
      final members = switch (unsupported) {
        'empty' => <AttachedLibrary>[],
        'copy' => [
          originals.first.copyWith(mode: AttachedLibraryMode.copy),
          originals.last,
        ],
        'no fingerprint' => [
          AttachedLibrary.fromJson(
            {...originals.first.toJson()}..remove('fingerprint'),
          ),
          originals.last,
        ],
        _ => [originals.first, originals.first],
      };
      final result = await repository.selectNewFolderLocation(
        AttachedLibraryFolderSelection(
          path: input.selection.path,
          libraries: members,
        ),
        input.target,
      );
      expect(result.problem, AttachedLibraryLocationProblem.unsupported);
      expectOriginal(input);
      expect(probed, isEmpty);
    });
  }

  for (final changed in ['removed member', 'new member', 'changed identity']) {
    test('צילום ישן אינו מחליף קבוצת מסדים ששונתה: $changed', () async {
      final input = await folder();
      final entries = rawLibraries();
      switch (changed) {
        case 'removed member':
          entries.removeWhere((entry) => entry['slug'] == 'beta');
        case 'new member':
          entries.add({
            ...entries.firstWhere((entry) => entry['slug'] == 'beta'),
            'slug': 'third',
            'path': p.join(input.selection.path, 'third.db'),
          });
        case 'changed identity':
          entries.firstWhere(
            (entry) => entry['slug'] == 'beta',
          )['addedAt'] = DateTime.utc(2031)
              .toIso8601String();
      }
      await Settings.setValue(_librariesKey, jsonEncode(entries));
      registry.update(_store.loadLibrariesOrNull()!);
      final result = await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      );
      expect(result.problem, AttachedLibraryLocationProblem.selectionChanged);
      expect(rawLibraries(), entries);
      expect(probed, isEmpty);
    });
  }

  for (final failure in [
    'journal before',
    'journal after',
    'libraries before',
    'libraries after',
    'folders before',
    'folders after',
    'flush',
  ]) {
    test('כשל $failure אינו מפרסם זוג חלקי ומאפשר התאוששות', () async {
      final input = await folder();
      var publications = 0;
      registry.onPublish = (_) {
        publications++;
        final paths = _store
            .loadLibrariesOrNull()!
            .where((library) => library.folderPath != null)
            .map((library) => library.folderPath)
            .toSet();
        expect(paths, hasLength(1));
        expect(paths.single, _store.loadFolders().single);
      };
      cache.failKey = failure.startsWith('journal')
          ? AttachedLibraryPortability.journalKey
          : failure.startsWith('libraries')
          ? _librariesKey
          : failure.startsWith('folders')
          ? _foldersKey
          : null;
      cache.failAfterWrite = failure.endsWith('after');
      cache.failFlushAfterFolders = failure == 'flush';
      await expectLater(
        repository.selectNewFolderLocation(input.selection, input.target),
        throwsStateError,
      );
      expect(publications, 0);
      expect(portability.hasPending, isTrue);
      expect(registry.librariesIfKnown, isNull);
      for (final library in input.selection.libraries) {
        expect(registry.pathFor(BookSource.attached(library.slug)), isNull);
      }
      expect(
        registry.libraries
            .where((library) => library.folderPath != null)
            .map((library) => library.folderPath),
        everyElement(input.selection.path),
      );
      cache.resetFaults();
      await repository.preparePortablePaths();
      if (failure == 'journal before') {
        expectOriginal(input);
      } else {
        expectMoved(input);
      }
      final writes = cache.pathWrites;
      final retried = await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      );
      expect(retried.isOk, isTrue);
      expectMoved(input);
      if (failure != 'journal before') expect(cache.pathWrites, writes);
    });
  }

  test('runtime חדש משלים את שני המפתחות מן היומן לפני פתיחת מסד', () async {
    final input = await folder();
    cache.failKey = _foldersKey;
    await expectLater(
      repository.selectNewFolderLocation(input.selection, input.target),
      throwsStateError,
    );
    expect(_store.loadFolders(), [input.selection.path]);
    expect(
      _store
          .loadLibrariesOrNull()!
          .where((library) => library.folderPath != null)
          .map((library) => library.folderPath),
      everyElement(input.target),
    );
    portability = AttachedLibraryPortability();
    AttachedLibraryPortability.instance = portability;
    final fresh = AttachedLibraryRegistry(idleTimeout: null);
    try {
      expect(fresh.librariesIfKnown, isNull);
      expect(fresh.pathFor(BookSource.attached('alpha')), isNull);
      await repository.preparePortablePaths();
      expectMoved(input);
      await fresh.reset();
      expect(
        fresh.pathFor(BookSource.attached('alpha')),
        p.join(input.target, 'alpha.db'),
      );
    } finally {
      await fresh.closeAll();
    }
  });

  for (final invalidation in [
    'deleted target',
    'changed target',
    'old folder reused',
  ]) {
    test('שחזור מאמת מחדש את כל היעדים: $invalidation', () async {
      final input = await folder();
      cache.failKey = _foldersKey;
      await expectLater(
        repository.selectNewFolderLocation(input.selection, input.target),
        throwsStateError,
      );
      switch (invalidation) {
        case 'deleted target':
          File(p.join(input.target, 'beta.db')).deleteSync();
        case 'changed target':
          File(p.join(input.target, 'beta.db'))
              .setLastModifiedSync(DateTime.utc(2032));
        case 'old folder reused':
          Directory(input.selection.path).createSync();
      }
      portability = AttachedLibraryPortability();
      AttachedLibraryPortability.instance = portability;
      await repository.preparePortablePaths();
      expectOriginal(input);
      expect(portability.hasPending, isFalse);
    });
  }

  test('עריכת העדפה בזמן יומן חלקי נשמרת בלי כפיית המעבר הישן', () async {
    final input = await folder();
    cache.failKey = _foldersKey;
    await expectLater(
      repository.selectNewFolderLocation(input.selection, input.target),
      throwsStateError,
    );
    final edited = rawLibraries();
    final changed = edited.singleWhere((entry) => entry['slug'] == 'alpha');
    changed['hidden'] = false;
    changed['displayName'] = 'שם חדש אחרי כשל';
    changed['futurePreference'] = {'changed': true};
    await Settings.setValue(_librariesKey, jsonEncode(edited));
    await repository.preparePortablePaths();
    final current = rawLibraries().singleWhere(
      (entry) => entry['slug'] == 'alpha',
    );
    expect(current['path'], p.join(input.selection.path, 'alpha.db'));
    expect(current['origin'], 'folder:${input.selection.path}');
    expect(current['hidden'], isFalse);
    expect(current['displayName'], 'שם חדש אחרי כשל');
    expect(current['futurePreference'], {'changed': true});
    expect(_store.loadFolders(), [input.selection.path]);
    expect(portability.hasPending, isFalse);
  });

  test('מחיקת הקבוצה בזמן יומן חלקי אינה משחזרת את המסדים', () async {
    final input = await folder();
    cache.failKey = _foldersKey;
    await expectLater(
      repository.selectNewFolderLocation(input.selection, input.target),
      throwsStateError,
    );
    await Settings.setValue(
      _librariesKey,
      jsonEncode([
        for (final entry in rawLibraries())
          if (entry['slug'] == 'gamma') entry,
      ]),
    );
    await _store.saveFolders([]);
    await repository.preparePortablePaths();
    expect(_store.loadLibrariesOrNull()!.map((library) => library.slug), [
      'gamma',
    ]);
    expect(_store.loadFolders(), isEmpty);
    expect(portability.hasPending, isFalse);
    expect(
      (await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      )).problem,
      AttachedLibraryLocationProblem.selectionChanged,
    );
  });

  test('כשל סגירה אינו מתחיל יומן ואינו פותח נתיב חלקי', () async {
    final input = await folder();
    registry.failClose = true;
    await expectLater(
      repository.selectNewFolderLocation(input.selection, input.target),
      throwsStateError,
    );
    expect(cache.pathWrites, 0);
    expect(registry.librariesIfKnown, isNull);
    registry.failClose = false;
    await repository.preparePortablePaths();
    expectOriginal(input);
    expect(portability.hasPending, isFalse);
  });

  test('יעד שהשתנה בזמן סגירת מסד נדחה לפני היומן', () async {
    final input = await folder();
    registry.beforeClose = () {
      File(p.join(input.target, 'alpha.db')).deleteSync();
    };
    final result = await repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    expect(result.problem, AttachedLibraryLocationProblem.identityMismatch);
    expectOriginal(input);
    expect(cache.pathWrites, 0);
    expect(portability.hasPending, isFalse);
  });

  test('שינוי רשומה בזמן probe פוסל צילום ואינו מחייה חבר שנמחק', () async {
    final input = await folder();
    final started = Completer<void>();
    final release = Completer<void>();
    var paused = false;
    probe = (path) async {
      final result = AttachedLibraryProbe.probeSync(path);
      if (!paused) {
        paused = true;
        started.complete();
        await release.future;
      }
      return result;
    };
    final operation = repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    try {
      await started.future;
      final remaining = rawLibraries()
          .where((entry) => entry['slug'] != 'beta')
          .toList();
      await Settings.setValue(_librariesKey, jsonEncode(remaining));
      registry.update(_store.loadLibrariesOrNull()!);
    } finally {
      if (!release.isCompleted) release.complete();
      await operation;
    }
    expect(
      (await operation).problem,
      AttachedLibraryLocationProblem.selectionChanged,
    );
    expect(
      _store.loadLibrariesOrNull()!.any((library) => library.slug == 'beta'),
      isFalse,
    );
    expect(_store.loadFolders(), [input.selection.path]);
  });

  test('בחירה ישנה ופעולת העדפה אינן נופלות על תיקייה חדשה בשם הישן', () async {
    final input = await folder();
    expect(
      (await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      )).isOk,
      isTrue,
    );
    final newFile = fixture('old', slug: 'replacement');
    await repository.addFolder(p.dirname(newFile));
    await repository.setHidden(input.selection.libraries.first, false);
    expect(
      registry.libraryFor('alpha')!.path,
      p.join(input.target, 'alpha.db'),
    );
    expect(registry.libraryFor('alpha')!.hidden, isFalse);
    expect(registry.libraryFor('replacement')!.path, newFile);
    final retried = await repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    expect(retried.isOk, isTrue);
    expect(_store.loadFolders(), [input.target, input.selection.path]);
  });

  for (final corruptKey in [_librariesKey, _foldersKey]) {
    test('הגדרה פגומה אינה מצטמצמת לרשימה ריקה: $corruptKey', () async {
      final input = await folder();
      await Settings.setValue(corruptKey, '{"broken": true}');
      final before = (
        libraries: Settings.getValue<String>(_librariesKey),
        folders: Settings.getValue<String>(_foldersKey),
      );
      final result = await repository.selectNewFolderLocation(
        input.selection,
        input.target,
      );
      expect(result.problem, AttachedLibraryLocationProblem.selectionChanged);
      expect((
        libraries: Settings.getValue<String>(_librariesKey),
        folders: Settings.getValue<String>(_foldersKey),
      ), before);
      expect(portability.hasPending, isFalse);
      // הניקוי עצמו אינו צריך לפרש בכוח את הרשומה הפגומה.
      await Settings.setValue(_librariesKey, jsonEncode(input.before));
      await _store.saveFolders([input.selection.path]);
    });
  }

  test('מסד שלא ניתן לקרוא פוסל את כל הקבוצה בלי פרסום חלקי', () async {
    final input = await folder();
    probe = (path) async => p.basename(path) == 'beta.db'
        ? const AttachedLibraryProbeResult.failure(
            AttachedLibraryProblem.openFailed,
          )
        : AttachedLibraryProbe.probeSync(path);
    final result = await repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    expect(result.problem, AttachedLibraryLocationProblem.targetUnavailable);
    expectOriginal(input);
    expect(cache.pathWrites, 0);
    expect(portability.hasPending, isFalse);
  });

  test('שתי כתיבות אינן נראות לקוראים עד להשלמת flush', () async {
    final input = await folder();
    final started = Completer<void>();
    final release = Completer<void>();
    cache.afterFoldersFlush = () async {
      if (!started.isCompleted) started.complete();
      await release.future;
    };
    var publications = 0;
    registry.onPublish = (_) => publications++;
    final operation = repository.selectNewFolderLocation(
      input.selection,
      input.target,
    );
    try {
      await started.future;
      expect(_store.loadFolders(), [input.target]);
      expect(
        _store
            .loadLibrariesOrNull()!
            .where(
              (library) => library.folderPath != null,
            )
            .map((library) => library.folderPath),
        everyElement(input.target),
      );
      expect(publications, 0);
      expect(registry.librariesIfKnown, isNull);
      expect(registry.pathFor(BookSource.attached('alpha')), isNull);
      expect(registry.pathFor(BookSource.attached('beta')), isNull);
    } finally {
      if (!release.isCompleted) release.complete();
      await operation;
    }
    expect((await operation).isOk, isTrue);
    expect(publications, 1);
    expectMoved(input);
  });

  test(
    'יומן תיקייה אינו מכניס את נתיב התיקייה לרשימת שורשי האפליקציה',
    () async {
      final input = await folder();
      final appRoot = p.join(temporary.path, 'app-root');
      await portability.recordMove(null, appRoot);
      cache.failKey = _foldersKey;
      await expectLater(
        repository.selectNewFolderLocation(input.selection, input.target),
        throwsStateError,
      );
      expect(portability.knownRoots, [appRoot]);
      final newAppRoot = p.join(temporary.path, 'new-app-root');
      await portability.recordMove(appRoot, newAppRoot);
      await repository.preparePortablePaths();
      expectMoved(input);
      expect(portability.knownRoots, [newAppRoot]);
    },
  );
}

class _Registry extends AttachedLibraryRegistry {
  _Registry() : super(idleTimeout: null);

  bool failClose = false;
  void Function()? beforeClose;
  void Function(List<AttachedLibrary>)? onPublish;
  final closed = <String>[];

  @override
  Future<void> close(String slug) async {
    closed.add(slug);
    final callback = beforeClose;
    beforeClose = null;
    callback?.call();
    if (failClose) throw StateError('injected close failure');
    await super.close(slug);
  }

  @override
  void update(List<AttachedLibrary> libraries) {
    onPublish?.call(libraries);
    super.update(libraries);
  }
}

class _FaultCache extends MemoryCacheProvider {
  String? failKey;
  bool failAfterWrite = false;
  bool failFlushAfterFolders = false;
  bool foldersWritten = false;
  int pathWrites = 0;
  Future<void> Function()? afterFoldersFlush;

  void resetFaults() {
    failKey = null;
    failAfterWrite = false;
    failFlushAfterFolders = false;
    afterFoldersFlush = null;
  }

  void resetCounts() {
    pathWrites = 0;
    foldersWritten = false;
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (key == _librariesKey || key == _foldersKey) pathWrites++;
    final fail = key == failKey;
    if (fail) failKey = null;
    if (fail && !failAfterWrite) throw StateError('injected before write');
    await super.setObject(key, value);
    if (key == _foldersKey) foldersWritten = true;
    if (fail) throw StateError('injected after write');
  }

  @override
  Future<void> flush() async {
    if (foldersWritten) {
      final wait = afterFoldersFlush;
      afterFoldersFlush = null;
      await wait?.call();
    }
    if (failFlushAfterFolders && foldersWritten) {
      failFlushAfterFolders = false;
      throw StateError('injected flush failure');
    }
  }
}
