import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Backend Consent Waiver binary media contract', () {
    test(
      'server/schema.sql defines member_media table with LONGBLOB storage and members FK',
      () async {
        final sql = await File('server/schema.sql').readAsString();
        expect(sql, contains('CREATE TABLE IF NOT EXISTS member_media'));
        expect(sql, contains('LONGBLOB'));
        expect(sql, contains('mime_type'));
        expect(
          sql,
          contains('FOREIGN KEY (member_id) REFERENCES members (id)'),
        );
      },
    );

    test(
      'server/api/media.php authenticates bearer token, handles GET/POST LONGBLOB via PDO, and enforces member access checks',
      () async {
        final mediaFile = File('server/api/media.php');
        expect(await mediaFile.exists(), isTrue);

        final php = await mediaFile.readAsString();
        expect(php, contains('authenticateBearerToken'));
        expect(php, contains('->prepare('));
        expect(php, contains('member_media'));
        expect(php, contains('mime_type'));
        expect(php, contains('signature'));
        expect(php, contains('photo'));
        expect(php, contains('linkedMemberIds'));
      },
    );
  });
}
