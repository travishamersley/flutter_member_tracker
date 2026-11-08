import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:membership_tracker/models.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract class ClubRepository {
  Future<ClubSnapshot> loadSnapshot();
  Future<void> saveSnapshot(ClubSnapshot snapshot);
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

  LocalClubRepository({
    Future<Directory> Function()? directoryProvider,
    bool? useWebPrefs,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory,
       _useWebPrefs = useWebPrefs ?? kIsWeb;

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
      await prefs.setString(webSnapshotPrefsKey, encoded);
      return;
    }

    final dir = await _directoryProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File('${dir.path}/$snapshotFileName');
    await file.writeAsString(encoded);
  }

  Future<ClubSnapshot> _loadFromFileSystem() async {
    final dir = await _directoryProvider();
    final snapshotFile = File('${dir.path}/$snapshotFileName');

    if (await snapshotFile.exists()) {
      try {
        final content = await snapshotFile.readAsString();
        final decoded = jsonDecode(content);
        if (decoded is Map) {
          return ClubSnapshot.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }

    // Fallback: migrate from legacy positional-row .json files + SharedPreferences
    final migrated = await _migrateFromLegacyFilesAndPrefs(dir);
    if (migrated != null) {
      await saveSnapshot(migrated);
      return migrated;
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
    final existing = prefs.getString(webSnapshotPrefsKey);
    if (existing != null && existing.isNotEmpty) {
      try {
        final decoded = jsonDecode(existing);
        if (decoded is Map) {
          return ClubSnapshot.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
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

