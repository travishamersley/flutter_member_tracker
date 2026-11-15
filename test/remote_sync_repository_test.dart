import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const biometricChannel = MethodChannel('plugins.flutter.io/local_auth');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(biometricChannel, (call) async => false);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(biometricChannel, null);
  });

  Future<AuthService> createSignedInAuthService({
    required http.Client client,
    bool isWeb = false,
  }) async {
    final auth = AuthService(
      httpClient: client,
      isWeb: isWeb,
    );
    await auth.init();
    await auth.setServerUrl('https://dojo.example.com/api');
    await auth.login(username: 'admin', password: 'secret');
    return auth;
  }

  Member makeMember({
    required String id,
    required String firstName,
    String lastName = 'Doe',
    required DateTime updatedAt,
    DateTime? deletedAt,
  }) {
    return Member(
      id: id,
      firstName: firstName,
      lastName: lastName,
      address: '1 Dojo Way',
      email: '${firstName.toLowerCase()}@example.com',
      dob: DateTime(1995, 5, 10),
      mobile: '0400000000',
      homePhone: '',
      emergencyContact: 'ICE',
      medicalHistory: MedicalHistory(),
      hasBeenSuspended: false,
      heardAbout: 'Web',
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }

  group('RemoteClubRepository', () {
    test('loadSnapshot sends GET with bearer token and parses UTC snapshot into local DateTimes', () async {
      String? capturedAuthHeader;
      String? capturedMethod;
      Uri? capturedUri;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_123',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'admin@example.com',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        capturedMethod = request.method;
        capturedUri = request.url;
        capturedAuthHeader = request.headers['Authorization'];
        return http.Response(
          jsonEncode({
            'version': 2,
            'members': [
              makeMember(
                id: 'm1',
                firstName: 'Alice',
                updatedAt: DateTime.utc(2026, 6, 1, 12, 0),
              ).toJson()
                ..['updatedAt'] = '2026-06-01T12:00:00.000000Z'
                ..['dob'] = '1995-05-10T00:00:00.000000Z',
            ],
            'transactions': [],
            'attendance': [],
            'classSessions': [],
            'gradeLevels': [],
            'studentGrades': [],
            'priceRules': [],
            'consentDocumentText': 'Waiver v2',
            'consentDocumentUpdatedAt': '2026-06-01T10:00:00.000000Z',
          }),
          200,
        );
      });

      final auth = await createSignedInAuthService(client: mockClient);
      final repo = RemoteClubRepository(authService: auth, client: mockClient);

      final snapshot = await repo.loadSnapshot();

      expect(capturedMethod, 'GET');
      expect(capturedUri.toString(), 'https://dojo.example.com/api/sync.php');
      expect(capturedAuthHeader, 'Bearer tok_123');
      expect(snapshot.members.single.firstName, 'Alice');
      expect(
        snapshot.members.single.updatedAt.isAtSameMomentAs(
          DateTime.utc(2026, 6, 1, 12, 0),
        ),
        isTrue,
      );
      expect(snapshot.consentDocumentText, 'Waiver v2');
    });

    test('saveSnapshot posts UTC timestamps and returns authoritative snapshot', () async {
      Map<String, dynamic>? postedBody;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_456',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'admin@example.com',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        postedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'version': 2,
            'members': [
              ...(postedBody!['members'] as List),
              makeMember(
                id: 'm_server',
                firstName: 'ServerBob',
                updatedAt: DateTime.utc(2026, 6, 2, 12, 0),
              ).toJson()
                ..['updatedAt'] = '2026-06-02T12:00:00.000000Z',
            ],
            'transactions': [],
            'attendance': [],
            'classSessions': [],
            'gradeLevels': [],
            'studentGrades': [],
            'priceRules': [],
          }),
          200,
        );
      });

      final auth = await createSignedInAuthService(client: mockClient);
      final repo = RemoteClubRepository(authService: auth, client: mockClient);

      final localSnapshot = ClubSnapshot(
        members: [
          makeMember(
            id: 'm1',
            firstName: 'LocalAlice',
            updatedAt: DateTime(2026, 6, 1, 9, 30),
          ),
        ],
      );

      final returned = await repo.pushAndPullSnapshot(localSnapshot);

      expect(postedBody, isNotNull);
      final postedMemberUpdatedAt =
          ((postedBody!['members'] as List).first as Map)['updatedAt'] as String;
      expect(postedMemberUpdatedAt, endsWith('Z'));
      expect(returned.members.map((m) => m.id), containsAll(['m1', 'm_server']));
    });
  });

  group('SyncingClubRepository & ClubController', () {
    test('native mode stays offline-first and merges tombstones + newer remote updates on sync()', () async {
      final serverDb = <String, dynamic>{
        'version': 2,
        'members': [
          makeMember(
            id: 'm_edit',
            firstName: 'ServerNewer',
            updatedAt: DateTime.utc(2026, 6, 5, 12, 0),
          ).toJson()
            ..['updatedAt'] = '2026-06-05T12:00:00.000000Z',
          makeMember(
            id: 'm_keep',
            firstName: 'Unchanged',
            updatedAt: DateTime.utc(2026, 6, 1, 12, 0),
          ).toJson()
            ..['updatedAt'] = '2026-06-01T12:00:00.000000Z',
        ],
        'transactions': [],
        'attendance': [],
        'classSessions': [],
        'gradeLevels': [],
        'studentGrades': [],
        'priceRules': [],
      };
      int syncRequests = 0;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_native',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'admin@example.com',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/sync.php')) {
          syncRequests++;
          if (request.method == 'GET') {
            return http.Response(jsonEncode(serverDb), 200);
          }
          if (request.method == 'POST') {
            final incoming = jsonDecode(request.body) as Map<String, dynamic>;
            // Server stores merged members for test verification
            serverDb['members'] = incoming['members'];
            return http.Response(jsonEncode(serverDb), 200);
          }
        }
        return http.Response('Not found', 404);
      });

      final auth = await createSignedInAuthService(client: mockClient, isWeb: false);
      final localRepo = InMemoryClubRepository(
        ClubSnapshot(
          members: [
            makeMember(
              id: 'm_edit',
              firstName: 'LocalStale',
              updatedAt: DateTime.utc(2026, 6, 1, 12, 0),
            ),
            makeMember(
              id: 'm_keep',
              firstName: 'LocalDeleted',
              updatedAt: DateTime.utc(2026, 6, 1, 12, 0),
              deletedAt: DateTime.utc(2026, 6, 6, 8, 0),
            ),
          ],
        ),
      );
      final remoteRepo = RemoteClubRepository(authService: auth, client: mockClient);
      final syncingRepo = SyncingClubRepository(
        localRepository: localRepo,
        remoteRepository: remoteRepo,
        authService: auth,
      );

      // Local load must NOT require network sync requests.
      final localLoaded = await syncingRepo.loadSnapshot();
      expect(syncRequests, 0);
      expect(localLoaded.activeMembers.map((m) => m.id), ['m_edit']);

      // Explicit sync merges local + server and persists back to localRepo.
      final merged = await syncingRepo.sync();
      expect(syncRequests, greaterThanOrEqualTo(1));
      expect(
        merged.activeMembers.singleWhere((m) => m.id == 'm_edit').firstName,
        'ServerNewer',
      );
      expect(
        merged.members.singleWhere((m) => m.id == 'm_keep').deletedAt,
        isNotNull,
      );
      final savedLocal = await localRepo.loadSnapshot();
      expect(
        savedLocal.activeMembers.singleWhere((m) => m.id == 'm_edit').firstName,
        'ServerNewer',
      );
    });

    test('web mode persists and loads directly from RemoteClubRepository', () async {
      bool localTouched = false;
      final serverDb = <String, dynamic>{
        'version': 2,
        'members': [
          makeMember(
            id: 'm_web',
            firstName: 'WebMember',
            updatedAt: DateTime.utc(2026, 6, 5, 12, 0),
          ).toJson()
            ..['updatedAt'] = '2026-06-05T12:00:00.000000Z',
        ],
        'transactions': [],
        'attendance': [],
        'classSessions': [],
        'gradeLevels': [],
        'studentGrades': [],
        'priceRules': [],
      };
      int postCount = 0;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_web',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'admin@example.com',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/sync.php')) {
          if (request.method == 'GET') {
            return http.Response(jsonEncode(serverDb), 200);
          }
          if (request.method == 'POST') {
            postCount++;
            final incoming = jsonDecode(request.body) as Map<String, dynamic>;
            serverDb['members'] = incoming['members'];
            return http.Response(jsonEncode(serverDb), 200);
          }
        }
        return http.Response('Not found', 404);
      });

      final auth = await createSignedInAuthService(client: mockClient, isWeb: true);
      final localSpy = _SpyClubRepository(() => localTouched = true);
      final remoteRepo = RemoteClubRepository(authService: auth, client: mockClient);
      final syncingRepo = SyncingClubRepository(
        localRepository: localSpy,
        remoteRepository: remoteRepo,
        authService: auth,
      );

      final loaded = await syncingRepo.loadSnapshot();
      expect(loaded.activeMembers.single.firstName, 'WebMember');
      expect(localTouched, isFalse);

      await syncingRepo.saveSnapshot(loaded);
      expect(postCount, 1);
      expect(localTouched, isFalse);
    });

    test('ClubController syncWithServer updates state and records syncError without losing local data on failure', () async {
      bool shouldFailSync = true;
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_ctrl',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'admin@example.com',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (shouldFailSync) {
          return http.Response(jsonEncode({'error': 'Server offline'}), 503);
        }
        final remoteMemberJson = makeMember(
          id: 'm_remote',
          firstName: 'SyncedKim',
          updatedAt: DateTime.utc(2026, 6, 8, 12, 0),
        ).toJson()
          ..['updatedAt'] = '2026-06-08T12:00:00.000000Z';
        final mergedMembers = <dynamic>[remoteMemberJson];
        if (request.method == 'POST') {
          final posted = jsonDecode(request.body) as Map<String, dynamic>;
          mergedMembers
            ..clear()
            ..addAll(posted['members'] as List);
        }
        return http.Response(
          jsonEncode({
            'version': 2,
            'members': mergedMembers,
            'transactions': [],
            'attendance': [],
            'classSessions': [],
            'gradeLevels': [],
            'studentGrades': [],
            'priceRules': [],
          }),
          200,
        );
      });

      final auth = await createSignedInAuthService(client: mockClient, isWeb: false);
      final localRepo = InMemoryClubRepository(
        ClubSnapshot(
          members: [
            makeMember(
              id: 'm_local',
              firstName: 'LocalStay',
              updatedAt: DateTime.utc(2026, 6, 7, 12, 0),
            ),
          ],
        ),
      );
      final syncingRepo = SyncingClubRepository(
        localRepository: localRepo,
        remoteRepository: RemoteClubRepository(authService: auth, client: mockClient),
        authService: auth,
      );
      final controller = ClubController(
        repository: syncingRepo,
        authService: auth,
      );
      await controller.init();
      expect(controller.members.single.firstName, 'LocalStay');

      // Failed manual sync keeps local data and surfaces syncError.
      await controller.syncWithServer();
      expect(controller.members.single.firstName, 'LocalStay');
      expect(controller.syncError, isNotNull);
      expect(controller.isSyncing, isFalse);

      // Recovery sync succeeds and clears syncError.
      shouldFailSync = false;
      await controller.syncWithServer();
      expect(controller.syncError, isNull);
      expect(controller.lastSyncedAt, isNotNull);
      expect(controller.members.map((m) => m.id), containsAll(['m_local', 'm_remote']));
    });
  });

  group('DashboardScreen sync UI', () {
    testWidgets('shows Sync Now control and triggers controller.syncWithServer when tapped', (tester) async {
      int postCount = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_ui',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'admin@example.com',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/sync.php')) {
          if (request.method == 'POST') postCount++;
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

      final auth = await createSignedInAuthService(client: mockClient, isWeb: false);
      final syncingRepo = SyncingClubRepository(
        localRepository: InMemoryClubRepository(),
        remoteRepository: RemoteClubRepository(authService: auth, client: mockClient),
        authService: auth,
      );
      final controller = ClubController(
        repository: syncingRepo,
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      final syncBtn = find.byKey(const Key('dashboard_sync_now_button'));
      expect(syncBtn, findsOneWidget);

      await tester.tap(syncBtn);
      await tester.pumpAndSettle();

      expect(postCount, greaterThanOrEqualTo(1));
      expect(controller.lastSyncedAt, isNotNull);
    });
  });
}

class _SpyClubRepository implements ClubRepository {
  final VoidCallback onTouched;
  _SpyClubRepository(this.onTouched);

  @override
  Future<ClubSnapshot> loadSnapshot() async {
    onTouched();
    return ClubSnapshot();
  }

  @override
  Future<void> saveSnapshot(ClubSnapshot snapshot) async {
    onTouched();
  }
}
