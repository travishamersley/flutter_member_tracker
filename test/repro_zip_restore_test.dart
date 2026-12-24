import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/services/club_archive_codec.dart';
import 'package:membership_tracker/services/club_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Zip & Excel backup/restore via file_selector (no zenity required)', () {
    late Directory tempDir;
    XFile? fileToReturn;
    FileSaveLocation? saveLocationToReturn;
    late InMemoryClubRepository repo;
    late ClubArchiveCodec codec;
    late ClubController controller;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('repro_zip_restore_');
      fileToReturn = null;
      saveLocationToReturn = null;

      repo = InMemoryClubRepository();
      codec = ClubArchiveCodec();
      controller = ClubController(
        repository: repo,
        archiveCodec: codec,
        mediaDirectoryProvider: () async => Directory('${tempDir.path}/media'),
        openFileHandler: ({acceptedTypeGroups}) async => fileToReturn,
        saveLocationHandler: ({suggestedName, acceptedTypeGroups}) async =>
            saveLocationToReturn,
      );
      await controller.init();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('exportToZip saves zip archive via getSaveLocation and importExcel restores it via openFile', () async {
      final sigFile = File('${tempDir.path}/sig_1.png');
      await sigFile.writeAsBytes(utf8.encode('signature-bytes'));

      await controller.addMemberObj(
        Member(
          id: 'm_zip',
          firstName: 'Miyamoto',
          lastName: 'Musashi',
          address: '10 Dojo Lane',
          email: 'musashi@dojo.jp',
          dob: DateTime(1990, 4, 10),
          mobile: '0400123456',
          emergencyContact: 'Otsu',
          medicalHistory: MedicalHistory(),
          heardAbout: 'Scroll',
          consentSigned: true,
          consentSignaturePath: sigFile.path,
          consentDocText: 'Signed Dojo Waiver',
        ),
      );

      final zipOutPath = '${tempDir.path}/exported_backup.zip';
      saveLocationToReturn = FileSaveLocation(zipOutPath);

      final exported = await controller.exportToZip();
      expect(exported, isTrue);
      expect(controller.lastError, isNull);
      expect(await File(zipOutPath).exists(), isTrue);

      // Clear local controller state and restore from the saved zip via importExcel()
      final freshRepo = InMemoryClubRepository();
      final freshController = ClubController(
        repository: freshRepo,
        archiveCodec: codec,
        mediaDirectoryProvider: () async => Directory('${tempDir.path}/restored_media'),
        openFileHandler: ({acceptedTypeGroups}) async => fileToReturn,
        saveLocationHandler: ({suggestedName, acceptedTypeGroups}) async =>
            saveLocationToReturn,
      );
      await freshController.init();
      expect(freshController.members, isEmpty);

      fileToReturn = XFile(zipOutPath);
      final imported = await freshController.importExcel();

      expect(imported, isTrue);
      expect(freshController.lastError, isNull);
      expect(freshController.members.length, 1);
      final restored = freshController.members.single;
      expect(restored.firstName, 'Miyamoto');
      expect(restored.consentSignaturePath, '${tempDir.path}/restored_media/sig_1.png');
      expect(await File(restored.consentSignaturePath!).exists(), isTrue);
    });

    test('cancelling openFile or getSaveLocation returns false and sets no error', () async {
      fileToReturn = null;
      saveLocationToReturn = null;

      expect(await controller.importExcel(), isFalse);
      expect(controller.lastError, isNull);

      expect(await controller.exportToZip(), isFalse);
      expect(controller.lastError, isNull);

      expect(await controller.exportToExcel(), isFalse);
      expect(controller.lastError, isNull);
    });

    testWidgets('DashboardScreen shows SnackBar only when restore completes, not on cancel', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DashboardScreen(controller: controller),
        ),
      );

      final dashboardImportBtn = find.text('Import from Excel / Zip Backup');
      await tester.ensureVisible(dashboardImportBtn);
      await tester.pumpAndSettle();

      // 1. Cancel file picker on DashboardScreen -> no SnackBar
      fileToReturn = null;
      await tester.tap(dashboardImportBtn);
      await tester.pump();
      expect(find.text('Backup imported successfully.'), findsNothing);

      // 2. Pick valid zip on DashboardScreen -> shows SnackBar
      final zipBytes = codec.encodeZip(
        ClubSnapshot(
          members: [
            Member(
              id: 'm_ui',
              firstName: 'Hana',
              lastName: 'Kano',
              address: '1 Way',
              email: 'hana@dojo.jp',
              dob: DateTime(2001, 1, 1),
              mobile: '0411111111',
              emergencyContact: 'Parent',
              medicalHistory: MedicalHistory(),
              heardAbout: 'Web',
            ),
          ],
          priceRules: ClubSnapshot.defaultPriceRules(),
        ),
      );
      fileToReturn = XFile.fromData(
        zipBytes,
        name: 'ui_backup.zip',
        path: 'ui_backup.zip',
      );

      await tester.tap(dashboardImportBtn);
      await tester.pumpAndSettle();
      expect(controller.lastError, isNull);
      expect(controller.members.single.firstName, 'Hana');
      expect(find.text('Backup imported successfully.'), findsOneWidget);
    });
  });
}
