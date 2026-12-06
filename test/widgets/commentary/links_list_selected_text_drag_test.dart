import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';

import '../../test_helpers/stub_settings_bloc.dart';

class _Link extends Link {
  _Link(String title)
    : super(
        heRef: '$title, א',
        index1: 1,
        path2: title,
        index2: 1,
        connectionType: LinkTypes.mesoratHashas,
      );

  @override
  Future<String> get content => Future.value('תוכן קישור לגרירה החוצה');

  @override
  Future<String> get displayReference => Future.value(fallbackDisplayReference);
}

/// גרירת טקסט נבחר החוצה (#3921) חסרה גם בחלונית הקישורים (issue #6780).
void main() {
  setUp(
    () =>
        BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
            null,
  );
  tearDown(BookProtectionRepository.instance.debugReset);

  testWidgets('טקסט נבחר בקישור פתוח נגרר החוצה כמו בקורא', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    final link = _Link('ספר קישור');
    CommentaryService.seedEraCache({link.path2: CommentaryEra.other});

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: LinksListView(
              displayProfile: const TextDisplayProfile(
                anchorMarkers: MarkVisibility.hide,
              ),
              links: [link],
              chipSourceLinks: [link],
              openBookTitle: 'ספר מקור',
              selectedLinkTypes: const {},
              onSelectedLinkTypesChanged: (_) {},
              openBookCallback: (_) {},
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(ExpansionTile),
        matching: find.text(link.path2),
      ),
    );
    await tester.pumpAndSettle();

    final regionFinder = find.byType(SelectedTextDragRegion);
    expect(
      regionFinder,
      findsOneWidget,
      reason: 'חלונית הקישורים צריכה לאפשר גרירה החוצה כמו הקורא',
    );
    tester
        .state<SelectableRegionState>(
          find.descendant(
            of: regionFinder,
            matching: find.byType(SelectableRegion),
          ),
        )
        .selectAll();
    await tester.pumpAndSettle();
    final region = tester.widget<SelectedTextDragRegion>(regionFinder);
    final selected = region.selectedText();
    expect(selected, contains('תוכן קישור לגרירה'));
    final prepare = region.captureContent(selected!)!;
    final content = await tester.runAsync(prepare);
    debugDefaultTargetPlatformOverride = null;
    expect(content?.plainText, contains('תוכן קישור לגרירה'));
  });
}
