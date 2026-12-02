// issue #5642: אותו ספר בשתי לשוניות עם מפרשי צורת דף שונים. בחירת הלשונית
// נשמרת עם הלשונית, ושכפול לשונית בצורת הדף מעתיק אותה בלי לשתף.
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/workspaces/workspace.dart';

import '../../test_helpers/memory_cache_provider.dart';

final _magenAvraham = PageShapeTabLayout(
  commentators: const {
    'left': 'מגן אברהם',
    'right': 'ט"ז',
    'bottom': null,
    'bottomRight': null,
  },
  visibility: const {'bottom': false, 'bottomRight': false},
);

final _mishnaBerura = PageShapeTabLayout(
  commentators: const {'left': 'משנה ברורה'},
  visibility: const {},
);

TextBookTab _tab({bool pageShape = true}) => TextBookTab(
  book: TextBook(title: 'שולחן ערוך אורח חיים'),
  index: 0,
  showPageShapeView: pageShape,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  group('שמירה ושחזור', () {
    test('לשונית בלי בחירה משלה נשמרת בלי המפתח, כמו בשמירות ישנות', () {
      final tab = _tab();
      addTearDown(tab.dispose);

      final json = tab.toJson();
      expect(json.containsKey('pageShapeLayout'), isFalse);

      final restored = TextBookTab.fromJson(json);
      addTearDown(restored.dispose);
      expect(restored.pageShapeLayout.localLayout, isNull);
    });

    test('בחירת הלשונית חוזרת אחרי שמירה ושחזור', () {
      final tab = _tab()..pageShapeLayout.setOverride(_magenAvraham);
      addTearDown(tab.dispose);

      final restored = TextBookTab.fromJson(tab.toJson());
      addTearDown(restored.dispose);
      expect(restored.pageShapeLayout.localLayout, _magenAvraham);
      expect(
        restored.pageShapeLayout.localLayout!.visibility['bottom'],
        isFalse,
      );
    });

    test('ערך פגום אינו מפיל את השחזור ומחזיר להגדרות המשותפות', () {
      final tab = _tab();
      addTearDown(tab.dispose);

      for (final invalid in [
        'פגום',
        {'commentators': {}, 'visibility': {}},
        {
          'commentators': {
            'right': '__PAGE_SHAPE_MULTI_COMMENTATORS__:%',
          },
          'visibility': {},
        },
      ]) {
        final json = tab.toJson()..['pageShapeLayout'] = invalid;
        final restored = TextBookTab.fromJson(json);
        addTearDown(restored.dispose);
        expect(
          restored.pageShapeLayout.localLayout,
          isNull,
          reason: '$invalid',
        );
      }
    });

    test('טור פגום אינו מבטל טור תקין באותה פריסה', () {
      final tab = _tab()..pageShapeLayout.setOverride(_magenAvraham);
      addTearDown(tab.dispose);
      final json = tab.toJson();
      final layout = json['pageShapeLayout'] as Map;
      (layout['commentators'] as Map)['right'] =
          '__PAGE_SHAPE_MULTI_COMMENTATORS__:%';
      layout['visibility'] = {
        ...layout['visibility'] as Map,
        'right': 'פגום',
      };
      final restored = TextBookTab.fromJson(json);
      addTearDown(restored.dispose);

      expect(
        restored.pageShapeLayout.localLayout!.commentators['left'],
        'מגן אברהם',
      );
      expect(
        restored.pageShapeLayout.localLayout!.commentators['right'],
        isNull,
      );
      expect(restored.pageShapeLayout.localLayout!.visibility['right'], isTrue);
      expect(
        restored.pageShapeLayout.localLayout!.visibility['bottom'],
        isFalse,
      );
    });

    test('בחירה ריקה מפורשת נשמרת לצד מצב חלונית המפרשים הרגילה', () {
      final tab = _tab()..commentators = [];
      final layout = PageShapeTabLayout(
        commentators: const {},
        visibility: const {'right': false},
      );
      tab.pageShapeLayout.setOverride(layout);
      addTearDown(tab.dispose);

      final json = tab.toJson();
      final restored = TextBookTab.fromJson(json);
      addTearDown(restored.dispose);

      expect(json['hasExplicitCommentators'], isTrue);
      expect(restored.commentators, isEmpty);
      expect(restored.pageShapeLayout.localLayout, layout);
    });

    test('שולחן עבודה משחזר בנפרד שתי לשוניות של אותו ספר', () {
      final first = _tab()..pageShapeLayout.setOverride(_magenAvraham);
      final second = _tab()..pageShapeLayout.setOverride(_mishnaBerura);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final workspace = Workspace(name: 'לימוד', tabs: [first, second]);
      final restored = Workspace.fromJson(workspace.toJson());
      addTearDown(() {
        for (final tab in restored.tabs) {
          tab.dispose();
        }
      });

      expect(
        restored.tabs.cast<TextBookTab>().map(
          (tab) => tab.pageShapeLayout.localLayout,
        ),
        [_magenAvraham, _mishnaBerura],
      );
    });
  });

  group('שכפול', () {
    test('כל עותק מקבל מופע משלו', () {
      final source = _tab()..pageShapeLayout.setOverride(_magenAvraham);
      addTearDown(source.dispose);
      final copy = source.clone() as TextBookTab;
      addTearDown(copy.dispose);

      expect(identical(copy.pageShapeLayout, source.pageShapeLayout), isFalse);
      expect(copy.pageShapeLayout.localLayout, _magenAvraham);

      copy.pageShapeLayout.setOverride(_mishnaBerura);
      expect(source.pageShapeLayout.localLayout, _magenAvraham);
    });

    test('שכפול מתפריט הלשונית מתחיל בעותק של המפרשים שהוצגו', () async {
      final bloc = TabsBloc(
        repository: _MemoryTabsRepository(),
        disposeDelay: Duration.zero,
      );
      addTearDown(bloc.close);
      final source = _tab()..pageShapeLayout.noteShown(_magenAvraham);
      bloc.add(AddTab(source));
      await bloc.stream.firstWhere((s) => s.tabs.contains(source));

      bloc.add(CloneTab(source));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);
      final copy = bloc.state.tabs.last as TextBookTab;

      expect(copy.pageShapeLayout.localLayout, _magenAvraham);
      expect(source.pageShapeLayout.localLayout, isNull);
      copy.pageShapeLayout.setOverride(_mishnaBerura);
      expect(source.pageShapeLayout.localLayout, isNull);
    });

    test('שכפול לשונית שאינה בצורת הדף ממשיך לרשת את ההגדרות', () async {
      final bloc = TabsBloc(
        repository: _MemoryTabsRepository(),
        disposeDelay: Duration.zero,
      );
      addTearDown(bloc.close);
      final source = _tab(pageShape: false)
        ..pageShapeLayout.noteShown(_magenAvraham);
      bloc.add(AddTab(source));
      await bloc.stream.firstWhere((s) => s.tabs.contains(source));

      bloc.add(CloneTab(source));
      await bloc.stream.firstWhere((s) => s.tabs.length == 2);

      expect(
        (bloc.state.tabs.last as TextBookTab).pageShapeLayout.localLayout,
        isNull,
      );
    });
  });
}

class _MemoryTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}
