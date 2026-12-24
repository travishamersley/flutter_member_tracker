import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/settings_screen.dart';
import 'package:membership_tracker/screens/user_accounts_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeClubAdminAuthBackend implements AuthBackend {
  final AuthSessionSnapshot _session;
  final List<ClubMembership> _clubs;
  final Map<String, List<UserAccount>> clubUsersByClubId;
  final Map<String, UserAccount> globalAccountsByIdentifier;
  final StreamController<AuthStateChange> _controller =
      StreamController<AuthStateChange>.broadcast();

  String? lastListedClubId;
  String? lastAddedClubId;
  String? lastAddedIdentifier;
  String? lastUpdatedClubId;
  String? lastRotatedClubId;
  String nextRotatedCode = 'NEW98765';

  FakeClubAdminAuthBackend({
    required AuthSessionSnapshot session,
    required List<ClubMembership> clubs,
    required this.clubUsersByClubId,
    required this.globalAccountsByIdentifier,
  }) : _session = session,
       _clubs = clubs;

  @override
  AuthSessionSnapshot? get currentSession => _session;

  @override
  Stream<AuthStateChange> get onAuthStateChanged => _controller.stream;

  @override
  Future<ClubMembershipsResult> getMyClubMemberships() async =>
      ClubMembershipsResult(
        user: UserAccount(
          id: _session.userId,
          username: _session.email ?? _session.userId,
          email: _session.email,
          displayName: _session.displayName,
          roles: const [],
        ),
        clubs: _clubs,
      );

  @override
  Future<List<String>> linkMyMembersByEmail() async => const [];

  @override
  Future<UserDirectoryResult> listClubUsers(String clubId) async {
    lastListedClubId = clubId;
    return UserDirectoryResult(
      users: List<UserAccount>.from(clubUsersByClubId[clubId] ?? const []),
      availableRoles: const [Role.admin, Role.member],
    );
  }

  @override
  Future<UserAccount> addUserToClubByIdentifier({
    required String clubId,
    required String identifier,
    required List<String> roles,
    required List<String> linkedMemberIds,
  }) async {
    lastAddedClubId = clubId;
    lastAddedIdentifier = identifier;
    final found = globalAccountsByIdentifier[identifier.trim().toLowerCase()];
    if (found == null) {
      throw const AuthException(
        'No User Account found for that username or email.',
      );
    }
    final added = UserAccount(
      id: found.id,
      username: found.username,
      email: found.email,
      displayName: found.displayName,
      roles: roles.map(Role.new).toList(),
      linkedMemberIds: linkedMemberIds,
    );
    final list = clubUsersByClubId.putIfAbsent(clubId, () => []);
    list.removeWhere((u) => u.id == added.id);
    list.add(added);
    return added;
  }

  @override
  Future<UserAccount> updateClubUserAccess({
    required String clubId,
    required String userId,
    required List<String> roles,
    required List<String> linkedMemberIds,
  }) async {
    lastUpdatedClubId = clubId;
    final list = clubUsersByClubId[clubId] ?? [];
    final idx = list.indexWhere((u) => u.id == userId);
    if (idx < 0) {
      throw const AuthException('User Account does not belong to this Club.');
    }
    final adminCount = list.where((u) => u.isAdmin).length;
    if (list[idx].isAdmin && !roles.contains('Admin') && adminCount <= 1) {
      throw const AuthException(
        'Cannot remove the last remaining Admin from this Club.',
      );
    }
    final updated = UserAccount(
      id: list[idx].id,
      username: list[idx].username,
      email: list[idx].email,
      displayName: list[idx].displayName,
      roles: roles.map(Role.new).toList(),
      linkedMemberIds: linkedMemberIds,
    );
    list[idx] = updated;
    return updated;
  }

  @override
  Future<String> rotateClubJoinCode(String clubId) async {
    lastRotatedClubId = clubId;
    return nextRotatedCode;
  }

  @override
  Future<ClubMembership> createClub({required String name, String? slug}) =>
      throw UnimplementedError();

  @override
  Future<ClubMembership> joinClubByCode(String joinCode) =>
      throw UnimplementedError();

  @override
  Future<TotpEnrollmentData> enrollTotp({String? friendlyName}) =>
      throw UnimplementedError();

  @override
  Future<List<VerifiedTotpFactor>> listVerifiedTotpFactors() async => const [];

  @override
  Future<void> signInWithOAuth({
    required OidcProviderId provider,
    required String redirectTo,
  }) async {}

  @override
  Future<AuthSessionSnapshot> signInWithPassword({
    required String email,
    required String password,
  }) => throw UnimplementedError();

  @override
  Future<void> signOut() async {}

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? displayName,
  }) => throw UnimplementedError();

  @override
  Future<AuthSessionSnapshot> verifyTotp({
    required String factorId,
    required String code,
  }) => throw UnimplementedError();

  void dispose() => _controller.close();
}

const _adminSession = AuthSessionSnapshot(
  accessToken: 'sb_admin_tok',
  userId: 'uid_sensei',
  email: 'sensei@yoseikan.com.au',
  displayName: 'Head Sensei',
  provider: 'google',
  amrMethods: ['oauth'],
  assuranceLevel: MfaAssuranceLevel.aal1,
);

Member _member(String id, String first, String last, {String? familyGroupId}) =>
    Member(
      id: id,
      firstName: first,
      lastName: last,
      address: '1 Dojo Way',
      email: '${first.toLowerCase()}@example.com',
      dob: DateTime(1995, 5, 5),
      mobile: '0400000000',
      emergencyContact: 'ICE',
      medicalHistory: MedicalHistory(),
      heardAbout: 'Web',
      familyGroupId: familyGroupId,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Supabase Tenant-Safe Club User Management & Static Hosting (#16)', () {
    testWidgets('Admin can view/copy/rotate Join Code, add User Account by exact email, link Family Group, and is blocked from removing last Admin', (tester) async {
      final copiedValues = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              copiedValues.add(args['text'] as String);
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final backend = FakeClubAdminAuthBackend(
        session: _adminSession,
        clubs: const [
          ClubMembership(
            clubId: 'club_yoseikan',
            clubName: 'Yoseikan Honbu',
            clubSlug: 'yoseikan-honbu',
            joinCode: 'JOIN2026',
            roles: [Role.admin],
          ),
        ],
        clubUsersByClubId: {
          'club_yoseikan': [
            const UserAccount(
              id: 'uid_sensei',
              username: 'sensei@yoseikan.com.au',
              email: 'sensei@yoseikan.com.au',
              displayName: 'Head Sensei',
              roles: [Role.admin],
            ),
          ],
          // Another club's user must never appear in club_yoseikan
          'club_other': [
            const UserAccount(
              id: 'uid_other_club',
              username: 'other@otherdojo.com',
              email: 'other@otherdojo.com',
              displayName: 'Other Club User',
              roles: [Role.member],
            ),
          ],
        },
        globalAccountsByIdentifier: {
          'newparent@example.com': const UserAccount(
            id: 'uid_parent',
            username: 'newparent@example.com',
            email: 'newparent@example.com',
            displayName: 'New Parent',
            roles: [],
          ),
        },
      );
      addTearDown(backend.dispose);

      final auth = AuthService(
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
        authBackend: backend,
      );
      await auth.init();

      final controller = ClubController(
        repository: InMemoryClubRepository(
          ClubSnapshot(
            members: [
              _member('m1', 'Alice', 'Chen', familyGroupId: 'fam_chen'),
              _member('m2', 'Ben', 'Chen', familyGroupId: 'fam_chen'),
            ],
          ),
        ),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(home: UserAccountsScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      // Strictly scoped to club_yoseikan (Other Club User is NOT shown)
      expect(backend.lastListedClubId, 'club_yoseikan');
      expect(find.text('Head Sensei'), findsOneWidget);
      expect(find.text('Other Club User'), findsNothing);

      // Join Code card: Copy Code, Copy Invite Link, Rotate Code
      expect(find.text('JOIN2026'), findsOneWidget);
      await tester.tap(find.byKey(const Key('club_copy_join_code_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('club_copy_invite_link_button')));
      await tester.pumpAndSettle();
      expect(copiedValues, [
        'JOIN2026',
        'https://yoseikan.com.au/dojo/?join=JOIN2026',
      ]);

      await tester.tap(find.byKey(const Key('club_rotate_join_code_button')));
      await tester.pumpAndSettle();
      expect(backend.lastRotatedClubId, 'club_yoseikan');
      expect(find.text('NEW98765'), findsOneWidget);

      // Guard against removing the last remaining Admin
      await tester.tap(find.byKey(const Key('edit_user_uid_sensei')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('role_checkbox_Admin')));
      await tester.tap(find.byKey(const Key('role_checkbox_Member')));
      await tester.tap(find.byKey(const Key('save_user_access_button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Cannot remove the last remaining Admin from this Club.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Add User Account by exact email and link entire Family Group
      await tester.tap(find.byKey(const Key('add_club_user_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('add_user_identifier_field')),
        'newparent@example.com',
      );
      await tester.tap(find.byKey(const Key('link_family_group_fam_chen')));
      await tester.tap(find.byKey(const Key('add_user_submit_button')));
      await tester.pumpAndSettle();

      expect(backend.lastAddedClubId, 'club_yoseikan');
      expect(backend.lastAddedIdentifier, 'newparent@example.com');
      expect(find.text('New Parent'), findsOneWidget);
      expect(find.textContaining('Alice Chen, Ben Chen'), findsOneWidget);

      // Search filters user accounts list
      await tester.enterText(
        find.byKey(const Key('user_accounts_search_field')),
        'parent',
      );
      await tester.pumpAndSettle();
      expect(find.text('Head Sensei'), findsNothing);
      expect(find.text('New Parent'), findsOneWidget);

      // Edit per-Member checkbox to unlink Ben Chen (m2) while keeping Alice Chen (m1)
      await tester.tap(find.byKey(const Key('edit_user_uid_parent')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('member_checkbox_m2')));
      await tester.tap(find.byKey(const Key('save_user_access_button')));
      await tester.pumpAndSettle();
      expect(backend.lastUpdatedClubId, 'club_yoseikan');
      expect(find.text('Linked Members: Alice Chen'), findsOneWidget);
    });

    testWidgets('SettingsScreen shows Manage User Accounts & Access button for Supabase Club Admins', (tester) async {
      final backend = FakeClubAdminAuthBackend(
        session: _adminSession,
        clubs: const [
          ClubMembership(
            clubId: 'club_yoseikan',
            clubName: 'Yoseikan Honbu',
            clubSlug: 'yoseikan-honbu',
            joinCode: 'JOIN2026',
            roles: [Role.admin],
          ),
        ],
        clubUsersByClubId: const {},
        globalAccountsByIdentifier: const {},
      );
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

      expect(
        find.byKey(const Key('settings_manage_users_button')),
        findsOneWidget,
      );
    });

    test('Retired PHP/MySQL artifacts are removed and build_web_bundle.sh outputs a pure static /dojo/ bundle', () {
      expect(Directory('server').existsSync(), isFalse);
      expect(File('compose.yaml').existsSync(), isFalse);
      expect(File('test/server_auth_contract_test.dart').existsSync(), isFalse);
      expect(File('test/server_sync_contract_test.dart').existsSync(), isFalse);

      final buildScript = File('scripts/build_web_bundle.sh').readAsStringSync();
      expect(buildScript, contains('--base-href'));
      expect(buildScript, contains('SUPABASE_URL'));
      expect(buildScript, contains('SUPABASE_ANON_KEY'));
      expect(buildScript, contains('RewriteEngine Off'));
      expect(buildScript, isNot(contains('server/api')));
      expect(buildScript, isNot(contains('.php')));
    });
  });
}
