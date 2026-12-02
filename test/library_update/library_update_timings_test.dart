import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/services/library_update_timings.dart';

void main() {
  group('LibraryUpdateTimings', () {
    test('describe בלבד אינו נחשב למדידה', () {
      final timings = LibraryUpdateTimings()..describe('plan: delta');

      expect(timings.hasMeasurements, isFalse);
      expect(timings.summary(), contains('plan: delta'));
    });

    test('record מעצב שניות ודקות ומסיים בשורת total', () {
      final timings = LibraryUpdateTimings()
        ..record('fast', const Duration(milliseconds: 1234))
        ..record('slow', const Duration(minutes: 2, seconds: 5));

      final lines = timings.summary().split('\n');

      expect(timings.hasMeasurements, isTrue);
      expect(lines[0], endsWith('1.2s  fast'));
      expect(lines[1], endsWith('2m05s  slow'));
      expect(lines.last, endsWith('total'));
    });

    test('measure רושם גם כשהפעולה נכשלת ומעביר את השגיאה', () async {
      final timings = LibraryUpdateTimings();

      await expectLater(
        timings.measure<void>('boom', () async => throw StateError('x')),
        throwsStateError,
      );
      expect(await timings.measure('ok', () async => 7), 7);

      final summary = timings.summary();
      expect(summary, contains('boom'));
      expect(summary, contains('ok'));
    });
  });

  group('StageClock', () {
    test('כל שלב נסגר בכניסה לשלב הבא, ו-close בטוח לקריאה חוזרת', () {
      final timings = LibraryUpdateTimings();
      final clock = timings.stageClock('step 1 apply')
        ..enter('attach')
        ..enter('upserts')
        ..close()
        ..close();

      final summary = timings.summary();
      expect(summary, contains('step 1 apply.attach'));
      expect(summary, contains('step 1 apply.upserts'));
      expect('apply.upserts'.allMatches(summary), hasLength(1));
      clock.close();
      expect('apply.upserts'.allMatches(timings.summary()), hasLength(1));
    });

    test('close בלי שלב פתוח אינו רושם כלום', () {
      final timings = LibraryUpdateTimings();
      timings.stageClock('x').close();

      expect(timings.hasMeasurements, isFalse);
    });
  });
}
