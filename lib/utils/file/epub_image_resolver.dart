import 'dart:convert';

import 'package:otzaria/utils/file/embedded_media.dart';
import 'package:otzaria/utils/file/epub_package.dart';

const _imageMediaTypes = {
  'image/jpeg': 'image/jpeg',
  'image/png': 'image/png',
  'image/gif': 'image/gif',
  'image/svg+xml': 'image/svg+xml',
  'image/webp': 'image/webp',
  'image/bmp': 'image/bmp',
};

class _EpubImageResource {
  final String path;
  final String mediaType;
  final bool isCover;

  const _EpubImageResource(this.path, this.mediaType, this.isCover);
}

/// פותר תמונות רק כשהן מופיעות בתוכן ושומר תקציב מצטבר. במצב ללא הטמעה
/// מוחזר URI ריק, כדי שמבנה שורות התוכן יישאר זהה למסלול התצוגה.
class EpubImageResolver {
  final EpubArchiveFiles files;
  final bool embedImages;
  final int maxTotalBytes;
  final Map<String, _EpubImageResource> _resources = {};
  final Map<String, String?> _resolved = {};
  final Set<String> _requested = {};
  int _embeddedBodyBytes = 0;

  EpubImageResolver(
    this.files,
    Map<String, EpubManifestItem> manifest, {
    required String? coverPath,
    required this.embedImages,
    required this.maxTotalBytes,
  }) {
    final coverPathLower = coverPath?.toLowerCase();
    for (final item in manifest.values) {
      final mediaType =
          _imageMediaTypes[item.mediaType] ?? imageMimeForPath(item.path);
      if (mediaType == null) continue;
      final pathLower = item.path.toLowerCase();
      _resources[pathLower] ??= _EpubImageResource(
        item.path,
        mediaType,
        pathLower == coverPathLower,
      );
    }
  }

  bool wasRequested(String path) => _requested.contains(path.toLowerCase());

  String? resolve(String path) {
    final pathLower = path.toLowerCase();
    _requested.add(pathLower);
    if (_resolved.containsKey(pathLower)) return _resolved[pathLower];

    final resource = _resources[pathLower];
    if (resource == null) return _resolved[pathLower] = null;
    final maxBytes = resource.isCover
        ? EmbeddedMediaLimits.maxCoverBytes
        : EmbeddedMediaLimits.maxImageBytes;
    final size = files.size(resource.path);
    if (size == null || size > maxBytes) {
      return _resolved[pathLower] = null;
    }
    if (!resource.isCover) {
      if (_embeddedBodyBytes + size > maxTotalBytes) {
        return _resolved[pathLower] = null;
      }
      _embeddedBodyBytes += size;
    }
    if (!embedImages) return _resolved[pathLower] = '';

    final bytes = files.read(resource.path);
    if (bytes == null) return _resolved[pathLower] = null;
    return _resolved[pathLower] =
        'data:${resource.mediaType};base64,${base64Encode(bytes)}';
  }
}
