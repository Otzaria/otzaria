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
import 'package:otzaria/text_book/utils/link_processing.dart';

import '../../helpers/memory_settings_cache.dart';

const _mishbetzot = 'פרי מגדים משבצות זהב על אורח חיים';
const _eshel = 'פרי מגדים אשל אברהם על אורח חיים';
const _sa = 'שולחן ערוך, אורח חיים';
const _magenAvraham = 'מגן אברהם';

Link _base(int line, String title, int baseLine, {int? endLine}) => Link(
  heRef: title,
  index1: line + 1,
  index1End: endLine == null ? null : endLine + 1,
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

/// דיבורים על שורות השולחן ערוך: שורת השו"ע ← השורה בספר [target].
class _Repository extends TextBookRepository {
  _Repository(this.onSa, {this.target = _eshel, this.onMagenAvraham = const {}})
    : super(fileSystem: FileSystemData.instance);

  final Map<int, int> onSa;
  final Map<int, int> onMagenAvraham;
  final String target;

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
    final line = switch (sourceBookTitle) {
      _sa => onSa[sourceLineIndex],
      _magenAvraham => onMagenAvraham[sourceLineIndex],
      _ => null,
    };
    if (line == null) return [];
    return [
      Link(
        heRef: target,
        index1: sourceLineIndex + 1,
        path2: target,
        index2: line + 1,
        connectionType: LinkTypes.superCommentary,
      ),
    ];
  }
}

({TextBookTab primary, TextBookTab companion, CompanionBookSync sync}) _pair(
  _Repository repository, {
  required TextBook lead,
  required Map<int, List<Link>> leadLinks,
  required List<TocEntry> leadToc,
  required TextBook other,
  required List<TocEntry> otherToc,
}) {
  final leadBloc = TextBookBloc(
    repository: repository,
    initialState: TextBookInitial.named(lead, 0, false, const []),
  );
  final otherBloc = TextBookBloc(
    repository: repository,
    initialState: TextBookInitial.named(other, 0, false, const []),
  );
  leadBloc.emit(_loaded(lead, leadLinks, leadToc));
  otherBloc.emit(_loaded(other, const {}, otherToc));
  final primary = TextBookTab(book: lead, index: 0, blocOverride: leadBloc);
  final companion = TextBookTab(book: other, index: 0, blocOverride: otherBloc);
  final sync = CompanionBookSync(primary: primary, companion: companion);
  addTearDown(() {
    sync.dispose();
    primary.dispose();
    companion.dispose();
  });
  return (primary: primary, companion: companion, sync: sync);
}

final _mzToc = _toc(_mishbetzot, {
  'סימן א': {'סעיף א': 1, 'סעיף ב': 5, 'סעיף ג': 19},
  'סימן ב': {'סעיף א': 41},
});
final _aaToc = _toc(_eshel, {
  'סימן א': {'סעיף א': 1, 'סעיף ב': 3, 'סעיף ג': 7, 'סעיף ד': 12},
  'סימן ב': {'סעיף א': 31},
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  // QA #8643: אשל אברהם מוביל את משבצות זהב באותו מסלול (דרך המגן אברהם
  // והשו"ע).
  test('אשל אברהם מוליך את משבצות זהב דרך סעיף השולחן ערוך', () {
    fakeAsync((async) {
      final aa = TextBook(title: _eshel);
      final mz = TextBook(title: _mishbetzot);
      final p = _pair(
        _Repository({10: 6}, target: _mishbetzot),
        lead: aa,
        leadLinks: {
          9: [_base(8, 'מגן אברהם', 200), _base(8, _sa, 10)],
        },
        leadToc: _aaToc,
        other: mz,
        otherToc: _mzToc,
      );
      p.primary.lines.jumpToLine(8);
      async.elapse(const Duration(milliseconds: 400));
      expect(p.companion.index, 6);
    });
  });

  // בסימן תמח המג"א ס"ק ד מקשר לשני קטעים על סעיפי שו"ע שונים.
  for (final mishbetzotLeads in [true, false]) {
    final lead = mishbetzotLeads ? _mishbetzot : _eshel;
    final other = mishbetzotLeads ? _eshel : _mishbetzot;
    test('$lead מסונכרן לפי השו"ע גם כשהמג"א מקשר לקטע אחר', () {
      fakeAsync((async) {
        final p = _pair(
          _Repository(
            mishbetzotLeads ? {50: 22} : {30: 11},
            target: other,
            onMagenAvraham: {40: mishbetzotLeads ? 18 : 17},
          ),
          lead: TextBook(title: lead),
          leadLinks: buildLinksByLineMap([
            _base(17, _magenAvraham, 40),
            _base(15, _sa, mishbetzotLeads ? 50 : 30, endLine: 17),
          ]),
          leadToc: _toc(lead, {
            'סימן תמח': {'סעיף ד': 14, 'סעיף ז': 19},
          }),
          other: TextBook(title: other),
          otherToc: _toc(other, {
            'סימן תמח': {'סעיף ד': 10, 'סעיף ח': 21},
          }),
        );
        p.primary.lines.jumpToLine(17);
        async.elapse(const Duration(milliseconds: 400));
        expect(p.companion.index, mishbetzotLeads ? 22 : 11);
      });
    });
  }

  // QA #8643: הקורא גלל את הספר השני לסעיף מאוחר באותו סימן; שורה בלי דיבור
  // על אותו סעיף לא מחזירה אותו לכותרת הסימן.
  test('בלי יעד באותו סימן אין קפיצה אחורה לכותרת הסימן', () {
    fakeAsync((async) {
      final p = _pair(
        _Repository({}),
        lead: TextBook(title: _mishbetzot),
        leadLinks: {
          21: [_base(20, _sa, 30)],
        },
        leadToc: _mzToc,
        other: TextBook(title: _eshel),
        otherToc: _aaToc,
      );
      p.companion.lines.jumpToLine(14);
      p.primary.lines.jumpToLine(20);
      async.elapse(const Duration(milliseconds: 400));
      expect(p.companion.index, 14);
    });
  });

  // QA #8643: ספרייה ישנה בלי קישורי שו"ע: הספר השני עוקב לפי סימן בלבד.
  test('בלי קישורים בכלל: מעבר סימן מעביר את הספר השני לכותרת הסימן', () {
    fakeAsync((async) {
      final p = _pair(
        _Repository({}),
        lead: TextBook(title: _mishbetzot),
        leadLinks: const {},
        leadToc: _mzToc,
        other: TextBook(title: _eshel),
        otherToc: _aaToc,
      );
      p.primary.lines.jumpToLine(6);
      async.elapse(const Duration(milliseconds: 400));
      // אותו סימן: לא זז, וגם לא לסעיף ב לפי מספר (שורה 3).
      expect(p.companion.index, 0);
      p.primary.lines.jumpToLine(42);
      async.elapse(const Duration(milliseconds: 400));
      expect(p.companion.index, 30);
    });
  });
}
