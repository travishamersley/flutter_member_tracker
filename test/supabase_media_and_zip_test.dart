import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_archive_codec.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/media_service.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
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

class FakeClubMediaStorage implements ClubMediaStorage {
  final Map<String, Uint8List> objects = {};
  final Map<String, String> contentTypes = {};
  final List<String> signedUrlRequests = [];
  int? lastExpiresInSeconds;
  bool simulateOffline = false;

  @override
  Future<void> uploadBinary({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
  }) async {
    if (simulateOffline) {
      throw MediaException('Storage offline', statusCode: 503);
    }
    objects['$bucket/$path'] = Uint8List.fromList(bytes);
    contentTypes['$bucket/$path'] = contentType;
  }

  @override
  Future<String> createSignedUrl({
    required String bucket,
    required String path,
    required int expiresInSeconds,
  }) async {
    if (simulateOffline) {
      throw MediaException('Storage offline', statusCode: 503);
    }
    final key = '$bucket/$path';
    signedUrlRequests.add(key);
    lastExpiresInSeconds = expiresInSeconds;
    if (!objects.containsKey(key)) {
      throw MediaException('Object not found: $key', statusCode: 404);
    }
    return 'https://storage.supabase.test/signed/$key?token=shortlived';
  }

  http.Client createDownloadClient() => MockClient((request) async {
    if (request.url.host == 'storage.supabase.test' &&
        request.url.path.startsWith('/signed/')) {
      final key = request.url.path.substring('/signed/'.length);
      final data = objects[key];
      if (data != null) {
        return http.Response.bytes(
          data,
          200,
          headers: {'content-type': contentTypes[key] ?? 'application/octet-stream'},
        );
      }
    }
    return http.Response('Not found', 404);
  });
}

const _adminSession = AuthSessionSnapshot(
  accessToken: 'sb_tok_media',
  userId: 'uid_admin',
  email: 'sensei@yoseikan.com.au',
  displayName: 'Sensei',
  provider: 'google',
  amrMethods: ['oauth'],
  assuranceLevel: MfaAssuranceLevel.aal1,
);

final _pngSample = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

final _jpgSample = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Supabase Storage Private Consent Waiver Media & Zip Backups (#15)', () {
    test('uploads signature and photo to club-media/<club_id>/<member_id>/ and downloads via short-lived signed URL with per-club cache isolation', () async {
      final tempDir = await Directory.systemTemp.createTemp('sb_media_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = FakeClubMediaStorage();
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_alpha',
          clubName: 'Alpha Dojo',
          clubSlug: 'alpha',
          roles: [Role.admin],
        ),
        ClubMembership(
          clubId: 'club_beta',
          clubName: 'Beta Dojo',
          clubSlug: 'beta',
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

      final mediaService = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () async => tempDir,
        mediaStorage: storage,
      );

      final sigPath = await mediaService.saveMemberMedia(
        memberId: 'm1',
        kind: MemberMediaKind.signature,
        bytes: _pngSample,
      );
      final photoPath = await mediaService.saveMemberMedia(
        memberId: 'm1',
        kind: MemberMediaKind.photo,
        bytes: _jpgSample,
      );

      // Stored in private Supabase bucket under <club_id>/<member_id>/<kind>.<ext>
      expect(storage.objects['club-media/club_alpha/m1/signature.png'], _pngSample);
      expect(storage.contentTypes['club-media/club_alpha/m1/signature.png'], 'image/png');
      expect(storage.objects['club-media/club_alpha/m1/photo.jpg'], _jpgSample);
      expect(storage.contentTypes['club-media/club_alpha/m1/photo.jpg'], 'image/jpeg');
      expect(sigPath, contains('/clubs/club_alpha/member_media/'));
      expect(photoPath, contains('/clubs/club_alpha/member_media/'));

      // Fresh device (empty disk cache) downloads via short-lived signed URL
      final secondDir = await Directory.systemTemp.createTemp('sb_media_dev2_');
      addTearDown(() => secondDir.delete(recursive: true));
      final secondDeviceMedia = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () async => secondDir,
        mediaStorage: storage,
      );
      final downloaded = await secondDeviceMedia.loadMemberMedia(
        memberId: 'm1',
        kind: MemberMediaKind.signature,
      );
      expect(downloaded, _pngSample);
      expect(storage.signedUrlRequests, ['club-media/club_alpha/m1/signature.png']);
      expect(storage.lastExpiresInSeconds, MediaService.signedUrlExpirySeconds);

      // Switching to Club Beta with same memberId 'm1' does NOT return Club Alpha's cached media
      await auth.selectClub('club_beta');
      final betaResult = await mediaService.loadMemberMedia(
        memberId: 'm1',
        kind: MemberMediaKind.signature,
      );
      expect(betaResult, isNull);
    });

    test('persists offline pending uploads per Club across restarts and flushes only for the matching Club', () async {
      final tempDir = await Directory.systemTemp.createTemp('sb_media_queue_');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = FakeClubMediaStorage()..simulateOffline = true;
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_alpha',
          clubName: 'Alpha Dojo',
          clubSlug: 'alpha',
          roles: [Role.admin],
        ),
        ClubMembership(
          clubId: 'club_beta',
          clubName: 'Beta Dojo',
          clubSlug: 'beta',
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

      final offlineMedia = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () async => tempDir,
        mediaStorage: storage,
      );
      await offlineMedia.saveMemberMedia(
        memberId: 'm_q1',
        kind: MemberMediaKind.signature,
        bytes: _pngSample,
      );
      expect(storage.objects, isEmpty);

      // Come back online on a restarted MediaService instance
      storage.simulateOffline = false;
      final restartedMedia = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () async => tempDir,
        mediaStorage: storage,
      );

      // If switched to Club Beta, Club Alpha's pending item must NOT leak into Club Beta
      await auth.selectClub('club_beta');
      await restartedMedia.flushPendingUploads();
      expect(storage.objects, isEmpty);

      // Switch back to Club Alpha -> flushes cleanly to club-media/club_alpha/m_q1/signature.png
      await auth.selectClub('club_alpha');
      await restartedMedia.flushPendingUploads();
      expect(
        storage.objects['club-media/club_alpha/m_q1/signature.png'],
        _pngSample,
      );
    });

    testWidgets('Flutter Web uploads and renders MemberMediaImage via signed URL without touching filesystem', (tester) async {
      final storage = FakeClubMediaStorage();
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_web',
          clubName: 'Web Dojo',
          clubSlug: 'web',
          roles: [Role.admin],
        ),
      ]);
      addTearDown(backend.dispose);

      final auth = AuthService(isWeb: true, authBackend: backend);
      await auth.init();

      final webUploader = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () => throw UnsupportedError('No filesystem on Web'),
        mediaStorage: storage,
      );
      final ref = await webUploader.saveMemberMedia(
        memberId: 'm_web',
        kind: MemberMediaKind.signature,
        bytes: _pngSample,
      );
      expect(ref, 'media://m_web/signature');

      // Fresh Web MediaService fetches via signed URL and renders Image widget
      final webViewer = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () => throw UnsupportedError('No filesystem on Web'),
        mediaStorage: storage,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MemberMediaImage(
              mediaService: webViewer,
              memberId: 'm_web',
              kind: MemberMediaKind.signature,
              localPathHint: ref,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(storage.signedUrlRequests, ['club-media/club_web/m_web/signature.png']);
    });

    test('Legacy .zip import uploads embedded waiver media to active Club Storage and .zip export bundles media from Storage', () async {
      final tempDir = await Directory.systemTemp.createTemp('sb_zip_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = FakeClubMediaStorage();
      final backend = _FakeAuthBackend(_adminSession, const [
        ClubMembership(
          clubId: 'club_legacy_zip',
          clubName: 'Legacy Zip Dojo',
          clubSlug: 'legacy-zip',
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

      final mediaService = MediaService(
        authService: auth,
        client: storage.createDownloadClient(),
        directoryProvider: () async => tempDir,
        mediaStorage: storage,
      );
      final controller = ClubController(
        repository: InMemoryClubRepository(),
        authService: auth,
        mediaService: mediaService,
        mediaDirectoryProvider: () async => tempDir,
      );
      await controller.init();

      // Build a legacy pre-PHP .zip archive with embedded signature and photo files
      final codec = ClubArchiveCodec();
      final legacyZipBytes = codec.encodeZip(
        ClubSnapshot(
          members: [
            Member(
              id: 'm_zip_1',
              firstName: 'Hana',
              lastName: 'Tanaka',
              address: '10 Mat St',
              email: 'hana@example.com',
              dob: DateTime(2005, 5, 5),
              mobile: '0400555666',
              emergencyContact: 'Dad 0400111222',
              medicalHistory: MedicalHistory(),
              heardAbout: 'Friend',
              consentSigned: true,
              consentSignaturePath: '/old/phone/sig_hana.png',
              consentPhotoPath: '/old/phone/photo_hana.jpg',
              consentDate: DateTime(2025, 1, 10),
              consentDocText: 'Legacy Waiver',
            ),
          ],
        ),
        images: {
          'sig_hana.png': _pngSample,
          'photo_hana.jpg': _jpgSample,
        },
      );

      // Import legacy .zip -> caches locally AND uploads to Supabase Storage for active Club
      await controller.importArchiveBytes(
        legacyZipBytes,
        fileName: 'pre_php_backup.zip',
        mediaDirectory: tempDir,
      );

      expect(
        storage.objects['club-media/club_legacy_zip/m_zip_1/signature.png'],
        _pngSample,
      );
      expect(
        storage.objects['club-media/club_legacy_zip/m_zip_1/photo.jpg'],
        _jpgSample,
      );
      // Imported local paths are strictly Club-scoped (not written to shared root dir)
      expect(
        controller.members.single.consentSignaturePath,
        contains('/clubs/club_legacy_zip/member_media/'),
      );
      expect(
        controller.members.single.consentPhotoPath,
        contains('/clubs/club_legacy_zip/member_media/'),
      );

      // Now simulate exporting .zip from Web / a fresh device with NO local files (media fetched via signed URLs)
      final webAuth = AuthService(isWeb: true, authBackend: backend);
      await webAuth.init();
      final webMedia = MediaService(
        authService: webAuth,
        client: storage.createDownloadClient(),
        directoryProvider: () => throw UnsupportedError('No filesystem on Web'),
        mediaStorage: storage,
      );
      final webController = ClubController(
        repository: InMemoryClubRepository(
          ClubSnapshot(
            members: [
              Member(
                id: 'm_zip_1',
                firstName: 'Hana',
                lastName: 'Tanaka',
                address: '10 Mat St',
                email: 'hana@example.com',
                dob: DateTime(2005, 5, 5),
                mobile: '0400555666',
                emergencyContact: 'Dad 0400111222',
                medicalHistory: MedicalHistory(),
                heardAbout: 'Friend',
                consentSigned: true,
                consentSignaturePath: 'media://m_zip_1/signature',
                consentPhotoPath: 'media://m_zip_1/photo',
                consentDate: DateTime(2025, 1, 10),
                consentDocText: 'Legacy Waiver',
              ),
            ],
          ),
        ),
        authService: webAuth,
        mediaService: webMedia,
      );
      await webController.init();

      final exportedZipBytes = await webController.buildZipBackupBytes();
      final decoded = codec.decodeZip(exportedZipBytes);
      expect(decoded.snapshot.members.single.firstName, 'Hana');
      expect(decoded.images['m_zip_1_signature.png'], _pngSample);
      expect(decoded.images['m_zip_1_photo.jpg'], _jpgSample);
    });
  });
}
