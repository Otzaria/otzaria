import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_main_panel.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../support/calendar_cubit_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Jerusalem'));
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late _RecordingCalendarCubit cubit;

  setUp(() {
    cubit = _RecordingCalendarCubit();
  });

  tearDown(() async {
    await cubit.close();
  });

  Future<void> pumpPanel(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<CalendarCubit>.value(
            value: cubit,
            child: BlocBuilder<CalendarCubit, CalendarState>(
              bloc: cubit,
              builder: (context, state) => CalendarMainPanel(
                state: state,
                onCreateEvent: ({existingEvent, specificDate}) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('החלקה מעלה קוראת ל-next()', (tester) async {
    await pumpPanel(tester);

    await tester.fling(
      find.byType(CalendarMainPanel),
      const Offset(0, -300),
      1000,
    );
    await tester.pumpAndSettle();

    expect(cubit.nextCount, 1);
    expect(cubit.previousCount, 0);
  });

  testWidgets('החלקה מטה קוראת ל-previous()', (tester) async {
    await pumpPanel(tester);

    await tester.fling(
      find.byType(CalendarMainPanel),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();

    expect(cubit.previousCount, 1);
    expect(cubit.nextCount, 0);
  });

  testWidgets('גרירה איטית מתחת לסף המהירות לא מנווטת', (tester) async {
    await pumpPanel(tester);

    await tester.drag(find.byType(CalendarMainPanel), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(cubit.nextCount, 0);
    expect(cubit.previousCount, 0);
  });
}

/// Cubit שמונה קריאות next()/previous() לאימות המחווה.
class _RecordingCalendarCubit extends CalendarCubit {
  int nextCount = 0;
  int previousCount = 0;

  _RecordingCalendarCubit()
    : super(
        notificationService: FakeNotificationService(),
        googleCalendarService: FakeGoogleCalendarService(),
      );

  @override
  void next() => nextCount++;

  @override
  void previous() => previousCount++;
}
