import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/models/tour_steps.dart';

import '../helpers/memory_settings_cache.dart';

const _tipName = 'autoScrollHint';
const _legacyDisabled =
    'sideBySideSuggestion,dictionaryContextMenuHint,commentaryHint,'
    'customFoldersHint,bookSourceHint,shortcutsHint,printHint,backupHint,'
    'linkHighlightHint';

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<String>(TourSteps.statusKey, TourSteps.completed);
    await Settings.setValue<int>(LiveTipStorage.launchCountKey, 5);
    await Settings.setValue<String>(
      LiveTipStorage.resolvedTipsKey,
      LiveTipStorage.encode({
        for (final tip in LiveTipId.values)
          if (tip.name != _tipName) tip,
      }),
    );
  });

  testWidgets(
    'טיפ הגלילה מופיע בדסקטופ מההפעלה השישית אחרי שתי דקות',
    (tester) async {
      final cubit = TourCubit()..registerSession();
      addTearDown(cubit.close);

      await tester.pump(const Duration(minutes: 1, seconds: 59));
      expect(cubit.state.activeLiveTipId, isNull);
      await tester.pump(const Duration(seconds: 1));

      expect(cubit.state.activeLiveTipId?.name, _tipName);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('טיפ הגלילה אינו מופיע לפני ההפעלה השישית', (tester) async {
    await Settings.setValue<int>(LiveTipStorage.launchCountKey, 4);
    final cubit = TourCubit()..registerSession();
    addTearDown(cubit.close);

    await tester.pump(const Duration(minutes: 3));

    expect(cubit.state.activeLiveTipId, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'טיפ גלגל העכבר אינו מוצע במובייל',
    (tester) async {
      final cubit = TourCubit()..registerSession();
      addTearDown(cubit.close);

      await tester.pump(const Duration(minutes: 3));

      expect(cubit.state.activeLiveTipId, isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final (name, stored) in [
    ('כיבוי כולל מפורש', '*'),
    ('כיבוי כל הטיפים בגרסה ישנה', _legacyDisabled),
  ]) {
    testWidgets(
      '$name מסתיר גם את טיפ הגלילה החדש',
      (tester) async {
        await Settings.setValue<String>(LiveTipStorage.resolvedTipsKey, stored);
        final cubit = TourCubit()..registerSession();
        addTearDown(cubit.close);

        await tester.pump(const Duration(minutes: 3));

        expect(cubit.state.activeLiveTipId, isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('סגירת טיפ הגלילה נשמרת להפעלה הבאה', (tester) async {
    final first = TourCubit()..registerSession();
    addTearDown(first.close);
    await tester.pump(const Duration(minutes: 2));
    expect(first.state.activeLiveTipId?.name, _tipName);

    first.dismissLiveTip();
    await tester.pump();
    final next = TourCubit()..registerSession();
    addTearDown(next.close);
    await tester.pump(const Duration(minutes: 3));

    expect(next.state.activeLiveTipId, isNull);
    expect(next.state.resolvedTips.map((tip) => tip.name), contains(_tipName));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
