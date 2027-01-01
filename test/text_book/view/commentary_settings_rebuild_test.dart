// שמירת הגדרה שאף ספר לא מציג (גיבוי, עדכונים, כלים, מקורות הספרייה) אינה
// בונה מחדש את פריטי חלונית המפרשים; הגדרה שהם מציגים עדיין בונה אותם.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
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

import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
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

  tearDown(LibraryProviderManager.instance.resetForTesting);

  testWidgets('שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את פריטי המפרשים', (
    tester,
  ) async {
    final links = [
      for (var i = 1; i <= 6; i++)
        Link(
          heRef: 'מפרש בדיקה, סימן $i',
          index1: 1,
          path2: 'מפרש בדיקה.txt',
          index2: i,
          connectionType: 'commentary',
          targetCategoryId: 1,
        ),
    ];
    final textBookBloc = StubTextBookBloc(_loadedState(links));
    final settings = _EmittingSettingsBloc();
    addTearDown(textBookBloc.close);
    addTearDown(settings.close);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settings),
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

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.debugGetCreatorChain(200).contains('CommentaryListBase')) {
        rebuilt++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    final initial = settings.state;
    final changes = <SettingsState>[
      initial.copyWith(autoBackupFrequency: 'daily'),
      initial.copyWith(backupSections: const {'notes': false}),
      initial.copyWith(updateCheckFrequency: 'never'),
      initial.copyWith(downloadsWifiOnly: !initial.downloadsWifiOnly),
      initial.copyWith(indexPdfBooks: !initial.indexPdfBooks),
      initial.copyWith(builtInToolsOrder: const ['calendar', 'gematria']),
      initial.copyWith(showHebrewBooks: !initial.showHebrewBooks),
    ];
    for (final changed in changes) {
      settings.emitState(changed);
      await tester.pump();
      await tester.pump();
      settings.emitState(initial);
      await tester.pump();
      await tester.pump();
    }
    expect(rebuilt, 0);

    // גודל גופן המפרשים מוצג בפריטים, ולכן עדיין בונה אותם.
    settings.emitState(
      initial.copyWith(commentatorsFontSize: initial.commentatorsFontSize + 2),
    );
    await tester.pump();
    await tester.pump();
    expect(rebuilt, greaterThan(0));
  });
}

class _EmittingSettingsBloc extends StubSettingsBloc {
  void emitState(SettingsState state) => emit(state);
}

TextBookLoaded _loadedState(List<Link> links) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const ['מפרש בדיקה'],
  commentatorGroups: const [],
  availableCommentators: const ['מפרש בדיקה'],
  links: links,
  visibleLinks: const [],
  linksByLine: {1: links},
  tableOfContents: [TocEntry(text: 'ג ב', index: 0)],
  removeNikud: false,
  visibleIndices: const [0, 1],
  selectedIndex: 0,
  searchText: '',
);
