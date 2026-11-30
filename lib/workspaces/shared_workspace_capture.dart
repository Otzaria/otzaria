import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';

class SharedWorkspaceCapture {
  const SharedWorkspaceCapture({
    required this.link,
    required this.excludedCount,
  });

  final SharedWorkspaceLink? link;
  final int excludedCount;
}

/// Copies scalar values synchronously; subsequent navigation cannot change them.
SharedWorkspaceCapture captureSharedWorkspace({
  required String name,
  required List<OpenedTab> tabs,
  required int activeTabIndex,
  String? activePane,
}) {
  final leaves = <OpenedTab>[];
  OpenedTab? active;
  for (var i = 0; i < tabs.length; i++) {
    final tab = tabs[i];
    if (tab is CombinedTab) {
      leaves.addAll(tab.panes);
      if (i == activeTabIndex) {
        active = activePane == kLeftPaneSide ? tab.leftTab : tab.rightTab;
      }
    } else {
      leaves.add(tab);
      if (i == activeTabIndex) active = tab;
    }
  }

  final activeLeaf = leaves.indexWhere((tab) => identical(tab, active));
  final books = <SharedWorkspaceBook>[];
  var selected = 0;
  var excluded = 0;
  for (var i = 0; i < leaves.length; i++) {
    final reference = _captureBook(leaves[i]);
    if (reference == null) {
      excluded++;
      continue;
    }
    if (i <= activeLeaf) selected = books.length;
    books.add(reference);
  }
  return SharedWorkspaceCapture(
    link: books.isEmpty
        ? null
        : SharedWorkspaceLink(
            name: name,
            books: books,
            activeIndex: selected,
          ),
    excludedCount: excluded,
  );
}

SharedWorkspaceBook? _captureBook(OpenedTab tab) {
  final Book book;
  final SharedWorkspaceBookKind kind;
  final int position;
  if (tab is TextBookTab) {
    book = tab.book;
    if ((tab.book.filePath?.isNotEmpty ?? false) ||
        (tab.book.versionTitle?.isNotEmpty ?? false)) {
      return null;
    }
    kind = SharedWorkspaceBookKind.text;
    position = tab.lines.captureAnchor()?.line ?? tab.index;
  } else if (tab is PdfBookTab) {
    book = tab.book;
    kind = SharedWorkspaceBookKind.pdf;
    var page = tab.pageNumber;
    try {
      if (tab.pdfViewerController.isReady) {
        page = tab.pdfViewerController.pageNumber ?? page;
      }
    } catch (_) {
      // A controller being detached still has the tab's synchronized page.
    }
    position = page;
  } else {
    return null;
  }
  final id = book.id;
  if (!book.isOfficialLibraryBook || id == null) return null;
  final reference = SharedWorkspaceBook(
    kind: kind,
    id: id,
    title: book.title,
    position: position,
  );
  return reference.isValid ? reference : null;
}
