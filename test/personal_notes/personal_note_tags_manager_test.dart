import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/view/personal_notes_screen.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_date_picker_panel.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/memory_personal_notes_search.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _StubCalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _StubCalendarCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends PersonalNotesRepository {
  _Repository(this.notes);
  final List<PersonalNote> notes;

  @override
  MemoryPersonalNotesSearch createSearch() =>
      MemoryPersonalNotesSearch(() => notes);

  @override
  Future<List<BookNotesInfo>> listBooksWithNotes() async => [
    for (final book in notes.map((note) => note.bookId).toSet())
      BookNotesInfo(
        bookId: book,
        noteCount: notes.where((note) => note.bookId == book).length,
        lastUpdated: DateTime.now(),
      ),
  ];

  @override
  Future<List<PersonalNote>> loadNotes(
    String bookId, {
    int? categoryId,
  }) async => notes.where((note) => note.bookId == bookId).toList();

  @override
  Future<List<PersonalNote>> loadStoredNotes(String bookId) =>
      loadNotes(bookId);

  @override
  Future<PersonalNote> persistNote({
    required String bookId,
    required String noteId,
    required String content,
    required String contentPlain,
    required PersonalNoteContentFormat contentFormat,
    List<String>? tags,
    PersonalNote? originalNote,
    int? categoryId,
  }) async {
    final index = notes.indexWhere((note) => note.id == noteId);
    final updated = notes[index].copyWith(
      content: content,
      contentPlain: contentPlain,
      contentFormat: contentFormat,
      tags: tags,
    );
    notes[index] = updated;
    PersonalNotesChanges.notify(bookId);
    return updated;
  }
}

PersonalNote _note(
  String id, {
  String bookId = PersonalNote.generalBookId,
  List<String> tags = const [],
  DateTime? updated,
}) => PersonalNote(
  id: id,
  bookId: bookId,
  lineNumber: bookId == PersonalNote.generalBookId ? null : 1,
  lastKnownLineNumber: null,
  status: bookId == PersonalNote.generalBookId
      ? PersonalNoteStatus.book
      : PersonalNoteStatus.located,
  content: 'תוכן $id',
  contentPlain: 'תוכן $id',
  contentFormat: PersonalNoteContentFormat.plain,
  tags: tags,
  createdAt: DateTime(2026),
  updatedAt: updated ?? DateTime.now(),
);

Future<void> _mount(
  WidgetTester tester,
  _Repository repository, {
  double width = 1400,
  CalendarType? calendarType,
}) async {
  tester.view.physicalSize = Size(width, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final settingsRepository = SettingsRepository();
  final settings = SettingsBloc(repository: settingsRepository);
  final library = _LibraryBloc();
  whenListen(
    library,
    const Stream<LibraryState>.empty(),
    initialState: LibraryState(
      library: Library(categories: []),
      isLoading: false,
    ),
  );
  final calendar = calendarType == null
      ? null
      : _StubCalendarCubit(
          CalendarState.initial().copyWith(calendarType: calendarType),
        );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    await settings.close();
    await library.close();
    await calendar?.close();
  });
  await tester.pumpWidget(
    RepositoryProvider<SettingsRepository>.value(
      value: settingsRepository,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<LibraryBloc>.value(value: library),
          if (calendar != null)
            BlocProvider<CalendarCubit>.value(value: calendar),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.3)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: Scaffold(
            body: PersonalNotesManagerScreen(repository: repository),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _visible(WidgetTester tester) => tester
    .widgetList<PersonalNoteContentView>(find.byType(PersonalNoteContentView))
    .map((view) => view.note.id)
    .toList();

Future<void> _selectTag(WidgetTester tester, String tag) async {
  if (find.byTooltip('סנן לפי תגית').evaluate().isNotEmpty) {
    await tester.tap(find.byTooltip('סנן לפי תגית'));
  } else {
    await tester.tap(find.byTooltip('עוד פעולות'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('סנן לפי תגית'));
  }
  await tester.pumpAndSettle();
  await tester.tap(find.text(tag).last);
  await tester.pumpAndSettle();
}

Future<void> _filterByToday(WidgetTester tester) async {
  await tester.tap(find.byTooltip('סנן לפי תאריך'));
  await tester.pumpAndSettle();
}

Future<void> _confirmRange(WidgetTester tester) async {
  await tester.tap(find.text('הבא'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('סנן'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('סינון לפי תאריך לפי סוג הלוח (#6822)', () {
    testWidgets('ברירת מחדל: בורר עברי ובאנר משולב', (tester) async {
      await _mount(tester, _Repository([_note('a')]));
      await _filterByToday(tester);

      expect(find.byType(DatePickerDialog), findsNothing);
      expect(
        tester
            .widget<CalendarDatePickerPanel>(
              find.byType(CalendarDatePickerPanel),
            )
            .showHebrew,
        isTrue,
      );
      await _confirmRange(tester);

      final t = DateTime.now();
      expect(
        find.textContaining(getHebrewDateFormattedAsString(t)),
        findsWidgets,
      );
      expect(
        find.textContaining('(${t.day}/${t.month}/${t.year})'),
        findsWidgets,
      );
    });

    testWidgets('לוח לועזי: בורר לועזי ובאנר לועזי', (tester) async {
      await _mount(
        tester,
        _Repository([_note('a')]),
        calendarType: CalendarType.gregorian,
      );
      await _filterByToday(tester);

      expect(
        tester
            .widget<CalendarDatePickerPanel>(
              find.byType(CalendarDatePickerPanel),
            )
            .showHebrew,
        isFalse,
      );
      await _confirmRange(tester);

      final t = DateTime.now();
      expect(
        find.textContaining(
          'מציג הערות מ-${t.day}/${t.month}/${t.year} עד ${t.day}/${t.month}/${t.year}',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets(
    'תגית משתלבת עם סינון ספר, תאריך וטקסט; ניקוי שומר את יתר המסננים',
    (tester) async {
      final now = DateTime.now();
      final repository = _Repository([
        _note('today-topic', tags: ['Topic', 'הלכה']),
        _note('today-other', tags: ['אגדה']),
        _note(
          'older-topic',
          tags: ['topic'],
          updated: DateTime(now.year, now.month, now.day - 1),
        ),
        _note('book-topic', bookId: 'ספר א', tags: ['  TOPIC  ']),
      ]);
      await _mount(tester, repository);
      final popup = tester.widget<AppPopupMenuButton<String>>(
        find.byWidgetPredicate(
          (widget) =>
              widget is AppPopupMenuButton<String> &&
              widget.tooltip == 'סנן לפי תגית',
        ),
      );
      expect(
        popup.entries!
            .where((entry) => entry.value != '')
            .map((entry) => entry.label),
        containsAll(['Topic', 'הלכה', 'אגדה']),
      );
      expect(
        popup.entries!.where(
          (entry) => personalNoteTagKey(entry.value) == 'topic',
        ),
        hasLength(1),
      );

      await _selectTag(tester, 'Topic');
      expect(
        _visible(tester),
        unorderedEquals(['today-topic', 'older-topic', 'book-topic']),
      );
      await tester.tap(find.widgetWithText(NavTreeTile, 'הערות כלליות'));
      await tester.pumpAndSettle();
      expect(_visible(tester), unorderedEquals(['today-topic', 'older-topic']));

      await tester.tap(find.byTooltip('סנן לפי תאריך'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('הבא'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('סנן'));
      await tester.pumpAndSettle();
      expect(_visible(tester), ['today-topic']);

      final search = find.descendant(
        of: find.byType(OtzariaSearchField),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'אינו מופיע');
      await tester.pumpAndSettle();
      expect(_visible(tester), isEmpty);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('נקה סינון תגית'));
      await tester.pumpAndSettle();
      expect(_visible(tester), unorderedEquals(['today-topic', 'today-other']));
      await tester.tap(find.byTooltip('נקה סינון תאריך'));
      await tester.pumpAndSettle();
      expect(
        _visible(tester),
        unorderedEquals(['today-topic', 'today-other', 'older-topic']),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'עריכה דרך המנהל מסירה תגית ומרעננת מסנן פעיל שנשאר ניתן לניקוי',
    (tester) async {
      final repository = _Repository([
        _note('one', tags: ['הלכה', 'לימוד']),
      ]);
      await _mount(tester, repository);
      await _selectTag(tester, 'הלכה');
      await tester.tap(find.byTooltip('עריכה'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('תגיות'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PersonalNoteEditorBody>(find.byType(PersonalNoteEditorBody))
            .controller
            .buildResult()
            .tags,
        ['הלכה', 'לימוד'],
      );
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(InputChip, 'הלכה'),
          matching: find.byTooltip('הסר תגית'),
        ),
      );
      await tester.tap(find.widgetWithText(ActionButton, 'שמור'));
      await tester.pumpAndSettle();
      expect(repository.notes.single.tags, ['לימוד']);
      expect(repository.notes.single.content, 'תוכן one');
      expect(_visible(tester), isEmpty);
      expect(find.byTooltip('נקה סינון תגית'), findsOneWidget);
      await tester.tap(find.byTooltip('נקה סינון תגית'));
      await tester.pumpAndSettle();
      expect(_visible(tester), ['one']);
      await tester.tap(find.byTooltip('עריכה'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PersonalNoteEditorBody>(find.byType(PersonalNoteEditorBody))
            .controller
            .buildResult()
            .tags,
        ['לימוד'],
      );
    },
  );

  testWidgets('חלון צר מאפשר בחירת תגית ארוכה בלי overflow', (tester) async {
    final tag = List.filled(30, 'תגית ארוכה').join(' ');
    await _mount(
      tester,
      _Repository([
        _note('long', tags: [tag, 'הלכה']),
      ]),
      width: 360,
    );
    if (tester
        .widget<NavPanelToggleButton>(find.byType(NavPanelToggleButton))
        .isOpen) {
      await tester.tap(find.byType(NavPanelToggleButton));
      await tester.pumpAndSettle();
    }
    expect(find.byTooltip('עוד פעולות').hitTestable(), findsOneWidget);
    await _selectTag(tester, tag);
    expect(_visible(tester), ['long']);
    expect(find.byTooltip('נקה סינון תגית').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
