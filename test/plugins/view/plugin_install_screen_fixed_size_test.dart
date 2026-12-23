// issue #7943: בעדכון כמה תוספים ברצף נפתח דיאלוג אישור לכל תוסף. גובה הדיאלוג
// היה לפי מספר ההרשאות, ולכן כפתור "עדכן"/"התקן" זז ממקומו בין תוסף לתוסף.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/view/plugin_install_screen.dart';

const _manyPermissions = [
  'library.books.read',
  'library.content.read',
  'search.fulltext.read',
  'reader.open',
  'reader.highlight',
  'bookmarks.read',
  'workspace.read',
  'clipboard.read',
];

Finder get _dialogSurface => find
    .descendant(of: find.byType(Dialog), matching: find.byType(Material))
    .first;

Future<void> _open(
  WidgetTester tester, {
  required List<String> permissions,
  String? previousVersion,
  Size size = const Size(1536, 864),
  String description = 'כלי עזר לעבודה עם התוכנה.',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final manifest = PluginManifest.fromJson({
    'id': 'fixed.size.example',
    'name': 'תוסף לדוגמה',
    'version': '2.0.0',
    'entrypoint': 'index.html',
    'author': 'צוות הפיתוח',
    'description': description,
    'permissions': permissions,
  });

  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('he'),
      supportedLocales: const [Locale('he')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => PluginInstallScreen(
                manifest: manifest,
                tempDirPath: '',
                previousVersion: previousVersion,
                onConfirm: (_) {},
                onCancel: () {},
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
}

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.text('ביטול'));
  await tester.pumpAndSettle();
  expect(find.byType(PluginInstallScreen), findsNothing);
}

void main() {
  for (final update in [false, true]) {
    final confirmLabel = update ? 'עדכן' : 'התקן';
    testWidgets('כפתור "$confirmLabel" באותו מקום לכל מספר הרשאות', (
      tester,
    ) async {
      Rect? confirmRect;
      Rect? cancelRect;
      Rect? surfaceRect;
      for (final count in [0, 1, 5, _manyPermissions.length]) {
        await _open(
          tester,
          permissions: _manyPermissions.take(count).toList(),
          previousVersion: update ? '1.0.0' : null,
        );
        final confirm = tester.getRect(find.text(confirmLabel));
        final cancel = tester.getRect(find.text('ביטול'));
        final surface = tester.getRect(_dialogSurface);
        expect(find.text(confirmLabel).hitTestable(), findsOneWidget);
        if (confirmRect == null) {
          confirmRect = confirm;
          cancelRect = cancel;
          surfaceRect = surface;
        } else {
          expect(confirm, confirmRect, reason: '$count הרשאות');
          expect(cancel, cancelRect, reason: '$count הרשאות');
          expect(surface, surfaceRect, reason: '$count הרשאות');
        }
        expect(tester.takeException(), isNull);
        await _close(tester);
      }
    });
  }

  testWidgets('תיאור ארוך והרשאות רבות נגללים בתוך הגובה הקבוע', (
    tester,
  ) async {
    await _open(tester, permissions: const []);
    final confirmRect = tester.getRect(find.text('התקן'));
    await _close(tester);

    await _open(
      tester,
      permissions: _manyPermissions,
      description: List.filled(20, 'תיאור ארוך של התוסף.').join('\n'),
    );
    expect(tester.getRect(find.text('התקן')), confirmRect);
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('בחלון נמוך הדיאלוג נכנס לחלון והכפתורים נגישים', (
    tester,
  ) async {
    const size = Size(800, 420);
    await _open(tester, permissions: _manyPermissions, size: size);
    final surface = tester.getRect(_dialogSurface);
    expect(surface.top, greaterThanOrEqualTo(0));
    expect(surface.bottom, lessThanOrEqualTo(size.height));
    expect(find.text('התקן').hitTestable(), findsOneWidget);
    expect(find.text('ביטול').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
