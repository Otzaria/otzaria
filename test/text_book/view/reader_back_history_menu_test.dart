import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/models/toc_entry.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/widgets/reader_back_button.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';

LineScrollController _controller({
  Object? Function(ReadingAnchor)? historyEntryOf,
}) {
  final lines = LineScrollController(
    initialAnchor: const ReadingAnchor(line: 5),
    historyEntryOf: historyEntryOf,
  );
  addTearDown(lines.dispose);
  return lines;
}

Future<void> _visit(LineScrollController lines, List<int> places) async {
  for (final line in places) {
    await lines.jumpToLine(line);
  }
}

String _describe(ReadingAnchor anchor) => 'מיקום ${anchor.line}';

Finder _arrow() => find.descendant(
  of: find.byKey(const ValueKey('reader-back-location')),
  matching: find.byIcon(FluentIcons.chevron_down_16_regular),
);

Future<ValueNotifier<LineScrollController?>> _mount(
  WidgetTester tester,
  LineScrollController lines, {
  double width = 1000,
  String appearance = 'light',
  SettingsLanguage language = SettingsLanguage.hebrew,
  String Function(ReadingAnchor)? describe = _describe,
}) async {
  final current = ValueNotifier<LineScrollController?>(lines);
  addTearDown(current.dispose);
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  final seed = appearance == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final brightness = appearance == 'dark' ? Brightness.dark : Brightness.light;
  final theme = AppThemeData.light(
    AppThemeData.createColorScheme(seed, brightness),
    compactMenuMode: false,
    variant: AppThemeVariant.ofSeed(seed),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.3),
        ),
        child: child!,
      ),
      home: SettingsTextScope(
        language: language,
        child: Directionality(
          textDirection: language.textDirection,
          child: Scaffold(
            body: Center(
              child: ValueListenableBuilder<LineScrollController?>(
                valueListenable: current,
                builder: (context, owner, _) => owner == null
                    ? const SizedBox.shrink()
                    : ReaderBackButton(lines: owner, describe: describe),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return current;
}

void main() {
  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      testWidgets('Back and older: $appearance/$width', (tester) async {
        final lines = _controller();
        await _visit(lines, [20, 40, 60]);
        await _mount(tester, lines, width: width, appearance: appearance);

        await tester.tap(find.byIcon(FluentIcons.bookmark_24_regular));
        await tester.pumpAndSettle();
        expect(lines.captureAnchor()!.line, 40);
        await tester.tap(_arrow());
        await tester.pumpAndSettle();
        expect(find.text('מיקום 20'), findsOneWidget);
        expect(find.text('מיקום 5'), findsOneWidget);
        final labelRect = tester.getRect(find.text('מיקום 20'));
        expect(labelRect.left, greaterThanOrEqualTo(0));
        expect(labelRect.right, lessThanOrEqualTo(width));
        expect(labelRect.top, greaterThanOrEqualTo(0));
        expect(labelRect.bottom, lessThanOrEqualTo(900));

        await tester.tap(find.text('מיקום 5'));
        await tester.pumpAndSettle();
        expect(lines.captureAnchor()!.line, 5);
        for (final expected in [20, 40, 60]) {
          await lines.goForward();
          expect(lines.captureAnchor()!.line, expected);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('empty history disables both controls', (tester) async {
    final lines = _controller();
    await _mount(tester, lines);
    final button = tester.widget<BarSplitButton<int>>(
      find.byKey(const ValueKey('reader-back-location')),
    );
    expect(button.onPressed, isNull);
    expect(button.onArrowPressed, isNull);
    expect(button.entries, isEmpty);
  });

  testWidgets('keyboard opens and cancels English history', (tester) async {
    final lines = _controller();
    await lines.jumpToLine(20);
    await _mount(
      tester,
      lines,
      language: SettingsLanguage.english,
      describe: (_) => '   ',
    );
    final button = tester.widget<BarSplitButton<int>>(
      find.byKey(const ValueKey('reader-back-location')),
    );
    expect(button.menuTooltip, 'Previous locations in this sefer');
    Focus.of(tester.element(_arrow())).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Paragraph 6'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Paragraph 6'), findsNothing);
    expect(lines.captureAnchor()!.line, 20);
  });

  testWidgets(
    'a repeated place is listed once, at its newest occurrence (issue #8331)',
    (
      tester,
    ) async {
      final lines = _controller();
      await _visit(lines, [20, 5, 40]);
      await _mount(tester, lines);
      await tester.tap(_arrow());
      await tester.pumpAndSettle();
      expect(find.text('מיקום 5'), findsOneWidget);
      expect(find.text('מיקום 20'), findsOneWidget);
      await tester.tap(find.text('מיקום 5'));
      await tester.pumpAndSettle();
      expect(lines.captureAnchor()!.line, 5);
      // החזרה צעד אחר צעד לא מאבדת אף נקודה.
      await lines.goBack();
      expect(lines.captureAnchor()!.line, 20);
      await lines.goBack();
      expect(lines.captureAnchor()!.line, 5);
      expect(lines.backHistory.anchors, isEmpty);
    },
  );

  testWidgets('places that look the same are listed once (issue #8331)', (
    tester,
  ) async {
    var identify = false;
    final lines = _controller(
      historyEntryOf: (anchor) => identify ? (anchor.line < 30 ? 1 : 2) : null,
    );
    // 5, 10 ו-20 בפרק א, 40 בפרק ב: א, ב, א וגם א, א צמודים.
    await _visit(lines, [10, 40, 20, 50]);
    identify = true;
    await _mount(
      tester,
      lines,
      describe: (anchor) => anchor.line < 30 ? 'פרק א' : 'פרק ב',
    );
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    expect(find.text('פרק א'), findsOneWidget);
    expect(find.text('פרק ב'), findsOneWidget);
    await tester.tap(find.text('פרק ב'));
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, 40);
    for (final expected in [10, 5]) {
      await lines.goBack();
      expect(lines.captureAnchor()!.line, expected);
    }
    for (final expected in [10, 40, 20, 50]) {
      await lines.goForward();
      expect(lines.captureAnchor()!.line, expected);
    }
  });

  testWidgets('distinct headings with the same text remain selectable', (
    tester,
  ) async {
    const first = TocEntry(id: 1, bookId: 1, text: 'פרק א', level: 1);
    const second = TocEntry(id: 2, bookId: 1, text: 'פרק א', level: 1);
    final lines = _controller(
      historyEntryOf: (anchor) => anchor.line < 30 ? first : second,
    );
    await _visit(lines, [20, 40, 60]);
    await _mount(tester, lines, describe: (_) => 'פרק א');
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    expect(find.text('פרק א'), findsNWidgets(2));
    await tester.tap(find.text('פרק א').last);
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, 20);
  });

  testWidgets('opening reads the current middle entries', (tester) async {
    final lines = _controller();
    await _visit(lines, [20, 40, 60]);
    await _mount(tester, lines);
    final saved = lines.historyToJson()!;
    saved['back'] = [
      const ReadingAnchor(line: 5).toJson(),
      const ReadingAnchor(line: 30).toJson(),
      const ReadingAnchor(line: 40).toJson(),
    ];
    lines.restoreHistory(saved);
    await tester.pump();
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    expect(find.text('מיקום 20'), findsNothing);
    expect(find.text('מיקום 30'), findsOneWidget);
    await tester.tap(find.text('מיקום 30'));
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, 30);
  });

  testWidgets('history reopens while the reader is still navigating', (
    tester,
  ) async {
    final lines = _controller();
    await _visit(lines, [20, 40, 60]);
    final pending = Completer<void>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete();
    });
    lines.externalNavigator = (line) async {
      if (line == 40) await pending.future;
    };
    await _mount(tester, lines);
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    await tester.tap(find.text('מיקום 40'));
    await tester.pumpAndSettle();

    expect(lines.captureAnchor()!.line, 40);
    expect(pending.isCompleted, isFalse);
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    expect(find.text('מיקום 20'), findsOneWidget);
    pending.complete();
  });

  testWidgets('navigation invalidates an open menu', (tester) async {
    final lines = _controller();
    await _visit(lines, [20, 40]);
    await _mount(tester, lines);
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    await lines.jumpToLine(60);
    await tester.pump();
    final saved = lines.historyToJson();
    await tester.tap(find.text('מיקום 5'));
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, 60);
    expect(lines.historyToJson(), saved);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a different reader ignores the old menu', (tester) async {
    final old = _controller();
    final next = _controller();
    await _visit(old, [20, 40]);
    await _visit(next, [100, 200]);
    final current = await _mount(tester, old);
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    current.value = next;
    await tester.pump();
    await tester.tap(find.text('מיקום 5'));
    await tester.pumpAndSettle();
    expect(old.captureAnchor()!.line, 40);
    expect(next.captureAnchor()!.line, 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a disposed button ignores its old menu', (tester) async {
    final lines = _controller();
    await _visit(lines, [20, 40]);
    final current = await _mount(tester, lines);
    await tester.tap(_arrow());
    await tester.pumpAndSettle();
    current.value = null;
    await tester.pump();
    await tester.tap(find.text('מיקום 5'));
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, 40);
    expect(tester.takeException(), isNull);
  });
}
