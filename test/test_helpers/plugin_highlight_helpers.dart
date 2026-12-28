import 'package:characters/characters.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

const kTestHighlightPlugin = 'test.highlights';

/// רושם הדגשה של תוסף על [phrase] ב-[source], כמו `reader.setHighlight` עם
/// `sourceRange` שהתקבל מבחירה. [page] — בספר PDF.
PluginHighlight setTestHighlight(
  String source,
  String phrase, {
  required String bookId,
  String? bookUid,
  int? section,
  int? page,
  String id = 'h1',
  String color = '#8BCF8D',
}) {
  final at = source.indexOf(phrase);
  if (at < 0) throw ArgumentError.value(phrase, 'phrase', 'not in the text');
  final start = source.substring(0, at).characters.length;
  final range = const ReaderSelectionService().buildRangeAnchor(
    text: source,
    startGrapheme: start,
    endGrapheme: start + phrase.characters.length,
    layer: 'source',
  )!;
  return PluginHighlightRegistry.instance.setHighlight(
    ownerPluginId: kTestHighlightPlugin,
    payload: {
      'highlightId': id,
      'bookId': bookId,
      'bookUid': ?bookUid,
      'sectionIndex': ?section,
      'pageNumber': ?page,
      'range': range.toJson(),
      'style': {'backgroundColor': color},
    },
  );
}

void clearTestHighlights() =>
    PluginHighlightRegistry.instance.removePlugin(kTestHighlightPlugin);
