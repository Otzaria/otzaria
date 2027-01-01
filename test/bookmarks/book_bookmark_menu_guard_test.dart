import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/bookmarks/models/bookmark_group.dart';
import 'package:otzaria/bookmarks/repository/bookmark_repository.dart';
import 'package:otzaria/models/books.dart';

import '../helpers/inline_bookmark_writes.dart';
import '../test_helpers/book_bookmark_guard.dart';

// החלטת מתחזקים ב-PR #8022 (issue #7985): סימניית הספר נוספת רק מ"סימניות
// בספר זה" (החלון והלשונית בחלונית הניווט), לא מתפריט הקליק הימני ולא ממסך
// הסימניות הכללי. הבדיקות כאן נכשלות אם היא נוספת למקום אחר — זה מכוון.

class _MemoryBookmarkRepository
    with InlineBookmarkWrites
    implements BookmarkRepository {
  List<Bookmark> saved = [];

  @override
  Future<List<Bookmark>> loadBookmarks() async => List.of(saved);

  @override
  Future<List<Bookmark>> mutateBookmarks(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async => saved = List.of(apply(List.of(saved)));

  @override
  Future<List<BookmarkGroup>> loadGroups() async => const [];

  @override
  Stream<void> get remoteChanges => const Stream<void>.empty();

  @override
  Stream<void> get groupsRemoteChanges => const Stream<void>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// קטלוג התרגום המחולל מכיל את התווית כמפתח, ואינו מקום שמוסיף סימנייה.
const _generatedCatalog = 'lib/settings/l10n/settings_catalogs.g.dart';

/// קובצי lib שמכילים את [needle], ביחס לשורש הפרויקט.
Set<String> _libFilesContaining(String needle) => {
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File &&
        file.path.endsWith('.dart') &&
        file.path.replaceAll(r'\', '/') != _generatedCatalog &&
        file.readAsStringSync().contains(needle))
      file.path.replaceAll(r'\', '/'),
};

void main() {
  test('רק "סימניות בספר זה" יוצר סימניית ספר', () {
    expect(_libFilesContaining('addBookBookmark('), {
      'lib/bookmarks/bloc/bookmark_bloc.dart',
      'lib/bookmarks/view/bookmark_screen.dart',
    });
    expect(_libFilesContaining('followsLastPosition: true'), {
      'lib/bookmarks/bloc/bookmark_bloc.dart',
    });
    expect(_libFilesContaining(kBookBookmarkLabel), {
      'lib/bookmarks/view/bookmark_screen.dart',
    });
  });

  test('הסימניות של תפריטי הקורא נשמרות במיקום קבוע', () async {
    final textBook = TextBook(title: 'משנה ברורה');
    final pdfBook = PdfBook(title: 'ספר סרוק', path: '/books/scan.pdf');
    final repository = _MemoryBookmarkRepository();
    final bloc = BookmarkBloc(repository);
    addTearDown(bloc.close);
    await Future<void>.delayed(Duration.zero);

    // "הוסף סימניה לקטע זה" (טקסט וצורת הדף), "הוסף סימניה לעמוד זה" (PDF)
    // וסימניית המפרשים — כולם עוברים דרך addBookmark.
    expect(
      bloc.addBookmark(ref: 'משנה ברורה, רנ', book: textBook, index: 4180),
      isTrue,
    );
    expect(
      bloc.addBookmark(ref: 'ספר סרוק עמוד 37', book: pdfBook, index: 37),
      isTrue,
    );
    expect(
      bloc.addBookmark(
        ref: 'מפרשים | משנה ברורה, רנ',
        book: textBook,
        index: 4180,
        commentatorsToShow: const ['ביאור הלכה'],
        targetKind: BookmarkTargetKind.commentators,
      ),
      isTrue,
    );
    // סימניית המפרשים של PDF.
    expect(
      bloc.addPdfCommentatorsBookmark(
        ref: 'ספר סרוק',
        book: pdfBook,
        index: 12,
        commentatorsToShow: const ['רש"י'],
        pdfCommentatorsHeading: 'פרק א',
      ),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);

    expect(
      [for (final b in repository.saved) (b.index, b.followsLastPosition)],
      [(4180, false), (37, false), (4180, false), (12, false)],
    );
  });
}
