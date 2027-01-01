part of 'rtf_to_otzaria.dart';

extension _RtfTables on _RtfParser {
  void _endCell() {
    if (!_inBody) return;
    _flushRun();
    final index = _rowCells.length;
    final def = index < _cellDefs.length ? _cellDefs[index] : _RtfCellDef();
    _rowCells.add(_RtfCell(_trimBreaks(_paragraph.toString()), def));
    _paragraph.clear();
    _listLabel.clear();
  }

  void _endRow() {
    if (!_inBody) return;
    // האיפוס לפני היציאה המוקדמת: שורה בלי תאים (טבלה ריקה, קובץ קטוע) הייתה
    // משאירה את `_inTable` דלוק לנצח, וכל `\par` שאחריה הופך ל-`<br>` —
    // כלומר כל שאר הספר מתמזג לשורה אחת.
    _inTable = false;
    if (_rowCells.isEmpty) return;
    _tableRows.add(
      _RtfRow(
        List<_RtfCell>.of(_rowCells),
        isHeader: _rowIsHeader,
        isRtl: _rowIsRtl,
      ),
    );
    _rowCells.clear();
  }

  void _flushTable() {
    if (_tableRows.isEmpty) return;
    _output.add(_buildTableHtml(_tableRows));
    _tableRows.clear();
  }

  /// בונה את ה-HTML של הטבלה, כולל מיזוגים. המיזוג האנכי נפתר רק כאן, כי
  /// הוא דורש את כל השורות: תא `\clvmgf` בולע את תאי ה-`\clvmrg` שמתחתיו.
  String _buildTableHtml(List<_RtfRow> rows) {
    // מיזוג אופקי: תא `\clmrg` מתמזג לתא שלפניו. נפתר לכל שורה בנפרד.
    final merged = <List<_RtfCell>>[];
    for (final row in rows) {
      final cells = <_RtfCell>[];
      for (final cell in row.cells) {
        if (cell.def.horizontalMergeContinue && cells.isNotEmpty) {
          cells.last.colspan++;
          if (cell.html.isNotEmpty) {
            cells.last.html = cells.last.html.isEmpty
                ? cell.html
                : '${cells.last.html}<br>${cell.html}';
          }
          continue;
        }
        cells.add(cell);
      }
      merged.add(cells);
    }

    // מיזוג אנכי: כל תא-המשך מגדיל את ה-rowspan של התא הפתוח באותה עמדה.
    for (var r = 0; r < merged.length; r++) {
      for (var c = 0; c < merged[r].length; c++) {
        final cell = merged[r][c];
        if (!cell.def.verticalMergeContinue) continue;
        for (var up = r - 1; up >= 0; up--) {
          if (c >= merged[up].length) break;
          final above = merged[up][c];
          if (above.skipped) continue;
          above.rowspan++;
          cell.skipped = true;
          break;
        }
      }
    }

    final buffer = StringBuffer();
    for (var r = 0; r < merged.length; r++) {
      final tag = rows[r].isHeader ? 'th' : 'td';
      final cells = StringBuffer();
      for (final cell in merged[r]) {
        if (cell.skipped) continue;
        final styles = <String>[otzariaTableCellStyle];
        final background = _cellBackgroundAt(cell.def.backgroundIndex);
        if (background != null) styles.add('background-color: $background');
        final vAlign = cell.def.verticalAlign;
        if (vAlign != null) styles.add('vertical-align: $vAlign');
        final attributes = StringBuffer(' style="${styles.join('; ')}"');
        if (cell.colspan > 1) attributes.write(' colspan="${cell.colspan}"');
        if (cell.rowspan > 1) attributes.write(' rowspan="${cell.rowspan}"');
        cells.write('<$tag$attributes>${cell.html}</$tag>');
      }
      if (cells.isNotEmpty) buffer.write('<tr>$cells</tr>');
    }
    final isRtl = rows.any((row) => row.isRtl);
    return '${otzariaTableOpen(attributes: isRtl ? ' dir="rtl"' : '')}'
        '$buffer</table>';
  }
}

/// מאפייני תא כפי שהוגדרו ב-`\trowd` (לפני תוכן התא).
class _RtfCellDef {
  int? backgroundIndex;
  String? verticalAlign;
  bool horizontalMergeContinue = false;
  bool verticalMergeContinue = false;
}

class _RtfCell {
  _RtfCell(this.html, this.def);

  String html;
  final _RtfCellDef def;
  int colspan = 1;
  int rowspan = 1;

  /// תא שנבלע במיזוג אנכי ואינו נפלט בפני עצמו.
  bool skipped = false;
}

class _RtfRow {
  _RtfRow(this.cells, {required this.isHeader, required this.isRtl});

  final List<_RtfCell> cells;
  final bool isHeader;
  final bool isRtl;
}
