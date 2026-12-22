import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/external_search_status.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/search_result_rank_badge.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show SearchResult, TextStatus;

/// כרטיס תוצאת חיפוש בצפיפות מצומצמת: ריפוד, מרווח כותרת-קטע ומרווח בין
/// כרטיסים קטנים יותר; ברגיל הערכים הקודמים (12, 8, 8). גודל הקטע לא משתנה.
SearchResult _result() => SearchResult(
  id: BigInt.one,
  title: 'בראשית',
  reference: 'בראשית, א',
  text: 'טקסט',
  segment: BigInt.one,
  isPdf: false,
  filePath: 'book.txt',
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);

const _snippet = 'ויאמר משה אל העם אל תיראו התיצבו וראו את ישועת השם';

ThemeData _theme({required bool compact}) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

Widget _card(Key key) => ResultCardFrame(
  key: key,
  child: EngineResultCard(
    result: _result(),
    rank: 1,
    titleText: 'בראשית',
    wrappedTitleText: '',
    snippetSpans: const [TextSpan(text: _snippet)],
    externalSearchStatus: ValueNotifier<ExternalSearchStatus?>(null),
    groupingMode: ResultGroupingMode.none,
    onCopy: () async => true,
    onOpenSibling: (_) {},
    onOpenSiblingInBackground: (_) {},
    onPreviewSibling: null,
  ),
);

Future<Map<String, double>> _measure(
  WidgetTester tester, {
  required bool compact,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(compact: compact),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 500,
              child: Column(
                children: [_card(const Key('a')), _card(const Key('b'))],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  final a = tester.getRect(find.byKey(const Key('a')));
  // המסגרת המצוירת, בלי המרווח שמתחת לה.
  final card = tester.getRect(
    find
        .descendant(
          of: find.byKey(const Key('a')),
          matching: find.byType(Material),
        )
        .first,
  );
  final b = tester.getRect(find.byKey(const Key('b')));
  final badge = tester.getRect(find.byType(SearchResultRankBadge).first);
  final titleRow = tester.getRect(
    find
        .ancestor(
          of: find.byType(SearchResultRankBadge).first,
          matching: find.byType(Row),
        )
        .first,
  );
  final snippet = tester.getRect(
    find
        .byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == _snippet,
        )
        .first,
  );
  final snippetStyle = tester
      .widget<RichText>(
        find
            .byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText() == _snippet,
            )
            .first,
      )
      .text
      .style;
  return {
    'pitch': b.top - a.top,
    'frame': card.height,
    'topPadding': titleRow.top - a.top,
    'startPadding': a.right - badge.right,
    'titleGap': snippet.top - titleRow.bottom,
    'snippetFont': snippetStyle!.fontSize!,
  };
}

void main() {
  testWidgets('ברגיל כמו קודם, ובמצומצם הכרטיס צפוף יותר', (tester) async {
    final regular = await _measure(tester, compact: false);
    expect(regular['topPadding'], 12);
    expect(regular['startPadding'], 12);
    expect(regular['titleGap'], 8);
    // המרווח בין הכרטיסים: 8.
    expect(regular['pitch'], regular['frame']! + 8);

    final compact = await _measure(tester, compact: true);
    expect(compact['topPadding'], 8);
    expect(compact['startPadding'], 8);
    expect(compact['titleGap'], 4);
    expect(compact['pitch'], compact['frame']! + 4);
    // לפחות הריפוד והרווח שמתחת לכותרת (שאר הכרטיס מגיב גם לערכת הנושא).
    expect(compact['frame'], lessThanOrEqualTo(regular['frame']! - 12));
    // גופן הקטע לא משתנה.
    expect(compact['snippetFont'], regular['snippetFont']);
  });
}
