import 'dart:io';

import 'package:flutter/services.dart';
import 'package:otzaria/plugins/utils/plugin_executable_files.dart';
import 'package:otzaria/utils/file/mobile_pdf_export_models.dart';

/// שומר העלאה כעותק דרך בורר המסמכים של Android; ההעלאה נשארת בבעלות השרת.
class PluginAndroidFileExport {
  const PluginAndroidFileExport({
    this._channel = const MethodChannel('otzaria/plugin_file_export'),
  });

  static const instance = PluginAndroidFileExport();

  final MethodChannel _channel;

  bool get isSupported => Platform.isAndroid;

  MobilePdfExportOperation start({
    required String writeToken,
    required File upload,
    required String fileName,
  }) => _AndroidFileExportOperation(
    _channel,
    writeToken,
    upload.path,
    fileName,
  );
}

class _AndroidFileExportOperation implements MobilePdfExportOperation {
  _AndroidFileExportOperation(
    this._channel,
    this.id,
    String sourcePath,
    String fileName,
  ) {
    result = _channel
        .invokeMethod<Object?>('exportFile', {
          'version': 1,
          'operationId': id,
          'sourcePath': sourcePath,
          'fileName': fileName,
          'blockedExtensions': pluginBlockedExecutableExtensions.toList(),
        })
        .then((value) {
          final outcome = MobilePdfExportResult.fromMap(value, operationId: id);
          if (outcome.status == MobilePdfExportStatus.saved &&
              (Uri.tryParse(outcome.documentUri ?? '')?.scheme != 'content' ||
                  outcome.displayName == null)) {
            throw const FormatException(
              'Invalid Android document export result',
            );
          }
          return outcome;
        });
  }

  final MethodChannel _channel;
  Future<void>? _cancellation;

  @override
  final String id;

  @override
  bool get isCancellationRequested => _cancellation != null;

  @override
  late final Future<MobilePdfExportResult> result;

  @override
  Future<void> cancel() => _cancellation ??= _requestCancellation();

  Future<void> _requestCancellation() async {
    final value = await _channel.invokeMethod<Object?>('cancelExport', {
      'version': 1,
      'operationId': id,
    });
    if (value is! Map ||
        value['operationId'] != id ||
        value['accepted'] is! bool) {
      throw const FormatException('Invalid Android export cancellation');
    }
  }
}
