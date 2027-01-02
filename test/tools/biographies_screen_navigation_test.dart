import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tools/biographies/biographies_screen.dart';
import 'package:otzaria/tools/biographies/models/biographies_bundle.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:otzaria/tools/biographies/widgets/biography_card.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';

import '../test_helpers/stub_settings_bloc.dart';

class _FakeRepository extends BiographiesRepository {
  @override
  Future<BiographiesBundle> loadBundle() async => pending ?? bundle;

  Future<BiographiesBundle>? pending;

  BiographiesBundle bundle = const BiographiesBundle(
    eras: [
      BiographyEra('tannaim', 'תנאים'),
      BiographyEra('rishonim', 'ראשונים'),
    ],
    entries: [
      Biography(
        id: 'a',
        name: 'רבי עקיבא',
        era: 'tannaim',
        summary: 'מגדולי התנאים.',
        students: [RelatedPerson(name: 'רבי מאיר', ref: 'm')],
      ),
      Biography(
        id: 'm',
        name: 'רבי מאיר',
        era: 'tannaim',
        summary: 'תלמיד רבי עקיבא.',
        teachers: [RelatedPerson(name: 'רבי עקיבא', ref: 'a')],
      ),
      Biography(id: 'r', name: 'רש"י', era: 'rishonim', summary: 'פרשן.'),
    ],
  );
}

/// רשימת ערכים שסופרת קריאות לפי אינדקס: כל כרטיס שנבנה קורא את הערך שלו.
class _CountingEntries extends ListBase<Biography> {
  _CountingEntries(this._inner);

  final List<Biography> _inner;
  int reads = 0;

  @override
  int get length => _inner.length;

  @override
  set length(int value) => throw UnsupportedError('read only');

  @override
  Biography operator [](int index) {
    reads++;
    return _inner[index];
  }

  @override
  void operator []=(int index, Biography value) =>
      throw UnsupportedError('read only');
}

class _LargeRepository extends BiographiesRepository {
  _LargeRepository(this.entries);

  final _CountingEntries entries;

  @override
  Future<BiographiesBundle> loadBundle() async => BiographiesBundle(
    eras: const [BiographyEra('rishonim', 'ראשונים')],
    entries: entries,
  );
}

List<String> _shownIds(WidgetTester tester) => tester
    .widgetList<BiographyCard>(find.byType(BiographyCard))
    .map((card) => card.biography.id)
    .toList();

Finder _card(String id) => find.byWidgetPredicate(
  (w) => w is BiographyCard && w.biography.id == id,
);

String _fieldText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

void main() {
  Future<void> pumpScreen(
    WidgetTester tester, {
    BiographiesRepository? repository,
    ToolQueryInbox? queryInbox,
    SettingsState? settingsState,
  }) async {
    final bloc = StubSettingsBloc(settingsState);
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: bloc,
          child: Scaffold(
            body: BiographiesScreen(
              repository: repository ?? _FakeRepository(),
              queryInbox: queryInbox,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('opens queued entry IDs and replaces the previous entry', (
    tester,
  ) async {
    final inbox = ToolQueryInbox()..post(const ToolQuery.biography('m'));
    addTearDown(inbox.dispose);
    await pumpScreen(tester, queryInbox: inbox);
    expect(_shownIds(tester), ['m']);

    inbox.post(const ToolQuery.biography('r'));
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['r']);
    inbox.post(const ToolQuery.biography('missing'));
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['r']);

    await tester.tap(find.text('חזרה לרשימה'));
    await tester.pumpAndSettle();
    expect(_shownIds(tester), unorderedEquals(['a', 'm', 'r']));
  });

  testWidgets('refreshes open cards without losing the active search', (
    tester,
  ) async {
    final repo = _FakeRepository();
    final inbox = ToolQueryInbox();
    addTearDown(inbox.dispose);
    await pumpScreen(tester, repository: repo, queryInbox: inbox);
    await tester.enterText(find.byType(TextField), 'רבי');
    await tester.pumpAndSettle();
    inbox.post(const ToolQuery.biography('a'));
    await tester.pumpAndSettle();

    repo.bundle = const BiographiesBundle(
      eras: [BiographyEra('tannaim', 'תנאים')],
      entries: [
        Biography(id: 'a', name: 'רבי עקיבא המעודכן', era: 'tannaim'),
        Biography(id: 'b', name: 'רבי יהודה', era: 'tannaim'),
      ],
    );
    repo.invalidateBundle();
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['a']);
    expect(
      tester.widget<BiographyCard>(_card('a')).biography.name,
      'רבי עקיבא המעודכן',
    );

    repo.bundle = const BiographiesBundle(
      eras: [BiographyEra('tannaim', 'תנאים')],
      entries: [Biography(id: 'b', name: 'רבי יהודה', era: 'tannaim')],
    );
    repo.invalidateBundle();
    await tester.pumpAndSettle();
    expect(_fieldText(tester), 'רבי');
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    expect(_shownIds(tester), ['b']);
    expect(find.text('חזרה לרשימה'), findsNothing);
  });

  testWidgets('waits for a refreshed bundle before opening a queued ID', (
    tester,
  ) async {
    final repo = _FakeRepository();
    final inbox = ToolQueryInbox();
    addTearDown(inbox.dispose);
    await pumpScreen(tester, repository: repo, queryInbox: inbox);

    final next = Completer<BiographiesBundle>();
    repo.pending = next.future;
    repo.invalidateBundle();
    inbox.post(const ToolQuery.biography('new'));
    await tester.pump();
    expect(_card('a'), findsOneWidget);

    next.complete(
      const BiographiesBundle(
        eras: [],
        entries: [Biography(id: 'new', name: 'רבי יהודה')],
      ),
    );
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['new']);
    expect(find.text('חזרה לרשימה'), findsOneWidget);
  });

  testWidgets('a link opens the entry without touching the search', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.enterText(find.byType(TextField), 'רבי');
    await tester.pumpAndSettle();
    expect(_shownIds(tester), unorderedEquals(['a', 'm']));

    // Expand רבי עקיבא and follow the link to his student.
    await tester.tap(
      find.descendant(of: _card('a'), matching: find.text('הצג עוד')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: _card('a'), matching: find.text('רבי מאיר')),
    );
    await tester.pumpAndSettle();

    expect(_fieldText(tester), 'רבי');
    expect(_shownIds(tester), ['m']);
    expect(find.text('חזרה לרשימה'), findsOneWidget);

    // From the student back to his teacher, then two steps back.
    await tester.tap(
      find.descendant(of: _card('m'), matching: find.text('רבי עקיבא')),
    );
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['a']);
    expect(find.text('חזרה אל רבי מאיר'), findsOneWidget);

    await tester.tap(find.text('חזרה אל רבי מאיר'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('חזרה לרשימה'));
    await tester.pumpAndSettle();

    expect(_fieldText(tester), 'רבי');
    expect(_shownIds(tester), unorderedEquals(['a', 'm']));
  });

  testWidgets('Enter על קישור עובר לערך שנפתח, והרשימה המוסתרת מחוץ ל-Tab', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(
      find.descendant(of: _card('a'), matching: find.text('הצג עוד')),
    );
    await tester.pumpAndSettle();
    final link = Focus.of(
      tester.element(
        find.descendant(of: _card('a'), matching: find.text('רבי מאיר')),
      ),
    )..requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['m']);
    expect(
      Focus.of(tester.element(find.text('חזרה לרשימה'))).hasPrimaryFocus,
      isTrue,
    );

    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        focused.findAncestorWidgetOfExactType<Offstage>()?.offstage ?? false,
        isFalse,
        reason: 'Tab מספר ${i + 1} נחת ברשימה המוסתרת',
      );
    }

    Focus.of(tester.element(find.text('חזרה לרשימה'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('חזרה לרשימה'), findsNothing);
    expect(link.hasPrimaryFocus, isTrue);
  });

  testWidgets('no results under a search and an era offers to reset', (
    tester,
  ) async {
    await pumpScreen(tester);
    await tester.tap(find.text('ראשונים'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'רבי');
    await tester.pumpAndSettle();

    expect(_shownIds(tester), isEmpty);
    expect(
      find.text('אין ערכים שמתאימים לחיפוש "רבי" בתקופת "ראשונים".'),
      findsOneWidget,
    );

    await tester.tap(find.text('חיפוש בכל התקופות'));
    await tester.pumpAndSettle();
    expect(_shownIds(tester), unorderedEquals(['a', 'm']));
    expect(_fieldText(tester), 'רבי');

    await tester.enterText(find.byType(TextField), 'זזז');
    await tester.pumpAndSettle();
    await tester.tap(find.text('ניקוי החיפוש'));
    await tester.pumpAndSettle();
    expect(_fieldText(tester), isEmpty);
    expect(_shownIds(tester), ['a', 'm', 'r']);
  });

  testWidgets('חיפוש ללא גרשיים נשאר מוגבל לתקופה שנבחרה', (tester) async {
    await pumpScreen(tester);
    await tester.enterText(find.byType(TextField), 'רשי');
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['r']);

    await tester.tap(find.text('תנאים'));
    await tester.pumpAndSettle();
    expect(_shownIds(tester), isEmpty);

    await tester.tap(find.text('חיפוש בכל התקופות'));
    await tester.pumpAndSettle();
    expect(_shownIds(tester), ['r']);
    expect(_fieldText(tester), 'רשי');
  });

  testWidgets('גרירת פס הגלילה לסוף רשימה ארוכה בונה רק את כרטיסי היעד', (
    tester,
  ) async {
    final entries = _CountingEntries([
      for (var i = 0; i < 3000; i++)
        Biography(
          id: 'b$i',
          name: 'רב $i',
          era: 'rishonim',
          summary: 'ערך מספר $i.',
        ),
    ]);
    await pumpScreen(tester, repository: _LargeRepository(entries));
    entries.reads = 0;

    // פיקסל גרירה מזיז עד רבע מסך (#5594), ולכן הגרירה ארוכה מהמסילה.
    await tester.drag(
      find.byKey(ScrollablePositionedListScrollbar.thumbKey),
      const Offset(0, 6000),
    );
    await tester.pumpAndSettle();

    expect(_shownIds(tester), contains('b2999'));
    // ListView בונה בקפיצה כזו כל כרטיס שבדרך: אלפי קריאות.
    expect(entries.reads, lessThan(200));
  });

  testWidgets(
    'קיצור מקש בודד לחיפוש בחלון אינו בולע הקלדה בשדה החיפוש של הביוגרפיות',
    (tester) async {
      final bloc = StubSettingsBloc(
        SettingsState.initial().copyWith(
          shortcuts: const {ShortcutValidator.currentWindowSearchKey: 't'},
        ),
      );
      addTearDown(bloc.close);

      var reachedParentFocus = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Focus(
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.physicalKey == PhysicalKeyboardKey.keyT) {
                reachedParentFocus = true;
              }
              return KeyEventResult.ignored;
            },
            child: BlocProvider<SettingsBloc>.value(
              value: bloc,
              child: Scaffold(
                body: BiographiesScreen(repository: _FakeRepository()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(TextField));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.pump();
      expect(reachedParentFocus, isTrue);

      final shortcuts = tester.widget<CallbackShortcuts>(
        find.byType(CallbackShortcuts),
      );
      final hebrewTEvent = const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyT,
        logicalKey: LogicalKeyboardKey(0x2000000d0),
        character: 'א',
        timeStamp: Duration.zero,
      );
      for (final activator in shortcuts.bindings.keys) {
        expect(
          activator.accepts(hebrewTEvent, HardwareKeyboard.instance),
          isFalse,
        );
      }

      await tester.enterText(find.byType(TextField), 'א');
      await tester.pumpAndSettle();
      expect(_fieldText(tester), 'א');
    },
  );
}
