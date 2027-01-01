import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/external_link_core.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library_update/services/library_runtime_refresh_service.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

part 'attached_links_forward_cases.dart';
part 'attached_links_hostile_cases.dart';
part 'attached_links_pdf_cases.dart';
part 'attached_links_reverse_cases.dart';
part 'attached_links_wiring_cases.dart';

/// כותרות גנריות לספרי המסד המצורף — שלא יתנגשו בכותרות הספרייה הרשמית.
const _commentaryTitle = 'ספר א';
const _baseTitle = 'ספר ב';
const _laterEra = 'אחרונים';

Future<void> _holdExclusiveWriter(String path, SendPort ready) =>
    Isolate.run(() async {
      final db = sqlite3.sqlite3.open(path);
      final release = ReceivePort();
      try {
        db.execute('PRAGMA busy_timeout=5000');
        db.execute('BEGIN EXCLUSIVE');
        ready.send(release.sendPort);
        await release.first;
        db.execute('ROLLBACK');
      } finally {
        release.close();
        db.close();
      }
    });

ExternalLinkFixtureRow _row(
  int sourceLineIndex, {
  int sourceBookId = SeforimFixtureIds.rashiId,
  String? targetSource = 'official',
  String targetTitle = SeforimFixtureIds.bereshitTitle,
  String? targetRef,
  int? targetLineIndex,
  String? connectionType = 'SOURCE',
}) => (
  sourceBookId: sourceBookId,
  sourceLineIndex: sourceLineIndex,
  targetSource: targetSource,
  targetTitle: targetTitle,
  targetRef: targetRef,
  targetLineIndex: targetLineIndex,
  connectionType: connectionType,
);

late Directory tempDir;
late String libraryPath;
late String officialPath;
late AttachedLibraryRegistry registry;
late AttachedLibrariesRepository attached;
late ExternalLinkRepository links;
final provider = DatabaseLibraryProvider.instance;

String cachePath() => p.join(tempDir.path, 'cache.db');

/// ה-heRef של שורה [lineIndex] (0-based) בספר הבסיס הרשמי.
String officialRef(int lineIndex) {
  final db = sqlite3.sqlite3.open(officialPath);
  try {
    return db.select(
          'SELECT heRef FROM line WHERE bookId = ? AND lineIndex = ?',
          [SeforimFixtureIds.bereshitId, lineIndex],
        ).first['heRef']
        as String;
  } finally {
    db.close();
  }
}

String attachedDb(String name, {List<ExternalLinkFixtureRow>? rows}) {
  final dir = Directory(p.join(tempDir.path, 'attached', name))
    ..createSync(recursive: true);
  final path = p.join(dir.path, '$name.db');
  File(SeforimFixtureDb.create(dir, SeforimFixtureVariant.full))
      .renameSync(path);
  final db = sqlite3.sqlite3.open(path);
  db.execute("UPDATE book SET title = ? WHERE id = ?", [
    _commentaryTitle,
    SeforimFixtureIds.rashiId,
  ]);
  db.execute("UPDATE book SET title = ? WHERE id = ?", [
    _baseTitle,
    SeforimFixtureIds.bereshitId,
  ]);
  db.execute('UPDATE generation SET name = ?', [_laterEra]);
  db.close();
  if (rows != null) SeforimFixtureDb.addExternalLinks(path, rows);
  return path;
}

Future<Library> buildCatalog() async {
  provider.clearCache();
  await provider.initialize();
  return provider.buildLibraryCatalog({}, libraryPath);
}

Future<AttachedLibrary> attach(String path) async {
  final result = await attached.importFile(path);
  expect(result.isOk, isTrue, reason: '${result.problem}');
  // המסד הרשמי חייב להיות פתוח כדי שיעדים בו ייפתרו בבניית האינדקס.
  await buildCatalog();
  return result.library!;
}

Future<TextBook> bookOf(BookSource source, String title) async {
  final catalog = await buildCatalog();
  return catalog.getAllBooks().whereType<TextBook>().firstWhere(
    (b) => b.title == title && b.source == source,
  );
}

Future<List<Link>> externalIn(TextBook book, {int end = 10}) async {
  final all = await TextBookRepository(fileSystem: FileSystemData.instance)
      .getBookLinksInRange(book, startIndex: 0, endIndex: end);
  return [
    for (final link in all)
      if (link.targetSource != book.source) link,
  ];
}

int indexRows(String slug) {
  final db = sqlite3.sqlite3.open(cachePath());
  try {
    return db.select(
          'SELECT COUNT(*) AS c FROM attached_external_link_index '
          'WHERE sourceSlug = ?',
          [slug],
        ).first['c']
        as int;
  } finally {
    db.close();
  }
}

Future<void> withLockedOfficial(Future<void> Function() action) async {
  final ready = ReceivePort();
  final writer = _holdExclusiveWriter(officialPath, ready.sendPort);
  SendPort? release;
  try {
    release = await Future.any<SendPort>([
      ready.first.then((message) => message as SendPort),
      writer.then<SendPort>(
        (_) => throw StateError('writer exited before acquiring the lock'),
      ),
    ]);
    await action();
  } finally {
    release?.send(null);
    ready.close();
    await writer;
  }
}

/// שינוי תוכן הקובץ עם זמן שינוי חדש — כמו עדכון של המסד מבחוץ.
void touch(String path) {
  final file = File(path);
  file.setLastModifiedSync(
    file.lastModifiedSync().add(const Duration(minutes: 5)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final previousRegistry = AttachedLibraryRegistry.instance;
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousLinks = ExternalLinkRepository.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_external_links');
    libraryPath = p.join(tempDir.path, 'library');
    Directory(libraryPath).createSync();
    officialPath = p.join(libraryPath, DatabaseConstants.databaseFileName);
    File(
      SeforimFixtureDb.create(
        Directory(libraryPath),
        SeforimFixtureVariant.full,
      ),
    ).renameSync(officialPath);
    SeforimFixtureDb.fillLineRef(officialPath);

    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    CommentaryService.clearEraCache();

    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    attached = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async => AttachedLibraryProbe.probeSync(path),
      copyByDefault: false,
    );
    AttachedLibrariesRepository.instance = attached;
    links = ExternalLinkRepository(
      registry: registry,
      cacheDbPath: () async => cachePath(),
    );
    ExternalLinkRepository.instance = links;
  });

  tearDown(() async {
    CommentaryService.clearEraCache();
    LibraryProviderManager.instance.resetForTesting();
    FileSystemLibraryProvider.instance.resetForTesting();
    provider.clearCache();
    await provider.sqliteProvider.dispose();
    await registry.closeAll();
    AttachedLibraryRegistry.instance = previousRegistry;
    AttachedLibrariesRepository.instance = previousRepository;
    ExternalLinkRepository.instance = previousLinks;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    await attached.dispose();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  _pdfLinkTests();

  _forwardDirectionTests();

  _reverseDirectionTests();

  _wiringTests();

  _hostileDatabaseTests();
}

class _PdfTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}
