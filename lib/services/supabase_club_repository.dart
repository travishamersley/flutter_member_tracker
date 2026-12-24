import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

abstract interface class SupabaseSnapshotStore {
  Future<List<Map<String, dynamic>>> selectByClub(
    String table,
    String clubId, {
    String? orderBy,
  });

  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> rows, {
    required String onConflict,
  });

  Future<void> insertRow(String table, Map<String, dynamic> row);

  Future<void> updateRow(
    String table,
    Map<String, dynamic> values, {
    required Map<String, dynamic> match,
  });
}

class PostgrestSupabaseSnapshotStore implements SupabaseSnapshotStore {
  final sb.SupabaseClient _client;

  PostgrestSupabaseSnapshotStore(this._client);

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on sb.PostgrestException catch (e) {
      throw SyncException(
        e.message,
        statusCode: int.tryParse(e.code ?? ''),
      );
    } on sb.AuthException catch (e) {
      throw SyncException(
        e.message,
        statusCode: int.tryParse(e.statusCode ?? ''),
      );
    }
  }

  @override
  Future<List<Map<String, dynamic>>> selectByClub(
    String table,
    String clubId, {
    String? orderBy,
  }) => _guard(() async {
    final query = _client.from(table).select().eq('club_id', clubId);
    final raw = orderBy != null
        ? await query.order(orderBy, ascending: true)
        : await query;
    return List<Map<String, dynamic>>.from(
      (raw as List).map((item) => Map<String, dynamic>.from(item as Map)),
    );
  });

  @override
  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> rows, {
    required String onConflict,
  }) => _guard(() async {
    if (rows.isEmpty) return;
    await _client.from(table).upsert(rows, onConflict: onConflict);
  });

  @override
  Future<void> insertRow(String table, Map<String, dynamic> row) =>
      _guard(() async {
        await _client.from(table).insert(row);
      });

  @override
  Future<void> updateRow(
    String table,
    Map<String, dynamic> values, {
    required Map<String, dynamic> match,
  }) => _guard(() async {
    var query = _client.from(table).update(values);
    for (final entry in match.entries) {
      query = query.eq(entry.key, entry.value);
    }
    await query;
  });
}

class SupabaseClubRepository implements RemoteSnapshotRepository {
  static const String _consentSettingKey = 'consent_document';

  final AuthService authService;
  final SupabaseSnapshotStore? _storeOverride;

  SupabaseClubRepository({
    required this.authService,
    SupabaseSnapshotStore? store,
  }) : _storeOverride = store;

  SupabaseSnapshotStore _resolveStore() {
    if (_storeOverride != null) return _storeOverride;
    try {
      return PostgrestSupabaseSnapshotStore(sb.Supabase.instance.client);
    } catch (_) {
      throw SyncException('Supabase client is not initialized.');
    }
  }

  String _requireActiveClubId() {
    final clubId = authService.activeClubId?.trim();
    if (clubId == null || clubId.isEmpty) {
      throw SyncException('An active Club is required to sync.', statusCode: 400);
    }
    return clubId;
  }

  bool get _isActiveClubAdmin =>
      authService.activeClub?.isAdmin ?? authService.currentUser?.isAdmin ?? false;

  static DateTime _parseTimestamp(dynamic raw, {DateTime? fallback}) {
    if (raw is DateTime) return raw.toLocal();
    if (raw is String && raw.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed != null) return parsed.toLocal();
    }
    return fallback ?? DateTime.now();
  }

  static DateTime? _parseNullableTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str)?.toLocal();
  }

  static String? _nullableString(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString();
    return str.isEmpty ? null : str;
  }

  static double _parseDouble(dynamic raw, {double fallback = 0.0}) {
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw?.toString() ?? '') ?? fallback;
  }

  static bool _parseBool(dynamic raw) {
    if (raw is bool) return raw;
    final normalized = raw?.toString().trim().toLowerCase() ?? '';
    return normalized == 'true' || normalized == '1' || normalized == 't';
  }

  static Member _memberFromRow(Map<String, dynamic> row) {
    final rawMedical = row['medical_history'];
    final medicalMap = rawMedical is Map
        ? Map<String, dynamic>.from(rawMedical)
        : <String, dynamic>{};
    return Member(
      id: (row['id'] ?? '').toString(),
      firstName: (row['first_name'] ?? '').toString(),
      lastName: (row['last_name'] ?? '').toString(),
      address: (row['address'] ?? '').toString(),
      email: (row['email'] ?? '').toString(),
      dob: _parseTimestamp(row['dob']),
      mobile: (row['mobile'] ?? '').toString(),
      homePhone: (row['home_phone'] ?? '').toString(),
      emergencyContact: (row['emergency_contact'] ?? '').toString(),
      medicalHistory: MedicalHistory.fromJson(medicalMap),
      hasBeenSuspended: _parseBool(row['has_been_suspended']),
      suspendedDetails: _nullableString(row['suspended_details']),
      heardAbout: (row['heard_about'] ?? '').toString(),
      legalGuardian: _nullableString(row['legal_guardian']),
      consentSigned: _parseBool(row['consent_signed']),
      familyGroupId: _nullableString(row['family_group_id']),
      consentSignaturePath: _nullableString(row['consent_signature_path']),
      consentPhotoPath: _nullableString(row['consent_photo_path']),
      consentDate: _parseNullableTimestamp(row['consent_date']),
      consentDocText: _nullableString(row['consent_doc_text']),
      updatedAt: _parseTimestamp(row['updated_at']),
      deletedAt: _parseNullableTimestamp(row['deleted_at']),
    );
  }

  static Map<String, dynamic> _memberToRow(String clubId, Member m) => {
    'club_id': clubId,
    'id': m.id,
    'first_name': m.firstName,
    'last_name': m.lastName,
    'address': m.address,
    'email': m.email,
    'dob': m.dob.toUtc().toIso8601String(),
    'mobile': m.mobile,
    'home_phone': m.homePhone,
    'emergency_contact': m.emergencyContact,
    'medical_history': m.medicalHistory.toJson(),
    'has_been_suspended': m.hasBeenSuspended,
    'suspended_details': m.suspendedDetails,
    'heard_about': m.heardAbout,
    'legal_guardian': m.legalGuardian,
    'consent_signed': m.consentSigned,
    'family_group_id': m.familyGroupId,
    'consent_signature_path': m.consentSignaturePath,
    'consent_photo_path': m.consentPhotoPath,
    'consent_date': m.consentDate?.toUtc().toIso8601String(),
    'consent_doc_text': m.consentDocText,
    'updated_at': m.updatedAt.toUtc().toIso8601String(),
    'deleted_at': m.deletedAt?.toUtc().toIso8601String(),
  };

  /// Columns that a non-Admin `Member` is permitted to self-edit under
  /// `trg_enforce_member_self_edit_columns`.
  static Map<String, dynamic> _memberSelfEditColumns(Member m) => {
    'address': m.address,
    'email': m.email,
    'mobile': m.mobile,
    'home_phone': m.homePhone,
    'emergency_contact': m.emergencyContact,
    'medical_history': m.medicalHistory.toJson(),
    'legal_guardian': m.legalGuardian,
    'consent_signed': m.consentSigned,
    'consent_signature_path': m.consentSignaturePath,
    'consent_photo_path': m.consentPhotoPath,
    'consent_date': m.consentDate?.toUtc().toIso8601String(),
    'consent_doc_text': m.consentDocText,
    'updated_at': m.updatedAt.toUtc().toIso8601String(),
  };

  static ClassSession _sessionFromRow(Map<String, dynamic> row) => ClassSession(
    id: (row['id'] ?? '').toString(),
    name: (row['name'] ?? '').toString(),
    dateTime: _parseTimestamp(row['date_time']),
    isCompleted: _parseBool(row['is_completed']),
    isGrading: _parseBool(row['is_grading']),
    updatedAt: _parseTimestamp(row['updated_at']),
    deletedAt: _parseNullableTimestamp(row['deleted_at']),
  );

  static Map<String, dynamic> _sessionToRow(String clubId, ClassSession s) => {
    'club_id': clubId,
    'id': s.id,
    'name': s.name,
    'date_time': s.dateTime.toUtc().toIso8601String(),
    'is_completed': s.isCompleted,
    'is_grading': s.isGrading,
    'updated_at': s.updatedAt.toUtc().toIso8601String(),
    'deleted_at': s.deletedAt?.toUtc().toIso8601String(),
  };

  static GradeLevel _gradeLevelFromRow(Map<String, dynamic> row) {
    final rawTech = row['techniques'];
    final techniques = rawTech is List
        ? rawTech.map((e) => e.toString()).toList()
        : <String>[];
    return GradeLevel(
      id: (row['id'] ?? '').toString(),
      name: (row['name'] ?? '').toString(),
      techniques: techniques,
      updatedAt: _parseTimestamp(row['updated_at']),
      deletedAt: _parseNullableTimestamp(row['deleted_at']),
    );
  }

  static Map<String, dynamic> _gradeLevelToRow(
    String clubId,
    GradeLevel g,
    int sortOrder,
  ) => {
    'club_id': clubId,
    'id': g.id,
    'name': g.name,
    'techniques': g.techniques,
    'sort_order': sortOrder,
    'updated_at': g.updatedAt.toUtc().toIso8601String(),
    'deleted_at': g.deletedAt?.toUtc().toIso8601String(),
  };

  static PriceRule _priceRuleFromRow(Map<String, dynamic> row) => PriceRule(
    id: (row['id'] ?? '').toString(),
    price: _parseDouble(row['price'], fallback: 6.0),
    effectiveDate: _parseTimestamp(row['effective_date']),
    updatedAt: _parseTimestamp(row['updated_at']),
    deletedAt: _parseNullableTimestamp(row['deleted_at']),
  );

  static Map<String, dynamic> _priceRuleToRow(String clubId, PriceRule p) => {
    'club_id': clubId,
    'id': p.id,
    'price': p.price,
    'effective_date': p.effectiveDate.toUtc().toIso8601String(),
    'updated_at': p.updatedAt.toUtc().toIso8601String(),
    'deleted_at': p.deletedAt?.toUtc().toIso8601String(),
  };

  static Transaction _transactionFromRow(Map<String, dynamic> row) {
    final rawType = (row['type'] ?? '').toString();
    final txType = TransactionType.values.firstWhere(
      (e) => e.name == rawType || e.toString() == rawType,
      orElse: () => TransactionType.unknown,
    );
    return Transaction(
      id: (row['id'] ?? '').toString(),
      memberId: (row['member_id'] ?? '').toString(),
      amount: _parseDouble(row['amount']),
      date: _parseTimestamp(row['date']),
      description: (row['description'] ?? '').toString(),
      classSessionId: _nullableString(row['class_session_id']),
      type: txType,
    );
  }

  static Map<String, dynamic> _transactionToRow(
    String clubId,
    Transaction t,
    Set<String> validSessionIds,
  ) {
    final sessionId =
        (t.classSessionId != null && validSessionIds.contains(t.classSessionId))
        ? t.classSessionId
        : null;
    return {
      'club_id': clubId,
      'id': t.id,
      'member_id': t.memberId,
      'amount': t.amount,
      'date': t.date.toUtc().toIso8601String(),
      'description': t.description,
      'class_session_id': sessionId,
      'type': t.type.name,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'deleted_at': null,
    };
  }

  static ClassAttendance _attendanceFromRow(Map<String, dynamic> row) =>
      ClassAttendance(
        id: (row['id'] ?? '').toString(),
        memberId: (row['member_id'] ?? '').toString(),
        date: _parseTimestamp(row['date']),
        classType: _nullableString(row['class_type']),
        classSessionId: _nullableString(row['class_session_id']),
        isGrading: _parseBool(row['is_grading']),
      );

  static Map<String, dynamic> _attendanceToRow(
    String clubId,
    ClassAttendance a,
    Set<String> validSessionIds,
  ) {
    final sessionId =
        (a.classSessionId != null && validSessionIds.contains(a.classSessionId))
        ? a.classSessionId
        : null;
    return {
      'club_id': clubId,
      'id': a.id,
      'member_id': a.memberId,
      'date': a.date.toUtc().toIso8601String(),
      'class_type': a.classType,
      'class_session_id': sessionId,
      'is_grading': a.isGrading,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'deleted_at': null,
    };
  }

  static StudentGrade _studentGradeFromRow(Map<String, dynamic> row) {
    final rawRatings = row['technique_ratings'];
    final ratings = <String, String>{};
    if (rawRatings is Map) {
      rawRatings.forEach((k, v) {
        if (v != null) {
          ratings[k.toString()] = v.toString();
        }
      });
    }
    return StudentGrade(
      id: (row['id'] ?? '').toString(),
      memberId: (row['member_id'] ?? '').toString(),
      gradeId: (row['grade_id'] ?? '').toString(),
      date: _parseTimestamp(row['date']),
      notes: (row['notes'] ?? '').toString(),
      areasOfImprovement: (row['areas_of_improvement'] ?? '').toString(),
      techniqueRatings: ratings,
      updatedAt: _parseTimestamp(row['updated_at']),
      deletedAt: _parseNullableTimestamp(row['deleted_at']),
    );
  }

  static Map<String, dynamic> _studentGradeToRow(
    String clubId,
    StudentGrade sg,
  ) => {
    'club_id': clubId,
    'id': sg.id,
    'member_id': sg.memberId,
    'grade_id': sg.gradeId,
    'date': sg.date.toUtc().toIso8601String(),
    'notes': sg.notes,
    'areas_of_improvement': sg.areasOfImprovement,
    'technique_ratings': sg.techniqueRatings,
    'updated_at': sg.updatedAt.toUtc().toIso8601String(),
    'deleted_at': sg.deletedAt?.toUtc().toIso8601String(),
  };

  @override
  Future<ClubSnapshot> loadSnapshot() async {
    final clubId = _requireActiveClubId();
    final store = _resolveStore();

    final (
      memberRows,
      sessionRows,
      gradeRows,
      ruleRows,
      txRows,
      attRows,
      studentGradeRows,
      settingsRows,
    ) = await (
      store.selectByClub('members', clubId),
      store.selectByClub('class_sessions', clubId),
      store.selectByClub('grade_levels', clubId, orderBy: 'sort_order'),
      store.selectByClub('price_rules', clubId),
      store.selectByClub('transactions', clubId),
      store.selectByClub('class_attendance', clubId),
      store.selectByClub('student_grades', clubId),
      store.selectByClub('club_settings', clubId),
    ).wait;

    String? consentText;
    DateTime? consentUpdatedAt;
    for (final row in settingsRows) {
      if (row['setting_key']?.toString() == _consentSettingKey &&
          row['deleted_at'] == null) {
        final value = row['setting_value']?.toString();
        if (value != null && value.isNotEmpty) {
          consentText = value;
          consentUpdatedAt = _parseTimestamp(
            row['updated_at'],
            fallback: DateTime(2000, 1, 1),
          );
        }
      }
    }

    return ClubSnapshot(
      members: memberRows.map(_memberFromRow).toList(),
      classSessions: sessionRows.map(_sessionFromRow).toList(),
      gradeLevels: gradeRows.map(_gradeLevelFromRow).toList(),
      priceRules: ruleRows.map(_priceRuleFromRow).toList(),
      transactions: txRows.map(_transactionFromRow).toList(),
      attendance: attRows.map(_attendanceFromRow).toList(),
      studentGrades: studentGradeRows.map(_studentGradeFromRow).toList(),
      consentDocumentText: consentText,
      consentDocumentUpdatedAt: consentUpdatedAt,
    );
  }

  @override
  Future<ClubSnapshot> pushAndPullSnapshot(ClubSnapshot snapshot) async {
    final clubId = _requireActiveClubId();
    final store = _resolveStore();
    final remote = await loadSnapshot();

    if (!_isActiveClubAdmin) {
      await _pushMemberScopedChanges(clubId, store, snapshot, remote);
      return loadSnapshot();
    }

    await _pushAdminSnapshot(clubId, store, snapshot, remote);
    return loadSnapshot();
  }

  Future<void> _pushMemberScopedChanges(
    String clubId,
    SupabaseSnapshotStore store,
    ClubSnapshot local,
    ClubSnapshot remote,
  ) async {
    final remoteById = {for (final m in remote.members) m.id: m};
    for (final member in local.members) {
      final existing = remoteById[member.id];
      if (existing == null) {
        if (member.deletedAt == null) {
          await store.insertRow('members', _memberToRow(clubId, member));
        }
      } else if (member.updatedAt.isAfter(existing.updatedAt)) {
        await store.updateRow(
          'members',
          _memberSelfEditColumns(member),
          match: {'club_id': clubId, 'id': member.id},
        );
      }
    }
  }

  static List<Map<String, dynamic>> _collectNewerRows<T>({
    required List<T> localItems,
    required Map<String, T> remoteById,
    required String Function(T) idOf,
    required DateTime Function(T) updatedAtOf,
    required Map<String, dynamic> Function(T item, int index) toRow,
    bool Function(T)? include,
  }) {
    final rows = <Map<String, dynamic>>[];
    for (var i = 0; i < localItems.length; i++) {
      final item = localItems[i];
      if (include != null && !include(item)) continue;
      final existing = remoteById[idOf(item)];
      if (existing == null ||
          updatedAtOf(item).isAfter(updatedAtOf(existing))) {
        rows.add(toRow(item, i));
      }
    }
    return rows;
  }

  Future<void> _pushAdminSnapshot(
    String clubId,
    SupabaseSnapshotStore store,
    ClubSnapshot local,
    ClubSnapshot remote,
  ) async {
    final remoteMembers = {for (final m in remote.members) m.id: m};
    await store.upsertRows(
      'members',
      _collectNewerRows(
        localItems: local.members,
        remoteById: remoteMembers,
        idOf: (m) => m.id,
        updatedAtOf: (m) => m.updatedAt,
        toRow: (m, _) => _memberToRow(clubId, m),
      ),
      onConflict: 'club_id,id',
    );

    final remoteSessions = {for (final s in remote.classSessions) s.id: s};
    await store.upsertRows(
      'class_sessions',
      _collectNewerRows(
        localItems: local.classSessions,
        remoteById: remoteSessions,
        idOf: (s) => s.id,
        updatedAtOf: (s) => s.updatedAt,
        toRow: (s, _) => _sessionToRow(clubId, s),
      ),
      onConflict: 'club_id,id',
    );

    final remoteGrades = {for (final g in remote.gradeLevels) g.id: g};
    await store.upsertRows(
      'grade_levels',
      _collectNewerRows(
        localItems: local.gradeLevels,
        remoteById: remoteGrades,
        idOf: (g) => g.id,
        updatedAtOf: (g) => g.updatedAt,
        toRow: (g, index) => _gradeLevelToRow(clubId, g, index),
      ),
      onConflict: 'club_id,id',
    );

    final remoteRules = {for (final p in remote.priceRules) p.id: p};
    await store.upsertRows(
      'price_rules',
      _collectNewerRows(
        localItems: local.priceRules,
        remoteById: remoteRules,
        idOf: (p) => p.id,
        updatedAtOf: (p) => p.updatedAt,
        toRow: (p, _) => _priceRuleToRow(clubId, p),
      ),
      onConflict: 'club_id,id',
    );

    final validMemberIds = {
      ...remoteMembers.keys,
      ...local.members.map((m) => m.id),
    };
    final validSessionIds = {
      ...remoteSessions.keys,
      ...local.classSessions.map((s) => s.id),
    };
    final validGradeIds = {
      ...remoteGrades.keys,
      ...local.gradeLevels.map((g) => g.id),
    };

    final remoteTxIds = {for (final t in remote.transactions) t.id};
    final txRows = <Map<String, dynamic>>[];
    for (final t in local.transactions) {
      if (!validMemberIds.contains(t.memberId)) continue;
      if (!remoteTxIds.contains(t.id)) {
        txRows.add(_transactionToRow(clubId, t, validSessionIds));
      }
    }
    await store.upsertRows('transactions', txRows, onConflict: 'club_id,id');

    final remoteAttIds = {for (final a in remote.attendance) a.id};
    final attRows = <Map<String, dynamic>>[];
    for (final a in local.attendance) {
      if (!validMemberIds.contains(a.memberId)) continue;
      if (!remoteAttIds.contains(a.id)) {
        attRows.add(_attendanceToRow(clubId, a, validSessionIds));
      }
    }
    await store.upsertRows(
      'class_attendance',
      attRows,
      onConflict: 'club_id,id',
    );

    final remoteStudentGrades = {for (final sg in remote.studentGrades) sg.id: sg};
    await store.upsertRows(
      'student_grades',
      _collectNewerRows(
        localItems: local.studentGrades,
        remoteById: remoteStudentGrades,
        idOf: (sg) => sg.id,
        updatedAtOf: (sg) => sg.updatedAt,
        toRow: (sg, _) => _studentGradeToRow(clubId, sg),
        include: (sg) =>
            validMemberIds.contains(sg.memberId) &&
            validGradeIds.contains(sg.gradeId),
      ),
      onConflict: 'club_id,id',
    );

    if (local.consentDocumentUpdatedAt.isAfter(remote.consentDocumentUpdatedAt) ||
        (remote.consentDocumentText == ClubSnapshot.defaultConsentDocumentText &&
            local.consentDocumentText != ClubSnapshot.defaultConsentDocumentText)) {
      await store.upsertRows(
        'club_settings',
        [
          {
            'club_id': clubId,
            'setting_key': _consentSettingKey,
            'setting_value': local.consentDocumentText,
            'updated_at': local.consentDocumentUpdatedAt.toUtc().toIso8601String(),
            'deleted_at': null,
          },
        ],
        onConflict: 'club_id,setting_key',
      );
    }
  }

  @override
  Future<void> saveSnapshot(ClubSnapshot snapshot) async {
    await pushAndPullSnapshot(snapshot);
  }
}
