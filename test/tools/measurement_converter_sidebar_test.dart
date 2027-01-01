import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tools/measurement_converter/measurement_converter_screen.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

const _categories = ['אורך', 'שטח', 'נפח', 'משקל', 'זמן'];

void main() {
  Future<void> pumpScreen(WidgetTester tester, Size size) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bloc = StubSettingsBloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: bloc,
          child: const Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: MeasurementConverterScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapTooltip(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  double contentWidth(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('measurement-content'))).width;

  void expectIconRail() {
    for (final category in _categories) {
      expect(find.byTooltip(category).hitTestable(), findsOneWidget);
      // חלונית שנפתחה ונסגרה נשארת בעץ, ולכן בודקים מה גלוי.
      expect(find.text(category).hitTestable(), findsNothing);
    }
  }

  testWidgets('חלון רחב: הכפתור מכווץ לאייקונים ומרחיב בחזרה', (tester) async {
    await pumpScreen(tester, const Size(1000, 800));
    for (final category in _categories) {
      expect(find.text(category), findsOneWidget);
      expect(find.byTooltip(category), findsNothing);
    }
    final expandedContent = contentWidth(tester);
    double firstItemTop() =>
        tester.getTopLeft(find.byType(SidebarNavItem).first).dy;
    final contentTop = tester
        .getTopLeft(find.byKey(const ValueKey('measurement-content')))
        .dy;
    expect(firstItemTop(), lessThan(contentTop + 40));

    await tapTooltip(tester, 'כווץ קטגוריות');
    expectIconRail();
    expect(firstItemTop(), lessThan(contentTop + 40));
    expect(contentWidth(tester), greaterThan(expandedContent));

    await tapTooltip(tester, 'שטח');
    expect(find.text('המרת שטח'), findsOneWidget);
    expectIconRail();

    await tapTooltip(tester, 'הרחב קטגוריות');
    expect(find.text('נפח'), findsOneWidget);
    expect(contentWidth(tester), expandedContent);
  });

  testWidgets('חלון צר: האייקונים תמיד גלויים, וההרחבה נפתחת מעל התוכן', (
    tester,
  ) async {
    await pumpScreen(tester, const Size(360, 800));
    expectIconRail();
    final width = contentWidth(tester);

    await tapTooltip(tester, 'נפח');
    expect(find.text('המרת נפח'), findsOneWidget);

    await tapTooltip(tester, 'הרחב קטגוריות');
    expect(contentWidth(tester), width);
    await tester.tap(find.text('משקל').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('המרת משקל'), findsOneWidget);
    expect(find.text('זמן').hitTestable(), findsNothing);
    expect(find.byTooltip('זמן').hitTestable(), findsOneWidget);
  });

  testWidgets('חלון נמוך: עמודת האייקונים נגללת ואינה גולשת', (tester) async {
    await pumpScreen(tester, const Size(640, 260));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byTooltip('זמן'));
    await tapTooltip(tester, 'זמן');
    expect(find.text('המרת זמן'), findsOneWidget);
  });

  testWidgets('גרירת הידית של הסרגל המכווץ מרחיבה אותו', (tester) async {
    await pumpScreen(tester, const Size(1000, 800));
    await tapTooltip(tester, 'כווץ קטגוריות');

    await tester.drag(find.byType(ResizableDragHandle), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(find.text('שטח'), findsOneWidget);
    expect(find.byTooltip('כווץ קטגוריות'), findsOneWidget);
  });

  testWidgets('מעבר בין חלון רחב לצר שומר את הערך ואת המיקוד', (tester) async {
    await pumpScreen(tester, const Size(1000, 800));
    final field = find.byType(RtlTextField);
    await tester.enterText(field, '7');
    await tester.pumpAndSettle();
    FocusNode focus() => tester
        .widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        )
        .focusNode;
    expect(focus().hasFocus, isTrue);

    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    expectIconRail();
    expect(focus().hasFocus, isTrue);
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('עמודת האייקונים צמודה לתוכן, בלי שוליים כפולים', (tester) async {
    double gap() {
      final item = tester.getRect(
        find
            .ancestor(
              of: find.byTooltip('אורך').hitTestable(),
              matching: find.byType(SidebarNavItem),
            )
            .first,
      );
      final card = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.maxWidth == 760,
        ),
      );
      return item.left - card.right;
    }

    await pumpScreen(tester, const Size(800, 900));
    await tapTooltip(tester, 'כווץ קטגוריות');
    expect(gap(), inInclusiveRange(4, 20));

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(gap(), inInclusiveRange(4, 20));
  });

  testWidgets('התוצאה קטנה כדי להישאר בשורה אחת, עד גודל מינימלי', (
    tester,
  ) async {
    final result = find.byWidgetPredicate(
      (w) => w is Text && w.maxLines == 2 && (w.data ?? '').endsWith(' אצבעות'),
    );
    double fontSize() =>
        tester.widget<Text>(result).textScaler!.scale(32).roundToDouble();

    await pumpScreen(tester, const Size(1000, 800));
    expect(fontSize(), 32);
    final lineHeight = tester.getSize(result).height;

    tester.view.physicalSize = const Size(420, 800);
    await tester.pumpAndSettle();
    expect(fontSize(), inExclusiveRange(20, 32));
    expect(tester.getSize(result).height, lessThan(lineHeight));

    await tester.enterText(find.byType(RtlTextField), '123456789');
    await tester.pumpAndSettle();
    expect(fontSize(), 20);
    expect(tester.takeException(), isNull);
  });

  testWidgets('עמודת האייקונים לא מורידה את "המר ל" מתחת ל"המר מ"', (
    tester,
  ) async {
    await pumpScreen(tester, const Size(600, 800));
    expectIconRail();
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('המר ל:'), top('המר מ:'));
    expect(top('שיטה'), top('ערך להמרה'));
  });

  testWidgets('רוחב פריט האייקון הוא iconOnlyWidth', (tester) async {
    await pumpScreen(tester, const Size(360, 800));
    expect(
      tester.getSize(find.byType(SidebarNavItem).first).width,
      SidebarNavItem.iconOnlyWidth,
    );
  });
}
