import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:test/test.dart';

AppReport report({String? libraryVersion}) => AppReport(
  reportId: 'library-version-report',
  type: AppReportType.bug,
  trigger: AppReportTrigger.manual,
  title: 'תקלה',
  description: 'תיאור',
  reporterEmail: 'reporter@example.com',
  appVersion: '1.0.0',
  platform: 'windows',
  libraryVersion: libraryVersion,
  createdAt: DateTime.utc(2026, 12, 17),
);

void main() {
  test('גרסת הספרייה נשלחת, מקוצצת ונשמרת בתור', () {
    final value = report(libraryVersion: '  43  ');
    expect(value.toApiPayload()['libraryVersion'], '43');
    expect(AppReport.fromJson(value.toJson()).libraryVersion, '  43  ');
    expect(value.copyWith(title: 'אחר').libraryVersion, '  43  ');
    expect(
      value.forCompatibleTransport().toApiPayload()['libraryVersion'],
      '43',
    );

    final long = report(libraryVersion: 'v' * 80).toApiPayload();
    expect(
      long['libraryVersion'],
      hasLength(AppReport.maxLibraryVersionLength),
    );
  });

  test('בלי גרסה, או ריקה, השדה לא נשלח כלל', () {
    expect(report().toApiPayload().containsKey('libraryVersion'), isFalse);
    expect(
      report(libraryVersion: ' ').toApiPayload().containsKey('libraryVersion'),
      isFalse,
    );
    expect(report().toJson().containsKey('libraryVersion'), isFalse);
  });

  test('רשומת תור ישנה, או עם ערך שאינו מחרוזת, נטענת בלי גרסה', () {
    final stored = report().toJson();
    expect(AppReport.fromJson(stored).libraryVersion, isNull);
    expect(
      AppReport.fromJson({...stored, 'libraryVersion': 43}).libraryVersion,
      isNull,
    );
  });
}
