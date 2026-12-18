import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';

// Keep encoded images, not native pictures or font files. Reuse across tabs.
final _cache = <(IconData, String, TextDirection), String>{};
const _pixels = 96;

/// The Tools launcher uses the current color scheme's primary for plugin tiles.
Future<Map<String, dynamic>> resolvePluginIcons(
  Map<String, dynamic> args, {
  required String primary,
  required TextDirection direction,
}) async {
  final raw = args['names'];
  final names = raw is String ? [raw] : raw;
  if (names is! List ||
      names.length > 64 ||
      names.any((n) => n is! String || n.isEmpty || n.length > 128)) {
    throw Exception(
      'error.invalid_params: names must be a string or up to 64 names '
      '(1–128 characters each)',
    );
  }
  final icons = <String, String?>{};
  for (final name in names.cast<String>().toSet()) {
    final icon = pluginIconFromName(name);
    if (icon == null) {
      icons[name] = null;
      continue;
    }
    final key = (icon, primary, direction);
    final cached = _cache[key];
    if (cached != null) {
      icons[name] = cached;
      continue;
    }
    try {
      final color = Color(
        0xff000000 | int.parse(primary.substring(1), radix: 16),
      );
      final url = await _render(icon, color, direction);
      if (_cache.length >= 128) _cache.remove(_cache.keys.first);
      _cache[key] = url;
      icons[name] = url;
    } catch (_) {
      // A failed glyph must not prevent other shortcuts from rendering.
      icons[name] = null;
    }
  }
  return {'icons': icons, 'color': primary, 'size': _pixels};
}

Future<String> _render(
  IconData icon,
  Color color,
  TextDirection direction,
) async {
  final side = _pixels.toDouble();
  final painter = TextPainter(
    textDirection: direction,
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        inherit: false,
        fontFamily: icon.fontFamily,
        // The app declares Fluent Light directly in its pubspec.
        package: icon.fontFamily == 'FluentSystemIcons-Light'
            ? null
            : icon.fontPackage,
        fontFamilyFallback: icon.fontFamilyFallback,
        fontSize: side,
        height: 1,
        color: color,
      ),
    ),
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  try {
    painter.layout();
    if (icon.matchTextDirection && direction == TextDirection.rtl) {
      canvas.translate(side, 0);
      canvas.scale(-1, 1);
    }
    painter.paint(
      canvas,
      Offset((side - painter.width) / 2, (side - painter.height) / 2),
    );
  } finally {
    painter.dispose();
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(_pixels, _pixels);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('PNG encoding failed');
      return 'data:image/png;base64,${base64Encode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes))}';
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
