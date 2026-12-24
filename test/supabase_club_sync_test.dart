import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_archive_codec.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
import 'package:membership_tracker/services/supabase_club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthBackend implements AuthBackend {
  final AuthSessionSnapshot _session;
  final List<ClubMembership> _clubs;
  final StreamController<AuthStateChange> _controller =
      StreamController<AuthStateChange>.broadcast();

  _FakeAuthBackend(this._session, this._clubs);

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
  Future<ClubMembership> createClub({required String name, String? slug}) =>
      throw UnimplementedError();

  @override
  Future<ClubMembership> joinClubByCode(String joinCode) =>
      throw UnimplementedError();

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

/// In-memory Postgres-like store with optional strict RLS simulation for tests.
class FakeSupabaseSnapshotStore implements SupabaseSnapshotStore {
  final Map<String, List<Map<String, dynamic>>> tables = {
    'members': [],
    'class_sessions': [],
    'grade_levels': [],
    'price_rules': [],
    'transactions': [],
    'class_attendance': [],
    'student_grades': [],
    'club_settings': [],
  };

  bool simulateOffline = false;
  bool enforceMemberRls = false;
  final Set<String> memberAllowedIds = {};
  final List<String> writeLog = [];

  static const Set<String> _protectedMemberColumns = {
    'club_id',
    'id',
    'first_name',
    'last_name',
    'dob',
    'heard_about',
    'has_been_suspended',
    'suspended_details',
    'family_group_id',
    'deleted_at',
  };

  void _checkOnline() {
    if (simulateOffline) {
      throw SyncException('Network unavailable', statusCode: 503);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> selectByClub(
    String table,
    String clubId, {
    String? orderBy,
  }) async {
    _checkOnline();
    final rows = (tables[table] ?? const [])
        .where((r) => r['club_id'] == clubId)
        .where((r) {
          if (!enforceMemberRls) return true;
          if (table == 'members') {
            return memberAllowedIds.contains(r['id']);
          }
          if (table == 'transactions' ||
              table == 'class_attendance' ||
              table == 'student_grades') {
            return memberAllowedIds.contains(r['member_id']);
          }
          if (table == 'club_settings') {
            // Mirrors RLS policy: non-Admin Members can only read setting_key = 'consent_document'
            return r['setting_key'] == 'consent_document';
          }
          return true;
        })
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
    if (orderBy != null) {
      rows.sort((a, b) {
        final av = a[orderBy];
        final bv = b[orderBy];
        if (av is Comparable && bv is Comparable) return av.compareTo(bv);
        return 0;
      });
    }
    return rows;
  }

  @override
  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> rows, {
    required String onConflict,
  }) async {
    _checkOnline();
    if (rows.isEmpty) return;
    if (enforceMemberRls) {
      throw SyncException(
        'RLS violation: non-Admin cannot upsert $table',
        statusCode: 403,
      );
    }
    writeLog.add('upsert:$table:${rows.length}');
    final keys = onConflict.split(',').map((k) => k.trim()).toList();
    final list = tables.putIfAbsent(table, () => []);
    for (final row in rows) {
      final idx = list.indexWhere(
        (existing) => keys.every((k) => existing[k] == row[k]),
      );
      if (idx >= 0) {
        list[idx] = Map<String, dynamic>.from(row);
      } else {
        list.add(Map<String, dynamic>.from(row));
      }
    }
  }

  @override
  Future<void> insertRow(String table, Map<String, dynamic> row) async {
    _checkOnline();
    if (enforceMemberRls && table != 'members') {
      throw SyncException(
        'RLS violation: non-Admin cannot insert into $table',
        statusCode: 403,
      );
    }
    writeLog.add('insert:$table:${row['id']}');
    final list = tables.putIfAbsent(table, () => []);
    list.add(Map<String, dynamic>.from(row));
    if (enforceMemberRls && table == 'members' && row['id'] != null) {
      // Mirrors trg_auto_grant_self_registered_member_access
      memberAllowedIds.add(row['id'].toString());
    }
  }

  @override
  Future<void> updateRow(
    String table,
    Map<String, dynamic> values, {
    required Map<String, dynamic> match,
  }) async {
    _checkOnline();
    if (enforceMemberRls) {
      if (table != 'members') {
        throw SyncException(
          'RLS violation: non-Admin cannot update $table',
          statusCode: 403,
        );
      }
      for (final col in values.keys) {
        if (_protectedMemberColumns.contains(col)) {
          throw SyncException(
            'RLS trigger violation: protected column $col cannot be modified by Member',
            statusCode: 403,
          );
        }
      }
      if (!memberAllowedIds.contains(match['id'])) {
        throw SyncException(
          'RLS violation: Member does not have access to ${match['id']}',
          statusCode: 403,
        );
      }
    }
    writeLog.add('update:$table:${match['id']}');
    final list = tables.putIfAbsent(table, () => []);
    for (final existing in list) {
      if (match.entries.every((e) => existing[e.key] == e.value)) {
        existing.addAll(values);
      }
    }
  }
}

Uint8List _buildLegacyPrePhpExcelBytes() {
  final excel = Excel.createExcel();
  excel.rename('Sheet1', 'Members');

  // Legacy 20-column Members sheet (NO UpdatedAt, NO DeletedAt, NO club_id)
  final membersSheet = excel['Members'];
  membersSheet.appendRow(
    [
      'ID',
      'FirstName',
      'LastName',
      'Address',
      'Email',
      'DOB',
      'Mobile',
      'HomePhone',
      'EmergencyContact',
      'MedicalHistory',
      'HasBeenSuspended',
      'SuspendedDetails',
      'HeardAbout',
      'LegalGuardian',
      'ConsentSigned',
      'FamilyGroupId',
      'ConsentSignaturePath',
      'ConsentPhotoPath',
      'ConsentDate',
      'ConsentDocText',
    ].map((h) => TextCellValue(h)).toList(),
  );
  membersSheet.appendRow(
    [
      'm_legacy_1',
      'Kenji',
      'Sato',
      '12 Dojo Lane',
      'kenji@example.com',
      '15/06/1998',
      '0400111222',
      '',
      'Mom 0400999888',
      '{}',
      'false',
      '',
      'Friend',
      '',
      'true',
      'fam_sato',
      '',
      '',
      '01/03/2025',
      'Legacy Waiver Text',
    ].map((v) => TextCellValue(v)).toList(),
  );

  // Legacy 5-column ClassSessions sheet (NO UpdatedAt, NO DeletedAt)
  final sessionsSheet = excel['ClassSessions'];
  sessionsSheet.appendRow(
    ['ID', 'Name', 'DateTime', 'IsCompleted', 'IsGrading']
        .map((h) => TextCellValue(h))
        .toList(),
  );
  sessionsSheet.appendRow(
    ['s_legacy_1', 'Tuesday Basics', '10/03/2025 18:00', 'true', 'false']
        .map((v) => TextCellValue(v))
        .toList(),
  );

  // Legacy 3-column GradeLevels sheet (NO UpdatedAt, NO DeletedAt)
  final gradesSheet = excel['GradeLevels'];
  gradesSheet.appendRow(
    ['ID', 'Name', 'Techniques'].map((h) => TextCellValue(h)).toList(),
  );
  gradesSheet.appendRow(
    ['g_legacy_1', 'White Belt', '["Ukemi","Oi Zuki"]']
        .map((v) => TextCellValue(v))
        .toList(),
  );

  // Legacy 7-column StudentGrades sheet (NO UpdatedAt, NO DeletedAt)
  final sgSheet = excel['StudentGrades'];
  sgSheet.appendRow(
    [
      'ID',
      'MemberID',
      'GradeID',
      'Date',
      'Notes',
      'AreasOfImprovement',
      'TechniqueRatings',
    ].map((h) => TextCellValue(h)).toList(),
  );
  sgSheet.appendRow(
    [
      'sg_legacy_1',
      'm_legacy_1',
      'g_legacy_1',
      '12/03/2025',
      'Solid form',
      'Keep guard up',
      '{"Ukemi":4}',
    ].map((v) => TextCellValue(v)).toList(),
  );

  // Legacy 3-column PriceRules sheet (NO UpdatedAt, NO DeletedAt)
  final prSheet = excel['PriceRules'];
  prSheet.appendRow(
    ['ID', 'Price', 'EffectiveDate'].map((h) => TextCellValue(h)).toList(),
  );
  prSheet.appendRow(
    ['pr_legacy_1', '12.50', '01/01/2025']
        .map((v) => TextCellValue(v))
        .toList(),
  );

  // Transactions & Attendance
  final txSheet = excel['Transactions'];
  txSheet.appendRow(
    ['ID', 'MemberID', 'Amount', 'Date', 'Description', 'ClassSessionID', 'Type']
        .map((h) => TextCellValue(h))
        .toList(),
  );
  txSheet.appendRow(
    [
      'tx_legacy_1',
      'm_legacy_1',
      '50.00',
      '10/03/2025',
      'Cash Payment',
      '',
      'payment',
    ].map((v) => TextCellValue(v)).toList(),
  );

  final attSheet = excel['Attendance'];
  attSheet.appendRow(
    ['ID', 'MemberID', 'Date', 'ClassType', 'ClassSessionID', 'IsGrading']
        .map((h) => TextCellValue(h))
        .toList(),
  );
  attSheet.appendRow(
    [
      'att_legacy_1',
      'm_legacy_1',
      '10/03/2025 18:00',
      'Tuesday Basics',
      's_legacy_1',
      'false',
    ].map((v) => TextCellValue(v)).toList(),
  );

  return Uint8List.fromList(excel.encode()!);
}

const _adminSession = AuthSessionSnapshot(
  accessToken: 'sb_admin_tok',
  userId: 'uid_admin',
  email: 'sensei@yoseikan.com.au',
  displayName: 'Sensei',
  provider: 'google',
  amrMethods: ['oauth'],
  assuranceLevel: MfaAssuranceLevel.aal1,
);

const _memberSession = AuthSessionSnapshot(
  accessToken: 'sb_member_tok',
  userId: 'uid_member',
  email: 'student@yoseikan.com.au',
  displayName: 'Student',
  provider: 'google',
  amrMethods: ['oauth'],
  assuranceLevel: MfaAssuranceLevel.aal1,
);

Member _makeMember({
  required String id,
  required String firstName,
  required String lastName,
  DateTime? dob,
  String address = '',
  String email = '',
  String mobile = '',
  bool consentSigned = false,
  DateTime? consentDate,
  DateTime? updatedAt,
}) => Member(
  id: id,
  firstName: firstName,
  lastName: lastName,
  address: address,
  email: email,
  dob: dob ?? DateTime(2000, 1, 1),
  mobile: mobile,
  emergencyContact: 'Parent 0400000000',
  medicalHistory: MedicalHistory(),
  heardAbout: 'Web',
  consentSigned: consentSigned,
  consentDate: consentDate,
  updatedAt: updatedAt,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Supabase Multi-Tenant Club Snapshot Sync (#14)', () {
    test('Admin snapshot sync scopes all 8 tables strictly to active club_id and enforces updated_at LWW', () async {
      final store = FakeSupabaseSnapshotStore();
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_alpha',
          clubName: 'Alpha Dojo',
          clubSlug: 'alpha-dojo',
          roles: [Role.admin],
        ),
        ClubMembership(
          clubId: 'club_beta',
          clubName: 'Beta Dojo',
          clubSlug: 'beta-dojo',
          roles: [Role.admin],
        ),
      ]);
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      final repo = SupabaseClubRepository(authService: auth, store: store);

      final t1 = DateTime(2026, 3, 1, 10, 0);
      final t2 = DateTime(2026, 3, 2, 10, 0);

      final alphaSnapshot = ClubSnapshot(
        members: [
          _makeMember(
            id: 'm1',
            firstName: 'Alpha',
            lastName: 'Student',
            dob: DateTime(2000, 1, 1),
            updatedAt: t2,
          ),
        ],
        classSessions: [
          ClassSession(
            id: 's1',
            name: 'Alpha Class',
            dateTime: t1,
            updatedAt: t2,
          ),
        ],
        gradeLevels: [
          GradeLevel(
            id: 'g1',
            name: 'White Belt',
            techniques: const ['Ukemi'],
            updatedAt: t2,
          ),
        ],
        priceRules: [
          PriceRule(id: 'pr1', price: 15.0, effectiveDate: t1, updatedAt: t2),
        ],
        transactions: [
          Transaction(
            id: 'tx1',
            memberId: 'm1',
            amount: 30.0,
            date: t1,
            description: 'Cash',
            type: TransactionType.payment,
          ),
        ],
        attendance: [
          ClassAttendance(
            id: 'att1',
            memberId: 'm1',
            date: t1,
            classSessionId: 's1',
          ),
        ],
        studentGrades: [
          StudentGrade(
            id: 'sg1',
            memberId: 'm1',
            gradeId: 'g1',
            date: t1,
            notes: 'Good',
            techniqueRatings: const {'Ukemi': 'Pass'},
            updatedAt: t2,
          ),
        ],
        consentDocumentText: 'Alpha Custom Waiver',
        consentDocumentUpdatedAt: t2,
      );

      final pulledAlpha = await repo.pushAndPullSnapshot(alphaSnapshot);
      expect(pulledAlpha.members.single.firstName, 'Alpha');
      expect(pulledAlpha.consentDocumentText, 'Alpha Custom Waiver');

      // Stale local write (t1 < t2) must NOT overwrite newer server record
      final staleAlpha = ClubSnapshot(
        members: [
          _makeMember(
            id: 'm1',
            firstName: 'Stale Name',
            lastName: 'Student',
            dob: DateTime(2000, 1, 1),
            updatedAt: t1,
          ),
        ],
      );
      final afterStale = await repo.pushAndPullSnapshot(staleAlpha);
      expect(afterStale.members.single.firstName, 'Alpha');

      // Switch to Beta Dojo: even with identical ID 'm1', clubs stay 100% isolated
      await auth.selectClub('club_beta');
      final betaInitial = await repo.loadSnapshot();
      expect(betaInitial.members, isEmpty);

      await repo.pushAndPullSnapshot(
        ClubSnapshot(
          members: [
            _makeMember(
              id: 'm1',
              firstName: 'Beta',
              lastName: 'Student',
              dob: DateTime(2001, 2, 2),
              updatedAt: t2,
            ),
          ],
        ),
      );

      expect(store.tables['members']!.length, 2);
      await auth.selectClub('club_alpha');
      expect((await repo.loadSnapshot()).members.single.firstName, 'Alpha');
    });

    test('LocalClubRepository isolates native disk cache per club_id without cross-club leakage', () async {
      final tempDir = await Directory.systemTemp.createTemp('club_cache_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      String? activeClubId = 'club_one';
      final localRepo = LocalClubRepository(
        directoryProvider: () async => tempDir,
        useWebPrefs: false,
        clubIdProvider: () => activeClubId,
      );

      await localRepo.saveSnapshot(
        ClubSnapshot(
          members: [
            _makeMember(
              id: 'm1',
              firstName: 'ClubOne',
              lastName: 'Member',
              dob: DateTime(2000, 1, 1),
            ),
          ],
        ),
      );

      // Verify file is stored inside clubs/club_one/club_snapshot.json
      expect(
        await File('${tempDir.path}/clubs/club_one/club_snapshot.json').exists(),
        isTrue,
      );

      // Switch to Club Two -> completely isolated empty snapshot
      activeClubId = 'club_two';
      expect((await localRepo.loadSnapshot()).members, isEmpty);

      await localRepo.saveSnapshot(
        ClubSnapshot(
          members: [
            _makeMember(
              id: 'm1',
              firstName: 'ClubTwo',
              lastName: 'Member',
              dob: DateTime(2002, 2, 2),
            ),
          ],
        ),
      );

      // Switch back to Club One -> still has ClubOne Member
      activeClubId = 'club_one';
      expect((await localRepo.loadSnapshot()).members.single.firstName, 'ClubOne');

      // Standalone mode (clubId == null) uses root club_snapshot.json
      activeClubId = null;
      expect((await localRepo.loadSnapshot()).members, isEmpty);
    });

    test('Native offline-first sync saves locally while offline and merges bidirectionally once online', () async {
      final tempDir = await Directory.systemTemp.createTemp('offline_sync_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final store = FakeSupabaseSnapshotStore();
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_native',
          clubName: 'Native Dojo',
          clubSlug: 'native-dojo',
          roles: [Role.admin],
        ),
      ]);
      addTearDown(backend.dispose);

      final auth = AuthService(
        isWeb: false,
        authBackend: backend,
        biometricAuthenticator: () async => true,
      );
      await auth.init();
      await auth.unlockWithBiometrics();

      final localRepo = LocalClubRepository(
        directoryProvider: () async => tempDir,
        useWebPrefs: false,
        clubIdProvider: () => auth.activeClubId,
      );
      final remoteRepo = SupabaseClubRepository(authService: auth, store: store);
      final syncingRepo = SyncingClubRepository(
        localRepository: localRepo,
        remoteRepository: remoteRepo,
        authService: auth,
      );

      final controller = ClubController(
        repository: syncingRepo,
        authService: auth,
      );
      await controller.init();

      // Seed a remote member created by another device
      store.tables['members']!.add({
        'club_id': 'club_native',
        'id': 'm_remote',
        'first_name': 'Remote',
        'last_name': 'Student',
        'address': '',
        'email': '',
        'dob': DateTime(1999, 5, 5).toUtc().toIso8601String(),
        'mobile': '',
        'home_phone': '',
        'emergency_contact': '',
        'medical_history': <String, dynamic>{},
        'has_been_suspended': false,
        'heard_about': '',
        'consent_signed': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'deleted_at': null,
      });

      // Go offline -> add a local member (succeeds locally, sync fails gracefully)
      store.simulateOffline = true;
      await controller.addMemberObj(
        _makeMember(
          id: 'm_offline',
          firstName: 'Offline',
          lastName: 'Student',
          dob: DateTime(2001, 4, 4),
        ),
      );
      await controller.syncWithServer();
      expect(controller.syncError, isNotNull);
      expect(controller.members.map((m) => m.id), contains('m_offline'));

      // Come back online -> bidirectional sync merges both m_offline and m_remote
      store.simulateOffline = false;
      await controller.syncWithServer();
      expect(controller.syncError, isNull);
      expect(
        controller.members.map((m) => m.id).toSet(),
        equals({'m_offline', 'm_remote'}),
      );
      expect(store.tables['members']!.map((r) => r['id']).toSet(), {
        'm_offline',
        'm_remote',
      });

      // Soft-deleting a member locally propagates deleted_at tombstone to Supabase Postgres
      await controller.deleteMember('m_offline');
      await controller.syncWithServer();
      expect(controller.members.map((m) => m.id), equals(['m_remote']));
      final deletedRow = store.tables['members']!.firstWhere(
        (r) => r['id'] == 'm_offline',
      );
      expect(deletedRow['deleted_at'], isNotNull);
    });

    test('Flutter Web persists mutations directly to Supabase Postgres without local cache', () async {
      final store = FakeSupabaseSnapshotStore();
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_web',
          clubName: 'Web Dojo',
          clubSlug: 'web-dojo',
          roles: [Role.admin],
        ),
      ]);
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      final remoteRepo = SupabaseClubRepository(authService: auth, store: store);
      final syncingRepo = SyncingClubRepository(
        localRepository: InMemoryClubRepository(),
        remoteRepository: remoteRepo,
        authService: auth,
      );

      final controller = ClubController(
        repository: syncingRepo,
        authService: auth,
      );
      await controller.init();

      await controller.addMemberObj(
        _makeMember(
          id: 'm_web_1',
          firstName: 'Web',
          lastName: 'User',
          dob: DateTime(2000, 8, 8),
        ),
      );

      expect(store.tables['members']!.length, 1);
      expect(store.tables['members']!.single['club_id'], 'club_web');
      expect(store.tables['members']!.single['id'], 'm_web_1');
    });

    test('Member role self-registration and contact/waiver updates succeed under strict RLS without writing admin tables', () async {
      final store = FakeSupabaseSnapshotStore()..enforceMemberRls = true;
      final backend = _FakeAuthBackend(_memberSession, const [
        ClubMembership(
          clubId: 'club_rls',
          clubName: 'RLS Dojo',
          clubSlug: 'rls-dojo',
          roles: [Role.member],
          linkedMemberIds: ['m_self'],
        ),
      ]);
      addTearDown(backend.dispose);

      final t0 = DateTime(2026, 1, 1);
      final t1 = DateTime(2026, 2, 1);
      store.memberAllowedIds.add('m_self');
      store.tables['club_settings']!.add({
        'club_id': 'club_rls',
        'setting_key': 'consent_document',
        'setting_value': 'Club Custom RLS Waiver',
        'updated_at': t0.toUtc().toIso8601String(),
        'deleted_at': null,
      });
      store.tables['members']!.add({
        'club_id': 'club_rls',
        'id': 'm_other_student',
        'first_name': 'Hidden',
        'last_name': 'Student',
        'address': 'Secret St',
        'email': 'other@yoseikan.com.au',
        'dob': DateTime(1992, 1, 1).toUtc().toIso8601String(),
        'mobile': '0499999999',
        'home_phone': '',
        'emergency_contact': '',
        'medical_history': <String, dynamic>{},
        'has_been_suspended': false,
        'heard_about': 'Web',
        'consent_signed': false,
        'updated_at': t0.toUtc().toIso8601String(),
        'deleted_at': null,
      });
      store.tables['members']!.add({
        'club_id': 'club_rls',
        'id': 'm_self',
        'first_name': 'Sam',
        'last_name': 'Student',
        'address': 'Old Street',
        'email': 'student@yoseikan.com.au',
        'dob': DateTime(1995, 3, 3).toUtc().toIso8601String(),
        'mobile': '0400000000',
        'home_phone': '',
        'emergency_contact': '',
        'medical_history': <String, dynamic>{},
        'has_been_suspended': false,
        'heard_about': 'Web',
        'consent_signed': false,
        'updated_at': t0.toUtc().toIso8601String(),
        'deleted_at': null,
      });

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      final repo = SupabaseClubRepository(authService: auth, store: store);

      // Update own editable fields + self-register a family member
      final updated = await repo.pushAndPullSnapshot(
        ClubSnapshot(
          members: [
            _makeMember(
              id: 'm_self',
              firstName: 'Sam',
              lastName: 'Student',
              address: '99 New Ave',
              email: 'student@yoseikan.com.au',
              dob: DateTime(1995, 3, 3),
              mobile: '0411222333',
              consentSigned: true,
              consentDate: t1,
              updatedAt: t1,
            ),
            _makeMember(
              id: 'm_child',
              firstName: 'Mia',
              lastName: 'Student',
              dob: DateTime(2016, 6, 6),
              updatedAt: t1,
            ),
          ],
          // Even if snapshot carries default price rules, Member sync must NOT try to upsert them
          priceRules: ClubSnapshot.defaultPriceRules(),
        ),
      );

      expect(updated.members.length, 2);
      expect(updated.members.any((m) => m.id == 'm_other_student'), isFalse);
      expect(updated.consentDocumentText, 'Club Custom RLS Waiver');
      final selfAfter = updated.members.firstWhere((m) => m.id == 'm_self');
      expect(selfAfter.address, '99 New Ave');
      expect(selfAfter.mobile, '0411222333');
      expect(selfAfter.consentSigned, isTrue);
      expect(updated.members.any((m) => m.id == 'm_child'), isTrue);
      expect(store.writeLog, contains('update:members:m_self'));
      expect(store.writeLog, contains('insert:members:m_child'));
      expect(
        store.writeLog.where((entry) => entry.startsWith('upsert:')),
        isEmpty,
      );
    });

    test('Legacy pre-PHP .xlsx import loads all entities into active Supabase Club and exports compatibly', () async {
      final store = FakeSupabaseSnapshotStore();
      // Pre-populate another Club with the exact same legacy ID to prove composite (club_id, id) isolation
      store.tables['members']!.add({
        'club_id': 'club_other',
        'id': 'm_legacy_1',
        'first_name': 'OtherClub',
        'last_name': 'Person',
        'address': '',
        'email': '',
        'dob': DateTime(1990, 1, 1).toUtc().toIso8601String(),
        'mobile': '',
        'home_phone': '',
        'emergency_contact': '',
        'medical_history': <String, dynamic>{},
        'has_been_suspended': false,
        'heard_about': '',
        'consent_signed': false,
        'updated_at': DateTime(2025, 1, 1).toUtc().toIso8601String(),
        'deleted_at': null,
      });

      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_import',
          clubName: 'Imported Dojo',
          clubSlug: 'imported-dojo',
          roles: [Role.admin],
        ),
      ]);
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      final remoteRepo = SupabaseClubRepository(authService: auth, store: store);
      final syncingRepo = SyncingClubRepository(
        localRepository: InMemoryClubRepository(),
        remoteRepository: remoteRepo,
        authService: auth,
      );

      final controller = ClubController(
        repository: syncingRepo,
        authService: auth,
      );
      await controller.init();

      final legacyBytes = _buildLegacyPrePhpExcelBytes();
      await controller.importArchiveBytes(
        legacyBytes,
        fileName: 'pre_php_backup.xlsx',
      );

      // Verify all legacy entities synced strictly into club_import
      final importedMembers = store.tables['members']!
          .where((r) => r['club_id'] == 'club_import')
          .toList();
      expect(importedMembers.length, 1);
      expect(importedMembers.single['id'], 'm_legacy_1');
      expect(importedMembers.single['first_name'], 'Kenji');
      expect(importedMembers.single['family_group_id'], 'fam_sato');
      expect(
        store.tables['class_sessions']!
            .where((r) => r['club_id'] == 'club_import')
            .length,
        1,
      );
      expect(
        store.tables['grade_levels']!
            .where((r) => r['club_id'] == 'club_import')
            .length,
        1,
      );
      expect(
        store.tables['student_grades']!
            .where((r) => r['club_id'] == 'club_import')
            .length,
        1,
      );
      expect(
        store.tables['price_rules']!.any(
          (r) =>
              r['club_id'] == 'club_import' &&
              r['id'] == 'pr_legacy_1' &&
              r['price'] == 12.5,
        ),
        isTrue,
      );
      expect(
        store.tables['transactions']!
            .where((r) => r['club_id'] == 'club_import')
            .length,
        1,
      );
      expect(
        store.tables['class_attendance']!
            .where((r) => r['club_id'] == 'club_import')
            .length,
        1,
      );

      // Other club's identical ID row remained untouched
      final otherMember = store.tables['members']!.firstWhere(
        (r) => r['club_id'] == 'club_other',
      );
      expect(otherMember['first_name'], 'OtherClub');

      // Export back to .xlsx and verify full round-trip compatibility
      final codec = ClubArchiveCodec();
      final exportedBytes = codec.encodeExcel(await remoteRepo.loadSnapshot());
      final roundTripped = codec.decodeExcel(exportedBytes);
      expect(roundTripped.members.single.firstName, 'Kenji');
      expect(roundTripped.classSessions.single.name, 'Tuesday Basics');
      expect(roundTripped.gradeLevels.single.name, 'White Belt');
      expect(roundTripped.studentGrades.single.notes, 'Solid form');
      expect(roundTripped.transactions.single.amount, 50.0);
      expect(roundTripped.attendance.single.classSessionId, 's_legacy_1');
    });
  });
}
