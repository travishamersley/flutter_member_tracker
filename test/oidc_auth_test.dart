import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/main.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/screens/member_portal_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AuthService OIDC flow', () {
    test('fetchOidcProviders returns enabled providers from oidc.php', () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/oidc.php') &&
            request.url.queryParameters['action'] == 'providers') {
          return http.Response(
            jsonEncode({
              'providers': [
                {'id': 'google', 'label': 'Google'},
                {'id': 'apple', 'label': 'Apple'},
                {'id': 'facebook', 'label': 'Facebook'},
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(httpClient: client, isWeb: false);
      await auth.init();
      await auth.setServerUrl('https://dojo.example.com/api');

      final providers = await auth.fetchOidcProviders();
      expect(providers.map((p) => p.id).toList(), ['google', 'apple', 'facebook']);
      expect(providers.map((p) => p.label).toList(), ['Google', 'Apple', 'Facebook']);
    });

    test('completeOidcLogin posts provider payload, stores bearer token and auto-linked Member account', () async {
      Map<String, dynamic>? posted;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/oidc.php') && request.method == 'POST') {
          posted = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'token': 'oidc_tok_999',
              'user': {
                'id': 'u_oidc_1',
                'username': 'parent@example.com',
                'email': 'parent@example.com',
                'displayName': 'Parent User',
                'roles': ['Member'],
                'linkedMemberIds': ['mem_parent', 'mem_child_1'],
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(httpClient: client, isWeb: false);
      await auth.init();
      await auth.setServerUrl('https://dojo.example.com/api');

      final user = await auth.completeOidcLogin(
        provider: 'google',
        code: 'auth_code_123',
        redirectUri: 'dojo://auth-callback',
      );

      expect(posted?['provider'], 'google');
      expect(posted?['code'], 'auth_code_123');
      expect(auth.bearerToken, 'oidc_tok_999');
      expect(auth.isUnlocked, isTrue);
      expect(user.isAdmin, isFalse);
      expect(user.isMember, isTrue);
      expect(user.linkedMemberIds, ['mem_parent', 'mem_child_1']);
    });

    test('AuthService on Web consumes #oidc_ticket=... from subfolder URL, exchanges ticket, unlocks session, and clears fragment', () async {
      Map<String, dynamic>? posted;
      bool fragmentCleared = false;
      final client = MockClient((request) async {
        if (request.url.toString() == 'https://yoseikan.com.au/dojo/api/oidc.php' &&
            request.method == 'POST') {
          posted = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'token': 'session_from_ticket_123',
              'user': {
                'id': 'u_ticket_1',
                'username': 'student@example.com',
                'email': 'student@example.com',
                'displayName': 'Student',
                'roles': ['Member'],
                'linkedMemberIds': ['mem_s1'],
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(
        httpClient: client,
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/#oidc_ticket=tkt_abc123'),
        onClearWebFragment: () => fragmentCleared = true,
      );
      await auth.init();

      expect(posted?['action'], 'exchange_ticket');
      expect(posted?['ticket'], 'tkt_abc123');
      expect(fragmentCleared, isTrue);
      expect(auth.isUnlocked, isTrue);
      expect(auth.bearerToken, 'session_from_ticket_123');
      expect(auth.currentUser?.linkedMemberIds, ['mem_s1']);
    });

    test('AuthService on Web surfaces #oidc_error=... from redirect and clears fragment', () async {
      bool fragmentCleared = false;
      final auth = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/#oidc_error=Access+denied'),
        onClearWebFragment: () => fragmentCleared = true,
      );
      await auth.init();

      expect(fragmentCleared, isTrue);
      expect(auth.isUnlocked, isFalse);
      expect(auth.lastError, contains('Access denied'));
    });
  });

  group('LoginScreen OIDC provider buttons', () {
    testWidgets('displays OIDC provider buttons returned by server and signs in when tapped', (tester) async {
      bool signedInCalled = false;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/oidc.php') &&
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
        if (request.url.path.endsWith('/api/oidc.php') && request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'token': 'oidc_btn_tok',
              'user': {
                'id': 'u_oidc_2',
                'username': 'google_user',
                'email': 'g@example.com',
                'displayName': 'Google User',
                'roles': ['Member'],
                'linkedMemberIds': ['mem_g1'],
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

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authService: auth,
            onSignedIn: () => signedInCalled = true,
            oidcSignInHandler: (provider) async {
              await auth.completeOidcLogin(
                provider: provider.id,
                idToken: 'mock_id_token',
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final googleBtn = find.byKey(const Key('login_oidc_button_google'));
      final appleBtn = find.byKey(const Key('login_oidc_button_apple'));
      expect(googleBtn, findsOneWidget);
      expect(appleBtn, findsOneWidget);

      await tester.tap(googleBtn);
      await tester.pumpAndSettle();

      expect(signedInCalled, isTrue);
      expect(auth.bearerToken, 'oidc_btn_tok');
    });

    testWidgets('dynamically loads OIDC provider buttons when Server URL is entered on fresh login', (tester) async {
      final client = MockClient((request) async {
        if (request.url.toString().startsWith('https://fresh.dojo.test/api/oidc.php') &&
            request.url.queryParameters['action'] == 'providers') {
          return http.Response(
            jsonEncode({
              'providers': [
                {'id': 'google', 'label': 'Google'},
                {'id': 'facebook', 'label': 'Facebook'},
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(httpClient: client, isWeb: false);
      await auth.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('login_oidc_button_google')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('login_server_url_field')),
        'https://fresh.dojo.test/api',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('login_oidc_button_google')), findsOneWidget);
      expect(find.byKey(const Key('login_oidc_button_facebook')), findsOneWidget);
    });

    testWidgets('on Web, tapping OIDC provider starts same-window redirect with subfolder callback URI instead of manual code dialog', (tester) async {
      Uri? authorizeRequestUri;
      String? navigatedUrl;

      final client = MockClient((request) async {
        if (request.url.path.endsWith('/dojo/api/oidc.php') &&
            request.url.queryParameters['action'] == 'providers') {
          return http.Response(
            jsonEncode({
              'providers': [
                {'id': 'google', 'label': 'Google'},
              ],
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/dojo/api/oidc.php') &&
            request.url.queryParameters['action'] == 'authorize') {
          authorizeRequestUri = request.url;
          return http.Response(
            jsonEncode({
              'provider': 'google',
              'state': 'signed_state',
              'authorizeUrl': 'https://accounts.google.com/o/oauth2/v2/auth?state=signed_state',
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = AuthService(
        httpClient: client,
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
        onNavigateWebUrl: (url) => navigatedUrl = url,
      );
      await auth.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('login_oidc_button_google')));
      await tester.pumpAndSettle();

      expect(authorizeRequestUri, isNotNull);
      expect(
        authorizeRequestUri!.queryParameters['redirect_uri'],
        'https://yoseikan.com.au/dojo/api/oidc.php?action=callback&provider=google',
      );
      expect(
        navigatedUrl,
        'https://accounts.google.com/o/oauth2/v2/auth?state=signed_state',
      );
      expect(find.text('Callback URL or Authorization Code'), findsNothing);
    });

    testWidgets('MainApp launch on Web with #oidc_ticket=... exchanges ticket and routes Role directly to MemberPortalScreen or DashboardScreen', (tester) async {
      Future<void> verifyLaunchForRoles(
        List<String> roles,
        Type expectedScreen,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/dojo/api/oidc.php') &&
              request.method == 'POST') {
            return http.Response(
              jsonEncode({
                'token': 'tok_role_${roles.first}',
                'user': {
                  'id': 'u_${roles.first}',
                  'username': '${roles.first.toLowerCase()}@yoseikan.com.au',
                  'email': '${roles.first.toLowerCase()}@yoseikan.com.au',
                  'displayName': roles.first,
                  'roles': roles,
                  'linkedMemberIds': const <String>[],
                },
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/dojo/api/sync.php')) {
            return http.Response(
              jsonEncode({
                'version': 2,
                'members': [],
                'transactions': [],
                'attendance': [],
                'classSessions': [],
                'gradeLevels': [],
                'studentGrades': [],
                'priceRules': [],
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        });

        final auth = AuthService(
          httpClient: client,
          isWeb: true,
          webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/#oidc_ticket=tkt_${roles.first}'),
          onClearWebFragment: () {},
        );
        final controller = ClubController(
          repository: InMemoryClubRepository(),
          authService: auth,
        );
        await controller.init();

        await tester.pumpWidget(MainApp(controller: controller));
        await tester.pumpAndSettle();

        expect(find.byType(expectedScreen), findsOneWidget);
      }

      await verifyLaunchForRoles(['Member'], MemberPortalScreen);
      await verifyLaunchForRoles(['Admin'], DashboardScreen);
    });
  });
}
