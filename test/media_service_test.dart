import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/screens/consent_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/media_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pngSample = Uint8List.fromList([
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<AuthService> signedInAuth(http.Client client, {bool isWeb = false}) async {
    final auth = AuthService(httpClient: client, isWeb: isWeb);
    await auth.init();
    await auth.setServerUrl('https://dojo.example.com/api');
    await auth.login(username: 'admin', password: 'pw');
    return auth;
  }

  group('MediaService binary upload, download, and native cache', () {
    test('native mode saves locally and uploads bytes to media.php', () async {
      final tempDir = await Directory.systemTemp.createTemp('media_svc_native_');
      addTearDown(() => tempDir.delete(recursive: true));

      Uint8List? uploadedBytes;
      String? uploadedKind;
      String? uploadedMemberId;

      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_m',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/media.php') && request.method == 'POST') {
          uploadedMemberId = request.url.queryParameters['member_id'];
          uploadedKind = request.url.queryParameters['kind'];
          uploadedBytes = request.bodyBytes;
          return http.Response(
            jsonEncode({'ok': true, 'memberId': uploadedMemberId, 'kind': uploadedKind}),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = await signedInAuth(client, isWeb: false);
      final mediaService = MediaService(
        authService: auth,
        client: client,
        directoryProvider: () async => tempDir,
      );

      final path = await mediaService.saveMemberMedia(
        memberId: 'mem_1',
        kind: MemberMediaKind.signature,
        bytes: pngSample,
      );

      expect(uploadedMemberId, 'mem_1');
      expect(uploadedKind, 'signature');
      expect(uploadedBytes, pngSample);
      expect(File(path).existsSync(), isTrue);
      expect(await File(path).readAsBytes(), pngSample);
    });

    test('native cache hit skips network and cache miss downloads from media.php and persists locally', () async {
      final tempDir = await Directory.systemTemp.createTemp('media_svc_cache_');
      addTearDown(() => tempDir.delete(recursive: true));

      int getCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_c',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/media.php') && request.method == 'GET') {
          getCalls++;
          return http.Response.bytes(
            pngSample,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = await signedInAuth(client, isWeb: false);
      final mediaService = MediaService(
        authService: auth,
        client: client,
        directoryProvider: () async => tempDir,
      );

      // Cache miss fetches from remote and caches locally on disk.
      final downloaded = await mediaService.loadMemberMedia(
        memberId: 'mem_2',
        kind: MemberMediaKind.signature,
        localPathHint: '/nonexistent/path/from/other_device.png',
      );
      expect(downloaded, pngSample);
      expect(getCalls, 1);

      // Clear memory cache cleanly by using a fresh MediaService pointing at same tempDir -> disk cache hit!
      final secondService = MediaService(
        authService: auth,
        client: client,
        directoryProvider: () async => tempDir,
      );
      final cachedFromDisk = await secondService.loadMemberMedia(
        memberId: 'mem_2',
        kind: MemberMediaKind.signature,
      );
      expect(cachedFromDisk, pngSample);
      expect(getCalls, 1);
    });

    test('web mode uploads to media.php and downloads bytes directly without local filesystem access', () async {
      int getCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_w',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/media.php')) {
          if (request.method == 'POST') {
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          if (request.method == 'GET') {
            getCalls++;
            return http.Response.bytes(
              pngSample,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
        }
        return http.Response('Not found', 404);
      });

      final auth = await signedInAuth(client, isWeb: true);
      final mediaService = MediaService(
        authService: auth,
        client: client,
        directoryProvider: () => throw UnsupportedError('No local filesystem on Web'),
      );

      final pathRef = await mediaService.saveMemberMedia(
        memberId: 'mem_web',
        kind: MemberMediaKind.signature,
        bytes: pngSample,
      );
      expect(pathRef, 'media://mem_web/signature');

      // Fresh instance on Web fetches directly over HTTP
      final webReader = MediaService(
        authService: auth,
        client: client,
        directoryProvider: () => throw UnsupportedError('No local filesystem on Web'),
      );
      final bytes = await webReader.loadMemberMedia(
        memberId: 'mem_web',
        kind: MemberMediaKind.signature,
        localPathHint: pathRef,
      );
      expect(bytes, pngSample);
      expect(getCalls, 1);
    });

    testWidgets('ConsentScreen builds and renders waiver safely in Web mode without dart:io errors', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ConsentScreen(
            signeeName: 'Web Signee',
            documentText: 'Club Consent Terms',
            enableCamera: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Web Signee'), findsOneWidget);
      expect(find.text('Save & Continue'), findsOneWidget);
    });

    testWidgets('MemberMediaImage renders remote PNG bytes on cache miss', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_img',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/media.php')) {
          return http.Response.bytes(
            pngSample,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('Not found', 404);
      });

      final auth = await signedInAuth(client, isWeb: true);
      final mediaService = MediaService(authService: auth, client: client);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MemberMediaImage(
              mediaService: mediaService,
              memberId: 'mem_img',
              kind: MemberMediaKind.signature,
              localPathHint: 'media://mem_img/signature',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
    });

    test('persists deferred offline media uploads across MediaService restarts and flushes on reconnect', () async {
      final tempDir = await Directory.systemTemp.createTemp('media_svc_queue_');
      addTearDown(() => tempDir.delete(recursive: true));

      final uploadedKeys = <String>[];
      final offlineAuth = AuthService(
        httpClient: MockClient((_) async => http.Response('offline', 503)),
        isWeb: false,
      );
      await offlineAuth.init();
      await offlineAuth.setServerUrl('https://dojo.example.com/api');

      final offlineMedia = MediaService(
        authService: offlineAuth,
        client: MockClient((_) async => http.Response('offline', 503)),
        directoryProvider: () async => tempDir,
      );
      await offlineMedia.saveMemberMedia(
        memberId: 'mem_q1',
        kind: MemberMediaKind.signature,
        bytes: pngSample,
      );

      final onlineClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_reconnect',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/media.php') && request.method == 'POST') {
          uploadedKeys.add(
            '${request.url.queryParameters['member_id']}:${request.url.queryParameters['kind']}',
          );
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final onlineAuth = await signedInAuth(onlineClient, isWeb: false);
      final restartedMedia = MediaService(
        authService: onlineAuth,
        client: onlineClient,
        directoryProvider: () async => tempDir,
      );
      await restartedMedia.flushPendingUploads();

      expect(uploadedKeys, ['mem_q1:signature']);
    });

    test('web MediaService resolves media.php relative to subfolder and root webBaseUri even if legacy /api was cached', () async {
      SharedPreferences.setMockInitialValues({
        AuthService.serverUrlPrefsKey: '/api',
      });
      final requestedUrls = <String>[];
      final client = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        if (request.url.path.endsWith('/api/oidc.php')) {
          return http.Response(jsonEncode({'providers': []}), 200);
        }
        if (request.url.path.endsWith('/api/auth.php')) {
          return http.Response(
            jsonEncode({
              'token': 'tok_sub',
              'user': {
                'id': 'u1',
                'username': 'admin',
                'email': 'a@b.c',
                'displayName': 'Admin',
                'roles': ['Admin'],
              },
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/media.php') && request.method == 'POST') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final subfolderAuth = AuthService(
        httpClient: client,
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/dojo/'),
      );
      await subfolderAuth.init();
      await subfolderAuth.login(username: 'admin', password: 'pw');

      final subfolderMedia = MediaService(authService: subfolderAuth, client: client);
      await subfolderMedia.saveMemberMedia(
        memberId: 'm_sub',
        kind: MemberMediaKind.signature,
        bytes: pngSample,
      );

      final rootAuth = AuthService(
        httpClient: client,
        isWeb: true,
        webBaseUri: Uri.parse('https://yoseikan.com.au/'),
      );
      await rootAuth.init();
      await rootAuth.login(username: 'admin', password: 'pw');

      final rootMedia = MediaService(authService: rootAuth, client: client);
      await rootMedia.saveMemberMedia(
        memberId: 'm_root',
        kind: MemberMediaKind.photo,
        bytes: pngSample,
      );

      expect(
        requestedUrls,
        contains(
          'https://yoseikan.com.au/dojo/api/media.php?member_id=m_sub&kind=signature',
        ),
      );
      expect(
        requestedUrls,
        contains(
          'https://yoseikan.com.au/api/media.php?member_id=m_root&kind=photo',
        ),
      );
    });
  });
}
