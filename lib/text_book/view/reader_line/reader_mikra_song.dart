/// צורת שירה במקרא (שירת הים, האזינו ועוד) בקריאה הרציפה: שורות של תאים, כל
/// תא ביישור וברוחב שלו, כ«מקרא על פי המסורה». כל תא הוא פסקה רגילה של
/// הקורא, וכל קטע בו נושא את מספר שורת המסד שלו — הלחיצה, הבחירה, המפרשים
/// וההערות מזהים את השורה כמו בכל פסקה.
library;

import 'package:flutter/material.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/text_book/utils/mikra_songs.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

class ReaderMikraSong extends StatelessWidget {
  const ReaderMikraSong({
    super.key,
    required this.song,
    required this.specs,
    required this.lineContext,
    required this.onTapUrl,
    this.onMiddleClickUrl,
    this.onAnchorHover,
    this.onAnchorExit,
  });

  final MikraSong song;

  /// מפרטי השורות של הפריט (שורות השירה), לפי מספר השורה.
  final Map<int, ReaderLineSpec> specs;
  final ReaderLineContext lineContext;
  final ContinuousReadingUrlTap onTapUrl;
  final void Function(String url)? onMiddleClickUrl;
  final ContinuousReadingAnchorHover? onAnchorHover;
  final ContinuousReadingAnchorExit? onAnchorExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mikra = lineContext.mikra;
    final baseStyle = readerParagraphBaseStyle(lineContext, colorScheme);
    final gutterStyle = baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 18) * 0.62,
      height: 1.2,
      color: colorScheme.onSurface.withValues(alpha: 0.4),
    );
    final qereStyle = baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 18) * 0.7,
      height: 1.15,
      color: colorScheme.onSurface.withValues(alpha: 0.65),
    );
    final dorotStyle = mikraDorotStyle(baseStyle, colorScheme);
    _syncForPlugins();

    final rows = mikraSongRows(song, lineContext.lines);
    return Padding(
      padding: EdgeInsets.only(
        top: (baseStyle.fontSize ?? 18) * 0.35,
        bottom: (baseStyle.fontSize ?? 18) * 0.8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in rows)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: kMikraQereWidth,
                  child: _qereLabels(row, qereStyle),
                ),
                for (final cell in row)
                  Expanded(
                    flex: (cell.width * 1000).round().clamp(1, 100000),
                    child: _cell(cell, baseStyle, theme),
                  ),
                SizedBox(
                  width: kMikraGutterWidth,
                  child: mikra == null
                      ? null
                      : _verseLabel(row, mikra, gutterStyle),
                ),
                if (mikra != null && mikra.hasDorot)
                  SizedBox(
                    width: kMikraDorotFrom + kMikraDorotWidth - kMikraGutterWidth,
                    child: _dorotLabel(row, mikra, dorotStyle),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// התוספים מקבלים את השורה כולה, כמו בפסקה רגילה — לא את קטעי התאים.
  void _syncForPlugins() {
    if (!lineContext.isMainText) return;
    final book = lineContext.state.book;
    for (final spec in specs.values) {
      syncReaderSectionForPlugins(
        bookId: book.title,
        bookUid: PluginBookIdentity.uidOf(book),
        bookDbId: book.id,
        bookType: PluginBookIdentity.typeOf(book),
        bookSource: PluginBookIdentity.sourceOf(book),
        sectionIndex: spec.lineIndex,
        rawSourceHtml: spec.sourceText,
        processedHtml: TextRendererService.processText(
          spec.html,
          spec.settings,
        ),
        renderingSignature: spec.settings.sectionContentRenderingSignature,
      );
    }
  }

  Widget _cell(MikraSongCellPieces cell, TextStyle baseStyle, ThemeData theme) {
    final lines = <ContinuousReadingParagraphLine>[];
    for (final piece in cell.pieces) {
      final spec = specs[piece.line];
      if (spec == null) continue;
      final html = TextRendererService.processText(
        mikraDisplayHtml(piece.html),
        spec.settings,
      ).trim();
      if (html.isEmpty) continue;
      final dots = mikraNekudotOf(piece.html);
      lines.add(
        ContinuousReadingParagraphLine(
          lineIndex: piece.line,
          htmlText: html,
          style: AppFonts.taamimSafeStyle(baseStyle, html),
          background:
              readerLineBackgroundColor(spec.marks.background, theme) ??
              (lineContext.isMainText && spec.marks.isSelected
                  ? AppSurfaces.selectedReaderLine(theme.colorScheme)
                  : null),
          selected: spec.marks.isSelected,
          nekudot: dots.isEmpty ? null : dots,
        ),
      );
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return ContinuousReadingParagraph(
      lines: lines,
      baseStyle: baseStyle,
      linkStyle: TextStyle(
        color: AppSurfaces.readerLink(theme.colorScheme),
        decoration: TextDecoration.underline,
      ),
      anchorActiveBackground: theme.colorScheme.primaryContainer,
      headingColor: theme.colorScheme.onSurfaceVariant,
      textAlign: switch (cell.align) {
        MikraSongAlign.right => TextAlign.right,
        MikraSongAlign.center => TextAlign.center,
        MikraSongAlign.left => TextAlign.left,
      },
      onTapUrl: onTapUrl,
      onMiddleClickUrl: onMiddleClickUrl,
      onAnchorHover: onAnchorHover,
      onAnchorExit: onAnchorExit,
    );
  }

  /// הקרי של הכתיבים שבשורת השירה, זה תחת זה.
  Widget? _qereLabels(List<MikraSongCellPieces> row, TextStyle style) {
    final labels = [
      for (final cell in row)
        for (final piece in cell.pieces) ...mikraQereOf(piece.html),
    ];
    if (labels.isEmpty) return null;
    final noteStyle = style.copyWith(
      fontSize: (style.fontSize ?? 12) * 0.8,
      color: style.color?.withValues(alpha: style.color!.a * 0.75),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: kMikraGutterGap),
      child: Text.rich(
        TextSpan(
          style: style,
          children: [
            for (final (i, label) in labels.indexed) ...[
              if (i > 0) const TextSpan(text: '\n'),
              if (label.qere != null) TextSpan(text: label.qere),
              if (label.qere != null && label.note != null)
                const TextSpan(text: '\n'),
              if (label.note != null)
                TextSpan(text: label.note, style: noteStyle),
            ],
          ],
        ),
        textAlign: TextAlign.left,
      ),
    );
  }

  /// השנה לבריאת העולם של הפסוק הראשון בשורת השירה שיש לו שנה.
  Widget? _dorotLabel(
    List<MikraSongCellPieces> row,
    MikraStructure mikra,
    TextStyle style,
  ) {
    for (final cell in row) {
      for (final piece in cell.pieces) {
        if (!piece.fromStart) continue;
        final label = mikra.dorotAt(piece.line);
        if (label == null) continue;
        return Text.rich(
          mikraDorotSpan(label, style),
          textAlign: TextAlign.left,
        );
      }
    }
    return null;
  }

  /// פרק ופסוק של הפסוקים שמתחילים בשורת השירה; כמה — טווח.
  Widget? _verseLabel(
    List<MikraSongCellPieces> row,
    MikraStructure mikra,
    TextStyle style,
  ) {
    final labels = [
      for (final cell in row)
        for (final piece in cell.pieces)
          if (piece.fromStart) ?mikra.gutterLabelAt(piece.line),
    ];
    if (labels.isEmpty) return null;
    final first = labels.first;
    final last = labels.last;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: kMikraGutterGap),
      child: Text.rich(
        TextSpan(
          style: style,
          children: [
            if (first.chapter != null) ...[
              TextSpan(
                text: first.chapter,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const TextSpan(text: ':'),
            ],
            TextSpan(
              text: first.verse,
              style: const TextStyle(fontWeight: FontWeight.w300),
            ),
            if (first != last)
              TextSpan(
                text: last.chapter == null
                    ? '־${last.verse}'
                    : '־${last.chapter}:${last.verse}',
                style: const TextStyle(fontWeight: FontWeight.w300),
              ),
          ],
        ),
        textAlign: TextAlign.right,
      ),
    );
  }
}
