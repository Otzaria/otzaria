import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/companion/companion_book_sync.dart';

import '../../helpers/memory_settings_cache.dart';

const _mishbetzot = 'פרי מגדים משבצות זהב על אורח חיים';
const _eshel = 'פרי מגדים אשל אברהם על אורח חיים';
const _sa = 'שולחן ערוך, אורח חיים';
const _taz = 'טורי זהב על שולחן ערוך אורח חיים';

Link _base(int line, String title, int baseLine) => Link(
  heRef: title,
  index1: line + 1,
  path2: title,
  index2: baseLine + 1,
  connectionType: LinkTypes.source,
  baseProvenance: 2,
);

/// "סימן" ובתוכו "סעיף" לכל מספר שורה ב-[seifim].
List<TocEntry> _toc(String title, Map<String, Map<String, int>> simanim) {
  final root = TocEntry(text: title, index: 0, level: 0);
  for (final MapEntry(key: siman, value: seifim) in simanim.entries) {
    final simanEntry = TocEntry(
      text: siman,
      index: seifim.values.first - 1,
      level: 1,
      parent: root,
    );
    for (final MapEntry(key: seif, value: line) in seifim.entries) {
      simanEntry.children.add(
        TocEntry(text: seif, index: line, level: 2, parent: simanEntry),
      );
    }
    root.children.add(simanEntry);
  }
  return [root];
}

TextBookLoaded _loaded(
  TextBook book,
  Map<int, List<Link>> links,
  List<TocEntry> toc,
) => TextBookLoaded(
  book: book,
  content: List.filled(100, 'שורה'),
  fontSize: 20,
  showLeftPane: false,
  showSplitView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: links,
  tableOfContents: toc,
  visibleIndices: const [],
  searchText: '',
);

/// אשל אברהם על שורות השולחן ערוך: שורת השו"ע ← השורה באשל אברהם.
class _Repository extends TextBookRepository {
  _Repository(this.onSa) : super(fileSystem: FileSystemData.instance);

  final Map<int, int> onSa;

  @override
  Future<List<Link>> getSiblingCommentaries({
    required String sourceBookTitle,
    required int? sourceCategoryId,
    required int sourceLineIndex,
    required String currentBookTitle,
    required int? currentCategoryId,
    BookSource sourceBookSource = BookSource.official,
    BookSource currentBookSource = BookSource.official,
    bool requireExactLine = false,
  }) async {
    final target = sourceBookTitle == _sa ? onSa[sourceLineIndex] : null;
    if (target == null) return [];
    return [
      Link(
        heRef: _eshel,
        index1: sourceLineIndex + 1,
        path2: _eshel,
        index2: target + 1,
        connectionType: LinkTypes.superCommentary,
      ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  // issue #8643: הסעיפים בכל חלק הם הס"ק של הט"ז או של המגן אברהם, והמספרים
  // לא מקבילים. משבצות זהב סעיף ב (שורה 6) הוא על שו"ע שורה 10; באשל אברהם
  // הדיבור על שורה 10 הוא בסעיף ג (שורה 8), ולא בסעיף ב (שורה 3).
  test('משבצות זהב מוליך את אשל אברהם דרך סעיף השולחן ערוך', () {
    fakeAsync((async) {
      final repository = _Repository({10: 8, 50: 32});
      final mz = TextBook(title: _mishbetzot);
      final aa = TextBook(title: _eshel);
      final mzBloc = TextBookBloc(
        repository: repository,
        initialState: TextBookInitial.named(mz, 0, false, const []),
      );
      final aaBloc = TextBookBloc(
        repository: repository,
        initialState: TextBookInitial.named(aa, 0, false, const []),
      );
      mzBloc.emit(
        _loaded(
          mz,
          {
            7: [_base(6, _taz, 100), _base(6, _sa, 10)],
            // סעיף ג: לאשל אברהם אין דיבור על שו"ע שורה 30.
            21: [_base(20, _taz, 120), _base(20, _sa, 30)],
            // סימן ב: גם כאן אין דיבור על שו"ע שורה 40.
            43: [_base(42, _taz, 140), _base(42, _sa, 40)],
          },
          _toc(_mishbetzot, {
            'סימן א': {'סעיף א': 1, 'סעיף ב': 5, 'סעיף ג': 19},
            'סימן ב': {'סעיף א': 41},
          }),
        ),
      );
      aaBloc.emit(
        _loaded(
          aa,
          const {},
          _toc(_eshel, {
            'סימן א': {'סעיף א': 1, 'סעיף ב': 3, 'סעיף ג': 7},
            'סימן ב': {'סעיף א': 31},
          }),
        ),
      );
      final primary = TextBookTab(book: mz, index: 0, blocOverride: mzBloc);
      final companion = TextBookTab(book: aa, index: 0, blocOverride: aaBloc);
      final sync = CompanionBookSync(primary: primary, companion: companion);
      addTearDown(() {
        sync.dispose();
        primary.dispose();
        companion.dispose();
      });

      primary.lines.jumpToLine(6);
      async.elapse(const Duration(milliseconds: 400));
      expect(companion.index, 8);

      // בלי דיבור על אותו סעיף בשו"ע נשארים במקום, באותו סימן.
      primary.lines.jumpToLine(20);
      async.elapse(const Duration(milliseconds: 400));
      expect(companion.index, 8);

      // סימן אחר בלי דיבור על אותו סעיף: לכותרת הסימן, לא לסעיף לפי מספר.
      primary.lines.jumpToLine(42);
      async.elapse(const Duration(milliseconds: 400));
      expect(companion.index, 30);
    });
  });
}
