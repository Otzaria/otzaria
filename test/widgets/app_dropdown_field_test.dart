import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/app_dropdown_field.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

void main() {
  Future<void> pumpDropdown<T>(
    WidgetTester tester, {
    required List<AppMenuEntry<T>> entries,
    required T? value,
    required ValueChanged<T?>? onSelected,
    bool enableSearch = false,
    List<AppMenuEntry<T>> pinnedEntries = const [],
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: AppDropdownField<T>(
                value: value,
                entries: entries,
                onSelected: onSelected,
                enableSearch: enableSearch,
                pinnedEntries: pinnedEntries,
              ),
            ),
          ),
        ),
      ),
    );
  }

  group('AppDropdownField - טריגר אחיד', () {
    testWidgets('לא משתמש ב-DropdownMenu של Material 3 (enableSearch=false)', (
      tester,
    ) async {
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
          AppMenuEntry<String>(value: 'b', label: 'בית'),
        ],
        onSelected: (_) {},
        enableSearch: false,
      );

      expect(find.byType(AppDropdownField<String>), findsOneWidget);
      expect(
        find.byType(DropdownMenu<String>),
        findsNothing,
        reason: 'הטריגר לא צריך להיות DropdownMenu של Material 3',
      );
    });

    testWidgets('לא משתמש ב-DropdownMenu של Material 3 (enableSearch=true)', (
      tester,
    ) async {
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
          AppMenuEntry<String>(value: 'b', label: 'בית'),
        ],
        onSelected: (_) {},
        enableSearch: true,
      );

      expect(find.byType(AppDropdownField<String>), findsOneWidget);
      expect(
        find.byType(DropdownMenu<String>),
        findsNothing,
        reason: 'גם עם enableSearch הטריגר לא צריך להיות DropdownMenu',
      );
    });
  });

  group('AppDropdownField - תווית הערך הנבחר', () {
    testWidgets('מציג את label של ה-entry הנבחר', (tester) async {
      await pumpDropdown<String>(
        tester,
        value: 'b',
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
          AppMenuEntry<String>(value: 'b', label: 'בית'),
        ],
        onSelected: (_) {},
      );

      expect(find.text('בית'), findsOneWidget);
    });

    testWidgets('כש-value הוא null מציג טקסט ריק', (tester) async {
      await pumpDropdown<String>(
        tester,
        value: null,
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
        ],
        onSelected: (_) {},
      );

      expect(find.byType(AppDropdownField<String>), findsOneWidget);
      expect(find.text('אבא'), findsNothing);
    });
  });

  group('AppDropdownField - פתיחת תפריט', () {
    testWidgets('לחיצות חוזרות בזמן פתיחת תפריט חיפוש פותחות תפריט אחד', (
      tester,
    ) async {
      String? selected;
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [
          AppMenuEntry(value: 'a', label: 'אבא'),
          AppMenuEntry(value: 'b', label: 'בית'),
        ],
        onSelected: (value) => selected = value,
        enableSearch: true,
      );
      final open = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      open();
      open();
      await tester.pumpAndSettle();
      await tester.tap(find.text('בית').last);
      await tester.pumpAndSettle();
      expect(selected, 'b');
      expect(find.text('בית'), findsNothing);
    });

    testWidgets('לחיצה פותחת תפריט עם הפריטים', (tester) async {
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
          AppMenuEntry<String>(value: 'b', label: 'בית'),
          AppMenuEntry<String>(value: 'c', label: 'גמל'),
        ],
        onSelected: (_) {},
      );

      await tester.tap(find.byType(AppDropdownField<String>));
      await tester.pumpAndSettle();

      expect(find.text('בית'), findsOneWidget);
      expect(find.text('גמל'), findsOneWidget);
    });

    testWidgets('בחירת פריט קוראת ל-onSelected עם הערך', (tester) async {
      String? selected;
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
          AppMenuEntry<String>(value: 'b', label: 'בית'),
        ],
        onSelected: (v) => selected = v,
      );

      await tester.tap(find.byType(AppDropdownField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('בית').last);
      await tester.pumpAndSettle();

      expect(selected, 'b');
    });
  });

  group('AppDropdownField - מצב מושבת', () {
    testWidgets('רשימה ריקה לא פותחת תפריט', (tester) async {
      bool selected = false;
      await pumpDropdown<String>(
        tester,
        value: null,
        entries: const [],
        onSelected: (_) => selected = true,
      );

      await tester.tap(find.byType(AppDropdownField<String>));
      await tester.pumpAndSettle();

      expect(
        selected,
        isFalse,
        reason: 'אין פריטים לבחור, ולכן onSelected לא נקרא',
      );
    });

    testWidgets('onSelected=null משאיר את השדה כמושבת', (tester) async {
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [
          AppMenuEntry<String>(value: 'a', label: 'אבא'),
          AppMenuEntry<String>(value: 'b', label: 'בית'),
        ],
        onSelected: null,
      );

      await tester.tap(find.byType(AppDropdownField<String>));
      await tester.pumpAndSettle();

      expect(
        find.text('בית'),
        findsNothing,
        reason: 'שדה בלי onSelected מושבת: הקשה עליו לא פותחת תפריט',
      );
    });
  });

  group('AppDropdownField - עיצוב הכפתור', () {
    testWidgets('החץ צמוד לקצה הכפתור (isExpanded=true)', (tester) async {
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: const [AppMenuEntry<String>(value: 'a', label: 'קצר')],
        onSelected: (_) {},
      );

      final buttonRect = tester.getRect(find.byType(FilledButton));
      final iconRect = tester.getRect(
        find.byIcon(FluentIcons.chevron_down_24_regular),
      );

      final edgeGap = buttonRect.right - iconRect.right;
      expect(
        edgeGap,
        lessThan(12),
        reason: 'החץ אמור להיות צמוד לקצה הכפתור, לא לצוף עם רווח גדול',
      );
    });

    for (final direction in TextDirection.values) {
      testWidgets(
        'הטקסט ממורכז על כל רוחב הכפתור, לא רק על השטח שלפני החץ (${direction.name})',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Directionality(
                textDirection: direction,
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 240,
                      child: AppDropdownField<String>(
                        value: 'a',
                        entries: const [
                          AppMenuEntry<String>(value: 'a', label: 'קצר'),
                        ],
                        onSelected: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

          final buttonRect = tester.getRect(find.byType(FilledButton));
          final textRect = tester.getRect(find.text('קצר'));

          expect(
            (textRect.center.dx - buttonRect.center.dx).abs(),
            lessThan(1.5),
            reason: 'הכפתור הוא כמוסה אחת — הטקסט במרכזה, והחץ סימן בצד',
          );
        },
      );
    }

    testWidgets('תווית ארוכה לא נדחפת אל החץ', (tester) async {
      const label = 'זוהי תווית ארוכה מאוד שאינה נכנסת ברוחב הכפתור כלל';
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 160,
                  child: AppDropdownField<String>(
                    value: 'a',
                    entries: const [
                      AppMenuEntry<String>(value: 'a', label: label),
                    ],
                    onSelected: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final buttonRect = tester.getRect(find.byType(FilledButton));
      final iconRect = tester.getRect(
        find.byIcon(FluentIcons.chevron_down_24_regular),
      );
      final textRect = tester.getRect(find.text(label));

      // ב-RTL החץ משמאל: הטקסט נגמר לפני החץ ולא חורג מהכפתור.
      expect(textRect.left, greaterThanOrEqualTo(iconRect.right));
      expect(textRect.right, lessThanOrEqualTo(buttonRect.right));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'isExpanded=false: רוחב הכפתור נגזר מהתפריט, לא מהערך הנבחר כרגע',
      (tester) async {
        const entries = [
          AppMenuEntry<String>(value: 's', label: 'קצר'),
          AppMenuEntry<String>(
            value: 'l',
            label: 'זוהי תווית ארוכה משמעותית לבדיקת רוחב',
          ),
        ];

        Future<double> widthFor(String value) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 400,
                    child: AppDropdownField<String>(
                      value: value,
                      entries: entries,
                      onSelected: (_) {},
                      isExpanded: false,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester.getRect(find.byType(FilledButton)).width;
        }

        final shortSelectedWidth = await widthFor('s');
        final longSelectedWidth = await widthFor('l');

        expect(
          shortSelectedWidth,
          closeTo(longSelectedWidth, 0.5),
          reason:
              'הרוחב נגזר מרוחב התפריט (הפריט הארוך ביותר), '
              'ולא אמור לקפוץ לפי אורך הערך הנבחר כרגע',
        );
      },
    );

    testWidgets('isExpanded=false: הרוחב לא חורג מהמקום שההורה מקצה לכפתור', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 120,
                child: AppDropdownField<String>(
                  value: 'l',
                  entries: const [
                    AppMenuEntry<String>(
                      value: 'l',
                      label: 'תווית ארוכה מאוד שבוודאי לא נכנסת ל-120 פיקסלים',
                    ),
                  ],
                  onSelected: (_) {},
                  isExpanded: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final buttonRect = tester.getRect(find.byType(FilledButton));
      expect(
        buttonRect.width,
        lessThanOrEqualTo(120.5),
        reason: 'הכפתור לא אמור להתרחב מעבר למקום שההורה נתן לו',
      );
    });
  });

  group('AppDropdownField - פריטים קבועים בראש התפריט', () {
    const pinned = [
      AppMenuEntry<String>(
        value: 'custom',
        label: 'קבוע ראשון',
        icon: FluentIcons.keyboard_24_regular,
      ),
      AppMenuEntry<String>(
        value: 'clear',
        label: 'קבוע שני',
        icon: FluentIcons.prohibited_24_regular,
      ),
    ];
    final manyEntries = [
      for (var i = 0; i < 60; i++)
        AppMenuEntry<String>(value: 'v$i', label: 'פריט $i'),
    ];
    const shortEntries = [
      AppMenuEntry<String>(value: 'a', label: 'אבא'),
      AppMenuEntry<String>(value: 'b', label: 'בית'),
      AppMenuEntry<String>(value: 'c', label: 'גמל'),
    ];

    // הדף עצמו בלי גלילה: SingleChildScrollView הוא הרשימה של התפריט.
    Finder inMenu(String text) => find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.text(text),
    );

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byType(AppDropdownField<String>));
      await tester.pumpAndSettle();
    }

    testWidgets('נבחר עמוק ברשימה ארוכה: גם הקבועים וגם הנבחר גלויים', (
      tester,
    ) async {
      await pumpDropdown<String>(
        tester,
        value: 'v50',
        entries: manyEntries,
        pinnedEntries: pinned,
        onSelected: (_) {},
      );
      await openMenu(tester);

      expect(find.text('קבוע ראשון').hitTestable(), findsOneWidget);
      expect(find.text('קבוע שני').hitTestable(), findsOneWidget);
      expect(inMenu('פריט 50').hitTestable(), findsOneWidget);
      expect(find.text('פריט 0').hitTestable(), findsNothing);
    });

    testWidgets('קו מפריד אחד בין הקבועים לרשימה, ואין קו בלי קבועים', (
      tester,
    ) async {
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: shortEntries,
        pinnedEntries: pinned,
        onSelected: (_) {},
      );
      await openMenu(tester);
      expect(find.byType(PopupMenuDivider), findsOneWidget);
      final dividerTop = tester.getTopLeft(find.byType(PopupMenuDivider)).dy;
      expect(
        tester.getBottomLeft(find.text('קבוע שני')).dy,
        lessThan(dividerTop),
      );
      expect(tester.getTopLeft(inMenu('אבא')).dy, greaterThan(dividerTop));

      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await pumpDropdown<String>(
        tester,
        value: 'a',
        entries: shortEntries,
        onSelected: (_) {},
      );
      await openMenu(tester);
      expect(find.byType(PopupMenuDivider), findsNothing);
    });

    testWidgets('לחיצה על פריט קבוע בוחרת אותו, והוא לא מסומן כנבחר', (
      tester,
    ) async {
      String? selected;
      await pumpDropdown<String>(
        tester,
        value: 'b',
        entries: shortEntries,
        pinnedEntries: pinned,
        onSelected: (v) => selected = v,
      );
      await openMenu(tester);

      Color? colorOf(Finder text) =>
          tester.renderObject<RenderParagraph>(text).text.style?.color;
      final primary = Theme.of(tester.element(find.text('קבוע שני')))
          .colorScheme
          .primary;
      expect(colorOf(inMenu('בית')), primary);
      expect(colorOf(find.text('קבוע ראשון')), isNot(primary));
      expect(colorOf(find.text('קבוע שני')), isNot(primary));

      await tester.tap(find.text('קבוע שני'));
      await tester.pumpAndSettle();
      expect(selected, 'clear');
    });

    testWidgets('גם כשערך השדה שווה לערך של פריט קבוע, הוא לא מסומן', (
      tester,
    ) async {
      await pumpDropdown<String>(
        tester,
        value: 'clear',
        entries: shortEntries,
        pinnedEntries: pinned,
        onSelected: (_) {},
      );
      await openMenu(tester);
      final text = find.text('קבוע שני');
      final primary = Theme.of(tester.element(text)).colorScheme.primary;
      expect(
        tester.renderObject<RenderParagraph>(text).text.style?.color,
        isNot(primary),
      );
    });

    testWidgets('חצים עוברים בין הקבוע האחרון לפריט הראשון ברשימה', (
      tester,
    ) async {
      await pumpDropdown<String>(
        tester,
        value: 'b',
        entries: shortEntries,
        pinnedEntries: pinned,
        onSelected: (_) {},
      );
      await openMenu(tester);

      final lastPinned = Focus.of(tester.element(find.text('קבוע שני')));
      final firstItem = Focus.of(tester.element(inMenu('אבא')));
      lastPinned.requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, lastPinned);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, firstItem);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, lastPinned);
    });

    group('ברשימה ארוכה שנגללה אל הנבחר', () {
      Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      FocusNode focusOf(WidgetTester tester, Finder text) =>
          Focus.of(tester.element(text));

      Future<void> openLong(WidgetTester tester) async {
        await pumpDropdown<String>(
          tester,
          value: 'v50',
          entries: manyEntries,
          pinnedEntries: pinned,
          onSelected: (_) {},
        );
        await openMenu(tester);
      }

      testWidgets('החצים לא עוברים לפריטים שנגללו מאחורי האזור הקבוע', (
        tester,
      ) async {
        await openLong(tester);
        final p1 = focusOf(tester, find.text('קבוע ראשון'));
        final p2 = focusOf(tester, find.text('קבוע שני'));
        final viewportTop = tester
            .getRect(find.byType(SingleChildScrollView))
            .top;
        final firstShown = [
          for (var i = 0; i < 60; i++) focusOf(tester, inMenu('פריט $i')),
        ].firstWhere((node) => node.rect.top >= viewportTop - 0.5);

        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(FocusManager.instance.primaryFocus, p1);
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(FocusManager.instance.primaryFocus, p2);
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(FocusManager.instance.primaryFocus, firstShown);
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(FocusManager.instance.primaryFocus, p2);
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(FocusManager.instance.primaryFocus, p1);
      });

      testWidgets('Tab עובר על הקבועים לפי הסדר ואז לרשימה', (tester) async {
        await openLong(tester);
        await press(tester, LogicalKeyboardKey.tab);
        expect(
          FocusManager.instance.primaryFocus,
          focusOf(tester, find.text('קבוע ראשון')),
        );
        await press(tester, LogicalKeyboardKey.tab);
        expect(
          FocusManager.instance.primaryFocus,
          focusOf(tester, find.text('קבוע שני')),
        );
        await press(tester, LogicalKeyboardKey.tab);
        final focused = FocusManager.instance.primaryFocus!.context!;
        expect(Scrollable.maybeOf(focused), isNotNull);
      });
    });

    testWidgets('רשימה ריקה עם פריטים קבועים פותחת תפריט', (tester) async {
      String? selected;
      await pumpDropdown<String>(
        tester,
        value: null,
        entries: const [],
        pinnedEntries: pinned,
        onSelected: (v) => selected = v,
      );
      await openMenu(tester);

      expect(find.text('קבוע ראשון'), findsOneWidget);
      expect(find.byType(PopupMenuDivider), findsNothing);
      await tester.tap(find.text('קבוע ראשון'));
      await tester.pumpAndSettle();
      expect(selected, 'custom');
    });

    testWidgets('רוחב התפריט מכבד פריט קבוע ארוך והגדלת טקסט', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const label = 'פריט קבוע בעל כותרת ארוכה';
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 160,
                child: AppDropdownField<String>(
                  value: 'a',
                  entries: shortEntries,
                  pinnedEntries: const [
                    AppMenuEntry(value: 'custom', label: label),
                  ],
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await openMenu(tester);
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      expect(text.didExceedMaxLines, isFalse);
    });
  });

  group('מקלדת בתפריט', () {
    final entries = [
      for (var i = 0; i < 40; i++)
        AppMenuEntry(value: i, label: 'פריט $i', enabled: i != 0),
    ];

    Future<List<int?>> open(
      WidgetTester tester, {
      required bool enableSearch,
      LogicalKeyboardKey key = LogicalKeyboardKey.enter,
    }) async {
      final picked = <int?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: AppDropdownField<int>(
                  value: 20,
                  entries: entries,
                  enableSearch: enableSearch,
                  onSelected: picked.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      return picked;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    for (final enableSearch in [false, true]) {
      testWidgets(
        'החץ הראשון נוחת על הנבחר והבא על הפריט שאחריו (search=$enableSearch)',
        (tester) async {
          final picked = await open(tester, enableSearch: enableSearch);
          await press(tester, LogicalKeyboardKey.arrowDown);
          await press(tester, LogicalKeyboardKey.arrowDown);
          await press(tester, LogicalKeyboardKey.numpadEnter);
          expect(picked, [21]);
        },
      );
    }

    testWidgets('חיפוש: חץ למטה נכנס לפריט הזמין הראשון שתואם', (tester) async {
      final picked = await open(tester, enableSearch: true);
      await tester.enterText(find.byType(TextField), 'פריט 3');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(picked, [3]);
    });

    testWidgets('חיפוש: חץ למטה מגיע ליעד גם אחרי שהשורה שלו יצאה מהתצוגה', (
      tester,
    ) async {
      final picked = await open(tester, enableSearch: true);
      await tester.drag(find.text('פריט 20').last, const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(find.text('פריט 20').hitTestable(), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(picked, [20]);
    });

    testWidgets('חיפוש בלי תוצאות: חץ למטה לא חוטף אחר כך את ההקלדה', (
      tester,
    ) async {
      await open(tester, enableSearch: true);
      await tester.enterText(find.byType(TextField), 'אין כזה');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.enterText(find.byType(TextField), 'פריט');
      await tester.pumpAndSettle();
      expect(
        primaryFocus!.context!.findAncestorWidgetOfExactType<EditableText>(),
        isNotNull,
      );
    });

    testWidgets('Tab נוחת על הנבחר, ו-Home/End על הקצוות הזמינים', (
      tester,
    ) async {
      final picked = await open(tester, enableSearch: false);
      FocusNode focusOf(int i) =>
          Focus.of(tester.element(find.text('פריט $i').last));
      await press(tester, LogicalKeyboardKey.tab);
      expect(primaryFocus, focusOf(20));
      await press(tester, LogicalKeyboardKey.home);
      expect(primaryFocus, focusOf(1));
      await press(tester, LogicalKeyboardKey.end);
      expect(primaryFocus, focusOf(39));
      expect(find.text('פריט 39').hitTestable(), findsOneWidget);
      await press(tester, LogicalKeyboardKey.enter);
      expect(picked, [39]);
    });

    testWidgets('החזקת Enter על פריט אינה פותחת את התפריט שוב', (tester) async {
      final picked = await open(tester, enableSearch: false);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, [20]);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('פריט 21'), findsNothing);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('פריט 21'), findsOneWidget);
    });
  });
}
