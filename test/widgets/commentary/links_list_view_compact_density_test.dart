import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// רשימת הקישורים במצב "מצומצם" צפופה יותר (#6023), בלי לשנות את גודל טקסט
/// התוכן.
class _ContentLink extends Link {
  _ContentLink()
    : super(
        heRef: 'הפניה',
        index1: 5,
        path2: 'עין משפט.txt',
        index2: 1,
        connectionType: 'COMMENTARY',
      );

  @override
  Future<String> get content => Future.value('זהו תוכן קישור לבדיקה');

  @override
  Future<String> get displayReference => Future.value(fallbackDisplayReference);
}

void main() {
  setUpAll(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<void> pumpList(
    WidgetTester tester, {
    required bool compact,
    double scale = 1,
    Size? size,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    final links = [_ContentLink()];
    // עץ חדש: מצב ההרחבה של הריצה הקודמת לא נשמר.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          ColorScheme.fromSeed(seedColor: Colors.blue),
          compactMenuMode: compact,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: BlocProvider<SettingsBloc>.value(
          value: StubSettingsBloc(),
          child: Scaffold(
            body: LinksListView(
              displayProfile: TextDisplayProfile.defaults,
              links: links,
              chipSourceLinks: links,
              openBookTitle: 'שבת',
              selectedLinkTypes: const {},
              onSelectedLinkTypesChanged: (_) {},
              openBookCallback: (_) {},
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double tileHeight(WidgetTester tester) =>
      tester.getSize(find.byType(ExpansionTile)).height;

  const platforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  });

  testWidgets('פריט קישור סגור ופתוח מצטמצם במצומצם', (tester) async {
    await pumpList(tester, compact: false);
    final regularClosed = tileHeight(tester);
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    final regularOpen = tileHeight(tester);
    final regularContent = tester.getSize(find.textContaining('זהו תוכן'));

    await pumpList(tester, compact: true);
    final compactClosed = tileHeight(tester);
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    final compactOpen = tileHeight(tester);
    final compactContent = tester.getSize(find.textContaining('זהו תוכן'));
    final min = AppDensity.minTapTarget(
      tester.element(find.byType(ExpansionTile)),
    );

    // יעד הלחיצה של הכותרת לא יורד מהמינימום של הפלטפורמה (40/48).
    expect(compactClosed, greaterThanOrEqualTo(min));
    expect(compactClosed, lessThanOrEqualTo(regularClosed - 12));
    // הגוף הפתוח מקבל גם ריווח פנימי מצומצם.
    expect(
      compactOpen - compactClosed,
      lessThanOrEqualTo(regularOpen - regularClosed - 8),
    );
    expect(compactContent, regularContent);
  }, variant: platforms);

  testWidgets('הגדלת טקסט וחלון צר לא שוברים', (tester) async {
    await pumpList(
      tester,
      compact: true,
      scale: 2,
      size: const Size(320, 640),
    );
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('זהו תוכן'), findsOneWidget);
  });
}
