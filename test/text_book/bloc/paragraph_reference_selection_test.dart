import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';

import '../../test_helpers/memory_cache_provider.dart';

final _book = TextBook(title: 'ספר הפניות');

Link _link(
  int line,
  String title, {
  String type = LinkTypes.reference,
  int? endLine,
  int? start,
  int? end,
}) => Link(
  heRef: '$title א',
  index1: line,
  index1End: endLine,
  path2: '$title.txt',
  index2: 1,
  connectionType: type,
  start: start,
  end: end,
);

TextBookBloc _bloc({int? pendingLine}) => TextBookBloc(
  repository: TextBookRepository(fileSystem: FileSystemData.instance),
  initialState: TextBookInitial.named(_book, 0, false, const []),
  linkSelectedLine: pendingLine,
);

TextBookLoaded _loaded(List<Link> links, {bool pageShape = false}) =>
    TextBookLoaded(
      book: _book,
      content: const ['ראשונה', 'שנייה', 'אחרונה', 'מחוץ לפסקה'],
      fontSize: 18,
      showLeftPane: false,
      showSplitView: false,
      showPageShapeView: pageShape,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: links,
      visibleLinks: const [],
      linksByLine: buildLinksByLineMap(links),
      tableOfContents: const [],
      removeNikud: false,
      visibleIndices: const [0],
      selectedIndex: 0,
      selectedIndices: const {0},
      searchText: '',
      continuousReadingMode: true,
      searchResultNavigation: (line: 0, requestId: 1),
    );

Matcher _selected(Set<int> lines, List<Link> references) =>
    isA<TextBookLoaded>()
        .having((state) => state.selectedIndices, 'שורות מקור', lines)
        .having((state) => state.visibleLinks, 'הפניות', references)
        .having((state) => state.searchResultNavigation, 'יעד חיפוש', isNull);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  final last = _link(3, 'יעד אחרון');
  for (final pageShape in [false, true]) {
    blocTest<TextBookBloc, TextBookState>(
      'הפניה בשורה האחרונה נפתחת גם כשמדווחת רק השורה הראשונה, צורת הדף=$pageShape',
      build: _bloc,
      seed: () => _loaded([last], pageShape: pageShape),
      act: (bloc) => bloc.add(SelectParagraphLinks([0, 1, 2])),
      expect: () => [
        _selected({2}, [last]),
      ],
    );
  }

  final first = _link(1, 'א יעד ראשון');
  final finalReference = _link(3, 'ב יעד אחרון');
  final excluded = [
    _link(2, 'פירוש', type: LinkTypes.commentary),
    _link(2, 'תרגום', type: 'targum'),
    _link(2, 'מדרש', type: LinkTypes.midrash),
    _link(2, 'קישור מוטבע בתחילה', start: 0),
    _link(2, 'קישור מוטבע בסיום', end: 3),
    _link(4, 'מחוץ לפסקה'),
  ];
  blocTest<TextBookBloc, TextBookState>(
    'בחירה אחת מאחדת את ההפניות ומחריגה מפרשים וקישורים מוטבעים',
    build: _bloc,
    seed: () => _loaded([first, finalReference, ...excluded]),
    act: (bloc) => bloc.add(SelectParagraphLinks([0, 1, 2])),
    expect: () => [
      _selected({0, 2}, [first, finalReference]),
    ],
  );

  final range = _link(2, 'יעד טווח', endLine: 3);
  blocTest<TextBookBloc, TextBookState>(
    'הפניה על פני כמה שורות נפתחת פעם אחת',
    build: _bloc,
    seed: () => _loaded([range]),
    act: (bloc) => bloc.add(SelectParagraphLinks([0, 1, 2])),
    expect: () => [
      _selected({1, 2}, [range]),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'גבולות שורות לא תקינים אינם נכנסים לבחירה',
    build: _bloc,
    seed: () => _loaded([last, _link(0, 'לפני הספר'), _link(10, 'אחרי הספר')]),
    act: (bloc) => bloc.add(SelectParagraphLinks([-1, 2, 9])),
    expect: () => [
      _selected({2}, [last]),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'לחיצה חוזרת שומרת את הבחירה ומבטלת בחירת קישור ממתינה',
    build: () => _bloc(pendingLine: 3),
    seed: () => _loaded([last]),
    act: (bloc) => bloc
      ..add(SelectParagraphLinks([0, 1, 2]))
      ..add(SelectParagraphLinks([0, 1, 2])),
    expect: () => [
      _selected({2}, [last]),
    ],
    verify: (bloc) => expect(bloc.pendingLinkSelectionForTesting, isNull),
  );
}
