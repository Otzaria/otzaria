// "עבור למפרש" מרשימת הסינון במצב "מפרשים מתחת" (#8126): הכפתור פעיל לכל מה
// שהכרטיס שמתחת לפסקה מציג — כולל הערות וקטע של כותרת — ומסביר כשלא נבחרה פסקה.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/commentators_list_screen.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _later = 'מפרש בהמשך הפרק';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> pump(WidgetTester tester, TextBookLoaded state) async {
    final textBookBloc = StubTextBookBloc(state);
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    addTearDown(textBookBloc.close);
    addTearDown(settingsBloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CommentatorsListView(onJumpToCommentator: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  IconButton button(WidgetTester tester, String tooltip) => tester.widget(
    find.ancestor(
      of: find.byTooltip(tooltip),
      matching: find.byType(IconButton),
    ),
  );

  testWidgets('כותרת נבחרת: מפרש שיש לו קטע בהמשך הפרק פעיל', (tester) async {
    await pump(tester, _state(selectedIndex: 0));

    expect(button(tester, 'עבור ל$_later').onPressed, isNotNull);
  });

  testWidgets('הערות על הפסקה הנבחרת: הכפתור של "הערות" פעיל', (tester) async {
    await pump(tester, _state(selectedIndex: 1));

    expect(
      button(tester, 'עבור ל$kNotesCommentatorTitle').onPressed,
      isNotNull,
    );
    expect(
      button(tester, 'אין ל$_later קטע בפסקה זו').onPressed,
      isNull,
    );
  });

  testWidgets('בלי פסקה נבחרת: מושבת עם ההסבר הנכון', (tester) async {
    await pump(tester, _state(selectedIndex: null));

    const reason = 'יש לבחור פסקה כדי לעבור למפרש';
    expect(find.byTooltip(reason), findsNWidgets(2));
    expect(find.byTooltip('אין ל$_later קטע בפסקה זו'), findsNothing);
    final buttons = tester.widgetList<IconButton>(
      find.ancestor(
        of: find.byTooltip(reason),
        matching: find.byType(IconButton),
      ),
    );
    expect(buttons.map((b) => b.onPressed), everyElement(isNull));
  });
}

TextBookLoaded _state({required int? selectedIndex}) {
  final link = Link(
    heRef: 'פרק א, ב',
    index1: 3,
    path2: '$_later.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
  );
  final notes = (BookNotesBuilder()..add(1, 0, '*', 'הערה')).build();
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['<h2>פרק א</h2>', 'שורה א', 'שורה ב'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [_later, kNotesCommentatorTitle],
    commentatorGroups: const [
      CommentatorGroup(
        title: 'שאר מפרשים',
        commentators: [_later, kNotesCommentatorTitle],
      ),
    ],
    availableCommentators: const [_later, kNotesCommentatorTitle],
    links: [link],
    visibleLinks: const [],
    linksByLine: {
      3: [link],
    },
    bookNotes: notes,
    tableOfContents: [TocEntry(text: 'פרק א', index: 0, level: 2)],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: selectedIndex,
    searchText: '',
  );
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
