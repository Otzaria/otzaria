// issue #5642: תחום "לשונית זו" בבורר שמירת המפרשים כותב לבחירת הלשונית
// בלבד, ולעולם לא להגדרות המשותפות של הספר או של שולחן העבודה.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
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
    PageShapeTabLayout? shown,
    String? currentLeft = _rashi,
    String? heCategories,
    int configurationGeneration = 0,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    final layout = TabPageShapeLayout()
      ..setOverride(override)
      ..noteShown(shown);
    addTearDown(layout.dispose);
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          builder: (_, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PageShapeSettingsPanel(
                availableCommentators: const [_rashi, _ramban],
                bookTitle: _book,
                heCategories: heCategories,
                currentWorkspaceId: 'ws',
                configurationGeneration: configurationGeneration,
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
    expect(layout.localLayout?.commentators['left'], _rashi);

    final hide = find.byTooltip('הסתר טור').first;
    await tester.ensureVisible(hide);
    await tester.tap(hide);
    await tester.pumpAndSettle();

    expect(layout.localLayout?.visibility['left'], isFalse);
    expect(sharedUntouched(), isTrue);
  });

  testWidgets('שמירה ללשונית מכבדת שינוי תצוגה משותף שנעשה בזמן שהפאנל פתוח', (
    tester,
  ) async {
    await pumpPanel(tester);
    await PageShapeSettingsManager.saveHighlightSetting(_book, true);
    await Settings.setValue(SettingsRepository.keyPageShapeBottomFont, 'חדש');

    await tester.tap(find.text('לשונית זו'));
    await tester.pumpAndSettle();

    expect(PageShapeSettingsManager.getHighlightSetting(_book), isTrue);
    expect(Settings.getValue(SettingsRepository.keyPageShapeBottomFont), 'חדש');
  });

  testWidgets('שמירה קודמת לספר לא מוחקת בחירה חדשה ללשונית', (
    tester,
  ) async {
    final cache = _PausedBookWriteCache();
    await Settings.init(cacheProvider: cache);
    final initial = PageShapeTabLayout(
      commentators: const {'left': _rashi},
      visibility: const {},
    );
    final layout = await pumpPanel(tester, override: initial);

    await tester.tap(find.text('ספר זה').last);
    await tester.pumpAndSettle();
    expect(cache.bookWriteStarted, isTrue);
    await tester.tap(find.text('לשונית זו'));
    await tester.pumpAndSettle();
    cache.resume.complete();
    await tester.pumpAndSettle();

    expect(currentScope(tester), CommentatorSaveScope.tab);
    expect(layout.localLayout, initial);
  });

  testWidgets('מעבר לספר מסתיים גם כשהפאנל נסגר בזמן השמירה', (
    tester,
  ) async {
    final cache = _PausedBookWriteCache();
    await Settings.init(cacheProvider: cache);
    final layout = await pumpPanel(
      tester,
      override: PageShapeTabLayout(
        commentators: const {'left': _rashi},
        visibility: const {},
      ),
    );

    await tester.tap(find.text('ספר זה').last);
    await tester.pumpAndSettle();
    expect(cache.bookWriteStarted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    cache.resume.complete();
    await tester.pumpAndSettle();

    expect(layout.localLayout, isNull);
    expect(PageShapeSettingsManager.loadConfiguration(_book)?['left'], _rashi);
  });

  testWidgets('בחירה ללשונית כוללת את הטורים שהוסתרו בברירת המחדל', (
    tester,
  ) async {
    final layout = await pumpPanel(
      tester,
      shown: PageShapeTabLayout(
        commentators: const {'left': _rashi},
        visibility: const {'right': false},
      ),
    );

    await tester.tap(find.text('לשונית זו'));
    await tester.pumpAndSettle();

    expect(layout.localLayout?.visibility['right'], isFalse);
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

    expect(layout.localLayout, isNull);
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

  testWidgets('הפאנל מזהה תחום ספר אחרי מעבר מלשונית גם כשיש בחירת קטגוריה', (
    tester,
  ) async {
    const category = 'תנ"ך';
    await PageShapeSettingsManager.saveConfiguration(
      _book,
      {'left': _ramban},
      saveToCategory: category,
    );
    await pumpPanel(
      tester,
      heCategories: category,
      override: PageShapeTabLayout(
        commentators: const {'left': _rashi},
        visibility: const {},
      ),
    );

    await tester.tap(find.text('ספר זה').last);
    await tester.pumpAndSettle();
    await pumpPanel(tester, heCategories: category, configurationGeneration: 1);

    expect(currentScope(tester), CommentatorSaveScope.book);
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

    expect(layout.localLayout, isNull);
    expect(PageShapeSettingsManager.loadConfiguration(_book)?['left'], _ramban);
  });

  testWidgets('תווית תחום הלשונית מתורגמת', (tester) async {
    await pumpPanel(
      tester,
      language: SettingsLanguage.english,
      override: PageShapeTabLayout(
        commentators: const {},
        visibility: const {},
      ),
    );

    expect(find.text('This tab'), findsOneWidget);
    expect(
      find.text('Commentaries and hidden columns apply to this tab only'),
      findsOneWidget,
    );
  });

  testWidgets('אפשר לבחור את הלשונית מבין ארבעה תחומים במסך צר', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final layout = await pumpPanel(tester, heCategories: 'תנ"ך');
    final tile = tester.widget<SettingsSegmentedTile<CommentatorSaveScope>>(
      find.byType(SettingsSegmentedTile<CommentatorSaveScope>),
    );
    expect(tile.options, hasLength(4));

    await tester.ensureVisible(find.text('לשונית זו'));
    await tester.tap(find.text('לשונית זו'));
    await tester.pumpAndSettle();

    expect(currentScope(tester), CommentatorSaveScope.tab);
    expect(layout.localLayout, isNotNull);
    expect(tester.takeException(), isNull);
  });
}

class _PausedBookWriteCache extends MemoryCacheProvider {
  final resume = Completer<void>();
  bool bookWriteStarted = false;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (key == 'page_shape_book_$_book') {
      bookWriteStarted = true;
      await resume.future;
    }
    await super.setObject(key, value);
  }
}
