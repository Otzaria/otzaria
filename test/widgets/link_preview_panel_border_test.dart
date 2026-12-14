import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../test_helpers/stub_settings_bloc.dart';

void main() {
  Future<ShapeBorder?> panelShape(
    WidgetTester tester, {
    required bool white,
  }) async {
    final settings = StubSettingsBloc(SettingsState.initial());
    addTearDown(settings.close);
    final scheme = AppThemeData.createColorScheme(
      white ? AppSeedColors.white : AppSeedColors.defaultLight,
      Brightness.light,
    );
    final theme = AppThemeData.light(
      scheme,
      compactMenuMode: false,
      variant: white ? AppThemeVariant.white : AppThemeVariant.standard,
    );
    late BuildContext host;
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: settings,
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                host = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    LinkPreviewOverlay.showContent(
      host,
      globalPosition: const Offset(400, 200),
      contentBuilder: (_) => const Text('תוכן התצוגה המקדימה'),
    );
    await tester.pumpAndSettle();
    final material = tester.widget<Material>(
      find
          .ancestor(
            of: find.text('תוכן התצוגה המקדימה'),
            matching: find.byWidgetPredicate(
              (w) => w is Material && w.elevation > 0,
            ),
          )
          .first,
    );
    LinkPreviewOverlay.dismiss();
    await tester.pumpAndSettle();
    return material.shape;
  }

  testWidgets('בערכה "לבן" לחלונית הצפה יש מסגרת בקו האזורים (#6861)', (
    tester,
  ) async {
    final shape = await panelShape(tester, white: true);
    final regionBorder = AppSurfaceColors.fromScheme(
      AppThemeData.createColorScheme(AppSeedColors.white, Brightness.light),
      variant: AppThemeVariant.white,
    ).regionBorder;
    expect(regionBorder, isNotNull);
    expect(
      (shape! as RoundedRectangleBorder).side.color,
      regionBorder,
    );
  });

  testWidgets('בערכה רגילה החלונית הצפה נשארת בלי מסגרת', (tester) async {
    final shape = await panelShape(tester, white: false);
    expect((shape! as RoundedRectangleBorder).side, BorderSide.none);
  });
}
