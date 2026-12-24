import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_archive_codec.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:membership_tracker/services/media_service.dart';
import 'package:membership_tracker/services/supabase_club_repository.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

typedef OpenFileHandler = Future<XFile?> Function({
  List<XTypeGroup>? acceptedTypeGroups,
});

typedef SaveLocationHandler = Future<FileSaveLocation?> Function({
  String? suggestedName,
  List<XTypeGroup>? acceptedTypeGroups,
});

class ClubController extends ChangeNotifier {
  late final ClubRepository _repository;
  late final MediaService mediaService;
  final ClubArchiveCodec _archiveCodec;
  final AuthService authService;
  final Future<Directory> Function() _mediaDirectoryProvider;
  final OpenFileHandler _openFileHandler;
  final SaveLocationHandler _saveLocationHandler;

  ClubController({
    ClubRepository? repository,
    MediaService? mediaService,
    ClubArchiveCodec? archiveCodec,
    AuthService? authService,
    Future<Directory> Function()? mediaDirectoryProvider,
    OpenFileHandler? openFileHandler,
    SaveLocationHandler? saveLocationHandler,
  }) : authService = authService ?? AuthService(),
       _archiveCodec = archiveCodec ?? ClubArchiveCodec(),
       _mediaDirectoryProvider =
           mediaDirectoryProvider ?? getApplicationDocumentsDirectory,
       _openFileHandler =
           openFileHandler ??
           (({acceptedTypeGroups}) =>
               openFile(acceptedTypeGroups: acceptedTypeGroups ?? const [])),
       _saveLocationHandler =
           saveLocationHandler ??
           (({suggestedName, acceptedTypeGroups}) => getSaveLocation(
                 suggestedName: suggestedName,
                 acceptedTypeGroups: acceptedTypeGroups ?? const [],
               )) {
    _repository =
        repository ??
        SyncingClubRepository(
          remoteRepository: this.authService.isSupabaseConfigured
              ? SupabaseClubRepository(authService: this.authService)
              : RemoteClubRepository(authService: this.authService),
          authService: this.authService,
          codec: _archiveCodec,
        );
    this.mediaService =
        mediaService ??
        MediaService(
          authService: this.authService,
          directoryProvider: _mediaDirectoryProvider,
        );
  }


  List<PriceRule> priceRules = [];
  String consentDocumentText = ClubSnapshot.defaultConsentDocumentText;
  DateTime consentDocumentUpdatedAt = DateTime(2000, 1, 1);

  List<Member> _deletedMembers = [];
  List<ClassSession> _deletedClassSessions = [];
  List<GradeLevel> _deletedGradeLevels = [];
  List<StudentGrade> _deletedStudentGrades = [];
  List<PriceRule> _deletedPriceRules = [];
  Map<String, PriceRule> _knownActivePriceRules = {};

  double getCurrentClassPrice(DateTime date) {
    final activeRules = priceRules.where((r) => r.deletedAt == null).toList();
    if (activeRules.isEmpty) return 6.0;
    final pastRules = activeRules
        .where(
          (r) =>
              r.effectiveDate.isBefore(date) ||
              r.effectiveDate.isAtSameMomentAs(date),
        )
        .toList();
    if (pastRules.isEmpty) return activeRules.first.price;
    pastRules.sort((a, b) => b.effectiveDate.compareTo(a.effectiveDate));
    return pastRules.first.price;
  }

  bool isLoading = true;
  String? lastError;
  bool isSyncing = false;
  DateTime? lastSyncedAt;
  String? syncError;
  bool _syncPending = false;

  bool get canSyncRemotely {
    final repo = _repository;
    return repo is SyncingClubRepository && repo.canSyncRemotely;
  }

  // Data
  List<Member> members = [];
  List<Transaction> transactions = [];
  List<ClassAttendance> attendance = [];
  List<ClassSession> classSessions = [];
  List<GradeLevel> gradeLevels = [];
  List<StudentGrade> studentGrades = [];

  List<ClassSession> get sessions =>
      List.of(classSessions)..sort((a, b) => b.dateTime.compareTo(a.dateTime));

  ClassSession? get activeSession {
    try {
      return sessions.firstWhere((s) => !s.isCompleted);
    } catch (_) {
      return null;
    }
  }

  List<ClassSession> get pastSessions =>
      sessions.where((s) => s.isCompleted).toList();

  ClubSnapshot _buildSnapshot() {
    final activeRules = (priceRules.isNotEmpty || _deletedPriceRules.isNotEmpty)
        ? priceRules
        : ClubSnapshot.defaultPriceRules();
    return ClubSnapshot(
      members: [...members, ..._deletedMembers],
      transactions: transactions,
      attendance: attendance,
      classSessions: [...classSessions, ..._deletedClassSessions],
      gradeLevels: [...gradeLevels, ..._deletedGradeLevels],
      studentGrades: [...studentGrades, ..._deletedStudentGrades],
      priceRules: [...activeRules, ..._deletedPriceRules],
      consentDocumentText: consentDocumentText,
      consentDocumentUpdatedAt: consentDocumentUpdatedAt,
    );
  }

  void _applySnapshot(ClubSnapshot snapshot) {
    members = snapshot.activeMembers;
    _deletedMembers = snapshot.members
        .where((m) => m.deletedAt != null)
        .toList();
    transactions = snapshot.transactions;
    attendance = snapshot.attendance;
    classSessions = snapshot.activeClassSessions;
    _deletedClassSessions = snapshot.classSessions
        .where((s) => s.deletedAt != null)
        .toList();
    gradeLevels = snapshot.activeGradeLevels;
    _deletedGradeLevels = snapshot.gradeLevels
        .where((g) => g.deletedAt != null)
        .toList();
    studentGrades = snapshot.activeStudentGrades;
    _deletedStudentGrades = snapshot.studentGrades
        .where((sg) => sg.deletedAt != null)
        .toList();
    priceRules = snapshot.activePriceRules;
    _deletedPriceRules = snapshot.priceRules
        .where((p) => p.deletedAt != null)
        .toList();
    _knownActivePriceRules = {for (final r in priceRules) r.id: r};
    consentDocumentText = snapshot.consentDocumentText;
    consentDocumentUpdatedAt = snapshot.consentDocumentUpdatedAt;
    _recalculateBalances();
  }

  Future<void> init() async {
    isLoading = true;
    notifyListeners();
    try {
      await authService.init();
      await reloadForActiveClub();
    } catch (e) {
      lastError = e.toString();
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> reloadForActiveClub() async {
    isLoading = true;
    lastError = null;
    notifyListeners();
    try {
      final snapshot = await _repository.loadSnapshot();
      _applySnapshot(snapshot);
      if (authService.isWeb && canSyncRemotely) {
        lastSyncedAt = DateTime.now();
        syncError = null;
      } else if (canSyncRemotely && !authService.isWeb) {
        Future<void>.microtask(syncWithServer);
      }
    } catch (e) {
      lastError = e.toString();
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> syncWithServer() async {
    final repo = _repository;
    if (repo is! SyncingClubRepository || !repo.canSyncRemotely) {
      return;
    }
    if (isSyncing) {
      _syncPending = true;
      return;
    }

    isSyncing = true;
    syncError = null;
    notifyListeners();

    try {
      final authoritative = await repo.sync();
      _applySnapshot(authoritative);
      await mediaService.flushPendingUploads();
      lastSyncedAt = DateTime.now();
      syncError = null;
    } catch (e) {
      syncError = e.toString();
    } finally {
      isSyncing = false;
      notifyListeners();
      if (_syncPending && syncError == null) {
        _syncPending = false;
        await syncWithServer();
      } else {
        _syncPending = false;
      }
    }
  }

  Future<void> _saveLocal() async {
    try {
      final snapshot = _buildSnapshot();
      final repo = _repository;
      if (authService.isWeb &&
          canSyncRemotely &&
          repo is SyncingClubRepository) {
        final authoritative = await repo.remoteRepository.pushAndPullSnapshot(
          snapshot,
        );
        _applySnapshot(authoritative);
        lastSyncedAt = DateTime.now();
        syncError = null;
      } else {
        await repo.saveSnapshot(snapshot);
        if (authService.isWeb && canSyncRemotely) {
          lastSyncedAt = DateTime.now();
          syncError = null;
        } else if (canSyncRemotely && !authService.isWeb) {
          Future<void>.microtask(syncWithServer);
        }
      }
    } catch (e) {
      syncError = e.toString();
      rethrow;
    } finally {
      _recalculateBalances();
      notifyListeners();
    }
  }

  Future<void> updateConsentDoc(String newConsentDoc) async {
    consentDocumentText = newConsentDoc;
    consentDocumentUpdatedAt = DateTime.now();
    await _saveLocal();
  }

  Future<void> savePriceRules(List<PriceRule> rules) async {
    final now = DateTime.now();
    final remainingIds = rules.map((r) => r.id).toSet();
    for (final entry in _knownActivePriceRules.entries) {
      if (!remainingIds.contains(entry.key)) {
        _deletedPriceRules.removeWhere((d) => d.id == entry.key);
        _deletedPriceRules.add(
          entry.value.copyWith(updatedAt: now, deletedAt: now),
        );
      }
    }
    for (final r in rules) {
      _deletedPriceRules.removeWhere((d) => d.id == r.id);
    }
    priceRules = List<PriceRule>.from(rules);
    _knownActivePriceRules = {for (final r in priceRules) r.id: r};
    await _saveLocal();
  }

  Future<void> addPriceRule(PriceRule rule) async {
    _deletedPriceRules.removeWhere((d) => d.id == rule.id);
    priceRules.add(rule);
    _knownActivePriceRules[rule.id] = rule;
    await _saveLocal();
  }

  Future<void> deletePriceRule(String ruleId) async {
    final now = DateTime.now();
    for (final rule in priceRules.where((r) => r.id == ruleId)) {
      _deletedPriceRules.removeWhere((d) => d.id == rule.id);
      _deletedPriceRules.add(rule.copyWith(updatedAt: now, deletedAt: now));
    }
    priceRules.removeWhere((r) => r.id == ruleId);
    _knownActivePriceRules.remove(ruleId);
    await _saveLocal();
  }

  // --- Export & Import ---

  bool get _isDesktop =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  Future<bool> exportToExcel() async {
    if (isSyncing) return false;
    isSyncing = true;
    notifyListeners();

    try {
      final fileBytes = _archiveCodec.encodeExcel(_buildSnapshot());
      final dateStr = DateTime.now().toIso8601String().substring(0, 10);
      final fileName = 'DojoManager_Export_$dateStr.xlsx';

      if (_isDesktop) {
        final saveLocation = await _saveLocationHandler(
          suggestedName: fileName,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Excel Workbook', extensions: ['xlsx']),
          ],
        );
        if (saveLocation == null) {
          lastError = null;
          return false;
        }
        await File(saveLocation.path).writeAsBytes(fileBytes);
      } else {
        final directory = await getTemporaryDirectory();
        final filePath = '${directory.path}/$fileName';
        final file = File(filePath);
        await file.writeAsBytes(fileBytes);

        await Share.shareXFiles(
          [XFile(filePath)],
          text: 'Dojo Manager Database Backup',
        );
      }
      lastError = null;
      return true;
    } catch (e) {
      lastError = "Export Failed: $e";
      return false;
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  Future<Uint8List> buildZipBackupBytes() async {
    final images = <String, Uint8List>{};
    for (final member in members) {
      for (final (kind, path) in [
        (MemberMediaKind.signature, member.consentSignaturePath),
        (MemberMediaKind.photo, member.consentPhotoPath),
      ]) {
        if (path == null || path.isEmpty) continue;
        final bytes = await mediaService.loadMemberMedia(
          memberId: member.id,
          kind: kind,
          localPathHint: path,
        );
        if (bytes != null && bytes.isNotEmpty) {
          final fileName = MediaService.archiveEntryName(member.id, kind, path);
          images[fileName] = bytes;
        }
      }
    }

    return _archiveCodec.encodeZip(
      _buildSnapshot(),
      images: images,
    );
  }

  Future<bool> exportToZip() async {
    if (isSyncing) return false;
    isSyncing = true;
    notifyListeners();

    try {
      final zipBytes = await buildZipBackupBytes();

      final dateStr = DateTime.now().toIso8601String().substring(0, 10);
      final fileName = 'DojoManager_Backup_$dateStr.zip';

      if (_isDesktop) {
        final saveLocation = await _saveLocationHandler(
          suggestedName: fileName,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Zip Archive', extensions: ['zip']),
          ],
        );
        if (saveLocation == null) {
          lastError = null;
          return false;
        }
        await File(saveLocation.path).writeAsBytes(zipBytes);
      } else {
        final directory = await getTemporaryDirectory();
        final filePath = '${directory.path}/$fileName';
        final file = File(filePath);
        await file.writeAsBytes(zipBytes);

        await Share.shareXFiles(
          [XFile(filePath)],
          text: 'Dojo Manager Database Full Backup (Zip)',
        );
      }
      lastError = null;
      return true;
    } catch (e) {
      lastError = "Zip Export Failed: $e";
      return false;
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> importArchiveBytes(
    Uint8List bytes, {
    required String fileName,
    Directory? mediaDirectory,
  }) async {
    final lowerName = fileName.toLowerCase();
    ClubSnapshot incomingSnapshot;

    if (lowerName.endsWith('.zip')) {
      final bundle = _archiveCodec.decodeZip(bytes);
      incomingSnapshot = bundle.snapshot;

      if (bundle.images.isNotEmpty) {
        final useClubScopedMedia =
            authService.isSupabaseConfigured && !authService.isStandaloneMode;
        final restoredPaths = <String, String>{};
        if (!kIsWeb && !authService.isWeb && !useClubScopedMedia) {
          final targetDir = mediaDirectory ?? await _mediaDirectoryProvider();
          if (!await targetDir.exists()) {
            await targetDir.create(recursive: true);
          }
          for (final entry in bundle.images.entries) {
            final outPath = '${targetDir.path}/${entry.key}';
            await File(outPath).writeAsBytes(entry.value);
            restoredPaths[entry.key] = outPath;
          }
        }

        Future<String?> restoreMemberMedia(
          Member member,
          MemberMediaKind kind,
          String? currentPath,
        ) async {
          if (currentPath == null || currentPath.isEmpty) return currentPath;
          final candidateKey = MediaService.archiveEntryName(
            member.id,
            kind,
            currentPath,
          );
          final imgBytes = bundle.images[candidateKey];
          if (imgBytes == null) {
            return restoredPaths[candidateKey] ?? currentPath;
          }
          final savedPath = await mediaService.saveMemberMedia(
            memberId: member.id,
            kind: kind,
            bytes: imgBytes,
            existingLocalPath: useClubScopedMedia
                ? null
                : restoredPaths[candidateKey],
            cacheDirectoryOverride: mediaDirectory,
          );
          return savedPath;
        }

        for (final member in incomingSnapshot.members) {
          member.consentSignaturePath = await restoreMemberMedia(
            member,
            MemberMediaKind.signature,
            member.consentSignaturePath,
          );
          member.consentPhotoPath = await restoreMemberMedia(
            member,
            MemberMediaKind.photo,
            member.consentPhotoPath,
          );
        }
      }
    } else {
      incomingSnapshot = _archiveCodec.decodeExcel(bytes);
    }

    final merged = _archiveCodec.mergeSnapshots(
      _buildSnapshot(),
      incomingSnapshot,
    );
    _applySnapshot(merged);
    await _saveLocal();
  }

  Future<bool> importExcel() async {
    if (isSyncing) return false;
    try {
      final picked = await _openFileHandler(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Dojo Backups',
            extensions: ['xlsx', 'zip'],
          ),
        ],
      );

      if (picked == null) {
        return false;
      }

      isSyncing = true;
      notifyListeners();

      final bytes = await picked.readAsBytes();
      await importArchiveBytes(
        bytes,
        fileName: picked.name.isNotEmpty
            ? picked.name
            : (picked.path.isNotEmpty ? picked.path : 'import.xlsx'),
      );
      lastError = null;
      return true;
    } catch (e) {
      lastError = "Import Failed: $e";
      return false;
    } finally {
      isSyncing = false;
      final shouldSync = _syncPending && lastError == null && canSyncRemotely;
      _syncPending = false;
      notifyListeners();
      if (shouldSync && !authService.isWeb) {
        Future<void>.microtask(syncWithServer);
      }
    }
  }

  Map<String, double> _memberBalances = {};

  double getMemberBalance(String memberId) {
    return _memberBalances[memberId] ?? 0.0;
  }

  // Data actions
  bool hasPaidForSession(String memberId, String sessionId) {
    return transactions.any(
      (t) => t.memberId == memberId && t.classSessionId == sessionId,
    );
  }

  Future<void> addMemberObj(Member member) async {
    members.add(member);
    await _saveLocal();
  }

  Future<Member> saveConsentMediaForMember({
    required Member member,
    Uint8List? signatureBytes,
    Uint8List? photoBytes,
    String? signaturePathHint,
    String? photoPathHint,
  }) async {
    String? resolvedSig = signaturePathHint ?? member.consentSignaturePath;
    String? resolvedPhoto = photoPathHint ?? member.consentPhotoPath;

    if (signatureBytes != null) {
      resolvedSig = await mediaService.saveMemberMedia(
        memberId: member.id,
        kind: MemberMediaKind.signature,
        bytes: signatureBytes,
        existingLocalPath: signaturePathHint,
      );
    }
    if (photoBytes != null) {
      resolvedPhoto = await mediaService.saveMemberMedia(
        memberId: member.id,
        kind: MemberMediaKind.photo,
        bytes: photoBytes,
        existingLocalPath: photoPathHint,
      );
    }

    final updated = member.copyWith(
      consentSignaturePath: resolvedSig,
      consentPhotoPath: resolvedPhoto,
      updatedAt: DateTime.now(),
    );
    await updateMember(updated);
    return updated;
  }

  Future<void> recordPayment(
    String memberId,
    double amount,
    String description, [
    String? classSessionId,
  ]) async {
    final transaction = Transaction.create(
      memberId: memberId,
      amount: amount.abs(),
      description: description,
      classSessionId: classSessionId,
      type: TransactionType.payment,
    );
    transactions.add(transaction);
    await _saveLocal();
  }

  Future<void> checkIn(String memberId, String classSessionId) async {
    final checkIn = ClassAttendance.create(
      memberId: memberId,
      classSessionId: classSessionId,
    );
    attendance.add(checkIn);

    double currentPrice = getCurrentClassPrice(DateTime.now());
    if (currentPrice > 0) {
      transactions.add(
        Transaction.create(
          memberId: memberId,
          amount: -currentPrice,
          description: "Class Fee",
          classSessionId: classSessionId,
          type: TransactionType.classFee,
        ),
      );
    }

    await _saveLocal();
  }

  Future<void> checkInAndPay(
    String memberId,
    String classSessionId,
    double amount,
  ) async {
    await recordPayment(memberId, amount, "Class Payment", classSessionId);
    await checkIn(memberId, classSessionId);
  }

  Future<void> addGradeLevel(String name) async {
    final grade = GradeLevel.create(name: name);
    gradeLevels.add(grade);
    await _saveLocal();
  }

  Future<void> updateGradeLevel(GradeLevel gradeLevel) async {
    final index = gradeLevels.indexWhere((g) => g.id == gradeLevel.id);
    if (index != -1) {
      gradeLevel.updatedAt = DateTime.now();
      gradeLevels[index] = gradeLevel;
      await _saveLocal();
      notifyListeners();
    }
  }

  Future<void> reorderGradeLevels(int oldIndex, int newIndex) async {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final GradeLevel item = gradeLevels.removeAt(oldIndex);
    gradeLevels.insert(newIndex, item);
    await _saveLocal();
    notifyListeners();
  }

  Future<void> recordGrading({
    required String memberId,
    required String gradeId,
    required String notes,
    required String areasOfImprovement,
    required double feeAmount,
    Map<String, String> techniqueRatings = const {},
    String? classSessionId,
  }) async {
    final grade = gradeLevels.firstWhere(
      (g) => g.id == gradeId,
      orElse: () => GradeLevel(id: '', name: 'Unknown Grade'),
    );

    final studentGrade = StudentGrade.create(
      memberId: memberId,
      gradeId: gradeId,
      notes: notes,
      areasOfImprovement: areasOfImprovement,
      techniqueRatings: techniqueRatings,
    );
    studentGrades.add(studentGrade);

    if (feeAmount > 0) {
      final transaction = Transaction.create(
        memberId: memberId,
        amount: -feeAmount.abs(),
        description: "Grading Fee - ${grade.name}",
        classSessionId: classSessionId,
        type: TransactionType.gradingFee,
      );
      transactions.add(transaction);
    }

    if (classSessionId != null) {
      final checkIn = ClassAttendance.create(
        memberId: memberId,
        classSessionId: classSessionId,
        isGrading: true, // Waive class fee
      );
      attendance.add(checkIn);
    }

    await _saveLocal();
  }

  Future<void> createClassForNow({bool isGrading = false}) async {
    final now = DateTime.now();
    final days = {
      1: 'Mon',
      2: 'Tue',
      3: 'Wed',
      4: 'Thu',
      5: 'Fri',
      6: 'Sat',
      7: 'Sun',
    };
    final dayName = days[now.weekday];
    final hour = now.hour > 12 ? now.hour - 12 : (now.hour == 0 ? 12 : now.hour);
    final amPm = now.hour >= 12 ? 'PM' : 'AM';
    final minuteToken = now.minute.toString().padLeft(2, '0');
    final prefix = isGrading ? "Grading - " : "";
    final name =
        "$prefix$dayName ${now.month}/${now.day} - $hour:$minuteToken $amPm";

    final session = ClassSession.create(name: name, isGrading: isGrading);
    classSessions.add(session);
    await _saveLocal();
  }

  Future<void> endClass(ClassSession session) async {
    final index = classSessions.indexWhere((s) => s.id == session.id);
    if (index != -1) {
      classSessions[index] = ClassSession(
        id: session.id,
        name: session.name,
        dateTime: session.dateTime,
        isCompleted: true,
        isGrading: session.isGrading,
        updatedAt: DateTime.now(),
      );
      await _saveLocal();
    }
  }

  void _recalculateBalances() {
    _memberBalances = {};

    Map<String, double> rawBalances = {};

    for (var m in members) {
      rawBalances[m.id] = 0.0;
    }

    for (var t in transactions) {
      if (rawBalances.containsKey(t.memberId)) {
        rawBalances[t.memberId] = (rawBalances[t.memberId] ?? 0) + t.amount;
      }
    }

    // Attendance no longer factors into balance recalculation directly.
    // Balances are derived purely from Transactions.

    Map<String, double> familyTotals = {};

    for (var m in members) {
      if (m.familyGroupId != null && m.familyGroupId!.isNotEmpty) {
        familyTotals[m.familyGroupId!] =
            (familyTotals[m.familyGroupId!] ?? 0) + (rawBalances[m.id] ?? 0);
      }
    }

    for (var m in members) {
      if (m.familyGroupId != null && m.familyGroupId!.isNotEmpty) {
        _memberBalances[m.id] = familyTotals[m.familyGroupId!] ?? 0.0;
      } else {
        _memberBalances[m.id] = rawBalances[m.id] ?? 0.0;
      }
      m.balance = _memberBalances[m.id] ?? 0.0;
    }
  }

  // Family Management

  Future<void> createFamilyGroup(Member initiator, List<Member> others) async {
    final now = DateTime.now();
    final String newFamilyId =
        "fam_${now.millisecondsSinceEpoch}_${initiator.id.substring(0, 4)}";

    final iIndex = members.indexWhere((m) => m.id == initiator.id);
    if (iIndex != -1) {
      members[iIndex].familyGroupId = newFamilyId;
      members[iIndex].updatedAt = now;
    }

    for (var o in others) {
      final oIndex = members.indexWhere((m) => m.id == o.id);
      if (oIndex != -1) {
        members[oIndex].familyGroupId = newFamilyId;
        members[oIndex].updatedAt = now;
      }
    }

    await _saveLocal();
  }

  Future<void> addToFamilyGroup(Member member, String familyGroupId) async {
    final iIndex = members.indexWhere((m) => m.id == member.id);
    if (iIndex != -1) {
      members[iIndex].familyGroupId = familyGroupId;
      members[iIndex].updatedAt = DateTime.now();
    }
    await _saveLocal();
  }

  Future<void> removeFromFamilyGroup(Member member) async {
    final iIndex = members.indexWhere((m) => m.id == member.id);
    if (iIndex != -1) {
      members[iIndex].familyGroupId = null;
      members[iIndex].updatedAt = DateTime.now();
    }
    await _saveLocal();
  }

  Future<void> updateMember(Member member) async {
    final index = members.indexWhere((m) => m.id == member.id);
    if (index != -1) {
      member.updatedAt = DateTime.now();
      members[index] = member;
      await _saveLocal();
    }
  }

  Future<void> deleteMember(String memberId) async {
    final now = DateTime.now();
    for (final m in members.where((m) => m.id == memberId)) {
      _deletedMembers.removeWhere((d) => d.id == m.id);
      _deletedMembers.add(m.copyWith(updatedAt: now, deletedAt: now));
    }
    members.removeWhere((m) => m.id == memberId);

    for (final sg in studentGrades.where((g) => g.memberId == memberId)) {
      _deletedStudentGrades.removeWhere((d) => d.id == sg.id);
      _deletedStudentGrades.add(sg.copyWith(updatedAt: now, deletedAt: now));
    }
    studentGrades.removeWhere((g) => g.memberId == memberId);

    transactions.removeWhere((t) => t.memberId == memberId);
    attendance.removeWhere((a) => a.memberId == memberId);
    await _saveLocal();
  }

  // Developer Features
  Future<void> clearClassesAndPayments() async {
    transactions.clear();
    attendance.clear();
    classSessions.clear();
    priceRules = ClubSnapshot.defaultPriceRules();
    await _saveLocal();
  }
}
