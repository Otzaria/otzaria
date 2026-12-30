import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

import '../../../test_helpers/fake_commentary_library_provider.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/selected_text_drag_keeps_selection.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

Future<void> _pumpCommentaryList(WidgetTester tester) async {
  final link = Link(
    heRef: 'בראשית א',
    index1: 1,
    path2: 'מפרש בדיקה.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );
  final textBookBloc = StubTextBookBloc(
    TextBookLoaded(
      book: TextBook(title: 'ספר בדיקה'),
      showLeftPane: false,
      content: const ['שורה א'],
      fontSize: 18,
      showSplitView: false,
      activeCommentators: const ['מפרש בדיקה'],
      commentatorGroups: const [],
      availableCommentators: const ['מפרש בדיקה'],
      links: [link],
      visibleLinks: const [],
      linksByLine: {
        1: [link],
      },
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: const [0],
      selectedIndex: 0,
      searchText: '',
    ),
  );
  final settingsBloc = StubSettingsBloc(SettingsState.initial());
  addTearDown(textBookBloc.close);
  addTearDown(settingsBloc.close);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
  });

  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: Scaffold(
          body: CommentaryListBase(
            openBookCallback: (_) {},
            fontSize: 18,
            showSearch: true,
            shrinkWrap: false,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// גרירת טקסט נבחר החוצה (#3921) עובדת בקורא, וחסרה ברשימת המפרשים —
/// חלונית המפרשים, הטור הימני של צורת הדף וטאב המפרשים המלא (issue #6780).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): FakeCommentaryLibraryProvider(),
      },
      providers: [FakeCommentaryLibraryProvider()],
    );
  });
  tearDown(() {
    BookProtectionRepository.instance.debugReset();
    LibraryProviderManager.instance.resetForTesting();
  });

  testWidgets('טקסט נבחר ברשימת המפרשים נגרר החוצה כמו בקורא', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _pumpCommentaryList(tester);
    expect(find.textContaining('זהו פירוש לבדיקה'), findsWidgets);

    final regionFinder = find.byType(SelectedTextDragRegion);
    expect(
      regionFinder,
      findsOneWidget,
      reason: 'רשימת המפרשים צריכה לאפשר גרירה החוצה כמו הקורא',
    );
    tester
        .state<SelectableRegionState>(
          find.descendant(
            of: regionFinder,
            matching: find.bySubtype<SelectableRegion>(),
          ),
        )
        .selectAll();
    await tester.pumpAndSettle();
    final region = tester.widget<SelectedTextDragRegion>(regionFinder);
    final selected = region.selectedText();
    expect(selected, contains('זהו פירוש לבדיקה'));
    final prepare = region.captureContent(selected!)!;
    // ההגבלה נקראת ממאגר אמיתי (IO), ולכן מחוץ לזמן המדומה.
    final content = await tester.runAsync(prepare);
    debugDefaultTargetPlatformOverride = null;
    expect(content, isNotNull);
    expect(content!.plainText, contains('זהו פירוש לבדיקה'));
    expect(content.htmlText, contains('זהו פירוש לבדיקה'));
  });

  testWidgets('גרירת הטקסט הנבחר החוצה לא מוחקת את הבחירה ברשימת המפרשים', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _pumpCommentaryList(tester);
    await expectSelectedTextDragKeepsSelection(tester);
    debugDefaultTargetPlatformOverride = null;
  });
}
