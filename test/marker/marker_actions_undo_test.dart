import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';
import 'marker_test_helpers.dart';

const _line = 'בראשית ברא אלהים את השמים ואת הארץ';

void main() {
  late MarkerDatabase db;
  late MarkerRepository repository;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    MarkerSettings.instance.reload();
    db = openTestMarkerStore().db;
    repository = MarkerRepository(
      database: db,
      changes: MarkerChanges.instance,
    );
  });

  tearDown(() {
    UiSnack.hide();
    db.close();
  });

  // הודעת הביטול נסגרת כמו שאר הודעות הביטול באפליקציה, ואינה מסתירה את
  // הטקסט שבקורא חצי דקה.
  testWidgets('the undo toast after erasing a mark closes like other undos', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')], text: 'אלהים'),
    ]);
    await MarkerActions(repository: repository).remove(['a']);
    await tester.pump();
    expect(find.text(MarkerMessages.removed(1)), findsOneWidget);
    expect(find.text(MarkerMessages.undo), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text(MarkerMessages.removed(1)), findsNothing);
  });

  testWidgets('undo brings the erased mark back', (tester) async {
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _line, 'אלהים')], text: 'אלהים'),
    ]);
    await MarkerActions(repository: repository).remove(['a']);
    await tester.pump();
    await tester.tap(find.text(MarkerMessages.undo));
    await tester.pumpAndSettle();
    expect(await repository.get('a'), isNotNull);
    expect(find.text(MarkerMessages.restored), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });
}
