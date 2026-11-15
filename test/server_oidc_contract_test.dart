import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Backend OIDC & user_member_access SQL/PHP contract', () {
    test(
      'server/schema.sql defines user_member_access join table linking users and members',
      () async {
        final sql = await File('server/schema.sql').readAsString();
        expect(sql, contains('CREATE TABLE IF NOT EXISTS user_member_access'));
        expect(sql, contains('FOREIGN KEY (user_id) REFERENCES users (id)'));
        expect(sql, contains('FOREIGN KEY (member_id) REFERENCES members (id)'));
      },
    );

    test(
      'server/api/oidc.php verifies provider tokens, assigns Member role, and auto-links Member and Family Group records by email',
      () async {
        final oidcFile = File('server/api/oidc.php');
        expect(await oidcFile.exists(), isTrue);

        final php = await oidcFile.readAsString();
        expect(php, contains('->prepare('));
        expect(php, contains('oidc_provider'));
        expect(php, contains('oidc_subject'));
        expect(php, contains('role_member'));
        expect(php, contains('family_group_id'));
        expect(php, contains('user_member_access'));
        expect(php, contains('issueSessionToken'));
      },
    );

    test(
      'server/api/sync.php scopes non-admin Member sync to linkedMemberIds and links self-registered members',
      () async {
        final syncPhp = await File('server/api/sync.php').readAsString();
        expect(syncPhp, contains('linkedMemberIds'));
        expect(syncPhp, contains('user_member_access'));
      },
    );
  });
}
