import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/screens/lock_screen.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/screens/member_portal_screen.dart';
import 'package:membership_tracker/screens/mfa_verification_screen.dart';
import 'package:membership_tracker/screens/settings_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
import 'package:membership_tracker/services/supabase_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAuthBackend implements AuthBackend {
  AuthSessionSnapshot? _session;
  final List<VerifiedTotpFactor> _verifiedFactors = [];
  final StreamController<AuthStateChange> _controller =
      StreamController<AuthStateChange>.broadcast();

  OidcProviderId? lastOAuthProvider;
  String? lastOAuthRedirectTo;
  String? lastSignUpEmail;
  String? lastSignUpDisplayName;
  bool requireEmailConfirmationOnSignUp = false;
  bool failListFactors = false;
  String expectedTotpCode = '123456';
  int enrollCalls = 0;

  void seedSession(AuthSessionSnapshot? session) {
    _session = session;
  }

  void seedVerifiedFactor(VerifiedTotpFactor factor) {
    _verifiedFactors.add(factor);
  }

  void emitEvent(AuthStateEventType event, AuthSessionSnapshot? session) {
    _session = session;
    _controller.add(AuthStateChange(event: event, session: session));
  }

  @override
  AuthSessionSnapshot? get currentSession => _session;

  @override
  Stream<AuthStateChange> get onAuthStateChanged => _controller.stream;

  @override
  Future<AuthSessionSnapshot> signInWithPassword({
    required String email,
    required String password,
  }) async {
    if (password != 'StrongPass123!') {
      throw const AuthException('Invalid login credentials');
    }
    final session = AuthSessionSnapshot(
      accessToken: 'sb_tok_aal1',
      userId: 'uid_email_1',
      email: email,
      displayName: 'Email Admin',
      provider: 'email',
      amrMethods: const ['password'],
      assuranceLevel: MfaAssuranceLevel.aal1,
    );
    _session = session;
    _controller.add(
      AuthStateChange(event: AuthStateEventType.signedIn, session: session),
    );
    return session;
  }

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? displayName,
  }) async {
    lastSignUpEmail = email;
    lastSignUpDisplayName = displayName;
    if (requireEmailConfirmationOnSignUp) {
      return const AuthSignUpResult(
        session: null,
        requiresEmailConfirmation: true,
      );
    }
    final session = AuthSessionSnapshot(
      accessToken: 'sb_tok_signup_aal1',
      userId: 'uid_new_1',
      email: email,
      displayName: displayName ?? email,
      provider: 'email',
      amrMethods: const ['password'],
      assuranceLevel: MfaAssuranceLevel.aal1,
    );
    _session = session;
    _controller.add(
      AuthStateChange(event: AuthStateEventType.signedIn, session: session),
    );
    return AuthSignUpResult(
      session: session,
      requiresEmailConfirmation: false,
    );
  }

  @override
  Future<void> signInWithOAuth({
    required OidcProviderId provider,
    required String redirectTo,
  }) async {
    lastOAuthProvider = provider;
    lastOAuthRedirectTo = redirectTo;
  }

  @override
  Future<void> signOut() async {
    _session = null;
    _controller.add(
      const AuthStateChange(
        event: AuthStateEventType.signedOut,
        session: null,
      ),
    );
  }

  @override
  Future<List<VerifiedTotpFactor>> listVerifiedTotpFactors() async {
    if (failListFactors) {
      throw const AuthException('Network error loading MFA factors');
    }
    return List.unmodifiable(_verifiedFactors);
  }

  @override
  Future<TotpEnrollmentData> enrollTotp({String? friendlyName}) async {
    enrollCalls++;
    return const TotpEnrollmentData(
      factorId: 'factor_totp_1',
      secret: 'JBSWY3DPEHPK3PXP',
      uri: 'otpauth://totp/DojoManager:test@example.com?secret=JBSWY3DPEHPK3PXP',
      qrCodeSvg:
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>',
    );
  }

  @override
  Future<AuthSessionSnapshot> verifyTotp({
    required String factorId,
    required String code,
  }) async {
    if (code != expectedTotpCode) {
      throw const AuthException('Invalid TOTP code');
    }
    if (!_verifiedFactors.any((f) => f.id == factorId)) {
      _verifiedFactors.add(
        VerifiedTotpFactor(id: factorId, friendlyName: 'Authenticator App'),
      );
    }
    final current = _session!;
    final promoted = AuthSessionSnapshot(
      accessToken: 'sb_tok_aal2',
      userId: current.userId,
      email: current.email,
      displayName: current.displayName,
      provider: current.provider,
      amrMethods: const ['password', 'totp'],
      assuranceLevel: MfaAssuranceLevel.aal2,
    );
    _session = promoted;
    _controller.add(
      AuthStateChange(
        event: AuthStateEventType.mfaChallengeVerified,
        session: promoted,
      ),
    );
    return promoted;
  }

  @override
  Future<List<String>> linkMyMembersByEmail() async => const [];

  @override
  Future<ClubMembershipsResult> getMyClubMemberships() async {
    final s = _session;
    final user = UserAccount(
      id: s?.userId ?? 'uid_1',
      username: s?.email ?? 'user@example.com',
      email: s?.email,
      displayName: s?.displayName ?? 'User',
      roles: const [],
    );
    return ClubMembershipsResult(
      user: user,
      clubs: const [
        ClubMembership(
          clubId: 'club_default',
          clubName: 'Yoseikan Dojo',
          clubSlug: 'yoseikan-dojo',
          roles: [Role.member],
        ),
      ],
    );
  }

  @override
  Future<ClubMembership> createClub({required String name, String? slug}) async {
    return ClubMembership(
      clubId: 'club_created',
      clubName: name,
      clubSlug: slug ?? 'created-club',
      joinCode: 'NEW12345',
      roles: const [Role.admin],
    );
  }

  @override
  Future<ClubMembership> joinClubByCode(String joinCode) async {
    return const ClubMembership(
      clubId: 'club_joined',
      clubName: 'Joined Dojo',
      clubSlug: 'joined-dojo',
      roles: [Role.member],
    );
  }

  @override
  Future<UserDirectoryResult> listClubUsers(String clubId) async =>
      const UserDirectoryResult(users: [], availableRoles: [Role.admin, Role.member]);

  @override
  Future<UserAccount> addUserToClubByIdentifier({
    required String clubId,
    required String identifier,
    required List<String> roles,
    required List<String> linkedMemberIds,
  }) => throw UnimplementedError();

  @override
  Future<UserAccount> updateClubUserAccess({
    required String clubId,
    required String userId,
    required List<String> roles,
    required List<String> linkedMemberIds,
  }) => throw UnimplementedError();

  @override
  Future<String> rotateClubJoinCode(String clubId) async => 'ROTATED1';

  void dispose() {
    _controller.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SupabaseConfig (#12)', () {
    test('reports isConfigured true only when both URL and anonKey are non-empty', () {
      expect(const SupabaseConfig(url: '', anonKey: '').isConfigured, isFalse);
      expect(
        const SupabaseConfig(url: 'https://proj.supabase.co', anonKey: '').isConfigured,
        isFalse,
      );
      expect(
        const SupabaseConfig(
          url: 'https://proj.supabase.co',
          anonKey: 'anon_key_123',
        ).isConfigured,
        isTrue,
      );
    });
  });

  group('Supabase Auth, Enforced TOTP MFA, OIDC, and Offline Biometrics (#12)', () {
    testWidgets('Email/Password sign-in gates at MfaVerificationScreen until TOTP enrollment reaches aal2 and never caches aal1', (tester) async {
      final backend = FakeAuthBackend();
      addTearDown(backend.dispose);

      final auth = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
        authBackend: backend,
      );
      await auth.init();

      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: controller, authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      // Supabase LoginScreen shows Google/Apple/Facebook OIDC buttons and hides Server URL
      expect(find.byKey(const Key('login_server_url_field')), findsNothing);
      expect(find.byKey(const Key('login_oidc_button_google')), findsOneWidget);
      expect(find.byKey(const Key('login_oidc_button_apple')), findsOneWidget);
      expect(find.byKey(const Key('login_oidc_button_facebook')), findsOneWidget);

      // Expand Email/Password section and sign in
      await tester.ensureVisible(find.byKey(const Key('login_admin_toggle_button')));
      await tester.tap(find.byKey(const Key('login_admin_toggle_button')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('login_username_field')));
      await tester.enterText(
        find.byKey(const Key('login_username_field')),
        'instructor@yoseikan.com.au',
      );
      await tester.ensureVisible(find.byKey(const Key('login_password_field')));
      await tester.enterText(
        find.byKey(const Key('login_password_field')),
        'StrongPass123!',
      );
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pumpAndSettle();

      // At aal1: session is NOT unlocked, NOT cached, and MFA enrollment screen is shown
      expect(auth.requiresMfaVerification, isTrue);
      expect(auth.requiresMfaEnrollment, isTrue);
      expect(auth.isUnlocked, isFalse);
      expect(find.byType(MfaVerificationScreen), findsOneWidget);
      expect(find.textContaining('JBSWY3DPEHPK3PXP'), findsOneWidget);

      final prefsAtAal1 = await SharedPreferences.getInstance();
      expect(prefsAtAal1.getString(AuthService.bearerTokenPrefsKey), isNull);

      // Wrong TOTP code stays locked and displays error
      await tester.ensureVisible(find.byKey(const Key('mfa_code_field')));
      await tester.enterText(find.byKey(const Key('mfa_code_field')), '000000');
      await tester.ensureVisible(find.byKey(const Key('mfa_verify_button')));
      await tester.tap(find.byKey(const Key('mfa_verify_button')));
      await tester.pumpAndSettle();

      expect(auth.isUnlocked, isFalse);
      expect(find.textContaining('Invalid TOTP code'), findsOneWidget);

      // Valid TOTP code promotes to aal2 and unlocks into club view
      await tester.ensureVisible(find.byKey(const Key('mfa_code_field')));
      await tester.enterText(find.byKey(const Key('mfa_code_field')), '123456');
      await tester.ensureVisible(find.byKey(const Key('mfa_verify_button')));
      await tester.tap(find.byKey(const Key('mfa_verify_button')));
      await tester.pumpAndSettle();

      expect(auth.requiresMfaVerification, isFalse);
      expect(auth.isUnlocked, isTrue);
      expect(auth.bearerToken, 'sb_tok_aal2');
      expect(find.byType(MfaVerificationScreen), findsNothing);
      expect(find.byType(MemberPortalScreen), findsOneWidget);
    });

    testWidgets('Email/Password sign-in with existing verified TOTP skips enrollment and prompts for 6-digit code', (tester) async {
      final backend = FakeAuthBackend()
        ..seedVerifiedFactor(
          const VerifiedTotpFactor(id: 'existing_totp', friendlyName: 'Phone'),
        );
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      await auth.signInWithEmailPassword(
        email: 'admin@yoseikan.com.au',
        password: 'StrongPass123!',
      );

      expect(auth.requiresMfaVerification, isTrue);
      expect(auth.requiresMfaEnrollment, isFalse);
      expect(backend.enrollCalls, 0);

      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: controller, authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MfaVerificationScreen), findsOneWidget);
      expect(backend.enrollCalls, 0);

      await tester.enterText(find.byKey(const Key('mfa_code_field')), '123456');
      await tester.tap(find.byKey(const Key('mfa_verify_button')));
      await tester.pumpAndSettle();

      expect(auth.isUnlocked, isTrue);
      expect(auth.requiresMfaVerification, isFalse);
    });

    test('OIDC sign-in routes redirect URI cleanly for Web subfolder vs native deep link and satisfies MFA without TOTP', () async {
      final backend = FakeAuthBackend();
      addTearDown(backend.dispose);

      final webAuth = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/?foo=1#bar'),
        authBackend: backend,
      );
      await webAuth.init();

      await webAuth.signInWithOidcProvider(OidcProviderId.google);
      expect(backend.lastOAuthProvider, OidcProviderId.google);
      expect(backend.lastOAuthRedirectTo, 'https://yoseikan.com.au/dojo/');

      // Returning from OAuth emits an oauth session -> immediately satisfies MFA and unlocks on Web
      backend.emitEvent(
        AuthStateEventType.signedIn,
        const AuthSessionSnapshot(
          accessToken: 'sb_oauth_tok',
          userId: 'uid_google_1',
          email: 'student@gmail.com',
          displayName: 'Google Student',
          provider: 'google',
          amrMethods: ['oauth'],
          assuranceLevel: MfaAssuranceLevel.aal1,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(webAuth.requiresMfaVerification, isFalse);
      expect(webAuth.isUnlocked, isTrue);
      expect(webAuth.currentUser?.email, 'student@gmail.com');

      // Native OAuth uses custom deep-link scheme
      final nativeAuth = AuthService(isWeb: false, authBackend: backend);
      await nativeAuth.init();
      await nativeAuth.signInWithOidcProvider(OidcProviderId.apple);
      expect(backend.lastOAuthProvider, OidcProviderId.apple);
      expect(backend.lastOAuthRedirectTo, 'dojo://login-callback');
    });

    testWidgets('LoginScreen supports Email/Password account registration and handles email confirmation notice', (tester) async {
      final backend = FakeAuthBackend()..requireEmailConfirmationOnSignUp = true;
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      await tester.pumpWidget(
        MaterialApp(home: LoginScreen(authService: auth)),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('login_admin_toggle_button')));
      await tester.tap(find.byKey(const Key('login_admin_toggle_button')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('login_mode_signup_toggle')));
      await tester.tap(find.byKey(const Key('login_mode_signup_toggle')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('login_display_name_field')));
      await tester.enterText(
        find.byKey(const Key('login_display_name_field')),
        'New Instructor',
      );
      await tester.ensureVisible(find.byKey(const Key('login_username_field')));
      await tester.enterText(
        find.byKey(const Key('login_username_field')),
        'new@yoseikan.com.au',
      );
      await tester.ensureVisible(find.byKey(const Key('login_password_field')));
      await tester.enterText(
        find.byKey(const Key('login_password_field')),
        'StrongPass123!',
      );
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pumpAndSettle();

      expect(backend.lastSignUpEmail, 'new@yoseikan.com.au');
      expect(backend.lastSignUpDisplayName, 'New Instructor');
      expect(find.textContaining('Check your email'), findsOneWidget);
    });

    testWidgets('Native Standalone Local Admin Mode remains available even when Supabase Auth backend is configured', (tester) async {
      final backend = FakeAuthBackend();
      addTearDown(backend.dispose);

      final auth = AuthService(
        isWeb: false,
        authBackend: backend,
        biometricAuthenticator: () async => true,
      );
      await auth.init();

      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: controller, authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      // Native Supabase mode hides Server URL field and keeps Standalone Local Admin button
      expect(find.byKey(const Key('login_server_url_field')), findsNothing);
      expect(
        find.byKey(const Key('login_standalone_mode_button')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const Key('login_standalone_mode_button')),
      );
      await tester.tap(find.byKey(const Key('login_standalone_mode_button')));
      await tester.pumpAndSettle();

      expect(auth.isStandaloneMode, isTrue);
      expect(auth.isUnlocked, isTrue);
      expect(find.byType(DashboardScreen), findsOneWidget);
    });

    testWidgets('Native offline biometric unlock preserves cached Admin user when initialSession is null', (tester) async {
      const cachedAdmin = UserAccount(
        id: 'uid_admin_1',
        username: 'sensei@yoseikan.com.au',
        email: 'sensei@yoseikan.com.au',
        displayName: 'Head Sensei',
        roles: [Role.admin],
      );
      SharedPreferences.setMockInitialValues({
        AuthService.bearerTokenPrefsKey: 'cached_tok_aal2',
        AuthService.cachedUserPrefsKey: jsonEncode(cachedAdmin.toJson()),
      });

      final backend = FakeAuthBackend();
      addTearDown(backend.dispose);

      var biometricCalls = 0;
      final auth = AuthService(
        isWeb: false,
        authBackend: backend,
        biometricAuthenticator: () async {
          biometricCalls++;
          return true;
        },
      );
      await auth.init();

      // Supabase emits initialSession(null) when launching offline without a live session
      backend.emitEvent(AuthStateEventType.initialSession, null);
      await tester.pump();

      expect(auth.currentUser?.id, 'uid_admin_1');
      expect(auth.currentUser?.isAdmin, isTrue);
      expect(auth.isUnlocked, isFalse);

      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: controller, authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      // Biometric unlock opens DashboardScreen directly for the cached Admin
      expect(biometricCalls, greaterThanOrEqualTo(1));
      expect(auth.isUnlocked, isTrue);
      expect(find.byType(DashboardScreen), findsOneWidget);
    });

    test('Native cold start with persisted Supabase session stays locked behind biometrics and preserves Admin role', () async {
      const cachedAdmin = UserAccount(
        id: 'uid_admin_2',
        username: 'admin@yoseikan.com.au',
        email: 'admin@yoseikan.com.au',
        displayName: 'Club Admin',
        roles: [Role.admin],
      );
      SharedPreferences.setMockInitialValues({
        AuthService.bearerTokenPrefsKey: 'old_tok',
        AuthService.cachedUserPrefsKey: jsonEncode(cachedAdmin.toJson()),
      });

      final backend = FakeAuthBackend()
        ..seedSession(
          const AuthSessionSnapshot(
            accessToken: 'fresh_tok_aal2',
            userId: 'uid_admin_2',
            email: 'admin@yoseikan.com.au',
            displayName: 'Club Admin',
            provider: 'google',
            amrMethods: ['oauth'],
            assuranceLevel: MfaAssuranceLevel.aal1,
          ),
        );
      addTearDown(backend.dispose);

      final auth = AuthService(
        isWeb: false,
        authBackend: backend,
        biometricAuthenticator: () async => true,
      );
      await auth.init();

      // Cold start on native MUST stay locked until biometrics succeed
      expect(auth.isUnlocked, isFalse);
      expect(auth.currentUser?.isAdmin, isTrue);
      expect(auth.bearerToken, 'fresh_tok_aal2');

      // Async initialSession replay must also not bypass biometrics
      backend.emitEvent(AuthStateEventType.initialSession, backend.currentSession);
      await Future<void>.delayed(Duration.zero);
      expect(auth.isUnlocked, isFalse);

      final unlocked = await auth.unlockWithBiometrics();
      expect(unlocked, isTrue);
      expect(auth.isUnlocked, isTrue);
    });

    test('Biometric unlock is blocked while an aal1 session requires MFA', () async {
      final backend = FakeAuthBackend()
        ..seedVerifiedFactor(
          const VerifiedTotpFactor(id: 'totp_1', friendlyName: 'Phone'),
        );
      addTearDown(backend.dispose);

      var biometricCalled = false;
      final auth = AuthService(
        isWeb: false,
        authBackend: backend,
        biometricAuthenticator: () async {
          biometricCalled = true;
          return true;
        },
      );
      await auth.init();

      await auth.signInWithEmailPassword(
        email: 'instructor@yoseikan.com.au',
        password: 'StrongPass123!',
      );
      expect(auth.requiresMfaVerification, isTrue);
      expect(auth.isUnlocked, isFalse);

      final unlocked = await auth.unlockWithBiometrics();
      expect(unlocked, isFalse);
      expect(biometricCalled, isFalse);
      expect(auth.isUnlocked, isFalse);
    });

    test('Stream signedOut event clears cached SharedPreferences credentials', () async {
      final backend = FakeAuthBackend();
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      backend.emitEvent(
        AuthStateEventType.signedIn,
        const AuthSessionSnapshot(
          accessToken: 'sb_oauth_live',
          userId: 'uid_google_9',
          email: 'member@gmail.com',
          displayName: 'Member User',
          provider: 'google',
          amrMethods: ['oauth'],
          assuranceLevel: MfaAssuranceLevel.aal1,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final prefsBefore = await SharedPreferences.getInstance();
      expect(prefsBefore.getString(AuthService.bearerTokenPrefsKey), 'sb_oauth_live');
      expect(prefsBefore.getString(AuthService.cachedUserPrefsKey), isNotNull);

      backend.emitEvent(AuthStateEventType.signedOut, null);
      await Future<void>.delayed(Duration.zero);

      final prefsAfter = await SharedPreferences.getInstance();
      expect(prefsAfter.getString(AuthService.bearerTokenPrefsKey), isNull);
      expect(prefsAfter.getString(AuthService.cachedUserPrefsKey), isNull);
      expect(auth.currentUser, isNull);
      expect(auth.isUnlocked, isFalse);
    });

    testWidgets('MFA factor fetch error shows Retry button instead of misrouting into enrollment', (tester) async {
      final backend = FakeAuthBackend()
        ..failListFactors = true
        ..seedVerifiedFactor(
          const VerifiedTotpFactor(id: 'existing_totp', friendlyName: 'Phone'),
        );
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      await auth.signInWithEmailPassword(
        email: 'admin@yoseikan.com.au',
        password: 'StrongPass123!',
      );
      expect(auth.requiresMfaVerification, isTrue);
      expect(auth.mfaFactorsLoadFailed, isTrue);
      expect(auth.requiresMfaEnrollment, isFalse);

      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: controller, authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      // Shows Retry button and does NOT start a fresh enrollment
      expect(find.byType(MfaVerificationScreen), findsOneWidget);
      expect(find.byKey(const Key('mfa_retry_button')), findsOneWidget);
      expect(backend.enrollCalls, 0);

      // Once network recovers, tapping Retry loads existing factor and allows 6-digit verification
      backend.failListFactors = false;
      await tester.ensureVisible(find.byKey(const Key('mfa_retry_button')));
      await tester.tap(find.byKey(const Key('mfa_retry_button')));
      await tester.pumpAndSettle();

      expect(auth.mfaFactorsLoadFailed, isFalse);
      expect(backend.enrollCalls, 0);
      expect(find.byKey(const Key('mfa_code_field')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('mfa_code_field')), '123456');
      await tester.tap(find.byKey(const Key('mfa_verify_button')));
      await tester.pumpAndSettle();

      expect(auth.isUnlocked, isTrue);
      expect(auth.requiresMfaVerification, isFalse);
    });

    testWidgets('Signing into an aal1 account from SettingsScreen pops to root MfaVerificationScreen', (tester) async {
      final backend = FakeAuthBackend()
        ..seedVerifiedFactor(
          const VerifiedTotpFactor(id: 'existing_totp', friendlyName: 'Phone'),
        );
      addTearDown(backend.dispose);

      final auth = AuthService(
        isWeb: false,
        authBackend: backend,
        biometricAuthenticator: () async => true,
      );
      await auth.init();
      auth.enterStandaloneAdminMode();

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
          home: LockScreen(controller: controller, authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      // Open SettingsScreen on top of the root LockScreen route
      Navigator.of(tester.element(find.byType(DashboardScreen))).push(
        MaterialPageRoute(
          builder: (_) => SettingsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);

      // Tap Configure Server / Sign In to open LoginScreen
      final signInButton = find.byKey(const Key('settings_open_login_button'));
      await tester.ensureVisible(signInButton);
      await tester.tap(signInButton);
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);

      // Sign in with Email/Password -> enters aal1 and pops all routes back to MfaVerificationScreen
      await tester.ensureVisible(find.byKey(const Key('login_admin_toggle_button')));
      await tester.tap(find.byKey(const Key('login_admin_toggle_button')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('login_username_field')));
      await tester.enterText(
        find.byKey(const Key('login_username_field')),
        'admin@yoseikan.com.au',
      );
      await tester.ensureVisible(find.byKey(const Key('login_password_field')));
      await tester.enterText(
        find.byKey(const Key('login_password_field')),
        'StrongPass123!',
      );
      await tester.ensureVisible(find.byKey(const Key('login_submit_button')));
      await tester.tap(find.byKey(const Key('login_submit_button')));
      await tester.pumpAndSettle();

      expect(auth.requiresMfaVerification, isTrue);
      expect(find.byType(MfaVerificationScreen), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
    });
  });
}
