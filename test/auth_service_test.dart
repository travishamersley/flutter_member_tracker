import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AuthService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'serverUrl resolves subfolder-relative API on Flutter Web and empty string on native, and persists configured URL',
      () async {
        final webAuth = AuthService(isWeb: true);
        await webAuth.init();
        expect(webAuth.serverUrl, 'api');
        expect(webAuth.hasServerUrl, isTrue);

        final subfolderWebAuth = AuthService(
          isWeb: true,
          webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
        );
        await subfolderWebAuth.init();
        expect(subfolderWebAuth.serverUrl, 'https://yoseikan.com.au/dojo/api');
        expect(
          subfolderWebAuth.buildEndpointUri('sync.php').toString(),
          'https://yoseikan.com.au/dojo/api/sync.php',
        );

        final noTrailingSlashWebAuth = AuthService(
          isWeb: true,
          webBaseUri: Uri.parse('https://yoseikan.com.au/dojo'),
        );
        await noTrailingSlashWebAuth.init();
        expect(
          noTrailingSlashWebAuth.serverUrl,
          'https://yoseikan.com.au/dojo/api',
        );

        final rootWebAuth = AuthService(
          isWeb: true,
          webBaseUri: Uri.parse('https://yoseikan.com.au/'),
        );
        await rootWebAuth.init();
        expect(rootWebAuth.serverUrl, 'https://yoseikan.com.au/api');

        final nativeAuth = AuthService(isWeb: false);
        await nativeAuth.init();
        expect(nativeAuth.serverUrl, '');
        expect(nativeAuth.hasServerUrl, isFalse);

        await nativeAuth.setServerUrl('https://dojo.example.com/api/');
        expect(nativeAuth.serverUrl, 'https://dojo.example.com/api');
        expect(nativeAuth.hasServerUrl, isTrue);

        final reloadedNative = AuthService(isWeb: false);
        await reloadedNative.init();
        expect(reloadedNative.serverUrl, 'https://dojo.example.com/api');
      },
    );

    test(
      'login authenticates against auth.php, persists bearerToken and UserAccount with assigned Roles, and unlocks session',
      () async {
        Uri? requestedUri;
        Map<String, dynamic>? requestBody;

        final mockClient = MockClient((request) async {
          requestedUri = request.url;
          requestBody = jsonDecode(request.body) as Map<String, dynamic>;
          if (requestBody!['username'] == 'admin' &&
              requestBody!['password'] == 'password') {
            return http.Response(
              jsonEncode({
                'token': 'bearer_tok_12345',
                'user': {
                  'id': 'user_default_admin',
                  'username': 'admin',
                  'email': 'admin@localhost',
                  'displayName': 'Default Admin',
                  'roles': ['Admin', 'Member'],
                  'linkedMemberIds': ['m1'],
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

        final authService = AuthService(isWeb: false, httpClient: mockClient);
        await authService.init();

        await expectLater(
          () => authService.login(
            username: 'admin',
            password: 'wrong',
            serverUrl: 'https://dojo.example.com/api',
          ),
          throwsA(isA<AuthException>()),
        );
        expect(authService.currentUser, isNull);
        expect(authService.isUnlocked, isFalse);

        final user = await authService.login(
          username: 'admin',
          password: 'password',
          serverUrl: 'https://dojo.example.com/api',
        );

        expect(
          requestedUri.toString(),
          'https://dojo.example.com/api/auth.php',
        );
        expect(user.id, 'user_default_admin');
        expect(user.username, 'admin');
        expect(user.displayName, 'Default Admin');
        expect(user.roles, [Role.admin, Role.member]);
        expect(user.isAdmin, isTrue);
        expect(user.isMember, isTrue);
        expect(user.hasRole(Role.admin), isTrue);
        expect(user.linkedMemberIds, ['m1']);

        expect(authService.bearerToken, 'bearer_tok_12345');
        expect(authService.currentUser?.id, 'user_default_admin');
        expect(authService.isUnlocked, isTrue);
      },
    );

    test(
      'native subsequent launch restores cached UserAccount and Roles in locked state and gates offline access behind biometrics',
      () async {
        SharedPreferences.setMockInitialValues({
          AuthService.serverUrlPrefsKey: 'https://dojo.example.com/api',
          AuthService.bearerTokenPrefsKey: 'cached_token_abc',
          AuthService.cachedUserPrefsKey: jsonEncode({
            'id': 'user_default_admin',
            'username': 'admin',
            'email': 'admin@localhost',
            'displayName': 'Default Admin',
            'roles': ['Admin'],
            'linkedMemberIds': [],
          }),
        });

        bool biometricShouldPass = false;
        int biometricCalls = 0;

        // Offline client that would fail if any network call were attempted
        final offlineClient = MockClient((_) async {
          throw Exception('Offline - no network available');
        });

        final authService = AuthService(
          isWeb: false,
          httpClient: offlineClient,
          biometricAuthenticator: () async {
            biometricCalls++;
            return biometricShouldPass;
          },
        );
        await authService.init();

        // Cached user & roles are loaded, but session starts locked on native
        expect(authService.currentUser, isNotNull);
        expect(authService.currentUser!.username, 'admin');
        expect(authService.currentUser!.roles, [Role.admin]);
        expect(authService.bearerToken, 'cached_token_abc');
        expect(authService.isUnlocked, isFalse);

        // Failed biometric attempt keeps session locked
        final firstAttempt = await authService.unlockWithBiometrics();
        expect(firstAttempt, isFalse);
        expect(biometricCalls, 1);
        expect(authService.isUnlocked, isFalse);

        // Successful biometric attempt unlocks session offline
        biometricShouldPass = true;
        final secondAttempt = await authService.unlockWithBiometrics();
        expect(secondAttempt, isTrue);
        expect(biometricCalls, 2);
        expect(authService.isUnlocked, isTrue);
        expect(authService.currentUser!.isAdmin, isTrue);
      },
    );

    test(
      'native install with no server URL configured supports unlocking directly into standalone local Admin mode, and logout resets state',
      () async {
        final authService = AuthService(
          isWeb: false,
          biometricAuthenticator: () async => true,
        );
        await authService.init();

        expect(authService.hasServerUrl, isFalse);
        expect(authService.currentUser, isNull);
        expect(authService.isUnlocked, isFalse);

        final unlocked = await authService.unlockWithBiometrics();
        expect(unlocked, isTrue);
        expect(authService.isUnlocked, isTrue);
        expect(authService.isStandaloneMode, isTrue);
        expect(authService.currentUser, isNotNull);
        expect(authService.currentUser!.isAdmin, isTrue);
        expect(authService.currentUser!.roles, [Role.admin]);

        await authService.logout();
        expect(authService.isUnlocked, isFalse);
        expect(authService.isStandaloneMode, isFalse);
        expect(authService.currentUser, isNull);
        expect(authService.bearerToken, isNull);
      },
    );
  });
}

