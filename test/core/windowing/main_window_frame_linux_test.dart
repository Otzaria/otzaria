import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

import '../../test_helpers/fake_native_window.dart';

void main() {
  // ב-window_manager 0.7.2 המסגרת הזיזה את התוכן בפיקסל והקטינה אותו בשניים.
  testWidgets('המסגרת בלינוקס לא מזיזה ולא מקטינה את התוכן', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => VirtualWindowFrame(
          window: FakeNativeWindow(),
          borderColor: Colors.transparent,
          child: child!,
        ),
        home: const SizedBox.expand(key: Key('content')),
      ),
    );

    expect(
      tester.getRect(find.byKey(const Key('content'))),
      tester.getRect(find.byType(VirtualWindowFrame)),
    );
  }, skip: !Platform.isLinux);
}
