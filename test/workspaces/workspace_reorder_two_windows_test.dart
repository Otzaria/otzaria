import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';
import 'package:sqlite3/sqlite3.dart';

/// סידור שולחנות (#8467) מול חלון שני שכותב לאותו קובץ באותו רגע: אף שולחן
/// לא אובד ולא מוכפל, והסדר נשמר אחרי פתיחה מחדש.
void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('otzaria_reorder_');
    path = '${dir.path}/state.db';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> names(List<Workspace> list) => [for (final w in list) w.name];

  Future<List<Workspace>> reopen() async {
    final db = UserStateDatabase.openAt(path);
    try {
      final repo = WorkspaceRepository(
        store: UserStateListStore(database: db),
        slot: () => null,
      );
      return (await repo.loadWorkspaces()).$1;
    } finally {
      db.close();
    }
  }

  test(
    'יעד הגרירה נשמר כשחלון אחר משנה את האינדקס שלו',
    () async {
      final db = UserStateDatabase.openAt(path);
      final lists = UserStateListStore(database: db);
      final repo = WorkspaceRepository(store: lists, slot: () => null);
      final a = Workspace(id: 'a', name: 'א', tabs: const []);
      final b = Workspace(id: 'b', name: 'ב', tabs: const []);
      final c = Workspace(id: 'c', name: 'ג', tabs: const []);
      final d = Workspace(id: 'd', name: 'ד', tabs: const []);
      await lists.write(
        WorkspaceRepository.boxName,
        WorkspaceRepository.workspacesKey,
        [
          for (final w in [a, b, c, d]) w.toJson(),
        ],
      );
      final bloc = WorkspaceBloc(repository: repo)..add(LoadWorkspaces());
      await bloc.stream.firstWhere((s) => s.workspaces.length == 4);

      final other = sqlite3.open(path);
      try {
        // החלון השני מוחק את ב, ולכן היעד ג נמצא עכשיו באינדקס אחר.
        other.execute('BEGIN IMMEDIATE');
        bloc.add(
          const ReorderWorkspaces(
            workspaceId: 'a',
            targetWorkspaceId: 'c',
            insertAfter: true,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        other.execute(
          'UPDATE lists SET payload_json = ? WHERE box = ? AND key = ?',
          [
            jsonEncode([
              a.toJson(),
              c.toJson(),
              d.toJson(),
            ]),
            WorkspaceRepository.boxName,
            WorkspaceRepository.workspacesKey,
          ],
        );
        other.execute('COMMIT');
        await bloc.stream.firstWhere((s) => s.workspaces.length == 3);
      } finally {
        other.dispose();
      }
      expect(names(bloc.state.workspaces), ['ג', 'א', 'ד']);
      await bloc.close();
      db.close();

      // פתיחה מחדש: אותו סדר, בלי כפילות ובלי אובדן.
      expect(names(await reopen()), ['ג', 'א', 'ד']);
    },
  );

  for (final deletedId in ['a', 'b']) {
    test(
      'המקור או היעד ($deletedId) נמחק בחלון אחר בזמן הגרירה',
      () async {
        final db = UserStateDatabase.openAt(path);
        final lists = UserStateListStore(database: db);
        final repo = WorkspaceRepository(store: lists, slot: () => null);
        await lists.write(
          WorkspaceRepository.boxName,
          WorkspaceRepository.workspacesKey,
          [
            for (final id in ['a', 'b', 'c'])
              Workspace(id: id, name: id, tabs: const []).toJson(),
          ],
        );
        final bloc = WorkspaceBloc(repository: repo)..add(LoadWorkspaces());
        await bloc.stream.firstWhere((s) => s.workspaces.length == 3);

        final remaining = ['a', 'b', 'c']..remove(deletedId);
        final other = sqlite3.open(path);
        other.execute(
          'UPDATE lists SET payload_json = ? WHERE box = ? AND key = ?',
          [
            jsonEncode([
              for (final id in remaining)
                Workspace(id: id, name: id, tabs: const []).toJson(),
            ]),
            WorkspaceRepository.boxName,
            WorkspaceRepository.workspacesKey,
          ],
        );
        other.dispose();
        bloc.add(
          const ReorderWorkspaces(
            workspaceId: 'a',
            targetWorkspaceId: 'b',
            insertAfter: true,
          ),
        );
        await bloc.stream.firstWhere((s) => s.workspaces.length == 2);
        expect(names(bloc.state.workspaces), remaining);
        await bloc.close();
        db.close();
        expect(names(await reopen()), remaining);
      },
    );
  }

  test('60 שולחנות: הזזות רבות ברצף, כל שולחן פעם אחת בדיוק', () async {
    final db = UserStateDatabase.openAt(path);
    final lists = UserStateListStore(database: db);
    final repo = WorkspaceRepository(store: lists, slot: () => null);
    final ids = [for (var i = 0; i < 60; i++) 'w$i'];
    await lists.write(
      WorkspaceRepository.boxName,
      WorkspaceRepository.workspacesKey,
      [
        for (final id in ids)
          Workspace(id: id, name: id, tabs: const []).toJson(),
      ],
    );
    final bloc = WorkspaceBloc(repository: repo)..add(LoadWorkspaces());
    await bloc.stream.firstWhere((s) => s.workspaces.length == 60);

    final expected = List.of(ids);
    for (var i = 0; i < 60; i++) {
      final id = ids[(i * 7) % 60];
      final to = (i * 13) % 60;
      final from = expected.indexOf(id);
      if (from == to) continue;
      bloc.add(
        ReorderWorkspaces(
          workspaceId: id,
          targetWorkspaceId: expected[to],
          insertAfter: from < to,
        ),
      );
      expected
        ..remove(id)
        ..insert(to.clamp(0, expected.length), id);
    }
    await bloc.stream.firstWhere(
      (s) => names(s.workspaces).join(',') == expected.join(','),
    );
    await bloc.close();
    db.close();
    final reopened = names(await reopen());
    expect(reopened, expected);
    expect(reopened.toSet().length, 60);
  });
}
