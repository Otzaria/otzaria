import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/search/models/search_configuration.dart'
    show SearchMode;

void main() {
  late SidePanelsController controller;
  late int notifications;

  setUp(() {
    controller = SidePanelsController.forWindow(
      AppWindowKeys(id: const AppWindowId('side-panels-test')),
    );
    notifications = 0;
    controller.addListener(() => notifications++);
  });

  group('פתיחה וסגירה', () {
    test('חלונית אחת בלבד: פתיחה מחליפה את הקודמת', () {
      expect(controller.isOpen, isFalse);
      expect(controller.panel, isNull);

      controller.open(SidePanel.library);
      expect(controller.shows(SidePanel.library), isTrue);

      controller.open(SidePanel.findRef);
      expect(controller.panel, SidePanel.findRef);
      expect(controller.shows(SidePanel.library), isFalse);
      expect(notifications, 2);
    });

    test('פתיחת החלונית שכבר פתוחה אינה בונה אותה מחדש', () {
      controller.open(SidePanel.library);
      final session = controller.session;

      controller.open(SidePanel.library);
      expect(controller.session, session);
      expect(notifications, 1);
    });

    test('toggle פותח, מחליף וסוגר', () {
      controller.toggle(SidePanel.tools);
      expect(controller.panel, SidePanel.tools);
      controller.toggle(SidePanel.extensions);
      expect(controller.panel, SidePanel.extensions);
      controller.toggle(SidePanel.extensions);
      expect(controller.isOpen, isFalse);
    });

    test('סגירה כשאין חלונית אינה מודיעה', () {
      controller.close();
      expect(notifications, 0);
    });

    test('session חדש בכל פתיחה, גם של אותה חלונית אחרי סגירה', () {
      controller.open(SidePanel.library);
      final first = controller.session;
      controller.close();
      expect(controller.session, first);

      controller.open(SidePanel.library);
      expect(controller.session, isNot(first));
    });
  });

  group('openSearch', () {
    test('מעביר את הבקשה, ובקשה נוספת פותחת חיפוש חדש', () {
      const request = SearchPanelRequest(
        initialSearchMode: SearchMode.advanced,
      );
      controller.openSearch(request);
      expect(controller.panel, SidePanel.search);
      expect(controller.searchRequest, same(request));
      final session = controller.session;

      controller.openSearch();
      expect(controller.session, isNot(session));
      expect(controller.searchRequest.initialSearchMode, isNull);
    });

    test('פתיחה רגילה אינה יורשת בקשת חיפוש קודמת', () {
      controller.openSearch(
        const SearchPanelRequest(initialSearchMode: SearchMode.advanced),
      );
      controller.close();
      controller.open(SidePanel.search);
      expect(controller.searchRequest.initialSearchMode, isNull);
    });
  });

  group('beforeOpen', () {
    test('false מבטל את הפתיחה ומשאיר את המצב הקודם', () {
      controller.open(SidePanel.library);
      final session = controller.session;
      controller.beforeOpen = () => false;

      controller.open(SidePanel.findRef);
      controller.openSearch();
      expect(controller.panel, SidePanel.library);
      expect(controller.session, session);
      expect(notifications, 1);

      controller.close();
      expect(controller.isOpen, isFalse);
    });

    test('נקרא לפני כל פתיחה, ולא כשהחלונית כבר פתוחה או נסגרת', () {
      final panelsBefore = <SidePanel?>[];
      controller.beforeOpen = () {
        panelsBefore.add(controller.panel);
        return true;
      };

      controller.open(SidePanel.library);
      controller.open(SidePanel.library);
      controller.toggle(SidePanel.findRef);
      controller.close();
      expect(panelsBefore, [null, SidePanel.library]);
      expect(controller.isOpen, isFalse);
    });
  });

  group('back', () {
    test('עמוד משנה חוזר שלב אחד, ורק אחר כך החלונית נסגרת', () {
      controller.open(SidePanel.library);
      var pageOpen = true;
      controller.contentBack = () {
        final handled = pageOpen;
        pageOpen = false;
        return handled;
      };

      controller.back();
      expect(controller.panel, SidePanel.library);
      controller.back();
      expect(controller.isOpen, isFalse);
    });

    test('בלי עמוד משנה סוגר מיד', () {
      controller.open(SidePanel.tools);
      controller.back();
      expect(controller.isOpen, isFalse);
    });

    test('החזרה של חלונית קודמת אינה נשארת אחרי החלפה או חיפוש חדש', () {
      for (final reopen in [
        () => controller.open(SidePanel.findRef),
        () => controller.openSearch(),
      ]) {
        controller.open(SidePanel.library);
        controller.contentBack = () => fail('נקרא תוכן שהוחלף');
        reopen();
        controller.back();
        expect(controller.isOpen, isFalse);
      }
    });

    test('פתיחה שנחסמה משאירה את החזרה של החלונית הפתוחה', () {
      controller.open(SidePanel.library);
      controller.contentBack = () => true;
      controller.beforeOpen = () => false;
      controller.open(SidePanel.findRef);
      controller.back();
      expect(controller.panel, SidePanel.library);
    });
  });

  test('לכל חלון בקר משלו', () {
    final keys = AppWindowKeys(id: const AppWindowId('other-window'));
    final other = SidePanelsController.forWindow(keys);
    expect(other, isNot(same(controller)));
    expect(SidePanelsController.forWindow(keys), same(other));

    controller.open(SidePanel.library);
    expect(other.isOpen, isFalse);
  });

  group('SidePanelScope', () {
    Future<BuildContext> pumpInScope(WidgetTester tester) async {
      controller.open(SidePanel.findRef);
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: SidePanelScope(
            controller: controller,
            session: controller.session,
            child: SizedBox(key: key),
          ),
        ),
      );
      return key.currentContext!;
    }

    testWidgets('closeSurface בחלונית סוגר אותה בלבד', (tester) async {
      final context = await pumpInScope(tester);
      expect(SidePanelScope.isSurfaceActive(context), isTrue);

      SidePanelScope.closeSurface(context);
      expect(controller.isOpen, isFalse);
      expect(SidePanelScope.isSurfaceActive(context), isFalse);
      expect(context.mounted, isTrue, reason: 'הדף שמתחת לא נסגר');
    });

    testWidgets('תוכן של פתיחה קודמת אינו סוגר חלונית שנפתחה אחריו', (
      tester,
    ) async {
      final context = await pumpInScope(tester);
      final close = SidePanelScope.closerOf(context);
      controller.open(SidePanel.library);

      expect(SidePanelScope.maybeOf(context)!.isOpen, isFalse);
      SidePanelScope.closeSurface(context);
      close();
      expect(controller.panel, SidePanel.library);
    });

    testWidgets('דיאלוג מעל החלונית — היא אינה הפעילה', (tester) async {
      final context = await pumpInScope(tester);
      showDialog<void>(
        context: context,
        builder: (_) => const Dialog(child: Text('דיאלוג')),
      );
      await tester.pumpAndSettle();
      expect(SidePanelScope.isSurfaceActive(context), isFalse);

      Navigator.of(tester.element(find.text('דיאלוג'))).pop();
      await tester.pumpAndSettle();
      expect(SidePanelScope.isSurfaceActive(context), isTrue);
    });

    testWidgets('closeSurface בדיאלוג מחזיר תוצאה ואינו סוגר חלונית', (
      tester,
    ) async {
      final key = GlobalKey();
      await tester.pumpWidget(MaterialApp(home: SizedBox(key: key)));
      controller.open(SidePanel.library);
      final result = showDialog<int>(
        context: key.currentContext!,
        builder: (_) => const Dialog(child: Text('דיאלוג')),
      );
      await tester.pumpAndSettle();

      SidePanelScope.closeSurface(tester.element(find.text('דיאלוג')), 7);
      await tester.pumpAndSettle();
      expect(await result, 7);
      expect(find.text('דיאלוג'), findsNothing);
      expect(controller.panel, SidePanel.library);
    });
  });
}
