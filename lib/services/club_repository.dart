import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_archive_codec.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract class ClubRepository {
  Future<ClubSnapshot> loadSnapshot();
  Future<void> saveSnapshot(ClubSnapshot snapshot);
}

abstract interface class RemoteSnapshotRepository implements ClubRepository {
  Future<ClubSnapshot> pushAndPullSnapshot(ClubSnapshot snapshot);
}

class InMemoryClubRepository implements ClubRepository {
  ClubSnapshot _snapshot;

  InMemoryClubRepository([ClubSnapshot? initialSnapshot])
    : _snapshot = initialSnapshot != null
          ? ClubSnapshot.fromJson(initialSnapshot.toJson())
          : ClubSnapshot();

  @override
  Future<ClubSnapshot> loadSnapshot() async {
    return ClubSnapshot.fromJson(_snapshot.toJson());
  }

  @override
  Future<void> saveSnapshot(ClubSnapshot snapshot) async {
    _snapshot = ClubSnapshot.fromJson(snapshot.toJson());
  }
}

class LocalClubRepository implements ClubRepository {
  static const String snapshotFileName = 'club_snapshot.json';
  static const String webSnapshotPrefsKey = 'club_snapshot_v2';

  static const Map<String, String> _legacyFiles = {
    'members': 'members.json',
    'transactions': 'transactions.json',
    'attendance': 'attendance.json',
    'classSessions': 'class_sessions.json',
    'gradeLevels': 'grade_levels.json',
    'studentGrades': 'student_grades.json',
  };

  static const Map<String, String> _legacyWebKeys = {
    'members': 'local_members_data',
    'transactions': 'local_transactions_data',
    'attendance': 'local_attendance_data',
    'classSessions': 'local_class_sessions_data',
    'gradeLevels': 'local_grade_levels_data',
    'studentGrades': 'local_student_grades_data',
  };

  final Future<Directory> Function() _directoryProvider;
  final bool _useWebPrefs;
  final String? Function()? _clubIdProvider;

  LocalClubRepository({
    Future<Directory> Function()? directoryProvider,
    bool? useWebPrefs,
    String? Function()? clubIdProvider,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory,
       _useWebPrefs = useWebPrefs ?? kIsWeb,
       _clubIdProvider = clubIdProvider;

  String? get _sanitizedClubId {
    final raw = _clubIdProvider?.call()?.trim();
    if (raw == null || raw.isEmpty) return null;
    final safe = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return safe.isEmpty ? null : safe;
  }

  String get _effectiveWebPrefsKey {
    final clubId = _sanitizedClubId;
    return clubId != null ? '${webSnapshotPrefsKey}_$clubId' : webSnapshotPrefsKey;
  }

  File _snapshotFile(Directory baseDir, String? clubId) => clubId != null
      ? File('${baseDir.path}/clubs/$clubId/$snapshotFileName')
      : File('${baseDir.path}/$snapshotFileName');

  Future<File> _resolveSnapshotFile() async {
    final baseDir = await _directoryProvider();
    final file = _snapshotFile(baseDir, _sanitizedClubId);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  @override
  Future<ClubSnapshot> loadSnapshot() async {
    if (_useWebPrefs) {
      return _loadFromWebPrefs();
    }
    return _loadFromFileSystem();
  }

  @override
  Future<void> saveSnapshot(ClubSnapshot snapshot) async {
    final encoded = jsonEncode(snapshot.toJson());
    if (_useWebPrefs) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_effectiveWebPrefsKey, encoded);
      return;
    }

    final file = await _resolveSnapshotFile();
    await file.writeAsString(encoded);
  }

  Future<ClubSnapshot> _loadFromFileSystem() async {
    final clubId = _sanitizedClubId;
    final dir = await _directoryProvider();
    final snapshotFile = _snapshotFile(dir, clubId);

    if (await snapshotFile.exists()) {
      try {
        final content = await snapshotFile.readAsString();
        final decoded = jsonDecode(content);
        if (decoded is Map) {
          return ClubSnapshot.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }

    // Legacy unscoped migration only applies to Standalone Local Mode (no active Club ID)
    if (clubId == null) {
      final migrated = await _migrateFromLegacyFilesAndPrefs(dir);
      if (migrated != null) {
        await saveSnapshot(migrated);
        return migrated;
      }
    }

    return ClubSnapshot();
  }

  Future<ClubSnapshot?> _migrateFromLegacyFilesAndPrefs(Directory dir) async {
    bool foundAnyLegacyData = false;
    final Map<String, dynamic> rawPayload = {};

    for (final entry in _legacyFiles.entries) {
      final file = File('${dir.path}/${entry.value}');
      if (await file.exists()) {
        try {
          final text = await file.readAsString();
          final decoded = jsonDecode(text);
          if (decoded is List) {
            rawPayload[entry.key] = decoded;
            if (decoded.isNotEmpty) {
              foundAnyLegacyData = true;
            }
          }
        } catch (_) {}
      }
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final rulesJson = prefs.getStringList('priceRules');
      if (rulesJson != null && rulesJson.isNotEmpty) {
        rawPayload['priceRules'] = rulesJson;
        foundAnyLegacyData = true;
      }
      final consentText = prefs.getString('consentDocumentText');
      if (consentText != null && consentText.isNotEmpty) {
        rawPayload['consentDocumentText'] = consentText;
        foundAnyLegacyData = true;
      }
    } catch (_) {
      // SharedPreferences may not be initialized in pure unit tests without a mock; safe to ignore
    }

    if (!foundAnyLegacyData && rawPayload.isEmpty) {
      return null;
    }

    return ClubSnapshot.fromJson(rawPayload);
  }

  Future<ClubSnapshot> _loadFromWebPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final clubId = _sanitizedClubId;
    final existing = prefs.getString(_effectiveWebPrefsKey);
    if (existing != null && existing.isNotEmpty) {
      try {
        final decoded = jsonDecode(existing);
        if (decoded is Map) {
          return ClubSnapshot.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }

    if (clubId != null) {
      return ClubSnapshot();
    }

    // Migrate from legacy web SharedPreferences keys
    bool foundLegacy = false;
    final Map<String, dynamic> rawPayload = {};

    for (final entry in _legacyWebKeys.entries) {
      final raw = prefs.getString(entry.value);
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            rawPayload[entry.key] = decoded;
            foundLegacy = true;
          }
        } catch (_) {}
      }
    }

    final rulesJson = prefs.getStringList('priceRules');
    if (rulesJson != null && rulesJson.isNotEmpty) {
      rawPayload['priceRules'] = rulesJson;
      foundLegacy = true;
    }

    final consentText = prefs.getString('consentDocumentText');
    if (consentText != null && consentText.isNotEmpty) {
      rawPayload['consentDocumentText'] = consentText;
      foundLegacy = true;
    }

    if (foundLegacy) {
      final migrated = ClubSnapshot.fromJson(rawPayload);
      await saveSnapshot(migrated);
      return migrated;
    }

    return ClubSnapshot();
  }
}

class SyncException implements Exception {
  final String message;
  final int? statusCode;

  SyncException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class RemoteClubRepository implements RemoteSnapshotRepository {
  static const Set<String> _timestampFields = {
    'dob',
    'consentDate',
    'updatedAt',
    'deletedAt',
    'date',
    'dateTime',
    'effectiveDate',
    'consentDocumentUpdatedAt',
  };

  final AuthService authService;
  final http.Client _client;

  RemoteClubRepository({
    required this.authService,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Uri _syncUri() {
    try {
      return authService.buildEndpointUri('sync.php');
    } on AuthException catch (e) {
      throw SyncException(e.message, statusCode: e.statusCode);
    }
  }

  Map<String, String> _headers() {
    final token = authService.bearerToken;
    if (token == null || token.isEmpty) {
      throw SyncException('Authentication token is required to sync.', statusCode: 401);
    }
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  String _extractErrorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['error'] != null) {
        return decoded['error'].toString();
      }
    } catch (_) {}
    return 'Sync failed (HTTP ${response.statusCode}).';
  }

  Map<String, dynamic> _normalizeTimestamps(
    Map<String, dynamic> source, {
    required bool toUtc,
  }) {
    dynamic transformValue(String? key, dynamic value) {
      if (value is Map) {
        return value.map(
          (k, v) => MapEntry(k.toString(), transformValue(k.toString(), v)),
        );
      }
      if (value is List) {
        return value.map((item) => transformValue(null, item)).toList();
      }
      if (key != null && _timestampFields.contains(key) && value is String) {
        final parsed = DateTime.tryParse(value);
        if (parsed != null) {
          return (toUtc ? parsed.toUtc() : parsed.toLocal()).toIso8601String();
        }
      }
      return value;
    }

    return Map<String, dynamic>.from(transformValue(null, source) as Map);
  }

  ClubSnapshot _decodeSnapshotResponse(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        _extractErrorMessage(response),
        statusCode: response.statusCode,
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw SyncException('Invalid snapshot payload returned by server.');
    }
    final normalized = _normalizeTimestamps(
      Map<String, dynamic>.from(decoded),
      toUtc: false,
    );
    return ClubSnapshot.fromJson(normalized);
  }

  @override
  Future<ClubSnapshot> loadSnapshot() async {
    final response = await _client.get(_syncUri(), headers: _headers());
    return _decodeSnapshotResponse(response);
  }

  @override
  Future<ClubSnapshot> pushAndPullSnapshot(ClubSnapshot snapshot) async {
    final payload = _normalizeTimestamps(snapshot.toJson(), toUtc: true);
    final response = await _client.post(
      _syncUri(),
      headers: _headers(),
      body: jsonEncode(payload),
    );
    return _decodeSnapshotResponse(response);
  }

  @override
  Future<void> saveSnapshot(ClubSnapshot snapshot) async {
    await pushAndPullSnapshot(snapshot);
  }
}

class SyncingClubRepository implements ClubRepository {
  final ClubRepository localRepository;
  final RemoteSnapshotRepository remoteRepository;
  final AuthService authService;
  final ClubArchiveCodec _codec;

  SyncingClubRepository({
    ClubRepository? localRepository,
    required this.remoteRepository,
    required this.authService,
    ClubArchiveCodec? codec,
  }) : localRepository =
           localRepository ??
           LocalClubRepository(
             clubIdProvider: () => authService.isStandaloneMode
                 ? null
                 : authService.activeClubId,
           ),
       _codec = codec ?? ClubArchiveCodec();

  bool get canSyncRemotely {
    if (!authService.isUnlocked ||
        authService.isStandaloneMode ||
        !(authService.bearerToken?.isNotEmpty ?? false)) {
      return false;
    }
    if (authService.isSupabaseConfigured) {
      return authService.activeClubId?.isNotEmpty ?? false;
    }
    return authService.hasServerUrl;
  }

  bool get useDirectRemotePersistence => authService.isWeb && canSyncRemotely;

  @override
  Future<ClubSnapshot> loadSnapshot() {
    if (useDirectRemotePersistence) {
      return remoteRepository.loadSnapshot();
    }
    return localRepository.loadSnapshot();
  }

  @override
  Future<void> saveSnapshot(ClubSnapshot snapshot) async {
    if (useDirectRemotePersistence) {
      await remoteRepository.saveSnapshot(snapshot);
      return;
    }
    await localRepository.saveSnapshot(snapshot);
  }

  Future<ClubSnapshot> sync() async {
    if (!canSyncRemotely) {
      return localRepository.loadSnapshot();
    }
    if (useDirectRemotePersistence) {
      return remoteRepository.loadSnapshot();
    }
    final local = await localRepository.loadSnapshot();
    final remote = await remoteRepository.loadSnapshot();
    final merged = _codec.mergeSnapshots(local, remote);
    final authoritative = await remoteRepository.pushAndPullSnapshot(merged);
    await localRepository.saveSnapshot(authoritative);
    return authoritative;
  }
}

