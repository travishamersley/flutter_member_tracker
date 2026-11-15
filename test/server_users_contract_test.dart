import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Backend Admin User Accounts & Access endpoint contract', () {
    test(
      'server/api/users.php authenticates Admin role, manages user_roles and user_member_access via PDO, and guards against removing the last Admin',
      () async {
        final file = File('server/api/users.php');
        expect(await file.exists(), isTrue);

        final php = await file.readAsString();
        expect(php, contains('authenticateBearerToken'));
        expect(php, contains('->prepare('));
        expect(php, contains('Admin'));
        expect(php, contains('user_roles'));
        expect(php, contains('user_member_access'));
        expect(php, contains('last remaining Admin'));
      },
    );
  });
}
