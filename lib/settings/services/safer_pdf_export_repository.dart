import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';
import 'package:otzaria/utils/file/atomic_file_publication.dart';
import 'package:path/path.dart' as p;

class SaferPdfExportDenied implements Exception {
  const SaferPdfExportDenied();
}

class SaferPdfExportAuthorization {
  final String _passwordHash;

  const SaferPdfExportAuthorization._(this._passwordHash);
}

class SaferPdfExportFolder {
  final String id;
  final String path;
  final String _marker;

  const SaferPdfExportFolder._(this.id, this.path, this._marker);

  String get markerPath => p.join(path, '.otzaria-pdf-export-$id');

  Map<String, String> toJson() => {
    'id': id,
    'path': path,
    'marker': _marker,
  };

  static SaferPdfExportFolder? _parse(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final path = value['path'];
    final marker = value['marker'];
    if (id is! String ||
        path is! String ||
        marker is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(marker) ||
        !p.isAbsolute(path) ||
        p.normalize(path) != path) {
      return null;
    }
    return SaferPdfExportFolder._(id, path, marker);
  }

  bool _sameApproval(SaferPdfExportFolder other) =>
      id == other.id && path == other.path && _marker == other._marker;
}

/// הרשאה מקומית לתיקיות PDF; האישור קשור לסיסמה ולהתקן שאושר.
class SaferPdfExportRepository {
  final SettingsWrapper _settings;

  SaferPdfExportRepository({SettingsWrapper? settings})
    : _settings = settings ?? SettingsWrapper();

  String get _passwordHash => _settings.getValue<String>(
    SettingsRepository.keyProtectedModePasswordHash,
    defaultValue: '',
  );

  bool get isProtectedModeEnabled => _settings.getValue<bool>(
    SettingsRepository.keyProtectedModeEnabled,
    defaultValue: false,
  );

  List<SaferPdfExportFolder> get folders {
    final raw = _settings.getValue<String>(
      SettingsRepository.keyProtectedModePdfExportFolders,
      defaultValue: '',
    );
    if (raw.isEmpty || _passwordHash.isEmpty) return const [];
    try {
      final json = jsonDecode(raw);
      if (json is! Map ||
          json['version'] != 1 ||
          json['passwordHash'] != _passwordHash ||
          json['folders'] is! List) {
        return const [];
      }
      final result = <SaferPdfExportFolder>[];
      final ids = <String>{};
      final paths = <String>{};
      for (final value in json['folders'] as List) {
        final folder = SaferPdfExportFolder._parse(value);
        if (folder == null ||
            !ids.add(folder.id) ||
            !paths.add(folder.path)) {
          return const [];
        }
        result.add(folder);
      }
      return List.unmodifiable(result);
    } on FormatException {
      return const [];
    }
  }

  bool get usesApprovedFolders => isProtectedModeEnabled && folders.isNotEmpty;

  SaferPdfExportAuthorization? authorize(String password) {
    if (!SettingsRepository(settings: _settings)
        .verifyProtectedModePassword(password)) {
      return null;
    }
    return SaferPdfExportAuthorization._(_passwordHash);
  }

  void _requireAuthorization(SaferPdfExportAuthorization authorization) {
    if (_passwordHash.isEmpty ||
        authorization._passwordHash != _passwordHash) {
      throw const SaferPdfExportDenied();
    }
  }

  Future<SaferPdfExportFolder> addFolder(
    String selectedPath,
    SaferPdfExportAuthorization authorization,
  ) async {
    _requireAuthorization(authorization);
    if (!p.isAbsolute(selectedPath)) throw const SaferPdfExportDenied();
    final path = p.normalize(
      await Directory(selectedPath).resolveSymbolicLinks(),
    );
    final folder = SaferPdfExportFolder._(_nonce(), path, _nonce());
    final marker = await File(folder.markerPath).create(exclusive: true);
    var saved = false;
    try {
      await marker.writeAsString(folder._marker, flush: true);
      _requireAuthorization(authorization);
      await _save([
        ...folders.where((existing) => existing.path != path),
        folder,
      ], authorization);
      saved = true;
      return folder;
    } finally {
      if (!saved) {
        try {
          await marker.delete();
        } on FileSystemException {
          // A disconnected drive may no longer expose the approval marker.
        }
      }
    }
  }

  Future<void> removeFolder(
    String id,
    SaferPdfExportAuthorization authorization,
  ) async {
    _requireAuthorization(authorization);
    final current = folders;
    SaferPdfExportFolder? removed;
    for (final folder in current) {
      if (folder.id == id) removed = folder;
    }
    await _save(
      current.where((folder) => folder.id != id).toList(),
      authorization,
    );
    if (removed == null) return;
    try {
      if (await _hasMarker(removed)) {
        await File(removed.markerPath).delete();
      }
    } on FileSystemException {
      // Revocation is already saved, including when the drive is disconnected.
    }
  }

  Future<void> _save(
    List<SaferPdfExportFolder> value,
    SaferPdfExportAuthorization authorization,
  ) async {
    _requireAuthorization(authorization);
    await _settings.setValue(
      SettingsRepository.keyProtectedModePdfExportFolders,
      jsonEncode({
        'version': 1,
        'passwordHash': authorization._passwordHash,
        'folders': value.map((folder) => folder.toJson()).toList(),
      }),
    );
  }

  Future<List<SaferPdfExportFolder>> availableFolders() async {
    final available = <SaferPdfExportFolder>[];
    for (final folder in folders) {
      if (await _hasMarker(folder)) available.add(folder);
    }
    return available;
  }

  Future<bool> _hasMarker(SaferPdfExportFolder folder) async {
    try {
      final canonical = p.normalize(
        await Directory(folder.path).resolveSymbolicLinks(),
      );
      if (canonical != folder.path) return false;
      final marker = File(folder.markerPath);
      if (await FileSystemEntity.type(marker.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await marker.length() != folder._marker.length) {
        return false;
      }
      return await marker.readAsString() == folder._marker;
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  void _requireApproval(SaferPdfExportFolder folder) {
    if (!isProtectedModeEnabled ||
        !folders.any((current) => current._sameApproval(folder))) {
      throw const SaferPdfExportDenied();
    }
  }

  Future<void> validateDestination(
    SaferPdfExportFolder folder,
    String destination,
  ) async {
    _requireApproval(folder);
    if (!p.isAbsolute(destination) ||
        p.normalize(destination) != destination ||
        p.dirname(destination) != folder.path ||
        !_isPdfName(p.basename(destination)) ||
        !await _hasMarker(folder)) {
      throw const SaferPdfExportDenied();
    }
    _requireApproval(folder);
  }

  static bool _isPdfName(String name) =>
      name.endsWith('.pdf') &&
      name.length > 4 &&
      !RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]').hasMatch(name) &&
      !RegExp(
        r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
        caseSensitive: false,
      ).hasMatch(name);

  Future<DesktopSaveTarget> nextTarget(
    SaferPdfExportFolder folder,
    String bookTitle,
  ) async {
    var stem = bookTitle
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]'), '_')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    stem = String.fromCharCodes(stem.runes.take(60));
    if (stem.isEmpty || stem == '.' || stem == '..') stem = 'output';
    if (RegExp(
      r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
      caseSensitive: false,
    ).hasMatch(stem)) {
      stem = '_$stem';
    }
    for (var index = 0; index < 1000; index++) {
      final suffix = index == 0 ? '' : ' ($index)';
      final path = p.join(folder.path, '$stem$suffix.pdf');
      await validateDestination(folder, path);
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return DesktopSaveTarget(path: path);
      }
    }
    throw const SaferPdfExportDenied();
  }

  Future<String?> publish({
    required SaferPdfExportFolder folder,
    required String bookTitle,
    required Future<void> Function(String stagingPath) producer,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() ?? false) return null;
    final target = await nextTarget(folder, bookTitle);
    final saved = await publishFileAtomically(
      target: target,
      producer: producer,
      isCancelled: isCancelled,
      validateTarget: (path) => validateDestination(folder, path),
    );
    return saved ? target.path : null;
  }

  static String _nonce() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
