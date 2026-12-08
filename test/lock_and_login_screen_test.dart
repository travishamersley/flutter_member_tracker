import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/main.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LoginScreen & LockScreen flows', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets(
      'Web landing hides Server URL, auto-expands Admin/Staff form when zero OIDC providers exist, and signs in UserAccount',
      (tester) async {
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/oidc.php')) {
            return http.Response(jsonEncode({'providers': []}), 200);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['username'] == 'admin' && body['password'] == 'password') {
            return http.Response(
              jsonEncode({
                'token': 'web_tok_99',
                'user': {
                  'id': 'user_default_admin',
                  'username': 'admin',
                  'email': 'admin@localhost',
                  'displayName': 'Default Admin',
                  'roles': ['Admin'],
                  'linkedMemberIds': [],
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'error': 'Invalid username or password.'}),
            401,
            headers: {'content-type': 'application/json'},
          );
        });

        final authService = AuthService(
          isWeb: true,
          webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
          httpClient: mockClient,
        );
        await authService.init();

        await tester.pumpWidget(
          MaterialApp(
            home: LoginScreen(authService: authService),
          ),
        );
        await tester.pumpAndSettle();

        // Branded landing hero & Server URL hidden on Web
        expect(find.text('Dojo Manager — Yoseikan Budo'), findsOneWidget);
        expect(find.byKey(const Key('login_server_url_field')), findsNothing);

        // With 0 OIDC providers configured, Staff password form is auto-expanded
        await tester.enterText(
          find.byKey(const Key('login_username_field')),
          'admin',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_field')),
          'password',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await tester.pumpAndSettle();

        expect(authService.isUnlocked, isTrue);
        expect(authService.currentUser?.username, 'admin');
        expect(authService.currentUser?.isAdmin, isTrue);
      },
    );

    testWidgets(
      'Web landing prioritizes OIDC buttons and collapses Admin/Staff password login behind toggle',
      (tester) async {
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/oidc.php') &&
              request.url.queryParameters['action'] == 'providers') {
            return http.Response(
              jsonEncode({
                'providers': [
                  {'id': 'google', 'label': 'Google'},
                  {'id': 'apple', 'label': 'Apple'},
                ],
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        });

        final authService = AuthService(
          isWeb: true,
          webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
          httpClient: mockClient,
        );
        await authService.init();

        await tester.pumpWidget(
          MaterialApp(
            home: LoginScreen(authService: authService),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('login_server_url_field')), findsNothing);
        expect(find.byKey(const Key('login_oidc_button_google')), findsOneWidget);
        expect(find.byKey(const Key('login_oidc_button_apple')), findsOneWidget);

        // Admin/Staff form starts collapsed behind toggle
        expect(find.byKey(const Key('login_username_field')), findsNothing);
        expect(find.byKey(const Key('login_password_field')), findsNothing);
        expect(find.byKey(const Key('login_staff_toggle_button')), findsOneWidget);

        await tester.tap(find.byKey(const Key('login_staff_toggle_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('login_username_field')), findsOneWidget);
        expect(find.byKey(const Key('login_password_field')), findsOneWidget);
        expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
      },
    );

    testWidgets(
      'LockScreen on native with cached UserAccount gates offline access behind biometrics',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          AuthService.serverUrlPrefsKey: 'https://dojo.example.com/api',
          AuthService.bearerTokenPrefsKey: 'offline_token_1',
          AuthService.cachedUserPrefsKey: jsonEncode({
            'id': 'user_default_admin',
            'username': 'admin',
            'email': 'admin@localhost',
            'displayName': 'Sensei Admin',
            'roles': ['Admin'],
            'linkedMemberIds': [],
          }),
        });

        bool allowBiometric = false;
        final authService = AuthService(
          isWeb: false,
          biometricAuthenticator: () async => allowBiometric,
        );
        await authService.init();

        final controller = ClubController(
          repository: InMemoryClubRepository(),
          authService: authService,
        );
        await controller.init();

        await tester.pumpWidget(
          MainApp(controller: controller),
        );
        await tester.pumpAndSettle();

        // Biometric failed initially -> stays on LockScreen
        expect(find.text('Dojo Manager Locked'), findsOneWidget);
        expect(find.textContaining('Sensei Admin'), findsOneWidget);
        expect(find.text('Dojo Dashboard'), findsNothing);

        // Now biometric succeeds when tapping Unlock
        allowBiometric = true;
        await tester.tap(find.text('Unlock'));
        await tester.pumpAndSettle();

        expect(find.text('Dojo Dashboard'), findsOneWidget);
        expect(authService.isUnlocked, isTrue);
        expect(authService.currentUser?.displayName, 'Sensei Admin');
      },
    );

    testWidgets(
      'LockScreen on native with no server URL configured unlocks directly into standalone local Admin mode',
      (tester) async {
        final authService = AuthService(
          isWeb: false,
          biometricAuthenticator: () async => true,
        );
        await authService.init();

        final controller = ClubController(
          repository: InMemoryClubRepository(),
          authService: authService,
        );
        await controller.init();

        await tester.pumpWidget(
          MainApp(controller: controller),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dojo Dashboard'), findsOneWidget);
        expect(authService.isUnlocked, isTrue);
        expect(authService.isStandaloneMode, isTrue);
        expect(authService.currentUser?.isAdmin, isTrue);
      },
    );

    testWidgets(
      'LockScreen presents LoginScreen when server URL is configured and no cached UserAccount exists, transitioning to DashboardScreen after sign-in',
      (tester) async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'token': 'fresh_token_777',
              'user': {
                'id': 'user_default_admin',
                'username': 'admin',
                'email': 'admin@localhost',
                'displayName': 'Default Admin',
                'roles': ['Admin'],
                'linkedMemberIds': [],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final authService = AuthService(isWeb: true, httpClient: mockClient);
        await authService.init();

        final controller = ClubController(
          repository: InMemoryClubRepository(),
          authService: authService,
        );
        await controller.init();

        await tester.pumpWidget(
          MainApp(controller: controller),
        );
        await tester.pumpAndSettle();

        // Shows Web Landing LoginScreen
        expect(find.text('Dojo Manager — Yoseikan Budo'), findsOneWidget);
        expect(find.text('Dojo Dashboard'), findsNothing);

        await tester.enterText(
          find.byKey(const Key('login_username_field')),
          'admin',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_field')),
          'password',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await tester.pumpAndSettle();

        expect(find.text('Dojo Dashboard'), findsOneWidget);
        expect(authService.isUnlocked, isTrue);
        expect(authService.bearerToken, 'fresh_token_777');
      },
    );

    testWidgets(
      'SettingsScreen displays current UserAccount and allows opening LoginScreen to configure Server URL and sign in',
      (tester) async {
        final authService = AuthService(
          isWeb: false,
          biometricAuthenticator: () async => true,
        );
        await authService.init();
        await authService.unlockWithBiometrics();

        final controller = ClubController(
          repository: InMemoryClubRepository(),
          authService: authService,
        );
        await controller.init();

        await tester.pumpWidget(
          MainApp(controller: controller),
        );
        await tester.pumpAndSettle();

        // Open Settings from Dashboard
        await tester.tap(find.byIcon(Icons.settings));
        await tester.pumpAndSettle();

        expect(find.text('Server & Account'), findsOneWidget);
        expect(
          find.byKey(const Key('settings_open_login_button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('settings_open_login_button')));
        await tester.pumpAndSettle();

        expect(find.text('Dojo Manager Sign In'), findsOneWidget);
      },
    );
  });
}
