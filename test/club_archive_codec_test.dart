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
  });
}

