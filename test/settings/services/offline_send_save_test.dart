import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/services/offline_send_save.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../reports/reporting_test_pump.dart' show pumpUntilReport;

/// בוחר תיקייה בלבד: שמירה דרך בייטים בזיכרון תיכשל כאן.
class _FolderPicker extends FilePickerPlatform with MockPlatformInterfaceMixin {
  _FolderPicker(this.path);

  final String? path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => path;
}

void main() {
  late Directory directory;
  late File script;
  late FilePickerPlatform previousPicker;

  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));
  setUp(() {
    directory = Directory.systemTemp.createTempSync('offline-save-');
    script = File(p.join(directory.path, 'work', 'otzaria_send_reports.sh'))
      ..createSync(recursive: true)
      ..writeAsStringSync('גוף הסקריפט');
    previousPicker = FilePickerPlatform.instance;
    DialogOwner.mainWindowHwnd = 1;
  });
  tearDown(() {
    FilePickerPlatform.instance = previousPicker;
    DialogOwner.resetForTest();
    directory.deleteSync(recursive: true);
  });

  for (final cancelled in [false, true]) {
    testWidgets(
      'קובץ גדול מועתק ליעד בלי לעבור בזיכרון (ביטול: $cancelled)',
      (tester) async {
        final target = Directory(p.join(directory.path, 'target'))
          ..createSync();
        FilePickerPlatform.instance = _FolderPicker(
          cancelled ? null : target.path,
        );
        late BuildContext origin;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  origin = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        bool? saved;
        final save = saveOfflineSendScript(
          origin,
          script,
          maxInMemoryBytes: 0,
        ).then((value) => saved = value);
        if (!cancelled) {
          await pumpUntilReport(
            tester,
            () => find.byType(InputDialog).evaluate().isNotEmpty,
            reason: 'The file name must be confirmed.',
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.tap(find.text('שמור'));
        }
        await pumpUntilReport(
          tester,
          () => saved != null,
          reason: 'Saving must finish.',
        );
        await save;
        expect(saved, !cancelled);
        final files = target.listSync().whereType<File>().toList();
        expect(files, hasLength(cancelled ? 0 : 1));
        if (!cancelled) {
          expect(files.single.readAsStringSync(), 'גוף הסקריפט');
          expect(p.basename(files.single.path), 'otzaria_send_reports.sh');
        }
        expect(script.existsSync(), isTrue);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
      },
      skip: !Platform.isWindows && !Platform.isLinux,
    );
  }
}
