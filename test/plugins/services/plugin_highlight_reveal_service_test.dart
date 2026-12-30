import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

PluginHighlight _highlight({String? bookUid}) => PluginHighlight(
  highlightId: 'h',
  ownerPluginId: 'plugin',
  bookId: 'ספר',
  bookUid: bookUid,
  sectionIndex: 0,
  range: const ReaderSelectionService().buildRangeAnchor(
    text: 'אמר רבא',
    startGrapheme: 0,
    endGrapheme: 3,
    layer: 'source',
  )!,
  style: const PluginHighlightStyle(backgroundColor: '#000000'),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  final service = PluginHighlightRevealService.instance;
  tearDown(service.clear);

  test('הבלטה עם מזהה אינה של ספר אחר באותה כותרת', () {
    final highlight = _highlight(bookUid: 'id:1');
    service.reveal(highlight);
    expect(service.highlightIn(TextBook(title: 'ספר', id: 1)), same(highlight));
    expect(service.highlightIn(TextBook(title: 'ספר', id: 2)), isNull);
    // הספר נפתח בכותרת אחרת, ומזההו אותו מזהה.
    expect(
      service.highlightIn(TextBook(title: 'כותרת חדשה', id: 1)),
      same(highlight),
    );
  });

  test('הבלטה בלי מזהה היא לפי הכותרת', () {
    service.reveal(_highlight());
    expect(service.highlightIn(TextBook(title: 'ספר', id: 1)), isNotNull);
    expect(service.highlightIn(TextBook(title: 'אחר', id: 1)), isNull);
  });
}
