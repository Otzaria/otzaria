import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';

/// מדמה בורר בבעלות חלון גם כשהבדיקה אינה יוצרת חלון מערכת.
void captureFileSaves(
  FilePickerPlatform picker,
  void Function(Uint8List bytes) onSave, {
  void Function(String fileName)? onFileName,
}) {
  final previous = FilePickerPlatform.instance;
  FilePickerPlatform.instance = picker;
  addTearDown(() => FilePickerPlatform.instance = previous);
  if (Platform.isWindows) {
    final previousOwner = DialogOwner.hwnd();
    DialogOwner.mainWindowHwnd = 101;
    addTearDown(() => DialogOwner.mainWindowHwnd = previousOwner);
  }
  if (!Platform.isMacOS) return;
  const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'save') {
      onSave(Uint8List.fromList((call.arguments['bytes'] as List).cast<int>()));
      onFileName?.call(call.arguments['fileName'] as String);
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}
