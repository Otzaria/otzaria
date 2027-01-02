import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../helpers/key_chords.dart';

/// רגרסיה לבאג החיתוך: כש'הערות' פעיל לצד מפרשים, חלונית "הערות + מפרשים"
/// חילקה את הגובה 50/50 (Flexible+Expanded שניהם flex:1), כך שרשימת המפרשים
/// קיבלה רק חצי מהגובה ונותר חלל ריק מתחתיה. התיקון: "הערות" מוגבל לגובה
/// התוכן שלו (עד ~45%), והמפרשים מקבלים את כל השאר. הבדיקה מודדת את גובה ה-
/// ScrollablePositionedList של המפרשים ומוודאת שהוא תופס את רוב הגובה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late StubTextBookBloc textBookBloc;
  late _TestSettingsBloc settingsBloc;

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): FakeCommentaryLibraryProvider(),
      },
      providers: [FakeCommentaryLibraryProvider()],
    );

    textBookBloc = StubTextBookBloc(_loadedStateWithNotesAndCommentary());
    settingsBloc = _TestSettingsBloc(SettingsState.initial());
  });

  tearDown(() async {
    await textBookBloc.close();
    await settingsBloc.close();
    LibraryProviderManager.instance.resetForTesting();
  });

  testWidgets(
    'הערות פעיל + מפרשים: רשימת המפרשים מקבלת את רוב הגובה (ללא חלוקת 50/50)',
    (tester) async {
      const panelHeight = 600.0;

      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  height: panelHeight,
                  width: 500,
                  child: CommentaryListBase(
                    openBookCallback: (_) {},
                    fontSize: 18,
                    showSearch: true,
                    shrinkWrap: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ודא שמצב "הערות" אכן פעיל (גוף ההערה מוצג ב-RichText) — אחרת אין
      // חלוקת גובה והבדיקה הייתה עוברת באופן ריק.
      expect(
        find.textContaining('הערה לבדיקה', findRichText: true),
        findsWidgets,
        reason: 'מצב ההערות חייב להיות פעיל כדי לשחזר את הבאג',
      );

      final spl = find.byType(ScrollablePositionedList);
      expect(
        spl,
        findsOneWidget,
        reason: 'רשימת המפרשים (ScrollablePositionedList) חייבת להופיע',
      );

      final splHeight = tester.getSize(spl).height;

      // עם הבאג (50/50) הרשימה קיבלה ~45% מהגובה (~270). עם התיקון היא מקבלת
      // את כל השאר (~80%). סף 60% מפריד בבירור בין השניים.
      expect(
        splHeight,
        greaterThan(panelHeight * 0.6),
        reason:
            'רשימת המפרשים תפסה רק ${splHeight.toStringAsFixed(0)} מתוך '
            '$panelHeight — סימן שחזרה חלוקת ה-50/50 (חיתוך + חלל ריק)',
      );
    },
  );

  testWidgets('תוכן ההערות עטוף ב-SelectionArea (בחירת טקסט אפשרית)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: Center(
              child: SizedBox(
                height: 600,
                width: 500,
                child: CommentaryListBase(
                  openBookCallback: (_) {},
                  fontSize: 18,
                  showSearch: true,
                  shrinkWrap: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final noteText = find
        .textContaining('הערה לבדיקה', findRichText: true)
        .first;
    expect(
      noteText,
      findsOneWidget,
      reason: 'גוף ההערה חייב להיות מוצג כדי לבדוק את הבחירה',
    );

    // רגרסיה: ההערות הוחזרו בעבר מחוץ ל-SelectionArea של רשימת המפרשים,
    // ולכן לא ניתן היה לבחור בהן טקסט כלל.
    expect(
      find.ancestor(of: noteText, matching: find.byType(SelectionArea)),
      findsWidgets,
      reason: 'תוכן ההערות חייב להיות בתוך SelectionArea כדי לאפשר בחירה',
    );
  });

  testWidgets('עטיפת ההערות אינה תחנת Tab בפני עצמה', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CommentaryListBase(
              openBookCallback: (_) {},
              fontSize: 18,
              showSearch: true,
              shrinkWrap: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final noteText = find
        .textContaining('הערה לבדיקה', findRichText: true)
        .first;
    final selectionArea = tester.widget<SelectionArea>(
      find.ancestor(of: noteText, matching: find.byType(SelectionArea)).first,
    );
    final wrappers = focusStopsAround(selectionArea.focusNode!);
    expect(wrappers.map((node) => node.context?.widget), isEmpty);
  });

  testWidgets('תפריט ההקשר בהערות כולל "דווח על טעות בספר"', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: Center(
              child: SizedBox(
                height: 600,
                width: 500,
                child: CommentaryListBase(
                  openBookCallback: (_) {},
                  fontSize: 18,
                  showSearch: true,
                  shrinkWrap: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final noteText = find
        .textContaining('הערה לבדיקה', findRichText: true)
        .first;
    final gesture = await tester.startGesture(
      tester.getCenter(noteText),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      find.text('דווח על טעות בספר'),
      findsOneWidget,
      reason: 'תפריט ההקשר של ההערות חייב לאפשר דיווח על טעות בספר הראשי',
    );
  });

  // הסמן בתוך התצוגה המקדימה כשההערות יוצאות מהעץ (מעבר שורה במקלדת).
  testWidgets('כותרת תצוגה מקדימה מציטוט בהערות אחרי שההערות הוסרו', (
    tester,
  ) async {
    final state = _loadedStateWithNotesAndCommentary();
    final anchor = Link(
      heRef: 'בראשית א, א',
      index1: 1,
      path2: 'בראשית',
      index2: 1,
      connectionType: 'linker',
      anchorStart: 0,
      anchorEnd: 4,
    );
    textBookBloc.emit(
      state.copyWith(
        linksByLine: {
          1: [...state.linksByLine[1]!, anchor],
        },
      ),
    );
    addTearDown(LinkPreviewOverlay.dismiss);
    Widget app(Widget home) => BlocProvider<SettingsBloc>.value(
      value: settingsBloc,
      child: MaterialApp(
        home: BlocProvider<TextBookBloc>.value(
          value: textBookBloc,
          child: home,
        ),
      ),
    );
    await tester.pumpWidget(
      app(
        Scaffold(
          body: CommentaryListBase(
            openBookCallback: (_) {},
            fontSize: 18,
            showSearch: true,
            shrinkWrap: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widgetList<SmartTextWidget>(find.byType(SmartTextWidget))
        .firstWhere((widget) => widget.text.contains('הערה לבדיקה'))
        .onAnchorHover!('otzaria://anchor?ref=0_0', const Offset(100, 100));
    await tester.pump();
    await tester.pumpWidget(app(const SizedBox()));

    await tester.tap(find.byIcon(FluentIcons.open_24_regular));
    await tester.pumpAndSettle();
    expect(find.byType(LinkHoverPreviewContent), findsNothing);
  });
}

TextBookLoaded _loadedStateWithNotesAndCommentary() {
  final link = Link(
    heRef: 'בראשית א',
    index1: 1,
    path2: 'מפרש בדיקה.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );

  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    // שורה עם הערת שוליים inline → notesForLines מחזיר גוף הערה קצר,
    // ולכן notesWidget הוא ה-_NotesCommentaryWidget הקטן (המקרה שחשף את הבאג).
    content: const ['<i class="footnote">הערה לבדיקה</i>גוף הפסוק'],
    fontSize: 18,
    showSplitView: false,
    // 'הערות' פעיל (→ notesIsActive) לצד מפרש אמיתי (→ רשימת מפרשים לא ריקה).
    activeCommentators: const ['מפרש בדיקה', kNotesCommentatorTitle],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה', kNotesCommentatorTitle],
    links: [link],
    visibleLinks: const [],
    linksByLine: {
      1: [link],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
