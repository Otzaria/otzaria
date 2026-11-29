import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/shortcut_invocation_source.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';

import '../helpers/memory_settings_cache.dart';

const _library = 'key-shortcut-open-library-browser';
const _reading = 'key-shortcut-open-reading-screen';

class _ObservableCache extends MemorySettingsCache {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    _changes.add(key);
  }

  Future<void> close() => _changes.close();
}

void main() {
  late _ObservableCache cache;
  final cubits = <TourCubit>[];

  TourCubit cubit() {
    final value = TourCubit(delayedTipSchedules: const []);
    cubits.add(value);
    return value;
  }

  void mouse(TourCubit cubit, String key, [int count = 1]) {
    for (var i = 0; i < count; i++) {
      cubit.recordShortcutInvocation(
        settingKey: key,
        source: ShortcutInvocationSource.mouse,
      );
    }
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    cache = _ObservableCache();
    await Settings.init(cacheProvider: cache);
  });

  tearDown(() async {
    for (final cubit in cubits) {
      if (!cubit.isClosed) await cubit.close();
    }
    cubits.clear();
    await cache.close();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (key, id) in [
    (_library, LiveTipId.libraryShortcutHint),
    ('key-shortcut-open-find-ref', LiveTipId.findRefShortcutHint),
    (_reading, LiveTipId.readingShortcutHint),
    ('key-shortcut-open-new-search', LiveTipId.searchShortcutHint),
    ('key-shortcut-open-more', LiveTipId.toolsShortcutHint),
    ('key-shortcut-open-settings', LiveTipId.settingsShortcutHint),
  ]) {
    test('הפעולה $key מציעה קיצור רק אחרי ההפעלה השלישית בעכבר', () {
      final value = cubit();
      mouse(value, key, 2);
      expect(value.state.activeLiveTipId, isNull);
      mouse(value, key);
      expect(value.state.activeLiveTipId, id);
    });
  }

  test('קיצור מאפס רק את הרצף של אותה פעולה', () {
    final value = cubit();
    mouse(value, _library, 2);
    mouse(value, _reading, 2);
    value.recordShortcutInvocation(
      settingKey: _library,
      source: ShortcutInvocationSource.shortcut,
    );
    mouse(value, _library, 2);
    expect(value.state.activeLiveTipId, isNull);
    mouse(value, _reading);
    expect(value.state.activeLiveTipId, LiveTipId.readingShortcutHint);
  });

  test('אחרי איפוס בקיצור נדרשות שוב שלוש לחיצות עכבר', () {
    final value = cubit();
    mouse(value, _library, 2);
    value.recordShortcutInvocation(
      settingKey: _library,
      source: ShortcutInvocationSource.shortcut,
    );
    mouse(value, _library, 2);
    expect(value.state.activeLiveTipId, isNull);
    mouse(value, _library);
    expect(value.state.activeLiveTipId, LiveTipId.libraryShortcutHint);
  });

  test('מקור אחר אינו משלים רצף עכבר', () {
    final value = cubit();
    mouse(value, _library, 2);
    for (var i = 0; i < 5; i++) {
      value.recordShortcutInvocation(
        settingKey: _library,
        source: ShortcutInvocationSource.other,
      );
    }
    expect(value.state.activeLiveTipId, isNull);
    mouse(value, _library);
    expect(value.state.activeLiveTipId, LiveTipId.libraryShortcutHint);
  });

  test('החלפת קיצור מתחילה רצף חדש, כולל החלפה חזרה', () async {
    final value = cubit();
    mouse(value, _library, 2);
    await Settings.setValue(_library, 'ctrl+alt+l');
    await Future<void>.delayed(Duration.zero);
    mouse(value, _library, 2);
    expect(value.state.activeLiveTipId, isNull);
    await Settings.setValue(_library, 'ctrl+l');
    await Future<void>.delayed(Duration.zero);
    mouse(value, _library, 2);
    expect(value.state.activeLiveTipId, isNull);
    mouse(value, _library);
    expect(value.state.activeLiveTipId, LiveTipId.libraryShortcutHint);
  });

  test('קיצור שבוטל אינו מוצע, וגם הצעה פעילה נסגרת', () async {
    final first = cubit();
    final second = cubit();
    mouse(first, _library, 3);
    expect(first.state.hasActiveLiveTip, isTrue);
    await Settings.setValue(_library, '');
    await Future<void>.delayed(Duration.zero);
    expect(first.state.hasActiveLiveTip, isFalse);
    mouse(second, _library, 10);
    expect(second.state.hasActiveLiveTip, isFalse);
  });

  test('החלפת הקיצור בחלון אחר סוגרת הצעה עם הערך הישן', () async {
    final value = cubit();
    mouse(value, _library, 3);
    await Settings.setValue(_library, 'ctrl+alt+l');
    await Future<void>.delayed(Duration.zero);
    expect(value.state.hasActiveLiveTip, isFalse);
  });

  test('המונים נפרדים בין שני חלונות פתוחים', () {
    final first = cubit();
    final second = cubit();
    mouse(first, _library, 2);
    mouse(second, _library);
    expect(first.state.hasActiveLiveTip, isFalse);
    expect(second.state.hasActiveLiveTip, isFalse);
    mouse(first, _library);
    expect(first.state.activeLiveTipId, LiveTipId.libraryShortcutHint);
    expect(second.state.hasActiveLiveTip, isFalse);
  });

  test('כיבוי חי בחלון אחד סוגר ומונע טיפים בחלונות שכבר פתוחים', () async {
    final first = cubit();
    final second = cubit();
    mouse(second, _library, 3);
    expect(second.state.hasActiveLiveTip, isTrue);
    first.dismissAllLiveTips();
    await Future<void>.delayed(Duration.zero);
    expect(second.state.hasActiveLiveTip, isFalse);
    expect(second.state.resolvedTips, LiveTipId.values.toSet());
    // פעולה שקיימת עוד לפני ההרחבה לא תחליף את '*' בפתרון טיפ בודד.
    await second.recordInteraction(
      TourInteraction(type: TourInteractionType.dictionaryUsed),
    );
    mouse(second, _reading, 3);
    final nextWindow = cubit();
    mouse(nextWindow, _library, 3);
    expect(second.state.hasActiveLiveTip, isFalse);
    expect(nextWindow.state.hasActiveLiveTip, isFalse);
    expect(
      Settings.getValue<String>(LiveTipStorage.resolvedTipsKey)!.split(','),
      contains('*'),
    );
  });

  test('סגירת טיפ נשמרת עבור הפעולה, בלי להשתיק פעולה אחרת', () async {
    final first = cubit();
    mouse(first, _library, 3);
    first.dismissLiveTip();
    await Future<void>.delayed(Duration.zero);
    final nextWindow = cubit();
    mouse(nextWindow, _library, 3);
    expect(nextWindow.state.hasActiveLiveTip, isFalse);
    mouse(nextWindow, _reading, 3);
    expect(nextWindow.state.activeLiveTipId, LiveTipId.readingShortcutHint);
  });

  test('הגבלת טיפ אחד בסשן נשמרת גם אחרי סגירה או שימוש בקיצור', () {
    final value = cubit();
    mouse(value, _library, 3);
    value.recordShortcutInvocation(
      settingKey: _library,
      source: ShortcutInvocationSource.shortcut,
    );
    expect(value.state.hasActiveLiveTip, isFalse);
    mouse(value, _reading, 3);
    mouse(value, _library, 3);
    expect(value.state.hasActiveLiveTip, isFalse);
  });

  test('סיור מודרך וטיפ פעיל אחר אינם נקטעים', () async {
    final guided = cubit()..start(libraryLoaded: true);
    mouse(guided, _library, 3);
    expect(guided.state.isActive, isTrue);
    expect(guided.state.hasActiveLiveTip, isFalse);
    final otherTip = cubit();
    await otherTip.recordInteraction(
      TourInteraction(type: TourInteractionType.linkHighlightShown),
    );
    expect(otherTip.state.activeLiveTipId, LiveTipId.linkHighlightHint);
    mouse(otherTip, _library, 3);
    expect(otherTip.state.activeLiveTipId, LiveTipId.linkHighlightHint);
  });

  test('אין הצעות מקלדת למובייל או למזהה פעולה לא מוכר', () {
    final value = cubit();
    mouse(value, 'unknown-action', 3);
    expect(value.state.hasActiveLiveTip, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    mouse(value, _library, 3);
    expect(value.state.hasActiveLiveTip, isFalse);
  });

  test('סגירת החלון מסירה את המנוי לשינויי הגדרות', () async {
    final value = cubit();
    expect(cache._changes.hasListener, isTrue);
    await value.close();
    expect(cache._changes.hasListener, isFalse);
    await Settings.setValue(_library, '');
  });
}
