import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/models/commentary_scroll_request.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_viewer_mounted.dart';
import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// #5947: קיצור חלונית המפרשים פותח וסוגר את החלונית כולה, בלי קשר ללשונית
/// שמוצגת בה (מפרשים או קישורים).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-toggle-');
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });

  tearDown(() {
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, {int rounds = 10}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  int shownTab(WidgetTester tester) => tester
      .widget<PdfCommentaryPanel>(
        find.byType(PdfCommentaryPanel, skipOffstage: false),
      )
      .initialTabIndex!;

  Future<({PdfBookTab tab, PdfBookBloc bloc})> pumpScreen(
    WidgetTester tester, {
    String title = 'ספר בדיקה',
    int? categoryId,
    bool defaultCommentaryOpen = false,
    Set<String> selectedCommentators = const {},
    bool waitForLinksBeforeDocument = false,
  }) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final file = File('${directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var i = 0; i < 3; i++) {
        pdf.addPage(pw.Page(build: (_) => pw.Text('page ${i + 1}')));
      }
      await file.writeAsBytes(await pdf.save());
    });
    final originalBackend = PdfrxEntryFunctions.instance;
    final delayedBackend = waitForLinksBeforeDocument
        ? _DelayedPdfOpen(originalBackend)
        : null;
    if (delayedBackend != null) {
      PdfrxEntryFunctions.instance = delayedBackend;
      addTearDown(() {
        delayedBackend.release();
        PdfrxEntryFunctions.instance = originalBackend;
      });
    }
    final tab = PdfBookTab(
      book: PdfBook(title: title, path: file.path, categoryId: categoryId),
      pageNumber: 1,
    )..activeCommentators.addAll(selectedCommentators);
    final tabsBloc = TabsBloc(repository: _TabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc(
      SettingsState.initial().copyWith(
        defaultCommentaryOpen: defaultCommentaryOpen,
      ),
    );
    final tour = TourCubit();
    addTearDown(tabsBloc.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: PdfBookScreen(tab: tab),
        ),
      ),
    );
    final bloc = await pumpUntilPdfViewer(tester);
    if (delayedBackend != null) {
      for (var i = 0; i < 100 && tab.linksLoadingNotifier.value; i++) {
        await settle(tester, rounds: 1);
      }
      expect(tab.linksLoadingNotifier.value, isFalse);
      expect(bloc.state, isA<PdfBookLoading>());
      delayedBackend.release();
    }
    for (var i = 0; i < 100 && bloc.state is! PdfBookLoaded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(bloc.state, isA<PdfBookLoaded>());
    final document = tab.pdfViewerController.document;
    await settle(tester, rounds: 30);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    });
    return (tab: tab, bloc: bloc);
  }

  bool paneOpen(PdfBookBloc bloc) =>
      (bloc.state as PdfBookLoaded).showRightPane;

  testWidgets('הקיצור סוגר את החלונית כשמוצגים בה קישורים', (tester) async {
    final (:tab, :bloc) = await pumpScreen(tester);

    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);
    expect(paneOpen(bloc), isTrue);
    await tester.tap(find.text('קישורים'));
    await settle(tester);

    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);

    expect(paneOpen(bloc), isFalse);
  });

  testWidgets('פתיחה חוזרת מציגה את הלשונית שהייתה פתוחה', (tester) async {
    final (:tab, :bloc) = await pumpScreen(tester);
    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);
    await tester.tap(find.text('קישורים'));
    await settle(tester);
    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);

    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);

    expect(paneOpen(bloc), isTrue);
    expect(shownTab(tester), 1);
  });

  testWidgets('בחירה בלעדית מתפריט ה־PDF מרחיבה מפרש מכווץ', (
    tester,
  ) async {
    AppPaths.debugOverrideDataRootPath(directory.path);
    addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
    final (:tab, :bloc) = await pumpScreen(tester);
    final links = [
      for (final title in ['מפרש א', 'מפרש ב'])
        Link(
          heRef: title,
          index1: 1,
          path2: '$title.txt',
          index2: 1,
          connectionType: 'COMMENTARY',
        ),
    ];
    tab
      ..currentTextLineNumber = 1
      ..currentTextLineNumberEnd = 1
      ..links = links
      ..activeCommentators = {'מפרש א', 'מפרש ב'};
    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);
    final panel = find.byType(PdfCommentaryPanel);
    final target = find.byKey(ValueKey('l:${commentaryLinkKey(links.last)}'));
    expect(target, findsOneWidget);
    tester.state<PdfCommentaryPanelState>(panel).toggleAllExpanded();
    await settle(tester);
    expect(find.byKey(const ValueKey('h:מפרש ב')), findsOneWidget);
    expect(target, findsNothing);

    tab.toggleCommentatorsPaneNotifier.value++;
    await settle(tester);
    expect(paneOpen(bloc), isFalse);
    final viewer = find.byType(PdfViewer);
    final menu = find.descendant(
      of: viewer,
      matching: find.byType(AppContextMenuRegion),
    );
    void selectOnly() {
      final entries = tester
          .widget<AppContextMenuRegion>(menu)
          .menuBuilder(
            tester.element(menu),
            tester.getCenter(viewer),
          );
      final commentators = entries.singleWhere(
        (entry) => entry.label == 'מפרשים',
      );
      final entry = commentators.childrenBuilder!()
          .expand((entry) => entry.children ?? const <AppContextMenuEntry>[])
          .singleWhere(
            (entry) =>
                entry.key == const ValueKey('select-only-commentator:מפרש ב'),
          );
      entry.onTap!();
    }

    selectOnly();
    await settle(tester);
    final saved = await tester.runAsync(
      () => PdfBookPerBookSettings.load(tab.book),
    );

    expect(paneOpen(bloc), isTrue);
    expect(tab.activeCommentators, {'מפרש ב'});
    expect(saved?.activeCommentators, ['מפרש ב']);
    expect(target, findsOneWidget);
    expect(find.byKey(const ValueKey('h:מפרש א')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('h:מפרש ב')));
    await settle(tester);
    expect(target, findsNothing);
    selectOnly();
    await settle(tester);
    expect(target, findsOneWidget);
  });

  for (final (name, hidden, delayDocument) in [
    ('פתיחת PDF עם מפרש משתמש שנבחר מחוץ לחלון', false, false),
    ('מפרש משתמש מוסתר מחוץ לחלון אינו פותח את חלונית ה־PDF', true, false),
    ('זמינות מפרש שמגיעה לפני טעינת ה־PDF נבדקת כשהצופה מוכן', false, true),
  ]) {
    testWidgets(name, (tester) async {
      final provider = DatabaseLibraryProvider.instance;
      final dataRepository = DataRepository.instance;
      final previousLibrary = dataRepository.cachedLibraryFutureForTesting;
      final previousDataRoot = AppPaths.cachedDataRootPath;
      final userBooks = UserBooksDatabaseHolder.instance;
      final commentator = TextBook(
        title: 'מפרש אישי',
        source: BookSource.user,
        categoryId: 123,
      );
      addTearDown(() async {
        await userBooks.close();
        await provider.sqliteProvider.dispose();
        LibraryProviderManager.instance.resetForTesting();
        if (previousLibrary == null) {
          dataRepository.invalidateLibraryCache();
        } else {
          dataRepository.library = previousLibrary;
        }
        AppPaths.debugOverrideDataRootPath(previousDataRoot);
      });
      await tester.runAsync(() async {
        AppPaths.debugOverrideDataRootPath(directory.path);
        final fixture = SeforimFixtureDb.create(
          directory,
          SeforimFixtureVariant.full,
        );
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          fixture,
        );
        provider.clearCache();
        await provider.initialize();
        final catalog = await provider.buildLibraryCatalog({}, directory.path);
        catalog.books.add(commentator);
        dataRepository.library = Future.value(catalog);
        await LibraryProviderManager.instance.resolveProviderForBook(
          SeforimFixtureIds.bereshitTitle,
          categoryId: SeforimFixtureIds.torahCategoryId,
          fileType: 'txt',
        );
        final repository = await userBooks.repository;
        final raw = await repository.database.database;
        raw.execute('PRAGMA foreign_keys = OFF');
        raw.execute(
          'INSERT INTO book (categoryId, sourceId, title) VALUES (1, 1, ?)',
          [commentator.title],
        );
        await UserContentRepository(repository.database).upsertUserLink(
          UserLinkRecord(
            sourceTitle: SeforimFixtureIds.bereshitTitle,
            sourceIsUserBook: false,
            sourceCategoryId: SeforimFixtureIds.torahCategoryId,
            sourceLineIndex: 600,
            targetTitle: commentator.title,
            targetIsUserBook: true,
            targetCategoryId: commentator.categoryId,
            targetLineIndex: 0,
            connectionType: LinkTypes.commentary,
          ),
        );
        if (hidden) {
          await const HiddenLibraryStore().save(
            HiddenLibrarySelection(
              bookKeys: {PerBookSettings.bookKey(commentator)},
            ),
          );
        }
      });

      final (:tab, :bloc) = await pumpScreen(
        tester,
        title: SeforimFixtureIds.bereshitTitle,
        categoryId: SeforimFixtureIds.torahCategoryId,
        defaultCommentaryOpen: true,
        selectedCommentators: {
          delayDocument ? SeforimFixtureIds.rashiTitle : commentator.title,
        },
        waitForLinksBeforeDocument: delayDocument,
      );
      expect(tab.linksAreComplete, isFalse);
      expect(
        tab.links.map((link) => link.path2),
        isNot(contains(commentator.title)),
      );
      expect(paneOpen(bloc), !hidden);
    });
  }
}

class _DelayedPdfOpen implements PdfrxEntryFunctions {
  _DelayedPdfOpen(this.delegate);

  final PdfrxEntryFunctions delegate;
  final _ready = Completer<void>();

  void release() {
    if (!_ready.isCompleted) _ready.complete();
  }

  @override
  Future<void> init() => delegate.init();

  @override
  Future<PdfDocument> openFile(
    String path, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    await _ready.future;
    return delegate.openFile(
      path,
      passwordProvider: passwordProvider,
      firstAttemptByEmptyPassword: firstAttemptByEmptyPassword,
      useProgressiveLoading: useProgressiveLoading,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}
