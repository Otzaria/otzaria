import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart' show navigatorKey;
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/empty_library/bloc/empty_library_event.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/settings/dialogs/library_setup_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:path/path.dart' as p;

import '../../test_helpers/memory_cache_provider.dart';

const _targetRoot = '/chosen/library';
const _immediateError = 'לא ניתן לקרוא את חבילת הספרייה.';
const _delayedError = 'ההורדה נעצרה. אפשר לנסות שוב.';

class _ControlledDownloadBloc extends EmptyLibraryBloc {
  _ControlledDownloadBloc() : super(downloadSpaceChecker: (_) async => null);

  final targets = <String?>[];
  String? failImmediately;

  void showState(EmptyLibraryState value) {
    // ignore: invalid_use_of_visible_for_testing_member
    emit(value);
  }

  void fail(String message) {
    showState(
      EmptyLibraryError(
        errorMessage: message,
        selectedPath: targets.isEmpty ? null : targets.last,
      ),
    );
  }

  @override
  void add(EmptyLibraryEvent event) {
    if (event is! DownloadLibraryRequested) return super.add(event);
    targets.add(event.targetPath);
    showState(EmptyLibraryLoading(selectedPath: event.targetPath));
    final failure = failImmediately;
    failImmediately = null;
    if (failure != null) fail(failure);
  }
}

ThemeData _theme(String appearance) {
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  return AppThemeData.light(
    AppThemeData.createColorScheme(seed, brightness),
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  );
}

Future<_ControlledDownloadBloc> _open(
  WidgetTester tester, {
  String appearance = 'light',
  double width = 360,
}) async {
  final bloc = _ControlledDownloadBloc();
  debugCreateLibrarySetupBloc = () => bloc;
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      try {
        if (!bloc.isClosed) await bloc.close();
      } finally {
        debugCreateLibrarySetupBloc = null;
        await tester.binding.setSurfaceSize(null);
      }
    }
  });
  await tester.binding.setSurfaceSize(
    Size(width, width == 360 ? 520 : 360),
  );
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      theme: _theme(appearance),
      locale: const Locale('he'),
      supportedLocales: const [Locale('he')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.3),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              showLibrarySetupDialog(
                context: context,
                defaultTargetPath: _targetRoot,
              ),
            ),
            child: const Text('פתח'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('פתח'));
  await tester.pumpAndSettle();
  expect(find.byType(AppDialogFrame), findsOneWidget);
  expect(
    tester.widget<ActionButton>(
      find.widgetWithText(ActionButton, 'אישור'),
    ).onPressed,
    isNotNull,
  );
  return bloc;
}

Future<void> _confirm(WidgetTester tester, {required bool keyboard}) async {
  if (keyboard) {
    Focus.of(tester.element(find.text('אישור'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    await tester.tap(find.widgetWithText(ActionButton, 'אישור'));
  }
}

Finder _viewport(String message) => find
    .ancestor(
      of: find.text(message),
      matching: find.byType(Scrollable),
    )
    .first;

void _expectVisibleError(WidgetTester tester, String message) {
  final error = find.text(message);
  expect(error, findsOneWidget);
  final errorRect = tester.getRect(error);
  final viewportRect = tester.getRect(_viewport(message));
  expect(errorRect.top, greaterThanOrEqualTo(viewportRect.top - 1));
  expect(errorRect.bottom, lessThanOrEqualTo(viewportRect.bottom + 1));
  expect(errorRect.left, greaterThanOrEqualTo(viewportRect.left - 1));
  expect(errorRect.right, lessThanOrEqualTo(viewportRect.right + 1));
  expect(
    find.ancestor(
      of: error,
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
    ),
    findsOneWidget,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(
      SettingsRepository.keyIndexPath,
      '/unchanged/index',
    );
  });

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      testWidgets(
        'שגיאת הורדה גלויה וניסיון חוזר נשמר: $appearance, רוחב $width',
        (tester) async {
          final bloc = await _open(
            tester,
            appearance: appearance,
            width: width,
          );
          final keyboard = width == 1200;
          bloc.failImmediately = _immediateError;
          await _confirm(tester, keyboard: keyboard);
          await tester.pumpAndSettle();

          expect(bloc.targets, [p.join(_targetRoot, 'books')]);
          _expectVisibleError(tester, _immediateError);

          // המשתמש רשאי לקרוא את יתר הטופס בלי שהחיווי ימשוך אותו שוב.
          final scrollable = Scrollable.of(
            tester.element(find.text(_immediateError)),
          );
          expect(scrollable.position.maxScrollExtent, greaterThan(0));
          await tester.drag(_viewport(_immediateError), const Offset(0, -240));
          await tester.pumpAndSettle();
          final userOffset = scrollable.position.pixels;
          expect(userOffset, greaterThan(0));
          await tester.pump(const Duration(milliseconds: 300));
          expect(scrollable.position.pixels, userOffset);

          // כשל חדש בזמן שהטופס כבר גולל חייב להתגלות גם בלי ensureVisible
          // מהבדיקה; המטרה היא חיווי גלוי ולא רק קיום הטקסט בעץ.
          bloc.fail('אין די מקום פנוי להשלמת ההורדה.');
          await tester.pumpAndSettle();
          _expectVisibleError(tester, 'אין די מקום פנוי להשלמת ההורדה.');

          await _confirm(tester, keyboard: !keyboard);
          await tester.pump();
          expect(find.byType(LinearProgressIndicator), findsOneWidget);
          expect(find.widgetWithText(ActionButton, 'אישור'), findsNothing);
          final frame = tester.widget<AppDialogFrame>(
            find.byType(AppDialogFrame),
          );
          expect(frame.onConfirm, isNull);
          expect(frame.closeEnabled, isFalse);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(bloc.targets, [
            p.join(_targetRoot, 'books'),
            p.join(_targetRoot, 'books'),
          ]);

          bloc.fail(_delayedError);
          await tester.pumpAndSettle();
          _expectVisibleError(tester, _delayedError);
          expect(find.byType(LinearProgressIndicator), findsNothing);
          expect(
            Settings.getValue<String>(SettingsRepository.keyIndexPath),
            '/unchanged/index',
          );
          expect(tester.takeException(), isNull);

          await tester.tap(find.widgetWithText(ActionButton, 'ביטול'));
          await tester.pumpAndSettle();
          expect(find.byType(AppDialogFrame), findsNothing);
        },
      );
    }
  }

  for (final dispose in [false, true]) {
    testWidgets(
      'חיווי שגיאה ממתין אינו פועל אחרי ${dispose ? 'פירוק' : 'טעינה חדשה'}',
      (tester) async {
        final bloc = await _open(tester);
        bloc.fail(_immediateError);
        // מאזין ה-bloc מתקדם, אבל callback סוף-הפריים עוד לא רץ.
        await tester.idle();

        if (dispose) {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(find.byType(AppDialogFrame), findsNothing);
        } else {
          bloc.showState(const EmptyLibraryLoading());
          await tester.pump();
          expect(find.byType(LinearProgressIndicator), findsOneWidget);
          expect(find.text(_immediateError), findsNothing);
          bloc.fail(_delayedError);
          await tester.pumpAndSettle();
          _expectVisibleError(tester, _delayedError);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
