import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// ההעדפה נשמרת בנפרד מהמצב שנבחר אוטומטית לריצת האינדוקס.
enum IndexingResourceMode {
  automatic,
  economy,
  normal;

  static IndexingResourceMode fromStorage(String? value) => switch (value) {
    'economy' => economy,
    'normal' => normal,
    _ => automatic,
  };

  /// הבחירה השמורה. בלי הגדרות מאותחלות (בדיקות) — [automatic].
  static IndexingResourceMode readStored() => fromStorage(
    Settings.isInitialized
        ? Settings.getValue<String>(SettingsRepository.keyIndexingResourceMode)
        : null,
  );
}

enum IndexingResourceReason {
  explicitEconomy,
  explicitNormal,
  mobile,
  lowCpu,
  unknownRam,
  lowRam,
  lowAvailableRam,
  normal,
}

class IndexingResourcePolicy {
  const IndexingResourcePolicy({
    required this.cpuCount,
    required this.mobile,
    this.totalRamMb,
    this.availableRamMb,
  });

  final int cpuCount;
  final bool mobile;
  final int? totalRamMb;
  final int? availableRamMb;

  IndexingResourceReason reason(IndexingResourceMode mode) => switch (mode) {
    IndexingResourceMode.economy => IndexingResourceReason.explicitEconomy,
    IndexingResourceMode.normal => IndexingResourceReason.explicitNormal,
    IndexingResourceMode.automatic when mobile => IndexingResourceReason.mobile,
    IndexingResourceMode.automatic when cpuCount <= 4 =>
      IndexingResourceReason.lowCpu,
    IndexingResourceMode.automatic when totalRamMb == null =>
      IndexingResourceReason.unknownRam,
    IndexingResourceMode.automatic when totalRamMb! <= 4096 =>
      IndexingResourceReason.lowRam,
    IndexingResourceMode.automatic
        when availableRamMb != null && availableRamMb! < 1024 =>
      IndexingResourceReason.lowAvailableRam,
    IndexingResourceMode.automatic => IndexingResourceReason.normal,
  };

  bool useEconomy(IndexingResourceMode mode) => switch (reason(mode)) {
    IndexingResourceReason.explicitNormal ||
    IndexingResourceReason.normal => false,
    _ => true,
  };

  static IndexingResourcePolicy conservative() => IndexingResourcePolicy(
    cpuCount: Platform.numberOfProcessors,
    mobile: Platform.isAndroid || Platform.isIOS,
  );
}
