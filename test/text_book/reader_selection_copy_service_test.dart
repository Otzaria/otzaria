import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/services/reader_selection_copy_service.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

class _Book extends TextBook {
  _Book() : super(title: 'ספר');
  Completer<List<TocEntry>>? pendingToc;
  final tocStarted = Completer<void>();
  @override
  Future<List<TocEntry>> get tableOfContents {
    if (!tocStarted.isCompleted) tocStarted.complete();
    return pendingToc?.future ?? Future.value(const []);
  }
}

TextBookLoaded _loaded({
  TextBook? book,
  List<String> lines = const ['<b>אָמַר</b>, רַבִּי'],
  BookProtection protection = BookProtection.none,
  List<bool>? loaded,
  TextDisplayPatch copy = TextDisplayPatch.empty,
}) => TextBookLoaded(
  book: book ?? _Book(),
  showLeftPane: false,
  content: lines,
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
  protection: protection,
  loadedLineFlags: loaded,
  displayPolicy: TextDisplayPolicy.empty.merged(
    TextDisplayBookClass.general,
    const TextDisplaySlot(
      target: TextTarget.body,
      view: TextView.regular,
      channel: TextChannel.copy,
    ),
    copy,
  ),
);

ReaderSelectionCopySnapshot _snapshot({
  TextBookLoaded? state,
  String text = 'אָמַר, רַבִּי',
  int? start = 0,
  int? end = 0,
  SourceSelection? source,
  bool Function()? isCurrent,
  SettingsState? settings,
}) => ReaderSelectionCopySnapshot(
  state: state ?? _loaded(),
  settings:
      settings ?? SettingsState.initial().copyWith(copyWithHeaders: 'none'),
  plainText: text,
  lineStart: start,
  lineEnd: end,
  source: source,
  fontFamily: 'Arial',
  fontSize: 18,
  isCurrent: isCurrent ?? () => true,
);

Matcher _error(String code) => throwsA(
  isA<Exception>().having(
    (error) => error.toString(),
    'code',
    contains(code),
  ),
);

void main() {
  test(
    'inherits copy policy and retains source HTML without changing the state',
    () async {
      const patch = TextDisplayPatch(
        nikud: MarkVisibility.hide,
        punctuation: MarkVisibility.hide,
      );
      final state = _loaded(copy: patch);
      final copy = await _snapshot(state: state)
          .prepare(const ReaderSelectionCopyOptions());
      expect(copy!.plainText, 'אמר רבי');
      expect(copy.htmlText, '<b>אמר</b> רבי');
      expect(state.content, ['<b>אָמַר</b>, רַבִּי']);
      expect(
        state
            .displayProfile(target: TextTarget.body, channel: TextChannel.copy)
            .removeNikud,
        isTrue,
      );
    },
  );

  test('request patch overrides only requested fields and does not save preferences', () async {
    final settings = SettingsState.initial().copyWith(
      copyWithHeaders: 'book_name',
    );
    final copy = await _snapshot(settings: settings).prepare(
      const ReaderSelectionCopyOptions(
        headers: 'none',
        profile: TextDisplayPatch(nikud: MarkVisibility.hide),
      ),
    );
    expect(copy!.plainText, 'אמר, רבי');
    expect(copy.htmlText, '<b>אמר</b>, רבי');
    expect(settings.copyWithHeaders, 'book_name');
  });

  test('preserves HTML when the reader hid commentary markers', () async {
    const line = '<small>אמר רבי</small>';
    final link = Link(
      heRef: 'מפרש א',
      index1: 1,
      path2: 'מפרש',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 'אמר '.length,
      anchorLabel: 'א',
    );
    final state = _loaded(lines: const [line]).copyWith(
      links: [link],
      linksByLine: {
        1: [link],
      },
      displayOverrides: TextDisplayLayer({
        TextDisplaySlot.root: const TextDisplayPatch(
          anchorMarkers: MarkVisibility.hide,
        ),
      }),
    );
    expect(state.bodyDisplayProfile.showAnchorMarkers, isFalse);
    final copy = await _snapshot(state: state, text: 'אמר רבי').prepare(
      const ReaderSelectionCopyOptions(
        profile: TextDisplayPatch(anchorMarkers: MarkVisibility.show),
      ),
    );
    expect(copy!.htmlText, line);
    expect(copy.plainText, 'אמר רבי');
  });

  for (final count in [40, 41]) {
    test(
      'publisher limit uses $count source lines even without newline separators',
      () async {
        final lines = List.generate(count, (i) => 'word$i');
        final snapshot = _snapshot(
          state: _loaded(
            lines: lines,
            protection: const BookProtection(level: 1),
          ),
          text: lines.join(' '),
          end: count - 1,
        );
        final result = snapshot.prepare(const ReaderSelectionCopyOptions());
        if (count == 40) {
          expect((await result)!.plainText, lines.join(' '));
        } else {
          await expectLater(result, _error('error.copy_restricted'));
        }
      },
    );
  }

  test(
    'unprotected selections are not truncated to the protected limit',
    () async {
      final lines = List.generate(41, (i) => 'word$i');
      final copy = await _snapshot(
        state: _loaded(lines: lines),
        text: lines.join(' '),
        end: 40,
      ).prepare(const ReaderSelectionCopyOptions());
      expect(copy!.plainText, lines.join(' '));
    },
  );

  for (final range in [(null, 0), (0, null), (-1, 0), (1, 0), (0, 1)]) {
    test('unverified source range $range fails closed', () async {
      await expectLater(
        _snapshot(
          start: range.$1,
          end: range.$2,
        ).prepare(const ReaderSelectionCopyOptions()),
        _error('error.unsupported_context'),
      );
    });
  }

  test(
    'unloaded lines cannot be treated as an empty verified source',
    () async {
      await expectLater(
        _snapshot(state: _loaded(loaded: [false]))
            .prepare(const ReaderSelectionCopyOptions()),
        _error('error.unsupported_context'),
      );
    },
  );

  test(
    'marker-only selection does not produce an empty clipboard write',
    () async {
      const line = (
        text: '(א)',
        blockPrefixLength: 0,
        markers: [(0, 3)],
        structural: <(int, int)>[],
        notes: <(int, int)>[],
      );
      final source = SourceSelection.strip(
        shownText: '(א)',
        lines: [line],
        startColumn: 0,
      );
      expect(source, isNotNull);
      expect(
        await _snapshot(text: '(א)', source: source).prepare(
          const ReaderSelectionCopyOptions(
            profile: TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
          ),
        ),
        isNull,
      );
    },
  );

  test(
    'a selection changed during TOC lookup never becomes prepared content',
    () async {
      final book = _Book()..pendingToc = Completer<List<TocEntry>>();
      var current = true;
      final request = _snapshot(
        state: _loaded(book: book),
        isCurrent: () => current,
        settings: SettingsState.initial().copyWith(
          copyWithHeaders: 'book_and_path',
        ),
      ).prepare(const ReaderSelectionCopyOptions());
      final assertion = expectLater(request, _error('error.selection_changed'));
      try {
        await book.tocStarted.future;
        current = false;
      } finally {
        book.pendingToc!.complete(const []);
      }
      await assertion;
    },
  );

  test('disposing an old registration does not remove its replacement', () {
    final registry = ReaderSelectionCopyRegistry();
    final tab = Object();
    final first = registry.register(
      tab,
      surface: ReaderSelectionCopySurface.regular,
      capture: () => _snapshot(),
    );
    final second = registry.register(
      tab,
      surface: ReaderSelectionCopySurface.regular,
      capture: () => _snapshot(text: 'second'),
    );
    addTearDown(second.dispose);
    expect(first.isCurrent, isFalse);
    expect(first.capture(), isNull);
    first.dispose();
    expect(
      registry.readerFor(tab, ReaderSelectionCopySurface.regular),
      same(second),
    );
    expect(second.capture()!.plainText, 'second');
  });

  test('surface and tab identities are independent and disposal invalidates capture', () {
    final registry = ReaderSelectionCopyRegistry();
    final firstTab = Object();
    final secondTab = Object();
    final regular = registry.register(
      firstTab,
      surface: ReaderSelectionCopySurface.regular,
      capture: () => _snapshot(),
    );
    final page = registry.register(
      firstTab,
      surface: ReaderSelectionCopySurface.pageShape,
      capture: () => _snapshot(),
    );
    final other = registry.register(
      secondTab,
      surface: ReaderSelectionCopySurface.regular,
      capture: () => _snapshot(),
    );
    addTearDown(page.dispose);
    addTearDown(other.dispose);
    regular.dispose();
    regular.dispose();
    expect(regular.capture(), isNull);
    expect(
      registry.readerFor(firstTab, ReaderSelectionCopySurface.regular),
      isNull,
    );
    expect(
      registry.readerFor(firstTab, ReaderSelectionCopySurface.pageShape),
      same(page),
    );
    expect(
      registry.readerFor(secondTab, ReaderSelectionCopySurface.regular),
      same(other),
    );
  });
}
