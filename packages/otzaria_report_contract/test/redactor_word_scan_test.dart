import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:test/test.dart';

void main() {
  group('AppReportRedactor (#6820)', () {
    test('שם משתמש בעברית מוחלף רק כמילה שלמה', () {
      final r = AppReportRedactor(environment: const {'USERNAME': 'משה'});
      expect(r.redactText('שלום משה, משהו ומשה'), 'שלום <user>, משהו ומשה');
      expect(r.redactText('משה׳ "משה"'), '<user>׳ "<user>"');
    });

    test('רישיות מחוץ ל-ASCII', () {
      final r = AppReportRedactor(environment: const {'USERNAME': 'Ölaf'});
      expect(r.redactText('by ölaf and ÖLAF'), 'by <user> and <user>');
      expect(r.redactText('Ölafsson'), 'Ölafsson');
    });

    test('קיפול רישיות ביוונית: סיגמה סופית ומיקרו', () {
      final greek = AppReportRedactor(
        environment: const {
          'USERPROFILE': r'C:\Users\Νίκος',
          'USERNAME': 'Νίκος',
        },
      );
      expect(greek.redactText('ΝΊΚΟΣ'), '<user>');
      expect(greek.redactText(r'C:\Users\ΝΊΚΟΣ\x'), r'%USERPROFILE%\x');
      final micro = AppReportRedactor(environment: const {'USERNAME': 'µsr'});
      expect(micro.redactText('ΜSR μsr'), '<user> <user>');
      final dotless = AppReportRedactor(environment: const {'USERNAME': 'kim'});
      expect(dotless.redactText('Kım'), 'Kım');
    });

    test('פיסוק וסימנים מחוץ ל-ASCII הם גבול מילה', () {
      final r = AppReportRedactor(environment: const {'USERNAME': 'kobi'});
      expect(r.redactText('۔Kobi ;kobi kobi℃'), '۔<user> ;<user> <user>℃');
    });

    test('גבולות Unicode וקיפולי רישיות בשמות משתמש', () {
      final r = AppReportRedactor(environment: const {'USERNAME': 'Kost'});
      expect(r.redactText('།Koſt།'), '།<user>།');
      expect(r.redactText('Koſt𐐀'), 'Koſt𐐀');
      final deseret = AppReportRedactor(
        environment: const {'USERNAME': '𐐀abc'},
      );
      expect(deseret.redactText('𐐨ABC'), '<user>');
    });

    test('כשהשם הארוך נכשל בגבול, הקצר באותו מקום נבדק', () {
      final r = AppReportRedactor(
        environment: const {'USERNAME': 'User.Name', 'USER': 'User'},
      );
      expect(r.redactText('User.Names'), '<user>.Names');
      expect(r.redactText('user.name!'), '<user>!');
    });

    test('נתיב פרופיל שאחריו המשך שם תיקייה נשאר', () {
      final r = AppReportRedactor(
        environment: const {'USERPROFILE': r'C:\Users\Moshe'},
      );
      expect(r.redactText(r'C:\Users\Moshe-old\x'), r'C:\Users\Moshe-old\x');
      expect(r.redactText(r'c:\users\MOSHE\x'), r'%USERPROFILE%\x');
    });

    test('הסתרה ברקע שומרת על אותם כללי Unicode', () async {
      final r = AppReportRedactor(environment: const {'USERNAME': 'Kost'});
      final input = '།Koſt། %USERPROFILE%';
      expect(await r.redactTextInBackground(input), '།<user>། %USERPROFILE%');
    });

    test('הדפוסים נבנים מהסביבה של רגע היצירה, גם כשנבנים ברקע', () async {
      final env = {'USERPROFILE': r'C:\Users\Moshe', 'USERNAME': 'Moshe'};
      final r = AppReportRedactor(environment: env);
      env
        ..['USERPROFILE'] = r'C:\Users\Other'
        ..['USERNAME'] = 'Other';
      const input = r'C:\Users\Moshe\a Moshe Other';
      const expected = r'%USERPROFILE%\a <user> Other';
      expect(await r.redactTextInBackground(input), expected);
      expect(r.redactText(input), expected);
    });

    test('טקסט ארוך עם הרבה מופעים חלקיים מסתיים מהר', () {
      final r = AppReportRedactor(
        environment: const {
          'USERPROFILE': r'C:\Users\Moshe',
          'USERNAME': 'Moshe',
        },
      );
      final text = r'Mosh C:\Users\Mosh MosheX ' * 20000;
      final watch = Stopwatch()..start();
      expect(r.redactText(text), text);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });
}
