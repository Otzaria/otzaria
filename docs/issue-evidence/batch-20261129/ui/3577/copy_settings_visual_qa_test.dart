import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/tabs/text_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';

const _root = ValueKey('copy-settings-visual-root');

class _Settings extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _Settings() : super(SettingsState.initial()) {
    on<SettingsEvent>((event, emit) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ThemeData _theme(String theme) {
  final seed = theme == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final scheme = AppThemeData.createColorScheme(
    seed,
    theme == 'dark' ? Brightness.dark : Brightness.light,
  );
  return AppThemeData.light(
    scheme,
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  ).copyWith(platform: TargetPlatform.windows);
}

Future<void> _capture(
  WidgetTester tester, {
  required String directory,
  required String name,
  required Map<String, Object> facts,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_root),
  );
  expect(boundary.debugNeedsPaint, isFalse);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      expect(data, isNotNull);
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final out = Directory(directory);
      await out.create(recursive: true);
      await File('${out.path}/$name.png').writeAsBytes(bytes, flush: true);
      await File('${out.path}/$name.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          ...facts,
          'pixelWidth': image.width,
          'pixelHeight': image.height,
          'bytes': bytes.length,
          'scope': 'Production TextSettingsTab in a widget-test host',
          'uiFont': 'Repository Rubik test font, not native Segoe UI',
        }),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final directory = Platform.environment['COPY_SETTINGS_QA_OUTPUT_DIR'];
  final stage = Platform.environment['COPY_SETTINGS_QA_STAGE'];
  if (directory == null || (stage != 'before' && stage != 'after')) {
    throw StateError('Set COPY_SETTINGS_QA_OUTPUT_DIR and before/after stage.');
  }

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  late _Settings settings;
  setUp(() => settings = _Settings());
  tearDown(() => settings.close());

  final variants =
      <({String theme, double width, double scale, SettingsLanguage language})>[
        for (final theme in ['light', 'dark', 'white'])
          for (final width in [360.0, 1000.0])
            for (final scale in [1.0, 1.3])
              (
                theme: theme,
                width: width,
                scale: scale,
                language: SettingsLanguage.hebrew,
              ),
        for (final theme in ['light', 'dark'])
          (
            theme: theme,
            width: 360.0,
            scale: 1.3,
            language: SettingsLanguage.english,
          ),
      ];

  for (final variant in variants) {
    final name =
        'copy-settings_${stage}_${variant.language.code}_'
        '${variant.theme}_${variant.width.toInt()}_'
        '${variant.scale.toString().replaceAll('.', 'p')}';
    testWidgets(name, (tester) async {
      final size = Size(variant.width, 900);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await tester.pumpWidget(
          RepaintBoundary(
            key: _root,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _theme(variant.theme),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(variant.scale)),
                child: child!,
              ),
              home: Directionality(
                textDirection: variant.language.textDirection,
                child: SettingsTextScope(
                  language: variant.language,
                  child: BlocProvider<SettingsBloc>.value(
                    value: settings,
                    child: const Scaffold(body: TextSettingsTab()),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final card = find.byWidgetPredicate(
          (widget) => widget is SettingsCard && widget.cardId == 'text.copy',
        );
        expect(card, findsOneWidget);
        await Scrollable.ensureVisible(tester.element(card), alignment: 0.04);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final rect = tester.getRect(card);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));

        final title = variant.language == SettingsLanguage.hebrew
            ? 'תאימות קמץ קטן בהעתקה'
            : 'Qamats qatan compatibility when copying';
        final newTitle = find.text(title);
        if (stage == 'after') {
          expect(newTitle, findsOneWidget);
          final tile = find.ancestor(
            of: newTitle,
            matching: find.byType(SettingsSwitchTile),
          );
          final toggle = find.descendant(
            of: tile,
            matching: find.byType(Switch),
          );
          expect(tester.widget<SettingsSwitchTile>(tile).value, isFalse);
          expect(toggle.hitTestable(), findsOneWidget);
          final toggleRect = tester.getRect(toggle);
          expect(toggleRect.left, greaterThanOrEqualTo(0));
          expect(toggleRect.right, lessThanOrEqualTo(size.width));
          expect(toggleRect.top, greaterThanOrEqualTo(0));
          expect(toggleRect.bottom, lessThanOrEqualTo(size.height));
        } else {
          expect(newTitle, findsNothing);
        }
        expect(settings.events, isEmpty);
        await _capture(
          tester,
          directory: directory,
          name: name,
          facts: {
            'stage': stage!,
            'theme': variant.theme,
            'language': variant.language.code,
            'textScale': variant.scale,
            'viewportWidth': variant.width,
            'viewportHeight': size.height,
            'defaultPreferenceEnabled': false,
            'sourceBookOrWordApplicationMounted': false,
          },
        );
        if (stage == 'after') {
          final tile = find.ancestor(
            of: newTitle,
            matching: find.byType(SettingsSwitchTile),
          );
          await tester.tap(
            find.descendant(of: tile, matching: find.byType(Switch)),
          );
          await tester.pump();
          expect(settings.events, hasLength(1));
          expect(
            settings.events.single.runtimeType.toString(),
            'UpdateCopyQamatsQatanAsQamats',
          );
          expect(tester.takeException(), isNull);
        }
      } finally {
        try {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        } finally {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        }
      }
    });
  }
}
