import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

/// issue #8401: החזקת חץ בקורא (מפרשים מתחת לטקסט) מתחילה גלילה שלא נעצרת
/// כשה-KeyUp לא מגיע אל הקורא.
const _title = 'ספר חיצים';

final _content = <String>[
  for (var i = 0; i < 60; i++) 'פסקה$i ${List.filled(40, 'מילה$i').join(' ')}',
];

class _Reader {
  _Reader(this.bloc, this.tab, this.outside);

  final _TextBookBloc bloc;
  final TextBookTab tab;
  final FocusNode outside;

  ScrollPosition get position =>
      tab.lines.itemController.scrollController!.position;
}

Future<_Reader> _mount(WidgetTester tester) async {
  tester.view.physicalSize = const Size(620, 880);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final links = [
    for (var line = 1; line <= _content.length; line++) _Link(line),
  ];
  final bloc = _TextBookBloc(
    TextBookLoaded(
      book: TextBook(title: _title),
      showLeftPane: false,
      content: _content,
      fontSize: 25,
      showSplitView: false,
      showPageShapeView: false,
      activeCommentators: const ['רש"י'],
      commentatorGroups: const [
        CommentatorGroup(title: 'ראשונים', commentators: ['רש"י']),
      ],
      availableCommentators: const ['רש"י'],
      links: links,
      visibleLinks: const [],
      linksByLine: {
        for (final link in links) link.index1: [link],
      },
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: const [0],
      selectedIndex: null,
      searchText: '',
    ),
  );
  final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
  final settings = StubSettingsBloc(SettingsState.initial());
  final tab = TextBookTab(book: TextBook(title: _title), index: 0);
  final outside = FocusNode(debugLabel: 'outside');
  addTearDown(bloc.close);
  addTearDown(notes.close);
  addTearDown(settings.close);
  addTearDown(tab.dispose);
  addTearDown(outside.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('he', 'IL'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('he', 'IL')],
      home: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<SettingsBloc>.value(value: settings),
        ],
        child: Scaffold(
          body: Column(
            children: [
              // חלון או רכיב אחר שמקבל את המקשים כשהפוקוס אינו בקורא.
              Focus(focusNode: outside, child: const SizedBox(height: 10)),
              Expanded(
                child: CombinedView(
                  data: _content,
                  openBookCallback: (_) {},
                  openLeftPaneTab: (_, {searchText}) {},
                  textSize: 25,
                  showCommentaryAsExpansionTiles: true,
                  tab: tab,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Reader(bloc, tab, outside);
}

FocusNode _readerFocus(WidgetTester tester) => tester
    .widget<ProgressiveScroll>(find.byType(ProgressiveScroll).first)
    .focusNode!;

Future<void> _frames(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  testWidgets('חץ הפוך שה-KeyUp שלו הלך לרכיב אחר אינו מתחיל גלילה הפוכה '
      'אחרי שחרור החץ', (tester) async {
    final reader = await _mount(tester);
    // ↑ נלחץ כשהפוקוס מחוץ לקורא, וה-KeyUp שלו לא מגיע (החלון איבד פוקוס).
    reader.outside.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    _readerFocus(tester).requestFocus();
    await tester.pumpAndSettle();
    reader.position.jumpTo(reader.position.maxScrollExtent / 2);
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await _frames(tester, 20);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await _frames(tester, 10);
    final released = reader.position.pixels;
    await _frames(tester, 60);

    expect(reader.position.pixels, released);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
  });

  testWidgets('לחיצה על מפרש מתחת לטקסט בזמן החזקת חץ: השחרור עוצר את '
      'הגלילה', (tester) async {
    final reader = await _mount(tester);
    // הקטע נבחר והכרטיס של המפרשים נפתח מתחתיו.
    reader.bloc.emitForTest(
      (reader.bloc.state as TextBookLoaded).copyWith(
        selectedIndex: 1,
        selectedIndices: {1},
        linkSelectionRequestId: 1,
      ),
    );
    await tester.pump(const Duration(milliseconds: 301));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('commentary_card_1')), findsOneWidget);
    final inner = find.descendant(
      of: find.byKey(const ValueKey('commentary_card_1')),
      matching: find.byType(ProgressiveScroll),
    );
    expect(inner, findsOneWidget);
    final outer = _readerFocus(tester);
    outer.requestFocus();
    await tester.pumpAndSettle();
    final start = reader.position.pixels;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await _frames(tester, 20);
    expect(reader.position.pixels, greaterThan(start));
    // לחיצה בעכבר על המפרש שבכרטיס מעבירה אליו את הפוקוס.
    await tester.tapAt(
      tester.getCenter(inner),
      kind: PointerDeviceKind.mouse,
    );
    await _frames(tester, 3);
    expect(tester.widget<ProgressiveScroll>(inner).focusNode!.hasFocus, isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await _frames(tester, 10);
    final released = reader.position.pixels;
    await _frames(tester, 60);

    expect(reader.position.pixels, released);
  });
}

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState) {
    on<UpdateSelectedIndex>(
      (event, emit) => emit(
        (state as TextBookLoaded).copyWith(
          selectedIndex: event.index,
          clearSelectedIndex: event.index == null,
          selectedIndices: {?event.index},
          clearSelectedIndices: event.index == null,
        ),
      ),
    );
    on<TextBookEvent>((event, emit) {});
  }

  void emitForTest(TextBookState state) => emit(state);

  @override
  late final TextBookRepository repository = _TextBookRepository();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextBookRepository implements TextBookRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Link extends Link {
  _Link(int line)
    : super(
        heRef: 'רש"י $line',
        index1: line,
        path2: 'רש"י',
        index2: line,
        connectionType: 'commentary',
      );

  static final String _text = 'מפרש לדוגמה ${'מילה ' * 400}';

  @override
  Future<String> get content => Future.value(_text);
  @override
  String? get loadedContent => _text;
  @override
  Future<String> get displayReference => Future.value(heRef);
}
