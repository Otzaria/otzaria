import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/plugins/utils/reader_plugin_toolbar_actions.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _EnabledPluginRepository extends Fake
    implements PluginRegistryRepository {
  @override
  Future<bool> getIsEnabled(String pluginId) async => true;
}

class _RecordingController extends Fake implements InAppWebViewController {
  final jsCalls = <String>[];

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    jsCalls.add(source);
    return null;
  }
}

class _SettingsBloc implements SettingsBloc {
  @override
  SettingsState get state => SettingsState.initial();
  @override
  Stream<SettingsState> get stream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

/// לשונית מדומה: לשונית אמיתית קוראת הגדרות בבנאי, והבדיקה צריכה רק את הספר.
class _TextTab implements TextBookTab {
  @override
  final TextBook book;
  _TextTab(String type, {BookSource source = BookSource.user})
    : book = TextBook(title: type, fileType: type, source: source);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BookTab extends _TextTab {
  @override
  // ignore: overridden_fields
  final TextBook book;
  _BookTab(this.book) : super('txt');
}

class _PdfTab implements PdfBookTab {
  @override
  final PdfBook book;
  _PdfTab([PdfBook? book])
    : book =
          book ??
          PdfBook(title: 'pdf', path: 'test.pdf', source: BookSource.user);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// מסנני הספר של פקד נבדקים מול מה ש-[readerFilterBookOf] מחזיר לסרגל של כל
/// לשונית. הערכים חייבים להיות בדיוק
/// `type`/`source` של זהות הספר, אחרת תוסף שמסנן לפי מה שהוא רואה באירוע
/// הלחיצה (`currentType`, `currentSource`) היה מקבל סרגל אחר.
void main() {
  testWidgets('סרגל פתוח מעדכן מסנן כשלחלון מגיע קטלוג חדש', (tester) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final repository = DataRepository.instance..invalidateLibraryCache();
    addTearDown(repository.invalidateLibraryCache);
    final libraryBloc = _MockLibraryBloc();
    final libraryStates = StreamController<LibraryState>();
    addTearDown(libraryStates.close);
    whenListen(
      libraryBloc,
      libraryStates.stream,
      initialState: LibraryState.initial(),
    );

    final registry = PluginToolbarRegistry.instance;
    const plugin = 'test.catalog.toolbar';
    addTearDown(() => registry.removeAll(plugin));
    for (final (id, filter) in [
      ('all', <String, dynamic>{}),
      (
        'specific',
        {
          'bookUids': ['id:9'],
          'bookCategories': ['/הלכה'],
        },
      ),
    ]) {
      registry.registerPayload(plugin, {
        'id': id,
        'title': id,
        'icon': 'book_24_regular',
        'contexts': ['reader-text'],
        ...filter,
      });
    }

    final tab = _BookTab(TextBook(title: 'טור'));
    late int count;
    await tester.pumpWidget(
      BlocProvider<LibraryBloc>.value(
        value: libraryBloc,
        child: BlocProvider<SettingsBloc>.value(
          value: _SettingsBloc(),
          child: Builder(
            builder: (context) {
              count = buildReaderPluginActions(
                context,
                tab: tab,
                pluginContext: 'reader-text',
              ).length;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(count, 1);

    Future<void> publish(String title) async {
      final category = Category(
        title: title,
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [],
        parent: null,
      );
      category.books.add(TextBook(id: 9, title: 'טור', category: category));
      final library = Library(categories: [category]);
      category.parent = library;
      repository.library = Future.value(library);
      await repository.library;
      final place = readerFilterBookOf(tab)!;
      expect((place.uid, place.categoryPath), ('id:9', '/$title'));
      libraryStates.add(LibraryState(library: library));
      await tester.pumpAndSettle();
    }

    await publish('הלכה');
    expect(count, 2);
    await publish('אחר');
    expect(count, 1);
  });

  for (final placement in ['primary', 'overflow']) {
    testWidgets('לחיצה ב-$placement שולחת את מזהה הקטלוג — 6263', (
      tester,
    ) async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final repository = DataRepository.instance;
      repository.invalidateLibraryCache();
      addTearDown(repository.invalidateLibraryCache);
      const title = 'רש"י על בראשית';
      final library = Library(categories: [])
        ..books = [TextBook(id: 101, title: title)];
      repository.library = Future.value(library);
      final tab = TextBookTab(book: TextBook(title: title), index: 604)
        ..currentTitle.value = 'פרק יב, פסוק ג';
      addTearDown(tab.dispose);

      final pluginId = 'test.reader.identity.$placement';
      final registry = PluginToolbarRegistry.instance;
      registry.registerPayload(pluginId, {
        'id': 'open-current-in-zayit',
        'title': 'פתיחה בזית',
        'icon': 'document_edit_24_regular',
        'contexts': ['reader-text'],
        'placement': placement,
      }, instanceId: 'live');
      addTearDown(() => registry.removeAll(pluginId));
      final dispatcher = PluginRuntimeDispatcher.instance;
      final controller = _RecordingController();
      dispatcher.repositoryForTesting = _EnabledPluginRepository();
      dispatcher.registerController(
        pluginId,
        controller,
        viewId: tester.view.viewId,
      );
      addTearDown(() {
        dispatcher.unregisterController(pluginId);
        dispatcher.repositoryForTesting = PluginRegistryRepository();
      });

      VoidCallback? onPressed;
      await tester.pumpWidget(
        BlocProvider<SettingsBloc>.value(
          value: _SettingsBloc(),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
              builder: (context) {
                onPressed = placement == 'primary'
                    ? buildReaderPluginActions(
                        context,
                        tab: tab,
                        pluginContext: 'reader-text',
                      ).single.onPressed
                    : buildReaderPluginOverflowActions(
                        context,
                        tab: tab,
                        pluginContext: 'reader-text',
                      ).single.$2.onPressed;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      onPressed!();
      await tester.pump();

      final event = controller.jsCalls
          .where((call) => call.contains('reader.toolbar_item_clicked'))
          .single;
      expect(event, contains('"itemId":"open-current-in-zayit"'));
      expect(event, contains('"context":"reader-text"'));
      expect(event, contains('"currentId":101'));
      expect(event, contains('"bookUid":"id:101"'));
      expect(event, contains('"currentIndex":604'));
      expect(event, contains('"currentRef":"פרק יב, פסוק ג"'));
    });
  }

  test('ספר Word בקורא הטקסט מקבל את סיומת המסמך', () {
    expect(readerFilterBookOf(_TextTab('docx'))!.type, 'docx');
    expect(readerFilterBookOf(_TextTab('docm'))!.type, 'docm');
  });

  test('ספר טקסט רגיל מקבל text', () {
    expect(readerFilterBookOf(_TextTab('txt'))!.type, 'text');
  });

  test('ספר PDF מקבל pdf', () {
    expect(readerFilterBookOf(_PdfTab())!.type, 'pdf');
  });

  test('הסוג והמקור זהים לזהות הספר, ותמיד מוכרים למפענח', () {
    for (final tab in [_TextTab('docx'), _TextTab('txt')]) {
      final identity = PluginBookIdentity.toJson(tab.book);
      expect(readerFilterBookOf(tab)!.type, identity['type']);
      expect(readerFilterBookOf(tab)!.source, identity['source']);
      expect(
        PluginBookIdentity.knownTypes,
        contains(readerFilterBookOf(tab)!.type),
      );
      expect(
        PluginBookIdentity.knownSources,
        contains(readerFilterBookOf(tab)!.source),
      );
    }
  });

  test('ספר אישי מקבל user, ספר הספרייה מקבל library', () {
    expect(readerFilterBookOf(_TextTab('txt'))!.source, 'user');
    expect(
      readerFilterBookOf(_TextTab('txt', source: BookSource.official))!.source,
      'library',
    );
  });

  testWidgets(
    'בפיצול, כל סרגל מסנן לפי הלשונית שלו — בסרגל וב-overflow, בשני הסדרים',
    (tester) async {
      final registry = PluginToolbarRegistry.instance;
      addTearDown(() => registry.removeAll('test.word.toolbar'));
      for (final placement in ['primary', 'overflow']) {
        registry.registerPayload('test.word.toolbar', {
          'id': placement,
          'title': placement,
          'icon': 'document_edit_24_regular',
          'contexts': ['reader-text'],
          'bookTypes': ['docx', 'docm'],
          'bookSources': ['user'],
          'placement': placement,
        }, instanceId: 'live');
      }
      final word = _TextTab('docx');
      final text = _TextTab('txt');
      final macro = _TextTab('docm');
      final libraryWord = _TextTab('docx', source: BookSource.official);
      final pdf = _PdfTab();
      final shown = {word, macro};
      for (final panes in <List<OpenedTab>>[
        [word, text],
        [text, word],
        [word, pdf],
        [pdf, word],
        [text, macro],
        [word, libraryWord],
        [libraryWord, word],
      ]) {
        final counts = <(int, int)>[];
        await tester.pumpWidget(
          BlocProvider<SettingsBloc>.value(
            value: _SettingsBloc(),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Builder(
                builder: (context) {
                  for (final pane in panes) {
                    final kind = pane is PdfBookTab
                        ? 'reader-pdf'
                        : 'reader-text';
                    counts.add((
                      buildReaderPluginActions(
                        context,
                        tab: pane,
                        pluginContext: kind,
                      ).length,
                      buildReaderPluginOverflowActions(
                        context,
                        tab: pane,
                        pluginContext: kind,
                      ).length,
                    ));
                  }
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(counts, [
          for (final pane in panes) shown.contains(pane) ? (1, 1) : (0, 0),
        ]);
      }
    },
  );

  testWidgets(
    'בפיצול, bookUids ו-bookCategories נבדקים מול הספר של כל חלונית',
    (tester) async {
      final repository = DataRepository.instance;
      repository.invalidateLibraryCache();
      addTearDown(repository.invalidateLibraryCache);
      final library = Library(categories: []);
      final halacha = Category(
        title: 'הלכה',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: library,
      );
      final tur = Category(
        title: 'טור',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: halacha,
      );
      halacha.subCategories.add(tur);
      library.subCategories.add(halacha);
      tur.books.addAll([
        TextBook(id: 5, title: 'טור', category: tur),
        PdfBook(id: 6, title: 'טור סרוק', path: 'tur.pdf', category: tur),
      ]);
      repository.library = Future.value(library);
      await repository.library;

      final registry = PluginToolbarRegistry.instance;
      addTearDown(() => registry.removeAll('test.halacha'));
      registry.registerPayload('test.halacha', {
        'id': 'one-book',
        'title': 'ספר',
        'icon': 'book_24_regular',
        'bookUids': ['id:5'],
      });
      registry.registerPayload('test.halacha', {
        'id': 'category',
        'title': 'קטגוריה',
        'icon': 'book_24_regular',
        'placement': 'overflow',
        'bookCategories': ['/הלכה'],
      });

      final text = _BookTab(TextBook(id: 5, title: 'טור'));
      // ספר אישי עם אותו מספר, ובלי קטגוריה בקטלוג.
      final personal = _BookTab(
        TextBook(id: 5, title: 'חידושים', source: BookSource.user),
      );
      final pdf = _PdfTab(PdfBook(id: 6, title: 'טור סרוק', path: 'tur.pdf'));
      final expected = {text: (1, 1), personal: (0, 0), pdf: (0, 1)};
      for (final panes in <List<OpenedTab>>[
        [text, personal],
        [personal, text],
        [text, pdf],
        [pdf, personal],
      ]) {
        final counts = <(int, int)>[];
        await tester.pumpWidget(
          BlocProvider<SettingsBloc>.value(
            value: _SettingsBloc(),
            child: Builder(
              builder: (context) {
                for (final pane in panes) {
                  final kind = pane is PdfBookTab
                      ? 'reader-pdf'
                      : 'reader-text';
                  counts.add((
                    buildReaderPluginActions(
                      context,
                      tab: pane,
                      pluginContext: kind,
                    ).length,
                    buildReaderPluginOverflowActions(
                      context,
                      tab: pane,
                      pluginContext: kind,
                    ).length,
                  ));
                }
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(counts, [for (final pane in panes) expected[pane]]);
      }
    },
  );
}
