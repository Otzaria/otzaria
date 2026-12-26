// פריט מוצמד בעמודת הניווט ששמו ארוך מרוחב העמודה: השם נחתך ב-"…" ולא היה
// איפה לקרוא אותו במלואו.
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../../support/golden_fonts.dart';

const _long = 'מילון ארמי־עברי לתלמוד';
const _short = 'לוח';

/// Rubik בשם הגופן של כל אחת מהפלטפורמות, כדי שהרוחבים יהיו של טקסט אמיתי.
Future<void> _loadFonts() async {
  await loadGoldenFonts();
  final roboto = FontLoader('Roboto')
    ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
  await roboto.load();
}

Future<void> _pump(
  WidgetTester tester, {
  required String label,
  String? tooltip,
  bool compact = false,
  double textScale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    theme: AppThemeData.light(
      ColorScheme.fromSeed(seedColor: Colors.brown),
      compactMenuMode: compact,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Align(
        child: NavRailItem(
          icon: FluentIcons.puzzle_piece_24_regular,
          label: label,
          tooltip: tooltip,
          isSelected: false,
          onTap: () {},
          compact: compact,
        ),
      ),
    ),
  ),
);

Set<String> _messages(WidgetTester tester) => {
  for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip))) t.message!,
};

bool _isTruncated(WidgetTester tester, String label) =>
    tester.renderObject<RenderParagraph>(find.text(label)).didExceedMaxLines ||
    tester
            .renderObject<RenderParagraph>(find.text(label))
            .getMaxIntrinsicWidth(double.infinity) >
        tester.getSize(find.byType(NavRailItem)).width;

void main() {
  setUpAll(_loadFonts);

  for (final compact in [false, true]) {
    final mode = compact ? 'מצומצם' : 'רגיל';

    testWidgets('$mode: שם שנחתך מופיע במלואו בטולטיפ', (tester) async {
      await _pump(tester, label: _long, compact: compact);
      expect(_isTruncated(tester, _long), isTrue);
      expect(_messages(tester), {_long});
    });

    testWidgets('$mode: שם שנכנס — בלי טולטיפ, כמו קודם', (tester) async {
      await _pump(tester, label: _short, compact: compact);
      expect(_isTruncated(tester, _short), isFalse);
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('$mode: שם שנכנס עם קיצור — הקיצור בלבד, כמו קודם', (
      tester,
    ) async {
      await _pump(tester, label: _short, tooltip: 'CTRL + L', compact: compact);
      expect(_messages(tester), {'CTRL + L'});
    });

    testWidgets('$mode: שם שנחתך עם קיצור — הקיצור על הכפתור והשם על התווית', (
      tester,
    ) async {
      await _pump(tester, label: _long, tooltip: 'CTRL + L', compact: compact);
      expect(_messages(tester), {'CTRL + L', _long});
    });

    testWidgets('$mode: ריחוף על הכפתור או על השם החתוך מציג את השם', (
      tester,
    ) async {
      await _pump(tester, label: _long, compact: compact);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      for (final target in [find.byType(IconButton), find.text(_long).first]) {
        await mouse.moveTo(tester.getCenter(target));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text(_long), findsNWidgets(2));
        await mouse.moveTo(Offset.zero);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text(_long), findsOneWidget);
      }
    });
  }

  testWidgets('הגדלת טקסט שחותכת את השם מוסיפה את הטולטיפ', (tester) async {
    const label = 'שמור וזכור';
    await _pump(tester, label: label);
    expect(find.byType(Tooltip), findsNothing);
    await _pump(tester, label: label, textScale: 2);
    expect(_messages(tester), {label});
  });

  testWidgets('קורא מסך: השם פעם אחת, והקיצור נשאר טולטיפ', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, label: _long);
    var data = tester.getSemantics(find.byType(IconButton)).getSemanticsData();
    expect(data.label, _long);
    expect(data.tooltip, isEmpty);

    await _pump(tester, label: _long, tooltip: 'CTRL + L');
    data = tester.getSemantics(find.byType(IconButton)).getSemanticsData();
    expect(data.label, _long);
    expect(data.tooltip, 'CTRL + L');
    handle.dispose();
  });
}
