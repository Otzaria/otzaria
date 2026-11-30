// issue #5642: תחום "לשונית זו" בבורר שמירת המפרשים כותב לבחירת הלשונית
// בלבד, ולעולם לא להגדרות המשותפות של הספר או של שולחן העבודה.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_settings_panel.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

import '../../../test_helpers/memory_cache_provider.dart';

const _book = 'בראשית';
const _rashi = 'רש"י על בראשית';
const _ramban = 'רמב"ן על בראשית';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await text_utils.splitByEra(const []);
  });

  Future<TabPageShapeLayout> pumpPanel(
    WidgetTester tester, {
    PageShapeTabLayout? override,
    String? currentLeft = _rashi,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    final layout = TabPageShapeLayout()..setOverride(override);
    addTearDown(layout.dispose);
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PageShapeSettingsPanel(
                availableCommentators: const [_rashi, _ramban],
                bookTitle: _book,
                currentWorkspaceId: 'ws',
                currentLeft: currentLeft,
                tabLayout: layout,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return layout;
  }

  CommentatorSaveScope currentScope(WidgetTester tester) => tester
      .widget<SettingsSegmentedTile<CommentatorSaveScope>>(
        find.byType(SettingsSegmentedTile<CommentatorSaveScope>),
      )
      .currentValue;

  bool sharedUntouched() =>
      PageShapeSettingsManager.loadConfiguration(_book) == null &&
      PageShapeSettingsManager.loadConfiguration(_book, workspaceId: 'ws') ==
          null;

  testWidgets('לשונית ששוחזרה עם בחירה משלה מציגה את תחום הלשונית', (
    tester,
  ) async {
    await pumpPanel(
      tester,
      override: PageShapeTabLayout(
        commentators: const {'left': _ramban},
        visibility: const {'right': false},
      ),
      currentLeft: _ramban,
    );

    expect(find.text('לשונית זו'), findsOneWidget);
    expect(currentScope(tester), CommentatorSaveScope.tab);
    expect(
      find.text('המפרשים והטורים המוסתרים יחולו על לשונית זו בלבד'),
      findsOneWidget,
    );
  });

  testWidgets('בחירת "לשונית זו" ושינוי טור נשמרים ללשונית בלבד', (
    tester,
  ) async {
    final layout = await pumpPanel(tester);
    expect(currentScope(tester), CommentatorSaveScope.book);

    await tester.tap(find.text('לשונית זו'));
    await tester.pumpAndSettle();
    expect(layout.override?.commentators['left'], _rashi);

    final hide = find.byTooltip('הסתר טור').first;
    await tester.ensureVisible(hide);
    await tester.tap(hide);
    await tester.pumpAndSettle();

    expect(layout.override?.visibility['left'], isFalse);
    expect(sharedUntouched(), isTrue);
  });

  testWidgets('יציאה מתחום הלשונית מוחקת את בחירתה ושומרת לספר', (
    tester,
  ) async {
    final layout = await pumpPanel(
      tester,
      override: PageShapeTabLayout(
        commentators: const {'left': _rashi},
        visibility: const {},
      ),
    );

    await tester.tap(find.text('ספר זה').last);
    await tester.pumpAndSettle();

    expect(layout.override, isNull);
    expect(PageShapeSettingsManager.loadConfiguration(_book)?['left'], _rashi);
  });

  testWidgets('מעבר מתחום הלשונית לספר גובר על בחירת שולחן העבודה', (
    tester,
  ) async {
    await PageShapeSettingsManager.saveConfiguration(_book, {
      'left': _ramban,
    }, saveToWorkspaceId: 'ws');
    await pumpPanel(
      tester,
      override: PageShapeTabLayout(
        commentators: const {'left': _rashi},
        visibility: const {},
      ),
    );

    await tester.tap(find.text('ספר זה').last);
    await tester.pumpAndSettle();

    expect(
      PageShapeSettingsManager.loadReaderConfiguration(
        _book,
        workspaceId: 'ws',
      ).commentators?['left'],
      _rashi,
    );
  });

  testWidgets('איפוס בתחום הלשונית מוחק רק את בחירת הלשונית', (tester) async {
    await PageShapeSettingsManager.saveConfiguration(_book, {'left': _ramban});
    final layout = await pumpPanel(
      tester,
      override: PageShapeTabLayout(
        commentators: const {'left': _rashi},
        visibility: const {},
      ),
    );

    final reset = find.text('איפוס מפרשים');
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('אפס').last);
    await tester.pumpAndSettle();

    expect(layout.override, isNull);
    expect(PageShapeSettingsManager.loadConfiguration(_book)?['left'], _ramban);
  });

  testWidgets('תווית תחום הלשונית מתורגמת', (tester) async {
    await pumpPanel(tester, language: SettingsLanguage.english);

    expect(find.text('This tab'), findsOneWidget);
  });
}
