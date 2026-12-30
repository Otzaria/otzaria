import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/panels/library_settings_panel.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

/// גיליון הגדרות הספרייה שעולה מתחתית החלונית.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  final gear = find.byTooltip('הגדרות הספרייה');
  final content = find.byType(LibrarySettingsPanel);
  final sheet = find
      .ancestor(
        of: content,
        matching: find.byWidgetPredicate(
          (w) => w is Material && w.elevation == AppTokens.elevation2,
        ),
      )
      .first;

  Future<LibraryPanelHarness> pump(
    WidgetTester tester, {
    bool isLibraryEmpty = false,
  }) => LibraryPanelHarness.live(
    tester,
    library: panelLibrary([
      panelCategory('הלכה', books: (_) => [TextBook(title: 'ספר')]),
    ]),
    options: PanelOptions(isLibraryEmpty: isLibraryEmpty),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(content, findsOneWidget);
  }

  /// גורר את הכותרת כלפי מטה ב-[share] מגובה הגיליון, בלי לשחרר.
  Future<TestGesture> dragDown(WidgetTester tester, double share) async {
    final rect = tester.getRect(sheet);
    final gesture = await tester.startGesture(
      rect.topCenter + const Offset(0, 20),
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, rect.height * share / 10));
      await tester.pump(const Duration(milliseconds: 40));
    }
    return gesture;
  }

  testWidgets('גרירה קצרה חוזרת למקום, ארוכה סוגרת', (tester) async {
    final harness = await pump(tester);
    await open(tester);
    final rest = tester.getRect(sheet);
    for (final (share, closes) in [(0.3, false), (0.7, true)]) {
      final gesture = await dragDown(tester, share);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
      if (closes) {
        expect(content, findsNothing);
      } else {
        expect(tester.getRect(sheet), rest);
      }
    }
    expect(harness.panels.isOpen, isTrue);
  }, variant: _desktop);

  testWidgets('לחיצה על ההחשכה סוגרת רק את הגיליון', (tester) async {
    final harness = await pump(tester);
    await open(tester);
    await tester.tapAt(tester.getRect(sheet).topCenter - const Offset(0, 10));
    await tester.pumpAndSettle();
    expect(content, findsNothing);
    expect(harness.panels.isOpen, isTrue);
  }, variant: _desktop);

  testWidgets('Esc באמצע גרירה סוגר, גם כשהגרירה נמשכת', (tester) async {
    await pump(tester);
    await open(tester);
    final gesture = await dragDown(tester, 0.6);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 30));
    await gesture.moveBy(const Offset(0, 5));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(content, findsNothing);
  }, variant: _desktop);

  testWidgets('Tab עובר בין הפקדים בכל פתיחה של הגיליון', (tester) async {
    await pump(tester);
    for (final opening in ['ראשונה', 'שנייה']) {
      await open(tester);
      final focused = <FocusNode>{};
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final node = FocusManager.instance.primaryFocus!;
        if (node is! FocusScopeNode) focused.add(node);
      }
      expect(focused.length, greaterThan(2), reason: 'פתיחה $opening');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(content, findsNothing);
    }
  }, variant: _desktop);

  testWidgets('בלי ספרייה אין לחצן הגדרות, ו-Esc סוגר את החלונית', (
    tester,
  ) async {
    final harness = await pump(tester, isLibraryEmpty: true);
    expect(gear, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(harness.panels.isOpen, isFalse);
  }, variant: _desktop);

  testWidgets('מעבר לספרייה ריקה מבטל גם את מצב הגיליון', (tester) async {
    final harness = await pump(tester);
    await open(tester);
    harness.navigation.show(
      harness.navigation.state.copyWith(isLibraryEmpty: true),
    );
    await tester.pumpAndSettle();
    expect(content, findsNothing);
    expect(harness.panels.isOpen, isTrue);

    harness.navigation.show(
      harness.navigation.state.copyWith(isLibraryEmpty: false),
    );
    await tester.pumpAndSettle();
    expect(content, findsNothing);
  }, variant: _desktop);
}
