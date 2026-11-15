import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Backend SQL schema & PHP sync endpoint contract', () {
    test(
      'server/schema.sql defines normalized MySQL tables for members, transactions, class_sessions, class_attendance, grade_levels, student_grades, price_rules, and club_settings with updated_at, deleted_at, and foreign keys',
      () async {
        final schemaFile = File('server/schema.sql');
        expect(await schemaFile.exists(), isTrue);

        final sql = await schemaFile.readAsString();
        for (final table in [
          'members',
          'transactions',
          'class_sessions',
          'class_attendance',
          'grade_levels',
          'student_grades',
          'price_rules',
          'club_settings',
        ]) {
          expect(
            sql,
            contains('CREATE TABLE IF NOT EXISTS $table'),
            reason: 'server/schema.sql must define table $table',
          );
        }

        expect(sql, contains('updated_at'));
        expect(sql, contains('deleted_at'));
        expect(sql, contains('FOREIGN KEY (member_id) REFERENCES members (id)'));
        expect(
          sql,
          contains('FOREIGN KEY (class_session_id) REFERENCES class_sessions (id)'),
        );
        expect(
          sql,
          contains('FOREIGN KEY (grade_id) REFERENCES grade_levels (id)'),
        );
      },
    );

    test(
      'server/api/sync.php authenticates bearer token, resolves per-record updatedAt and deletedAt conflicts via PDO prepared statements, and returns the authoritative Club Snapshot',
      () async {
        final syncFile = File('server/api/sync.php');
        expect(
          await syncFile.exists(),
          isTrue,
          reason: 'server/api/sync.php must exist',
        );

        final syncPhp = await syncFile.readAsString();
        expect(syncPhp, contains('authenticateBearerToken'));
        expect(syncPhp, contains('->prepare('));
        expect(syncPhp, contains('updatedAt'));
        expect(syncPhp, contains('deletedAt'));
        expect(syncPhp, contains('members'));
        expect(syncPhp, contains('transactions'));
        expect(syncPhp, contains('attendance'));
        expect(syncPhp, contains('classSessions'));
        expect(syncPhp, contains('gradeLevels'));
        expect(syncPhp, contains('studentGrades'));
        expect(syncPhp, contains('priceRules'));
        expect(syncPhp, contains('consentDocumentText'));
        expect(syncPhp, contains('consentDocumentUpdatedAt'));
      },
    );
  });
}
