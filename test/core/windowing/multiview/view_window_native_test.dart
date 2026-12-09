@TestOn('windows')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/multiview/view_window_native.dart';
import 'package:win32/win32.dart';

void main() {
  group('frameProblem (#6970)', () {
    const ok = {
      'applied': true,
      'subclassed': true,
      'clientTop': 1,
      'captionHeight': 23,
    };

    test('מסגרת בלי כותרת אינה בעיה', () {
      expect(Win32ViewWindowNative.frameProblem(ok, applying: true), isNull);
      expect(
        Win32ViewWindowNative.frameProblem({...ok, 'clientTop': 8}),
        isNull,
      );
    });

    test('כשל בהתקנה מחזיר את הסיבה של ה-runner', () {
      expect(
        Win32ViewWindowNative.frameProblem({
          ...ok,
          'applied': false,
          'reason': 'not_dart_window',
        }, applying: true),
        'not applied: not_dart_window',
      );
    });

    test('כותרת מערכת גלויה למרות ההתקנה', () {
      expect(
        Win32ViewWindowNative.frameProblem({...ok, 'clientTop': 31}),
        'caption-sized top inset',
      );
    });

    test('חלון בלי ה-hook, ותשובה ישנה או ריקה', () {
      expect(
        Win32ViewWindowNative.frameProblem({...ok, 'subclassed': false}),
        'frame hook missing',
      );
      expect(
        Win32ViewWindowNative.frameProblem(true, applying: true),
        'unexpected reply: true',
      );
      // חלון שנסגר לפני הבדיקה אינו בעיה במסגרת.
      expect(Win32ViewWindowNative.frameProblem(const {}), isNull);
      // ממוזער: ה-runner מחזיר בלי מידות.
      expect(
        Win32ViewWindowNative.frameProblem({'applied': true}, applying: true),
        isNull,
      );
    });

    test('כשל במדידה נרשם בלי להסיק ממנה על הכותרת', () {
      expect(
        Win32ViewWindowNative.frameProblem({
          'measurementError': 'window coordinates',
        }, requireHook: false),
        'measurement failed: window coordinates',
      );
    });

    test('הראשי (#7011): בלי hook, רק הכותרת נבדקת', () {
      // מוגדל ב-150%: גבול של 12 מתחת לכותרת של 34 תקין; 46 — כותרת חזרה.
      const main = {'subclassed': false, 'captionHeight': 34};
      expect(
        Win32ViewWindowNative.frameProblem({
          ...main,
          'clientTop': 12,
        }, requireHook: false),
        isNull,
      );
      expect(
        Win32ViewWindowNative.frameProblem({
          ...main,
          'clientTop': 46,
        }, requireHook: false),
        'caption-sized top inset',
      );
    });
  });

  test(
    'startDragging שולח את SC_MOVE של window_manager ולא WM_NCLBUTTONDOWN',
    () {
      // הכול סינכרוני: חלון ותור ההודעות שייכים ל-thread של הקריאה.
      final className = 'STATIC'.toNativeUtf16();
      final msg = calloc<MSG>();
      final hwnd = CreateWindowEx(
        const WINDOW_EX_STYLE(0),
        PCWSTR(className),
        null,
        const WINDOW_STYLE(0),
        0,
        0,
        0,
        0,
        HWND_MESSAGE,
        null,
        null,
        null,
      ).value;
      try {
        expect(hwnd.address, isNot(0));
        const Win32ViewWindowNative().startDragging(hwnd.address);

        expect(PeekMessage(msg, hwnd, 0, 0, PM_REMOVE), isTrue);
        expect(msg.ref.message, WM_SYSCOMMAND);
        expect(msg.ref.wParam, SC_MOVE | HTCAPTION);
        expect(Win32ViewWindowNative.dragCommand, 0xF012);
        expect(PeekMessage(msg, hwnd, 0, 0, PM_REMOVE), isFalse);
      } finally {
        DestroyWindow(hwnd);
        calloc
          ..free(msg)
          ..free(className);
      }
    },
  );
}
