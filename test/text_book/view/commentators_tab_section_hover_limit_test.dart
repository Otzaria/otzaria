import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

/// bloc של כרטיסיית המפרשים: נטען רק ב-LoadContent, כמו ה-bloc האמיתי.
class _LoadingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _LoadingTextBookBloc(super.initialState, TextBookLoaded loaded) {
    on<TextBookEvent>((event, emit) {
      if (event is LoadContent) emit(loaded);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// קטע 1: 60 שורות מקור קצרות, כמו סעיפי הטור (#7094, סימן שא).
const _shortLinesStart = 1;
const _shortLinesCount = 60;
// קטע ארוך ברצף: שורת מקור אחת של אלפי תווים.
const _longLine = _shortLinesStart + _shortLinesCount;
// קטע קצר של שתי שורות, שנכנס כולו.
const _shortSection = _longLine + 1;
const _lastSection = _shortSection + 2;

String _seif(int i) => 'סעיף $i קצר של כמה מילים';
final _longText = List.filled(600, 'מילה').join(' ');

List<String> _content() => [
  'שורה 0',
  for (var i = 0; i < _shortLinesCount; i++) _seif(i),
  _longText,
  'קטע קצר',
  'וסופו',
  'אחרון',
];

List<TocEntry> _toc() {
  final root = TocEntry(text: 'ספר', index: 0);
  final chapter = TocEntry(text: 'פרק א', index: 0, level: 2, parent: root);
  root.children.add(chapter);
  for (final i in [_shortLinesStart, _longLine, _shortSection, _lastSection]) {
    chapter.children.add(
      TocEntry(text: 'קטע $i', index: i, level: 3, parent: chapter),
    );
  }
  return [root];
}

TextBookLoaded _loaded(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: _content(),
  fontSize: 25,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: _toc(),
  removeNikud: false,
  visibleIndices: const [1],
  selectedIndex: 1,
  selectedIndices: const {1},
  searchText: '',
);

/// מה שהריחוף מציג בפועל.
class _HoverBox {
  _HoverBox(this.box, this.row, this.lines, this.exceeded, this.text);

  final Rect box;
  final Rect row;
  final int lines;
  final bool exceeded;
  final String text;
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<void> pumpTab(
    WidgetTester tester, {
    required Size window,
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'בראשית');
    final source = TextBookTab(
      book: book,
      index: 1,
      blocOverride: StubTextBookBloc(_loaded(book)),
    );
    addTearDown(source.dispose);
    final tabBloc = _LoadingTextBookBloc(
      TextBookInitial.named(book, 1, false, const []),
      _loaded(book),
    );
    final tab = CommentatorsTab(sourceTab: source, blocOverride: tabBloc);
    addTearDown(tab.dispose);
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byType(NavPanelToggleButton).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// מרחף על השורה שמתחילה ב-[rowStart] ומחזיר את תיבת הריחוף שנפתחה.
  Future<_HoverBox> hover(WidgetTester tester, String rowStart) async {
    final rows = find.textContaining(rowStart);
    if (rows.evaluate().isEmpty) {
      // העץ נבנה בעצלות וגולל אל הקטע הנבחר: גוללים למעלה עד השורה.
      final tree = find.ancestor(
        of: find.text('אחרון'),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(rows, -40, scrollable: tree.first);
    }
    final row = rows.first;
    await tester.ensureVisible(row);
    await tester.pump();
    final rowRect = tester.getRect(row);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(rowRect.center);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));

    // הפסקה של התיבה: הטקסט הארוך ביותר שמוצג ואינו בעץ עצמו.
    RenderParagraph? best;
    for (final element in find.byType(RichText).evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      final text = paragraph.text.toPlainText();
      if (text.length < 60) continue;
      if (best == null || paragraph.size.height > best.size.height) {
        best = paragraph;
      }
    }
    expect(best, isNotNull, reason: 'לא נפתחה תיבת ריחוף');
    final paragraph = best!;
    final lineHeight = paragraph.getFullHeightForCaret(
      const TextPosition(offset: 0),
    );
    final lines = (paragraph.size.height / lineHeight).round();

    // התיבה: מה שהריחוף מציג בהופעה ההדרגתית שלו (FadeTransition).
    var boxRect = Rect.zero;
    RenderObject? node = paragraph;
    while (node != null) {
      if (node is RenderAnimatedOpacity) {
        final box = node;
        boxRect = box.localToGlobal(Offset.zero) & box.size;
        break;
      }
      node = node.parent;
    }
    expect(boxRect, isNot(Rect.zero));
    return _HoverBox(
      boxRect,
      rowRect,
      lines,
      paragraph.didExceedMaxLines,
      paragraph.text.toPlainText(),
    );
  }

  void expectOnScreen(WidgetTester tester, _HoverBox hover) {
    final screen = Offset.zero & tester.view.physicalSize;
    expect(
      screen.contains(hover.box.topLeft) &&
          screen.contains(hover.box.bottomRight - const Offset(1, 1)),
      isTrue,
      reason: 'התיבה ${hover.box} יוצאת מהחלון $screen',
    );
    expect(
      hover.box.overlaps(hover.row),
      isFalse,
      reason: 'התיבה ${hover.box} מכסה את השורה ${hover.row}',
    );
  }

  for (final (window, scale) in [
    (const Size(1280, 800), 1.0),
    (const Size(1024, 700), 1.0),
    (const Size(800, 600), 1.0),
    (const Size(1024, 700), 1.6),
  ]) {
    final name = '${window.width.toInt()}x${window.height.toInt()} x$scale';

    testWidgets(
      'קטע של עשרות שורות קצרות: עד 16 שורות בתיבה, "…" בסוף, והתיבה בתוך החלון ($name, #7094)',
      (tester) async {
        await pumpTab(tester, window: window, textScale: scale);
        final box = await hover(tester, _seif(0));
        expect(box.text, startsWith(_seif(0)));
        expect(box.lines, lessThanOrEqualTo(16));
        expect(box.exceeded, isTrue);
        expectOnScreen(tester, box);
      },
    );

    testWidgets(
      'קטע ארוך ברצף: עד 16 שורות בתיבה, "…" בסוף, והתיבה בתוך החלון ($name, #7094)',
      (tester) async {
        await pumpTab(tester, window: window, textScale: scale);
        final box = await hover(tester, 'מילה מילה');
        expect(box.lines, lessThanOrEqualTo(16));
        expect(box.exceeded, isTrue);
        expectOnScreen(tester, box);
      },
    );
  }

  testWidgets('קטע קצר מוצג כולו, בלי חיתוך (#7094)', (tester) async {
    await pumpTab(tester, window: const Size(1024, 700));
    final row = find.text('קטע קצר');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    final shown = find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText() == 'קטע קצר\nוסופו',
    );
    expect(shown, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(shown);
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  testWidgets('קורא מסך מקבל את טקסט הקטע (#7094)', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpTab(tester, window: const Size(1024, 700));
    final row = find.text('קטע קצר');
    final node = tester.getSemantics(row);
    expect(node.tooltip, 'קטע קצר\nוסופו');
    semantics.dispose();
  });

  test('הטקסט לריחוף נחתך אחרי 1000 תווים (#7094)', () {
    final text = sectionFullText([_longText], 0, 0);
    expect(text.endsWith('…'), isTrue);
    expect(text.length, lessThanOrEqualTo(1001));
  });
}
