import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_scope_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart';

import '../test_helpers/memory_cache_provider.dart';

/// issue #6944 — אחרי הקלדת סינון בתפריט היקף החיפוש אפשר היה לסמן רק
/// תוצאה אחת בכל פעם. כמו "כל הספרים" שבלי סינון, יש תיבה שמסמנת את כל
/// התוצאות המתאימות.
class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

const _halacha = '/הלכה';
const _tanach = '/תנ״ך';

final _shulchanAruch = TextBook(
  title: 'ביאור הגר"א על שלחן ערוך',
  categoryPath: _halacha,
);
final _mishlei = TextBook(title: 'ביאור הגר"א על משלי', categoryPath: _tanach);
final _other = TextBook(title: 'משנה ברורה', categoryPath: _halacha);
final _plainMishlei = TextBook(title: 'משלי', categoryPath: _tanach);

Library _library() {
  Category category(String title, List<Book> books) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [],
    books: books,
    parent: null,
  );
  final halacha = category('הלכה', [_shulchanAruch, _other]);
  final tanach = category('תנ״ך', [_mishlei, _plainMishlei]);
  final library = Library(categories: [halacha, tanach]);
  halacha.parent = library;
  tanach.parent = library;
  return library;
}

final _gra = {
  FacetHelper.buildBookFacet(_halacha, _shulchanAruch),
  FacetHelper.buildBookFacet(_tanach, _mishlei),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late Set<String> selection;

  Future<void> pumpFiltered(WidgetTester tester, Set<String> selected) async {
    final bloc = _LibraryBloc();
    whenListen(
      bloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: _library()),
    );
    addTearDown(bloc.close);
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    selection = Set.of(selected);
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: BlocProvider<LibraryBloc>.value(
            value: bloc,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 480,
                  child: StatefulBuilder(
                    builder: (context, setState) => SearchScopeMenuButton(
                      selected: selection,
                      onChanged: (next) => setState(() => selection = next),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'הגר"א');
    await tester.pumpAndSettle();
  }

  Finder listText(String text) => find.descendant(
    of: find.byType(SuperListView),
    matching: find.text(text),
  );

  bool? selectAllState(WidgetTester tester) => tester
      .widget<Checkbox>(
        find.descendant(
          of: find.ancestor(
            of: listText('סמן הכל'),
            matching: find.byType(InkWell),
          ),
          matching: find.byType(Checkbox),
        ),
      )
      .value;

  testWidgets('סמן הכל מסמן את כל התוצאות של הסינון, ושוב מבטל', (
    tester,
  ) async {
    await pumpFiltered(tester, {});
    expect(listText(_shulchanAruch.title), findsOneWidget);
    expect(listText(_mishlei.title), findsOneWidget);
    expect(listText('משנה ברורה'), findsNothing);
    expect(selectAllState(tester), isFalse);

    await tester.tap(listText('סמן הכל'));
    await tester.pumpAndSettle();
    expect(selection, _gra);
    expect(selectAllState(tester), isTrue);

    await tester.tap(listText('סמן הכל'));
    await tester.pumpAndSettle();
    expect(selection, isEmpty);
  });

  testWidgets('חלק מהתוצאות מסומן: מצב ביניים, ולחיצה משלימה את השאר', (
    tester,
  ) async {
    final first = FacetHelper.buildBookFacet(_halacha, _shulchanAruch);
    await pumpFiltered(tester, {first, '/era/אחרונים'});
    expect(selectAllState(tester), isNull);

    await tester.tap(listText('סמן הכל'));
    await tester.pumpAndSettle();
    expect(selection, {..._gra, '/era/אחרונים'});
  });

  testWidgets('ביטול בתוך "כל הספרים" משאיר את שאר הספרייה', (tester) async {
    await pumpFiltered(tester, {'/'});
    expect(selectAllState(tester), isTrue);

    await tester.tap(listText('סמן הכל'));
    await tester.pumpAndSettle();
    expect(selection, {
      FacetHelper.buildBookFacet(_halacha, _other),
      FacetHelper.buildBookFacet(_tanach, _plainMishlei),
    });
  });
}
