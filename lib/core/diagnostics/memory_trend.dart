import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/core/diagnostics/memory_info.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';

/// משאבי התהליך שמעבר ל-commit: מטמון התמונות, ב-Windows גם handles
/// ואובייקטי GDI/USER. שדה שלא ניתן לקרוא חסר; לעולם לא זורק.
Map<String, int> processResources() {
  final info = <String, int>{};
  try {
    final cache = PaintingBinding.instance.imageCache;
    info['imageCacheMb'] = cache.currentSizeBytes >> 20;
    info['imageCacheCount'] = cache.currentSize;
    info['liveImages'] = cache.liveImageCount;
  } catch (_) {}
  if (Platform.isWindows) {
    try {
      info.addAll(_windowsHandles());
    } catch (_) {}
  }
  return info;
}

typedef _HandleCountNative = Int32 Function(IntPtr, Pointer<Uint32>);
typedef _HandleCount = int Function(int, Pointer<Uint32>);
typedef _GuiResourcesNative = Uint32 Function(IntPtr, Uint32);
typedef _GuiResources = int Function(int, int);

final _handleCount = DynamicLibrary.open(
  'kernel32.dll',
).lookupFunction<_HandleCountNative, _HandleCount>('GetProcessHandleCount');
final _guiResources = DynamicLibrary.open(
  'user32.dll',
).lookupFunction<_GuiResourcesNative, _GuiResources>('GetGuiResources');

Map<String, int> _windowsHandles() {
  const currentProcess = -1; // ה-pseudo-handle של GetCurrentProcess.
  const gdiObjects = 0;
  const userObjects = 1;
  final out = <String, int>{};
  final count = calloc<Uint32>();
  try {
    if (_handleCount(currentProcess, count) != 0) out['handles'] = count.value;
  } finally {
    calloc.free(count);
  }
  out['gdiObjects'] = _guiResources(currentProcess, gdiObjects);
  out['userObjects'] = _guiResources(currentProcess, userObjects);
  return out;
}

/// זיכרון התהליך לאורך ההפעלה, לצד מספר הלשוניות והתוספים החיים: commit
/// שעולה כשהם קבועים מצביע על דליפה, ולא על עומס.
class MemoryTrend {
  MemoryTrend({
    Map<String, Object?> Function()? sample,
    this.interval = const Duration(minutes: 15),
    this.capacity = 48,
  }) : _sample = sample ?? _defaultSample;

  static final MemoryTrend instance = MemoryTrend();

  final Map<String, Object?> Function() _sample;
  final Duration interval;
  final int capacity;

  final Stopwatch _uptime = Stopwatch();
  final Queue<Map<String, Object?>> _recent = Queue();
  Map<String, Object?>? _first;
  Timer? _timer;

  /// פעם אחת לתהליך, אחרי חשיפת החלון. הדגימה הראשונה רק אחרי [interval]:
  /// בחשיפה הספרייה והתוספים עוד נטענים, ובסיס מוקדם נראה כמו דליפה.
  void start() {
    if (_timer != null) return;
    _uptime.start();
    _timer = Timer.periodic(interval, (_) => record());
  }

  @visibleForTesting
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// הדגימה הראשונה נשמרת תמיד, כבסיס להשוואה כשהחלון המתגלגל מלא.
  @visibleForTesting
  void record() {
    final Map<String, Object?> sample;
    try {
      sample = {'min': _uptime.elapsed.inMinutes, ..._sample()};
    } catch (error) {
      debugPrint('MemoryTrend: sample failed: $error');
      return;
    }
    if (_first == null) {
      _first = sample;
      return;
    }
    _recent.addLast(sample);
    while (_recent.length > capacity) {
      _recent.removeFirst();
    }
  }

  /// ריק עד הדגימה הראשונה.
  Map<String, Object?> toJson() => {
    if (_first != null) ...{
      'intervalMin': interval.inMinutes,
      'first': _first,
      'recent': _recent.toList(),
    },
  };

  static Map<String, Object?> _defaultSample() {
    final memory = memoryInfo();
    final context =
        DeveloperDiagnostics.instance.contextProvider?.call() ?? const {};
    final plugins = PluginRuntimeDispatcher.instance
        .describeForegroundResources();
    return {
      'commitMb': ?memory['processCommitMb'],
      'rssMb': ?memory['processRssMb'],
      'availableRamMb': ?memory['availableRamMb'],
      'tabs': ?context['tabs'],
      'livePlugins': ?plugins['live'],
      ...processResources(),
    };
  }
}
