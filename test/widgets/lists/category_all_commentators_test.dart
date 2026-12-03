// issue #6583: "כל המפרשים" שנקבעו כמפרשים קבועים לקטגוריה נשמרו כרשימת
// השמות של המסכת שממנה נקבעו, ולכן במסכת אחרת נפתחו רק המפרשים המשותפים.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/lists/commentators_selection_panel.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const categories = 'אוצריא, תלמוד, תלמוד בבלי, סדר מועד';
  const eruvin = ['רש"י על עירובין', 'תוספות על עירובין'];

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> saveForCategory(
    WidgetTester tester,
    List<String> selected,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: CommentatorsSelectionPanel(
              groups: const [
                CommentatorGroup(title: 'ראשונים', commentators: eruvin),
              ],
              selectedCommentators: selected,
              onSelectionChanged: (_) {},
              bookTitle: 'עירובין',
              heCategories: categories,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('קבע כמפרשים קבועים לקטגוריה'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('קבע'));
    await tester.pumpAndSettle();
  }

  Future<List<String>> chullinSelection() =>
      DefaultCommentators.getInitialSelection(
        TextBook(title: 'חולין', heCategories: categories),
        availableCommentators: const [
          'רש"י על חולין',
          'תוספות על חולין',
          'רשב"א על חולין',
        ],
        baseCommentators: const [],
      );

  testWidgets('כל המפרשים שנקבעו לקטגוריה נפתחים במסכת אחרת', (tester) async {
    await saveForCategory(tester, eruvin);

    expect(await chullinSelection(), [
      'רש"י על חולין',
      'תוספות על חולין',
      'רשב"א על חולין',
    ]);
  });

  testWidgets('בחירה חלקית נשארת רשימת שמות', (tester) async {
    await saveForCategory(tester, const ['רש"י על עירובין']);

    expect(await chullinSelection(), ['רש"י על חולין']);
  });
}
