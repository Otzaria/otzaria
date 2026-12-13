import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(() {
    LinkPreviewOverlay.dismiss();
    LibraryProviderManager.instance.resetForTesting();
  });

  List<Link> links(int count, {String path2 = 'מפרש.txt'}) {
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: const {},
      providers: [_FakeProvider()],
    );
    return [
      for (var i = 1; i <= count; i++)
        Link(
          heRef: 'קטע $i',
          index1: 1,
          path2: path2,
          index2: i,
          connectionType: 'commentary',
        ),
    ];
  }

  Future<void> mount(
    WidgetTester tester,
    List<Link> links, {
    VoidCallback? onOpen,
    double height = 300,
  }) async {
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: StubSettingsBloc(SettingsState.initial()),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 380,
                height: height,
                child: CommentatorLinksPreview(
                  links: links,
                  onOpen: onOpen ?? () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  int built(WidgetTester tester) =>
      tester.widgetList(find.byType(LinkHoverPreviewContent)).length;

  testWidgets('קטע בודד מוצג ישירות, בלי כפתור "הצג עוד"', (tester) async {
    await mount(tester, links(1));

    expect(built(tester), 1);
    expect(find.textContaining('הצג עוד'), findsNothing);
  });

  testWidgets('מאות קטעים: נבנים רק הראשונים, והשאר נטענים בלחיצה', (
    tester,
  ) async {
    await mount(tester, links(300));

    expect(built(tester), kCommentatorPreviewInitialCount);
    expect(find.text('הצג עוד (297)'), findsOneWidget);

    await tester.ensureVisible(find.text('הצג עוד (297)'));
    await tester.tap(find.text('הצג עוד (297)'));
    await settle(tester);

    expect(
      built(tester),
      kCommentatorPreviewInitialCount + kCommentatorPreviewStep,
    );
  });

  testWidgets('הרשימה גוללת בתוך גובה החלונית ואינה גדלה אחריה', (
    tester,
  ) async {
    await mount(tester, links(40));

    final panel = find.byType(CommentatorLinksPreview);
    expect(tester.getSize(panel).height, 300);
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    await tester.tap(find.text('הצג עוד (37)'), warnIfMissed: false);
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await settle(tester);
    await tester.tap(find.textContaining('הצג עוד'));
    await settle(tester);

    expect(tester.getSize(panel).height, 300);
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('בחלונית התפריט האמיתית הגובה מוגבל והתוכן גולל', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final many = links(300);
    late BuildContext hostContext;
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: StubSettingsBloc(SettingsState.initial()),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );

    LinkPreviewOverlay.showBesideMenuItem(
      hostContext,
      contentBuilder: (_) =>
          CommentatorLinksPreview(links: many, onOpen: () {}),
      itemGlobalRect: const Rect.fromLTWH(500, 100, 120, 30),
      minWidth: 0,
    );
    await settle(tester);
    await settle(tester);

    final panel = find
        .ancestor(
          of: find.byType(CommentatorLinksPreview),
          matching: find.byType(Material),
        )
        .first;
    expect(tester.getSize(panel).height, lessThanOrEqualTo(360));
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(CommentatorLinksPreview),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(built(tester), kCommentatorPreviewInitialCount);
  });

  testWidgets('אחרי הצגת כולם הכפתור נעלם', (tester) async {
    const total = kCommentatorPreviewInitialCount + kCommentatorPreviewStep;
    await mount(tester, links(total), height: 2000);

    await tester.tap(find.textContaining('הצג עוד'));
    await settle(tester);

    expect(built(tester), total);
    expect(find.textContaining('הצג עוד'), findsNothing);
  });

  testWidgets('כותרת קטע קוראת ל-onOpen', (tester) async {
    var opened = 0;
    await mount(tester, links(2), onOpen: () => opened++);

    await tester.tap(find.byType(InkWell).first);
    await tester.pump();

    expect(opened, 1);
  });
}

// אנימציית הטעינה של התוכן אינסופית, ולכן pumpAndSettle אינו מסתיים.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

class _FakeProvider implements LibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async =>
      'תוכן הקטע ${link.index2}. ' * 30;

  @override
  String get displayName => 'Fake';
  @override
  bool get isInitialized => true;
  @override
  int get priority => 0;
  @override
  String get providerId => 'fake';
  @override
  String get sourceIndicator => 'T';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
