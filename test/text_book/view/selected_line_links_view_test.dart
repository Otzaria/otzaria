import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selected_line_links_view.dart';
import 'package:otzaria/text_display/models/text_display_layer.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';

import '../../test_helpers/link_anchor_marker_pattern.dart';
import '../../test_helpers/stub_settings_bloc.dart';

part 'selected_line_links_chips_cases.dart';
part 'selected_line_links_filtering_cases.dart';
part 'selected_line_links_keys_cases.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _keyTests();

  _chipRowTests();

  _filteringTests();
}

/// קבוצות הצ׳יפים לפי סדר התצוגה — סוגים ואז דורות. קבוצה
/// שאינה מוצגת נשמטת, ולכן האינדקס מתייחס לקבוצות הקיימות בפועל.
final Finder _chipRowFinder = find.byWidgetPredicate(
  (widget) =>
      widget.key == linkTypeChipsRowKey || widget.key == linkEraChipsRowKey,
);

int _chipRowCount(WidgetTester tester) =>
    tester.widgetList<Widget>(_chipRowFinder).length;

List<String> _rowLabelsAt(WidgetTester tester, int rowIndex) => tester
    .widgetList<Chip>(
      find.descendant(
        of: _chipRowFinder.at(rowIndex),
        matching: find.byType(Chip),
      ),
    )
    .map((chip) => ((chip.label as Text).data)!)
    .toList();

/// מזין את מטמון הדורות ידנית — בטסטים אין DB, ובלי זה כל הספרים ייפלו
/// ל-[CommentaryEra.other].
void _seedEras() {
  CommentaryService.clearEraCache();
  CommentaryService.seedEraCache(const {
    'בראשית': CommentaryEra.torahShebichtav,
    'חז"ל א': CommentaryEra.chazal,
    'ראשונים א': CommentaryEra.rishonim,
    'ראשונים ב': CommentaryEra.rishonim,
    'ראשונים ג': CommentaryEra.rishonim,
    'ראשונים ד': CommentaryEra.rishonim,
    'אחרונים א': CommentaryEra.acharonim,
    'זמננו א': CommentaryEra.modern,
    'רש"י על בבא בתרא': CommentaryEra.rishonim,
    'רשב"ם על בבא בתרא': CommentaryEra.rishonim,
    'קצות החושן על בבא בתרא': CommentaryEra.acharonim,
  });
}

Future<_RecordingTextBookBloc> _pumpView(
  WidgetTester tester, {
  required List<Link> links,
  List<Link>? visibleLinks,
  Set<String> selectedLinkTypes = const {},
  String bookTitle = 'ספר בדיקה',
  TextDisplayLayer? displayOverrides,
  bool settle = true,
}) async {
  final bloc = _RecordingTextBookBloc(
    _loadedState(
      links: links,
      visibleLinks: visibleLinks,
      selectedLinkTypes: selectedLinkTypes,
      bookTitle: bookTitle,
      displayOverrides: displayOverrides,
    ),
  );
  addTearDown(bloc.close);
  final settingsBloc = StubSettingsBloc(SettingsState.initial());
  addTearDown(settingsBloc.close);

  await tester.pumpWidget(
    MaterialApp(
      // האפליקציה כולה RTL (locale he_IL); בלי זה בדיקות מיקום היו נמדדות הפוך.
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: bloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: SelectedLineLinksView(
              openBookCallback: (_) {},
              fontSize: 18,
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return bloc;
}

Link _link({required String title, required String type}) {
  return Link(
    heRef: 'הפניה $title',
    index1: 1,
    path2: '/books/$title.txt',
    index2: 1,
    connectionType: type,
  );
}

TextBookLoaded _loadedState({
  List<Link> links = const [],
  List<Link>? visibleLinks,
  Set<String> selectedLinkTypes = const {},
  String bookTitle = 'ספר בדיקה',
  TextDisplayLayer? displayOverrides,
}) {
  return TextBookLoaded(
    book: TextBook(title: bookTitle),
    displayOverrides: displayOverrides,
    showLeftPane: false,
    content: const ['שורה א'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: links,
    visibleLinks: visibleLinks ?? links,
    selectedLinkTypes: selectedLinkTypes,
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _RecordingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  final List<TextBookEvent> receivedEvents = [];

  _RecordingTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) => receivedEvents.add(event));
  }

  void emitState(TextBookState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
