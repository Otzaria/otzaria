import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/view/external_result_title_row.dart';
import 'package:otzaria/widgets/controls/copy_feedback.dart';

Widget _host({Future<bool> Function()? onCopy}) => MaterialApp(
  home: Scaffold(
    body: CopyFeedbackBuilder(
      copyIdentity: const Object(),
      onCopy: onCopy,
      builder: (context, icon, onPressed) => IconButton(
        icon: AnimatedSwapIcon(icon),
        tooltip: 'העתק',
        onPressed: onPressed,
      ),
    ),
  ),
);

Finder _icon(IconData data) => find.byWidgetPredicate(
  (w) => w is Icon && w.icon == data,
  description: 'icon $data',
);

void main() {
  testWidgets('כרטיס ספק חיצוני מציג V רק לאחר אישור מהלוח', (tester) async {
    final write = Completer<void>();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) {
      return call.method == 'Clipboard.setData'
          ? write.future
          : Future<Object?>.value();
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(_externalResult('גזיר ראשון'));
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.checkmark_24_regular), findsNothing);

    write.complete();
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.checkmark_24_regular), findsOneWidget);
    await tester.pump(copyFeedbackHold);
    await tester.pumpAndSettle();
  });

  testWidgets('כתיבה שנכשלה ללוח אינה מציגה סימון הצלחה', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'clipboard-unavailable');
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(_externalResult('גזיר ראשון'));
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.checkmark_24_regular), findsNothing);
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('תוצאה חדשה באותה שורה לא יורשת את ה־V', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async {
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(_externalResult('גזיר ראשון'));
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.checkmark_24_regular), findsOneWidget);

    await tester.pumpWidget(_externalResult('גזיר שני'));
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.checkmark_24_regular), findsNothing);
    await tester.pump(copyFeedbackHold);
  });

  testWidgets('אחרי העתקה מוצג V וחוזר לסמל ההעתקה אחרי השהיה', (tester) async {
    var copies = 0;
    await tester.pumpWidget(
      _host(
        onCopy: () async {
          copies++;
          return true;
        },
      ),
    );
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(copies, 1);
    expect(_icon(FluentIcons.checkmark_24_regular), findsOneWidget);
    expect(_icon(FluentIcons.copy_24_regular), findsNothing);

    await tester.pump(copyFeedbackHold);
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);
    expect(_icon(FluentIcons.checkmark_24_regular), findsNothing);
  });

  testWidgets('לחיצה חוזרת בזמן ה־V מאריכה את ההשהיה ומעתיקה שוב', (
    tester,
  ) async {
    var copies = 0;
    await tester.pumpWidget(
      _host(
        onCopy: () async {
          copies++;
          return true;
        },
      ),
    );

    await tester.tap(find.byType(IconButton));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.tap(find.byType(IconButton));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(copies, 2);
    expect(_icon(FluentIcons.checkmark_24_regular), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(_icon(FluentIcons.copy_24_regular), findsOneWidget);
  });

  testWidgets('בלי onCopy הכפתור מושבת', (tester) async {
    await tester.pumpWidget(_host());
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });

  testWidgets('הסרת הכפתור בזמן ה־V לא משאירה טיימר פעיל', (tester) async {
    await tester.pumpWidget(_host(onCopy: () async => true));
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
  });
}

Widget _externalResult(String snippet) => MaterialApp(
  home: Scaffold(
    body: ExternalResultTitleRow(
      title: 'ספר',
      hitCount: 1,
      sourceTag: '',
      copyText: snippet,
    ),
  ),
);
