import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';

import '../models/semantic_model_catalog.dart';

const _catalogAsset = 'assets/semantic/catalog.json';

class SemanticCatalogClient {
  SemanticCatalogClient({
    http.Client Function()? clientFactory,
    this.revision = const String.fromEnvironment('OTZARIA_BUILD_COMMIT'),
    Future<String> Function()? bundledCatalog,
  }) : _clientFactory = clientFactory ?? http.Client.new,
       _bundledCatalog =
           bundledCatalog ?? (() => rootBundle.loadString(_catalogAsset));
  final http.Client Function() _clientFactory;
  final String revision;
  final Future<String> Function() _bundledCatalog;
  Future<String> bundled() => _bundledCatalog();

  Future<String> fetch() async {
    // בלי קומיט בנייה משתמשים בנכס המצורף, שגם הוא שייך בדיוק לגרסה הזאת.
    if (revision.isEmpty) return _bundledCatalog();
    if (!RegExp(r'^[0-9a-f]{12,40}$').hasMatch(revision)) {
      throw const FormatException('Invalid catalogue revision');
    }
    final client = _clientFactory();
    try {
      return await (() async {
        final response = await client.send(
          http.Request(
            'GET',
            Uri.https(
              'raw.githubusercontent.com',
              '/Otzaria/otzaria/$revision/$_catalogAsset',
            ),
          ),
        );
        if (response.statusCode != 200) {
          throw http.ClientException('Catalogue HTTP ${response.statusCode}');
        }
        final bytes = <int>[];
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > 262144) {
            throw const FormatException('Catalogue too large');
          }
          bytes.addAll(chunk);
        }
        return utf8.decode(bytes);
      })().timeout(const Duration(seconds: 10));
    } finally {
      client.close();
    }
  }
}

/// Last verified metadata and immutable descriptors needed to reopen installed sets.
/// A network failure never removes these or changes a live model directory.
class SemanticCatalogStore {
  SemanticCatalogStore(this.file, this.client);
  final File file;
  final SemanticCatalogClient client;
  SemanticModelCatalog? current;
  String? _sourceRevision;
  bool get hasCurrentSource =>
      current != null && _sourceRevision == client.revision;
  int migrationRevision = 0;
  ({DateTime modified, DateTime changed, int size})? _loadedFile;
  final Map<String, Map<String, dynamic>> _history = {};
  final Map<String, SemanticCatalogProfile> _profiles = {};

  Iterable<SemanticCatalogProfile> get profiles => _profiles.values;
  SemanticCatalogProfile? get preferred => current?.preferred;
  SemanticCatalogProfile? forFamily(String? familyId) {
    for (final profile in profiles) {
      if (profile.identity.familyId == familyId) return profile;
    }
    return null;
  }

  SemanticCatalogProfile? forFolder(String folder) {
    for (final profile in profiles) {
      if (profile.folder == folder) return profile;
    }
    return null;
  }

  Future<void> load() async {
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.notFound) return;
    final signature = (
      modified: stat.modified,
      changed: stat.changed,
      size: stat.size,
    );
    if (signature == _loadedFile) return;
    if (stat.size > 1048576) {
      throw const FormatException('Catalogue cache too large');
    }
    final json = jsonDecode(await file.readAsString());
    if (json is! Map<String, dynamic> ||
        json['catalogue'] is! String ||
        json['history'] is! List ||
        (json['history'] as List).length > 64 ||
        json['migrationRevision'] is! int ||
        (json['sourceRevision'] != null && json['sourceRevision'] is! String)) {
      throw const FormatException('Invalid catalogue cache');
    }
    final catalog = SemanticModelCatalog.parse(json['catalogue'] as String);
    final history = <String, Map<String, dynamic>>{};
    for (final raw in json['history'] as List) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Invalid catalogue history');
      }
      final profile = SemanticCatalogProfile.parse(raw);
      if (history.containsKey(profile.id)) {
        throw const FormatException('Duplicate catalogue history');
      }
      history[profile.id] = raw;
    }
    _checkHistory(catalog, history);
    if (catalog.revision < (current?.revision ?? 0)) return;
    current = catalog;
    _sourceRevision = json['sourceRevision'] as String?;
    migrationRevision = json['migrationRevision'] as int;
    _history.addAll(history);
    _index();
    _loadedFile = signature;
  }

  Future<void> refresh({String? rawJson}) async {
    final raw = rawJson ?? await client.fetch();
    final catalog = SemanticModelCatalog.parse(raw);
    await _locked(() async {
      try {
        await load();
      } on FormatException {
        // A valid trusted response can repair a corrupt cache; keep in-memory history.
      }
      final previous = hasCurrentSource ? current : null;
      if (previous != null &&
          (catalog.revision < previous.revision ||
              (catalog.revision == previous.revision &&
                  !const DeepCollectionEquality().equals(
                    jsonDecode(raw),
                    jsonDecode(previous.rawJson),
                  )))) {
        throw const FormatException('Catalogue revision rollback or reuse');
      }
      final history = Map<String, Map<String, dynamic>>.of(_history);
      _checkHistory(catalog, history);
      if (history.length > 64) {
        throw const FormatException('Catalogue history capacity exceeded');
      }
      final migration = hasCurrentSource ? migrationRevision : 0;
      await _write(catalog, history, migration);
      current = catalog;
      _sourceRevision = client.revision;
      migrationRevision = migration;
      _history
        ..clear()
        ..addAll(history);
      _index();
    });
  }

  Future<void> markMigration() async {
    await _locked(() async {
      await load();
      final catalog = current;
      if (catalog == null) return;
      await _write(catalog, _history, catalog.revision);
      migrationRevision = catalog.revision;
    });
  }

  static final Map<String, Future<void>> _writers = {};
  Future<void> _locked(Future<void> Function() action) async {
    final key = file.absolute.path;
    final previous = _writers[key] ?? Future<void>.value();
    final done = Completer<void>();
    _writers[key] = done.future;
    try {
      await previous;
      await file.parent.create(recursive: true);
      final lock = await File('${file.path}.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        await action();
      } finally {
        await lock.close();
      }
    } finally {
      done.complete();
      if (identical(_writers[key], done.future)) _writers.remove(key);
    }
  }

  void _checkHistory(
    SemanticModelCatalog catalog,
    Map<String, Map<String, dynamic>> history,
  ) {
    for (final raw
        in (jsonDecode(catalog.rawJson) as Map)['profiles'] as List) {
      final entry = raw as Map<String, dynamic>;
      final id = entry['id'] as String;
      final existing = history[id];
      if (existing != null &&
          !const DeepCollectionEquality().equals(
            _descriptor(existing),
            _descriptor(entry),
          )) {
        throw const FormatException('A catalogue profile ID is immutable');
      }
      history[id] = entry;
    }
    final families = <String>{};
    for (final raw in history.values) {
      if (!families.add(SemanticCatalogProfile.parse(raw).identity.familyId)) {
        throw const FormatException(
          'A model family needs one immutable profile',
        );
      }
    }
  }

  /// The immutable part of a profile: the model, whose files are pinned by
  /// SHA-256. Where it and its vectors are published may change.
  static Map<String, dynamic> _descriptor(Map<String, dynamic> profile) =>
      {...profile}
        ..remove('vectorReleasePrefix')
        ..remove('baseUrl');

  void _index() {
    _profiles
      ..clear()
      ..addEntries(
        _history.entries.map(
          (entry) =>
              MapEntry(entry.key, SemanticCatalogProfile.parse(entry.value)),
        ),
      );
  }

  Future<void> _write(
    SemanticModelCatalog catalog,
    Map<String, Map<String, dynamic>> history,
    int migration,
  ) async {
    final encoded = jsonEncode({
      'catalogue': catalog.rawJson,
      'history': history.values.toList(),
      'migrationRevision': migration,
      'sourceRevision': client.revision,
    });
    if (utf8.encode(encoded).length > 1048576) {
      throw const FormatException('Catalogue cache too large');
    }
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.part');
    await temporary.writeAsString(encoded, flush: true);
    await temporary.rename(file.path);
  }
}
