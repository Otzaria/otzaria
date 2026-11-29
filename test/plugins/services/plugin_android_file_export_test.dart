import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_android_file_export.dart';
import 'package:otzaria/plugins/utils/plugin_executable_files.dart';
import 'package:otzaria/utils/file/mobile_pdf_export_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/plugin_file_export');
  const service = PluginAndroidFileExport(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('מעביר נתיב העלאה ורשימת חסימה וממתין לתוצאת ספק המסמכים', () async {
    final terminal = Completer<Object?>();
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return terminal.future;
    });
    final operation = service.start(
      writeToken: 'upload-id',
      upload: File('/cache/otzaria_plugin_uploads/upload-id.part'),
      fileName: 'חידושים.docx',
    );
    var finished = false;
    operation.result.then((_) => finished = true);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    expect(calls.single.method, 'exportFile');
    expect(calls.single.arguments['sourcePath'], endsWith('upload-id.part'));
    expect(
      calls.single.arguments['blockedExtensions'],
      unorderedEquals(pluginBlockedExecutableExtensions),
    );
    terminal.complete(
      const MobilePdfExportResult(
        operationId: 'upload-id',
        status: MobilePdfExportStatus.saved,
        documentUri: 'content://provider/document/42',
        displayName: 'חידושים (2).docx',
      ).toMap(),
    );
    expect((await operation.result).displayName, 'חידושים (2).docx');
  });

  test('אישור בקשת ביטול אינו תוצאת סיום ואינו מסיים את ההעלאה', () async {
    final terminal = Completer<Object?>();
    var cancellations = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancelExport') {
        cancellations++;
        return {'operationId': 'upload-id', 'accepted': true};
      }
      return terminal.future;
    });
    final operation = service.start(
      writeToken: 'upload-id',
      upload: File('/cache/upload.part'),
      fileName: 'טקסט.txt',
    );
    var finished = false;
    operation.result.then((_) => finished = true);
    await operation.cancel();
    await operation.cancel();
    expect(cancellations, 1);
    expect(finished, isFalse);
    terminal.complete(
      const MobilePdfExportResult(
        operationId: 'upload-id',
        status: MobilePdfExportStatus.cancelled,
      ).toMap(),
    );
    expect((await operation.result).status, MobilePdfExportStatus.cancelled);
  });

  test('תשובת הצלחה בלי URI או בלי השם הסופי אינה מדווחת כהצלחה', () async {
    for (final result in [
      const MobilePdfExportResult(
        operationId: 'upload-id',
        status: MobilePdfExportStatus.saved,
        displayName: 'x.txt',
      ),
      const MobilePdfExportResult(
        operationId: 'upload-id',
        status: MobilePdfExportStatus.saved,
        documentUri: 'content://provider/42',
      ),
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => result.toMap());
      final operation = service.start(
        writeToken: 'upload-id',
        upload: File('/cache/upload.part'),
        fileName: 'x.txt',
      );
      await expectLater(operation.result, throwsFormatException);
    }
  });
}
