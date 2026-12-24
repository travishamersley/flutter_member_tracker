import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/club_archive_codec.dart';
import 'package:membership_tracker/services/club_repository.dart';

void main() {
  group('ClubArchiveCodec interface', () {
    late ClubArchiveCodec codec;
    late ClubSnapshot fullSnapshot;

    setUp(() {
      codec = ClubArchiveCodec();
      fullSnapshot = ClubSnapshot(
        members: [
          Member(
            id: 'm1',
            firstName: 'Alice',
            lastName: 'Smith',
            address: '10 Dojo Way',
            email: 'alice@example.com',
            dob: DateTime(2010, 5, 15),
            mobile: '0411222333',
            homePhone: '0899998888',
            emergencyContact: 'Bob Smith 0400111222',
            medicalHistory: MedicalHistory(
              asthma: true,
              other: true,
              otherDetails: 'Carry inhaler',
            ),
            hasBeenSuspended: true,
            suspendedDetails: 'Late grading fee',
            heardAbout: 'Friend',
            legalGuardian: 'Bob Smith',
            consentSigned: true,
            familyGroupId: 'fam_1',
            consentSignaturePath: '/docs/sig_100.png',
            consentPhotoPath: '/docs/photo_100.jpg',
            consentDate: DateTime(2026, 2, 10, 14, 30),
            consentDocText: 'Signed waiver v1',
          ),
        ],
        transactions: [
          Transaction(
            id: 't1',
            memberId: 'm1',
            amount: -25.0,
            date: DateTime(2026, 3, 1, 18, 0),
            description: 'Grading Fee - Yellow Belt',
            classSessionId: 's1',
            type: TransactionType.gradingFee,
          ),
        ],
        attendance: [
          ClassAttendance(
            id: 'a1',
            memberId: 'm1',
            date: DateTime(2026, 3, 1, 18, 0),
            classType: 'Regular',
            classSessionId: 's1',
            isGrading: true,
          ),
        ],
        classSessions: [
          ClassSession(
            id: 's1',
            name: 'Grading - Sun 3/1',
            dateTime: DateTime(2026, 3, 1, 18, 0),
            isCompleted: true,
            isGrading: true,
          ),
        ],
        gradeLevels: [
          GradeLevel(
            id: 'g1',
            name: 'Yellow Belt',
            techniques: ['Front Kick', 'Side Kick', 'Blocks'],
          ),
        ],
        studentGrades: [
          StudentGrade(
            id: 'sg1',
            memberId: 'm1',
            gradeId: 'g1',
            date: DateTime(2026, 3, 1, 19, 0),
            notes: 'Strong stance',
            areasOfImprovement: 'Guard height',
            techniqueRatings: {
              'Front Kick': 'Exceeds required',
              'Side Kick': 'Acceptable',
            },
          ),
        ],
        priceRules: [
          PriceRule(
            id: 'pr1',
            price: 8.5,
            effectiveDate: DateTime(2026, 1, 1),
          ),
        ],
        consentDocumentText: 'Custom Dojo Waiver v2',
      );
    });

    test('Excel round-trip preserves all 20 Member columns and all entity fields', () {
      final bytes = codec.encodeExcel(fullSnapshot);
      final decoded = codec.decodeExcel(bytes);

      expect(decoded.members.length, 1);
      final m = decoded.members.single;
      expect(m.id, 'm1');
      expect(m.firstName, 'Alice');
      expect(m.lastName, 'Smith');
      expect(m.dob, DateTime(2010, 5, 15));
      expect(m.medicalHistory.asthma, true);
      expect(m.medicalHistory.otherDetails, 'Carry inhaler');
      expect(m.hasBeenSuspended, true);
      expect(m.suspendedDetails, 'Late grading fee');
      expect(m.legalGuardian, 'Bob Smith');
      expect(m.consentSigned, true);
      expect(m.familyGroupId, 'fam_1');
      expect(m.consentSignaturePath, '/docs/sig_100.png');
      expect(m.consentPhotoPath, '/docs/photo_100.jpg');
      expect(m.consentDate, DateTime(2026, 2, 10, 14, 30));
      expect(m.consentDocText, 'Signed waiver v1');

      expect(decoded.transactions.single.type, TransactionType.gradingFee);
      expect(decoded.transactions.single.classSessionId, 's1');
      expect(decoded.classSessions.single.isGrading, true);
      expect(decoded.classSessions.single.isCompleted, true);
      expect(decoded.attendance.single.isGrading, true);
      expect(decoded.gradeLevels.single.techniques, [
        'Front Kick',
        'Side Kick',
        'Blocks',
      ]);
      expect(decoded.studentGrades.single.techniqueRatings, {
        'Front Kick': 'Exceeds required',
        'Side Kick': 'Acceptable',
      });
      expect(decoded.priceRules.single.price, 8.5);
      expect(decoded.consentDocumentText, 'Custom Dojo Waiver v2');
    });

    test('ZIP round-trip preserves full snapshot and bundled image bytes', () {
      final sigBytes = Uint8List.fromList([1, 2, 3, 4]);
      final photoBytes = Uint8List.fromList([5, 6, 7, 8]);

      final zipBytes = codec.encodeZip(
        fullSnapshot,
        images: {
          'sig_100.png': sigBytes,
          'photo_100.jpg': photoBytes,
        },
      );

      final bundle = codec.decodeZip(zipBytes);
      expect(bundle.snapshot.members.single.consentDocText, 'Signed waiver v1');
      expect(bundle.snapshot.priceRules.single.price, 8.5);
      expect(bundle.snapshot.consentDocumentText, 'Custom Dojo Waiver v2');
      expect(bundle.images['sig_100.png'], sigBytes);
      expect(bundle.images['photo_100.jpg'], photoBytes);
    });

    test('mergeSnapshots upserts by ID and preserves local consent artifacts when incoming cells are blank', () {
      final incomingFrom16ColExcel = ClubSnapshot(
        members: [
          Member(
            id: 'm1',
            firstName: 'Alice',
            lastName: 'Updated',
            address: '99 New St',
            email: 'alice@new.com',
            dob: DateTime(2010, 5, 15),
            mobile: '0499999999',
            emergencyContact: 'Bob Smith',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Friend',
            consentSigned: true,
            // Consent artifact columns 16-19 blank in older spreadsheet:
            consentSignaturePath: null,
            consentPhotoPath: null,
            consentDate: null,
            consentDocText: null,
          ),
          Member(
            id: 'm2',
            firstName: 'New',
            lastName: 'Student',
            address: '1 Dojo St',
            email: 'new@example.com',
            dob: DateTime(2005, 1, 1),
            mobile: '0422222222',
            emergencyContact: 'Parent',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
          ),
        ],
        priceRules: [],
      );

      final merged = codec.mergeSnapshots(fullSnapshot, incomingFrom16ColExcel);
      expect(merged.members.length, 2);

      final m1 = merged.members.firstWhere((m) => m.id == 'm1');
      expect(m1.lastName, 'Updated');
      expect(m1.address, '99 New St');
      expect(m1.consentSignaturePath, '/docs/sig_100.png');
      expect(m1.consentPhotoPath, '/docs/photo_100.jpg');
      expect(m1.consentDate, DateTime(2026, 2, 10, 14, 30));
      expect(m1.consentDocText, 'Signed waiver v1');
      expect(merged.consentDocumentText, 'Custom Dojo Waiver v2');
      expect(merged.priceRules.single.price, 8.5);
    });

    test('ClubController.importArchiveBytes restores ZIP images and relinks Member paths', () async {
      final tempDir = await Directory.systemTemp.createTemp('club_zip_restore_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final repo = InMemoryClubRepository();
      final controller = ClubController(repository: repo, archiveCodec: codec);
      await controller.init();

      final zipBytes = codec.encodeZip(
        fullSnapshot,
        images: {
          'sig_100.png': Uint8List.fromList(utf8.encode('fake-png')),
          'photo_100.jpg': Uint8List.fromList(utf8.encode('fake-jpg')),
        },
      );

      await controller.importArchiveBytes(
        zipBytes,
        fileName: 'backup.zip',
        mediaDirectory: tempDir,
      );

      expect(controller.members.length, 1);
      final restoredMember = controller.members.single;
      expect(restoredMember.consentSignaturePath, '${tempDir.path}/sig_100.png');
      expect(restoredMember.consentPhotoPath, '${tempDir.path}/photo_100.jpg');
      expect(await File(restoredMember.consentSignaturePath!).exists(), true);
      expect(await File(restoredMember.consentPhotoPath!).exists(), true);
    });

    test('Mutable entities and ClubSnapshot round-trip updatedAt and deletedAt in JSON, Excel, and legacy rows', () {
      final tUpdated = DateTime(2026, 4, 1, 10, 0);
      final tDeleted = DateTime(2026, 4, 2, 12, 0);
      final tConsent = DateTime(2026, 4, 3, 9, 30);

      final member = Member(
        id: 'm_ts',
        firstName: 'Ken',
        lastName: 'Masters',
        address: '1 Dojo Rd',
        email: 'ken@dojo.org',
        dob: DateTime(1995, 2, 14),
        mobile: '0400111222',
        emergencyContact: 'Ryu',
        medicalHistory: MedicalHistory(),
        heardAbout: 'Tournament',
        updatedAt: tUpdated,
        deletedAt: tDeleted,
      );
      final session = ClassSession(
        id: 's_ts',
        name: 'Sparring',
        dateTime: DateTime(2026, 4, 1, 18, 0),
        updatedAt: tUpdated,
        deletedAt: tDeleted,
      );
      final grade = GradeLevel(
        id: 'g_ts',
        name: 'Brown Belt',
        techniques: ['Mawashi Geri'],
        updatedAt: tUpdated,
        deletedAt: tDeleted,
      );
      final studentGrade = StudentGrade(
        id: 'sg_ts',
        memberId: 'm_ts',
        gradeId: 'g_ts',
        date: DateTime(2026, 4, 1, 19, 0),
        updatedAt: tUpdated,
        deletedAt: tDeleted,
      );
      final priceRule = PriceRule(
        id: 'pr_ts',
        price: 15.0,
        effectiveDate: DateTime(2026, 4, 1),
        updatedAt: tUpdated,
        deletedAt: tDeleted,
      );

      final snapshot = ClubSnapshot(
        members: [member],
        classSessions: [session],
        gradeLevels: [grade],
        studentGrades: [studentGrade],
        priceRules: [priceRule],
        consentDocumentText: 'Updated Waiver v3',
        consentDocumentUpdatedAt: tConsent,
      );

      // JSON round-trip
      final fromJson = ClubSnapshot.fromJson(snapshot.toJson());
      expect(fromJson.members.single.updatedAt, tUpdated);
      expect(fromJson.members.single.deletedAt, tDeleted);
      expect(fromJson.classSessions.single.updatedAt, tUpdated);
      expect(fromJson.classSessions.single.deletedAt, tDeleted);
      expect(fromJson.gradeLevels.single.updatedAt, tUpdated);
      expect(fromJson.gradeLevels.single.deletedAt, tDeleted);
      expect(fromJson.studentGrades.single.updatedAt, tUpdated);
      expect(fromJson.studentGrades.single.deletedAt, tDeleted);
      expect(fromJson.priceRules.single.updatedAt, tUpdated);
      expect(fromJson.priceRules.single.deletedAt, tDeleted);
      expect(fromJson.consentDocumentUpdatedAt, tConsent);

      // Excel round-trip
      final excelDecoded = codec.decodeExcel(codec.encodeExcel(snapshot));
      expect(excelDecoded.members.single.updatedAt, tUpdated);
      expect(excelDecoded.members.single.deletedAt, tDeleted);
      expect(excelDecoded.classSessions.single.updatedAt, tUpdated);
      expect(excelDecoded.classSessions.single.deletedAt, tDeleted);
      expect(excelDecoded.gradeLevels.single.updatedAt, tUpdated);
      expect(excelDecoded.gradeLevels.single.deletedAt, tDeleted);
      expect(excelDecoded.studentGrades.single.updatedAt, tUpdated);
      expect(excelDecoded.studentGrades.single.deletedAt, tDeleted);
      expect(excelDecoded.priceRules.single.updatedAt, tUpdated);
      expect(excelDecoded.priceRules.single.deletedAt, tDeleted);
      expect(excelDecoded.consentDocumentUpdatedAt, tConsent);

      // Legacy JSON & legacy positional rows omitting updatedAt/deletedAt remain backwards-compatible
      final legacyMember = Member.fromJson({
        'id': 'm_leg',
        'firstName': 'Ryu',
        'lastName': 'Hoshi',
        'address': 'Japan',
        'email': 'ryu@dojo.org',
        'dob': '1990-07-21T00:00:00.000',
        'mobile': '0400000000',
        'emergencyContact': 'Gouken',
      });
      expect(legacyMember.updatedAt, isNotNull);
      expect(legacyMember.deletedAt, isNull);

      final legacyRuleRow = PriceRule.fromRow(['pr_leg', '9.0', '2025-01-01T00:00:00.000']);
      expect(legacyRuleRow.updatedAt, isNotNull);
      expect(legacyRuleRow.deletedAt, isNull);
    });

    test('mergeSnapshots resolves conflicts via updatedAt, respects deletedAt tombstones, and unions append-only records', () {
      final t1 = DateTime(2026, 3, 1, 10, 0);
      final t2 = DateTime(2026, 3, 2, 10, 0);
      final t3 = DateTime(2026, 3, 3, 10, 0);

      final base = ClubSnapshot(
        members: [
          // m_local_newer: base has t2, incoming has t1 -> base (t2) must win
          Member(
            id: 'm_local_newer',
            firstName: 'LocalNewer',
            lastName: 'User',
            address: 'New Addr',
            email: 'local@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000001',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t2,
          ),
          // m_remote_deleted: base has active at t1, incoming has tombstone at t2 -> tombstone (t2) must win
          Member(
            id: 'm_remote_deleted',
            firstName: 'SoonDeleted',
            lastName: 'User',
            address: 'Addr',
            email: 'del@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000002',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t1,
          ),
          // m_local_deleted: base has tombstone at t2, incoming has older active at t1 -> tombstone (t2) must win (no resurrection)
          Member(
            id: 'm_local_deleted',
            firstName: 'AlreadyDeleted',
            lastName: 'User',
            address: 'Addr',
            email: 'localdel@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000003',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t2,
            deletedAt: t2,
          ),
          // m_reupdated_after_delete: base has tombstone at t1, incoming has active update at t3 -> active (t3) wins
          Member(
            id: 'm_reupdated_after_delete',
            firstName: 'Restored',
            lastName: 'Old',
            address: 'Addr',
            email: 'restored@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000004',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t1,
            deletedAt: t1,
          ),
        ],
        classSessions: [
          ClassSession(
            id: 's1',
            name: 'Base Newer Session',
            dateTime: t1,
            isCompleted: true,
            updatedAt: t3,
          ),
        ],
        gradeLevels: [
          GradeLevel(
            id: 'g1',
            name: 'Base Older Grade',
            techniques: ['A'],
            updatedAt: t1,
          ),
        ],
        studentGrades: [
          StudentGrade(
            id: 'sg1',
            memberId: 'm_local_newer',
            gradeId: 'g1',
            date: t1,
            notes: 'Base Newer Note',
            updatedAt: t2,
          ),
        ],
        priceRules: [
          PriceRule(
            id: 'pr_deleted_remotely',
            price: 10.0,
            effectiveDate: t1,
            updatedAt: t1,
          ),
          PriceRule(
            id: 'pr_local_newer',
            price: 14.0,
            effectiveDate: t1,
            updatedAt: t3,
          ),
        ],
        transactions: [
          Transaction(
            id: 'tx_base',
            memberId: 'm_local_newer',
            amount: 20.0,
            date: t1,
            description: 'Payment 1',
            type: TransactionType.payment,
          ),
        ],
        attendance: [
          ClassAttendance(
            id: 'att_base',
            memberId: 'm_local_newer',
            date: t1,
            classSessionId: 's1',
          ),
        ],
        consentDocumentText: 'Local Newer Consent Text',
        consentDocumentUpdatedAt: t3,
      );

      final incoming = ClubSnapshot(
        members: [
          Member(
            id: 'm_local_newer',
            firstName: 'StaleRemote',
            lastName: 'User',
            address: 'Old Addr',
            email: 'local@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000001',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t1,
          ),
          Member(
            id: 'm_remote_deleted',
            firstName: 'SoonDeleted',
            lastName: 'User',
            address: 'Addr',
            email: 'del@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000002',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t2,
            deletedAt: t2,
          ),
          Member(
            id: 'm_local_deleted',
            firstName: 'AlreadyDeleted',
            lastName: 'User',
            address: 'Addr',
            email: 'localdel@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000003',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t1,
          ),
          Member(
            id: 'm_reupdated_after_delete',
            firstName: 'Restored',
            lastName: 'New',
            address: 'Addr',
            email: 'restored@dojo.org',
            dob: DateTime(2000, 1, 1),
            mobile: '0400000004',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: t3,
          ),
        ],
        classSessions: [
          ClassSession(
            id: 's1',
            name: 'Incoming Older Session',
            dateTime: t1,
            isCompleted: false,
            updatedAt: t1,
          ),
        ],
        gradeLevels: [
          GradeLevel(
            id: 'g1',
            name: 'Incoming Newer Grade',
            techniques: ['A', 'B'],
            updatedAt: t2,
          ),
        ],
        studentGrades: [
          StudentGrade(
            id: 'sg1',
            memberId: 'm_local_newer',
            gradeId: 'g1',
            date: t1,
            notes: 'Incoming Older Note',
            updatedAt: t1,
          ),
        ],
        priceRules: [
          PriceRule(
            id: 'pr_deleted_remotely',
            price: 10.0,
            effectiveDate: t1,
            updatedAt: t2,
            deletedAt: t2,
          ),
          PriceRule(
            id: 'pr_local_newer',
            price: 9.0,
            effectiveDate: t1,
            updatedAt: t1,
          ),
        ],
        transactions: [
          Transaction(
            id: 'tx_incoming',
            memberId: 'm_local_newer',
            amount: -10.0,
            date: t2,
            description: 'Class Fee',
            type: TransactionType.classFee,
          ),
        ],
        attendance: [
          ClassAttendance(
            id: 'att_incoming',
            memberId: 'm_local_newer',
            date: t2,
            classSessionId: 's1',
          ),
        ],
        consentDocumentText: 'Stale Incoming Consent Text',
        consentDocumentUpdatedAt: t1,
      );

      final merged = codec.mergeSnapshots(base, incoming);

      // 1. Member conflict resolution & tombstones
      final mLocalNewer = merged.members.firstWhere((m) => m.id == 'm_local_newer');
      expect(mLocalNewer.firstName, 'LocalNewer');
      expect(mLocalNewer.updatedAt, t2);
      expect(mLocalNewer.deletedAt, isNull);

      final mRemoteDeleted = merged.members.firstWhere((m) => m.id == 'm_remote_deleted');
      expect(mRemoteDeleted.deletedAt, t2);
      expect(mRemoteDeleted.isDeleted, isTrue);

      final mLocalDeleted = merged.members.firstWhere((m) => m.id == 'm_local_deleted');
      expect(mLocalDeleted.deletedAt, t2);
      expect(mLocalDeleted.isDeleted, isTrue);

      final mReupdated = merged.members.firstWhere((m) => m.id == 'm_reupdated_after_delete');
      expect(mReupdated.lastName, 'New');
      expect(mReupdated.deletedAt, isNull);
      expect(mReupdated.updatedAt, t3);

      expect(
        merged.activeMembers.map((m) => m.id).toSet(),
        {'m_local_newer', 'm_reupdated_after_delete'},
      );

      // 2. ClassSession, GradeLevel, StudentGrade, PriceRule conflict resolution & tombstones
      expect(merged.classSessions.single.name, 'Base Newer Session');
      expect(merged.classSessions.single.isCompleted, isTrue);
      expect(merged.gradeLevels.single.name, 'Incoming Newer Grade');
      expect(merged.studentGrades.single.notes, 'Base Newer Note');

      final prDeleted = merged.priceRules.firstWhere((p) => p.id == 'pr_deleted_remotely');
      expect(prDeleted.deletedAt, t2);
      expect(merged.activePriceRules.single.id, 'pr_local_newer');
      expect(merged.activePriceRules.single.price, 14.0);

      // 3. Consent document conflict resolution
      expect(merged.consentDocumentText, 'Local Newer Consent Text');
      expect(merged.consentDocumentUpdatedAt, t3);

      // 4. Append-only Transaction & ClassAttendance unioned by ID
      expect(merged.transactions.map((t) => t.id).toSet(), {'tx_base', 'tx_incoming'});
      expect(merged.attendance.map((a) => a.id).toSet(), {'att_base', 'att_incoming'});
    });

    test('ClubController records tombstones for deleted members and price rules and prevents resurrection on merge', () async {
      final tOld = DateTime(2026, 1, 10, 8, 0);
      final staleServerSnapshot = ClubSnapshot(
        members: [
          Member(
            id: 'm_keep',
            firstName: 'Keep',
            lastName: 'Me',
            address: '1 St',
            email: 'keep@dojo.org',
            dob: DateTime(1995, 1, 1),
            mobile: '0400000001',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: tOld,
          ),
          Member(
            id: 'm_del',
            firstName: 'Delete',
            lastName: 'Me',
            address: '2 St',
            email: 'del@dojo.org',
            dob: DateTime(1995, 1, 1),
            mobile: '0400000002',
            emergencyContact: 'EC',
            medicalHistory: MedicalHistory(),
            heardAbout: 'Web',
            updatedAt: tOld,
          ),
        ],
        studentGrades: [
          StudentGrade(
            id: 'sg_del',
            memberId: 'm_del',
            gradeId: 'g1',
            date: tOld,
            notes: 'Yellow belt grading',
            updatedAt: tOld,
          ),
        ],
        priceRules: [
          PriceRule(
            id: 'pr_keep',
            price: 10.0,
            effectiveDate: DateTime(2025, 1, 1),
            updatedAt: tOld,
          ),
          PriceRule(
            id: 'pr_del',
            price: 12.0,
            effectiveDate: DateTime(2026, 1, 1),
            updatedAt: tOld,
          ),
        ],
        consentDocumentText: 'Old Consent v1',
        consentDocumentUpdatedAt: tOld,
      );

      final repo = InMemoryClubRepository(staleServerSnapshot);
      final controller = ClubController(repository: repo, archiveCodec: codec);
      await controller.init();

      expect(controller.members.length, 2);
      expect(controller.priceRules.length, 2);

      // Delete member m_del and remove price rule pr_del
      await controller.deleteMember('m_del');
      controller.priceRules.removeWhere((r) => r.id == 'pr_del');
      await controller.savePriceRules(controller.priceRules);
      await controller.updateConsentDoc('New Consent v2');

      // Active lists in controller exclude deleted entities
      expect(controller.members.map((m) => m.id).toList(), ['m_keep']);
      expect(controller.studentGrades, isEmpty);
      expect(controller.priceRules.map((p) => p.id).toList(), ['pr_keep']);

      // Persisted snapshot retains tombstones with deletedAt != null
      final persisted = await repo.loadSnapshot();
      final deletedMember = persisted.members.firstWhere((m) => m.id == 'm_del');
      expect(deletedMember.deletedAt, isNotNull);
      expect(deletedMember.updatedAt.isAfter(tOld), isTrue);

      final deletedStudentGrade = persisted.studentGrades.firstWhere((sg) => sg.id == 'sg_del');
      expect(deletedStudentGrade.deletedAt, isNotNull);

      final deletedRule = persisted.priceRules.firstWhere((p) => p.id == 'pr_del');
      expect(deletedRule.deletedAt, isNotNull);
      expect(deletedRule.updatedAt.isAfter(tOld), isTrue);

      expect(persisted.consentDocumentText, 'New Consent v2');
      expect(persisted.consentDocumentUpdatedAt.isAfter(tOld), isTrue);

      // Merging the stale snapshot (e.g. from backup/sync) must NOT resurrect deleted member or price rule
      final staleZip = codec.encodeZip(staleServerSnapshot);
      await controller.importArchiveBytes(staleZip, fileName: 'stale.zip');

      expect(controller.members.map((m) => m.id).toList(), ['m_keep']);
      expect(controller.studentGrades, isEmpty);
      expect(controller.priceRules.map((p) => p.id).toList(), ['pr_keep']);
      expect(controller.consentDocumentText, 'New Consent v2');
    });
  });
}

