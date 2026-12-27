part of 'plugin_runtime_dispatcher_test.dart';

void _lifecycleTests() {
  group('foreground suspend/resume', () {
    const pidA = 'plugin.a';
    const pidB = 'plugin.b';

    setUp(_d.resetVisibilityForTesting);

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    });

    tearDown(() {
      _d.unregisterController(pidA);
      _d.unregisterController(pidA, instanceId: 'background');
      _d.unregisterController(pidB);
      // שחזור ה-repository האמיתי לטסטים שהזריקו fake.
      _d.repositoryForTesting = PluginRegistryRepository();
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('מעבר מתוסף לתוסף משהה את הקודם ומחדש את הנכנס', () async {
      final a = _LifecycleFakeController();
      final b = _LifecycleFakeController();
      _d.registerController(pidA, a);
      _d.registerController(pidB, b);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      expect(a.resumeCalls, 1);
      expect(a.jsEvents.last, contains('plugin.resumed'));

      _d.setVisiblePluginInstances({_fg(pidB)});
      await pumpEventQueue();
      expect(a.pauseCalls, 1);
      expect(a.jsEvents, contains(contains('plugin.suspended')));
      expect(b.resumeCalls, 1);
      // LOW אחרי ההשהיה מקצץ את ה-working set של ה-renderer המוקפא.
      expect(a.memoryLevels, [
        MemoryUsageTargetLevel.NORMAL,
        MemoryUsageTargetLevel.LOW,
      ]);
      expect(b.memoryLevels, [MemoryUsageTargetLevel.NORMAL]);
    });

    test('ללא pause native המדיה מושהית ונשלחים אירועי lifecycle', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();

      expect(a.resumeCalls, 0);
      expect(a.pauseCalls, 0);
      expect(a.memoryLevels, isEmpty);
      expect(a.mediaSuspension, [false, true]);
      expect(a.jsEvents, contains(contains('plugin.resumed')));
      expect(a.jsEvents, contains(contains('plugin.suspended')));
    });

    test('יציאה ממסך העיון משהה, וחזרה מחדשת', () async {
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      expect(a.resumeCalls, 1);

      _d.setReaderScreenVisible(false);
      await pumpEventQueue();
      expect(a.pauseCalls, 1);

      _d.setReaderScreenVisible(true);
      await pumpEventQueue();
      expect(a.resumeCalls, 2);
    });

    test('הסתרת החלון משהה, והצגתו מחדשת', () async {
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);
      addTearDown(() => _d.setWindowShown(true));

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      expect(a.resumeCalls, 1);

      _d.setWindowShown(false);
      await pumpEventQueue();
      expect(a.pauseCalls, 1);

      _d.setWindowShown(true);
      await pumpEventQueue();
      expect(a.resumeCalls, 2);
    });

    group('נראות לפי חלון', () {
      const viewB = 7;

      test('עזיבת מסך העיון בחלון אחד אינה משהה תוסף בחלון אחר', () async {
        final a = _LifecycleFakeController();
        final b = _LifecycleFakeController();
        _d.registerController(pidA, a);
        _d.registerController(pidB, b);

        _d.setVisiblePluginInstances({_fg(pidA)});
        _d.setVisiblePluginInstances({_fg(pidB)}, viewId: viewB);
        await pumpEventQueue();
        expect(a.resumeCalls, 1);
        expect(b.resumeCalls, 1);
        expect(_d.isInstanceVisible(_fg(pidA)), isTrue);
        expect(_d.isInstanceVisible(_fg(pidB)), isTrue);

        _d.setReaderScreenVisible(false, viewId: viewB);
        await pumpEventQueue();
        expect(b.pauseCalls, 1);
        expect(a.pauseCalls, 0);

        // עדכון הטאבים בחלון B אינו דורס את הנראות של הראשי.
        _d.setVisiblePluginInstances(const {}, viewId: viewB);
        await pumpEventQueue();
        expect(a.pauseCalls, 0);
        expect(_d.isInstanceVisible(_fg(pidB)), isFalse);
      });

      test('הסתרת הראשי משהה רק את התוספים שבו', () async {
        final a = _LifecycleFakeController();
        final b = _LifecycleFakeController();
        _d.registerController(pidA, a);
        _d.registerController(pidB, b);

        _d.setVisiblePluginInstances({_fg(pidA)});
        _d.setVisiblePluginInstances({_fg(pidB)}, viewId: viewB);
        await pumpEventQueue();

        _d.setWindowShown(false);
        await pumpEventQueue();
        expect(a.pauseCalls, 1);
        expect(b.pauseCalls, 0);
      });

      test('forgetWindow משהה את מה שהוצג בחלון שנסגר', () async {
        final b = _LifecycleFakeController();
        _d.registerController(pidB, b);

        _d.setVisiblePluginInstances({_fg(pidB)}, viewId: viewB);
        await pumpEventQueue();
        expect(b.resumeCalls, 1);

        _d.forgetWindow(viewB);
        await pumpEventQueue();
        expect(b.pauseCalls, 1);
        expect(_d.isInstanceVisible(_fg(pidB)), isFalse);
      });

      test('forgetWindow של החלון הראשי אינו עושה דבר', () async {
        final a = _LifecycleFakeController();
        _d.registerController(pidA, a);

        _d.setVisiblePluginInstances({_fg(pidA)});
        await pumpEventQueue();
        _d.forgetWindow(PluginRuntimeDispatcher.mainViewId);
        await pumpEventQueue();
        expect(a.pauseCalls, 0);
        expect(_d.isInstanceVisible(_fg(pidA)), isTrue);
      });
    });

    test('instance הרקע אינו מושהה ביציאה', () async {
      final bg = _LifecycleFakeController();
      _d.registerController(pidA, bg, instanceId: 'background');

      _d.setVisiblePluginInstances({_fg(pidA)});
      _d.setReaderScreenVisible(false);
      await pumpEventQueue();

      expect(bg.pauseCalls, 0);
      expect(bg.resumeCalls, 0);
    });

    test('תוסף עם foreground ורקע — רק ה-foreground מושהה', () async {
      final fg = _LifecycleFakeController();
      final bg = _LifecycleFakeController();
      _d.registerController(pidA, fg, instanceId: 'default');
      _d.registerController(pidA, bg, instanceId: 'background');

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setReaderScreenVisible(false);
      await pumpEventQueue();

      expect(fg.pauseCalls, 1);
      expect(bg.pauseCalls, 0);
    });

    test('מעבר לכרטיסיה שאינה תוסף משהה אותו ולא מנסה לחדש', () async {
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();

      expect(a.pauseCalls, 1);
    });

    test('אירוע ממוקד מחדש foreground מושהה כשאין background', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(enabled: true);
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();
      final resumeCalls = a.resumeCalls;
      final pauseCalls = a.pauseCalls;
      a.jsEvents.clear();

      await _d.dispatchEventToPlugin(pidA, 'reader.toolbar_item_clicked', {
        'itemId': 'mark',
      }, preferBackground: true);

      expect(a.resumeCalls, resumeCalls + 1);
      // אין הקפאה מיידית אחרי המסירה: אירוע ממוקד פותח לרוב טיפול אסינכרוני
      // (למשל בקשת חיפוש שעונה דרך ה-bridge), והקפאה באמצע הייתה בולעת את
      // התשובה. ההקפאה החוזרת נדחית לחלון חסד (טיימר, מחוץ לבדיקה הזו).
      expect(a.pauseCalls, pauseCalls);
      expect(a.jsEvents, hasLength(2));
      expect(a.jsEvents[0], contains('plugin.resumed'));
      expect(a.jsEvents[1], contains('reader.toolbar_item_clicked'));
    });

    test('מסירה לטאב מושהה שאינה מאומתת — הדף נטען מחדש והאירוע ממתין '
        'למסירה חוזרת', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(enabled: true);
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();
      a.jsEvents.clear();
      // מדמה את מצב הזומבי: ההרצה רצה אך לא ב-world של הדף האמיתי.
      a.callAsyncOutcome = 'no-page-world';
      PluginRestoreStateStore.instance.set(_fg(pidA), {'schemaVersion': 1});
      addTearDown(() => PluginRestoreStateStore.instance.remove(_fg(pidA)));

      await _d.dispatchEventToPlugin(pidA, 'reader.toolbar_item_clicked', {
        'itemId': 'mark',
      }, preferBackground: true);

      expect(a.reloadCalls, 1);
      // אירוע ה-lifecycle (plugin.resumed) עדיין נשלח, אבל האירוע הממוקד
      // עצמו לא נמסר לדף הזומבי.
      expect(
        a.jsEvents.where((e) => e.contains('reader.toolbar_item_clicked')),
        isEmpty,
      );

      // אחרי ה-reload הדף חוזר בריא — boot מסתיים והאירוע שנרשם נמסר מחדש.
      a.callAsyncOutcome = true;
      await _d.onForegroundInstanceReady(pidA);
      await pumpEventQueue();
      expect(
        a.jsEvents.where((e) => e.contains('reader.toolbar_item_clicked')),
        isNotEmpty,
      );
    });

    test('מסירה מאומתת לטאב מושהה — בלי reload', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(enabled: true);
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();
      a.jsEvents.clear();

      await _d.dispatchEventToPlugin(pidA, 'reader.toolbar_item_clicked', {
        'itemId': 'mark',
      }, preferBackground: true);

      expect(a.reloadCalls, 0);
      expect(
        a.jsEvents.where((e) => e.contains('reader.toolbar_item_clicked')),
        hasLength(1),
      );
    });

    test('פתיחת תוסף מוסרת את האירוע ל-foreground המושהה', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(enabled: true);
      final foreground = _LifecycleFakeController();
      final background = _LifecycleFakeController();
      _d.registerController(pidA, foreground);
      _d.registerController(pidA, background, instanceId: 'background');

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();
      foreground.jsEvents.clear();

      await _d.dispatchEventToPlugin(pidA, 'reader.toolbar_item_clicked', {
        'itemId': 'mark',
      }, resumeForegroundIfNeeded: true);

      expect(
        foreground.jsEvents,
        contains(contains('reader.toolbar_item_clicked')),
      );
      expect(background.jsEvents, isEmpty);
    });

    Future<_LifecycleFakeController> suspendedPlugin() async {
      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);
      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();
      a.jsEvents.clear();
      return a;
    }

    test('theme שהשתנה בזמן ההשהיה נמסר ב-resume ולא לדף המושהה', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      final a = await suspendedPlugin();

      await _d.dispatchEvent('theme.changed', {'mode': 'dark'});
      expect(a.jsEvents, isEmpty);

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();

      expect(a.resumeCalls, 2);
      expect(
        a.jsEvents,
        contains(allOf(contains('theme.changed'), contains('dark'))),
      );
    });

    test('חידוש לא שולח theme כשאין הרשאת events.subscribe', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: false,
      );
      final a = await suspendedPlugin();
      await _d.dispatchEvent('theme.changed', {'mode': 'dark'});

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();

      expect(a.resumeCalls, 2);
      expect(a.jsEvents.any((e) => e.contains('theme.changed')), isFalse);
    });

    test('חידוש לא שולח theme כשהתוסף מושבת', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(enabled: false);
      final a = await suspendedPlugin();
      await _d.dispatchEvent('theme.changed', {'mode': 'dark'});

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();

      expect(a.jsEvents.any((e) => e.contains('theme.changed')), isFalse);
    });

    test('חידוש בלי שינוי theme בזמן ההשהיה — לא שולח theme.changed', () async {
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      await _d.dispatchEvent('theme.changed', {'mode': 'dark'});
      final a = await suspendedPlugin();

      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();

      expect(a.jsEvents.any((e) => e.contains('theme.changed')), isFalse);
    });
  });

  // ── serialization של פעולות מחזור-חיים (race בין reconciles חופפים) ────────

  group('lifecycle serialization', () {
    const pidA = 'plugin.a';
    const pidB = 'plugin.b';

    setUp(_d.resetVisibilityForTesting);

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    });

    tearDown(() {
      _d.unregisterController(pidA);
      _d.unregisterController(pidB);
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('מופע חדש מתחדש מיד, והשהיית המופע הקודם ממתינה לחידוש שלו', () async {
      final log = <String>[];
      final a = _SlowController('a', log);
      final b = _SlowController('b', log);
      _d.registerController(pidA, a);
      _d.registerController(pidB, b);

      // חוסמים את resume של A כדי לדמות reconcile איטי שעדיין רץ.
      a.resumeGate = Completer<void>();

      _d.setVisiblePluginInstances({
        _fg(pidA),
      }); // reconcile #1: resume A (נחסם)
      await pumpEventQueue();
      // ל-B תור נפרד; השהיית A חייבת להמתין ל-resume של A.
      _d.setVisiblePluginInstances({_fg(pidB)});
      await pumpEventQueue();
      expect(
        log,
        equals([
          'a:resume:start',
          'b:resume:start',
          'b:resume:end',
          'b:js:resumed',
        ]),
        reason: 'מופע איטי אינו מעכב את המופע שהמשתמש כבר הציג',
      );

      // אחרי חידוש A, ההשהיה שלו ממשיכה באותו תור.
      a.resumeGate!.complete();
      await pumpEventQueue();

      expect(
        log,
        equals([
          'a:resume:start',
          'b:resume:start',
          'b:resume:end',
          'b:js:resumed',
          'a:resume:end',
          'a:js:resumed',
          'a:js:suspended',
          'a:pause:start',
          'a:pause:end',
        ]),
      );
    });

    test(
      'מעבר מתוסף לתוסף: המופע הנכנס מתחדש לפני שהיוצא מושהה (בלי הבזק שחור)',
      () async {
        final log = <String>[];
        final a = _SlowController('a', log);
        final b = _SlowController('b', log);
        _d.registerController(pidA, a);
        _d.registerController(pidB, b);
        _d.setVisiblePluginInstances({_fg(pidA)});
        await pumpEventQueue();
        log.clear();

        // משהים את ה-JS של A כדי לוודא שהחידוש של B אינו ממתין לו.
        a.jsGate = Completer<void>();
        _d.setVisiblePluginInstances({_fg(pidB)});
        await pumpEventQueue();

        expect(log, containsAllInOrder(['b:resume:start', 'b:resume:end']));
        expect(log, isNot(contains('a:pause:start')));

        a.jsGate!.complete();
        await pumpEventQueue();
        expect(log.last, 'a:pause:end');
      },
    );
  });

  // ── controller שנרשם אחרי הבחירה (טעינה ראשונה / נטען לרקע) ───────────────

  group('onForegroundInstanceReady', () {
    const pidA = 'plugin.a';
    const pidB = 'plugin.b';

    setUp(_d.resetVisibilityForTesting);

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    });

    tearDown(() {
      _d.unregisterController(pidA);
      _d.unregisterController(pidB);
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('תוסף שנטען כשהוא ה-foreground הנבחר — אינו מושהה', () async {
      // הבחירה מגיעה לפני שה-controller קיים (טעינה ראשונה).
      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();

      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);
      await _d.onForegroundInstanceReady(pidA);

      expect(a.pauseCalls, 0);
    });

    test('תוסף שנטען כשכבר עברו ממנו — מושהה מיד', () async {
      // בוחרים A ואז B עוד לפני ש-A נטען; A נבנה בכרטיסיה שאינה מוצגת.
      _d.setVisiblePluginInstances({_fg(pidA)});
      _d.setVisiblePluginInstances({_fg(pidB)});
      await pumpEventQueue();

      final a = _LifecycleFakeController();
      _d.registerController(pidA, a);
      await _d.onForegroundInstanceReady(pidA);

      expect(a.pauseCalls, 1);
      expect(a.jsEvents, contains(contains('suspended')));
    });
  });
}
