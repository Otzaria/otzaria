import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:win32/win32.dart';

/// החלקת טקסט לפי תת־הפיקסלים של המסך, כמו ClearType. ב-Flutter יש רק גווני אפור.
class DafSubpixels {
  const DafSubpixels(this.program, {this.bgr = false});

  static const shaderAsset = 'shaders/daf_subpixel_text.frag';

  final ui.FragmentProgram program;

  /// סדר תת־הפיקסלים במסך הוא כחול־ירוק־אדום.
  final bool bgr;

  @override
  bool operator ==(Object other) =>
      other is DafSubpixels &&
      identical(other.program, program) &&
      other.bgr == bgr;

  @override
  int get hashCode => Object.hash(program, bgr);

  static ui.FragmentProgram? _program;
  static Future<void>? _loading;
  static bool _failed = false;

  /// ההחלקה לפי הגדרת ClearType הנוכחית, או null כשהיא כבויה או לא זמינה.
  /// מחזיר Future רק עד שה-shader נטען בפעם הראשונה.
  static FutureOr<DafSubpixels?> read() => (debugRead ?? _read)();

  @visibleForTesting
  static FutureOr<DafSubpixels?> Function()? debugRead;

  static FutureOr<DafSubpixels?> _read() {
    if (!Platform.isWindows || _failed) return null;
    final bgr = _clearTypeIsBgr();
    if (bgr == null) return null;
    final program = _program;
    if (program != null) return DafSubpixels(program, bgr: bgr);
    return (_loading ??= _load()).then((_) => _read());
  }

  @visibleForTesting
  static Future<void> debugLoad(String asset) => _load(asset);

  static Future<void> _load([String asset = shaderAsset]) async {
    try {
      _program = await ui.FragmentProgram.fromAsset(asset);
    } catch (error) {
      _failed = true;
      debugPrint('[TalmudDaf] subpixel text unavailable: $error');
    }
  }

  // FE_FONTSMOOTHINGCLEARTYPE, FE_FONTSMOOTHINGORIENTATIONBGR.
  static const _clearType = 2, _bgrOrientation = 0;

  static bool? _clearTypeIsBgr() => using((arena) {
    final value = arena<Uint32>();
    int? read(SYSTEM_PARAMETERS_INFO_ACTION action) =>
        SystemParametersInfo(
          action,
          0,
          value,
          const SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        ).value
        ? value.value
        : null;
    if (read(SPI_GETFONTSMOOTHING) != 1 ||
        read(SPI_GETFONTSMOOTHINGTYPE) != _clearType) {
      return null;
    }
    return read(SPI_GETFONTSMOOTHINGORIENTATION) == _bgrOrientation;
  });
}
