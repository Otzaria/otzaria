import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

class _ReferenceLink extends Link {
  _ReferenceLink({int sourceLine = 12})
    : super(
        heRef: 'ספר יעד, סימן א',
        index1: sourceLine,
        index1End: sourceLine + 1,
        path2: 'ספר יעד',
        index2: 4,
        connectionType: 'REFERENCE',
        targetBookId: 9,
        anchorLabel: 'ראה שם',
      );

  @override
  Future<String> get content async => 'תוכן יעד לבדיקה';

  @override
  String get loadedContent => 'תוכן יעד לבדיקה';

  @override
  Future<String> get displayReference async => heRef;
}

PdfBookTab _tab() =>
    PdfBookTab(
        book: PdfBook(title: 'סריקת מקור', path: '/fixture/source.pdf'),
        pageNumber: 40,
      )
      ..linksAreComplete = true
      ..currentTextLineNumber = 10
      ..currentTextLineNumberEnd = 20;

TextBook _source({
  int id = 1,
  BookSource source = BookSource.official,
}) => TextBook(
  id: id,
  title: id == 1 ? 'מקור טקסט א' : 'מקור טקסט ב',
  categoryId: 3,
  source: source,
  filePath: '/fixture/source.txt',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('PDF keeps an explicit text source separate from its page number', () {
    final tab = _tab();
    addTearDown(tab.dispose);
    final source = _source();
    final link = _ReferenceLink();
    tab.setLinksForSource([link], sourceBook: source);
    source.filePath = '/fixture/replaced.txt';

    expect(tab.linkSourceBook?.id, 1);
    expect(tab.linkSourceBook?.filePath, '/fixture/source.txt');
    expect(tab.linkSourceBook, isNot(same(source)));
    expect(tab.links.single, same(link));
    expect(tab.pageNumber, 40);
    expect(tab.links.single.index1, 12);
  });

  test('an ordinary link replacement clears its unknown source', () {
    final tab = _tab();
    addTearDown(tab.dispose);
    tab.setLinksForSource([_ReferenceLink()], sourceBook: _source());
    tab.links = [_ReferenceLink(sourceLine: 16)];

    expect(tab.linkSourceBook, isNull);
    expect(tab.links.single.index1, 16);
  });

  test(
    'a cloned or restored PDF does not serialize derived link provenance',
    () {
      final tab = _tab();
      addTearDown(tab.dispose);
      tab.setLinksForSource([_ReferenceLink()], sourceBook: _source());
      final cloned = tab.clone() as PdfBookTab;
      final restored = PdfBookTab.fromJson(tab.toJson());
      addTearDown(cloned.dispose);
      addTearDown(restored.dispose);

      for (final recreated in [cloned, restored]) {
        expect(recreated.linkSourceBook, isNull);
        expect(recreated.links, isEmpty);
        expect(recreated.pageNumber, 40);
      }
    },
  );
}
