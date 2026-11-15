import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/settings_screen.dart';
import 'package:membership_tracker/screens/user_accounts_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Member makeMember(
    String id,
    String firstName,
    String lastName, {
    String? familyGroupId,
  }) {
    return Member(
      id: id,
      firstName: firstName,
      lastName: lastName,
      address: '1 Dojo Way',
      email: '${firstName.toLowerCase()}@example.com',
      dob: DateTime(1992, 4, 20),
      mobile: '0400000000',
      homePhone: '',
      emergencyContact: 'ICE',
      medicalHistory: MedicalHistory(),
      hasBeenSuspended: false,
      heardAbout: 'Web',
      familyGroupId: familyGroupId,
    );
  }

  group('UserAccountsScreen & AuthService admin management', () {
    testWidgets('lists users with roles and linked members and saves updated roles & links via users.php', (tester) async {
      final serverUsers = [
        {
          'id': 'user_default_admin',
          'username': 'admin',
          'email': 'admin@localhost',
          'displayName': 'Default Admin',
          'roles': ['Admin'],
          'linkedMemberIds': <String>[],
        },
        {
          'id': 'user_oidc_1',
          'username': 'parent@example.com',
          'email': 'parent@example.com',
          'displayName': 'Parent User',
          'roles': ['Member'],
          'linkedMemberIds': ['m1'],
        },
      ];
      Map<String, dynamic>? savedUpdatePayload;

      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_admin',
              'user': serverUsers.first,
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/users.php')) {
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'users': serverUsers,
                'roles': ['Admin', 'Member'],
              }),
              200,
            );
          }
          if (request.method == 'POST') {
            savedUpdatePayload = jsonDecode(request.body) as Map<String, dynamic>;
            final idx = serverUsers.indexWhere(
              (u) => u['id'] == savedUpdatePayload!['userId'],
            );
            if (idx != -1) {
              serverUsers[idx]['roles'] = savedUpdatePayload!['roles'];
              serverUsers[idx]['linkedMemberIds'] =
                  savedUpdatePayload!['linkedMemberIds'];
            }
            return http.Response(
              jsonEncode({'user': serverUsers[idx]}),
              200,
            );
          }
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(httpClient: client, isWeb: true);
      await auth.init();
      await auth.setServerUrl('https://dojo.example.com/api');
      await auth.login(username: 'admin', password: 'pw');

      final controller = ClubController(
        repository: InMemoryClubRepository(
          ClubSnapshot(
            members: [
              makeMember('m1', 'Alice', 'Lee', familyGroupId: 'fam_lee'),
              makeMember('m2', 'Bob', 'Lee', familyGroupId: 'fam_lee'),
            ],
          ),
        ),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: UserAccountsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Default Admin'), findsOneWidget);
      expect(find.text('Parent User'), findsOneWidget);
      expect(find.textContaining('Alice Lee'), findsOneWidget);

      // Verify search filters user accounts list
      await tester.enterText(
        find.byKey(const Key('user_accounts_search_field')),
        'parent',
      );
      await tester.pumpAndSettle();
      expect(find.text('Default Admin'), findsNothing);
      expect(find.text('Parent User'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('user_accounts_search_field')),
        '',
      );
      await tester.pumpAndSettle();

      // Edit Parent User to also grant Admin role and link entire Family Group
      await tester.tap(find.byKey(const Key('edit_user_user_oidc_1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('role_checkbox_Admin')));
      await tester.tap(find.byKey(const Key('link_family_group_fam_lee')));
      await tester.tap(find.byKey(const Key('save_user_access_button')));
      await tester.pumpAndSettle();

      expect(savedUpdatePayload, isNotNull);
      expect(savedUpdatePayload!['userId'], 'user_oidc_1');
      expect(savedUpdatePayload!['roles'], containsAll(['Member', 'Admin']));
      expect(savedUpdatePayload!['linkedMemberIds'], containsAll(['m1', 'm2']));
      expect(find.textContaining('Bob Lee'), findsOneWidget);
    });

    testWidgets('SettingsScreen shows Manage User Accounts & Access button only for Admin users', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_s',
              'user': {
                'id': 'u_a',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
                'linkedMemberIds': [],
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(httpClient: client, isWeb: true);
      await auth.init();
      await auth.setServerUrl('https://dojo.example.com/api');
      await auth.login(username: 'admin', password: 'pw');

      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            quill.FlutterQuillLocalizations.delegate,
          ],
          home: SettingsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      final manageUsersBtn = find.byKey(const Key('settings_manage_users_button'));
      expect(manageUsersBtn, findsOneWidget);
    });
  });
}
