import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ClubRepository interface & migration', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('club_repo_test_');
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('LocalClubRepository saves and loads named-field club_snapshot.json', () async {
      final repo = LocalClubRepository(
        directoryProvider: () async => tempDir,
        useWebPrefs: false,
      );

      final snapshot = ClubSnapshot(
        members: [
          Member(
            id: 'm1',
            firstName: 'Bruce',
            lastName: 'Lee',
            address: '1 Jeet Way',
            email: 'bruce@dojo.org',
            dob: DateTime(1940, 11, 27),
            mobile: '0400000001',
            emergencyContact: 'Linda',
            medicalHistory: MedicalHistory(backInjury: true),
            heardAbout: 'Master',
            consentSigned: true,
            consentDocText: 'Signed 1970 text',
          ),
        ],
        priceRules: [
          PriceRule(
            id: 'p1',
            price: 12.0,
            effectiveDate: DateTime(2025, 1, 1),
          ),
        ],
        consentDocumentText: 'Custom Club Waiver',
      );

      await repo.saveSnapshot(snapshot);

      final file = File('${tempDir.path}/${LocalClubRepository.snapshotFileName}');
      expect(await file.exists(), true);

      final loaded = await repo.loadSnapshot();
      expect(loaded.members.single.firstName, 'Bruce');
      expect(loaded.members.single.medicalHistory.backInjury, true);
      expect(loaded.members.single.consentDocText, 'Signed 1970 text');
      expect(loaded.priceRules.single.price, 12.0);
      expect(loaded.consentDocumentText, 'Custom Club Waiver');
    });

    test('LocalClubRepository transparently migrates legacy positional-row .json files and SharedPreferences, skipping corrupt rows', () async {
      SharedPreferences.setMockInitialValues({
        'priceRules': [
          jsonEncode({
            'id': 'legacy_rule',
            'price': 7.5,
            'effectiveDate': '2024-06-01T00:00:00.000',
          }),
        ],
        'consentDocumentText': 'Legacy SharedPrefs Waiver',
      });

      final legacyMembers = [
        // Valid legacy positional row
        [
          'm_legacy',
          'Chuck',
          'Norris',
          'Texas',
          'chuck@dojo.org',
          '1940-03-10T00:00:00.000',
          '0411111111',
          '',
          'Gena',
          '{"backInjury":false}',
          'false',
          '',
          'TV',
          '',
          'true',
          '',
          '/sig.png',
          '/photo.jpg',
          '2025-01-01T00:00:00.000',
          'Legacy signed doc',
        ],
        // Corrupt row (invalid date) — must be skipped without dropping 'm_legacy'!
        [
          'm_corrupt',
          'Bad',
          'Row',
          'Nowhere',
          'bad@dojo.org',
          'NOT_A_VALID_DATE',
        ],
      ];

      await File('${tempDir.path}/members.json')
          .writeAsString(jsonEncode(legacyMembers));

      final repo = LocalClubRepository(
        directoryProvider: () async => tempDir,
        useWebPrefs: false,
      );

      final migrated = await repo.loadSnapshot();
      expect(migrated.members.length, 1);
      expect(migrated.members.single.id, 'm_legacy');
      expect(migrated.members.single.firstName, 'Chuck');
      expect(migrated.members.single.consentDocText, 'Legacy signed doc');
      expect(migrated.priceRules.single.price, 7.5);
      expect(migrated.consentDocumentText, 'Legacy SharedPrefs Waiver');

      // Verify club_snapshot.json was written during migration
      final snapshotFile =
          File('${tempDir.path}/${LocalClubRepository.snapshotFileName}');
      expect(await snapshotFile.exists(), true);
    });
  });
}

