import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/reader_section_sync_gate.dart';
import 'package:otzaria/plugins/view/plugin_highlight_frame_overlay.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

const _line = 'ראש טקסט סוף';
const _book = 'גיטין';
const _pluginId = 'reader.highlights.test';

Map<String, dynamic> _range(String phrase) {
  final start = _line.indexOf(phrase);
  final end = start + phrase.length;
  Map<String, int> offset(int i) => {'grapheme': i, 'codePoint': i, 'utf16': i};
  Map<String, dynamic> context(String raw) => {
    'raw': raw,
    'normalized': raw,
    'maxGraphemes': 30,
    'actualGraphemes': raw.length,
    'truncatedAtBoundary': true,
  };
  return {
    'type': 'text-range-v1',
    'schemaVersion': 1,
    'layer': 'source',
    'start': offset(start),
    'end': offset(end),
    'exactText': phrase,
    'beforeText': context(_line.substring(0, start)),
    'afterText': context(_line.substring(end)),
    'occurrenceIndexInSection': 0,
    'occurrenceCountInSection': 1,
  };
}

PluginHighlight _layerHighlight(String id, int section, String phrase) =>
    PluginHighlight(
      highlightId: id,
      ownerPluginId: 'layer',
      bookId: _book,
      sectionIndex: section,
      range: PluginTextRangeAnchor.fromJson(_range(phrase)),
      style: const PluginHighlightStyle(backgroundColor: '#8BCF8D'),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

void _pluginHighlight(String id, int section, String phrase) =>
    PluginHighlightRegistry.instance.setHighlight(
      ownerPluginId: _pluginId,
      payload: {
        'highlightId': id,
        'bookId': _book,
        'sectionIndex': section,
        'range': _range(phrase),
        'style': {'backgroundColor': '#FFE066'},
      },
    );

class _Channel extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// שכבה בזיכרון: הדגשות וערוץ לכל קטע.
class _FakeLayer extends ReaderHighlightLayer {
  final Map<int, List<PluginHighlight>> sections = {};
  final Map<int, _Channel> _channels = {};
  final Set<String> hidden = {};
  final List<(ReaderHighlightTarget, int, String)> reanchored = [];
  final List<ReaderHighlightTarget> asked = [];
  int _revision = 0;

  void put(int section, List<PluginHighlight> highlights) {
    sections[section] = highlights;
    _revision++;
    _channels[section]?.fire();
  }

  @override
  Listenable sectionListenable(ReaderHighlightTarget target, int section) =>
      _channels.putIfAbsent(section, _Channel.new);

  @override
  List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int section,
    Brightness brightness, {
    String Function()? sourceText,
  }) {
    asked.add(target);
    return sections[section] ?? const [];
  }

  @override
  int get revision => _revision;

  @override
  bool hasSection(ReaderHighlightTarget target, int section) =>
      sections[section]?.isNotEmpty ?? false;

  @override
  void reanchorSection(
    ReaderHighlightTarget target,
    int section, {
    required String sourceText,
    ({String raw, String processed}) Function()? display,
  }) => reanchored.add((target, section, sourceText));

  @override
  bool hidesPluginHighlight(PluginHighlight highlight) =>
      hidden.contains(highlight.highlightId);
}

const ReaderHighlightTarget _target = (
  bookTitle: _book,
  bookUid: null,
  bookVersion: null,
);

List<String> _ids(List<PluginHighlight> highlights) => [
  for (final highlight in highlights) highlight.highlightId,
];

/// הקטעים שה-ListenableBuilder של השורה שלהם נבנה מחדש.
final _rebuilt = <int>{};

void _onRebuild(Element element, bool builtOnce) {
  if (element.widget is! ListenableBuilder) return;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is! SmartTextWidget) return true;
    _rebuilt.add(widget.highlightSectionIndex!);
    return false;
  });
}

Widget _rows(
  int count, {
  bool layersOnly = false,
  String? version,
  String text = _line,
}) => MaterialApp(
  home: Scaffold(
    body: Column(
      children: [
        for (var i = 0; i < count; i++)
          SmartTextWidget(
            text: text,
            settings: const RenderSettings(fontSize: 20),
            highlightBookId: _book,
            highlightBookVersion: version,
            highlightSectionIndex: i,
            highlightLayersOnly: layersOnly,
          ),
      ],
    ),
  ),
);

Set<String> _drawn(WidgetTester tester) => {
  for (final overlay in tester.widgetList<PluginHighlightFrameOverlay>(
    find.byType(PluginHighlightFrameOverlay),
  ))
    for (final range in overlay.ranges) range.highlight.highlightId,
};

void main() {
  late _FakeLayer layer;

  setUp(() {
    ReaderHighlights.resetForTest();
    ReaderSectionSyncGate.instance.clear();
    PluginHighlightRegistry.instance.removePlugin(_pluginId);
    layer = _FakeLayer();
    _rebuilt.clear();
  });

  tearDown(() {
    debugOnRebuildDirtyWidget = null;
    ReaderHighlights.resetForTest();
    PluginHighlightRegistry.instance.removePlugin(_pluginId);
  });

  group('forSection', () {
    test('layers come first, then plugins', () {
      ReaderHighlights.register(layer);
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);
      _pluginHighlight('plugin', 0, 'סוף');

      expect(
        _ids(ReaderHighlights.forSection(_target, 0, Brightness.light)),
        ['mark', 'plugin'],
      );
      expect(
        _ids(
          ReaderHighlights.forSection(
            _target,
            0,
            Brightness.light,
            plugins: false,
          ),
        ),
        ['mark'],
      );
    });

    test('a plugin highlight that a layer hides is not drawn twice', () {
      ReaderHighlights.register(layer);
      _pluginHighlight('imported', 0, 'טקסט');
      _pluginHighlight('other', 0, 'סוף');
      layer.hidden.add('imported');

      expect(
        _ids(ReaderHighlights.forSection(_target, 0, Brightness.light)),
        ['other'],
      );
      expect(_ids(ReaderHighlights.pluginHighlights(_target, 0)), ['other']);
    });

    test('with no layers the plugin list is returned as is', () {
      _pluginHighlight('plugin', 0, 'סוף');
      final direct = PluginHighlightRegistry.instance.getAllHighlights(
        bookId: _book,
        sectionIndex: 0,
      );
      expect(_ids(ReaderHighlights.pluginHighlights(_target, 0)), ['plugin']);
      expect(_ids(direct), ['plugin']);
      expect(ReaderHighlights.forSection(_target, 1, Brightness.light), []);
    });
  });

  group('sectionListenable', () {
    test('equal for equal arguments, so a rebuild does not re-register', () {
      ReaderHighlights.register(layer);
      expect(
        ReaderHighlights.sectionListenable(_target, 3),
        ReaderHighlights.sectionListenable(_target, 3),
      );
      expect(
        ReaderHighlights.sectionListenable(_target, 3),
        isNot(ReaderHighlights.sectionListenable(_target, 4)),
      );
    });

    test('a layer change notifies only its section', () {
      ReaderHighlights.register(layer);
      var two = 0, three = 0;
      void onTwo() => two++;
      void onThree() => three++;
      ReaderHighlights.sectionListenable(_target, 2).addListener(onTwo);
      ReaderHighlights.sectionListenable(_target, 3).addListener(onThree);

      layer.put(2, [_layerHighlight('mark', 2, 'טקסט')]);
      expect((two, three), (1, 0));

      ReaderHighlights.sectionListenable(_target, 2).removeListener(onTwo);
      layer.put(2, const []);
      expect(two, 1);
      ReaderHighlights.sectionListenable(_target, 3).removeListener(onThree);
    });

    test('layers only, with no layer registered, is silent', () {
      final listenable = ReaderHighlights.sectionListenable(
        _target,
        0,
        plugins: false,
      );
      void listener() {}
      listenable
        ..addListener(listener)
        ..removeListener(listener);
    });
  });

  test('a lazy layer is built once, on the first request', () {
    var built = 0;
    ReaderHighlights.registerLazy(() {
      built++;
      return layer;
    });
    expect(built, 0);
    expect(ReaderHighlights.hasLayers, isTrue);
    expect(ReaderHighlights.hasLayers, isTrue);
    expect(built, 1);
  });

  test('revision moves with the plugins and with every layer', () {
    ReaderHighlights.register(layer);
    final before = ReaderHighlights.revision;
    final layersBefore = ReaderHighlights.layersRevision;
    layer.put(0, const []);
    expect(ReaderHighlights.revision, before + 1);
    expect(ReaderHighlights.layersRevision, layersBefore + 1);
    _pluginHighlight('plugin', 0, 'סוף');
    expect(ReaderHighlights.revision, greaterThan(before + 1));
    expect(ReaderHighlights.layersRevision, layersBefore + 1);
  });

  group('reanchor', () {
    test('reanchorLayers skips sections a layer has nothing in', () {
      ReaderHighlights.register(layer);
      var computed = 0;
      String text() {
        computed++;
        return _line;
      }

      ReaderHighlights.reanchorLayers(_target, 0, sourceText: text);
      expect(computed, 0);
      expect(layer.reanchored, isEmpty);

      layer.put(1, [_layerHighlight('mark', 1, 'טקסט')]);
      ReaderHighlights.reanchorLayers(_target, 1, sourceText: text);
      expect(computed, 1);
      expect(layer.reanchored, [(_target, 1, _line)]);
    });

    test('reanchorSection reaches the plugins and the layers', () {
      ReaderHighlights.register(layer);
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);
      _pluginHighlight('plugin', 0, 'סוף');

      ReaderHighlights.reanchorSection(_target, 0, sourceText: _line);

      expect(layer.reanchored, [(_target, 0, _line)]);
      expect(
        PluginHighlightRegistry.instance
            .getAllHighlights(bookId: _book, sectionIndex: 0)
            .single
            .status,
        'active',
      );
    });
  });

  group('SmartTextWidget', () {
    testWidgets('a layer change rebuilds and paints only its row', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      await tester.pumpWidget(_rows(5));
      await tester.pumpAndSettle();
      debugOnRebuildDirtyWidget = _onRebuild;

      layer.put(2, [_layerHighlight('mark', 2, 'טקסט')]);
      await tester.pumpAndSettle();

      expect(_rebuilt, {2});
      expect(_drawn(tester), {'mark'});
    });

    testWidgets('a commentary row paints layers only and skips the plugins', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);
      _pluginHighlight('plugin', 0, 'סוף');

      await tester.pumpWidget(_rows(1, layersOnly: true));
      await tester.pumpAndSettle();

      expect(_drawn(tester), {'mark'});
      // אחרי הפריים: עיגון של השכבה בלבד, בלי סימון בשער של הטקסט הראשי.
      expect(layer.reanchored, [(_target, 0, _line)]);
      expect(
        ReaderSectionSyncGate.instance.claimSync(
          bookId: _book,
          sectionIndex: 0,
          rawSourceHtml: _line,
          processedHtml: _line,
          renderingSignature: const RenderSettings(
            fontSize: 20,
          ).sectionContentRenderingSignature,
          highlightsRevision: ReaderHighlights.revision,
        ),
        isTrue,
      );
    });

    testWidgets('a lazily registered layer reaches a commentary row', (
      tester,
    ) async {
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);
      ReaderHighlights.registerLazy(() => layer);

      await tester.pumpWidget(_rows(1, layersOnly: true));
      await tester.pumpAndSettle();

      expect(_drawn(tester), {'mark'});
    });

    testWidgets('a commentary row with nothing marked does not reanchor', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      await tester.pumpWidget(_rows(2, layersOnly: true));
      await tester.pumpAndSettle();
      expect(layer.reanchored, isEmpty);
    });

    testWidgets('rebuilding a commentary row with the same inputs does not '
        'reanchor again', (tester) async {
      ReaderHighlights.register(layer);
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);

      for (var i = 0; i < 5; i++) {
        await tester.pumpWidget(_rows(1, layersOnly: true));
        await tester.pumpAndSettle();
      }

      expect(layer.reanchored, hasLength(1));
    });

    testWidgets('a layer revision reanchors a commentary row again', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);
      await tester.pumpWidget(_rows(1, layersOnly: true));
      await tester.pumpAndSettle();

      layer.put(0, [_layerHighlight('mark', 0, 'סוף')]);
      await tester.pumpAndSettle();

      expect(layer.reanchored, hasLength(2));
    });

    testWidgets('new text or another version reanchors a commentary row', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      layer.put(0, [_layerHighlight('mark', 0, 'טקסט')]);
      await tester.pumpWidget(_rows(1, layersOnly: true));
      await tester.pumpAndSettle();

      await tester.pumpWidget(_rows(1, layersOnly: true, text: '$_line נוסף'));
      await tester.pumpAndSettle();
      expect(layer.reanchored.last.$3, '$_line נוסף');

      await tester.pumpWidget(
        _rows(1, layersOnly: true, text: '$_line נוסף', version: 'Vilna'),
      );
      await tester.pumpAndSettle();
      expect(layer.reanchored.last.$1.bookVersion, 'Vilna');
      expect(layer.reanchored, hasLength(3));
    });

    testWidgets('the book version reaches the layer', (tester) async {
      ReaderHighlights.register(layer);
      await tester.pumpWidget(_rows(1, version: 'Vilna'));
      await tester.pumpAndSettle();
      expect(
        layer.asked.map((target) => target.bookVersion),
        contains('Vilna'),
      );
    });
  });

  group('several sections shown as one text', () {
    const first = 'אלף בית';
    Widget joined({String? text}) => MaterialApp(
      home: Scaffold(
        body: SmartTextWidget(
          text: text ?? '$first<br>$_line',
          settings: const RenderSettings(fontSize: 20),
          highlightBookId: _book,
          highlightSectionIndex: 3,
          highlightLayersOnly: true,
          highlightLines: const [
            (section: 3, raw: first),
            (section: 4, raw: _line),
          ],
        ),
      ),
    );

    String paintedText(WidgetTester tester) {
      final overlay = tester.widget<PluginHighlightFrameOverlay>(
        find.byType(PluginHighlightFrameOverlay),
      );
      final range = overlay.ranges.single;
      return overlay.rangeText!.characters
          .toList()
          .sublist(range.start, range.end)
          .join();
    }

    testWidgets('each line is painted by its own section, in its place', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      layer.put(4, [_layerHighlight('mark', 4, 'טקסט')]);

      await tester.pumpWidget(joined());
      await tester.pumpAndSettle();

      expect(_drawn(tester), {'mark'});
      expect(paintedText(tester), 'טקסט');
      expect(layer.reanchored, [(_target, 4, _line)]);
    });

    testWidgets('a mark added to the second line shows at once', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      await tester.pumpWidget(joined());
      await tester.pumpAndSettle();
      expect(_drawn(tester), isEmpty);

      layer.put(4, [_layerHighlight('mark', 4, 'סוף')]);
      await tester.pump();

      expect(paintedText(tester), 'סוף');
    });

    test('each line is found in its place in the joined text', () {
      final spans = readerLineSpans(const [
        (section: 3, raw: '<b>אלף</b> בית'),
        (section: 4, raw: 'גימל &amp; דלת'),
      ], '<b>אלף</b> בית<br>גימל &amp; דלת')!;
      expect(spans.lines.map((s) => spans.joined.substring(s.start, s.end)), [
        'אלף בית',
        'גימל & דלת',
      ]);
      expect(readerLineSpans(const [(section: 0, raw: 'א')], 'ב'), isNull);
    });

    test('a highlight of a line is moved to its place in the joined text', () {
      const joined = 'אלף בית $_line';
      final moved = ReaderHighlights.shiftedInto(
        [_layerHighlight('mark', 4, 'טקסט')],
        joined,
        'אלף בית '.length,
      ).single;
      expect(
        joined.substring(moved.range.start.utf16, moved.range.end.utf16),
        'טקסט',
      );
      expect(moved.range.start.grapheme, joined.indexOf('טקסט'));
    });

    testWidgets('text that is not the lines joined is not painted', (
      tester,
    ) async {
      ReaderHighlights.register(layer);
      layer.put(4, [_layerHighlight('mark', 4, 'טקסט')]);

      await tester.pumpWidget(joined(text: 'אחר<br>$_line'));
      await tester.pumpAndSettle();

      expect(_drawn(tester), isEmpty);
    });
  });
}
