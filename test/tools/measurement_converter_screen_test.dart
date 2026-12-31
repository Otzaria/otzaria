import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/tools/measurement_converter/measurement_link.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../helpers/key_chords.dart';
import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late SettingsBloc settingsBloc;

  setUp(() {
    settingsBloc = SettingsBloc(repository: SettingsRepository())
      ..add(LoadSettings());
  });

  tearDown(() async {
    await settingsBloc.close();
  });

  testWidgets('גודל תיבת ההקלדה במדות ושיעורים נשמר בגובה 40px עם ובלי ערך', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: settingsBloc,
          child: const Scaffold(body: MeasurementConverterScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rtlFinder = find.byType(RtlTextField);
    expect(rtlFinder, findsOneWidget);
    final inputDecFinder = find.descendant(
      of: rtlFinder,
      matching: find.byType(InputDecorator),
    );

    Size getContainerSize() {
      final RenderBox decRb = tester.renderObject(inputDecFinder);
      Size? containerSize;
      decRb.visitChildren((child) {
        if (child is RenderBox) {
          child.visitChildren((grandchild) {
            if (grandchild is RenderBox &&
                grandchild.runtimeType.toString().contains(
                  'RenderCustomPaint',
                )) {
              containerSize = grandchild.size;
            }
          });
        }
      });
      return containerSize ?? decRb.size;
    }

    Size editableSize() => tester.getSize(
      find.descendant(of: rtlFinder, matching: find.byType(EditableText)),
    );

    final sizeWith = getContainerSize();
    final editableWith = editableSize();
    expect(sizeWith.height, 40.0);

    // נלחץ על כפתור המחיקה (dismiss icon)
    final clearBtn = find.byIcon(FluentIcons.dismiss_24_regular);
    expect(clearBtn, findsOneWidget);
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();

    final sizeWithout = getContainerSize();
    // הגובה חייב להישאר זהה לחלוטין (40.0) ולא להתכווץ ל-16.0!
    expect(sizeWithout.height, 40.0);
    expect(sizeWithout, equals(sizeWith));
    // בפונט אמיתי גובה השורה אינו בדיוק fontSize, ורק משבצת הסיומת מחזיקה את הגובה
    expect(editableSize().width, editableWith.width);
  });

  group('הקלדה כשהמוקד בגוף המסך', () {
    late TextEditingController input;

    Future<void> pumpConverter(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: settingsBloc,
            child: const Scaffold(body: MeasurementConverterScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      input = tester
          .widget<RtlTextField>(find.byType(RtlTextField))
          .controller!;
      input.text = '12';
      await tester.pumpAndSettle();
      expect(ShortcutHelper.isEditingText, isFalse);
    }

    testWidgets('מקש עם Ctrl, Alt או Meta אינו מקליד, מוחק או מעביר מוקד', (
      tester,
    ) async {
      await pumpConverter(tester);
      for (final modifier in const [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        for (final (key, character) in const [
          (LogicalKeyboardKey.digit1, '1'),
          (LogicalKeyboardKey.numpad1, '1'),
          (LogicalKeyboardKey.period, '.'),
          (LogicalKeyboardKey.backspace, null),
          (LogicalKeyboardKey.delete, null),
          (LogicalKeyboardKey.pageDown, null),
        ]) {
          final sent = '${modifier.debugName}+${key.debugName}';
          expect(
            await tester.sendKeyChord(key, [modifier], character: character),
            isFalse,
            reason: sent,
          );
          await tester.pumpAndSettle();
          expect(input.text, '12', reason: sent);
          expect(ShortcutHelper.isEditingText, isFalse, reason: sent);
        }
      }
    });

    // בפריסה צרפתית הספרות מוקלדות עם Shift.
    for (final modifiers in const [
      <LogicalKeyboardKey>[],
      [LogicalKeyboardKey.shiftLeft],
    ]) {
      testWidgets('ספרה ממשיכה להקליד בשדה, מקשי צירוף: ${modifiers.length}', (
        tester,
      ) async {
        await pumpConverter(tester);
        await tester.sendKeyChord(
          LogicalKeyboardKey.digit3,
          modifiers,
          character: '3',
        );
        await tester.pumpAndSettle();
        expect(input.text, '123');
        expect(ShortcutHelper.isEditingText, isTrue);
      });
    }

    testWidgets('תו ש-AltGr מפיק ממשיך להקליד', (tester) async {
      await pumpConverter(tester);
      await tester.sendAltGrChord(LogicalKeyboardKey.digit5, character: '5');
      await tester.pumpAndSettle();
      expect(input.text, '125');
    });

    testWidgets('Backspace ו-Delete חשופים מוחקים את התו האחרון', (
      tester,
    ) async {
      await pumpConverter(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(input.text, '1');
    });
  });

  testWidgets('כפתורי ההעתקה אינם תחנת Tab כשאין תוצאה להעתיק', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: settingsBloc,
          child: const Scaffold(body: MeasurementConverterScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    List<bool> canFocus() => [
      for (final tooltip in const ['העתק', 'העתק קישור לחישוב'])
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byTooltip(tooltip),
              matching: find.byType(Icon),
            ),
          ),
        ).canRequestFocus,
    ];
    for (final (text, copyable) in const [('12', true), ('', false)]) {
      await tester.enterText(find.byType(RtlTextField), text);
      await tester.pumpAndSettle();
      expect(canFocus(), [copyable, copyable], reason: 'ערך: "$text"');
    }
  });

  testWidgets('גודל תיבת ההקלדה נשמר גם במצב compactMenuMode', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final compactBloc = StubSettingsBloc(
      SettingsState.initial().copyWith(compactMenuMode: true),
    );
    addTearDown(compactBloc.close);

    await tester.pumpWidget(
      MaterialApp(
        // הצפיפות מגיעה מערכת הנושא, כמו ב-App.
        theme: ThemeData(extensions: const [AppDensity.compact]),
        home: BlocProvider<SettingsBloc>.value(
          value: compactBloc,
          child: const Scaffold(body: MeasurementConverterScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rtlFinder = find.byType(RtlTextField);
    expect(rtlFinder, findsOneWidget);
    final inputDecFinder = find.descendant(
      of: rtlFinder,
      matching: find.byType(InputDecorator),
    );

    Size getContainerSize() {
      final RenderBox decRb = tester.renderObject(inputDecFinder);
      Size? containerSize;
      decRb.visitChildren((child) {
        if (child is RenderBox) {
          child.visitChildren((grandchild) {
            if (grandchild is RenderBox &&
                grandchild.runtimeType.toString().contains(
                  'RenderCustomPaint',
                )) {
              containerSize = grandchild.size;
            }
          });
        }
      });
      return containerSize ?? decRb.size;
    }

    final sizeWith = getContainerSize();
    expect(sizeWith.height, 36.0);

    // נלחץ על כפתור המחיקה (dismiss icon)
    final clearBtn = find.byIcon(FluentIcons.dismiss_24_regular);
    expect(clearBtn, findsOneWidget);
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();

    final sizeWithout = getContainerSize();
    expect(sizeWithout.height, 36.0);
    expect(sizeWithout, equals(sizeWith));
  });

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets(
      'לחיצה על שדה הערך בוחרת את כולו, ולחיצה נוספת ממקמת סמן (${kind.name})',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('he', 'IL'),
            home: BlocProvider.value(
              value: settingsBloc,
              child: const Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(body: MeasurementConverterScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final field = find.byType(RtlTextField);
        final controller = tester.widget<RtlTextField>(field).controller!;
        final focusNode = tester.widget<RtlTextField>(field).focusNode!;
        controller.text = '120.5';
        await tester.pump();
        expect(focusNode.hasFocus, isFalse);

        Future<void> tapField() async {
          final gesture = await tester.startGesture(
            tester.getCenter(field),
            kind: kind,
          );
          await tester.pump(const Duration(milliseconds: 50));
          await gesture.up();
          // מעבר לחלון הלחיצה הכפולה, שבוחרת מילה.
          await tester.pump(const Duration(seconds: 1));
        }

        await tapField();
        expect(focusNode.hasFocus, isTrue);
        expect(
          controller.selection,
          const TextSelection(baseOffset: 0, extentOffset: 5),
        );

        await tapField();
        expect(controller.selection.isCollapsed, isTrue);
        expect(controller.text, '120.5');

        // יציאה מהשדה וחזרה אליו בוחרות שוב את הכול.
        focusNode.unfocus();
        await tester.pump();
        await tapField();
        expect(
          controller.selection,
          const TextSelection(baseOffset: 0, extentOffset: 5),
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );
  }

  testWidgets('קישור לחישוב משחזר אותו, וכפתור הקישור מעתיק אותו', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    const link = MeasurementLink(
      category: 'אורך',
      value: '5',
      fromUnit: 'אצבעות',
      toUnit: 'טפחים',
    );
    final inbox = ToolQueryInbox()..post(const ToolQuery.measurement(link));
    addTearDown(inbox.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: settingsBloc,
          child: Scaffold(body: MeasurementConverterScreen(queryInbox: inbox)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('5 אצבעות ='), findsOneWidget);
    expect(find.text('1.25 טפחים'), findsOneWidget);

    await tester.tap(find.byIcon(OtzariaIcons.link_24_regular));
    await tester.pump();
    expect(clipboardText, link.toUri());
    await tester.pumpAndSettle(const Duration(seconds: 7));
    // A new link updates the same already mounted screen.
    const updated = MeasurementLink(
      category: 'אורך',
      value: '2.5e+1',
      fromUnit: 'ס"מ',
      toUnit: 'מ"מ',
    );
    inbox.post(const ToolQuery.measurement(updated));
    await tester.pumpAndSettle();
    expect(find.text('2.5e+1 ס"מ ='), findsOneWidget);
    expect(find.text('250 מ"מ'), findsOneWidget);
    expect(inbox.take(), isNull);
    await tester.tap(find.byIcon(OtzariaIcons.link_24_regular));
    await tester.pump();
    expect(clipboardText, updated.toUri());
    await tester.pumpAndSettle(const Duration(seconds: 7));

    // Invalid links must not produce a different calculation using old units.
    for (final invalid in const [
      MeasurementLink(
        category: 'משקל',
        value: '7',
        fromUnit: 'ס"מ',
        toUnit: 'גרם',
      ),
      MeasurementLink(
        category: 'אורך',
        value: '8',
        fromUnit: 'אצבעות',
        toUnit: 'לא קיים',
      ),
      MeasurementLink(
        category: 'אורך',
        value: '9',
        fromUnit: 'אצבעות',
        toUnit: 'ס"מ',
        opinion: 'לא קיימת',
      ),
      MeasurementLink(
        category: 'אחר',
        value: '10',
        fromUnit: 'ס"מ',
        toUnit: 'מ"מ',
      ),
      MeasurementLink(
        category: 'אורך',
        value: 'NaN',
        fromUnit: 'ס"מ',
        toUnit: 'מ"מ',
      ),
      MeasurementLink(
        category: 'אורך',
        value: 'Infinity',
        fromUnit: 'ס"מ',
        toUnit: 'מ"מ',
      ),
      MeasurementLink(
        category: 'אורך',
        value: '1e308',
        fromUnit: 'מטר',
        toUnit: 'מ"מ',
      ),
    ]) {
      inbox.post(ToolQuery.measurement(invalid));
      await tester.pumpAndSettle();
      expect(find.text('2.5e+1 ס"מ ='), findsOneWidget);
      expect(find.text('250 מ"מ'), findsOneWidget);
    }
  });
}
