import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/calendar/models/calendar_event.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_owner.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_store.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import '../support/calendar_alerts_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();
  late MemoryAlertsStore store;

  CalendarAlertsOwner owner() {
    final result = CalendarAlertsOwner(
      store: store,
      notifications: WindowsLikeNotifications(),
      pluginEvents: () async => [],
      dedupeDuplicates: false,
    );
    addTearDown(() async {
      await result.idle;
      result.dispose();
    });
    return result;
  }

  List<dynamic> events() =>
      jsonDecode(store.values[CalendarAlertsKeys.events] as String) as List;
  Map<String, dynamic> pending() =>
      jsonDecode(store.values[CalendarAlertsKeys.googleOutbox] as String)
          as Map<String, dynamic>;
  Map<String, Object?> json(CustomEvent event) =>
      Map<String, Object?>.from(event.toJson());

  setUp(() => store = MemoryAlertsStore({CalendarAlertsKeys.enabled: false}));

  test('Google changes apply to events saved in the legacy format', () async {
    final original = futureEvent('old').copyWith(googleEventId: 'google-id');
    store.values[CalendarAlertsKeys.events] = jsonEncode([
      json(original)..remove('recurrenceEndDate'),
    ]);
    final shared = owner();
    final edited = original.copyWith(title: 'Edited in Google');
    await shared.execute('importGoogleEvents', {
      'before': [json(original)],
      'events': [json(edited)],
    });
    expect(events().single['title'], edited.title);
    await shared.execute('importGoogleEvents', {
      'before': [json(edited)],
      'events': [],
    });
    expect(events(), isEmpty);
  });

  test(
    'disconnect prevents replay of the old account outbox after restart',
    () async {
      final shared = owner();
      final imported = futureEvent('imported')
          .copyWith(googleEventId: 'imported');
      final local = futureEvent('local').copyWith(googleEventId: 'remote-copy');
      for (final event in [imported, local]) {
        await shared.execute('upsertEvent', {'event': json(event)});
      }
      await shared.execute('deleteEvent', {'id': 'local', 'syncGoogle': true});
      await shared.execute('removeSourceEvents', {'kind': 'google'});

      final next = owner();
      await next.execute('snapshot', {});
      expect(events(), isEmpty);
      expect(pending(), isEmpty);
      expect(
        (await next.execute('claimGoogleWrite', {'id': 'local'}))['value'],
        isNull,
      );
    },
  );

  test('disabling Google keeps local edits and invalidates old write acknowledgements', () async {
    final shared = owner();
    final local = futureEvent('local');
    await shared.execute('upsertEvent', {
      'event': json(local),
      'syncGoogle': true,
    });
    final writing =
        (await shared.execute('claimGoogleWrite', {'id': local.id}))['value']
            as Map;
    await shared.execute('discardGoogleWrites', {});
    expect(pending(), isEmpty);
    expect(events().single['title'], local.title);

    final edited = local.copyWith(title: 'New account edit');
    await shared.execute('upsertEvent', {
      'event': json(edited),
      'syncGoogle': true,
    });
    await shared.execute('finishGoogleWrite', {
      'id': local.id,
      'token': writing['token'],
      'success': true,
      'googleId': 'old-account-copy',
    });
    expect(events().single['googleEventId'], isNull);
    expect(pending()[local.id]['event']['title'], edited.title);
    expect(pending()[local.id]['event']['googleEventId'], isNull);
  });

  test('two windows cannot claim one event and an old acknowledgement preserves a newer edit', () async {
    final shared = owner();
    final original = futureEvent('a');
    await shared.execute('upsertEvent', {
      'event': json(original),
      'syncGoogle': true,
    });
    final first =
        (await shared.execute('claimGoogleWrite', {'id': 'a'}))['value'] as Map;
    expect(
      (await shared.execute('claimGoogleWrite', {'id': 'a'}))['value'],
      isNull,
    );

    await shared.execute('upsertEvent', {
      'event': json(original.copyWith(title: 'Edited')),
      'syncGoogle': false,
    });
    await shared.execute('finishGoogleWrite', {
      'id': 'a',
      'token': first['token'],
      'success': true,
      'googleId': 'g',
    });
    expect(events().single['title'], 'Edited');
    expect(pending()['a']['event']['title'], 'Edited');
    expect(pending()['a']['event']['googleEventId'], 'g');
    final next =
        (await shared.execute('claimGoogleWrite', {'id': 'a'}))['value'] as Map;
    expect(next['token'], isNot(first['token']));
    await shared.execute('finishGoogleWrite', {
      'id': 'a',
      'token': next['token'],
      'success': true,
      'googleId': 'g',
    });
    expect(pending(), isEmpty);
  });

  for (final deleted in [false, true]) {
    test(
      'a pending ${deleted ? 'deletion' : 'edit'} survives owner restart and blocks stale imports',
      () async {
        final first = owner();
        final original = futureEvent('a').copyWith(googleEventId: 'g');
        await first.execute('upsertEvent', {'event': json(original)});
        if (deleted) {
          await first.execute('deleteEvent', {'id': 'a', 'syncGoogle': true});
        } else {
          await first.execute('upsertEvent', {
            'event': json(original.copyWith(title: 'Edited')),
            'syncGoogle': true,
          });
        }
        final restarting = owner();
        await restarting.execute('snapshot', {});
        await restarting.execute('importGoogleEvents', {
          'before': [if (!deleted) json(original.copyWith(title: 'Edited'))],
          'events': [json(original)],
        });
        expect(events(), deleted ? isEmpty : hasLength(1));
        if (!deleted) expect(events().single['title'], 'Edited');
        final retry =
            (await restarting.execute('claimGoogleWrite', {'id': 'a'}))['value']
                as Map;
        expect(retry['deleted'], deleted);
        await restarting.execute('finishGoogleWrite', {
          'id': 'a',
          'token': retry['token'],
          'success': true,
          if (!deleted) 'googleId': 'g',
        });
        expect(pending(), isEmpty);
      },
    );
  }

  test('an import started before a successful local edit cannot overwrite or delete it', () async {
    final shared = owner();
    final original = futureEvent('a').copyWith(googleEventId: 'g');
    await shared.execute('upsertEvent', {'event': json(original)});
    await shared.execute('upsertEvent', {
      'event': json(original.copyWith(title: 'Edited')),
      'syncGoogle': true,
    });
    final writing =
        (await shared.execute('claimGoogleWrite', {'id': 'a'}))['value'] as Map;
    await shared.execute('finishGoogleWrite', {
      'id': 'a',
      'token': writing['token'],
      'success': true,
      'googleId': 'g',
    });
    for (final imported in [
      <Map<String, Object?>>[json(original)],
      <Map<String, Object?>>[],
    ]) {
      await shared.execute('importGoogleEvents', {
        'before': [json(original)],
        'events': imported,
      });
      expect(events().single['title'], 'Edited');
    }
  });

  for (final deleted in [false, true]) {
    test(
      'a crash between journal and event saves recovers the ${deleted ? 'deletion' : 'edit'}',
      () async {
        final first = owner();
        final original = futureEvent('a');
        await first.execute('upsertEvent', {'event': json(original)});
        final before = store.values[CalendarAlertsKeys.events];
        if (deleted) {
          await first.execute('deleteEvent', {'id': 'a', 'syncGoogle': true});
        } else {
          await first.execute('upsertEvent', {
            'event': json(original.copyWith(title: 'Edited')),
            'syncGoogle': true,
          });
        }
        store.values[CalendarAlertsKeys.events] = before;
        await owner().execute('snapshot', {});
        expect(events(), deleted ? isEmpty : hasLength(1));
        if (!deleted) expect(events().single['title'], 'Edited');
        expect(pending(), contains('a'));
      },
    );
  }
}
