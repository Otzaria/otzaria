import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

import '../../../test_helpers/fake_commentary_library_provider.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

class _NoteLibraryProvider extends FakeCommentaryLibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async =>
      'ראשית <sup class="footnote-marker">(1)</sup> תוכן (73) אחרית';
}

void main() {
  testWidgets('Ctrl+A ואז Ctrl+C שומרים כותרות ומסירים רק ציון מוכר', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final protection = BookProtectionRepository.instance;
    protection.debugRepositoryFor = (_) async => null;
    final library = LibraryProviderManager.instance;
    library.resetForTesting();
    final provider = _NoteLibraryProvider();
    library.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): provider,
      },
      providers: [provider],
    );
    final link = Link(
      heRef: 'בראשית א',
      index1: 1,
      path2: 'מפרש בדיקה.txt',
      index2: 1,
      connectionType: 'COMMENTARY',
      targetCategoryId: 1,
      targetFileType: 'txt',
    );
    final book = StubTextBookBloc(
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
        displayPolicy: TextDisplayPolicy.empty.merged(
          TextDisplayBookClass.general,
          const TextDisplaySlot(
            target: TextTarget.commentary,
            view: TextView.regular,
            channel: TextChannel.copy,
          ),
          const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
      ),
    );
    final settings = StubSettingsBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await book.close();
      await settings.close();
      debugDefaultTargetPlatformOverride = null;
      debugSelectedTextCopyHandler = null;
      protection.debugReset();
      library.resetForTesting();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: book),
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
    expect(find.textContaining('(1)', findRichText: true), findsWidgets);
    final region = tester.widget<SelectableRegion>(
      find.bySubtype<SelectableRegion>().first,
    );
    region.focusNode!.requestFocus();
    await tester.pump();
    ({String plainText, String htmlText})? copied;
    debugSelectedTextCopyHandler = (value) => copied = value;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(copied, isNotNull);
    for (final text in [copied!.plainText, copied!.htmlText]) {
      expect('מפרש בדיקה'.allMatches(text), hasLength(1));
      expect(text, contains('בראשית א'));
      expect(text, contains('תוכן (73)'));
      expect(text, isNot(contains('(1)')));
    }
  });
}
