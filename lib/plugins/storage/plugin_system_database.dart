import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/core/portable_path_rewrite.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/services/plugin_tab_closures.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/models/plugin_permission_grant.dart';
import 'package:otzaria/plugins/models/plugin_published_record.dart';
import 'package:otzaria/migration/database/sqlite3_utils.dart';
import 'package:otzaria/plugins/storage/plugin_correction_draft_store.dart';

/// מזהה שכבר משויך להתקנה או לנתונים שמורים של תוסף.
class PluginInstallIdentityInUse implements Exception {
  const PluginInstallIdentityInUse();
}

/// הסרה שאושרה, עם מה שצריך כדי להשלים אותה גם בהפעלה הבאה.
typedef PluginRemoval = ({
  String pluginId,
  String installPath,
  bool deleteCorrectionDrafts,
});

typedef _InstalledPluginSnapshot = (InstalledPlugin, Map<String, dynamic>);

enum _PluginGroupOperation { create, update, delete, move, restore }

class _PluginGroupWrite {
  final _PluginGroupOperation operation;
  final PluginGroup? group;
  final PluginGroup? expectedGroup;
  final String? groupId;
  final String? pluginId;
  final List<PluginGroup> groups;
  final Set<String> pluginScope;
  final bool keepExisting;
  final PluginGroupSection section;

  const _PluginGroupWrite(
    this.operation, {
    this.group,
    this.expectedGroup,
    this.groupId,
    this.pluginId,
    this.groups = const [],
    this.pluginScope = const {},
    this.keepExisting = false,
    this.section = PluginGroupSection.plugins,
  });
}

class PluginSystemDatabase {
  PluginSystemDatabase._();
  static final PluginSystemDatabase instance = PluginSystemDatabase._();

  /// גודל אצווה לשאילתה בודדת ב-`getPluginKVMany` — לא תקרה על סך המפתחות.
  static const int maxKVBulkKeys = 200;

  Database? _database;
  Future<Database>? _opening;
  Future<void>? _closingInBackground;
  String? _storageMoveRequestId;
  Completer<void>? _storageMoveReleased;
  Completer<void>? _storageMoveWritesReleased;

  String? _dbPath;
  String? _reopenPath;
  List<(String, List<Object?>)>? _openWriteBatch;
  Future<void>? _writeTail;
  final Set<Future<void>> _pendingReads = {};

  /// תוספים שהוסרו בהפעלה הזו, עד התקנה חדשה. כתיבה שהתחילה לפני ההסרה, מכל
  /// חלון, אינה מחזירה את הרשומה או את הנתונים.
  final Map<String, InstalledPlugin> _removed = {};

  Future<Database> get database async {
    // בלי כתיבה ממתינה אין await: מתחת ל-FakeAsync הוא לא היה מתקדם.
    if (_writeTail case final tail?) await _settled(tail);
    return _connection();
  }

  Future<Database> _connection() async {
    while (true) {
      final released = _storageMoveReleased;
      if (released != null) {
        await released.future;
        continue;
      }
      // פתיחה בזמן המיזוג ברקע הייתה מחזיקה את הקובץ אחרי שהסגירה הסתיימה.
      if (_closingInBackground case final closing?) {
        await closing;
        continue;
      }
      if (_database != null) return _database!;

      final opening = _opening ??= _initDatabase();
      late final Database opened;
      try {
        opened = await opening;
      } catch (_) {
        if (identical(_opening, opening)) _opening = null;
        rethrow;
      }
      if (_storageMoveReleased != null) continue;
      // פתיחה שהתחילה לפני resetForTests לא מחליפה את המסד של הבדיקה הבאה.
      if (!identical(_opening, opening)) {
        if (identical(_database, opened)) return opened;
        opened.close();
        continue;
      }
      _database = opened;
      _opening = null;
      return opened;
    }
  }

  /// המסד, רק אם כבר נפתח.
  Database? get openDatabase => _database;

  Future<Database> _initDatabase() async {
    final reopenPath = _reopenPath;
    final dbPath = _dbPath =
        reopenPath ?? await AppPaths.resolvePluginsDbPath();
    return _openInBackground(dbPath, reopening: reopenPath != null);
  }

  // הפתיחה הראשונה יוצרת את קובץ ה-shm תחת נעילה גלובלית של SQLite, ובמחשב
  // עמוס זה נמשך שניות (#5763). סטטית כדי לא ללכוד את this.
  static Future<Database> _openInBackground(
    String dbPath, {
    required bool reopening,
  }) => openSqliteInBackground(() {
    const label = 'PluginSystemDatabase';
    final db = reopening
        ? openSecondaryWritableConnection(
            dbPath,
            label,
            mode: OpenMode.readWrite,
          )
        : openWritableDatabase(dbPath, label);
    try {
      if (reopening) {
        // SQLite פותח גם קובץ באורך אפס. אמת שהמסד קיים לפני יצירת סכמה.
        db.select('SELECT 1 FROM plugin_installation LIMIT 0');
      }
      _createSchema(db);
      ensureSchemaUpgrades(db);
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  });

  /// מופעל במיגרציית השורש לפני טעינת רשימת התוספים. רק נתיבי ההתקנה
  /// והפיתוח משוכתבים; הרשאות, נתוני משתמש ושאר מטא־הנתונים נשמרים.
  ///
  /// [roots] כוללים את השורש הנוכחי ומסודרים מהארוך לקצר.
  Future<void> relocatePortablePaths(
    List<String> roots,
    String newRoot, {
    Future<void>? startAfter,
  }) {
    if (_storageMoveWritesReleased case final released?) {
      return released.future.then(
        (_) => relocatePortablePaths(roots, newRoot, startAfter: startAfter),
      );
    }
    _openWriteBatch = null;
    final tail = _writeTail = _runPortablePathWrite(
      _writeTail,
      List.unmodifiable(roots),
      newRoot,
      startAfter,
    );
    _settled(tail).then((_) {
      if (identical(_writeTail, tail)) _writeTail = null;
    });
    return tail;
  }

  Future<void> _runPortablePathWrite(
    Future<void>? previous,
    List<String> roots,
    String newRoot,
    Future<void>? startAfter,
  ) async {
    if (previous != null) await _settled(previous);
    if (startAfter != null) await startAfter;
    if (_closingInBackground case final closing?) await closing;
    final path = await AppPaths.resolvePluginsDbPath();
    if (await File(path).exists()) {
      await _rewritePortablePathsInIsolate(path, roots, newRoot);
    }
  }

  static Future<void> _rewritePortablePathsInIsolate(
    String path,
    List<String> roots,
    String newRoot,
  ) => Isolate.run(() {
    final db = openSecondaryWritableConnection(
      path,
      'PluginPortablePaths',
      mode: OpenMode.readWrite,
    );
    try {
      // ה-marker מתקדם רק אחרי שהנתיבים נשמרו גם ב-WAL של מסד פתוח.
      db.execute('PRAGMA synchronous=FULL');
      withTransaction(db, () {
        final columns = db.select('PRAGMA table_info(plugin_installation)');
        if (columns.isEmpty) return;
        final hasDevRoot = columns.any(
          (column) => column['name'] == 'dev_root_path',
        );
        final devRootColumn = hasDevRoot ? ', dev_root_path' : '';
        final devRootUpdate = hasDevRoot ? ', dev_root_path = ?' : '';
        final rows = db.select(
          'SELECT plugin_id, install_path$devRootColumn FROM plugin_installation',
        );
        for (final row in rows) {
          final installPath = row['install_path'] as String;
          final devRootPath = row['dev_root_path'] as String?;
          final movedInstall = rewritePortablePath(installPath, roots, newRoot);
          final movedDev = devRootPath == null
              ? null
              : rewritePortablePath(devRootPath, roots, newRoot);
          if (movedInstall == installPath && movedDev == devRootPath) continue;
          db.execute(
            'UPDATE plugin_installation SET install_path = ?$devRootUpdate '
            'WHERE plugin_id = ?',
            [movedInstall, if (hasDevRoot) movedDev, row['plugin_id']],
          );
        }
        // הסרה שנקטעה ותושלם אחרי ההעברה מוחקת את התיקייה במקומה החדש.
        if (db.select('PRAGMA table_info(plugin_removal)').isEmpty) return;
        for (final row in db.select(
          'SELECT plugin_id, install_path FROM plugin_removal',
        )) {
          db.execute(
            'UPDATE plugin_removal SET install_path = ? WHERE plugin_id = ?',
            [
              rewritePortablePath(
                row['install_path'] as String,
                roots,
                newRoot,
              ),
              row['plugin_id'],
            ],
          );
        }
      }, immediate: true);
    } finally {
      db.close();
    }
  }, debugName: 'PluginPortablePaths');

  /// מבצע מיגרציות סכמה אידמפוטנטיות ל-DB קיים. חשוף לבדיקות.
  @visibleForTesting
  static void ensureSchemaUpgrades(Database db) {
    final cols = db
        .select('PRAGMA table_info(plugin_installation)')
        .toMapList();
    final hasNavRailCol = cols.any((c) => c['name'] == 'pinned_to_nav_rail');
    if (!hasNavRailCol) {
      db.execute(
        'ALTER TABLE plugin_installation ADD COLUMN pinned_to_nav_rail INTEGER NOT NULL DEFAULT 0',
      );
    }
    final hasUserOrderCol = cols.any((c) => c['name'] == 'user_order');
    if (!hasUserOrderCol) {
      db.execute(
        'ALTER TABLE plugin_installation ADD COLUMN user_order INTEGER',
      );
    }
    if (!cols.any((c) => c['name'] == 'windows_storage_origin')) {
      db.execute(
        'ALTER TABLE plugin_installation ADD COLUMN '
        'windows_storage_origin TEXT',
      );
    }
    if (!cols.any((c) => c['name'] == 'linux_isolated_storage')) {
      db.execute(
        'ALTER TABLE plugin_installation ADD COLUMN '
        'linux_isolated_storage INTEGER NOT NULL DEFAULT 0',
      );
    }
    final hasHiddenCol = cols.any((c) => c['name'] == 'hidden_from_tools');
    if (!hasHiddenCol) {
      db.execute(
        'ALTER TABLE plugin_installation ADD COLUMN hidden_from_tools INTEGER NOT NULL DEFAULT 0',
      );
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_group (
        group_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        sort_order INTEGER NOT NULL,
        section TEXT NOT NULL DEFAULT 'plugins'
      )
    ''');
    if (!db
        .select('PRAGMA table_info(plugin_group)')
        .any((c) => c['name'] == 'section')) {
      db.execute(
        "ALTER TABLE plugin_group ADD COLUMN section TEXT NOT NULL DEFAULT 'plugins'",
      );
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_group_member (
        plugin_id TEXT PRIMARY KEY,
        group_id TEXT NOT NULL,
        position INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_removal (
        plugin_id TEXT PRIMARY KEY,
        install_path TEXT NOT NULL,
        delete_drafts INTEGER NOT NULL
      )
    ''');
    // יומן הסגירות (#7883): נכתב באותה טרנזקציה של ההשבתה, ההסרה או ההפעלה.
    // AUTOINCREMENT: ה-seq לא חוזר גם אחרי חיתוך הרשומות הישנות.
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_tab_closure (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        plugin_id TEXT NOT NULL,
        kind TEXT NOT NULL
      )
    ''');
    db.execute(
      'CREATE INDEX IF NOT EXISTS plugin_group_members '
      'ON plugin_group_member(group_id, position)',
    );
    // טבלה נפרדת: תוסף רשאי לשאת מזהה זהה לכלי מובנה, וכל אחד בקבוצה משלו.
    db.execute('''
      CREATE TABLE IF NOT EXISTS builtin_tool_group_member (
        tool_id TEXT PRIMARY KEY,
        group_id TEXT NOT NULL,
        position INTEGER NOT NULL
      )
    ''');
  }

  static String _memberTable(PluginGroupSection section) => switch (section) {
    PluginGroupSection.plugins => 'plugin_group_member',
    PluginGroupSection.tools => 'builtin_tool_group_member',
  };

  static String _memberColumn(PluginGroupSection section) => switch (section) {
    PluginGroupSection.plugins => 'plugin_id',
    PluginGroupSection.tools => 'tool_id',
  };

  /// חבר בקבוצת תוספים חייב להיות מותקן; מזהי כלים מובנים מסוננים לפני הכתיבה.
  static String _memberSource(PluginGroupSection section) => switch (section) {
    PluginGroupSection.plugins =>
      'SELECT plugin_id FROM plugin_installation WHERE plugin_id = ?',
    PluginGroupSection.tools => 'SELECT ? AS tool_id',
  };

  static void _createSchema(Database db) {
    // 1. plugin_installation
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_installation (
        plugin_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        version TEXT NOT NULL,
        install_path TEXT NOT NULL,
        entrypoint_path TEXT NOT NULL,
        icon_path TEXT,
        enabled INTEGER NOT NULL,
        pinned INTEGER NOT NULL DEFAULT 1,
        pinned_to_nav_rail INTEGER NOT NULL DEFAULT 0,
        hidden_from_tools INTEGER NOT NULL DEFAULT 0,
        manifest_json TEXT NOT NULL,
        installed_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        source_type TEXT NOT NULL DEFAULT 'packaged',
        dev_root_path TEXT,
        user_order INTEGER,
        windows_storage_origin TEXT,
        linux_isolated_storage INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // 2. plugin_permission_grant
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_permission_grant (
        plugin_id TEXT NOT NULL,
        permission TEXT NOT NULL,
        granted INTEGER NOT NULL,
        granted_at TEXT NOT NULL,
        PRIMARY KEY (plugin_id, permission)
      )
    ''');

    // 3. plugin_kv_store
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_kv_store (
        plugin_id TEXT NOT NULL,
        namespace TEXT NOT NULL,
        key TEXT NOT NULL,
        value_json TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (plugin_id, namespace, key)
      )
    ''');

    // 4. plugin_published_record
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_published_record (
        plugin_id TEXT NOT NULL,
        type TEXT NOT NULL,
        scope TEXT NOT NULL,
        record_key TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        expires_at TEXT,
        PRIMARY KEY (plugin_id, type, scope, record_key)
      )
    ''');

    // 5. plugin_runtime_log (optional, leaving empty table for now)
    db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_runtime_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        plugin_id TEXT NOT NULL,
        level TEXT NOT NULL,
        message TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 6. טיוטות תיקון מקומיות — נכתבות דרך PluginCorrectionDraftRepository.
    PluginCorrectionDraftStore.createSchema(db);
  }

  // --- CRUD for Installed Plugins ---

  Future<List<PluginGroup>> getPluginGroups() async {
    await database;
    return _readInIsolate(_selectPluginGroups, null);
  }

  Future<PluginGroupsSnapshot> getPluginGroupsSnapshot() async {
    await database;
    return _readInIsolate(_selectPluginGroupsSnapshot, null);
  }

  static PluginGroupsSnapshot _selectPluginGroupsSnapshot(
    Database db,
    Object? _,
  ) {
    PluginGroupsSnapshot read() => PluginGroupsSnapshot(
      groups: _selectPluginGroups(db, null),
      userOrders: {
        for (final row in db.select(
          'SELECT plugin_id, user_order FROM plugin_installation',
        ))
          row['plugin_id'] as String: row['user_order'] as int?,
      },
    );
    if (!db.autocommit) return read();
    late PluginGroupsSnapshot snapshot;
    withTransaction(db, () => snapshot = read());
    return snapshot;
  }

  static List<PluginGroup> _selectPluginGroups(Database db, Object? _) {
    final names = <String, String>{};
    final sections = <String, PluginGroupSection>{};
    final members = <String, List<String>>{};
    for (final row in db.select('''
      SELECT g.group_id, g.name, g.section,
        COALESCE(p.plugin_id, t.tool_id) AS member_id
      FROM plugin_group g
      LEFT JOIN plugin_group_member p
        ON p.group_id = g.group_id AND g.section = 'plugins'
      LEFT JOIN builtin_tool_group_member t
        ON t.group_id = g.group_id AND g.section = 'tools'
      ORDER BY g.sort_order, g.group_id,
        COALESCE(p.position, t.position), member_id
    ''')) {
      final id = row['group_id'] as String;
      names[id] = row['name'] as String;
      sections[id] =
          PluginGroupSection.values.asNameMap()[row['section']] ??
          PluginGroupSection.plugins;
      final ids = members.putIfAbsent(id, () => []);
      if (row['member_id'] case final String memberId) ids.add(memberId);
    }
    return List.unmodifiable([
      for (final entry in names.entries)
        PluginGroup(
          id: entry.key,
          name: entry.value,
          section: sections[entry.key]!,
          pluginIds: members[entry.key]!,
        ),
    ]);
  }

  Future<PluginGroupsSnapshot> createPluginGroup(
    String name,
    List<String> pluginIds, {
    PluginGroupSection section = PluginGroupSection.plugins,
  }) {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return _enqueuePluginGroupWrite(
      _PluginGroupWrite(
        _PluginGroupOperation.create,
        group: PluginGroup(
          id: id,
          name: name,
          pluginIds: pluginIds,
          section: section,
        ),
      ),
    );
  }

  Future<PluginGroupsSnapshot> updatePluginGroup(
    PluginGroup group, {
    PluginGroup? expectedGroup,
  }) => _enqueuePluginGroupWrite(
    _PluginGroupWrite(
      _PluginGroupOperation.update,
      group: group,
      expectedGroup: expectedGroup,
    ),
  );

  Future<PluginGroupsSnapshot> deletePluginGroup(String groupId) =>
      _enqueuePluginGroupWrite(
        _PluginGroupWrite(
          _PluginGroupOperation.delete,
          groupId: groupId,
        ),
      );

  Future<PluginGroupsSnapshot> movePluginToGroup(
    String pluginId,
    String? groupId, {
    PluginGroupSection section = PluginGroupSection.plugins,
  }) => _enqueuePluginGroupWrite(
    _PluginGroupWrite(
      _PluginGroupOperation.move,
      groupId: groupId,
      pluginId: pluginId,
      section: section,
    ),
  );

  Future<PluginGroupsSnapshot> _enqueuePluginGroupWrite(
    _PluginGroupWrite mutation,
  ) {
    if (_storageMoveWritesReleased case final released?) {
      return released.future.then((_) => _enqueuePluginGroupWrite(mutation));
    }
    _openWriteBatch = null;
    final result = _runPluginGroupWrite(_writeTail, mutation);
    final tail = _writeTail = result.then<void>((_) {});
    _settled(tail).then((_) {
      if (identical(_writeTail, tail)) _writeTail = null;
    });
    return result;
  }

  /// השחזור נוגע רק לחברים שנכללו ושוחזרו ולקבוצות של [section];
  /// ייבוא ממזג שומר כל שיוך מקומי.
  Future<PluginGroupsSnapshot> restorePluginGroups(
    List<PluginGroup> groups, {
    required Set<String> pluginScope,
    required bool keepExisting,
    PluginGroupSection section = PluginGroupSection.plugins,
  }) => _enqueuePluginGroupWrite(
    _PluginGroupWrite(
      _PluginGroupOperation.restore,
      groups: List.unmodifiable(groups),
      pluginScope: Set.unmodifiable(pluginScope),
      keepExisting: keepExisting,
      section: section,
    ),
  );

  Future<PluginGroupsSnapshot> _runPluginGroupWrite(
    Future<void>? previous,
    _PluginGroupWrite mutation,
  ) async {
    if (previous != null) await _settled(previous);
    await _connection();
    return _writePluginGroupInIsolate(_dbPath!, mutation);
  }

  static Future<PluginGroupsSnapshot> _writePluginGroupInIsolate(
    String path,
    _PluginGroupWrite mutation,
  ) => Isolate.run(() {
    final db = openSecondaryWritableConnection(path, 'PluginGroupsWrite');
    try {
      // הנעילה לפני הקריאה מונעת כשל בשדרוג טרנזקציית קריאה כשחלון אחר כותב.
      db.execute('BEGIN IMMEDIATE');
      _applyPluginGroupWrite(db, mutation);
      final snapshot = _selectPluginGroupsSnapshot(db, null);
      db.execute('COMMIT');
      return snapshot;
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    } finally {
      db.close();
    }
  }, debugName: 'PluginGroupsWrite');

  static void _applyPluginGroupWrite(
    Database db,
    _PluginGroupWrite mutation,
  ) {
    switch (mutation.operation) {
      case _PluginGroupOperation.create:
      case _PluginGroupOperation.update:
        final group = mutation.group!;
        final existing = _selectPluginGroups(db, null);
        final current = existing.where((g) => g.id == group.id).firstOrNull;
        if (mutation.operation == _PluginGroupOperation.update &&
            (current == null ||
                current.section != group.section ||
                (mutation.expectedGroup != null &&
                    current != mutation.expectedGroup))) {
          throw const PluginGroupChanged();
        }
        if (existing.any(
          (g) =>
              g.id != group.id &&
              g.name.toLowerCase() == group.name.toLowerCase(),
        )) {
          throw const PluginGroupNameInUse();
        }
        // ביצירה החבר הראשון הוא יעד ההפלה; בעריכה נשארים העוגנים הקיימים.
        // סדר הכלים המובנים שמור בהגדרות, והמשגר מעדכן אותו בעצמו.
        if (!group.isToolsSection) {
          _appendPluginsToUserOrder(
            db,
            current == null
                ? group.pluginIds.skip(1)
                : group.pluginIds.where(
                    (id) => !current.pluginIds.contains(id),
                  ),
          );
        }
        if (mutation.operation == _PluginGroupOperation.create) {
          db.execute(
            'INSERT INTO plugin_group (group_id, name, sort_order, section) '
            'SELECT ?, ?, COALESCE(MAX(sort_order), -1) + 1, ? FROM plugin_group',
            [group.id, group.name, group.section.name],
          );
        } else {
          db.execute('UPDATE plugin_group SET name = ? WHERE group_id = ?', [
            group.name,
            group.id,
          ]);
        }
        final table = _memberTable(group.section);
        final column = _memberColumn(group.section);
        db.execute('DELETE FROM $table WHERE group_id = ?', [group.id]);
        for (var index = 0; index < group.pluginIds.length; index++) {
          db.execute(
            'INSERT INTO $table ($column, group_id, position) '
            'SELECT member.$column, ?, ? '
            'FROM (${_memberSource(group.section)}) member WHERE true '
            'ON CONFLICT($column) DO UPDATE SET '
            'group_id = excluded.group_id, position = excluded.position',
            [group.id, index, group.pluginIds[index]],
          );
        }
      case _PluginGroupOperation.delete:
        for (final section in PluginGroupSection.values) {
          db.execute(
            'DELETE FROM ${_memberTable(section)} WHERE group_id = ?',
            [mutation.groupId],
          );
        }
        db.execute('DELETE FROM plugin_group WHERE group_id = ?', [
          mutation.groupId,
        ]);
      case _PluginGroupOperation.move:
        final groupId = mutation.groupId;
        final table = _memberTable(mutation.section);
        final column = _memberColumn(mutation.section);
        if (groupId == null) {
          db.execute('DELETE FROM $table WHERE $column = ?', [
            mutation.pluginId,
          ]);
          return;
        }
        if (db.select(
          'SELECT 1 FROM plugin_group WHERE group_id = ? AND section = ?',
          [groupId, mutation.section.name],
        ).isEmpty) {
          throw const PluginGroupChanged();
        }
        // אותו יעד אינו משנה את הסדר כשהמשתמש משחרר שוב על אותה קבוצה.
        if (db.select(
          'SELECT 1 FROM $table WHERE $column = ? AND group_id = ?',
          [mutation.pluginId, groupId],
        ).isNotEmpty) {
          return;
        }
        if (mutation.section == PluginGroupSection.plugins) {
          _appendPluginsToUserOrder(db, [mutation.pluginId!]);
        }
        db.execute(
          'INSERT INTO $table ($column, group_id, position) '
          'SELECT member.$column, ?, '
          '(SELECT COALESCE(MAX(position), -1) + 1 FROM $table '
          'WHERE group_id = ?) '
          'FROM (${_memberSource(mutation.section)}) member WHERE true '
          'ON CONFLICT($column) DO UPDATE SET '
          'group_id = excluded.group_id, position = excluded.position '
          'WHERE $table.group_id != excluded.group_id',
          [groupId, groupId, mutation.pluginId],
        );
      case _PluginGroupOperation.restore:
        _restorePluginGroups(db, mutation);
    }
  }

  /// חבר חדש מצטרף בסוף התיקייה, בלי למשוך את יעד ההפלה למיקום המקור.
  /// סוף הסדר הגלובלי מתאים גם לתיקייה שכל חבריה מוסתרים כרגע.
  static void _appendPluginsToUserOrder(
    Database db,
    Iterable<String> pluginIds,
  ) {
    final moved = pluginIds.toSet();
    if (moved.isEmpty) return;
    final plugins =
        db
            .select('SELECT * FROM plugin_installation')
            .toMapList()
            .map(InstalledPlugin.fromDbMap)
            .toList()
          ..sort(InstalledPlugin.compareForDisplay);
    final current = plugins.map((plugin) => plugin.pluginId).toList();
    moved.retainAll(current);
    if (moved.isEmpty) return;
    final reordered = [
      ...current.where((id) => !moved.contains(id)),
      ...moved,
    ];
    if (listEquals(current, reordered)) return;
    applyUserOrderUpdates(db, {
      for (var index = 0; index < reordered.length; index++)
        reordered[index]: index,
    });
  }

  static void _restorePluginGroups(Database db, _PluginGroupWrite mutation) {
    final existing = _selectPluginGroups(db, null);
    final names = {for (final group in existing) group.id: group.name};
    final otherSectionIds = {
      for (final group in existing)
        if (group.section != mutation.section) group.id,
    };
    final isToolSnapshot = mutation.section == PluginGroupSection.tools;
    if (isToolSnapshot &&
        mutation.groups.any((group) => otherSectionIds.contains(group.id))) {
      throw const PluginGroupChanged();
    }
    final table = _memberTable(mutation.section);
    final column = _memberColumn(mutation.section);
    if (!mutation.keepExisting) {
      for (final pluginId in mutation.pluginScope) {
        db.execute('DELETE FROM $table WHERE $column = ?', [pluginId]);
      }
      // בהחלפה יוצרים מחדש את תיקיות הכלים בסדר הגיבוי.
      if (isToolSnapshot) {
        for (final group in existing) {
          if (group.isToolsSection &&
              group.pluginIds.every(mutation.pluginScope.contains)) {
            db.execute('DELETE FROM plugin_group WHERE group_id = ?', [
              group.id,
            ]);
            names.remove(group.id);
          }
        }
      }
    }
    for (final group in mutation.groups) {
      if (group.section != mutation.section ||
          otherSectionIds.contains(group.id) ||
          (group.pluginIds.isNotEmpty &&
              !group.pluginIds.any(mutation.pluginScope.contains))) {
        continue;
      }
      final previousName = names[group.id];
      if (previousName == null || !mutation.keepExisting) {
        final taken = {
          for (final entry in names.entries)
            if (entry.key != group.id) entry.value.toLowerCase(),
        };
        var name = group.name;
        for (var suffix = 2; taken.contains(name.toLowerCase()); suffix++) {
          final ending = ' ($suffix)';
          name =
              '${group.name.characters.take(PluginGroup.maxNameLength - ending.length)}$ending';
        }
        if (previousName == null) {
          db.execute(
            'INSERT INTO plugin_group (group_id, name, sort_order, section) '
            'SELECT ?, ?, COALESCE(MAX(sort_order), -1) + 1, ? FROM plugin_group',
            [group.id, name, group.section.name],
          );
        } else {
          db.execute('UPDATE plugin_group SET name = ? WHERE group_id = ?', [
            name,
            group.id,
          ]);
        }
        names[group.id] = name;
      }
      for (final pluginId in group.pluginIds) {
        if (!mutation.pluginScope.contains(pluginId)) continue;
        db.execute(
          'INSERT INTO $table ($column, group_id, position) '
          'SELECT member.$column, ?, '
          '(SELECT COALESCE(MAX(position), -1) + 1 FROM $table '
          'WHERE group_id = ?) '
          'FROM (${_memberSource(mutation.section)}) member WHERE true '
          'ON CONFLICT($column) DO NOTHING',
          [group.id, group.id, pluginId],
        );
      }
    }
  }

  // מוני החיבור מזהים שינויים מקומיים וכתיבות מחיבורי SQLite אחרים.
  (Database, int, int, List<_InstalledPluginSnapshot>)? _installedPlugins;

  Future<List<InstalledPlugin>> getAllInstalledPlugins() async {
    Database? db;
    try {
      db = await database;
      return _selectInstalledPlugins(db);
    } on SqliteException catch (error) {
      _readFailed(error, db);
      rethrow;
    }
  }

  final Set<int> _loggedReadFailures = {};

  void _readFailed(SqliteException error, Database? db) {
    // הכונן עלול עדיין להיות מנותק. נסה את אותו מסד לפני בחירת נתיב מחדש.
    _reopenPath = _dbPath;
    if (db != null && identical(_database, db)) {
      _database = null;
      _installedPlugins = null;
      final closing = _closingInBackground = db.closeInIsolate().catchError(
        (Object error, StackTrace stack) => debugPrint(
          'Plugin database close after read failure: $error\n$stack',
        ),
      );
      unawaited(
        closing.whenComplete(() {
          if (identical(_closingInBackground, closing)) {
            _closingInBackground = null;
          }
        }),
      );
    }
    if (!_loggedReadFailures.add(error.resultCode)) return;
    final root = AppPaths.cachedDataRootPath;
    final path = _dbPath;
    try {
      ErrorLogFile.appendInBackground(
        title: 'Plugin database read failed',
        error: error,
        details: {
          'Code': '${error.extendedResultCode}',
          'Database': path == null || root == null
              ? path
              : p.relative(path, from: root),
        },
      );
    } catch (_) {}
  }

  static const _selectInstallations = '''
      SELECT p.*,
        COALESCE((
          SELECT granted FROM plugin_permission_grant
          WHERE plugin_id = p.plugin_id AND permission = 'network.access'
        ), 0) AS network_access_granted,
        COALESCE((
          SELECT granted FROM plugin_permission_grant
          WHERE plugin_id = p.plugin_id AND permission = 'app.run_on_startup'
        ), 0) AS run_on_startup_granted
      FROM plugin_installation p
    ''';

  List<InstalledPlugin> _selectInstalledPlugins(Database db) {
    // total_changes כולל גם כתיבות שבסוף בוטלו.
    final version = db.autocommit
        ? db
              .select(
                'SELECT total_changes() AS c, data_version AS v '
                'FROM pragma_data_version',
              )
              .single
        : null;
    if (_installedPlugins
        case (final cachedDb, final changes, final dataVersion, final plugins)
        when version != null &&
            identical(cachedDb, db) &&
            changes == version['c'] &&
            dataVersion == version['v']) {
      return _copyInstalledPlugins(plugins);
    }
    final maps = db.select(_selectInstallations).toMapList();
    final plugins = maps.map(InstalledPlugin.fromDbMap).toList();
    if (version == null) return plugins;

    final snapshots = [
      for (final plugin in plugins) (plugin, plugin.manifest.toJson()),
    ];
    _installedPlugins = (
      db,
      version['c'] as int,
      version['v'] as int,
      snapshots,
    );
    return _copyInstalledPlugins(snapshots);
  }

  // רשימות ומפות במניפסט ניתנות לשינוי, גם בעומק התרומות הדקלרטיביות.
  static List<InstalledPlugin> _copyInstalledPlugins(
    List<_InstalledPluginSnapshot> plugins,
  ) => [
    for (final (plugin, manifest) in plugins)
      plugin.copyWith(
        manifest: PluginManifest.fromJson(
          _copyJsonValue(manifest) as Map<String, dynamic>,
        ),
      ),
  ];

  static Object? _copyJsonValue(Object? value) => switch (value) {
    Map<String, dynamic> map => map.map(
      (key, child) => MapEntry(key, _copyJsonValue(child)),
    ),
    List<Object?> list => [for (final child in list) _copyJsonValue(child)],
    _ => value,
  };

  Future<bool> hasEnabledPlugin() async => readHasEnabledPlugin(await database);

  static bool readHasEnabledPlugin(Database db) => db
      .select('SELECT 1 FROM plugin_installation WHERE enabled = 1 LIMIT 1')
      .isNotEmpty;

  Future<InstalledPlugin?> getInstalledPlugin(String pluginId) async {
    final db = await database;
    final maps = db.select(
      '$_selectInstallations WHERE p.plugin_id = ?',
      [pluginId],
    ).toMapList();
    if (maps.isEmpty) return null;
    return InstalledPlugin.fromDbMap(maps.first);
  }

  Future<void> insertOrUpdatePlugin(InstalledPlugin plugin) async {
    final db = await database;
    if (_removed[plugin.pluginId]?.isSameInstallation(plugin) == true) return;
    _installOver(db, plugin.pluginId, () => _insertOrUpdatePlugin(db, plugin));
  }

  /// מחזיר האם העדכון ביטל לפחות הרשאה אחת שכבר הוענקה.
  Future<bool> insertOrUpdatePluginWithPermissions(
    InstalledPlugin plugin,
    Map<String, bool> permissions, {
    InstalledPlugin? expectedPlugin,
    Map<String, bool> expectedPermissions = const {},
    bool requireNewInstallation = false,
  }) async {
    final db = await database;
    return _installOver(
      db,
      plugin.pluginId,
      () => applyPluginInstall(
        db,
        plugin,
        permissions,
        expectedPlugin: expectedPlugin,
        expectedPermissions: expectedPermissions,
        requireNewInstallation: requireNewInstallation,
      ),
    );
  }

  @visibleForTesting
  static bool applyPluginInstall(
    Database db,
    InstalledPlugin plugin,
    Map<String, bool> permissions, {
    InstalledPlugin? expectedPlugin,
    Map<String, bool> expectedPermissions = const {},
    bool requireNewInstallation = false,
  }) {
    return _inSavepoint(db, 'sp_plugin_install', () {
      if (requireNewInstallation &&
          db
              .select(
                '''
            SELECT 1 FROM plugin_installation WHERE plugin_id = ?1
            UNION ALL
            SELECT 1 FROM plugin_permission_grant WHERE plugin_id = ?1
            UNION ALL
            SELECT 1 FROM plugin_kv_store WHERE plugin_id = ?1
            UNION ALL
            SELECT 1 FROM plugin_published_record WHERE plugin_id = ?1
            LIMIT 1
            ''',
                [plugin.pluginId],
              )
              .isNotEmpty) {
        throw const PluginInstallIdentityInUse();
      }
      final previousGrants = {
        if (!requireNewInstallation)
          for (final row in db.select(
            'SELECT permission, granted FROM plugin_permission_grant WHERE plugin_id = ?',
            [plugin.pluginId],
          ))
            row['permission'] as String: row['granted'] == 1,
      };
      // הבדיקה והכתיבה באותה טרנזקציה: הסרה או החלטת משתמש מבטלות שדרוג אוטומטי.
      if (expectedPlugin != null) {
        final rows = db.select(
          'SELECT * FROM plugin_installation WHERE plugin_id = ?',
          [plugin.pluginId],
        );
        final grants = {
          for (final entry in previousGrants.entries)
            if (expectedPlugin.manifest.permissions.contains(entry.key))
              entry.key: entry.value,
        };
        if (rows.isEmpty ||
            !mapEquals(
              InstalledPlugin.fromDbMap(rows.single).toDbMap(),
              expectedPlugin.toDbMap(),
            ) ||
            !mapEquals(grants, expectedPermissions)) {
          throw StateError('Plugin changed during bundled upgrade');
        }
      }
      _insertOrUpdatePlugin(db, plugin, preserveUserOrder: true);
      db.execute(
        'DELETE FROM plugin_permission_grant WHERE plugin_id = ? '
        'AND (permission != ? OR ? = 0)',
        [
          plugin.pluginId,
          pluginNewTabPagePermission,
          plugin.manifest.permissions.contains('navigation.write') ? 1 : 0,
        ],
      );
      final grantedAt = DateTime.now().toIso8601String();
      for (final entry in permissions.entries) {
        if (entry.key == pluginNewTabPagePermission) continue;
        // הרשאת פעולה שנשארה כבויה ולא הוחלט עליה קודם — אין רשומה, וכך היא
        // נשאלת ברגע השימוש. סירוב שנשמר קודם נשאר סירוב.
        if (!entry.value &&
            pluginRuntimePromptPermissions.contains(entry.key) &&
            !previousGrants.containsKey(entry.key)) {
          continue;
        }
        db.execute(
          'INSERT INTO plugin_permission_grant '
          '(plugin_id, permission, granted, granted_at) VALUES (?, ?, ?, ?)',
          [plugin.pluginId, entry.key, entry.value ? 1 : 0, grantedAt],
        );
      }
      if (permissions['navigation.write'] != true) {
        db.execute(
          'UPDATE plugin_permission_grant SET granted = 0 '
          'WHERE plugin_id = ? AND permission = ?',
          [plugin.pluginId, pluginNewTabPagePermission],
        );
      }
      final previouslyGranted = {
        for (final entry in previousGrants.entries)
          if (entry.value) entry.key,
      };
      if (previouslyGranted.isEmpty) return false;

      final grantedNow = db
          .select(
            'SELECT permission FROM plugin_permission_grant WHERE plugin_id = ? AND granted = 1',
            [plugin.pluginId],
          )
          .map((row) => row['permission'] as String)
          .toSet();
      return !grantedNow.containsAll(previouslyGranted);
    });
  }

  /// SAVEPOINT ולא BEGIN, כדי שהקריאה תעבוד גם בתוך טרנזקציה חיצונית פתוחה.
  static T _inSavepoint<T>(Database db, String name, T Function() body) {
    db.execute('SAVEPOINT $name');
    try {
      final result = body();
      db.execute('RELEASE SAVEPOINT $name');
      return result;
    } catch (_) {
      db.execute('ROLLBACK TO SAVEPOINT $name');
      db.execute('RELEASE SAVEPOINT $name');
      rethrow;
    }
  }

  static void _insertOrUpdatePlugin(
    Database db,
    InstalledPlugin plugin, {
    bool preserveUserOrder = false,
  }) {
    final m = plugin.toDbMap();
    final cols = m.keys.join(', ');
    final placeholders = List.filled(m.length, '?').join(', ');
    final values = 'INTO plugin_installation ($cols) VALUES ($placeholders)';
    var sql = 'INSERT OR REPLACE $values';
    if (preserveUserOrder) {
      // סידור או קיבוץ יכולים לשנות את הסדר בזמן הכנת ההתקנה.
      final updates = [
        for (final col in m.keys)
          if (col != 'plugin_id' && col != 'user_order') '$col = excluded.$col',
      ].join(', ');
      sql = 'INSERT $values ON CONFLICT(plugin_id) DO UPDATE SET $updates';
    }
    db.execute(sql, m.values.toList());
  }

  /// המחיקות עוברות בתור הכתיבה, באותה טרנזקציה, ב-isolate (#5869).
  /// [recordTabClosure] — ניתוק מפורש של תוסף פיתוח: נרשם ביומן הסגירות
  /// באותה טרנזקציה, רק אם התוסף עוד היה מותקן.
  Future<void> deletePlugin(
    String pluginId, {
    bool recordTabClosure = false,
  }) => _enqueueTransaction([
    if (recordTabClosure) ...[
      (
        'INSERT INTO plugin_tab_closure (plugin_id, kind) SELECT ?, ? '
            'WHERE EXISTS (SELECT 1 FROM plugin_installation WHERE plugin_id = ?)',
        [pluginId, PluginTabClosureKind.remove.name, pluginId],
      ),
      (
        'DELETE FROM plugin_tab_closure WHERE seq <= '
            '(SELECT MAX(seq) FROM plugin_tab_closure) - ?',
        [maxTabClosures],
      ),
    ],
    ('DELETE FROM plugin_installation WHERE plugin_id = ?', [pluginId]),
    ..._pluginStateDeletes(pluginId),
    ..._pluginDataDeletes(pluginId),
  ]);

  static List<(String, List<Object?>)> _pluginStateDeletes(String pluginId) => [
    ('DELETE FROM plugin_group_member WHERE plugin_id = ?', [pluginId]),
    ('DELETE FROM plugin_permission_grant WHERE plugin_id = ?', [pluginId]),
  ];

  /// הסרה שאושרה, בשני שלבים. כאן, בלי await בין [isStillApproved] לסוף
  /// הטרנזקציה, נמחקת הרשומה של [approved] אם לא השתנתה מאז שנקראה; שימוש
  /// או שינוי שנרשמו עד אז משאירים את התוסף עם כל מה ששייך לו. הנתונים,
  /// ההתראות והקבצים נמחקים אחר כך לפי הרישום ב-`plugin_removal`, שנשאר עד
  /// [finishPluginRemoval] גם אם התוכנה נסגרה באמצע.
  Future<bool> removePluginIfApproved(
    InstalledPlugin approved, {
    bool Function()? isStillApproved,
    bool deleteCorrectionDrafts = false,
  }) async {
    final db = await database;
    if (isStillApproved?.call() == false) return false;
    final id = approved.pluginId;
    final removed = _inSavepoint(db, 'sp_plugin_removal', () {
      db.execute(
        '''
        DELETE FROM plugin_installation
        WHERE plugin_id = ? AND install_path = ? AND installed_at = ?
          AND updated_at = ? AND enabled = ?
          AND COALESCE((
            SELECT granted FROM plugin_permission_grant
            WHERE plugin_id = ? AND permission = 'app.run_on_startup'
          ), 0) = ?
        ''',
        [
          id,
          approved.installPath,
          approved.installedAt.toIso8601String(),
          approved.updatedAt.toIso8601String(),
          approved.savedEnabled ? 1 : 0,
          id,
          approved.runOnStartupGranted ? 1 : 0,
        ],
      );
      if (db.updatedRows == 0) return false;
      for (final (sql, args) in _pluginStateDeletes(id)) {
        db.execute(sql, args);
      }
      db.execute(
        'INSERT OR REPLACE INTO plugin_removal '
        '(plugin_id, install_path, delete_drafts) VALUES (?, ?, ?)',
        [id, approved.installPath, deleteCorrectionDrafts ? 1 : 0],
      );
      _recordTabClosure(db, id, PluginTabClosureKind.remove);
      return true;
    });
    if (removed) _removed[id] = approved;
    return removed;
  }

  /// הסרות שאושרו והניקוי שאחריהן לא הסתיים.
  Future<List<PluginRemoval>> getPendingRemovals() async {
    final db = await database;
    return [
      for (final row in db.select(
        'SELECT plugin_id, install_path, delete_drafts FROM plugin_removal '
        'WHERE plugin_id NOT IN (SELECT plugin_id FROM plugin_installation)',
      ))
        (
          pluginId: row['plugin_id'] as String,
          installPath: row['install_path'] as String,
          deleteCorrectionDrafts: row['delete_drafts'] == 1,
        ),
    ];
  }

  /// הנתונים של תוסף שהוסר, מלבד מזהי ההתראות: הם יורדים בביטול ההתראות,
  /// ואם הוא נכשל הם נשארים לניסיון הבא.
  Future<void> deleteRemovedPluginData(String pluginId) =>
      _enqueueTransaction(_removedDataDeletes(pluginId));

  static List<(String, List<Object?>)> _removedDataDeletes(String pluginId) => [
    for (final (sql, args) in _pluginDataDeletes(pluginId))
      (
        '$sql AND NOT EXISTS '
            '(SELECT 1 FROM plugin_installation WHERE plugin_id = ?)'
            '${sql.contains('plugin_kv_store') ? " AND NOT (namespace = '_internal' AND key = 'notification_ids')" : ''}',
        [...args, pluginId],
      ),
  ];

  Future<void> finishPluginRemoval(String pluginId) => _enqueueTransaction([
    (
      'DELETE FROM plugin_kv_store WHERE plugin_id = ? AND NOT EXISTS '
          '(SELECT 1 FROM plugin_installation WHERE plugin_id = ?)',
      [pluginId, pluginId],
    ),
    ('DELETE FROM plugin_removal WHERE plugin_id = ?', [pluginId]),
  ]);

  /// כתיבה של התקנה. נתונים שנשארו מהסרה שלא הסתיימה אינם עוברים אליה, חוץ
  /// ממזהי ההתראות, כדי שיהיה מי שיבטל אותן.
  T _installOver<T>(Database db, String pluginId, T Function() install) {
    final result = _inSavepoint(db, 'sp_plugin_install_over', () {
      final unfinished = db.select(
        'SELECT 1 FROM plugin_removal WHERE plugin_id = ?',
        [pluginId],
      ).isNotEmpty;
      if (unfinished) {
        for (final (sql, args) in _removedDataDeletes(pluginId)) {
          db.execute(sql, args);
        }
      }
      final result = install();
      if (unfinished) {
        db.execute('DELETE FROM plugin_removal WHERE plugin_id = ?', [
          pluginId,
        ]);
      }
      return result;
    });
    _removed.remove(pluginId);
    return result;
  }

  /// מוחק את כל הנתונים שהתוסף אגר (KV, רשומות שפורסמו כגון אירועי לוח, לוג),
  /// בלי לגעת ברישום ההתקנה ובהרשאות שהמשתמש אישר.
  Future<void> clearPluginData(String pluginId) =>
      _enqueueTransaction(_pluginDataDeletes(pluginId));

  /// שורות הנתונים של [pluginId] בלבד — משותף למחיקת תוסף ולאיפוס נתוניו.
  @visibleForTesting
  static void deletePluginDataRows(Database db, String pluginId) {
    for (final (sql, args) in _pluginDataDeletes(pluginId)) {
      db.execute(sql, args);
    }
  }

  static List<(String, List<Object?>)> _pluginDataDeletes(String pluginId) => [
    ('DELETE FROM plugin_kv_store WHERE plugin_id = ?', [pluginId]),
    ('DELETE FROM plugin_published_record WHERE plugin_id = ?', [pluginId]),
    ('DELETE FROM plugin_runtime_log WHERE plugin_id = ?', [pluginId]),
  ];

  /// שינוי ההפעלה בלבד, ולא שמירה של רשומה שנקראה קודם: הסרה, עדכון או הצמדה
  /// שהסתיימו בינתיים נשארים. [recordTabClosure] — החלטה מפורשת של המשתמש:
  /// נרשמת ביומן הסגירות באותה טרנזקציה, וכשל ברישום מבטל גם את השינוי.
  Future<bool> updatePluginEnabled(
    String pluginId,
    bool enabled, {
    bool recordTabClosure = false,
  }) async {
    final db = await database;
    return _inSavepoint(db, 'sp_plugin_enabled', () {
      db.execute(
        'UPDATE plugin_installation SET enabled = ? WHERE plugin_id = ?',
        [enabled ? 1 : 0, pluginId],
      );
      if (db.updatedRows == 0) return false;
      if (recordTabClosure) {
        _recordTabClosure(
          db,
          pluginId,
          enabled ? PluginTabClosureKind.enable : PluginTabClosureKind.disable,
        );
      }
      return true;
    });
  }

  /// רשומות היומן שנשמרות; ישנות מהן נמחקות בכל רישום.
  static const int maxTabClosures = 500;

  static void _recordTabClosure(
    Database db,
    String pluginId,
    PluginTabClosureKind kind,
  ) {
    db.execute(
      'INSERT INTO plugin_tab_closure (plugin_id, kind) VALUES (?, ?)',
      [pluginId, kind.name],
    );
    db.execute('DELETE FROM plugin_tab_closure WHERE seq <= ?', [
      db.lastInsertRowId - maxTabClosures,
    ]);
  }

  /// יומן הסגירות, מהישנה לחדשה. קריאה סינכרונית: אפשר לקרוא אותה באותו צעד
  /// עם כתיבה אחרת, בלי שהחלטה תיכנס באמצע.
  List<PluginTabClosure> readTabClosuresSync() {
    final db = _database;
    if (db == null) return const [];
    return [
      for (final row in db.select(
        'SELECT seq, plugin_id, kind FROM plugin_tab_closure ORDER BY seq',
      ))
        if (PluginTabClosureKind.values.asNameMap()[row['kind']]
            case final kind?)
          PluginTabClosure(
            seq: row['seq'] as int,
            pluginId: row['plugin_id'] as String,
            kind: kind,
          ),
    ];
  }

  /// [readTabClosuresSync] אחרי שהמסד נפתח.
  Future<List<PluginTabClosure>> readTabClosures() async {
    await database;
    return readTabClosuresSync();
  }

  // אין עדכון של updated_at בהעדפות התצוגה: הן אינן שינוי של ההתקנה.
  Future<void> updatePluginShowInTools(
    String pluginId,
    bool showInTools,
  ) async {
    final db = await database;
    db.execute(
      'UPDATE plugin_installation SET hidden_from_tools = ? WHERE plugin_id = ?',
      [showInTools ? 0 : 1, pluginId],
    );
  }

  Future<void> updatePluginNavRailPinState(
    String pluginId,
    bool pinnedToNavRail,
  ) async {
    final db = await database;
    db.execute(
      'UPDATE plugin_installation SET pinned_to_nav_rail = ? WHERE plugin_id = ?',
      [pinnedToNavRail ? 1 : 0, pluginId],
    );
  }

  /// שומר סדר מותאם אישית של תוספים.
  ///
  /// המפתחות הם plugin_id והערכים הם מספרי סדר (קטן יותר = מוקדם יותר).
  /// העדכון עובר בתור הכתיבה עם פעולות הקיבוץ, בטרנזקציה ב-isolate.
  ///
  /// אין עדכון של `updated_at`: סדר התצוגה אינו מאפיין של ההתקנה, ועדכון כזה
  /// בונה מחדש את דף התוסף עם ה-WebView בזמן dispose ב-Windows.
  Future<void> updatePluginsUserOrder(Map<String, int> ordering) async {
    if (ordering.isEmpty) return;
    await _enqueueTransaction([
      for (final entry in ordering.entries)
        (
          'UPDATE plugin_installation SET user_order = ? WHERE plugin_id = ?',
          [entry.value, entry.key],
        ),
    ]);
  }

  /// הלוגיקה הטהורה של [updatePluginsUserOrder] על Database נתון.
  /// חשוף לבדיקות שלא צריכות לעבור דרך ה-singleton וה-FS.
  ///
  /// משתמש ב-SAVEPOINT ולא ב-`BEGIN TRANSACTION` כדי שהקריאה תעבוד גם
  /// בתוך טרנזקציה חיצונית פתוחה (SQLite לא תומך בטרנזקציות מקוננות
  /// אבל כן ב-savepoints מקוננים).
  @visibleForTesting
  static void applyUserOrderUpdates(Database db, Map<String, int> ordering) {
    if (ordering.isEmpty) return;
    const savepoint = 'sp_plugin_user_order';
    db.execute('SAVEPOINT $savepoint');
    try {
      for (final entry in ordering.entries) {
        db.execute(
          'UPDATE plugin_installation SET user_order = ? WHERE plugin_id = ?',
          [entry.value, entry.key],
        );
      }
      db.execute('RELEASE SAVEPOINT $savepoint');
    } catch (e, stackTrace) {
      // מתעדים לפני ה-ROLLBACK, שעלול להיכשל בעצמו, כדי שלא נאבד את הסיבה
      // (database locked, constraint violation, SQL syntax וכו').
      debugPrint('applyUserOrderUpdates failed: $e\n$stackTrace');
      db.execute('ROLLBACK TO SAVEPOINT $savepoint');
      db.execute('RELEASE SAVEPOINT $savepoint');
      rethrow;
    }
  }

  // --- CRUD for Permissions ---

  Future<void> setPermission(
    String pluginId,
    String permission,
    bool granted,
  ) async {
    final db = await database;
    if (_removed.containsKey(pluginId)) return;
    applyPermission(db, pluginId, permission, granted);
  }

  Future<bool> grantPromptedPermission(
    InstalledPlugin plugin,
    String permission, {
    bool Function()? isCurrent,
  }) async {
    final db = await database;
    return isCurrent?.call() != false &&
        applyPromptedPermissionGrant(db, plugin, permission);
  }

  /// תשובה מדיאלוג שחלף לא תחליף החלטה או הרשאה של התקנה אחרת.
  @visibleForTesting
  static bool applyPromptedPermissionGrant(
    Database db,
    InstalledPlugin plugin,
    String permission,
  ) {
    db.execute(
      '''
      INSERT INTO plugin_permission_grant (plugin_id, permission, granted, granted_at)
      SELECT plugin_id, ?, 1, ? FROM plugin_installation
      WHERE plugin_id = ? AND enabled = 1 AND install_path = ?
        AND installed_at = ? AND updated_at = ?
      ON CONFLICT (plugin_id, permission) DO NOTHING
      ''',
      [
        permission,
        DateTime.now().toIso8601String(),
        plugin.pluginId,
        plugin.installPath,
        plugin.installedAt.toIso8601String(),
        plugin.updatedAt.toIso8601String(),
      ],
    );
    return db.updatedRows == 1;
  }

  @visibleForTesting
  static void applyPermission(
    Database db,
    String pluginId,
    String permission,
    bool granted,
  ) {
    _inSavepoint(db, 'sp_plugin_permission', () {
      db.execute(
        'INSERT OR REPLACE INTO plugin_permission_grant (plugin_id, permission, granted, granted_at) VALUES (?, ?, ?, ?)',
        [
          pluginId,
          permission,
          granted ? 1 : 0,
          DateTime.now().toIso8601String(),
        ],
      );
      if (permission == 'navigation.write' && !granted) {
        db.execute(
          'UPDATE plugin_permission_grant SET granted = 0 '
          'WHERE plugin_id = ? AND permission = ?',
          [pluginId, pluginNewTabPagePermission],
        );
      }
    });
  }

  Future<void> clearNewTabPageRegistration(String pluginId) async {
    final db = await database;
    db.execute(
      'DELETE FROM plugin_permission_grant WHERE plugin_id = ? '
      'AND permission = ? AND granted = 1',
      [pluginId, pluginNewTabPagePermission],
    );
  }

  Future<String?> getNewTabPageOwner() async =>
      readNewTabPageOwner(await database);

  @visibleForTesting
  static String? readNewTabPageOwner(Database db) {
    final rows = db.select(
      'SELECT p.* FROM plugin_installation p '
      'JOIN plugin_permission_grant button ON button.plugin_id = p.plugin_id '
      'JOIN plugin_permission_grant nav ON nav.plugin_id = p.plugin_id '
      'WHERE p.enabled = 1 AND button.permission = ? AND button.granted = 1 '
      "AND nav.permission = 'navigation.write' AND nav.granted = 1",
      [pluginNewTabPagePermission],
    );
    for (final row in rows) {
      final plugin = InstalledPlugin.fromDbMap(row);
      if (plugin.manifest.permissions.contains('navigation.write')) {
        return plugin.pluginId;
      }
    }
    return null;
  }

  Future<bool> grantNewTabPage(
    String pluginId, {
    required bool allowPreviouslyDenied,
    required String? expectedOwner,
    required void Function() onGranted,
    bool? newTab,
  }) async {
    final db = await database;
    final granted = applyNewTabPageGrant(
      db,
      pluginId,
      allowPreviouslyDenied: allowPreviouslyDenied,
      expectedOwner: expectedOwner,
      newTab: newTab,
    );
    // אין await בין החלטת ההרשאה לבעלות הפעילה: שלילה מקבילה תנקה את שתיהן.
    if (granted) onGranted();
    return granted;
  }

  @visibleForTesting
  static bool applyNewTabPageGrant(
    Database db,
    String pluginId, {
    bool allowPreviouslyDenied = true,
    String? expectedOwner,
    bool? newTab,
  }) {
    return _inSavepoint(db, 'sp_plugin_new_tab', () {
      final eligible = db.select(
        'SELECT p.* FROM plugin_installation p '
        'JOIN plugin_permission_grant g ON g.plugin_id = p.plugin_id '
        "WHERE p.plugin_id = ? AND p.enabled = 1 "
        "AND g.permission = 'navigation.write' AND g.granted = 1",
        [pluginId],
      );
      final denied =
          !allowPreviouslyDenied &&
          db.select(
            'SELECT 1 FROM plugin_permission_grant WHERE plugin_id = ? '
            'AND permission = ? AND granted = 0',
            [pluginId, pluginNewTabPagePermission],
          ).isNotEmpty;
      if (eligible.isEmpty ||
          !InstalledPlugin.fromDbMap(
            eligible.first,
          ).manifest.permissions.contains('navigation.write') ||
          denied ||
          readNewTabPageOwner(db) != expectedOwner) {
        return false;
      }
      db.execute(
        'UPDATE plugin_permission_grant SET granted = 0 WHERE permission = ?',
        [pluginNewTabPagePermission],
      );
      final updatedAt = DateTime.now().toIso8601String();
      db.execute(
        'INSERT OR REPLACE INTO plugin_permission_grant '
        '(plugin_id, permission, granted, granted_at) VALUES (?, ?, 1, ?)',
        [pluginId, pluginNewTabPagePermission, updatedAt],
      );
      if (newTab != null) {
        db.execute(_setPluginKVSql, [
          pluginId,
          pluginNewTabPagePermission,
          pluginNewTabPagePreferenceKey,
          newTab.toString(),
          updatedAt,
        ]);
      }
      return true;
    });
  }

  Future<bool?> getPermission(String pluginId, String permission) async {
    final db = await database;
    final results = db.select(
      'SELECT granted FROM plugin_permission_grant WHERE plugin_id = ? AND permission = ?',
      [pluginId, permission],
    );
    if (results.isEmpty) return null;
    return (results.first['granted'] as int) == 1;
  }

  Future<List<PluginPermissionGrant>> getPluginPermissions(
    String pluginId,
  ) async {
    await database;
    return _readInIsolate(_selectPluginPermissions, pluginId);
  }

  static List<PluginPermissionGrant> _selectPluginPermissions(
    Database db,
    String pluginId,
  ) => db
      .select(
        'SELECT * FROM plugin_permission_grant WHERE plugin_id = ? ORDER BY permission',
        [pluginId],
      )
      .toMapList()
      .map(PluginPermissionGrant.fromDbMap)
      .toList();

  // --- CRUD for KV Store ---

  static const _setPluginKVSql =
      'INSERT OR REPLACE INTO plugin_kv_store (plugin_id, namespace, key, value_json, updated_at) VALUES (?, ?, ?, ?, ?)';

  Future<void> setPluginKV(
    String pluginId,
    String namespace,
    String key,
    String valueJson,
  ) async {
    if (_removed.containsKey(pluginId)) return;
    return _enqueueWrite(
      _setPluginKVSql,
      [pluginId, namespace, key, valueJson, DateTime.now().toIso8601String()],
    );
  }

  /// קורא ומעדכן את הרשימה באותה טרנזקציה, גם כשחלונות שונים כותבים.
  Future<void> updatePluginKVStringList(
    String pluginId,
    String namespace,
    String key,
    String item, {
    required bool include,
  }) async {
    if (_removed.containsKey(pluginId)) return;
    final updatedAt = DateTime.now().toIso8601String();
    return _enqueueTransaction([
      if (include)
        (
          "INSERT OR IGNORE INTO plugin_kv_store (plugin_id, namespace, key, value_json, updated_at) VALUES (?, ?, ?, '[]', ?)",
          [pluginId, namespace, key, updatedAt],
        ),
      (
        '''
        UPDATE plugin_kv_store SET value_json = (
          SELECT json_group_array(value) FROM (
            SELECT value FROM json_each(
              CASE WHEN json_valid(value_json) THEN
                CASE WHEN json_type(value_json) = 'array' THEN value_json END
              END
            ) WHERE type = 'text' AND value <> ?
            UNION ALL SELECT ? WHERE ?
          )
        ), updated_at = ?
        WHERE plugin_id = ? AND namespace = ? AND key = ?
        ''',
        [item, item, include ? 1 : 0, updatedAt, pluginId, namespace, key],
      ),
    ]);
  }

  /// מעליו הקריאה רצה ב-isolate: ערך גדול נקרא מהדיסק דף אחר דף ותוקע את ה-UI (#3644).
  static const int maxInlineKVReadBytes = 64 * 1024;

  Future<String?> getPluginKV(
    String pluginId,
    String namespace,
    String key,
  ) async => (await getPluginKVMany(pluginId, namespace, [key]))[key];

  /// קריאה מרוכזת של מפתחות KV בשאילתה אחת. מפתח שאינו קיים חסר מהמפה.
  /// [keys] נחתך ל-[maxKVBulkKeys] כדי לא לבנות משפט SQL ענק.
  Future<Map<String, String>> getPluginKVMany(
    String pluginId,
    String namespace,
    Iterable<String> keys,
  ) async {
    if (keys.isEmpty) return const {};
    final db = await database;
    // octet_length אינו טוען את דפי ה-overflow של הערך.
    final bytes = _selectKV(
      db,
      'octet_length(value_json)',
      pluginId,
      namespace,
      keys,
    ).fold(0, (sum, row) => sum + (row['v'] as int));
    if (bytes <= maxInlineKVReadBytes) {
      return selectKVMany(db, pluginId, namespace, keys);
    }
    return _readInIsolate(_selectKVRequest, (
      pluginId,
      namespace,
      keys.toList(),
    ));
  }

  static Map<String, String> _selectKVRequest(
    Database db,
    (String, String, List<String>) request,
  ) => selectKVMany(db, request.$1, request.$2, request.$3);

  /// קריאה בחיבור משני ב-isolate. הקורא המתין קודם ל-[database], ולכן כתיבות
  /// שקדמו לו בתור כבר נשמרו. [read] סטטית, כדי שתישלח ל-isolate.
  Future<T> _readInIsolate<A, T>(T Function(Database, A) read, A arg) async {
    // קריאה שמתחילה אחרי בקשת העברה רצה על הנתיב החדש; הניקוז מחכה רק לרצות.
    while (true) {
      final released = _storageMoveWritesReleased;
      if (released == null && _database != null) break;
      if (released != null) await released.future;
      await database;
    }
    final result = _selectInIsolate(_dbPath!, read, arg);
    final settled = _settled(result);
    _pendingReads.add(settled);
    settled.then((_) => _pendingReads.remove(settled));
    return result;
  }

  static Future<T> _selectInIsolate<A, T>(
    String path,
    T Function(Database, A) read,
    A arg,
  ) => Isolate.run(() {
    final db = openSecondaryWritableConnection(path, 'PluginDbRead');
    try {
      return read(db, arg);
    } finally {
      db.close();
    }
  }, debugName: 'PluginDbRead');

  /// הלוגיקה הטהורה של [getPluginKVMany] על Database נתון — חשוף לבדיקות.
  @visibleForTesting
  static Map<String, String> selectKVMany(
    Database db,
    String pluginId,
    String namespace,
    Iterable<String> keys,
  ) => {
    for (final row in _selectKV(db, 'value_json', pluginId, namespace, keys))
      if (row['v'] case final String value) row['key'] as String: value,
  };

  static Iterable<Row> _selectKV(
    Database db,
    String value,
    String pluginId,
    String namespace,
    Iterable<String> keys,
  ) sync* {
    final unique = keys.toSet().toList();
    // אצווה חוסמת את גודל משפט ה-SQL, אבל אף מפתח אינו נזרק: תנאי שנשען על
    // מפתח שנחתך היה מוערך false בשקט.
    for (var start = 0; start < unique.length; start += maxKVBulkKeys) {
      final batch = unique.sublist(
        start,
        (start + maxKVBulkKeys).clamp(0, unique.length),
      );
      final placeholders = List.filled(batch.length, '?').join(', ');
      yield* db.select(
        'SELECT key, $value AS v FROM plugin_kv_store '
        'WHERE plugin_id = ? AND namespace = ? AND key IN ($placeholders)',
        [pluginId, namespace, ...batch],
      );
    }
  }

  Future<void> removePluginKV(
    String pluginId,
    String namespace,
    String key,
  ) async {
    return _enqueueWrite(
      'DELETE FROM plugin_kv_store WHERE plugin_id = ? AND namespace = ? AND key = ?',
      [pluginId, namespace, key],
    );
  }

  /// כתיבות תוספים רצות ב-isolate; מה שמצטבר בזמן אצווה נכנס לאצווה הבאה.
  Future<void> _enqueueWrite(String sql, List<Object?> args) {
    if (_storageMoveWritesReleased case final released?) {
      return released.future.then((_) => _enqueueWrite(sql, args));
    }
    if (_openWriteBatch case final open?) {
      open.add((sql, args));
      return _writeTail!;
    }
    return _scheduleWrites(_openWriteBatch = [(sql, args)]);
  }

  /// פעולת מחיקה נשארת אטומית ועצמאית גם כשכתיבות אחרות ממתינות בתור.
  Future<void> _enqueueTransaction(List<(String, List<Object?>)> statements) {
    if (_storageMoveWritesReleased case final released?) {
      return released.future.then((_) => _enqueueTransaction(statements));
    }
    _openWriteBatch = null;
    return _scheduleWrites(statements);
  }

  Future<void> _scheduleWrites(List<(String, List<Object?>)> batch) {
    final tail = _writeTail = _runWriteBatch(_writeTail, batch);
    _settled(tail).then((_) {
      if (identical(_writeTail, tail)) _writeTail = null;
    });
    return tail;
  }

  Future<void> _runWriteBatch(
    Future<void>? previous,
    List<(String, List<Object?>)> batch,
  ) async {
    if (previous != null) await _settled(previous);
    if (identical(_openWriteBatch, batch)) _openWriteBatch = null;
    await _connection();
    await _writeInIsolate(_dbPath!, batch);
  }

  // static: closure בתוך מתודת מופע הייתה לוכדת את this ונכשלת בשליחה.
  static Future<void> _writeInIsolate(
    String path,
    List<(String, List<Object?>)> batch,
  ) => Isolate.run(() => _runWrites(path, batch), debugName: 'PluginDbWrite');

  static void _runWrites(String path, List<(String, List<Object?>)> batch) {
    final db = openSecondaryWritableConnection(path, 'PluginDbWrite');
    try {
      withTransaction(db, () {
        for (final (sql, args) in batch) {
          db.execute(sql, args);
        }
      });
    } finally {
      db.close();
    }
  }

  static Future<void> _settled(Future<void> future) =>
      future.then((_) {}, onError: (_) {});

  /// גם קריאות שרצות ב-isolate, כדי שלא יישאר חיבור לקובץ הישן בזמן העברה.
  Future<void> _drainWrites() async {
    while (true) {
      final pending = [
        if (_writeTail case final tail?) _settled(tail),
        ..._pendingReads,
      ];
      if (pending.isEmpty) return;
      await Future.wait(pending);
    }
  }

  Future<List<String>> listPluginKVKeys(
    String pluginId,
    String namespace,
  ) async {
    final db = await database;
    final rows = db.select(
      'SELECT key FROM plugin_kv_store WHERE plugin_id = ? AND namespace = ? ORDER BY key',
      [pluginId, namespace],
    );
    return rows.map((row) => row['key'] as String).toList();
  }

  // --- Published Records ---

  Future<void> publishRecord(
    String pluginId,
    String type,
    String scope,
    String recordKey,
    String payloadJson,
    String? expiresAt,
  ) async {
    if (_removed.containsKey(pluginId)) return;
    return _enqueueWrite(
      '''
      INSERT OR REPLACE INTO plugin_published_record 
      (plugin_id, type, scope, record_key, payload_json, version, created_at, updated_at, expires_at) 
      VALUES (?, ?, ?, ?, ?, 1, ?, ?, ?)
      ''',
      [
        pluginId,
        type,
        scope,
        recordKey,
        payloadJson,
        DateTime.now().toIso8601String(),
        DateTime.now().toIso8601String(),
        expiresAt,
      ],
    );
  }

  Future<void> unpublishRecord(
    String pluginId,
    String type,
    String scope,
    String recordKey,
  ) async {
    return _enqueueWrite(
      'DELETE FROM plugin_published_record WHERE plugin_id = ? AND type = ? AND scope = ? AND record_key = ?',
      [pluginId, type, scope, recordKey],
    );
  }

  Future<List<String>> getPublishedRecordsByType(String type) async {
    final db = await database;
    final results = db.select(
      'SELECT payload_json FROM plugin_published_record WHERE type = ?',
      [type],
    );
    return results.map((r) => r['payload_json'] as String).toList();
  }

  Future<List<PluginPublishedRecord>> getPluginPublishedRecords(
    String pluginId,
  ) async {
    final db = await database;
    final rows = db.select(
      'SELECT * FROM plugin_published_record WHERE plugin_id = ? ORDER BY type, scope, record_key',
      [pluginId],
    ).toMapList();
    return rows.map(PluginPublishedRecord.fromDbMap).toList();
  }

  /// מחזיר records מלאים כולל plugin_id, scope, record_key ו-payload_json
  Future<List<Map<String, dynamic>>> getPublishedRecordsFull(
    String type,
  ) async {
    await database;
    return _readInIsolate(_selectPublishedRecordsFull, type);
  }

  static List<Map<String, dynamic>> _selectPublishedRecordsFull(
    Database db,
    String type,
  ) {
    final results = db.select(
      'SELECT plugin_id, type, scope, record_key, payload_json FROM plugin_published_record WHERE type = ?',
      [type],
    );
    return results
        .map(
          (r) => {
            'plugin_id': r['plugin_id'] as String,
            'type': r['type'] as String,
            'scope': r['scope'] as String,
            'key': r['record_key'] as String,
            'payload_json': r['payload_json'] as String,
          },
        )
        .toList();
  }

  // --- Runtime Log ---

  Future<void> writeLog(String pluginId, String level, String message) async {
    if (_removed.containsKey(pluginId)) return;
    // לוג ריצה הוא best-effort ונקרא fire-and-forget; אם פתיחת ה-DB נכשלת
    // אסור שהכישלון יבעבע ויפיל את הקורא (או ייהפך לשגיאה אסינכרונית לא-מטופלת).
    try {
      await _enqueueWrite(
        'INSERT INTO plugin_runtime_log (plugin_id, level, message, created_at) VALUES (?, ?, ?, ?)',
        [pluginId, level, message, DateTime.now().toIso8601String()],
      );
    } catch (e) {
      debugPrint('[PluginSystemDatabase] writeLog failed: $e');
    }
  }

  // --- Backup / Restore ---

  /// האם נשמרו KV או רשומות שפורסמו, בלי לטעון את התוכן.
  Future<bool> hasPluginUserData(String pluginId) async {
    final db = await database;
    return db.select(
          'SELECT EXISTS(SELECT 1 FROM plugin_kv_store WHERE plugin_id = ?) '
          'OR EXISTS(SELECT 1 FROM plugin_published_record WHERE plugin_id = ?) AS has_data',
          [pluginId, pluginId],
        ).first['has_data'] ==
        1;
  }

  /// מייצא את הרשומות הנלוות של תוסף (הרשאות, KV, published records) לגיבוי.
  ///
  /// [pluginId] - מזהה התוסף.
  /// מחזיר מפה עם המפתחות `permissions`, `kvStore`, `publishedRecords`,
  /// שכל אחד הוא רשימת שורות גולמיות מוכנות לסריאליזציה ל-JSON.
  Future<Map<String, List<Map<String, dynamic>>>> exportPluginAuxData(
    String pluginId,
  ) async {
    await database;
    // ה-KV והרשומות יכולים להגיע לכמה MB, ופענוח המחרוזות ב-UI תוקע אותו (#6889).
    return _readInIsolate(_selectPluginAuxData, pluginId);
  }

  static Map<String, List<Map<String, dynamic>>> _selectPluginAuxData(
    Database db,
    String pluginId,
  ) {
    // שלוש השאילתות קוראות אותה תמונת מצב גם אם כתיבה מסתיימת במקביל.
    late Map<String, List<Map<String, dynamic>>> snapshot;
    withTransaction(db, () {
      final permissions = db.select(
        'SELECT permission, granted, granted_at FROM plugin_permission_grant WHERE plugin_id = ?',
        [pluginId],
      ).toMapList();
      final kvStore = db.select(
        'SELECT namespace, key, value_json, updated_at FROM plugin_kv_store WHERE plugin_id = ?',
        [pluginId],
      ).toMapList();
      final publishedRecords = db.select(
        'SELECT type, scope, record_key, payload_json, version, created_at, updated_at, expires_at FROM plugin_published_record WHERE plugin_id = ?',
        [pluginId],
      ).toMapList();
      snapshot = {
        'permissions': permissions,
        'kvStore': kvStore,
        'publishedRecords': publishedRecords,
      };
    });
    return snapshot;
  }

  /// מייבא רשומות נלוות של תוסף משחזור גיבוי.
  ///
  /// [pluginId] - מזהה התוסף.
  /// [aux] - מפה במבנה שמחזירה [exportPluginAuxData].
  /// שחזור נאמן לגיבוי: כל הרשומות הנלוות הקיימות של התוסף נמחקות תחילה,
  /// כדי שלא יישארו הרשאות/KV/published records שאינם בגיבוי (merge שקט).
  Future<void> importPluginAuxData(
    String pluginId,
    Map<String, dynamic> aux,
  ) async {
    final db = await database;
    applyPluginAuxData(db, pluginId, aux);
  }

  @visibleForTesting
  static void applyPluginAuxData(
    Database db,
    String pluginId,
    Map<String, dynamic> aux,
  ) {
    withTransaction(db, () {
      final previousOwner = readNewTabPageOwner(db);
      db.execute('DELETE FROM plugin_permission_grant WHERE plugin_id = ?', [
        pluginId,
      ]);
      db.execute('DELETE FROM plugin_kv_store WHERE plugin_id = ?', [pluginId]);
      db.execute('DELETE FROM plugin_published_record WHERE plugin_id = ?', [
        pluginId,
      ]);
      for (final row in (aux['permissions'] as List? ?? const [])) {
        final m = (row as Map).cast<String, dynamic>();
        db.execute(
          'INSERT OR REPLACE INTO plugin_permission_grant (plugin_id, permission, granted, granted_at) VALUES (?, ?, ?, ?)',
          [
            pluginId,
            m['permission'],
            m['permission'] == pluginNewTabPagePermission &&
                    previousOwner != null &&
                    previousOwner != pluginId
                ? 0
                : m['granted'],
            m['granted_at'],
          ],
        );
      }
      final eligible = db.select(
        'SELECT p.* FROM plugin_installation p '
        'JOIN plugin_permission_grant nav ON nav.plugin_id = p.plugin_id '
        "WHERE p.plugin_id = ? AND nav.permission = 'navigation.write' "
        'AND nav.granted = 1',
        [pluginId],
      );
      if (eligible.isEmpty ||
          !InstalledPlugin.fromDbMap(
            eligible.first,
          ).manifest.permissions.contains('navigation.write')) {
        db.execute(
          'UPDATE plugin_permission_grant SET granted = 0 '
          'WHERE plugin_id = ? AND permission = ?',
          [pluginId, pluginNewTabPagePermission],
        );
      }
      if (db.select(
        'SELECT 1 FROM plugin_permission_grant WHERE plugin_id = ? '
        'AND permission = ? AND granted = 1',
        [pluginId, pluginNewTabPagePermission],
      ).isNotEmpty) {
        db.execute(
          'UPDATE plugin_permission_grant SET granted = 0 '
          'WHERE permission = ? AND plugin_id != ?',
          [pluginNewTabPagePermission, pluginId],
        );
      }
      for (final row in (aux['kvStore'] as List? ?? const [])) {
        final m = (row as Map).cast<String, dynamic>();
        db.execute(
          'INSERT OR REPLACE INTO plugin_kv_store (plugin_id, namespace, key, value_json, updated_at) VALUES (?, ?, ?, ?, ?)',
          [
            pluginId,
            m['namespace'],
            m['key'],
            m['value_json'],
            m['updated_at'],
          ],
        );
      }
      for (final row in (aux['publishedRecords'] as List? ?? const [])) {
        final m = (row as Map).cast<String, dynamic>();
        db.execute(
          'INSERT OR REPLACE INTO plugin_published_record (plugin_id, type, scope, record_key, payload_json, version, created_at, updated_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            pluginId,
            m['type'],
            m['scope'],
            m['record_key'],
            m['payload_json'],
            m['version'] ?? 1,
            m['created_at'],
            m['updated_at'],
            m['expires_at'],
          ],
        );
      }
    });
  }

  /// סוגר ומאפס את חיבור ה-DB כדי לאפשר החלפת תיקיית נתונים בזמן ריצה.
  Future<void> close() async {
    if (_closingInBackground case final closing?) {
      _reopenPath = null;
      return closing;
    }
    // נעילת החיבור מוקמת רק אחרי שהכתיבות שקדמו לבקשת ההעברה נוקזו.
    while (_storageMoveReleased == null) {
      await _drainWrites();
      if (_opening case final opening?) {
        await _settled(opening);
        // משלימים את המשכי הפתיחה לפני סגירת החיבור שנמסר לקוראים.
        await Future<void>.delayed(Duration.zero);
      } else if (_writeTail == null && _pendingReads.isEmpty) {
        break;
      }
    }
    // בזמן העברה הקוראים ממתינים לשחרור, ולכן הסגירה אוספת את החיבור שנפתח.
    if (_opening case final opening?) {
      try {
        final opened = await opening;
        if (identical(_opening, opening)) _database = opened;
      } catch (error, stackTrace) {
        debugPrint(
          'Plugin database open failed during storage move: $error\n$stackTrace',
        );
      }
      if (identical(_opening, opening)) _opening = null;
    }
    final db = _database;
    _database = null;
    _installedPlugins = null;
    _reopenPath = null;
    if (db == null) {
      // קריאה שנייה מחכה לסגירה שכבר רצה, כדי שהקובץ ישוחרר כשהיא חוזרת.
      if (_closingInBackground case final closing?) await closing;
      return;
    }
    final closing = _closingInBackground = db.closeInIsolate(
      beforeClose: checkpointWalBestEffort,
    );
    try {
      await closing;
    } finally {
      if (identical(_closingInBackground, closing)) _closingInBackground = null;
    }
  }

  Future<void> lockForStorageMove(String requestId) async {
    if (_storageMoveRequestId != null && _storageMoveRequestId != requestId) {
      throw StateError('Plugin database is already locked for a storage move.');
    }
    _storageMoveRequestId = requestId;
    // חוסמים קבלה לפני ה-await; החיבור נשאר זמין לאצוות שכבר בתור.
    _storageMoveWritesReleased ??= Completer<void>();
    await _drainWrites();
    _storageMoveReleased ??= Completer<void>();
    await Future<void>.delayed(Duration.zero);
    await close();
  }

  void releaseStorageMove(String requestId) {
    if (_storageMoveRequestId != requestId) return;
    _storageMoveRequestId = null;
    final writesReleased = _storageMoveWritesReleased;
    _storageMoveWritesReleased = null;
    writesReleased?.complete();
    final released = _storageMoveReleased;
    _storageMoveReleased = null;
    if (released != null && !released.isCompleted) released.complete();
  }

  /// מאפס סינכרונית את ה-singleton עבור בדיקות קיימות.
  @visibleForTesting
  void resetForTests() {
    _openWriteBatch = null;
    _writeTail = null;
    _pendingReads.clear();
    _database?.close();
    _database = null;
    _installedPlugins = null;
    _removed.clear();
    _reopenPath = null;
    _loggedReadFailures.clear();
    _opening = null;
    _closingInBackground = null;
    _storageMoveRequestId = null;
    _storageMoveReleased = null;
    _storageMoveWritesReleased = null;
  }
}
