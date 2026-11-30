import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/workspaces/shared_workspace_capture.dart';
import 'package:otzaria/workspaces/shared_workspace_catalog.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';

import '../helpers/memory_settings_cache.dart';

class _OtherTab extends OpenedTab {
  _OtherTab() : super('private search');

  @override
  OpenedTab clone() => _OtherTab();

  @override
  Map<String, dynamic> toJson() => {'query': 'private search'};
}

TextBook _text({
  int id = 7,
  String title = 'בראשית',
  BookSource source = BookSource.official,
  String? filePath,
  String? versionTitle,
  String? externalLibraryId,
}) => TextBook(
  id: id,
  title: title,
  source: source,
  filePath: filePath,
  versionTitle: versionTitle,
  externalLibraryId: externalLibraryId,
);

T _own<T extends OpenedTab>(T tab) {
  addTearDown(tab.dispose);
  return tab;
}

SharedWorkspaceCatalog _catalog(Iterable<Book> books) => SharedWorkspaceCatalog(
  identity: Object(),
  books: books,
  isCurrent: () => true,
);

const _reference = SharedWorkspaceBook(
  kind: SharedWorkspaceBookKind.text,
  id: 7,
  title: 'בראשית',
  position: 4,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  test(
    'capture freezes PDF position and sends no path, search or tab state',
    () {
      final text = _own(
        TextBookTab(book: _text(), index: 9, searchText: 'private query'),
      );
      final pdf = _own(
        PdfBookTab(
          book: PdfBook(id: 8, title: 'דפוס', path: '/private/root/book.pdf'),
          pageNumber: 12,
        ),
      );
      final tabs = <OpenedTab>[text, pdf];
      final capture = captureSharedWorkspace(
        name: 'מקורות',
        tabs: tabs,
        activeTabIndex: 1,
      );
      pdf.pageNumber = 30;
      tabs.clear();
      final link = capture.link!;
      final wire = utf8.decode(
        base64Url.decode(
          base64Url.normalize(link.toUri().queryParameters['data']!),
        ),
      );
      expect(link.books.map((book) => book.position), [9, 12]);
      expect(link.activeIndex, 1);
      expect(capture.excludedCount, 0);
      expect(wire, isNot(contains('/private')));
      expect(wire, isNot(contains('private query')));
      expect(wire, isNot(contains('TextBookTab')));
      expect(wire, isNot(contains('path')));
    },
  );

  test(
    'split leaves keep order and remap the active pane to its reference',
    () {
      final right = TextBookTab(book: _text(), index: 5);
      final left = PdfBookTab(
        book: PdfBook(id: 8, title: 'דפוס', path: '/local/file.pdf'),
        pageNumber: 2,
      );
      final split = _own(CombinedTab(rightTab: right, leftTab: left));
      final capture = captureSharedWorkspace(
        name: 'משולב',
        tabs: [split],
        activeTabIndex: 0,
        activePane: kLeftPaneSide,
      );
      expect(capture.link!.books.map((book) => book.id), [7, 8]);
      expect(capture.link!.activeIndex, 1);
    },
  );

  test(
    'unsupported tabs are counted and do not leak their serialized data',
    () {
      final tabs = <OpenedTab>[
        _own(TextBookTab(book: _text(source: BookSource.user), index: 0)),
        _own(
          TextBookTab(
            book: _text(source: BookSource.attached('private')),
            index: 0,
          ),
        ),
        _own(TextBookTab(book: _text(filePath: '/private.txt'), index: 0)),
        _own(
          TextBookTab(book: _text(versionTitle: 'private edition'), index: 0),
        ),
        _own(TextBookTab(book: _text(externalLibraryId: 'foreign'), index: 0)),
        _own(_OtherTab()),
        _own(TextBookTab(book: _text(id: 9, title: 'שמות'), index: 2)),
      ];
      final capture = captureSharedWorkspace(
        name: 'מקורות',
        tabs: tabs,
        activeTabIndex: 6,
      );
      expect(capture.excludedCount, 6);
      expect(capture.link!.books.single.id, 9);
      expect(capture.link!.activeIndex, 0);
    },
  );

  test(
    'an unsupported active pane selects the nearest preceding reference',
    () {
      final split = _own(
        CombinedTab(
          rightTab: TextBookTab(book: _text(), index: 1),
          leftTab: _OtherTab(),
        ),
      );
      final capture = captureSharedWorkspace(
        name: 'חלקי',
        tabs: [split],
        activeTabIndex: 0,
        activePane: kLeftPaneSide,
      );
      expect(capture.excludedCount, 1);
      expect(capture.link!.activeIndex, 0);
      expect(capture.link!.books.single.position, 1);
    },
  );

  test('an empty or wholly unsupported workspace has no shareable link', () {
    expect(
      captureSharedWorkspace(name: 'ריק', tabs: [], activeTabIndex: 0).link,
      isNull,
    );
    final capture = captureSharedWorkspace(
      name: 'פרטי',
      tabs: [_own(_OtherTab())],
      activeTabIndex: 0,
    );
    expect(capture.link, isNull);
    expect(capture.excludedCount, 1);
  });

  test('catalog resolution requires the entire official identity', () {
    final official = _text();
    final catalog = _catalog([
      _text(source: BookSource.user),
      _text(source: BookSource.attached('local')),
      _text(id: 8),
      _text(title: 'כותרת אחרת'),
      official,
    ]);
    expect(catalog.resolve(_reference), same(official));
    expect(_catalog([_text(id: 8)]).resolve(_reference), isNull);
    expect(_catalog([_text(title: 'כותרת אחרת')]).resolve(_reference), isNull);
  });

  test(
    'ambiguous identity, alternate text and external catalogs are rejected',
    () {
      for (final books in [
        [_text(), _text()],
        [_text(versionTitle: 'other')],
        [_text(filePath: '/private.txt')],
        [_text(externalLibraryId: 'foreign')],
      ]) {
        expect(_catalog(books).resolve(_reference), isNull);
      }
    },
  );

  test('PDF and text with the same ID and title remain distinct', () {
    final text = _text();
    final pdf = PdfBook(id: 7, title: 'בראשית', path: '/recipient/book.pdf');
    final catalog = _catalog([text, pdf]);
    const pdfRef = SharedWorkspaceBook(
      kind: SharedWorkspaceBookKind.pdf,
      id: 7,
      title: 'בראשית',
      position: 4,
    );
    expect(catalog.resolve(_reference), same(text));
    expect(catalog.resolve(pdfRef), same(pdf));
    expect(_catalog([pdf]).resolve(_reference), isNull);
  });

  test(
    'two repeated references own independent tabs and history identities',
    () {
      final book = _text();
      final first = _own(
        createSharedWorkspaceTab(_reference, book) as TextBookTab,
      );
      final second = _own(
        createSharedWorkspaceTab(_reference, book) as TextBookTab,
      );
      expect(identical(first, second), isFalse);
      expect(first.historySlot, isNot(second.historySlot));
      expect(identical(first.lines, second.lines), isFalse);
      expect(first.index, 4);
      expect(second.index, 4);
    },
  );
}
