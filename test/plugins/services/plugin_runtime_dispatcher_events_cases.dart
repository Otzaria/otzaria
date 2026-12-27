part of 'plugin_runtime_dispatcher_test.dart';

void _eventTests() {
  group('registerController / unregisterController', () {
    tearDown(_cleanupControllers);

    test('unregister פעמיים הוא no-op', () {
      _d.registerController(_kPid, _FakeController());
      _d.unregisterController(_kPid);
      expect(() => _d.unregisterController(_kPid), returnsNormally);
    });

    test('ניקוי מופע ישן אינו בעלים של controller חלופי', () {
      final oldController = _FakeController();
      final replacementController = _FakeController();
      _d.registerController(_kPid, oldController, instanceId: 'background');
      _d.registerController(
        _kPid,
        replacementController,
        instanceId: 'background',
      );

      expect(
        _d.ownsController(_kPid, oldController, instanceId: 'background'),
        isFalse,
      );
      expect(
        _d.ownsController(
          _kPid,
          replacementController,
          instanceId: 'background',
        ),
        isTrue,
      );
    });

    test('invalidatePlugin על plugin לא רשום אינו קורס', () {
      expect(() => _d.invalidatePlugin('no.such.plugin'), returnsNormally);
    });

    test('סגירת ה-controller האחרון מנקה תרומות UI של התוסף', () {
      ContextMenuRegistry.instance.register(
        _kPid,
        const PluginContextMenuItem(id: 'context', label: 'Context'),
      );
      PluginToolbarRegistry.instance.register(
        _kPid,
        const PluginToolbarItem(
          id: 'toolbar',
          title: 'Toolbar',
          icon: 'apps_24_regular',
        ),
      );
      _d.registerController(_kPid, _FakeController());

      _d.unregisterController(_kPid);

      expect(ContextMenuRegistry.instance.getAll(), isEmpty);
      expect(PluginToolbarRegistry.instance.getAll(), isEmpty);
    });

    test('סגירת foreground אינה מנקה תרומות כל עוד background פעיל', () {
      PluginToolbarRegistry.instance.register(
        _kPid,
        const PluginToolbarItem(
          id: 'toolbar',
          title: 'Toolbar',
          icon: 'apps_24_regular',
        ),
      );
      _d.registerController(_kPid, _FakeController());
      _d.registerController(_kPid, _FakeController(), instanceId: 'background');

      _d.unregisterController(_kPid);
      expect(PluginToolbarRegistry.instance.getAll(), hasLength(1));

      _d.unregisterController(_kPid, instanceId: 'background');
      expect(PluginToolbarRegistry.instance.getAll(), isEmpty);
    });
  });

  group('search.completed לפי חלון', () {
    const pluginId = 'window-search.test';
    const topic = 'search.completed';
    const payload = {'windowId': 'source', 'tabId': 'search-1', 'requestId': 1};
    final lazy = PluginLazyActivationService.instance;

    setUp(() {
      _d.repositoryForTesting = _FakeRegistryRepo();
      _d.invalidatePlugin(pluginId);
    });

    tearDown(() {
      lazy.removePlugin(pluginId);
      lazy.backgroundActivator = null;
      for (final id in ['source', 'other', 'background']) {
        _d.unregisterController(pluginId, instanceId: id);
      }
      _d.resetVisibilityForTesting();
      _d.repositoryForTesting = PluginRegistryRepository();
      debugDefaultTargetPlatformOverride = null;
    });

    test('מסירה רק למקור; שידור קיים ממשיך להגיע לכל החלונות', () async {
      final source = _LifecycleFakeController();
      final other = _LifecycleFakeController();
      _d.registerController(pluginId, source, instanceId: 'source', viewId: 7);
      _d.registerController(pluginId, other, instanceId: 'other', viewId: 8);

      await _d.dispatchEvent(topic, payload, viewId: 7);
      expect(source.jsEvents.single, contains('search.completed'));
      expect(other.jsEvents, isEmpty);
      await _d.dispatchEvent('navigation.changed', {'screen': 'reading'});
      expect(source.jsEvents, hasLength(2));
      expect(other.jsEvents.single, contains('navigation.changed'));
    });

    test('קדמי בחלון אחר אינו גונב מסירה ממנוע הרקע', () async {
      final other = _LifecycleFakeController();
      final background = _LifecycleFakeController();
      _d.registerController(pluginId, other, instanceId: 'other', viewId: 8);
      _d.registerController(pluginId, background, instanceId: 'background');
      await _d.dispatchEvent(topic, payload, viewId: 7);
      expect(other.jsEvents, isEmpty);
      expect(background.jsEvents.single, contains('"windowId":"source"'));
    });

    test(
      'קדמי בחלון אחר אינו חוסם lazy boot; המקור נשמר בשתי מסירות',
      () async {
        final other = _LifecycleFakeController();
        final background = _LifecycleFakeController();
        var activations = 0;
        lazy.syncPlugin(
          pluginId,
          broadcastTopics: {topic},
          scheduleStartup: false,
        );
        lazy.backgroundActivator = (_) async => activations++;
        _d.registerController(pluginId, other, instanceId: 'other', viewId: 8);

        await _d.dispatchEvent(topic, payload, viewId: 7);
        expect(activations, 1);
        _d.registerController(pluginId, background, instanceId: 'background');
        await _d.dispatchEvent(topic, {...payload, 'requestId': 2}, viewId: 7);
        expect(background.jsEvents, isEmpty, reason: 'ה-SDK עדיין לא מוכן');
        await lazy.onBackgroundInstanceReady(pluginId);
        expect(other.jsEvents, isEmpty);
        expect(background.jsEvents, hasLength(2));
        expect(
          background.jsEvents.every((js) => js.contains('"windowId":"source"')),
          isTrue,
        );
      },
    );

    test('הרשאה שנשללה בזמן lazy boot נבדקת שוב לפני המסירה', () async {
      final background = _LifecycleFakeController();
      lazy.syncPlugin(
        pluginId,
        broadcastTopics: {topic},
        scheduleStartup: false,
      );
      lazy.backgroundActivator = (_) async {};
      await _d.dispatchEvent(topic, payload, viewId: 7);
      _d.registerController(pluginId, background, instanceId: 'background');
      _d.repositoryForTesting = _FakeRegistryRepo(permission: false);
      _d.invalidatePlugin(pluginId);
      await lazy.onBackgroundInstanceReady(pluginId);
      expect(background.jsEvents, isEmpty);
    });

    test('טאב שנסגר בזמן lazy boot אינו מפעיל חיפוש מאוחר בתוסף', () async {
      final background = _LifecycleFakeController();
      var current = true;
      lazy.syncPlugin(
        pluginId,
        broadcastTopics: {topic},
        scheduleStartup: false,
      );
      lazy.backgroundActivator = (_) async {};
      await _d.dispatchEvent(
        topic,
        payload,
        viewId: 7,
        isCurrent: () => current,
      );
      current = false;
      _d.registerController(pluginId, background, instanceId: 'background');
      await lazy.onBackgroundInstanceReady(pluginId);
      expect(background.jsEvents, isEmpty);
    });

    test('סגירת המקור בזמן בדיקת הרשאה מבטלת את המסירה', () async {
      final source = _LifecycleFakeController();
      final gated = _EnabledGateRepo();
      var current = true;
      _d.repositoryForTesting = gated;
      _d.registerController(pluginId, source, instanceId: 'source', viewId: 7);
      final dispatch = _d.dispatchEvent(
        topic,
        payload,
        viewId: 7,
        isCurrent: () => current,
      );
      await gated.entered.future;
      current = false;
      gated.result.complete(true);
      await dispatch;
      expect(source.jsEvents, isEmpty);
    });

    for (final closeSource in [false, true]) {
      test(
        'תוסף מושהה: ${closeSource ? 'מקור שנסגר נשמט' : 'מסירה אחת ב-resume'}',
        () async {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          final source = _LifecycleFakeController();
          final other = _LifecycleFakeController();
          var current = true;
          var activations = 0;
          lazy.syncPlugin(
            pluginId,
            broadcastTopics: {topic},
            scheduleStartup: false,
          );
          lazy.backgroundActivator = (_) async => activations++;
          _d.registerController(
            pluginId,
            source,
            instanceId: 'source',
            viewId: 7,
          );
          _d.registerController(
            pluginId,
            other,
            instanceId: 'other',
            viewId: 8,
          );
          _d.setVisiblePluginInstances({_fg(pluginId, 'source')}, viewId: 7);
          _d.setVisiblePluginInstances({_fg(pluginId, 'other')}, viewId: 8);
          await pumpEventQueue();
          _d.setVisiblePluginInstances({}, viewId: 7);
          await pumpEventQueue();
          source.jsEvents.clear();
          other.jsEvents.clear();

          await _d.dispatchEvent(
            topic,
            payload,
            viewId: 7,
            isCurrent: () => current,
          );
          expect(other.jsEvents, isEmpty);
          expect(activations, 0, reason: 'אין תור נוסף לרקע לצד התור המקומי');
          current = !closeSource;
          _d.setVisiblePluginInstances({_fg(pluginId, 'source')}, viewId: 7);
          await pumpEventQueue();
          expect(
            source.jsEvents.where((js) => js.contains(topic)),
            hasLength(closeSource ? 0 : 1),
          );
        },
      );
    }
  });

  group('ui.fullscreenChanged', () {
    const pluginId = 'fullscreen-event.test';
    const topic = 'ui.fullscreenChanged';

    setUp(() {
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      _d.invalidatePlugin(pluginId);
    });

    tearDown(() {
      for (final id in ['one', 'two', 'background']) {
        _d.unregisterController(pluginId, instanceId: id);
      }
      _d.resetVisibilityForTesting();
      _d.repositoryForTesting = PluginRegistryRepository();
    });

    test('מגיע רק לתוסף שמוצג בחלון שמצבו השתנה', () async {
      final one = _LifecycleFakeController();
      final two = _LifecycleFakeController();
      _d.registerController(pluginId, one, instanceId: 'one', viewId: 7);
      _d.registerController(pluginId, two, instanceId: 'two', viewId: 8);

      await _d.dispatchEvent(topic, {'fullscreen': true}, viewId: 7);

      expect(one.jsEvents.single, contains(topic));
      expect(one.jsEvents.single, contains('"fullscreen":true'));
      expect(two.jsEvents, isEmpty);
    });

    test('הוא אירוע מצב: מושהה מקבל רק את האחרון', () {
      expect(
        PluginRuntimeDispatcher.queueKeyFor(topic, {'fullscreen': true}),
        topic,
      );
    });

    test('כשאין מופע בחלון, האירוע אינו עובר למופע הרקע', () async {
      final background = _LifecycleFakeController();
      _d.registerController(pluginId, background, instanceId: 'background');

      await _d.dispatchEvent(topic, {'fullscreen': true}, viewId: 7);
      expect(background.jsEvents, isEmpty);

      await _d.dispatchEvent('theme.changed', {'isDark': true}, viewId: 7);
      expect(background.jsEvents, isEmpty);

      await _d.dispatchEvent('theme.changed', {'isDark': true});
      expect(background.jsEvents.single, contains('theme.changed'));
    });
  });

  group('event routing policy', () {
    const pluginId = 'routing.test.plugin';

    setUp(() {
      _d.repositoryForTesting = _FakeRegistryRepo(
        enabled: true,
        permission: true,
      );
      _d.invalidatePlugin(pluginId);
    });

    tearDown(() {
      _d.unregisterController(pluginId);
      _d.unregisterController(pluginId, instanceId: 'background');
      _d.repositoryForTesting = PluginRegistryRepository();
    });

    test(
      'UI broadcast is delivered to foreground when both hosts exist',
      () async {
        final foreground = _LifecycleFakeController();
        final background = _LifecycleFakeController();
        _d.registerController(pluginId, foreground);
        _d.registerController(pluginId, background, instanceId: 'background');

        await _d.dispatchEvent('navigation.changed', {'screen': 'library'});

        expect(foreground.jsEvents, hasLength(1));
        expect(foreground.jsEvents.single, contains('navigation.changed'));
        expect(background.jsEvents, isEmpty);
      },
    );

    test(
      'theme.changed keeps its foreground behavior when both hosts exist',
      () async {
        final foreground = _LifecycleFakeController();
        final background = _LifecycleFakeController();
        _d.registerController(pluginId, foreground);
        _d.registerController(pluginId, background, instanceId: 'background');

        await _d.dispatchEvent('theme.changed', {'mode': 'dark'});

        expect(foreground.jsEvents, hasLength(1));
        expect(foreground.jsEvents.single, contains('theme.changed'));
        expect(background.jsEvents, isEmpty);
      },
    );

    test('reader.fixedPageChanged הוא אירוע מצב ונעצר אחרי פריקה', () async {
      const topic = 'reader.fixedPageChanged';
      expect(
        PluginRuntimeDispatcher.queueKeyFor(topic, const {'tabId': 't'}),
        '$topic:t',
      );
      final foreground = _LifecycleFakeController();
      _d.registerController(pluginId, foreground);

      await _d.dispatchEvent(topic, {'reason': 'pages'});
      expect(foreground.jsEvents.single, contains(topic));

      _d.unregisterController(pluginId);
      await _d.dispatchEvent(topic, {'reason': 'pages'});
      expect(foreground.jsEvents, hasLength(1));
    });

    test('dedicated work broadcast is delivered to background', () async {
      final foreground = _LifecycleFakeController();
      final background = _LifecycleFakeController();
      _d.registerController(pluginId, foreground);
      _d.registerController(pluginId, background, instanceId: 'background');

      await _d.dispatchEvent('reader.sectionContentChanged', {'revision': 2});

      expect(foreground.jsEvents, isEmpty);
      expect(background.jsEvents, hasLength(1));
      expect(
        background.jsEvents.single,
        contains('reader.sectionContentChanged'),
      );
    });

    test(
      'background work falls back to foreground when no background exists',
      () async {
        final foreground = _LifecycleFakeController();
        _d.registerController(pluginId, foreground);

        await _d.dispatchEvent('reader.sectionContentChanged', {'revision': 3});

        expect(foreground.jsEvents, hasLength(1));
      },
    );

    test(
      'foreground event falls back to background when no foreground exists',
      () async {
        final background = _LifecycleFakeController();
        _d.registerController(pluginId, background, instanceId: 'background');

        await _d.dispatchEvent('theme.changed', {'mode': 'dark'});

        expect(background.jsEvents, hasLength(1));
        expect(background.jsEvents.single, contains('theme.changed'));
      },
    );

    for (final foregroundExists in [true, false]) {
      for (final topic in [
        'reader.correctionSessionChanged',
        'reader.correctionSessionEnded',
      ]) {
        test(
          '$topic נמסר ל-${foregroundExists ? 'קדמי' : 'רקע'} בלבד',
          () async {
            final foreground = _LifecycleFakeController();
            final background = _LifecycleFakeController();
            if (foregroundExists) _d.registerController(pluginId, foreground);
            _d.registerController(
              pluginId,
              background,
              instanceId: 'background',
            );
            await _d.dispatchEventToPlugin(
              pluginId,
              topic,
              {'sessionId': 'existing-session'},
              preferBackground: false,
              resumeForegroundIfNeeded: true,
            );
            final selected = foregroundExists ? foreground : background;
            final other = foregroundExists ? background : foreground;
            expect(selected.jsEvents, hasLength(1));
            expect(selected.jsEvents.single, contains(topic));
            expect(other.jsEvents, isEmpty);
          },
        );
      }
    }

    test('targeted context-menu event explicitly prefers background', () async {
      final foreground = _LifecycleFakeController();
      final background = _LifecycleFakeController();
      _d.registerController(pluginId, foreground);
      _d.registerController(pluginId, background, instanceId: 'background');

      await _d.dispatchEventToPlugin(pluginId, 'marker.customColorClick', {
        'color': 'yellow',
      }, preferBackground: true);

      expect(foreground.jsEvents, isEmpty);
      expect(background.jsEvents, hasLength(1));
      expect(background.jsEvents.single, contains('marker.customColorClick'));
    });
  });

  // ── reloadPlugin callbacks ────────────────────────────────────────────────

  group('reloadPlugin', () {
    tearDown(_cleanupCallbacks);

    test(
      'reload clears stale context-menu items without an active host',
      () async {
        ContextMenuRegistry.instance.register(
          _kPid,
          const PluginContextMenuItem(id: 'stale', label: 'Stale'),
        );

        await _d.reloadPlugin(_kPid);

        expect(
          ContextMenuRegistry.instance.getAll().where(
            (record) => record.$1 == _kPid,
          ),
          isEmpty,
        );
      },
    );

    test('reload clears stale highlights without an active host', () async {
      PluginHighlightRegistry.instance.setLegacyHighlight(
        ownerPluginId: _kPid,
        bookId: 'book',
        sectionIndex: 1,
      );

      await _d.reloadPlugin(_kPid);

      expect(
        PluginHighlightRegistry.instance.getHighlights(ownerPluginId: _kPid),
        isEmpty,
      );
    });

    test('callback רשום מופעל', () async {
      var called = false;
      _d.registerReloadCallback(_kPid, () async {
        called = true;
      });
      await _d.reloadPlugin(_kPid);
      expect(called, isTrue);
    });

    test('reload clears stale context-menu items before callbacks', () async {
      var registryWasCleanWhenReloadStarted = false;
      ContextMenuRegistry.instance.register(
        _kPid,
        const PluginContextMenuItem(id: 'stale', label: 'Stale'),
      );
      _d.registerReloadCallback(_kPid, () async {
        registryWasCleanWhenReloadStarted = ContextMenuRegistry.instance
            .getAll()
            .where((record) => record.$1 == _kPid)
            .isEmpty;
      });

      await _d.reloadPlugin(_kPid);

      expect(registryWasCleanWhenReloadStarted, isTrue);
    });

    test('callback מנוסח מחדש לאחר unregister — לא מופעל', () async {
      var called = false;
      _d.registerReloadCallback(_kPid, () async {
        called = true;
      });
      _d.unregisterReloadCallback(_kPid);
      await _d.reloadPlugin(_kPid);
      expect(called, isFalse);
    });

    test('שני callbacks (foreground + background) — שניהם מופעלים', () async {
      final calls = <String>[];
      _d.registerReloadCallback(_kPid, () async {
        calls.add('fg');
      }, instanceId: 'default');
      _d.registerReloadCallback(_kPid, () async {
        calls.add('bg');
      }, instanceId: 'background');

      await _d.reloadPlugin(_kPid);

      expect(calls, containsAll(['fg', 'bg']));
    });

    test('unregister background בלבד — foreground עדיין מופעל', () async {
      final calls = <String>[];
      _d.registerReloadCallback(_kPid, () async {
        calls.add('fg');
      }, instanceId: 'default');
      _d.registerReloadCallback(_kPid, () async {
        calls.add('bg');
      }, instanceId: 'background');
      _d.unregisterReloadCallback(_kPid, instanceId: 'background');

      await _d.reloadPlugin(_kPid);

      expect(calls, equals(['fg']));
    });

    test('token של מופע ישן אינו מסיר callback חלופי', () async {
      final oldOwner = Object();
      final replacementOwner = Object();
      var replacementCalled = false;
      _d.registerReloadCallback(
        _kPid,
        () async {},
        instanceId: 'background',
        token: oldOwner,
      );
      _d.registerReloadCallback(
        _kPid,
        () async => replacementCalled = true,
        instanceId: 'background',
        token: replacementOwner,
      );

      _d.unregisterReloadCallback(
        _kPid,
        instanceId: 'background',
        token: oldOwner,
      );
      await _d.reloadPlugin(_kPid);

      expect(replacementCalled, isTrue);
    });
  });

  // ── השהיה/חידוש של ה-instance ה-foreground ────────────────────────────────
}
