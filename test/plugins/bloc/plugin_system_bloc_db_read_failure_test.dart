import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';

InstalledPlugin _plugin(String id) => InstalledPlugin(
  pluginId: id,
  name: id,
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': id,
    'version': '1.0.0',
    'entrypoint': 'index.html',
  }),
  installedAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

/// מאגר שקריאת הרשימה שלו נכשלת כמו בדוח של #7338 עד ש-[failure] מתאפס.
class _FlakyRepo implements PluginRegistryRepository {
  _FlakyRepo(this.plugins);

  final List<InstalledPlugin> plugins;
  Object? failure;

  @override
  Future<String?> getNewTabPageOwner() async => null;

  @override
  Future<Map<String, Set<String>>> getBlockedUiAreas() async => {};

  @override
  Future<List<InstalledPlugin>> getAllPlugins() async {
    if (failure case final error?) throw error;
    return List.of(plugins);
  }

  @override
  Future<List<String>> getGrantedPermissionNames(String id) async => const [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

SqliteException _malformed() => SqliteException(
  extendedResultCode: 11,
  message: 'database disk image is malformed',
  causingStatement: 'SELECT p.* FROM plugin_installation p',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<PluginSystemState> load(PluginSystemBloc bloc) async {
    final next = bloc.stream.firstWhere(
      (s) => s is PluginSystemLoaded || s is PluginSystemError,
    );
    bloc.add(LoadPlugins());
    return next;
  }

  test(
    'מסד שלא נקרא בטעינה הראשונה מציג הודעה ברורה, לא את חריגת SQLite',
    () async {
      final repo = _FlakyRepo([_plugin('a')])..failure = _malformed();
      final bloc = PluginSystemBloc(repository: repo);
      addTearDown(bloc.close);

      final state = await load(bloc);

      expect(state, isA<PluginSystemError>());
      final message = (state as PluginSystemError).message;
      expect(message, isNot(contains('SqliteException')));
      expect(message, contains('לא ניתן לקרוא את רשימת התוספים'));
    },
  );

  test(
    'ניסיון חוזר אחרי שהמסד נקרא שוב מחזיר את התוספים בלי הפעלה מחדש',
    () async {
      final repo = _FlakyRepo([_plugin('a')])..failure = _malformed();
      final bloc = PluginSystemBloc(repository: repo);
      addTearDown(bloc.close);

      expect(await load(bloc), isA<PluginSystemError>());
      repo.failure = null;
      final state = await load(bloc);

      expect(state, isA<PluginSystemLoaded>());
      expect((state as PluginSystemLoaded).plugins.map((p) => p.pluginId), [
        'a',
      ]);
    },
  );

  test('כשל קריאה ברענון אינו מרוקן רשימה שכבר נטענה', () async {
    final repo = _FlakyRepo([_plugin('a'), _plugin('b')]);
    final bloc = PluginSystemBloc(repository: repo);
    addTearDown(bloc.close);

    expect(await load(bloc), isA<PluginSystemLoaded>());
    repo.failure = SqliteException(
      extendedResultCode: 8714,
      message: 'disk I/O error',
    );
    final emitted = <PluginSystemState>[];
    final sub = bloc.stream.listen(emitted.add);
    addTearDown(sub.cancel);
    bloc.add(LoadPlugins());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(emitted.whereType<PluginSystemError>(), isEmpty);
    final state = bloc.state;
    expect(state, isA<PluginSystemLoaded>());
    expect((state as PluginSystemLoaded).plugins, hasLength(2));
  });
}
