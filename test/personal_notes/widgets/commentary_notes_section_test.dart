import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/commentary_notes_section.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';

import '../../test_helpers/stub_personal_notes_bloc.dart';

PersonalNote _note(String bookId, int? line, String text, {String? title}) {
  final now = DateTime(2026);
  return PersonalNote(
    id: '$bookId-$line-$text',
    bookId: bookId,
    lineNumber: line,
    displayTitle: title,
    lastKnownLineNumber: line,
    status: line == null
        ? PersonalNoteStatus.missing
        : PersonalNoteStatus.located,
    content: text,
    contentPlain: text,
    contentFormat: PersonalNoteContentFormat.plain,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late Map<String, List<PersonalNote>> store;
  late ValueNotifier<int> revision;
  final opened = <(String, int)>[];

  setUp(() {
    store = {};
    revision = ValueNotifier(0);
    opened.clear();
  });

  Widget build(
    List<String> bookIds, {
    Map<String, String> superCommentatorParents = const {},
  }) => MaterialApp(
    home: Scaffold(
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: SingleChildScrollView(
          child: CommentaryNotesSection(
            bookIds: bookIds,
            superCommentatorParents: superCommentatorParents,
            revision: revision,
            loader: (bookId, {categoryId}) async => store[bookId] ?? const [],
            onOpenNote: (bookId, line) => opened.add((bookId, line)),
          ),
        ),
      ),
    ),
  );

  testWidgets('מציג רק מפרשים עם הערות ממוקמות, ולחיצה פותחת את ההערה', (
    tester,
  ) async {
    store = {
      'רש"י': [_note('רש"י', 4, 'הערה על רש"י', title: 'רש"י ד"ה אמר')],
      'תוספות': [_note('תוספות', null, 'הערה חסרת מיקום')],
    };

    await tester.pumpWidget(build(['רש"י', 'תוספות']));
    await tester.pumpAndSettle();

    expect(find.text('הערות על המפרשים המוצגים'), findsOneWidget);
    expect(find.text('רש"י ד"ה אמר'), findsOneWidget);
    expect(find.text('תוספות'), findsNothing);

    await tester.tap(find.text('הערה על רש"י'));
    expect(opened, [('רש"י', 4)]);
  });

  testWidgets('בלי הערות על המפרשים האזור לא מוצג', (tester) async {
    await tester.pumpWidget(build(['רש"י']));
    await tester.pumpAndSettle();

    expect(find.text('הערות על המפרשים המוצגים'), findsNothing);
  });

  testWidgets('נטען מחדש כשהערה נשמרת', (tester) async {
    await tester.pumpWidget(build(['רש"י']));
    await tester.pumpAndSettle();
    expect(find.text('הערות על המפרשים המוצגים'), findsNothing);

    store['רש"י'] = [_note('רש"י', 2, 'חדשה')];
    revision.value++;
    await tester.pumpAndSettle();

    expect(find.text('שורה 2'), findsOneWidget);
    expect(find.text('חדשה'), findsOneWidget);
  });

  testWidgets('בחירת הערות והעתקתן שומרת מעברי שורה וניווט בעכבר', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const firstContent = 'תוכן ההערה להעתקה';
    store = {
      'רש"י': [_note('רש"י', 4, firstContent)],
      'תוספות': [_note('תוספות', 5, 'תוכן נוסף', title: 'הערה שנייה')],
    };
    await tester.pumpWidget(build(['רש"י', 'תוספות']));
    await tester.pumpAndSettle();

    final heading = find.text('הערות על המפרשים המוצגים');
    // לחיצה על הכותרת מעבירה את המיקוד לאזור בלי לפתוח הערה; Ctrl+A מסמן.
    await tester.tap(heading);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);

    Future<void> copy() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, character: 'ב');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await copy();
    expect(copied, [
      'הערות על המפרשים המוצגים\nרש"י\nשורה 4\n'
          '$firstContent\nתוספות\nהערה שנייה\nתוכן נוסף',
    ]);

    // גרירה מתוך בחירה קיימת גוררת את הטקסט החוצה.
    await tester.tap(heading, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await copy();
    expect(copied, hasLength(1));

    final content = find.text(firstContent);
    final richText = find.descendant(
      of: content,
      matching: find.byType(RichText),
    );
    final paragraph = tester.renderObject<RenderParagraph>(richText);
    final bounds = tester.getRect(richText);
    const partialContent = 'תוכן ההערה';
    final endCaret = paragraph.getOffsetForCaret(
      TextPosition(offset: partialContent.length),
      Rect.zero,
    );
    final dragEnd = Offset(
      paragraph.localToGlobal(endCaret).dx,
      bounds.center.dy,
    );
    final drag = await tester.startGesture(
      bounds.centerRight - const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveBy(const Offset(-30, 0));
    await tester.pump();
    await drag.moveTo(dragEnd);
    await drag.up();
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await copy();
    expect(copied.last, partialContent);

    final rightClick = await tester.startGesture(
      Offset.lerp(bounds.centerRight, dragEnd, 0.5)!,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await rightClick.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('העתק'));
    await tester.pumpAndSettle();
    expect(copied, hasLength(3));
    expect(copied.last, partialContent);
    expect(opened, isEmpty);

    await tester.tap(content, kind: PointerDeviceKind.mouse);
    expect(opened, [('רש"י', 4)]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  group('"הצג רק הערות לטקסט הנראה" (#8488)', () {
    Link rashi(int index1, int index2) => Link(
      heRef: 'רש"י על בראשית $index2',
      index1: index1,
      path2: 'רש"י על בראשית',
      index2: index2,
      connectionType: LinkTypes.commentary,
    );

    Future<void> pumpInReader(
      WidgetTester tester, {
      required bool showOnlyVisible,
      required List<int> visibleIndices,
      Stream<List<int>> scrolls = const Stream.empty(),
      Map<String, String> superCommentatorParents = const {},
    }) async {
      final links = [rashi(1, 4), rashi(30, 9)];
      final reader = _MockTextBookBloc();
      TextBookLoaded loaded(List<int> visibleIndices) => TextBookLoaded(
        book: TextBook(title: 'בראשית'),
        showLeftPane: false,
        content: List.filled(40, 'שורה'),
        fontSize: 18,
        showSplitView: false,
        activeCommentators: const ['רש"י על בראשית'],
        commentatorGroups: const [],
        availableCommentators: const ['רש"י על בראשית'],
        links: links,
        visibleLinks: const <Link>[],
        linksByLine: buildLinksByLineMap(links),
        tableOfContents: const [],
        removeNikud: false,
        removePunctuation: false,
        visibleIndices: visibleIndices,
        searchText: '',
        currentTitle: '',
        searchMode: SearchMode.exact,
      );
      whenListen(
        reader,
        scrolls.map(loaded),
        initialState: loaded(visibleIndices),
      );
      final notes = StubPersonalNotesBloc(
        const PersonalNotesState.initial().copyWith(
          showOnlyVisible: showOnlyVisible,
        ),
      );
      addTearDown(reader.close);
      addTearDown(notes.close);
      store = {
        'רש"י על בראשית': [
          _note('רש"י על בראשית', 4, 'על השורה הנראית'),
          _note('רש"י על בראשית', 9, 'על שורה רחוקה'),
        ],
      };
      for (final bookId in superCommentatorParents.keys) {
        store[bookId] = [_note(bookId, 20, 'הערה על $bookId')];
      }
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: reader),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: build(
            ['רש"י על בראשית', ...superCommentatorParents.keys],
            superCommentatorParents: superCommentatorParents,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('כשהסינון פעיל, מוצגות רק הערות על שורות המפרש של הטקסט '
        'הנראה', (tester) async {
      await pumpInReader(tester, showOnlyVisible: true, visibleIndices: [0]);

      expect(find.text('על השורה הנראית'), findsOneWidget);
      expect(find.text('על שורה רחוקה'), findsNothing);
    });

    testWidgets('בלי מפרש לטקסט הנראה האזור לא מוצג', (tester) async {
      await pumpInReader(tester, showOnlyVisible: true, visibleIndices: [10]);

      expect(find.text('הערות על המפרשים המוצגים'), findsNothing);
    });

    testWidgets('גלילה בקורא מעדכנת את ההערות המוצגות', (tester) async {
      // broadcast: close() לא ממתין למאזין. בלי מאזין (למשל ב-dev) בקר רגיל
      // היה תוקע את ה-tearDown עשר דקות במקום להיכשל.
      final scrolls = StreamController<List<int>>.broadcast();
      addTearDown(scrolls.close);
      await pumpInReader(
        tester,
        showOnlyVisible: true,
        visibleIndices: [0],
        scrolls: scrolls.stream,
      );
      expect(find.text('על שורה רחוקה'), findsNothing);

      scrolls.add([28, 29, 30]);
      await tester.pumpAndSettle();

      expect(find.text('על השורה הנראית'), findsNothing);
      expect(find.text('על שורה רחוקה'), findsOneWidget);
    });

    testWidgets('מפרש־על מוכר נשאר גלוי בלי לבטל סינון של מפרש ישיר', (
      tester,
    ) async {
      await pumpInReader(
        tester,
        showOnlyVisible: true,
        visibleIndices: [0],
        superCommentatorParents: const {'שער הציון': 'משנה ברורה'},
      );

      expect(find.text('הערה על שער הציון'), findsOneWidget);
      expect(find.text('על השורה הנראית'), findsOneWidget);
      expect(find.text('על שורה רחוקה'), findsNothing);
    });

    testWidgets('כשהסינון כבוי, מוצגות כל ההערות כמו קודם', (tester) async {
      await pumpInReader(tester, showOnlyVisible: false, visibleIndices: [0]);

      expect(find.text('על השורה הנראית'), findsOneWidget);
      expect(find.text('על שורה רחוקה'), findsOneWidget);
    });
  });
}

class _MockTextBookBloc extends MockBloc<TextBookEvent, TextBookState>
    implements TextBookBloc {}
