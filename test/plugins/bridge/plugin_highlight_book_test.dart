/// לאיזה ספר שייכת הדגשה שתוסף מסר עם כותרת בלבד.
library;

import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../test_helpers/memory_cache_provider.dart';

import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

class _MockHistoryBloc extends Mock implements HistoryBloc {}

class _MockNavigationBloc extends Mock implements NavigationBloc {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _MockSearchRepository extends Mock implements SearchRepository {}

class _MockPersonalNotesRepository extends Mock
    implements PersonalNotesRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _StubTabsBloc extends Mock implements TabsBloc {
  TabsState currentState = TabsState.initial();

  @override
  TabsState get state => currentState;
}

class _StubPluginRegistryRepository extends PluginRegistryRepository {
  bool? permissionGrant = true;

  @override
  Future<bool?> getPermission(String pluginId, String permission) async =>
      permissionGrant;
}

InstalledPlugin _buildInstalledPlugin({List<String> permissions = const []}) {
  return InstalledPlugin(
    pluginId: 'test.plugin',
    name: 'Test Plugin',
    version: '1.0.0',
    installPath: '/',
    entrypointPath: 'index.html',
    enabled: true,
    pinned: true,
    manifest: PluginManifest(
      schemaVersion: 1,
      id: 'test.plugin',
      name: 'Test Plugin',
      version: '1.0.0',
      description: '',
      author: '',
      homepage: '',
      entrypoint: 'index.html',
      minAppVersion: '1.0.0',
      sdkVersion: '1.x',
      permissions: permissions,
      networkEnabled: false,
      networkAllowlist: const [],
      toolTabTitle: 'Test Plugin',
      toolTabOrder: 1,
      defaultPinned: true,
      publishedDataTypes: const [],
    ),
    installedAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
}

void main() {
  const title = 'ספר';
  const text = 'שורה של הספר עם מילה מסומנת בתוכה';
  final registry = PluginHighlightRegistry.instance;
  late PluginBridgeAdapter adapter;

  Book book(int id, BookSource source) => TextBook(
    id: id,
    title: title,
    source: source,
    categoryId: 1,
    fileType: 'txt',
  );

  void openLibrary(List<Book> books) {
    DataRepository.instance.library = Future.value(
      Library(
        categories: [
          Category(
            title: 'קטגוריה',
            description: '',
            shortDescription: '',
            order: 0,
            subCategories: const [],
            books: books,
            parent: null,
          ),
        ],
      ),
    );
  }

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    adapter = PluginBridgeAdapter(
      _buildInstalledPlugin(permissions: const ['reader.highlight']),
      dependencies: PluginBridgeDependencies(
        historyBloc: _MockHistoryBloc(),
        tabsBloc: _StubTabsBloc(),
        navigationBloc: _MockNavigationBloc(),
        calendarCubit: _MockCalendarCubit(),
        workspaceBloc: _MockWorkspaceBloc(),
        searchRepository: _MockSearchRepository(),
        personalNotesRepository: _MockPersonalNotesRepository(),
        bookOpenCoordinator: _MockBookOpenCoordinator(),
        themePayloadBuilder: () => <String, dynamic>{},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
      ),
      pluginRepository: _StubPluginRegistryRepository(),
    );
  });
  tearDown(() => registry.removePlugin(_buildInstalledPlugin().pluginId));

  Map<String, dynamic> range(int section) => const ReaderSelectionService()
      .buildRangeAnchor(
        text: '$text $section',
        startGrapheme: 5,
        endGrapheme: 12,
        layer: 'source',
        sourceTextHash: RangeAnchorText.hashOf('$text $section'),
      )!
      .toJson();

  /// הבחירה כפי שהקורא מוסר אותה לתוסף, מהספר [uid].
  Map<String, dynamic> select(String uid, int section) =>
      const ReaderSelectionService().buildPayload(
        bookId: title,
        bookTitle: title,
        sectionIndex: section,
        rawText: '$text $section',
        settings: const RenderSettings(
          replaceHolyNames: false,
          formatParentheses: false,
        ),
        selectedText: 'של הספר',
        renderedStartUtf16: 5,
        renderedEndUtf16: 12,
        bookUid: uid,
      );

  Future<void> mark(int section, {Map<String, dynamic>? from}) =>
      adapter.execute('reader', 'setHighlight', {
        'bookId': title,
        'sectionIndex': section,
        'range': from ?? range(section),
        'style': {'backgroundColor': '#ffcc00'},
      });

  bool shows(String uid, int section) => registry
      .getAllHighlights(bookId: title, bookUid: uid, sectionIndex: section)
      .isNotEmpty;

  test('בחירה שנמסרה מספר אישי מסומנת בו, ולא בספר הרשמי באותו שם', () async {
    openLibrary([
      book(1, BookSource.official),
      book(1, BookSource.user),
      book(2, BookSource.user),
    ]);
    final selection = select('uid:2', 0);
    await mark(
      0,
      from: Map<String, dynamic>.from(selection['sourceRange'] as Map),
    );
    expect(shows('uid:2', 0), isTrue);
    expect(shows('uid:1', 0), isFalse);
    expect(shows('id:1', 0), isFalse);
  });

  Map<String, dynamic> rangeOf(String uid, int section) =>
      // כמו שתוסף שומר ומחזיר, גם אחרי הפעלה מחדש.
      Map<String, dynamic>.from(
        (jsonDecode(jsonEncode(select(uid, section))) as Map)['sourceRange']
            as Map,
      );

  test('בחירות זהות בשני חלונות: כל תשובה לספר שלה, בכל סדר', () async {
    openLibrary([
      book(1, BookSource.official),
      book(1, BookSource.user),
      book(2, BookSource.user),
    ]);
    final first = rangeOf('uid:1', 5), second = rangeOf('uid:2', 5);
    final official = rangeOf('id:1', 6);
    await mark(5, from: first);
    expect(shows('uid:1', 5), isTrue);
    expect(shows('uid:2', 5), isFalse);
    await mark(5, from: second);
    expect(shows('uid:2', 5), isTrue);
    // בחירה בספר הרשמי אינה יורשת בחירה קודמת באותו טקסט.
    rangeOf('uid:1', 6);
    await mark(6, from: official);
    expect(shows('id:1', 6), isTrue);
    expect(shows('uid:1', 6), isFalse);
    // מאות בחירות אחר כך התשובה הראשונה עדיין יודעת את הספר שלה.
    for (var i = 0; i < 200; i++) {
      select('uid:2', 10 + i);
    }
    await mark(7, from: rangeOf('uid:1', 7));
    expect(shows('uid:1', 7), isTrue);
  });

  test('bookUid מפורש קובע, וספר שהוסר אינו מוחלף באחר בשמו', () async {
    openLibrary([book(1, BookSource.official), book(2, BookSource.user)]);
    await adapter.execute('reader', 'setHighlight', {
      'bookId': title,
      'bookUid': 'id:1',
      'sectionIndex': 8,
      'range': rangeOf('uid:2', 8),
      'style': {'backgroundColor': '#ffcc00'},
    });
    expect(shows('id:1', 8), isTrue);
    expect(shows('uid:2', 8), isFalse);
    await mark(9, from: rangeOf('uid:7', 9));
    expect(shows('uid:7', 9), isTrue);
    expect(shows('uid:2', 9), isFalse);
    expect(shows('id:1', 9), isFalse);
  });

  test('כותרת שיש לה כמה ספרים היא של ספר הספרייה בלבד', () async {
    openLibrary([book(1, BookSource.official), book(1, BookSource.user)]);
    await mark(1);
    expect(shows('id:1', 1), isTrue);
    expect(shows('uid:1', 1), isFalse);
  });

  test('הספר האישי היחיד בשם הזה מקבל גם הדגשה ישנה', () async {
    openLibrary([book(4, BookSource.user)]);
    await mark(2);
    expect(shows('uid:4', 2), isTrue);
    openLibrary([book(4, BookSource.user), book(5, BookSource.user)]);
    await mark(3);
    expect(shows('uid:4', 3), isFalse);
    expect(shows('uid:5', 3), isFalse);
  });

  test('ביקור בספר אחר אינו משנה את מצב ההדגשה', () async {
    openLibrary([book(1, BookSource.official), book(1, BookSource.user)]);
    await mark(4);
    expect(
      registry.reanchorSection(
        bookId: title,
        bookUid: 'uid:1',
        sectionIndex: 4,
        sourceText: 'טקסט זר',
      ),
      isEmpty,
    );
    expect(shows('id:1', 4), isTrue);
  });
}
