import 'dart:async';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _commentator = 'רש"י על ספר בדיקה';

/// ספר עם מפרש יחיד; סופר כל קריאה של חלון הקישורים ואת היעדים שלה.
class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);

  final reads = <List<String>?>[];

  @override
  Future<String> getBookContent(TextBook book) async =>
      List.generate(40, (i) => 'שורה $i').join('\n');

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    final lines = List.generate(40, (i) => 'שורה $i');
    final start = startLine.clamp(0, lines.length - 1);
    final end = endLine.clamp(start, lines.length - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: lines.length,
      lines: lines.sublist(start, end + 1),
    );
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<({List<CommentatorInfo> commentators, Set<String> rare})>
  getCommentatorsDetailed(TextBook book) async {
    // רשימת המפרשים איטית מהשורות הנראות הראשונות, כמו בספר אמיתי.
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return (
      commentators: [
        for (final title in const [_commentator]) CommentatorInfo(title: title),
      ],
      rare: const <String>{},
    );
  }

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    reads.add(targetBookTitles?.toList());
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final wanted =
        targetBookTitles == null || targetBookTitles.contains(_commentator);
    if (!wanted) return const [];
    return [
      for (var line = startIndex; line <= endIndex; line++)
        Link(
          heRef: '$_commentator $line',
          index1: line + 1,
          path2: 'מפרשים/$_commentator',
          index2: line + 1,
          connectionType: 'commentary',
        ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test(
    'פתיחת ספר: חלון הקישורים נקרא פעם אחת, עם מפרשי הפתיחה',
    () async {
      final repository = _Repository();
      final bloc = TextBookBloc(
        repository: repository,
        initialState: TextBookInitial.named(
          TextBook(title: 'ספר בדיקה', source: BookSource.user),
          10,
          false,
          const [],
        ),
      );
      addTearDown(bloc.close);

      final shown = bloc.stream
          .where(
            (s) =>
                s is TextBookLoaded &&
                s.activeCommentators.isNotEmpty &&
                !s.linksLoading &&
                s.links.isNotEmpty,
          )
          .first
          .timeout(const Duration(seconds: 10));
      final loaded = bloc.stream.firstWhere((s) => s is TextBookLoaded);
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: true,
        ),
      );
      await loaded;
      // הקורא מדווח על השורות הנראות לפני שרשימת המפרשים נטענה.
      bloc.add(const UpdateVisibleIndecies([10, 11, 12]));
      await shown;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(repository.reads, [
        [_commentator],
      ], reason: 'קריאה בלי המפרשים נקראת שוב כשהם נבחרים');
    },
  );
}
