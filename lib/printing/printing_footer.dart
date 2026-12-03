import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

Future<pw.Font> loadOtzariaPrintFooterFont() async =>
    pw.Font.ttf(await rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'));

/// The common attribution for regular text and rasterized fixed-page printing.
pw.Widget buildOtzariaPrintFooter(
  pw.Context context, {
  double topMargin = PdfPageFormat.cm,
  double? fontSize,
  int? pageNumber,
  int? pagesCount,
}) => pw.Container(
  alignment: pw.Alignment.bottomCenter,
  margin: pw.EdgeInsets.only(top: topMargin),
  child: pw.Text(
    'עמוד ${pageNumber ?? context.pageNumber} מתוך ${pagesCount ?? context.pagesCount} - הודפס ע״י תוכנת אוצריא3',
    textDirection: pw.TextDirection.rtl,
    style: pw.Theme.of(context).defaultTextStyle
        .copyWith(color: PdfColors.grey, fontSize: fontSize),
  ),
);
