import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/screens/lock_screen.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/screens/member_portal_screen.dart';
import 'package:membership_tracker/screens/no_club_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMultiTenantAuthBackend implements AuthBackend {
  AuthSessionSnapshot? _session;
  final StreamController<AuthStateChange> _controller =
      StreamController<AuthStateChange>.broadcast();

  List<ClubMembership> memberships = [];
  bool failGetMemberships = false;
  int linkByEmailCalls = 0;
  int getMembershipsCalls = 0;
  String? lastCreatedClubName;
  String? lastJoinedCode;
  String? lastOAuthRedirectTo;
  Map<String, ClubMembership> joinableClubsByCode = {};

  void seedSession(AuthSessionSnapshot? session) {
    _session = session;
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
    throw UnimplementedError();
  }

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? displayName,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> signInWithOAuth({
    required OidcProviderId provider,
    required String redirectTo,
  }) async {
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
  Future<List<VerifiedTotpFactor>> listVerifiedTotpFactors() async => const [];

  @override
  Future<TotpEnrollmentData> enrollTotp({String? friendlyName}) async {
    throw UnimplementedError();
  }

  @override
  Future<AuthSessionSnapshot> verifyTotp({
    required String factorId,
    required String code,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<List<String>> linkMyMembersByEmail() async {
    linkByEmailCalls++;
    return const [];
  }

  @override
  Future<ClubMembershipsResult> getMyClubMemberships() async {
    getMembershipsCalls++;
    if (failGetMemberships) {
      throw const AuthException('Network error loading clubs');
    }
    final s = _session;
    return ClubMembershipsResult(
      user: UserAccount(
        id: s?.userId ?? 'uid_test',
        username: s?.email ?? 'student@example.com',
        email: s?.email,
        displayName: s?.displayName ?? 'Student',
        roles: const [],
      ),
      clubs: List.unmodifiable(memberships),
    );
  }

  @override
  Future<ClubMembership> createClub({
    required String name,
    String? slug,
  }) async {
    lastCreatedClubName = name;
    final created = ClubMembership(
      clubId: 'club_new_${memberships.length + 1}',
      clubName: name,
      clubSlug: slug ?? name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
      joinCode: 'NEWC1234',
      roles: const [Role.admin],
    );
    memberships = [...memberships, created];
    return created;
  }

  @override
  Future<ClubMembership> joinClubByCode(String joinCode) async {
    lastJoinedCode = joinCode;
    final normalized = joinCode.trim().toUpperCase();
    final target = joinableClubsByCode[normalized];
    if (target == null) {
      throw const AuthException('Invalid club join code.');
    }
    if (!memberships.any((c) => c.clubId == target.clubId)) {
      memberships = [...memberships, target];
    }
    return target;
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

const _oauthSession = AuthSessionSnapshot(
  accessToken: 'sb_oauth_tok',
  userId: 'uid_student_1',
  email: 'student@example.com',
  displayName: 'Alex Student',
  provider: 'google',
  amrMethods: ['oauth'],
  assuranceLevel: MfaAssuranceLevel.aal1,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Multi-Tenant Onboarding, Club Creation, Join Code, and Switchers (#13)', () {
    testWidgets('0-club user sees onboarding instructions with identifier, Copy, Refresh Access, and Sign Out', (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              copiedText = args['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = [];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      expect(backend.linkByEmailCalls, 1);
      expect(backend.getMembershipsCalls, 1);
      expect(auth.hasNoClubs, isTrue);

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

      // Shows NoClubScreen with exact instruction containing user identifier
      expect(find.byType(NoClubScreen), findsOneWidget);
      expect(
        find.text(
          'Ask your Club to add you using "student@example.com" so you can get access.',
        ),
        findsOneWidget,
      );

      // Copy button copies user identifier to clipboard
      await tester.ensureVisible(
        find.byKey(const Key('no_club_copy_identifier_button')),
      );
      await tester.tap(find.byKey(const Key('no_club_copy_identifier_button')));
      await tester.pumpAndSettle();
      expect(copiedText, 'student@example.com');

      // Admin adds user to a club -> tapping Refresh Access enters MemberPortalScreen
      backend.memberships = const [
        ClubMembership(
          clubId: 'club_yoseikan',
          clubName: 'Yoseikan Dojo',
          clubSlug: 'yoseikan',
          roles: [Role.member],
          linkedMemberIds: ['m1'],
        ),
      ];
      await tester.ensureVisible(
        find.byKey(const Key('no_club_refresh_access_button')),
      );
      await tester.tap(find.byKey(const Key('no_club_refresh_access_button')));
      await tester.pumpAndSettle();

      expect(backend.linkByEmailCalls, 2);
      expect(auth.hasNoClubs, isFalse);
      expect(auth.activeClubId, 'club_yoseikan');
      expect(find.byType(MemberPortalScreen), findsOneWidget);
    });

    testWidgets('NoClubScreen Sign Out returns user to LoginScreen', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = [];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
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
      expect(find.byType(NoClubScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('no_club_sign_out_button')));
      await tester.pumpAndSettle();

      expect(auth.currentUser, isNull);
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('Self-serve Create a New Club creates Club as Admin and enters DashboardScreen', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = [];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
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
      expect(find.byType(NoClubScreen), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('no_club_create_name_field')),
      );
      await tester.enterText(
        find.byKey(const Key('no_club_create_name_field')),
        'Budo Honbu',
      );
      await tester.ensureVisible(
        find.byKey(const Key('no_club_create_submit_button')),
      );
      await tester.tap(find.byKey(const Key('no_club_create_submit_button')));
      await tester.pumpAndSettle();

      expect(backend.lastCreatedClubName, 'Budo Honbu');
      expect(auth.activeClub?.clubName, 'Budo Honbu');
      expect(auth.currentUser?.isAdmin, isTrue);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.text('Budo Honbu'), findsOneWidget);
    });

    testWidgets('Join with a Club Code links user as Member and enters MemberPortalScreen', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = []
        ..joinableClubsByCode = const {
          'DOJO2026': ClubMembership(
            clubId: 'club_joined_1',
            clubName: 'Southside Karate',
            clubSlug: 'southside-karate',
            roles: [Role.member],
            linkedMemberIds: ['m_south_1'],
          ),
        };
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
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
      expect(find.byType(NoClubScreen), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('no_club_join_code_field')),
      );
      await tester.enterText(
        find.byKey(const Key('no_club_join_code_field')),
        'DOJO2026',
      );
      await tester.ensureVisible(
        find.byKey(const Key('no_club_join_submit_button')),
      );
      await tester.tap(find.byKey(const Key('no_club_join_submit_button')));
      await tester.pumpAndSettle();

      expect(backend.lastJoinedCode, 'DOJO2026');
      expect(auth.activeClubId, 'club_joined_1');
      expect(auth.currentUser?.isMember, isTrue);
      expect(auth.currentUser?.linkedMemberIds, ['m_south_1']);
      expect(find.byType(MemberPortalScreen), findsOneWidget);
    });

    test('Web ?club=<slug> pre-selects target club and ?join=<code> auto-joins on sign-in', () async {
      final backendSlug = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = const [
          ClubMembership(
            clubId: 'club_a',
            clubName: 'Alpha Dojo',
            clubSlug: 'alpha-dojo',
            roles: [Role.admin],
          ),
          ClubMembership(
            clubId: 'club_b',
            clubName: 'Beta Dojo',
            clubSlug: 'beta-dojo',
            roles: [Role.member],
          ),
        ];
      addTearDown(backendSlug.dispose);

      final authSlug = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/?club=beta-dojo'),
        authBackend: backendSlug,
      );
      await authSlug.init();
      expect(authSlug.activeClubId, 'club_b');
      expect(authSlug.activeClub?.clubSlug, 'beta-dojo');

      // Pre-login OAuth redirect preserves ?club=<slug> and ?join=<code> while stripping other params
      final preLoginBackend = FakeMultiTenantAuthBackend();
      addTearDown(preLoginBackend.dispose);
      final preLoginAuth = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse(
          'https://yoseikan.com.au/dojo/?club=beta-dojo&join=JOIN9999&utm_source=email',
        ),
        authBackend: preLoginBackend,
      );
      await preLoginAuth.init();
      await preLoginAuth.signInWithOidcProvider(OidcProviderId.google);
      expect(
        preLoginBackend.lastOAuthRedirectTo,
        'https://yoseikan.com.au/dojo/?club=beta-dojo&join=JOIN9999',
      );

      // Logout clears unmatched URL params so they do not leak to a later account
      await preLoginAuth.logout();
      await preLoginAuth.signInWithOidcProvider(OidcProviderId.google);
      expect(
        preLoginBackend.lastOAuthRedirectTo,
        'https://yoseikan.com.au/dojo/',
      );

      // Test ?join=<code>
      final backendJoin = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = []
        ..joinableClubsByCode = const {
          'JOIN9999': ClubMembership(
            clubId: 'club_auto_join',
            clubName: 'Auto Joined Club',
            clubSlug: 'auto-joined',
            roles: [Role.member],
          ),
        };
      addTearDown(backendJoin.dispose);

      final authJoin = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/?join=JOIN9999'),
        authBackend: backendJoin,
      );
      await authJoin.init();
      expect(backendJoin.lastJoinedCode, 'JOIN9999');
      expect(authJoin.activeClubId, 'club_auto_join');
      expect(authJoin.hasNoClubs, isFalse);
    });

    testWidgets('1-club auto-entry lands directly in DashboardScreen without Club Switcher', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = const [
          ClubMembership(
            clubId: 'club_only',
            clubName: 'Single Dojo',
            clubSlug: 'single-dojo',
            roles: [Role.admin],
          ),
        ];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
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

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.text('Single Dojo'), findsOneWidget);
      expect(find.byKey(const Key('club_switcher_button')), findsNothing);
      expect(find.byKey(const Key('role_view_switcher_button')), findsNothing);
    });

    testWidgets('Multi-club user can switch active Club via Club Switcher across Admin and Member roles', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = const [
          ClubMembership(
            clubId: 'club_admin',
            clubName: 'Honbu Admin Club',
            clubSlug: 'honbu-admin',
            roles: [Role.admin],
          ),
          ClubMembership(
            clubId: 'club_member',
            clubName: 'Branch Member Club',
            clubSlug: 'branch-member',
            roles: [Role.member],
            linkedMemberIds: ['m_branch_1'],
          ),
        ];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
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

      // Starts in Club 1 (Admin) -> DashboardScreen with Club Switcher visible
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byKey(const Key('club_switcher_button')), findsOneWidget);

      // Open Club Switcher and select Club 2 (Member)
      await tester.tap(find.byKey(const Key('club_switcher_button')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('club_switcher_item_club_member')),
      );
      await tester.pumpAndSettle();

      expect(auth.activeClubId, 'club_member');
      expect(auth.currentUser?.isAdmin, isFalse);
      expect(auth.currentUser?.linkedMemberIds, ['m_branch_1']);
      expect(find.byType(MemberPortalScreen), findsOneWidget);
    });

    testWidgets('Dual-role user (Admin + Member) can switch between DashboardScreen and MemberPortalScreen', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..memberships = const [
          ClubMembership(
            clubId: 'club_dual',
            clubName: 'Dual Role Dojo',
            clubSlug: 'dual-role-dojo',
            roles: [Role.admin, Role.member],
            linkedMemberIds: ['m_self'],
          ),
        ];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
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

      // Defaults to DashboardScreen with Role View Switcher visible
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byKey(const Key('role_view_switcher_button')), findsOneWidget);
      expect(find.text('Member View'), findsOneWidget);

      // Switch to Member Portal
      await tester.tap(find.byKey(const Key('role_view_switcher_button')));
      await tester.pumpAndSettle();

      expect(find.byType(MemberPortalScreen), findsOneWidget);
      expect(find.text('Admin View'), findsOneWidget);

      // Switch back to DashboardScreen
      await tester.tap(find.byKey(const Key('role_view_switcher_button')));
      await tester.pumpAndSettle();

      expect(find.byType(DashboardScreen), findsOneWidget);
    });

    testWidgets('Failed initial membership load shows Retry screen instead of falling through to MemberPortalScreen', (tester) async {
      final backend = FakeMultiTenantAuthBackend()
        ..seedSession(_oauthSession)
        ..failGetMemberships = true
        ..memberships = const [
          ClubMembership(
            clubId: 'club_1',
            clubName: 'Honbu Dojo',
            clubSlug: 'honbu-dojo',
            roles: [Role.admin],
          ),
        ];
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();
      expect(auth.clubMembershipsLoadFailed, isTrue);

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

      expect(find.byKey(const Key('club_load_retry_button')), findsOneWidget);
      expect(find.byType(MemberPortalScreen), findsNothing);

      // Recover and tap Retry -> lands in DashboardScreen
      backend.failGetMemberships = false;
      await tester.tap(find.byKey(const Key('club_load_retry_button')));
      await tester.pumpAndSettle();

      expect(auth.clubMembershipsLoadFailed, isFalse);
      expect(find.byType(DashboardScreen), findsOneWidget);
    });
  });
}
