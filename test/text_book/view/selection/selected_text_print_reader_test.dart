import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../helpers/printing_raster_idle.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

const _content = ['before <b>chosen words</b> after', 'later choice'];

class _TextBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  void show(TextBookLoaded next) => emit(next);

  @override
  final TextBookRepository repository = _TextRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextRepository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsRepository implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextBookLoaded _state(bool pageShape, BookProtection protection) =>
    TextBookLoaded(
      book: TextBook(
        title: 'original book',
        id: 7,
        categoryId: 12,
        source: BookSource.attached('catalog-a'),
        versionTitle: 'edition-a',
      ),
      content: _content,
      protection: protection,
      showLeftPane: false,
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      visibleIndices: const [0, 1],
      selectedIndex: null,
      searchText: '',
      displayPolicy: TextDisplayPolicy.empty.merged(
        TextDisplayBookClass.general,
        TextDisplaySlot(
          target: TextTarget.body,
          view: pageShape ? TextView.pageShape : TextView.regular,
          channel: TextChannel.export,
        ),
        const TextDisplayPatch(
          nikud: MarkVisibility.hide,
          punctuation: MarkVisibility.hide,
        ),
      ),
    );

Future<_TextBloc> _pumpReader(
  WidgetTester tester, {
  required bool pageShape,
  bool preview = false,
  bool mainText = true,
  double width = 1600,
  BookProtection protection = BookProtection.none,
}) async {
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _state(pageShape, protection);
  final bloc = _TextBloc(state);
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final tab = TextBookTab(book: state.book, index: 0);
  addTearDown(() async {
    UiSnack.hide();
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      try {
        await drainPrintingRasterQueue(tester);
      } finally {
        tab.dispose();
        await Future.wait([bloc.close(), settings.close(), notes.close()]);
      }
    }
  });
  await tester.pumpWidget(
    RepositoryProvider<SettingsRepository>.value(
      value: _SettingsRepository(),
      child: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          // Match the existing PDF/Word fixture's settings-panel text scale.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(0.5)),
            child: child!,
          ),
          home: Scaffold(
            body: pageShape
                ? SimpleTextViewer(
                    content: _content,
                    fontSize: 18,
                    openBookCallback: (_) {},
                    isMainText: mainText,
                    bookTitle: mainText ? null : 'commentary',
                  )
                : CombinedView(
                    data: _content,
                    openBookCallback: (_) {},
                    openLeftPaneTab: (_, {searchText}) {},
                    textSize: 18,
                    showCommentaryAsExpansionTiles: true,
                    isPreviewMode: preview,
                    tab: tab,
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return bloc;
}

Future<void> _select(
  WidgetTester tester,
  bool pageShape,
  String? text,
) async {
  final selected = text == null ? null : SelectedContent(plainText: text);
  if (pageShape) {
    tester
        .widget<SelectableRegion>(find.bySubtype<SelectableRegion>())
        .onSelectionChanged!(selected);
  } else {
    tester
        .widget<SelectionArea>(find.bySubtype<SelectionArea>())
        .onSelectionChanged!(selected);
  }
  await tester.pump();
}

List<AppContextMenuEntry> _menu(WidgetTester tester) {
  final finder = find.byType(AppContextMenuRegion).first;
  final region = tester.widget<AppContextMenuRegion>(finder);
  return region.menuBuilder(tester.element(finder), tester.getCenter(finder));
}

Iterable<AppContextMenuEntry> _printEntries(WidgetTester tester) =>
    _menu(tester).where((entry) => entry.label == 'הדפסת הבחירה');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalPdfiumPath = Pdfrx.pdfiumModulePath;
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<int>('key-print-destination', 1);
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });
  tearDownAll(() {
    Pdfrx.pdfiumModulePath = originalPdfiumPath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });
  setUp(() {
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
    BookNotesRepository.instance.debugLoader = (
      title, {
      categoryId,
      required source,
    }) async => BookNotes.empty;
    DivineNamesRepository.instance.debugLoader = (
      title, {
      categoryId,
      required source,
    }) async => DivineNameSpans.empty;
  });
  tearDown(() {
    BookProtectionRepository.instance.debugReset();
    BookNotesRepository.instance
      ..debugLoader = null
      ..clear();
    DivineNamesRepository.instance
      ..debugLoader = null
      ..clear();
  });

  for (final pageShape in [false, true]) {
    for (final width in [360.0, 1600.0]) {
      testWidgets('print requires a selection: $pageShape/$width', (
        tester,
      ) async {
        await _pumpReader(tester, pageShape: pageShape, width: width);
        expect(_printEntries(tester), isEmpty);
        await _select(tester, pageShape, 'chosen words');
        expect(_printEntries(tester), hasLength(1));
        await _select(tester, pageShape, null);
        expect(_printEntries(tester), isEmpty);
      });
    }

    testWidgets('the captured menu opens the original excerpt: $pageShape', (
      tester,
    ) async {
      final bloc = await _pumpReader(tester, pageShape: pageShape);
      await _select(tester, pageShape, 'chosen words');
      final action = _printEntries(tester).single;
      await _select(tester, pageShape, 'later choice');
      bloc.show(
        (bloc.state as TextBookLoaded).copyWith(
          book: TextBook(title: 'replacement book', id: 99),
          protection: const BookProtection(level: 2),
          displayPolicy: TextDisplayPolicy.empty,
        ),
      );
      await tester.pump();
      action.onTap!();
      await tester.pump();
      final printing = tester.widget<PrintingScreen>(
        find.byType(PrintingScreen),
      );
      expect(printing.prebuiltBlocks, hasLength(1));
      expect(printing.prebuiltBlocks!.single.text, '<b>chosen words</b>');
      expect(printing.book!.title, 'original book');
      expect(printing.book!.id, 7);
      expect(printing.book!.source, BookSource.attached('catalog-a'));
      expect(printing.book!.versionTitle, 'edition-a');
      expect(printing.protection, BookProtection.none);
      expect(printing.displayProfile!.removeNikud, isTrue);
      expect(printing.displayProfile!.removePunctuation, isTrue);
      expect(await printing.data, isEmpty);
    });

    testWidgets(
      'protected unknown selection cannot open printing: $pageShape',
      (
        tester,
      ) async {
        await _pumpReader(
          tester,
          pageShape: pageShape,
          protection: const BookProtection(level: 2),
        );
        try {
          await _select(tester, pageShape, 'not in the original paragraphs');
          _printEntries(tester).single.onTap!();
          await tester.pump();
          expect(find.byType(PrintingScreen), findsNothing);
          expect(
            find.text(PdfMessages.printSelectionRangeUnavailable),
            findsOneWidget,
          );
        } finally {
          UiSnack.hide();
          await tester.pump();
        }
      },
    );
  }

  testWidgets('preview selection does not offer main-book printing', (
    tester,
  ) async {
    await _pumpReader(tester, pageShape: false, preview: true);
    await _select(tester, false, 'chosen words');
    expect(_printEntries(tester), isEmpty);
  });

  testWidgets('commentary selection does not borrow the main-book source', (
    tester,
  ) async {
    await _pumpReader(tester, pageShape: true, mainText: false);
    await _select(tester, true, 'chosen words');
    expect(_printEntries(tester), isEmpty);
  });
}
