import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/core/info/settings_snapshot.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/data_providers/shared_preferences_cache.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/real_settings_stores.dart';

/// אחסון שנכשל אחרי [writesLeft] כתיבות. [failsAfterWriting]: כמו Hive שדחיסת
/// הקובץ שלו נכשלה, הכתיבה נעשית ורק אז נזרקת שגיאה.
class _DyingCache extends MemorySettingsCache {
  _DyingCache({this.failsAfterWriting = false});

  final bool failsAfterWriting;
  int? writesLeft;
  bool isFlushFailing = false;
  int writes = 0;

  Future<void> _write(Future<void> Function() write) async {
    writes++;
    final left = writesLeft;
    if (left != null && left > 0) writesLeft = left - 1;
    final fails = left == 0;
    if (!fails || failsAfterWriting) await write();
    if (fails) throw StateError('disk failure');
  }

  @override
  Future<void> flush() async {
    if (isFlushFailing) throw StateError('flush failed');
  }

  @override
  Future<void> setObject<T>(String key, T? value) =>
      _write(() => super.setObject<T>(key, value));

  @override
  Future<void> remove(String key) => _write(() => super.remove(key));
}

/// כמו המימוש ב-Windows וב-Linux: כל כתיבה משנה קודם את המפה שבזיכרון, ואז
/// כותבת את כולה לקובץ. כתיבה שנדחתה משאירה את הזיכרון שונה מהקובץ.
class _FileStore extends SharedPreferencesStorePlatform {
  Map<String, Object> memory = {};
  Map<String, Object> file = {};

  /// null = הכול נכתב.
  bool Function(String key)? isRefused;

  bool _write(String key) {
    if (isRefused?.call(key) ?? false) return false;
    file = Map.of(memory);
    return true;
  }

  Future<void> restart() async {
    memory = Map.of(file);
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.resetStatic();
    await Settings.init(cacheProvider: SharePreferenceCache());
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    memory[key] = value;
    return _write(key);
  }

  @override
  Future<bool> remove(String key) async {
    memory.remove(key);
    return _write(key);
  }

  @override
  Future<bool> clear() async {
    memory.clear();
    return _write('');
  }

  @override
  Future<Map<String, Object>> getAll() async => Map.of(memory);
}

/// כמו Hive: מחיקת הרישום נראית מיד, ואם הכתיבה שלה נכשלת הוא חוזר.
class _ReturningRecordCache extends MemorySettingsCache {
  final removing = Completer<void>();
  final failure = Completer<void>();

  @override
  Future<void> remove(String key) async {
    if (key != Settings.pendingWriteKey || failure.isCompleted) {
      return super.remove(key);
    }
    final record = getValue<Map<dynamic, dynamic>>(key);
    await super.remove(key);
    removing.complete();
    await failure.future;
    await super.setObject(key, record);
    throw StateError('disk failure');
  }
}

const _before = {'a': 'old', 'b': 'old', 'gone': 'old'};
const _change = {'a': 'new', 'b': 'new', 'gone': null, 'added': 'new'};

Map<String, String?> _read() => {
  for (final key in _change.keys) key: Settings.getValue<String>(key),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, init) in realSettingsStores) {
    group(name, () {
      setUp(init);

      test('setAll כותב ומוחק יחד, ולא משאיר רישום', () async {
        await Settings.setValue<String>('old', 'x');
        await Settings.setAll({
          'old': null,
          'a': '1',
          'b': 2,
          'map': {'x': '1'},
        });
        expect(Settings.containsKey('old'), isFalse);
        expect(Settings.getValue<String>('a'), '1');
        expect(Settings.getValue<int>('b'), 2);
        expect(Settings.getValue<Map<dynamic, dynamic>>('map'), {'x': '1'});
        expect(Settings.getValue<int>('map'), isNull);
        expect(Settings.containsKey(Settings.pendingWriteKey), isFalse);
      });
    });
  }

  Future<void> store(Map<String, String> values) async {
    for (final MapEntry(:key, :value) in values.entries) {
      await Settings.setValue(key, value);
    }
  }

  group('נפילה באמצע', () {
    for (final failsAfterWriting in [false, true]) {
      test(
        'אחרי כל כתיבה אפשרית: הכול או כלום, גם אחרי הפעלה מחדש '
        '(${failsAfterWriting ? 'נכתב ואז נזרקה שגיאה' : 'לא נכתב'})',
        () async {
          final probe = _DyingCache();
          await Settings.init(cacheProvider: probe);
          await store(_before);
          final base = probe.writes;
          await Settings.setAll(_change);
          final total = probe.writes - base;
          expect(total, greaterThan(_change.length));

          final outcomes = <String>{};
          for (var survived = 0; survived <= total; survived++) {
            final cache = _DyingCache(failsAfterWriting: failsAfterWriting);
            await Settings.init(cacheProvider: cache);
            await store(_before);
            cache.writesLeft = survived;
            Object? error;
            await Settings.setAll(_change).catchError((Object e) => error = e);
            final saved = error == null;
            final expected = saved ? _change : {..._before, 'added': null};
            expect(_read(), expected, reason: 'אחרי $survived, באותה הפעלה');

            // ההפעלה הבאה קוראת מה שהספיק להישמר.
            cache.writesLeft = null;
            await Settings.init(cacheProvider: cache);
            expect(_read(), expected, reason: 'אחרי $survived, בהפעלה הבאה');
            expect(cache.containsKey(Settings.pendingWriteKey), isFalse);
            expect(cache.getString('a'), expected['a']);
            outcomes.add(saved ? 'saved' : 'refused');
          }
          expect(outcomes, {'saved', 'refused'});
        },
      );
    }

    test('הפעלה שגם בה האחסון נכשל עדיין רואה את השינוי', () async {
      final cache = _DyingCache();
      await Settings.init(cacheProvider: cache);
      cache.writesLeft = 1;
      await Settings.setAll(_change);
      await Settings.init(cacheProvider: cache);
      expect(_read(), _change);

      cache.writesLeft = null;
      await Settings.setAll({'other': '1'});
      expect(cache.getString('a'), 'new', reason: 'הושלם לפני השמירה הבאה');
      expect(Settings.getValue<String>('other'), '1');
    });
  });

  group('סנכרון לדיסק שנכשל', () {
    late _DyingCache cache;
    setUp(() async {
      await Settings.init(cacheProvider: cache = _DyingCache());
      await Settings.setValue('a', 'old');
      cache.isFlushFailing = true;
    });

    test('הרישום נמחק: שגיאה, ודבר לא השתנה', () async {
      await expectLater(Settings.setAll({'a': 'new'}), throwsStateError);
      expect(Settings.getValue<String>('a'), 'old');
      await Settings.init(cacheProvider: cache);
      expect(Settings.getValue<String>('a'), 'old');
    });

    test('הרישום לא נמחק: ההפעלה הבאה תשלים אותו, ולכן נשמר', () async {
      cache.writesLeft = 1;
      await Settings.setAll({'a': 'new'});
      expect(Settings.getValue<String>('a'), 'new');
      cache.writesLeft = null;
      await Settings.init(cacheProvider: cache);
      expect(Settings.getValue<String>('a'), 'new');
    });
  });

  test('רישום פגום אינו מפיל את טעינת ההגדרות', () async {
    final cache = MemorySettingsCache();
    await cache.setObject('a', 'old');
    await cache.setObject<Map<dynamic, dynamic>>(Settings.pendingWriteKey, {
      7: 'x',
    });
    await Settings.init(cacheProvider: cache);
    expect(Settings.getValue<String>('a'), 'old');
    await Settings.setAll({'a': 'new'});
    expect(Settings.containsKey(Settings.pendingWriteKey), isFalse);
  });

  group('סדר', () {
    late _DyingCache cache;
    setUp(() => Settings.init(cacheProvider: cache = _DyingCache()));

    test('קריאה באמצע רואה את הכול או כלום', () async {
      var committed = false;
      final saving = Settings.setAll({
        'a': '1',
        'b': '1',
      }, onCommitted: () => committed = true);
      var isDone = false;
      final done = saving.then((_) => isDone = true);
      while (!isDone) {
        final values = {
          Settings.getValue<String>('a'),
          Settings.getValue<String>('b'),
        };
        expect(values, {committed ? '1' : null});
        await Future<void>.value();
      }
      await done;
    });

    test('כתיבה בודדת אחרי setAll גוברת, גם כשהיא יוצאת באמצע', () async {
      final batch = Settings.setAll({'a': 'batch', 'b': 'batch'});
      final single = Settings.setValue('a', 'single');
      final other = Settings.setValue('c', 'free');
      expect(Settings.getValue<String>('c'), 'free', reason: 'לא מחכה לתור');
      await Future.wait([batch, single, other]);
      expect(Settings.getValue<String>('a'), 'single');
      expect(Settings.getValue<String>('b'), 'batch');
    });

    test('שתי שמירות: האחרונה גוברת, ומפתח שרק הראשונה כתבה נשאר', () async {
      await Future.wait([
        Settings.setAll({'a': '1', 'b': '1'}),
        Settings.setAll({'a': '2'}),
      ]);
      expect(Settings.getValue<String>('a'), '2');
      expect(Settings.getValue<String>('b'), '1');
    });

    test('כתיבה בודדת למפתח שהרישום שלו לא הושלם', () async {
      cache.writesLeft = 1;
      await Settings.setAll({'a': 'batch', 'b': 'batch'});
      cache.writesLeft = null;
      await Settings.setValue('a', 'single');
      expect(Settings.getValue<String>('a'), 'single');
      await Settings.init(cacheProvider: cache);
      expect(Settings.getValue<String>('a'), 'single');
      expect(Settings.getValue<String>('b'), 'batch');
    });

    test('כתיבה בודדת בזמן שמחיקת הרישום נכשלת אינה נדרסת', () async {
      final cache = _ReturningRecordCache();
      await Settings.init(cacheProvider: cache);
      final batch = Settings.setAll({'a': 'batch', 'b': 'batch'});
      await cache.removing.future;
      final single = Settings.setValue('a', 'single');
      cache.failure.complete();
      await Future.wait([batch, single]);
      expect(Settings.getValue<String>('a'), 'single');
      await Settings.init(cacheProvider: cache);
      expect(Settings.getValue<String>('a'), 'single');
      expect(Settings.getValue<String>('b'), 'batch');
    });

    test('האחסון עצמו נוקה: רישום שלא הושלם אינו חוזר', () async {
      cache.writesLeft = 1;
      await Settings.setAll({'a': 'batch'});
      cache.writesLeft = null;
      await cache.removeAll();
      expect(Settings.containsKey('a'), isFalse);
      expect(Settings.getValue<String>('a', defaultValue: 'x'), 'x');
      await Settings.setAll({'b': '1'});
      expect(cache.getKeys(), {'b'});
    });

    test('ניקוי שנקרא בזמן שמירה מנקה גם אותה', () async {
      await Future.wait([
        Settings.setAll({'a': '1', 'b': '1'}),
        Settings.clearCache(),
      ]);
      expect(Settings.containsKey('a'), isFalse);
      expect(Settings.containsKey('b'), isFalse);
      expect(cache.getKeys(), isEmpty);
    });

    test('settled: אחריו האחסון עצמו שלם', () async {
      unawaited(Settings.setAll({'a': '1', 'b': '1'}));
      await Settings.settled();
      expect(cache.getKeys(), {'a', 'b'});
    });

    test('כישלון אינו תוקע את התור', () async {
      cache.writesLeft = 0;
      await expectLater(Settings.setAll({'a': '1'}), throwsStateError);
      cache.writesLeft = null;
      await Settings.setAll({'a': '2'});
      expect(Settings.getValue<String>('a'), '2');
    });

    test('ניקוי ההגדרות מנקה גם רישום שלא הושלם', () async {
      cache.writesLeft = 1;
      await Settings.setAll({'a': '1'});
      cache.writesLeft = null;
      await Settings.clearCache();
      expect(Settings.containsKey('a'), isFalse);
      await Settings.init(cacheProvider: cache);
      expect(Settings.containsKey('a'), isFalse);
    });
  });

  group('shared_preferences שמחזיר false', () {
    late _FileStore file;
    String prefixed(String key) => 'flutter.$key';

    setUp(() async {
      SharedPreferencesStorePlatform.instance = file = _FileStore();
      await file.restart();
      await store(_before);
    });

    test('הרישום נדחה: שגיאה, ושום דבר לא חוזר בכתיבה הבאה', () async {
      file.isRefused = (key) => key == prefixed(Settings.pendingWriteKey);
      await expectLater(
        Settings.setAll(_change),
        throwsA(isA<SettingsWriteException>()),
      );
      expect(_read(), {..._before, 'added': null});

      file.isRefused = null;
      await Settings.setValue('other', '1');
      await file.restart();
      expect(_read(), {..._before, 'added': null});
      expect(Settings.getValue<String>('other'), '1');
    });

    test('כל מפתח שנדחה אחרי הרישום: נשמר, ומושלם בהפעלה הבאה', () async {
      for (final refused in [..._change.keys, Settings.pendingWriteKey]) {
        await store(_before);
        await Settings.setValue('added', null);
        var isRecorded = false;
        file.isRefused = (key) {
          final wasRecorded = isRecorded;
          if (key == prefixed(Settings.pendingWriteKey)) isRecorded = true;
          return wasRecorded && key == prefixed(refused);
        };
        await Settings.setAll(_change);
        expect(_read(), _change, reason: refused);

        file.isRefused = null;
        await file.restart();
        expect(_read(), _change, reason: '$refused, בהפעלה הבאה');
        expect(Settings.containsKey(Settings.pendingWriteKey), isFalse);
      }
    });

    test('הגדרה בודדת בדיסק חסום גוברת גם על רישום שלא הושלם', () async {
      file.isRefused = (key) => key == prefixed('a');
      await Settings.setAll({'a': 'batch'});
      await Settings.setValue('a', 'single');
      expect(Settings.getValue<String>('a'), 'single');
      file.isRefused = null;
      await Settings.settled();
      await file.restart();
      expect(Settings.getValue<String>('a'), 'single');
    });

    test('ניקוי קיצורים שבורים בדיסק חסום אינו עוצר את הטעינה', () async {
      const history = 'key-shortcut-open-history';
      await Settings.setValue(history, 'ctrl+shift+כ');
      file.isRefused = (_) => true;
      final loaded = await SettingsRepository().loadSettings();
      expect(loaded, contains('shortcuts'));
    });

    test('הגדרה בודדת בדיסק חסום: התוכנה ממשיכה עם מה שבזיכרון', () async {
      file.isRefused = (_) => true;
      await Settings.setValue('a', 'new');
      expect(Settings.getValue<String>('a'), 'new');
      await Settings.setValue('b', null);
      expect(Settings.containsKey('b'), isFalse);
      await SettingsRepository().loadSettings();
    });
  });

  test('Hive: רישום שנשאר בקובץ מושלם בפתיחה', () async {
    await useHiveSettings();
    await Hive.box<dynamic>(HiveCache.keyName).put(Settings.pendingWriteKey, {
      'a': 'new',
      'gone': null,
    });
    await Hive.close();
    await Settings.init(cacheProvider: HiveCache());
    expect(Settings.getValue<String>('a'), 'new');
    expect(
      Hive.box<dynamic>(HiveCache.keyName)
          .containsKey(Settings.pendingWriteKey),
      isFalse,
    );
  });

  test('תצלום לקריאה בלבד רואה את הרישום', () async {
    await Settings.init(
      cacheProvider: ReadOnlySettingsCache({
        'a': 'old',
        Settings.pendingWriteKey: {'a': 'new'},
      }),
    );
    expect(Settings.getValue<String>('a'), 'new');
  });

  test('הרישום אינו נכנס לגיבוי', () {
    expect(
      BackupService.isPortableSettingKey(Settings.pendingWriteKey),
      isFalse,
    );
  });
}
