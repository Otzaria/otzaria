// #8357: בחלונית הקופצת של מפרש (ריחוף על סימן) הגלילה לא חלקה — "השורות לא
// נגללות באותו זמן, כל שורה נעצרת לחלקיק שנייה בזמן אחר". מנוע הציור מעגל
// כל שורת טקסט לפיקסל פיזי שלם בנפרד; כשהגלילה נעצרת על חלקי פיקסל וקווי
// הבסיס של השורות נופלים על שברים שונים (בהגדלת מסך 125%/150%), כל שורה
// קופצת לפיקסל הבא ברגע אחר. הבדיקה גוללת את גוף החלונית בצעדים של חלקי
// פיקסל ומוודאת שבכל צעד כל השורות זזות באותו מספר פיקסלים פיזיים — גם
// בחלונית ההערה המוטמעת, שנפתחת באותו אופן בריחוף על סימן הערה.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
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

  final longText = List.filled(120, 'מילה ארוכה').join(' ');

  /// מציג חלונית בהגדלת מסך [dpr] דרך [show], גולל את גופה בצעדים של חלקי
  /// פיקסל ובודק שבכל צעד כל שורות הטקסט זזו באותו מספר פיקסלים פיזיים.
  Future<void> expectLinesMoveTogether(
    WidgetTester tester,
    double dpr,
    void Function(BuildContext context) show,
  ) async {
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = Size(1000 * dpr, 700 * dpr);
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
    show(hostContext);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final body = tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('link-preview-panel')),
            matching: find.byType(Scrollable),
          ),
        )
        .singleWhere((s) => s.position.maxScrollExtent > 0);
    final paragraphs = <RenderParagraph>[];
    void collect(RenderObject node) {
      if (node is RenderParagraph) paragraphs.add(node);
      node.visitChildren(collect);
    }

    collect(body.context.findRenderObject()!);
    expect(paragraphs, isNotEmpty);

    // ראש כל שורה, בפיקסלים פיזיים, כפי שהמנוע מעגל אותו.
    List<int> lineRows() => [
      for (final p in paragraphs)
        for (final top in {
          for (final box in p.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: p.text.toPlainText().length,
            ),
          ))
            box.top,
        })
          // שורות שיושבות בדיוק על חצי פיקסל: שגיאת עיגול זעירה של
          // double לא תעגל אותן פעם למעלה ופעם למטה.
          (p.localToGlobal(Offset(0, top)).dy * dpr + 1e-6).round(),
    ];

    var previous = lineRows();
    expect(previous.length, greaterThan(4));
    final position = body.position;
    for (var step = 1; step <= 30; step++) {
      position.jumpTo(step * 0.2);
      await tester.pump();
      final rows = lineRows();
      final moves = {
        for (var i = 0; i < rows.length; i++) previous[i] - rows[i],
      };
      expect(
        moves,
        hasLength(1),
        reason:
            'בגלילה ל-${(step * 0.2).toStringAsFixed(1)} השורות זזו '
            'במרחקים שונים: $moves',
      );
      previous = rows;
    }
    await tester.pumpWidget(const SizedBox());
  }

  for (final dpr in [1.0, 1.25, 1.5]) {
    testWidgets(
      'גלילה בחלונית מפרש בריחוף: כל השורות זזות יחד (הגדלה $dpr)',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        LibraryProviderManager.instance.seedMappingsForTesting(
          mapping: const {},
          providers: [_FakeContentProvider(longText)],
        );
        await expectLinesMoveTogether(
          tester,
          dpr,
          (context) => LinkPreviewOverlay.show(
            context,
            link: Link(
              heRef: 'מפרש גלילה $dpr, 1',
              index1: 1,
              path2: 'מפרש גלילה $dpr',
              index2: 1,
              connectionType: 'commentary',
            ),
            globalPosition: const Offset(700, 100),
            hoverMode: true,
            displayProfile: TextDisplayProfile.defaults,
          ),
        );
      },
    );

    testWidgets(
      'גלילה בחלונית הערה בריחוף: כל השורות זזות יחד (הגדלה $dpr)',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        await expectLinesMoveTogether(
          tester,
          dpr,
          (context) => LinkPreviewOverlay.showContent(
            context,
            globalPosition: const Offset(700, 100),
            hoverMode: true,
            contentScrolls: true,
            contentBuilder: (_) => InlineBookNotePreviewContent(
              content: longText,
              displayProfile: TextDisplayProfile.defaults,
            ),
          ),
        );
      },
    );
  }
}

class _FakeContentProvider implements LibraryProvider {
  _FakeContentProvider(this.content);

  final String content;

  @override
  Future<String> getLinkContent(Link link) => Future.value(content);

  @override
  String get displayName => 'Fake';
  @override
  bool get isInitialized => true;
  @override
  int get priority => 0;
  @override
  String get providerId => 'fake';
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
