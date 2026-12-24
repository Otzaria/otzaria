import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/reader_section_sync_gate.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/view/plugin_highlight_frame_overlay.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';

import '../../test_helpers/stub_settings_bloc.dart';

const _lines = {11: 'פירוש ראשון על הפסוק', 12: 'ועוד אמר רבא דבר חשוב'};

class _Provider extends Fake implements LibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async => _lines[link.index2]!;
}

class _Channel extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// שכבה בזיכרון: הדגשות לכל קטע, וערוץ שמודיע על שינוי בקטע.
class _Layer extends ReaderHighlightLayer {
  final Map<int, List<PluginHighlight>> sections = {};
  final Map<int, _Channel> _channels = {};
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
  }) => sections[section] ?? const [];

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
  }) {}
}

PluginHighlight _mark(int section, String line, String phrase) {
  final start = line.indexOf(phrase);
  return PluginHighlight(
    highlightId: 'mark',
    ownerPluginId: 'marker',
    bookId: 'רש"י על סוכה',
    sectionIndex: section,
    range: const ReaderSelectionService().buildRangeAnchor(
      text: line,
      startGrapheme: start,
      endGrapheme: start + phrase.characters.length,
      layer: 'source',
    )!,
    style: const PluginHighlightStyle(backgroundColor: '#8BCF8D'),
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

String _painted(WidgetTester tester) {
  final overlay = tester.widget<PluginHighlightFrameOverlay>(
    find.byType(PluginHighlightFrameOverlay),
  );
  final range = overlay.ranges.single;
  return overlay.rangeText!.characters
      .toList()
      .sublist(range.start, range.end)
      .join();
}

void main() {
  final manager = LibraryProviderManager.instance;
  late _Layer layer;

  setUp(() {
    ReaderHighlights.resetForTest();
    ReaderSectionSyncGate.instance.clear();
    Link.clearContentCache();
    layer = _Layer();
    ReaderHighlights.register(layer);
    BookNotesRepository.instance
      ..clear()
      ..debugIsDatabaseBook = (title, {categoryId, fileType}) async => false;
    manager.seedMappingsForTesting(
      mapping: <BookCompositeKey, LibraryProvider>{},
      providers: <LibraryProvider>[_Provider()],
    );
  });

  tearDown(() {
    manager.resetForTesting();
    ReaderHighlights.resetForTest();
    Link.clearContentCache();
    BookNotesRepository.instance
      ..debugIsDatabaseBook = null
      ..clear();
  });

  Future<void> show(WidgetTester tester) async {
    final link = Link(
      heRef: 'רש"י על סוכה, מד., א-ב',
      index1: 1,
      path2: 'רש"י על סוכה',
      index2: 11,
      index2End: 12,
      connectionType: LinkTypes.commentary,
    );
    await tester.runAsync(() => link.content);
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: SingleChildScrollView(
              child: CommentaryContent(
                link: link,
                fontSize: 18,
                openBookCallback: (_) {},
                displayProfile: TextDisplayProfile.defaults,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a mark in the second line of a passage is painted there', (
    tester,
  ) async {
    layer.put(11, [_mark(11, _lines[12]!, 'אמר רבא')]);
    await show(tester);
    expect(_painted(tester), 'אמר רבא');
  });

  testWidgets('a mark made in a passage of several lines shows at once', (
    tester,
  ) async {
    await show(tester);
    expect(find.byType(PluginHighlightFrameOverlay), findsNothing);

    layer.put(10, [_mark(10, _lines[11]!, 'ראשון')]);
    await tester.pump();

    expect(_painted(tester), 'ראשון');
  });
}
