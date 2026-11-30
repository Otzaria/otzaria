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
      expect(restored.pageShapeLayout.override, isNull);
    });

    test('בחירת הלשונית חוזרת אחרי שמירה ושחזור', () {
      final tab = _tab()..pageShapeLayout.setOverride(_magenAvraham);
      addTearDown(tab.dispose);

      final restored = TextBookTab.fromJson(tab.toJson());
      addTearDown(restored.dispose);
      expect(restored.pageShapeLayout.override, _magenAvraham);
      expect(restored.pageShapeLayout.override!.visibility['bottom'], isFalse);
    });

    test('ערך פגום אינו מפיל את השחזור ומחזיר להגדרות המשותפות', () {
      final json = _tab().toJson()..['pageShapeLayout'] = 'פגום';

      final restored = TextBookTab.fromJson(json);
      addTearDown(restored.dispose);
      expect(restored.pageShapeLayout.override, isNull);
    });
  });

  group('שכפול', () {
    test('כל עותק מקבל מופע משלו', () {
      final source = _tab()..pageShapeLayout.setOverride(_magenAvraham);
      addTearDown(source.dispose);
      final copy = source.clone() as TextBookTab;
      addTearDown(copy.dispose);

      expect(identical(copy.pageShapeLayout, source.pageShapeLayout), isFalse);
      expect(copy.pageShapeLayout.override, _magenAvraham);

      copy.pageShapeLayout.setOverride(_mishnaBerura);
      expect(source.pageShapeLayout.override, _magenAvraham);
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

      expect(copy.pageShapeLayout.override, _magenAvraham);
      expect(source.pageShapeLayout.override, isNull);
      copy.pageShapeLayout.setOverride(_mishnaBerura);
      expect(source.pageShapeLayout.override, isNull);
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
        (bloc.state.tabs.last as TextBookTab).pageShapeLayout.override,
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
