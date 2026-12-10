import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:path/path.dart' as p;

/// מזהה פעולה של תוסף, משותף למופעיו ונפרד מתוספים ומפעולות אחרים.
String pluginFilePickerPurpose(String pluginId, String operation) =>
    'plugin:${Uri.encodeComponent(pluginId)}:$operation';

/// תיקיית פתיחה לפי פעולה, בלי לשתף נתיב בין פעולות או פרופילי הגדרות.
class FilePickerDirectoryHistory {
  static bool get _enabled =>
      Settings.isInitialized &&
      (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// קידומת של מצב מקומי לבוררים, מחוץ לגיבוי הנייד.
  static const keyPrefix = 'filePickerDirectory:';

  static String _key(String purpose) =>
      '$keyPrefix${Uri.encodeComponent(purpose)}';

  static Future<String?> read(String purpose) async {
    if (!_enabled) return null;
    try {
      return await _existingDirectory(Settings.getValue<String>(_key(purpose)));
    } catch (error) {
      debugPrint('Could not read file picker directory preference: $error');
      return null;
    }
  }

  static Future<void> remember(String purpose, String? directory) async {
    if (!_enabled || directory == null || !p.isAbsolute(directory)) return;
    try {
      // אימות הקיום בקריאה כדי שבחירות מכמה חלונות ייכתבו לפי סדר קבלתן.
      await Settings.setValue(_key(purpose), directory);
    } catch (error) {
      // הזיכרון הוא נוחות; כשל בכתיבתו לא מבטל בחירה או שמירה שהצליחו.
      debugPrint('Could not save file picker directory preference: $error');
    }
  }

  static Future<String?> _existingDirectory(String? path) async {
    if (path == null || path.isEmpty || !p.isAbsolute(path)) return null;
    try {
      return await Directory(path).exists() ? path : null;
    } on FileSystemException {
      // תיקייה שנמחקה או אינה זמינה לא תימסר ל-setFolder של הבורר.
      return null;
    }
  }
}

/// מעביר את אפשרויות הבורר המקוריות; שומר תיקייה רק לאחר השלמת הפעולה.
class DirectoryRememberingFilePicker extends FilePickerPlatform {
  DirectoryRememberingFilePicker({
    required this._delegate,
    required this.purpose,
    required this.initialDirectory,
  });

  final FilePickerPlatform _delegate;
  final String purpose;
  final String? initialDirectory;
  String? _selectedDirectory;

  Future<void> rememberSelection() =>
      FilePickerDirectoryHistory.remember(purpose, _selectedDirectory);

  void _selectedFile(String? path) {
    if (path != null && path.isNotEmpty && p.isAbsolute(path)) {
      _selectedDirectory = p.dirname(path);
    }
  }

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final result = await _delegate.pickFile(
      dialogTitle: dialogTitle,
      initialDirectory: this.initialDirectory ?? initialDirectory,
      type: type,
      allowedExtensions: allowedExtensions,
      onFileLoading: onFileLoading,
      compressionQuality: compressionQuality,
      androidOptions: androidOptions,
      darwinOptions: darwinOptions,
      windowsOptions: windowsOptions,
      linuxOptions: linuxOptions,
      webOptions: webOptions,
    );
    _selectedFile(result?.path);
    return result;
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final result = await _delegate.pickFiles(
      dialogTitle: dialogTitle,
      initialDirectory: this.initialDirectory ?? initialDirectory,
      type: type,
      allowedExtensions: allowedExtensions,
      onFileLoading: onFileLoading,
      compressionQuality: compressionQuality,
      androidOptions: androidOptions,
      darwinOptions: darwinOptions,
      windowsOptions: windowsOptions,
      linuxOptions: linuxOptions,
      webOptions: webOptions,
    );
    _selectedFile(
      result.map((file) => file.path).whereType<String>().firstOrNull,
    );
    return result;
  }

  @override
  Future<List<String>> pickFileAndDirectoryPaths({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
  }) async {
    final result = await _delegate.pickFileAndDirectoryPaths(
      dialogTitle: dialogTitle,
      initialDirectory: this.initialDirectory ?? initialDirectory,
      type: type,
      allowedExtensions: allowedExtensions,
    );
    final path = result.firstOrNull;
    if (path != null && p.isAbsolute(path)) {
      try {
        _selectedDirectory = await Directory(path).exists()
            ? path
            : p.dirname(path);
      } on FileSystemException {
        // בחירה תקפה נשארת תקפה גם אם התיקייה כבר אינה נגישה לזיכרון.
      }
    }
    return result;
  }

  @override
  Future<Uri?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final result = await _delegate.pickDirectory(
      dialogTitle: dialogTitle,
      initialDirectory: this.initialDirectory ?? initialDirectory,
      androidOptions: androidOptions,
      windowsOptions: windowsOptions,
      linuxOptions: linuxOptions,
      webOptions: webOptions,
    );
    if (result?.scheme == 'file') _selectedDirectory = result!.toFilePath();
    return result;
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final result = await _delegate.getDirectoryPath(
      dialogTitle: dialogTitle,
      initialDirectory: this.initialDirectory ?? initialDirectory,
      androidOptions: androidOptions,
      windowsOptions: windowsOptions,
      linuxOptions: linuxOptions,
      webOptions: webOptions,
    );
    _selectedDirectory = result;
    return result;
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final result = await _delegate.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
      dialogTitle: dialogTitle,
      initialDirectory: this.initialDirectory ?? initialDirectory,
      allowedExtensions: allowedExtensions,
      onFileSaving: onFileSaving,
      darwinOptions: darwinOptions,
      windowsOptions: windowsOptions,
      linuxOptions: linuxOptions,
      webOptions: webOptions,
    );
    if (result?.scheme == 'file') _selectedFile(result!.toFilePath());
    return result;
  }

  @override
  Future<void> clearTemporaryFiles() => _delegate.clearTemporaryFiles();

  @override
  Future<void> skipEntitlementsChecks() => _delegate.skipEntitlementsChecks();
}
