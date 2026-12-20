// Responsive: מסך המרקר (רשימת הסימונים, חלונית הספרים וחלונית ההגדרות) מול
// מטריצת החלונות, עם מאגר סימונים בזיכרון.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/view/marker_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../marker/marker_test_helpers.dart';
import 'responsive_harness.dart';

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

void main() {
  late MarkerDatabase db;
  late MarkerRepository repository;
  late _FakeSettingsBloc settingsBloc;

  Future<void> openStore({required bool withMarks}) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    MarkerSettings.instance.reload();
    db = openTestMarkerStore().db;
    repository = MarkerRepository(
      database: db,
      changes: MarkerChanges.instance,
    );
    settingsBloc = _FakeSettingsBloc();
    if (!withMarks) return;
    await repository.importHighlights([
      highlightFor(
        'a',
        [segmentFor(0, _line, 'אלהים את השמים')],
        text: 'אלהים את השמים',
        book: 'ספר עם שם ארוך מאוד שאינו נכנס בשורה אחת בחלון צר',
        tags: ['עיון', 'הלכה'],
        favorite: true,
        note: const MarkerNote(content: 'הערה לסימון', plain: 'הערה לסימון'),
      ),
      for (var i = 0; i < 12; i++)
        highlightFor(
          'm$i',
          [segmentFor(i + 1, _line, 'הארץ')],
          text: 'הארץ',
          book: 'שמות',
          uid: 'id:2',
          colorId: i.isEven ? 'green' : 'blue',
          createdAt: DateTime.utc(2026, 2, 1 + i),
        ),
    ]);
  }

  tearDown(() async {
    await settingsBloc.close();
    db.close();
  });

  Widget wrap(Widget app) =>
      BlocProvider<SettingsBloc>.value(value: settingsBloc, child: app);

  group('עם סימונים', () {
    setUp(() => openStore(withMarks: true));

    testResponsive(
      'מסך המרקר: רשימה, סינון וסרגל עליון',
      wrapApp: wrap,
      build: (_) => MarkerScreen(repository: repository),
      // בחלון צר שורת המסננים נגללת לרוחב בכוונה, כדי שלא תתפוס חצי מסך.
      horizontalScroll: true,
      verify: (tester, run) async {
        expectVisible(
          tester,
          run,
          find.byType(OtzariaSearchField),
          name: 'שדה החיפוש',
        );
        expectVisible(
          tester,
          run,
          find.byTooltip('הגדרות'),
          name: 'כפתור ההגדרות',
        );
        await expectReachable(
          tester,
          run,
          // הסימון הישן ביותר: האחרון ברשימה הממוינת מהחדש לישן.
          find.byKey(const ValueKey('a')),
          name: 'הסימון האחרון ברשימה',
          scrollable: find.byType(Scrollable).last,
        );
      },
    );

    testResponsive(
      'מסך המרקר: חלונית ההגדרות פתוחה',
      wrapApp: wrap,
      build: (_) => MarkerScreen(repository: repository),
      horizontalScroll: true,
      act: (tester, run) async {
        await tester.tap(find.byTooltip('הגדרות'));
        await tester.pumpAndSettle();
      },
      verify: (tester, run) async {
        await expectReachable(
          tester,
          run,
          find.text('צבע ברירת המחדל'),
          name: 'צבע ברירת המחדל',
        );
      },
    );
  });

  group('עורך הצבעים', () {
    setUp(() => openStore(withMarks: false));

    testResponsive(
      'עורך צבעי המרקר מתוך חלונית ההגדרות',
      wrapApp: wrap,
      build: (_) => MarkerScreen(repository: repository),
      act: (tester, run) async {
        await tester.tap(find.byTooltip('הגדרות'));
        await tester.pumpAndSettle();
        final edit = find.text('עריכה');
        await tester.ensureVisible(edit);
        await tester.pumpAndSettle();
        await tester.tap(edit);
        await tester.pumpAndSettle();
      },
      verify: (tester, run) async {
        expectInsideViewport(
          tester,
          run,
          find.byType(Dialog),
          name: 'חלון עורך הצבעים',
        );
        await expectReachable(
          tester,
          run,
          find.text('איפוס לברירת המחדל'),
          name: 'איפוס לברירת המחדל',
        );
        expectVisible(tester, run, find.text('סגור'), name: 'סגור');
        // במחשב כל צבע בשורה אחת: הזזה ומחיקה בתפריט ⋯ שבקצה השורה.
        final viewport = run.viewport;
        if (viewport.width >= 1024 && viewport.textScale == 1.0) {
          final swatches = find.byTooltip('בחירת גוון');
          final menus = find.byTooltip('אפשרויות');
          expect(menus, findsNWidgets(swatches.evaluate().length));
          for (var i = 0; i < swatches.evaluate().length; i++) {
            expect(
              tester.getCenter(menus.at(i)).dy,
              moreOrLessEquals(tester.getCenter(swatches.at(i)).dy, epsilon: 1),
              reason: 'שורת הצבע ה-${i + 1} נשברה ($viewport)',
            );
          }
        }
        await expectReachable(
          tester,
          run,
          find.byTooltip('אפשרויות').first,
          name: 'תפריט השורה',
        );
      },
    );
  });

  group('בלי סימונים', () {
    setUp(() => openStore(withMarks: false));

    testResponsive(
      'מסך המרקר: מצב ריק',
      wrapApp: wrap,
      build: (_) => MarkerScreen(repository: repository),
      verify: (tester, run) async {
        expectVisible(
          tester,
          run,
          find.text('עדיין אין סימונים'),
          name: 'הסבר המצב הריק',
        );
      },
    );
  });
}
