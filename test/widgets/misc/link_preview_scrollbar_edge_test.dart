// #7500, סבב 2: בכל חלוניות התצוגה המקדימה שגופן גולל — תצוגת מפרש/קישור
// בריחוף על עוגן, ותצוגה לצד פריט בתפריט הקשר (קישורים בטקסט וב-PDF, מפרשים
// בתפריט) — פס הגלילה יושב בשולי החלונית ולא בתוך הריווח שלה, צמוד לטקסט.
// הכותרת והקו שמתחתיה נשארים מיושרים עם הטקסט.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentator_links_preview.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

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

  final longText = List.filled(80, 'מילה ארוכה').join(' ');

  /// [path2] ייחודי לכל בדיקה — התוכן נשמר במטמון לפי היעד.
  List<Link> links(String path2, int count) {
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: const {},
      providers: [_FakeContentProvider(longText)],
    );
    return [
      for (var i = 1; i <= count; i++)
        Link(
          heRef: '$path2, $i',
          index1: 1,
          path2: path2,
          index2: i,
          connectionType: 'commentary',
        ),
    ];
  }

  Future<BuildContext> mountHost(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);
    late BuildContext hostContext;
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        value: StubSettingsBloc(SettingsState.initial()),
        child: MaterialApp(
          scrollBehavior: const EdgeScrollbarBehavior.right(),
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
    return hostContext;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Rect panelRect(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byKey(const ValueKey('link-preview-panel')),
          matching: find.byType(Material),
        )
        .first,
  );

  /// הקצה הימני של האגודל בכל אזור גלילה שיש בו מה לגלול.
  List<double> scrollingThumbRights(WidgetTester tester) {
    final rights = <double>[];
    for (final state in tester.stateList<ScrollableState>(
      find.descendant(
        of: find.byKey(const ValueKey('link-preview-panel')),
        matching: find.byType(Scrollable),
      ),
    )) {
      if (state.position.maxScrollExtent <= 0) continue;
      // הפס של אזור הגלילה נבנה בתוכו (ScrollBehavior.buildScrollbar), לפני
      // אזורי גלילה פנימיים.
      final bar = tester
          .renderObjectList<RenderCustomPaint>(
            find.descendant(
              of: find.byWidget(state.widget),
              matching: find.byType(CustomPaint),
            ),
          )
          .firstWhere((r) => r.foregroundPainter is ScrollbarPainter);
      final painter = bar.foregroundPainter! as ScrollbarPainter;
      rights.add(
        bar.localToGlobal(Offset(bar.size.width, 0)).dx -
            painter.crossAxisMargin,
      );
    }
    return rights;
  }

  void expectEdgeLayout(
    WidgetTester tester, {
    required double padding,
    required int scrollingBars,
  }) {
    final panel = panelRect(tester);
    final thumbs = scrollingThumbRights(tester);
    expect(thumbs, hasLength(scrollingBars), reason: 'אין מה לגלול');
    for (final thumbRight in thumbs) {
      expect(
        panel.right - thumbRight,
        AppTokens.scrollbarMargin,
        reason: 'האגודל רחוק משולי החלונית',
      );
    }
    final bodies = tester.widgetList<SmartTextWidget>(
      find.descendant(
        of: find.byKey(const ValueKey('link-preview-panel')),
        matching: find.byType(SmartTextWidget),
      ),
    );
    expect(bodies, isNotEmpty);
    for (final body in bodies) {
      final rect = tester.getRect(find.byWidget(body));
      // הטקסט שומר על ריווח החלונית משני הצדדים.
      expect(panel.right - rect.right, padding, reason: 'ריווח הטקסט');
      expect(rect.left - panel.left, padding);
      // האגודל לא נוגע בטקסט.
      for (final thumbRight in thumbs) {
        expect(
          thumbRight - AppTokens.scrollbarThickness - rect.right,
          greaterThanOrEqualTo(AppTokens.scrollbarContentGap),
        );
      }
    }
    // הכותרת והקו מתחתיה מיושרים עם הטקסט.
    for (final divider in tester.widgetList<Divider>(
      find.descendant(
        of: find.byKey(const ValueKey('link-preview-panel')),
        matching: find.byType(Divider),
      ),
    )) {
      final rect = tester.getRect(find.byWidget(divider));
      expect(panel.right - rect.right, padding, reason: 'הקו מתחת לכותרת');
      expect(rect.left - panel.left, padding);
    }
  }

  testWidgets(
    'תצוגת קישור בריחוף על עוגן: הפס בשולי החלונית',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final context = await mountHost(tester);
      LinkPreviewOverlay.show(
        context,
        link: links('מפרש ריחוף', 1).single,
        globalPosition: const Offset(700, 100),
        displayProfile: TextDisplayProfile.defaults,
      );
      await settle(tester);
      expectEdgeLayout(tester, padding: AppTokens.spaceMD, scrollingBars: 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'תצוגת קישור לצד פריט בתפריט: הפס בשולי החלונית',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final context = await mountHost(tester);
      final link = links('מפרש תפריט', 1).single;
      LinkPreviewOverlay.showBesideMenuItem(
        context,
        contentBuilder: (_) => LinkHoverPreviewContent(
          link: link,
          onOpen: () {},
          displayProfile: TextDisplayProfile.defaults,
        ),
        itemGlobalRect: const Rect.fromLTWH(600, 100, 200, 32),
        minWidth: 200,
      );
      await settle(tester);
      expectEdgeLayout(tester, padding: AppTokens.spaceSMD, scrollingBars: 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'כמה קטעי מפרש לצד פריט בתפריט: הפס בשולי החלונית',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final context = await mountHost(tester);
      final commentatorLinks = links('מפרש קטעים', 3);
      LinkPreviewOverlay.showBesideMenuItem(
        context,
        contentBuilder: (_) =>
            CommentatorLinksPreview(links: commentatorLinks, onOpen: (_) {}),
        itemGlobalRect: const Rect.fromLTWH(600, 100, 200, 32),
        minWidth: 200,
      );
      await settle(tester);
      expectEdgeLayout(tester, padding: AppTokens.spaceSMD, scrollingBars: 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'תצוגת קישור בטעינה: מחוון הטעינה במרכז החלונית',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final context = await mountHost(tester);
      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: const {},
        providers: [_FakeContentProvider(null)],
      );
      LinkPreviewOverlay.show(
        context,
        link: Link(
          heRef: 'מפרש בטעינה, 1',
          index1: 1,
          path2: 'מפרש בטעינה',
          index2: 1,
          connectionType: 'commentary',
        ),
        globalPosition: const Offset(700, 100),
        displayProfile: TextDisplayProfile.defaults,
      );
      await settle(tester);
      final panel = panelRect(tester);
      final indicator = tester.getRect(find.byType(LoadingIndicator));
      expect(indicator.center.dx, closeTo(panel.center.dx, 0.5));
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _FakeContentProvider implements LibraryProvider {
  _FakeContentProvider(this.content);

  /// `null` — התוכן לא נטען לעולם (מצב טעינה).
  final String? content;

  @override
  Future<String> getLinkContent(Link link) =>
      content == null ? Completer<String>().future : Future.value(content);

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
  Future<void> initialize() async {}
  @override
  Future<Set<String>> getAvailableBookTitles() async => const {};
  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      false;
  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => null;
  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];
  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) => throw UnimplementedError();
  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];
  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
}
