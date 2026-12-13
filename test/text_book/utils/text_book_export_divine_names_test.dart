import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/text_book_export_utils.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

/// ייצוא ספר שלם עם מופעי השמות: המופעים עוברים ל-isolate כנתונים, וה-regex
/// של שם הוי"ה ממשיך לפעול כמו היום.
void main() {
  const content = 'בראשית\nבראשית ברא <b>אלהים</b>\nויאמר יהוה';
  // שורה 1: "אלהים" בתווים הגלויים 11..16.
  final spans =
      (DivineNameSpansBuilder()..add(1, 11, 16, DivineNameKind.elohim)).build();

  TextBookExportRequest request({
    bool substitute = true,
    bool replaceHolyNames = true,
  }) => TextBookExportRequest(
    rawContent: content,
    profile: TextDisplayProfile(
      holyName: replaceHolyNames
          ? HolyNameDisplay.kufKuf
          : HolyNameDisplay.asIs,
      divineNames: substitute
          ? DivineNamesDisplay.substitute
          : DivineNamesDisplay.asIs,
    ),
    divineNames: spans,
  );

  test(
    'ייצוא טקסט ב-isolate — המופעים מוחלפים, ושם הוי"ה דרך ה-regex',
    () async {
      final text = await compute(createTextBookTextExport, request());
      expect(text, 'בראשית\nבראשית ברא אלקים\nויאמר יקוק');
    },
  );

  test('ההגדרה כבויה — השם ככתבו; שם הוי"ה לפי הגדרתו בנפרד', () async {
    final text = await compute(
      createTextBookTextExport,
      request(substitute: false),
    );
    expect(text, 'בראשית\nבראשית ברא אלהים\nויאמר יקוק');

    final asIs = await compute(
      createTextBookTextExport,
      request(substitute: false, replaceHolyNames: false),
    );
    expect(asIs, 'בראשית\nבראשית ברא אלהים\nויאמר יהוה');
  });

  test('ייצוא Word שומר את ה-HTML, בלי סמני השמות', () {
    final lines = textBookExportLines(request(), stripHtml: false);
    expect(lines[1], 'בראשית ברא <b>אלקים</b>');
    expect(
      lines.join(),
      isNot(contains('divine-name')),
    );
  });

  test('בלי מופעים (מסד ישן) — כמו קודם', () {
    final old = TextBookExportRequest(
      rawContent: content,
      profile: const TextDisplayProfile(
        holyName: HolyNameDisplay.asIs,
        divineNames: DivineNamesDisplay.substitute,
      ),
    );
    expect(
      createTextBookTextExport(old),
      'בראשית\nבראשית ברא אלהים\nויאמר יהוה',
    );
  });

  test('צורת מקף: TXT במקף רגיל, Word עם מחבר המילים', () {
    final adnut = TextBookExportRequest(
      rawContent: 'אמר אדני',
      profile: const TextDisplayProfile(
        holyName: HolyNameDisplay.asIs,
        divineNames: DivineNamesDisplay.substitute,
      ),
      divineNames:
          (DivineNameSpansBuilder()..add(0, 4, 8, DivineNameKind.adnut))
              .build(),
    );
    expect(createTextBookTextExport(adnut), 'אמר אד-ני');
    expect(
      textBookExportLines(adnut, stripHtml: false).single,
      'אמר אד-⁠ני',
    );
  });

  test('הערות מהמסד יוצאות מהשורה: בשורה רק הסימן, ההערה בשורה משלה', () async {
    final notes = (BookNotesBuilder()..add(1, 0, '*', 'הערה <b>מודגשת</b>'))
        .build();
    final withNote = TextBookExportRequest(
      rawContent:
          'בראשית\nבראשית ברא <b>אלהים</b><sup class="footnote-marker">*</sup>'
          '\nויאמר יהוה',
      profile: const TextDisplayProfile(
        divineNames: DivineNamesDisplay.substitute,
      ),
      divineNames: spans,
      bookNotes: notes,
    );
    final text = await compute(createTextBookTextExport, withNote);
    expect(
      text,
      'בראשית\nבראשית ברא אלקים*\n* הערה מודגשת\nויאמר יקוק',
    );

    // ב-Word הממיר מקבל HTML עם הסמן והגוף המעוצב.
    final word = textBookExportLines(withNote, stripHtml: false)[1];
    expect(word, contains('<sup class="footnote-marker">*</sup>'));
    expect(word, contains('<i class="footnote">הערה <b>מודגשת</b></i>'));
  });

  test('הערה בגוף השורה (מסד ישן) — גם היא יוצאת מהשורה', () {
    final inline = TextBookExportRequest(
      rawContent:
          'וחווה<sup class="footnote-marker">1</sup>'
          '<i class="footnote">ראה בראשית</i>ביום',
      profile: const TextDisplayProfile(),
    );
    expect(createTextBookTextExport(inline), 'וחווה1ביום\n1 ראה בראשית');
  });

  test('ייצוא TXT ללא הערות שומר את עיבוד הרווחים הקיים', () {
    final request = TextBookExportRequest(
      rawContent: '  פתיחה  ואמצע  \n  \n\t<br>סיום  <br>  ',
      profile: const TextDisplayProfile(),
    );
    expect(createTextBookTextExport(request), 'פתיחה  ואמצע\n\nסיום');
  });

  test('גוף הערה עם נטוי מקונן יוצא בשלמותו מהשורה ב-TXT', () {
    final request = TextBookExportRequest(
      rawContent:
          'לפני<sup class="footnote-marker">1</sup>'
          '<i class="footnote">גוף <i>נטוי</i> המשך הגוף</i>אחרי',
      profile: const TextDisplayProfile(),
    );
    expect(
      createTextBookTextExport(request),
      'לפני1אחרי\n1 גוף נטוי המשך הגוף',
    );
  });
}
