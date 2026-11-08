import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Backend SQL schema & PHP auth endpoint contract', () {
    test(
      'server/schema.sql defines users, roles, user_roles, and user_sessions seeded with Admin/Member roles and Default Admin User Account',
      () async {
        final schemaFile = File('server/schema.sql');
        expect(await schemaFile.exists(), isTrue, reason: 'server/schema.sql must exist');

        final sql = await schemaFile.readAsString();
        expect(sql, contains('CREATE TABLE IF NOT EXISTS users'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS roles'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS user_roles'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS user_sessions'));

        // Seeded roles: Admin and Member
        expect(sql, contains("'Admin'"));
        expect(sql, contains("'Member'"));

        // Seeded Default Admin User Account and role link
        expect(sql, contains('user_default_admin'));
        expect(sql, contains('INSERT INTO user_roles'));
      },
    );

    test(
      'server/config.example.php and server/api/auth.php authenticate credentials via PDO prepared statements and password_verify',
      () async {
        final configFile = File('server/config.example.php');
        expect(await configFile.exists(), isTrue, reason: 'server/config.example.php must exist');

        final authFile = File('server/api/auth.php');
        expect(await authFile.exists(), isTrue, reason: 'server/api/auth.php must exist');

        final authPhp = await authFile.readAsString();
        expect(authPhp, contains('->prepare('));
        expect(authPhp, contains('password_verify('));
        expect(authPhp, contains('user_sessions'));
        expect(authPhp, contains('user_roles'));
        expect(authPhp, contains("'token'"));
        expect(authPhp, contains("'roles'"));
      },
    );
  });
}
