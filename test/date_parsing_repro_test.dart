import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/models.dart';

void main() {
  group('Date Parsing & Validation', () {
    test('Transaction parses ISO8601 correctly', () {
      final row = ['1', 'm1', '10.0', '2023-01-01T12:00:00.000', 'Payment'];
      final t = Transaction.fromRow(row);
      expect(t.date.year, 2023);
      expect(t.date.month, 1);
      expect(t.date.day, 1);
    });

    test('Transaction parses DD/MM/YYYY correctly', () {
      final row = ['2', 'm1', '20.0', '31/01/2023', 'Payment'];
      final t = Transaction.fromRow(row);

      expect(t.date.year, 2023);
      expect(t.date.month, 1);
      expect(t.date.day, 31);
    });

    test('ClassSession parses DD/MM/YYYY with time', () {
      final row = ['s1', 'Class 1', '31/01/2023 10:30:00', 'false'];
      final s = ClassSession.fromRow(row);

      expect(s.dateTime.year, 2023);
      expect(s.dateTime.month, 1);
      expect(s.dateTime.day, 31);
      expect(s.dateTime.hour, 10);
      expect(s.dateTime.minute, 30);
    });

    test('Invalid required dates throw FormatException instead of defaulting to DateTime.now()', () {
      expect(
        () => Transaction.fromRow(['3', 'm1', '15.0', 'not-a-date', 'Payment']),
        throwsFormatException,
      );
      expect(
        () => ClassSession.fromRow(['s2', 'Class', '32/13/2023', 'false']),
        throwsFormatException,
      );
      expect(
        () => Member.fromRow(['m1', 'Jane', 'Doe', 'Addr', 'a@b.c', '', '0400']),
        throwsFormatException,
      );
    });
  });
}
