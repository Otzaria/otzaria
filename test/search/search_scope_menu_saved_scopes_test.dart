import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Library _buildLibrary() {
  final torah = Category(
    title: 'תורה',
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [],
    books: [TextBook(title: 'בראשית', categoryPath: '/תנ״ך/תורה')],
    parent: null,
  );
  final library = Library(categories: [torah]);
  torah.parent = library;
  return library;
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  TestWidgetsFlutterBinding.ensureInitialized();

  late Set<String> selection;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> pumpMenu(WidgetTester tester, Set<String> selected) async {
    final libraryBloc = _MockLibraryBloc();
    whenListen(
      libraryBloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: _buildLibrary()),
    );
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      await libraryBloc.close();
    });

    selection = selected;
    await tester.binding.setSurfaceSize(const Size(600, 900));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: BlocProvider<LibraryBloc>.value(
          value: libraryBloc,
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SearchScopeMenuButton(
                selected: selection,
                onChanged: (next) => setState(() => selection = next),
              ),
            ),
          ),
        ),
      ),
    );
    await openMenu(tester);
  }

  Finder rowOf(String label) => find
      .ancestor(
        of: find.descendant(
          of: find.byType(SuperListView),
          matching: find.text(label),
        ),
        matching: find.byType(InkWell),
      )
      .first;

  Future<void> reveal(WidgetTester tester, String name) async {
    await tester.scrollUntilVisible(
      find.descendant(
        of: find.byType(SuperListView),
        matching: find.text(name),
      ),
      100,
      scrollable: find
          .descendant(
            of: find.byType(SuperListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(rowOf(name).hitTestable(), findsOneWidget);
  }

  group('היקפים שמורים בתפריט ההיקף (issue #1083)', () {
    testWidgets('בלי צמצום — הסבר לשמירה בלי רשימת היקפים ריקה', (
      tester,
    ) async {
      await pumpMenu(tester, {'/'});

      expect(find.text('היקפים שמורים'), findsNothing);
      final save = find.text('שמור את הבחירה הנוכחית…');
      expect(save, findsOneWidget);
      expect(
        find.text('בחרו ספרים או מסנן כדי לשמור קבוצה בשם'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<InkWell>(
              find.ancestor(of: save, matching: find.byType(InkWell)).first,
            )
            .onTap,
        isNull,
      );
    });

    testWidgets('שמירת הבחירה הנוכחית בשם ומופעה כמסומנת', (tester) async {
      await pumpMenu(tester, {'/תנ״ך/תורה', '/era/ראשונים'});

      await tester.tap(find.text('שמור את הבחירה הנוכחית…'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(InputDialog),
          matching: find.byType(TextField),
        ),
        'המאגר שלי',
      );
      await tester.tap(find.text('שמור'));
      await tester.pumpAndSettle();

      final saved = SearchScopePreferences.loadSavedScopes();
      expect(saved.single.name, 'המאגר שלי');
      expect(saved.single.facets, {'/תנ״ך/תורה', '/era/ראשונים'});

      await openMenu(tester);
      await reveal(tester, 'המאגר שלי');
      final checkbox = tester.widget<Checkbox>(
        find.descendant(
          of: rowOf('המאגר שלי'),
          matching: find.byType(Checkbox),
        ),
      );
      expect(checkbox.value, isTrue);
    });

    testWidgets('לחיצה על היקף שמור מחילה אותו, ומחיקה מסירה', (tester) async {
      await SearchScopePreferences.addSavedScope('מאגר', {
        '/ראשונים',
        '/קבלה',
      });
      await pumpMenu(tester, {'/'});

      await reveal(tester, 'מאגר');
      await tester.tap(rowOf('מאגר'));
      await tester.pump();
      expect(selection, {'/ראשונים', '/קבלה'});

      await reveal(tester, 'מאגר');
      await tester.tap(
        find.descendant(of: rowOf('מאגר'), matching: find.byType(IconButton)),
      );
      await tester.pumpAndSettle();

      expect(SearchScopePreferences.loadSavedScopes(), isEmpty);
      expect(find.text('מאגר'), findsNothing);
      // המחיקה אינה משנה את הבחירה שכבר הוחלה.
      expect(selection, {'/ראשונים', '/קבלה'});
    });

    testWidgets('עדכון היקף שמור לפי הבחירה הנוכחית משאיר שם ומיקום '
        '(issue #3852)', (tester) async {
      await SearchScopePreferences.addSavedScope('מאגר', {'/ראשונים'});
      await SearchScopePreferences.addSavedScope('אחר', {'/קבלה'});
      await pumpMenu(tester, {'/ראשונים', '/אחרונים'});

      final update = find.byTooltip('עדכן לפי הבחירה הנוכחית');
      for (final name in ['מאגר', 'אחר']) {
        await reveal(tester, name);
        expect(
          find.descendant(of: rowOf(name), matching: update).hitTestable(),
          findsOneWidget,
        );
      }
      expect(update, findsNWidgets(2));
      await reveal(tester, 'מאגר');
      await tester.tap(
        find.descendant(of: rowOf('מאגר'), matching: update),
      );
      await tester.pumpAndSettle();

      final saved = SearchScopePreferences.loadSavedScopes();
      expect([for (final s in saved) s.name], ['מאגר', 'אחר']);
      expect(saved.first.facets, {'/ראשונים', '/אחרונים'});
      expect(saved.last.facets, {'/קבלה'});

      // אחרי העדכון ההיקף זהה לבחירה, ולכן אין עוד מה לעדכן בו.
      final checkbox = tester.widget<Checkbox>(
        find.descendant(of: rowOf('מאגר'), matching: find.byType(Checkbox)),
      );
      expect(checkbox.value, isTrue);
      await reveal(tester, 'אחר');
      expect(update, findsOneWidget);
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.byType(TextField).first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}
