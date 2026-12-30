import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';

/// מדמה בורר בבעלות חלון גם כשהבדיקה אינה יוצרת חלון מערכת.
/// ב-macOS הבורר נוצר לכל חלון ועוקף את [picker], ולכן מדומה הערוץ שלו:
/// [savedPath] הוא הנתיב שהמשתמש "בחר"; בלעדיו השמירה מתבטלת.
void captureFileSaves(
  FilePickerPlatform picker,
  void Function(Uint8List bytes) onSave, {
  void Function(String fileName)? onFileName,
  String Function(String fileName)? savedPath,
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
      final fileName = call.arguments['fileName'] as String;
      onFileName?.call(fileName);
      return savedPath?.call(fileName);
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}
