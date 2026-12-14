import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';

/// מצב מסך מלא של חלון אחד. נשמר במפתח ההגדרות ששחזור החלון בעלייה
/// (window_persistence) קורא.
class WindowFullscreenCubit extends Cubit<bool> {
  WindowFullscreenCubit({
    bool? initial,
    Future<void> Function(bool value)? persist,
  }) : _persist = persist ?? SettingsRepository().updateIsFullscreen,
       super(initial ?? _restoredFullscreen());

  /// מסך מלא משוחזר בעלייה רק בדסקטופ, שבו window_persistence גם מחיל אותו
  /// על החלון (applyPendingFullscreen). בנייד שום דבר לא מחיל בעלייה את מצב
  /// ה-System UI, ושחזור היה פורס ממשק מסך מלא עם שורות המערכת גלויות אחרי
  /// שהתהליך נהרג ברקע (#7042).
  static bool _restoredFullscreen() {
    final isDesktop =
        !kIsWeb &&
        switch (defaultTargetPlatform) {
          TargetPlatform.windows ||
          TargetPlatform.linux ||
          TargetPlatform.macOS => true,
          _ => false,
        };
    return isDesktop &&
        SettingsWrapper().getValue<bool>(
          SettingsRepository.keyIsFullscreen,
          defaultValue: false,
        );
  }

  final Future<void> Function(bool value) _persist;

  /// מסנכרן מצב נייטיבי מקומי בלי לשנות את הגדרת השחזור של החלון הראשי.
  void syncFromWindow(bool value) {
    if (value != state) emit(value);
  }

  /// מעדכן את המצב ושומר אותו; ערך זהה לנוכחי אינו פולט ואינו כותב.
  Future<void> set(bool value) async {
    if (value == state) return;
    emit(value);
    await _persist(value);
  }
}
