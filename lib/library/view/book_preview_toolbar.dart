part of 'book_preview_panel.dart';

class _PreviewToolbar extends StatelessWidget {
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onOpen;
  final VoidCallback? onClose;
  final bool compact;

  /// הרוחב שנשאר לסרגל עד קצה התצוגה; מעבר לו הכפתורים יורדים לשורה נוספת.
  final double maxWidth;

  /// החלפת פורמט התצוגה של מסכת בבלי (טקסט/PDF); null = אין בחירה כזו.
  final VoidCallback? onToggleFormat;
  final bool showingPdf;

  const _PreviewToolbar({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onOpen,
    this.onClose,
    this.compact = false,
    required this.maxWidth,
    this.onToggleFormat,
    this.showingPdf = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // כשאין לסרגל מקום בשורה אחת (חלונית צרה) הכפתורים יורדים לשורה נוספת,
    // ולא נחתכים מחוץ לתצוגה (issue #6080).
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth < 0 ? 0 : maxWidth),
      child: Material(
        color: cs.surfaceContainerHigh,
        shape: AppTokens.roundedShape,
        elevation: AppTokens.elevation1,
        shadowColor: AppShadows.color(cs),
        child: Wrap(
          children: [
            SquareIconButton.toolbar(
              slim: compact,
              tooltip: 'הגדל טקסט',
              icon: FluentIcons.zoom_in_24_regular,
              onPressed: onZoomIn,
            ),
            SquareIconButton.toolbar(
              slim: compact,
              tooltip: 'הקטן טקסט',
              icon: FluentIcons.zoom_out_24_regular,
              onPressed: onZoomOut,
            ),
            if (onToggleFormat != null)
              SquareIconButton.toolbar(
                slim: compact,
                tooltip: showingPdf ? 'הצג כטקסט' : 'הצג כ-PDF',
                icon: showingPdf
                    ? OtzariaIcons.book_alef_24_regular
                    : OtzariaIcons.book_pdf_24_regular,
                onPressed: onToggleFormat,
              ),
            SquareIconButton.toolbar(
              slim: compact,
              tooltip: 'פתח בעיון (או לחץ פעמיים על הספר)',
              icon: FluentIcons.open_24_regular,
              onPressed: onOpen,
            ),
            if (onClose != null) _PreviewCloseButton(onClose: onClose!),
          ],
        ),
      ),
    );
  }
}

class _PreviewCloseButton extends StatelessWidget {
  const _PreviewCloseButton({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => SquareIconButton.toolbar(
    tooltip: context.settingsText('סגור תצוגה מקדימה'),
    icon: FluentIcons.dismiss_24_regular,
    onPressed: onClose,
  );
}
