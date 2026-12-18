// Responsive: קורא צורת הדף הקבועה. בחלון צר כפולה שמורה מוצגת כגלילה רציפה,
// הדף ממלא את הרוחב בלי גלילה אופקית, וסרגל הקורא נשאר בתוך החלון.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../tzurat_hadaf/talmud_daf_test_support.dart';
import 'responsive_harness.dart';

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    await Settings.setValue<String>('key-daf-layout-responsive', 'cover');
  });

  late DafReaderCommands commands;
  setUp(() => commands = DafReaderCommands());
  tearDown(() => commands.dispose());

  testResponsive(
    'fixed page reader',
    settle: false,
    build: (context) => TalmudDafView.withBloc(
      settingsKey: 'responsive',
      commands: commands,
      createBloc: () => TalmudDafBloc(
        tract: 'ברכות',
        initialStem: 'ב-ב',
        openSource: () async => FakeDafSource({
          'ברכות': ['ב-א', 'ב-ב', 'ג-א', 'ג-ב'],
        }),
        loadFonts: () async => fakeFonts,
      ),
    ),
    act: (tester, run) async {
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    },
    verify: (tester, run) async {
      final compact = WindowClass.fromWidth(run.viewport.width).isCompact;
      expect(commands.spreadsAllowed, !compact);
      expect(
        commands.layout,
        compact ? DafBookLayout.single : DafBookLayout.cover,
      );
      final page = tester.getRect(find.byType(DafPageView).first);
      expect(page.left, greaterThanOrEqualTo(0));
      expect(page.right, lessThanOrEqualTo(run.viewport.width));
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    },
  );
}
