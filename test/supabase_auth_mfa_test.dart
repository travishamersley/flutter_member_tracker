import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/screens/lock_screen.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/screens/member_portal_screen.dart';
import 'package:membership_tracker/screens/mfa_verification_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
import 'package:membership_tracker/services/supabase_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAuthBackend implements AuthBackend {
  AuthSessionSnapshot? _session;
  final List<VerifiedTotpFactor> _verifiedFactors = [];
  final StreamController<AuthSessionSnapshot?> _controller =
      StreamController<AuthSessionSnapshot?>.broadcast();

  OidcProviderId? lastOAuthProvider;
  String? lastOAuthRedirectTo;
  String? lastSignUpEmail;
  String? lastSignUpDisplayName;
  bool requireEmailConfirmationOnSignUp = false;
  String expectedTotpCode = '123456';
  int enrollCalls = 0;

  void seedVerifiedFactor(VerifiedTotpFactor factor) {
    _verifiedFactors.add(factor);
  }

  void emitSession(AuthSessionSnapshot? session) {
    _session = session;
    _controller.add(session);
  }

  @override
  AuthSessionSnapshot? get currentSession => _session;

  @override
  Stream<AuthSessionSnapshot?> get onSessionChanged => _controller.stream;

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
    _controller.add(session);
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
    _controller.add(session);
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
    _controller.add(null);
  }

  @override
  Future<List<VerifiedTotpFactor>> listVerifiedTotpFactors() async {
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
    _controller.add(promoted);
    return promoted;
  }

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
      backend.emitSession(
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
  });
}
