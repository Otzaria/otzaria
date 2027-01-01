part of 'plugin_runtime_dispatcher_test.dart';

void _instanceTests() {
  group('אירוע ממוקד לתוסף בלי מנוע חי', () {
    late List<String> opened;

    setUp(() {
      opened = [];
      PluginPageLauncher.instance.navigator = opened.add;
    });

    tearDown(() {
      PluginPageLauncher.instance.navigator = null;
    });

    test('בלי הרשאת ריצה ברקע — לחיצה נופלת לפתיחת דף התוסף', () async {
      addTearDown(
        () => PluginPageLauncher.instance.markPageClosed('lazy-none'),
      );

      await PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
        'lazy-none',
        'reader.toolbar_item_clicked',
        {'itemId': 'b1'},
        preferBackground: true,
      );

      expect(opened, ['lazy-none']);
    });

    test('פריט דקלרטיבי שורד סגירת מופע רקע (כיבוי עצל)', () async {
      const pid = 'contrib.survives';
      final repo = _ContributionsRepo();
      final plugin = InstalledPlugin(
        pluginId: pid,
        name: 'Test',
        version: '1.0.0',
        installPath: '/plugins/$pid',
        entrypointPath: 'index.html',
        enabled: true,
        pinned: false,
        manifest: PluginManifest.fromJson({
          'schemaVersion': 1,
          'id': pid,
          'name': 'Test',
          'version': '1.0.0',
          'entrypoint': 'index.html',
          'permissions': const <String>[],
          'contributes': {
            'startup': {
              'toolbarItems': [
                {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
              ],
            },
          },
        }),
        installedAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await PluginStartupContributionsService.instance.sync([plugin], repo);
      addTearDown(() async {
        await PluginStartupContributionsService.instance.sync(const [], repo);
        PluginToolbarRegistry.instance.removeAll(pid);
      });

      PluginRuntimeDispatcher.instance.registerController(
        pid,
        _FakeController(),
        instanceId: 'background',
      );
      PluginRuntimeDispatcher.instance.unregisterController(
        pid,
        instanceId: 'background',
      );

      expect(
        PluginToolbarRegistry.instance.getAll().where(
          (record) => record.$1 == pid,
        ),
        hasLength(1),
        reason:
            'ניקוי ה-registries בסגירת ה-controller חייב להחזיר '
            'רישומים דקלרטיביים',
      );
    });

    test('עם הרשאת ריצה ברקע — האירוע נכנס לתור ההערה ולא נפתח דף', () async {
      PluginLazyActivationService.instance.syncPlugin(
        'lazy-ok',
        broadcastTopics: const {},
        scheduleStartup: false,
      );
      addTearDown(
        () => PluginLazyActivationService.instance.removePlugin('lazy-ok'),
      );

      await PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
        'lazy-ok',
        'reader.toolbar_item_clicked',
        {'itemId': 'b1'},
        preferBackground: true,
      );

      expect(opened, isEmpty);
    });

    test('תנאי when שאינו מתקיים — האירוע נזרק ולא נפתח דף התוסף', () async {
      final activated = <String>[];
      PluginLazyActivationService.instance.backgroundActivator = (id) async {
        activated.add(id);
      };
      PluginLazyActivationService.instance.syncPlugin(
        'lazy-when',
        broadcastTopics: const {},
        scheduleStartup: false,
        activationConditions: {
          'reader.toolbar_item_clicked': PluginWhenCondition.fromJson(const {
            'storage': {'key': 'on', 'equals': true},
          }),
        },
      );
      addTearDown(() {
        PluginLazyActivationService.instance.removePlugin('lazy-when');
        PluginLazyActivationService.instance.backgroundActivator = null;
      });

      await PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
        'lazy-when',
        'reader.toolbar_item_clicked',
        {'itemId': 'b1'},
        preferBackground: true,
      );

      expect(opened, isEmpty);
      expect(activated, isEmpty);
    });

    test('תנאי when שמתקיים — המנוע מוער כרגיל', () async {
      final activated = <String>[];
      PluginLazyActivationService.instance.backgroundActivator = (id) async {
        activated.add(id);
      };
      PluginLazyActivationService.instance.syncPlugin(
        'lazy-when-ok',
        broadcastTopics: const {},
        scheduleStartup: false,
        activationConditions: {
          'reader.toolbar_item_clicked': PluginWhenCondition.fromJson(const {
            'storage': {'key': 'on', 'exists': false},
          }),
        },
      );
      addTearDown(() {
        PluginLazyActivationService.instance.removePlugin('lazy-when-ok');
        PluginLazyActivationService.instance.backgroundActivator = null;
      });

      await PluginRuntimeDispatcher.instance.dispatchEventToPlugin(
        'lazy-when-ok',
        'reader.toolbar_item_clicked',
        {'itemId': 'b1'},
        preferBackground: true,
      );

      expect(opened, isEmpty);
      expect(activated, ['lazy-when-ok']);
    });
  });

  // ── ריבוי מופעים קדמיים של אותו תוסף ──────────────────────────────────────

  group('multi-instance foreground', () {
    const pid = 'multi.test.plugin';
    const i1 = 'instance-1';
    const i2 = 'instance-2';

    setUp(() {
      _d.resetVisibilityForTesting();
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      _d.invalidatePlugin(pid);
    });

    tearDown(() {
      _d.unregisterController(pid, instanceId: i1);
      _d.unregisterController(pid, instanceId: i2);
      _d.unregisterController(pid, instanceId: 'background');
      _d.repositoryForTesting = PluginRegistryRepository();
      debugDefaultTargetPlatformOverride = null;
    });

    test('broadcast מגיע לשני המופעים הקדמיים החיים ולא לרקע', () async {
      final a = _LifecycleFakeController();
      final b = _LifecycleFakeController();
      final bg = _LifecycleFakeController();
      _d.registerController(pid, a, instanceId: i1);
      _d.registerController(pid, b, instanceId: i2);
      _d.registerController(pid, bg, instanceId: 'background');

      _d.setVisiblePluginInstances({_fg(pid, i1), _fg(pid, i2)});
      await pumpEventQueue();
      a.jsEvents.clear();
      b.jsEvents.clear();

      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});

      expect(a.jsEvents, contains(contains('navigation.changed')));
      expect(b.jsEvents, contains(contains('navigation.changed')));
      expect(bg.jsEvents, isEmpty);
    });

    test('השהיית מופע אחד אינה נוגעת במופע השני', () async {
      final a = _LifecycleFakeController();
      final b = _LifecycleFakeController();
      _d.registerController(pid, a, instanceId: i1);
      _d.registerController(pid, b, instanceId: i2);

      _d.setVisiblePluginInstances({_fg(pid, i1), _fg(pid, i2)});
      await pumpEventQueue();
      expect(a.resumeCalls, 1);
      expect(b.resumeCalls, 1);

      // המופע השני יוצא מהתצוגה — רק הוא מושהה.
      _d.setVisiblePluginInstances({_fg(pid, i1)});
      await pumpEventQueue();

      expect(b.pauseCalls, 1);
      expect(a.pauseCalls, 0);

      // broadcast ממשיך להגיע רק למופע החי.
      a.jsEvents.clear();
      b.jsEvents.clear();
      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});
      expect(a.jsEvents, contains(contains('navigation.changed')));
      expect(b.jsEvents, isEmpty);
    });

    test(
      'ביטול רישום מופע אחד אינו מוחק את השני ואינו מנקה registries',
      () async {
        PluginToolbarRegistry.instance.register(
          pid,
          const PluginToolbarItem(
            id: 'toolbar',
            title: 'Toolbar',
            icon: 'apps_24_regular',
          ),
        );
        addTearDown(() => PluginToolbarRegistry.instance.removeAll(pid));
        final a = _LifecycleFakeController();
        final b = _LifecycleFakeController();
        _d.registerController(pid, a, instanceId: i1);
        _d.registerController(pid, b, instanceId: i2);
        _d.setVisiblePluginInstances({_fg(pid, i2)});
        await pumpEventQueue();

        _d.unregisterController(pid, instanceId: i1);

        expect(
          PluginToolbarRegistry.instance.getAll().where((r) => r.$1 == pid),
          hasLength(1),
        );
        b.jsEvents.clear();
        await _d.dispatchEvent('navigation.changed', {'screen': 'library'});
        expect(b.jsEvents, contains(contains('navigation.changed')));
      },
    );

    test('כשכל המופעים הקדמיים מושהים — האירוע נופל לרקע', () async {
      final a = _LifecycleFakeController();
      final bg = _LifecycleFakeController();
      _d.registerController(pid, a, instanceId: i1);
      _d.registerController(pid, bg, instanceId: 'background');

      _d.setVisiblePluginInstances({_fg(pid, i1)});
      await pumpEventQueue();
      _d.setVisiblePluginInstances(const {});
      await pumpEventQueue();
      a.jsEvents.clear();

      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});

      expect(bg.jsEvents, contains(contains('navigation.changed')));
      expect(a.jsEvents, isEmpty);
    });

    test('אירוע ממוקד עם instanceId מגיע למופע הזה בלבד', () async {
      final a = _LifecycleFakeController();
      final b = _LifecycleFakeController();
      _d.registerController(pid, a, instanceId: i1);
      _d.registerController(pid, b, instanceId: i2);
      _d.setVisiblePluginInstances({_fg(pid, i1), _fg(pid, i2)});
      await pumpEventQueue();
      a.jsEvents.clear();
      b.jsEvents.clear();

      await _d.dispatchEventToPlugin(pid, 'reader.context_menu_item_clicked', {
        'itemId': 'mark',
      }, instanceId: i2);

      expect(b.jsEvents, contains(contains('context_menu_item_clicked')));
      expect(a.jsEvents, isEmpty);
    });

    test(
      'resetVisibilityForTesting מנקה השהיות ונראות של כל המופעים',
      () async {
        final a = _LifecycleFakeController();
        final b = _LifecycleFakeController();
        _d.registerController(pid, a, instanceId: i1);
        _d.registerController(pid, b, instanceId: i2);
        _d.setVisiblePluginInstances({_fg(pid, i1), _fg(pid, i2)});
        await pumpEventQueue();
        _d.setVisiblePluginInstances(const {});
        await pumpEventQueue();

        _d.resetVisibilityForTesting();

        // דגלי ההשהיה נוקו — broadcast מגיע שוב לשני המופעים.
        a.jsEvents.clear();
        b.jsEvents.clear();
        await _d.dispatchEvent('navigation.changed', {'screen': 'library'});
        expect(a.jsEvents, contains(contains('navigation.changed')));
        expect(b.jsEvents, contains(contains('navigation.changed')));
      },
    );
  });

  group('מסירת שידור מקבילית', () {
    const pidStuck = 'parallel.stuck';
    const pidFast = 'parallel.fast';

    setUp(() {
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      _d.invalidatePlugin(pidStuck);
      _d.invalidatePlugin(pidFast);
    });

    tearDown(() {
      _d.unregisterController(pidStuck);
      _d.unregisterController(pidFast);
      _d.repositoryForTesting = PluginRegistryRepository();
    });

    test('WebView תקוע של תוסף אחד אינו חוסם מסירה לתוסף אחר', () async {
      final stuck = _GatedController()..gate = Completer<void>();
      final fast = _LifecycleFakeController();
      _d.registerController(pidStuck, stuck);
      _d.registerController(pidFast, fast);

      final dispatch = _d.dispatchEvent('navigation.changed', {
        'screen': 'library',
      });
      await pumpEventQueue();

      // התוסף התקוע עדיין תלוי, אך התוסף המהיר כבר קיבל את האירוע.
      expect(fast.jsEvents, contains(contains('navigation.changed')));
      expect(stuck.jsEvents, isEmpty);

      stuck.gate!.complete();
      await dispatch;
      expect(stuck.jsEvents, hasLength(1));
    });
  });

  group('סימון controller שפג לו הזמן', () {
    const pidA = 'timeout.a';
    const pidB = 'timeout.b';

    setUp(() {
      _d.resetVisibilityForTesting();
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      _d.invalidatePlugin(pidA);
      _d.invalidatePlugin(pidB);
    });

    tearDown(() {
      _d.unregisterController(pidA);
      _d.unregisterController(pidB);
      _d.repositoryForTesting = PluginRegistryRepository();
      debugDefaultTargetPlatformOverride = null;
    });

    test('מופע שפג לו הזמן מדולג בשידור הבא', () async {
      final stuck = _TimingOutController();
      _d.registerController(pidA, stuck);

      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});
      expect(stuck.evalCalls, 1);

      stuck.timeOut = false;
      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});

      expect(
        stuck.evalCalls,
        1,
        reason: 'בלי הסימון כל שידור היה משלם שוב 3 שניות על אותו מופע',
      );
    });

    test('מופע תקוע אינו מונע מסירה למופע אחר של אותו תוסף', () async {
      final stuck = _TimingOutController();
      final healthy = _LifecycleFakeController();
      _d.registerController(pidA, stuck, instanceId: 'i1');
      _d.registerController(pidA, healthy, instanceId: 'i2');
      addTearDown(() {
        _d.unregisterController(pidA, instanceId: 'i1');
        _d.unregisterController(pidA, instanceId: 'i2');
      });

      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});
      healthy.jsEvents.clear();
      stuck.timeOut = false;

      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});

      expect(stuck.evalCalls, 1);
      expect(healthy.jsEvents, hasLength(1));
    });

    test('registerController מסיר את הסימון', () async {
      final stuck = _TimingOutController();
      _d.registerController(pidA, stuck);
      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});

      stuck.timeOut = false;
      _d.registerController(pidA, stuck);
      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});

      expect(stuck.evalCalls, 2);
    });

    test('unregisterController מסיר את הסימון', () async {
      // אותו object משמש שני תוספים: הסימון הוא לפי controller, ולכן ביטול
      // הרישום באחד נמדד דרך מסירה לשני — בלי register מחדש שגם הוא מנקה.
      final shared = _TimingOutController();
      _d.registerController(pidA, shared);
      _d.registerController(pidB, shared);

      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});
      final afterTimeout = shared.evalCalls;
      shared.timeOut = false;
      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});
      expect(shared.evalCalls, afterTimeout, reason: 'שני התוספים מדלגים');

      _d.unregisterController(pidA);
      await _d.dispatchEvent('navigation.changed', {'screen': 'more'});

      expect(shared.evalCalls, afterTimeout + 1);
    });

    test('החייאת מופע קדמי מסירה את הסימון', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final stuck = _TimingOutController();
      _d.registerController(pidA, stuck);

      await _d.dispatchEvent('navigation.changed', {'screen': 'library'});
      expect(stuck.evalCalls, 1);
      stuck.timeOut = false;

      // החייאה דרך מסך העיון — resume מסיר את הסימון.
      _d.setVisiblePluginInstances({_fg(pidA)});
      await pumpEventQueue();
      final afterResume = stuck.evalCalls;

      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});

      expect(stuck.evalCalls, afterResume + 1);
    });
  });

  group('סגירת טאב תוך כדי פעולה אסינכרונית', () {
    tearDown(() => _d.repositoryForTesting = PluginRegistryRepository());

    test('הסרת תוסף באמצע ה-await אינה מפילה את השידור', () async {
      const pids = [
        'crash.a',
        'crash.b',
        'crash.c',
        'crash.d',
        'crash.e',
        'crash.f',
      ];
      final controllers = {
        for (final pid in pids) pid: _FakeWebViewController(),
      };
      controllers.forEach(_d.registerController);
      addTearDown(() {
        for (final pid in pids) {
          _d.unregisterController(pid);
        }
      });

      _d.repositoryForTesting = _TabClosingRepo(
        onFirstEnabledCheck: () => _d.unregisterController(pids.last),
      );

      await expectLater(
        _d.dispatchEvent('navigation.changed', {'screen': 'library'}),
        completes,
      );

      for (final pid in pids.take(pids.length - 1)) {
        expect(controllers[pid]!.evaluateJavascriptCalls, 1, reason: pid);
      }
      expect(controllers[pids.last]!.evaluateJavascriptCalls, 0);
    });

    test('הסרת תוסף בבדיקת ההרשאה אינה מונעת resume מתוסף אחר', () async {
      const closing = 'perm.closing';
      const survivor = 'perm.survivor';
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      _d.resetVisibilityForTesting();
      await _d.dispatchEvent('theme.changed', {'mode': 'dark'});

      final closingController = _LifecycleFakeController();
      final survivorController = _LifecycleFakeController();
      _d.registerController(closing, closingController);
      _d.registerController(survivor, survivorController);
      addTearDown(() {
        _d.unregisterController(closing);
        _d.unregisterController(survivor);
      });

      _d.repositoryForTesting = _TabClosingRepo(
        onPermissionCheck: (pluginId) {
          if (pluginId == closing) _d.unregisterController(closing);
        },
      );

      _d.setVisiblePluginInstances({_fg(closing), _fg(survivor)});
      await pumpEventQueue();

      expect(survivorController.resumeCalls, 1);
    });
  });
}
