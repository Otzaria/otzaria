import 'dart:async';
import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/app_report/services/app_report_image_sources.dart';
import 'package:otzaria/app_report/view/widgets/app_report_image_viewer.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/services/plugin_file_drop_service.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

/// אזור צירוף צילומי מסך לדיווח: הדבקה (מכל מקום בטופס), שחרור קובץ
/// או לחיצה לבחירת קובץ, ומתחתיו התמונות שצורפו.
class AppReportImagesSection extends StatefulWidget {
  const AppReportImagesSection({
    super.key,
    required this.images,
    required this.onChanged,
    this.enabled = true,
    this.otherAttachmentBytes = 0,
    this.sources = const AppReportImageSources(),
    this.onCaptureScreenshot,
    this.onRecordGif,
  });

  final List<AppReportImage> images;
  final ValueChanged<List<AppReportImage>> onChanged;
  final bool enabled;
  final int otherAttachmentBytes;
  final AppReportImageSources sources;
  final VoidCallback? onCaptureScreenshot;
  final VoidCallback? onRecordGif;

  @override
  State<AppReportImagesSection> createState() => _AppReportImagesSectionState();
}

class _AppReportImagesSectionState extends State<AppReportImagesSection>
    with PluginFileDropZoneBinding {
  final _dropAreaKey = GlobalKey();
  PluginFileDropService get _dropService => dropService;
  bool _isHovering = false;
  bool _readingClipboard = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// מאזין להדבקה בכל הטופס, גם כשהפוקוס בשדה טקסט. לא בולע את המקש,
  /// כדי שהדבקת טקסט לשדה תמשיך לעבוד.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !widget.enabled) return false;
    if (!_isPasteShortcut(event)) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    if (!AppWindowKeys.isActiveWindow(context)) return false;
    unawaited(_paste());
    return false;
  }

  static bool _isPasteShortcut(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed) return false;
    final isV =
        event.logicalKey == LogicalKeyboardKey.keyV ||
        event.physicalKey == PhysicalKeyboardKey.keyV;
    final modifier = ShortcutHelper.usesMacModifiers
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    return (isV && modifier) ||
        (event.logicalKey == LogicalKeyboardKey.insert &&
            keyboard.isShiftPressed &&
            !keyboard.isControlPressed &&
            !keyboard.isMetaPressed);
  }

  EditableTextState? get _focusedEditor => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorStateOfType<EditableTextState>();

  Future<void> _paste({bool explicit = false}) async {
    if (_readingClipboard) return;
    _readingClipboard = true;
    final inTextField = !explicit && _focusedEditor != null;
    try {
      final images = await widget.sources.readClipboard(
        skipIfText: inTextField,
      );
      if (!mounted || !widget.enabled) return;
      _add(images);
      if (explicit && images.isEmpty) {
        UiSnack.showError(
          context.settingsText(ReportMessages.appReportNoClipboardImage),
        );
      }
    } catch (error, stackTrace) {
      debugPrint('App report clipboard read failed: $error\n$stackTrace');
      if (mounted && explicit) {
        UiSnack.showError(
          context.settingsText(ReportMessages.appReportImageReadFailed),
        );
      }
    } finally {
      _readingClipboard = false;
    }
  }

  Future<void> _pick() async {
    try {
      _add(await widget.sources.pickFiles(context: context));
    } catch (error, stackTrace) {
      debugPrint('App report image pick failed: $error\n$stackTrace');
      if (mounted) {
        UiSnack.showError(
          context.settingsText(ReportMessages.appReportImageReadFailed),
        );
      }
    }
  }

  void _add(List<AppReportImage> incoming) {
    if (incoming.isEmpty || !mounted || !widget.enabled) return;
    final merged = mergeAppReportImages(
      widget.images,
      incoming,
      otherAttachmentBytes: widget.otherAttachmentBytes,
    );
    _showRejection(merged.rejection);
    if (merged.images.length != widget.images.length) {
      widget.onChanged(merged.images);
    }
  }

  void _showRejection(AppReportImageRejection? rejection) {
    switch (rejection) {
      case AppReportImageRejection.tooLarge:
        UiSnack.showError(
          context.settingsText(
            ReportMessages.appReportImageTooLargeTemplate,
            args: {'limit': AppReportImage.maxBytes ~/ AppReportImage.megabyte},
          ),
        );
      case AppReportImageRejection.totalTooLarge:
        UiSnack.showError(
          context.settingsText(
            ReportMessages.appReportAttachmentsTooLargeTemplate,
            args: {
              'limit': AppReportImage.maxTotalBytes ~/ AppReportImage.megabyte,
            },
          ),
        );
      case AppReportImageRejection.tooMany:
        UiSnack.showError(
          context.settingsText(
            ReportMessages.appReportTooManyImagesTemplate,
            args: {'count': AppReportImage.maxCount},
          ),
        );
      case null:
        break;
    }
  }

  void _remove(int index) {
    widget.onChanged([...widget.images]..removeAt(index));
  }

  Future<void> _view(int index) async {
    final original = widget.images[index];
    final marked = await showAppReportImageViewer(
      context,
      original,
      accept: widget.enabled ? (marked) => _fitsQuota(original, marked) : null,
    );
    if (marked == null || !mounted) return;
    final current = widget.images.indexOf(original);
    if (current < 0) return;
    widget.onChanged([...widget.images]..[current] = marked);
  }

  /// PNG המסומן גדול לרוב מהמקור, ולכן נבדק שוב מול המכסות.
  bool _fitsQuota(AppReportImage original, AppReportImage marked) {
    final merged = mergeAppReportImages(
      widget.images.where((image) => image != original).toList(),
      [marked],
      otherAttachmentBytes: widget.otherAttachmentBytes,
    );
    _showRejection(merged.rejection);
    return merged.rejection == null;
  }

  static bool _hasImagePath(List<String> paths) =>
      paths.any((path) => AppReportImage.mimeTypeForPath(path) != null);

  /// האם הסמן מעל אזור השחרור. המיקום מגיע בפיקסלים פיזיים.
  bool _contains(Offset physicalPosition) {
    final box = _dropAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    if (ratio <= 0) return false;
    final local = box.globalToLocal(physicalPosition / ratio);
    return box.size.contains(local);
  }

  @override
  void onFileDragChanged() {
    final drag = _dropService.drag.value;
    final hovering =
        widget.enabled &&
        drag != null &&
        _hasImagePath(drag.paths) &&
        _contains(drag.physicalPosition);
    _dropService.setZoneAccepting(this, hovering);
    if (hovering != _isHovering) setState(() => _isHovering = hovering);
  }

  @override
  Future<void> onFileDropped(PluginFileDrag drop) async {
    if (_isHovering) setState(() => _isHovering = false);
    if (!widget.enabled || !_contains(drop.physicalPosition)) return;
    if (!_hasImagePath(drop.paths)) return;
    try {
      _add(await widget.sources.readPaths(drop.paths));
    } catch (error, stackTrace) {
      debugPrint('App report image drop failed: $error\n$stackTrace');
      if (mounted) {
        UiSnack.showError(
          context.settingsText(ReportMessages.appReportImageReadFailed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final prompt = PluginFileDropService.isSupported
        ? 'הדביקו, שחררו או הקליקו לבחירת תמונה'
        : 'הדביקו או הקליקו לבחירת תמונה';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          key: _dropAreaKey,
          color: _isHovering
              ? AppSurfaces.paneDropPreview(colorScheme)
              : colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: AppTokens.borderRadiusAll,
            side: BorderSide(
              color: _isHovering
                  ? AppSurfaces.paneDropPreviewBorder(colorScheme)
                  : colorScheme.outlineVariant,
              width: _isHovering ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('app-report-image-area'),
            onTap: widget.enabled ? _pick : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Column(
                children: [
                  Icon(
                    FluentIcons.image_add_24_regular,
                    color: widget.enabled
                        ? colorScheme.primary
                        : theme.disabledColor,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.settingsText(prompt),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (!kIsWeb && Platform.isWindows) ...[
                    const SizedBox(height: 4),
                    Text(
                      context.settingsText(
                        'אפשר להדביק באמצעות Ctrl+V, Shift+Insert או היסטוריית הלוח Win+V.',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.settingsText(
            'עד 10 MiB לקובץ, ועד 20 MiB לכלל הקבצים המצורפים יחד.',
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: AppTokens.spaceXS),
        Wrap(
          spacing: AppTokens.spaceSM,
          runSpacing: AppTokens.spaceXS,
          children: [
            ActionButton.ghost(
              key: const ValueKey('app-report-paste-image'),
              text: context.settingsText('הדבקת תמונה מהלוח'),
              icon: FluentIcons.clipboard_paste_24_regular,
              onPressed: widget.enabled ? () => _paste(explicit: true) : null,
            ),
            if (widget.onCaptureScreenshot != null)
              ActionButton.ghost(
                key: const ValueKey('app-report-capture-screenshot'),
                text: context.settingsText('צילום מסך'),
                icon: FluentIcons.screenshot_24_regular,
                onPressed: widget.enabled ? widget.onCaptureScreenshot : null,
              ),
            if (widget.onRecordGif != null)
              ActionButton.ghost(
                key: const ValueKey('app-report-record-gif'),
                text: context.settingsText('הסרטת מסך (GIF)'),
                icon: FluentIcons.record_24_regular,
                onPressed: widget.enabled ? widget.onRecordGif : null,
              ),
          ],
        ),
        if (widget.images.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < widget.images.length; i++)
                _ImageThumbnail(
                  key: ValueKey('app-report-image-$i'),
                  image: widget.images[i],
                  onOpen: () => _view(i),
                  onRemove: widget.enabled ? () => _remove(i) : null,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ImageThumbnail extends StatelessWidget {
  const _ImageThumbnail({
    super.key,
    required this.image,
    required this.onOpen,
    this.onRemove,
  });

  static const double _size = 72;

  final AppReportImage image;
  final VoidCallback onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return Tooltip(
      message: context.settingsText(
        '{name} — לחצו להגדלה',
        args: {'name': image.fileName},
      ),
      child: SizedBox.square(
        dimension: _size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: AppTokens.borderRadiusAll,
              child: Image.memory(
                image.bytes,
                fit: BoxFit.cover,
                cacheHeight: (_size * ratio).round(),
                errorBuilder: (_, _, _) => ColoredBox(
                  color: colorScheme.surfaceContainerHighest,
                  child: Icon(
                    FluentIcons.image_off_24_regular,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              shape: AppTokens.roundedShape,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('app-report-image-open'),
                onTap: onOpen,
              ),
            ),
            if (onRemove != null)
              PositionedDirectional(
                top: 2,
                end: 2,
                child: AppIconButton(
                  key: const ValueKey('app-report-image-remove'),
                  tooltip: context.settingsText('הסרת התמונה'),
                  size: AppIconButtonSize.small,
                  extent: 24,
                  fill: AppIconButtonFill.tonal,
                  onPressed: onRemove,
                  icon: const Icon(FluentIcons.dismiss_16_regular),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
