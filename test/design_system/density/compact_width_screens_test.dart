// רוחב הכלים במצומצם בחלון צר ([AppDensity.widthOf]): עמודות, תפריטים צפים,
// לשוניות ופקדים צרים יותר, בלי לחתוך כיתוב, וברגיל אין שינוי.
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/view/reading_tabs_side_panel.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_display/view/text_display_bar_button.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_state.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import 'density_harness.dart';

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _SettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

class _HistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _HistoryBloc() : super(HistoryInitial());

  @override
  void add(HistoryEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _WorkspaceBloc extends Cubit<WorkspaceState> implements WorkspaceBloc {
  _WorkspaceBloc() : super(WorkspaceState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// הטקסטים שמתחת ל-[within] שנחתכו, או שתפסו יותר משורה אחת ([oneLine]).
List<String> _clipped(Finder within, {bool oneLine = false}) => [
  for (final element
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate())
    if (element.renderObject case final RenderParagraph paragraph)
      if (paragraph.didExceedMaxLines ||
          (oneLine &&
              paragraph.size.height >
                  1.5 *
                      paragraph.getFullHeightForCaret(
                        const TextPosition(offset: 0),
                      )))
        paragraph.text.toPlainText(),
];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadGoldenFonts();
    // הפלטפורמה בבדיקה היא Android, וערכת הנושא מבקשת Roboto: אותו גופן ממשק.
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await roboto.load();
  });
  setUp(() => Settings.init(cacheProvider: MemorySettingsCache()));

  group('עמודת ההגדרות', () {
    Future<double> pumpSettings(
      WidgetTester tester, {
      required double width,
      required bool compact,
      String language = 'he',
      double textScale = 1,
    }) async {
      final settings = _SettingsBloc();
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial().copyWith(
          settingsLanguageCode: language,
        ),
      );
      final navigation = _NavigationBloc();
      whenListen(
        navigation,
        const Stream<NavigationState>.empty(),
        initialState: const NavigationState(currentScreen: Screen.settings),
      );
      final host = DensityHost(
        tester,
        size: Size(width, 800),
        textScale: textScale,
        compact: compact,
      );
      await host.pump(
        RepositoryProvider<SettingsRepository>.value(
          value: _SettingsRepository(),
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<NavigationBloc>.value(value: navigation),
            ],
            child: const MySettingsScreen(),
          ),
        ),
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      return tester.getSize(find.byType(SidebarNavItem).first).width;
    }

    testWidgets('ברגיל 210; במצומצם צרה יותר מתחת ל-840', (tester) async {
      final regular = await pumpSettings(tester, width: 700, compact: false);
      expect(regular, 210 - 16);
    });

    for (final width in [640.0, 800.0, 1000.0]) {
      for (final (language, scale) in [
        // הגופן בבדיקה רחב כמעט כפליים מהאמיתי. ב-0.6 התוויות ברוחב שהמשתמש
        // רואה, ושם העמודה צריכה להיות צרה יותר.
        ('he', 0.6),
        ('he', 1.0),
        ('en', 1.0),
        ('he', 1.3),
        ('en', 2.0),
      ]) {
        testWidgets('מצומצם $width, $language, ×$scale: כל התוויות שלמות', (
          tester,
        ) async {
          Future<(double, List<String>)> measure({
            required bool compact,
          }) async {
            final item = await pumpSettings(
              tester,
              width: width,
              compact: compact,
              language: language,
              textScale: scale,
            );
            // בבדיקה הפריט בגופן המרובע, ובו תווית אנגלית ארוכה נשברת גם
            // ברגיל; הצמצום לא מוסיף שבירות.
            return (item, _clipped(find.byType(SidebarNavItem), oneLine: true));
          }

          final (regular, regularBroken) = await measure(compact: false);
          final (item, broken) = await measure(compact: true);
          expect(item, lessThanOrEqualTo(regular + 4));
          if (scale == 0.6) {
            expect(item, lessThan(regular));
          }
          expect(broken, everyElement(isIn(regularBroken)));
        });
      }
    }
  });

  group('חלונית תצוגת הטקסט', () {
    Future<void> pumpPanel(
      WidgetTester tester, {
      required double width,
      required bool compact,
      double textScale = 1,
    }) =>
        DensityHost(
          tester,
          size: Size(width, 900),
          textScale: textScale,
          compact: compact,
        ).pump(
          SingleChildScrollView(
            child: UnconstrainedBox(
              child: TextDisplayPopupPanel(
                viewLabel: 'תצוגה רגילה',
                sections: [
                  for (final title in ['גוף הספר', 'מפרשים'])
                    TextDisplaySection(
                      title: title,
                      profile: TextDisplayProfile.defaults,
                      onChanged: (_) {},
                    ),
                ],
                footer: 'השינויים חלים על כרטיסייה זו בלבד',
                onReset: () {},
              ),
            ),
          ),
        );

    for (final (width, compact, scale, expected) in [
      (700.0, false, 1.0, 300.0),
      (700.0, true, 1.0, 225.0),
      (1000.0, true, 1.0, 258.0),
      (1300.0, true, 1.0, 300.0),
      (700.0, true, 1.3, 293.0),
      (700.0, true, 2.0, 300.0),
    ]) {
      testWidgets('חלון $width, מצומצם: $compact, ×$scale — $expected', (
        tester,
      ) async {
        await pumpPanel(
          tester,
          width: width,
          compact: compact,
          textScale: scale,
        );
        await tester.tap(find.text('מפרשים'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final panel = find.byType(TextDisplayPopupPanel);
        expect(tester.getSize(panel).width, expected);
        expect(_clipped(panel), isEmpty);
      });
    }
  });

  group('בורר מקטעים בהגדרות', () {
    Future<double> pumpTile(
      WidgetTester tester, {
      required bool compact,
    }) async {
      await DensityHost(
        tester,
        size: const Size(1000, 400),
        compact: compact,
      ).pump(
        SettingsSegmentedTile<int>(
          title: 'צפיפות ממשק',
          options: const [
            SegmentOption(value: 0, label: 'רגיל'),
            SegmentOption(value: 1, label: 'אוטומטי'),
            SegmentOption(value: 2, label: 'מצומצם'),
          ],
          currentValue: 0,
          onChanged: (_) {},
        ),
      );
      expect(tester.takeException(), isNull);
      final control = find.byType(AppSegmentedControl<int>);
      expect(_clipped(control, oneLine: true), isEmpty);
      return tester.getSize(control).width;
    }

    testWidgets('במצומצם לפי התוויות, לצד הכותרת, ובלי לחתוך', (tester) async {
      final regular = await pumpTile(tester, compact: false);
      final compact = await pumpTile(tester, compact: true);
      expect(compact, lessThan(regular));
    });
  });

  group('שדה בחירה', () {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('מצומצם, ×$scale: התווית הארוכה שלמה', (tester) async {
        await DensityHost(
          tester,
          size: const Size(700, 400),
          textScale: scale,
          compact: true,
        ).pump(
          Center(
            child: AppDropdownField<int>(
              value: 1,
              isExpanded: false,
              entries: const [
                AppMenuEntry(value: 0, label: 'יומי'),
                AppMenuEntry(value: 1, label: 'ללא שינוי'),
              ],
              onSelected: (_) {},
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(_clipped(find.byType(AppDropdownField<int>)), isEmpty);
        expect(tester.getSize(find.byType(FilledButton)).width, lessThan(170));
        // התפריטים צפופים רק במחשב.
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  });

  group('עמודת הכרטיסיות', () {
    final saved = <double>[];

    Future<double> pumpColumn(
      WidgetTester tester, {
      required double width,
      required bool compact,
    }) async {
      saved.clear();
      final tab = PdfBookTab(
        book: PdfBook(title: 'ספר א', path: '/tmp/a.pdf'),
        pageNumber: 1,
      );
      addTearDown(tab.dispose);
      await DensityHost(
        tester,
        size: Size(width, 700),
        compact: compact,
      ).pump(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(
              value: StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0)),
            ),
            BlocProvider<SettingsBloc>.value(
              value: _RecordingSettingsBloc(
                SettingsState.initial().copyWith(
                  readingTabsPlacement:
                      SettingsRepository.readingTabsPlacementSide,
                  readingTabsColumnWidth: 240,
                ),
                saved,
              ),
            ),
            BlocProvider<HistoryBloc>.value(value: _HistoryBloc()),
            BlocProvider<WorkspaceBloc>.value(value: _WorkspaceBloc()),
          ],
          child: const ReadingTabsSidePanel(
            show: true,
            child: SizedBox.expand(key: ValueKey('content')),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      return width -
          tester.getSize(find.byKey(const ValueKey('content'))).width;
    }

    testWidgets('240 ברגיל, 180 במצומצם מתחת ל-840, והגרירה נשמרת ברגיל', (
      tester,
    ) async {
      expect(await pumpColumn(tester, width: 800, compact: false), 240);
      expect(await pumpColumn(tester, width: 1300, compact: true), 240);
      expect(await pumpColumn(tester, width: 800, compact: true), 180);

      await tester.drag(
        find.byType(ResizableDragHandle),
        const Offset(-60, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(saved.single, closeTo(320, 0.01));
    });
  });

  group('לשוניות חלונית הניווט', () {
    for (final (name, width, labels) in [
      ('קורא', 225.0, ['ניווט', 'כותרות', 'חיפוש']),
      ('כרטיסיית המפרשים', 240.0, ['ניווט', 'סינון מפרשים', 'חיפוש']),
    ]) {
      for (final leading in [false, true]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          testWidgets('$name ברוחב $width, סימניות: $leading, ×$scale', (
            tester,
          ) async {
            if (leading && labels.contains('סינון מפרשים')) return;
            final controller = TabController(
              length: labels.length + (leading ? 1 : 0),
              vsync: const TestVSync(),
            );
            addTearDown(controller.dispose);
            await DensityHost(
              tester,
              size: const Size(800, 600),
              textScale: scale,
              compact: true,
            ).pump(
              Center(
                child: SizedBox(
                  width: width * (scale > 1.2 ? 4 / 3 : 1),
                  child: NavPanelTabHeader(
                    controller: controller,
                    leadingTab: leading
                        ? (
                            icon: FluentIcons.bookmark_24_regular,
                            iconFilled: null,
                            label: 'סימניות בספר זה',
                          )
                        : null,
                    tabs: [
                      for (final label in labels)
                        (
                          icon: FluentIcons.search_24_regular,
                          iconFilled: null,
                          label: label,
                        ),
                    ],
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull);
            expect(_clipped(find.byType(NavPanelTabHeader)), isEmpty);
          });
        }
      }
    }
  });
}

class _RecordingSettingsBloc extends StubSettingsBloc {
  _RecordingSettingsBloc(super.initialState, this.saved);

  final List<double> saved;

  @override
  void add(SettingsEvent event) {
    if (event is UpdateReadingTabsColumnWidth) saved.add(event.width);
  }
}
