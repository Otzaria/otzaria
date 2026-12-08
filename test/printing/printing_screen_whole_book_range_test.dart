import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';

import '../helpers/memory_settings_cache.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

/// ספר עם כותרת אחת בלבד (כמו "אגרת אל עשרת השבטים", issue #6802): בבורר
/// "עד" יש רק אפשרות אחת, וברירת המחדל כבר מסמנת את הספר כולו.
final _bookText = [
  '<h1>אגרת</h1>',
  for (var i = 1; i < 23; i++) 'ש$i',
];

final _toc = [TocEntry(text: 'אגרת', index: 0, level: 1)];

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  Future<void> pumpScreen(WidgetTester tester, {required int startLine}) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(0.5)),
              child: child!,
            ),
            home: PrintingScreen(
              data: Future.value(_bookText.join('\n')),
              bookId: 'אגרת',
              startLine: startLine,
              tableOfContents: _toc,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('ספר עם כותרת אחת — הסיכום אומר שכל הספר נבחר', (tester) async {
    await pumpScreen(tester, startLine: 7);

    expect(find.text('כל הספר נבחר (23 שורות)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('טווח חלקי — הסיכום נשאר "N שורות נבחרו מתוך M"', (tester) async {
    await pumpScreen(tester, startLine: 7);

    final fields = find.byWidgetPredicate(
      (w) =>
          w is AppDropdownField &&
          w.runtimeType.toString().contains('_RangeAnchor'),
    );
    await tester.tap(fields.at(0));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('שורות').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('שורה 6').last);
    await settle(tester);

    expect(find.text('כל הספר נבחר (23 שורות)'), findsNothing);
    expect(find.textContaining('שורות נבחרו מתוך 23'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
