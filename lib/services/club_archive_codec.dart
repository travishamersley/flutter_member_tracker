import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:membership_tracker/models.dart';
import 'package:uuid/uuid.dart';

class ClubArchiveBundle {
  final ClubSnapshot snapshot;
  final Map<String, Uint8List> images;

  const ClubArchiveBundle({
    required this.snapshot,
    this.images = const {},
  });
}

class ClubArchiveCodec {
  static const List<String> memberHeaders = [
    'ID',
    'FirstName',
    'LastName',
    'Address',
    'Email',
    'DOB',
    'Mobile',
    'HomePhone',
    'EmergencyContact',
    'MedicalHistory',
    'HasBeenSuspended',
    'SuspendedDetails',
    'HeardAbout',
    'LegalGuardian',
    'ConsentSigned',
    'FamilyGroupId',
    'ConsentSignaturePath',
    'ConsentPhotoPath',
    'ConsentDate',
    'ConsentDocText',
  ];

  static const List<String> transactionHeaders = [
    'ID',
    'MemberID',
    'Amount',
    'Date',
    'Description',
    'ClassSessionID',
    'Type',
  ];

  static const List<String> attendanceHeaders = [
    'ID',
    'MemberID',
    'Date',
    'ClassType',
    'ClassSessionID',
    'IsGrading',
  ];

  static const List<String> classSessionHeaders = [
    'ID',
    'Name',
    'DateTime',
    'IsCompleted',
    'IsGrading',
  ];

  static const List<String> gradeLevelHeaders = [
    'ID',
    'Name',
    'Techniques',
  ];

  static const List<String> studentGradeHeaders = [
    'ID',
    'MemberID',
    'GradeID',
    'Date',
    'Notes',
    'AreasOfImprovement',
    'TechniqueRatings',
  ];

  static const List<String> priceRuleHeaders = [
    'ID',
    'Price',
    'EffectiveDate',
  ];

  static const List<String> metadataHeaders = [
    'Key',
    'Value',
  ];

  List<CellValue> _convertToCells(List<dynamic> rowData) {
    return rowData.map((e) => TextCellValue(e.toString())).toList();
  }

  List<CellValue> _convertHeaders(List<String> headers) {
    return headers.map((e) => TextCellValue(e)).toList();
  }

  Uint8List encodeExcel(ClubSnapshot snapshot) {
    final excel = Excel.createExcel();
    excel.rename('Sheet1', 'Members');

    Sheet sheetObject = excel['Members'];
    sheetObject.appendRow(_convertHeaders(memberHeaders));
    for (final m in snapshot.members) {
      sheetObject.appendRow(_convertToCells(m.toRow()));
    }

    sheetObject = excel['Transactions'];
    sheetObject.appendRow(_convertHeaders(transactionHeaders));
    for (final t in snapshot.transactions) {
      sheetObject.appendRow(_convertToCells(t.toRow()));
    }

    sheetObject = excel['Attendance'];
    sheetObject.appendRow(_convertHeaders(attendanceHeaders));
    for (final a in snapshot.attendance) {
      sheetObject.appendRow(_convertToCells(a.toRow()));
    }

    sheetObject = excel['ClassSessions'];
    sheetObject.appendRow(_convertHeaders(classSessionHeaders));
    for (final s in snapshot.classSessions) {
      sheetObject.appendRow(_convertToCells(s.toRow()));
    }

    sheetObject = excel['GradeLevels'];
    sheetObject.appendRow(_convertHeaders(gradeLevelHeaders));
    for (final g in snapshot.gradeLevels) {
      sheetObject.appendRow(_convertToCells(g.toRow()));
    }

    sheetObject = excel['StudentGrades'];
    sheetObject.appendRow(_convertHeaders(studentGradeHeaders));
    for (final sg in snapshot.studentGrades) {
      sheetObject.appendRow(_convertToCells(sg.toRow()));
    }

    sheetObject = excel['PriceRules'];
    sheetObject.appendRow(_convertHeaders(priceRuleHeaders));
    for (final pr in snapshot.priceRules) {
      sheetObject.appendRow(_convertToCells(pr.toRow()));
    }

    sheetObject = excel['ClubMetadata'];
    sheetObject.appendRow(_convertHeaders(metadataHeaders));
    sheetObject.appendRow(
      _convertToCells(['consentDocumentText', snapshot.consentDocumentText]),
    );

    final fileBytes = excel.save();
    if (fileBytes == null) {
      throw StateError('Failed to encode Excel workbook');
    }
    return Uint8List.fromList(fileBytes);
  }

  ClubSnapshot decodeExcel(Uint8List bytes) {
    final excel = Excel.decodeBytes(bytes);
    const uuid = Uuid();

    List<String> extractRow(List<Data?> row, int targetLength) {
      final strRow = row
          .map((cell) => cell?.value?.toString().trim() ?? '')
          .toList();
      while (strRow.length < targetLength) {
        strRow.add('');
      }
      return strRow;
    }

    List<T> processSheet<T>(
      String sheetName,
      int columnCount,
      T Function(List<String>) parser, {
      bool generateIdIfBlank = true,
    }) {
      final items = <T>[];
      if (!excel.tables.containsKey(sheetName)) return items;

      final sheet = excel.tables[sheetName]!;
      bool isHeader = true;
      for (final row in sheet.rows) {
        if (isHeader) {
          isHeader = false;
          continue;
        }
        final strRow = extractRow(row, columnCount);
        if (strRow.every((element) => element.isEmpty)) continue;

        if (generateIdIfBlank && strRow[0].isEmpty) {
          strRow[0] = uuid.v4();
        }

        try {
          items.add(parser(strRow));
        } catch (_) {
          // Per-row isolation: skip malformed row without failing the sheet
        }
      }
      return items;
    }

    String? parsedConsentText;
    if (excel.tables.containsKey('ClubMetadata')) {
      final sheet = excel.tables['ClubMetadata']!;
      bool isHeader = true;
      for (final row in sheet.rows) {
        if (isHeader) {
          isHeader = false;
          continue;
        }
        final strRow = extractRow(row, 2);
        if (strRow[0] == 'consentDocumentText' && strRow[1].isNotEmpty) {
          parsedConsentText = strRow[1];
        }
      }
    }

    return ClubSnapshot(
      members: processSheet(
        'Members',
        memberHeaders.length,
        (row) => Member.fromRow(row),
      ),
      transactions: processSheet(
        'Transactions',
        transactionHeaders.length,
        (row) => Transaction.fromRow(row),
      ),
      attendance: processSheet(
        'Attendance',
        attendanceHeaders.length,
        (row) => ClassAttendance.fromRow(row),
      ),
      classSessions: processSheet(
        'ClassSessions',
        classSessionHeaders.length,
        (row) => ClassSession.fromRow(row),
      ),
      gradeLevels: processSheet(
        'GradeLevels',
        gradeLevelHeaders.length,
        (row) => GradeLevel.fromRow(row),
      ),
      studentGrades: processSheet(
        'StudentGrades',
        studentGradeHeaders.length,
        (row) => StudentGrade.fromRow(row),
      ),
      priceRules: processSheet(
        'PriceRules',
        priceRuleHeaders.length,
        (row) => PriceRule.fromRow(row),
      ),
      consentDocumentText: parsedConsentText,
    );
  }

  Uint8List encodeZip(
    ClubSnapshot snapshot, {
    Map<String, Uint8List> images = const {},
  }) {
    final archive = Archive();

    final jsonString = jsonEncode(snapshot.toJson());
    final jsonBytes = utf8.encode(jsonString);
    archive.addFile(ArchiveFile('data.json', jsonBytes.length, jsonBytes));

    for (final entry in images.entries) {
      final cleanName = entry.key.split('/').last.split('\\').last;
      if (cleanName.isEmpty) continue;
      archive.addFile(
        ArchiveFile('images/$cleanName', entry.value.length, entry.value),
      );
    }

    final zipData = ZipEncoder().encode(archive);
    if (zipData == null) {
      throw StateError('Failed to encode ZIP archive');
    }
    return Uint8List.fromList(zipData);
  }

  ClubArchiveBundle decodeZip(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    ClubSnapshot? snapshot;
    final images = <String, Uint8List>{};

    for (final file in archive) {
      if (!file.isFile) continue;
      final contentBytes = Uint8List.fromList(file.content as List<int>);
      if (file.name == 'data.json') {
        final jsonStr = utf8.decode(contentBytes);
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map) {
          snapshot = ClubSnapshot.fromJson(Map<String, dynamic>.from(decoded));
        }
      } else if (file.name.startsWith('images/')) {
        final fileName = file.name.substring('images/'.length);
        if (fileName.isNotEmpty) {
          images[fileName] = contentBytes;
        }
      }
    }

    if (snapshot == null) {
      throw const FormatException('ZIP archive does not contain a valid data.json');
    }

    return ClubArchiveBundle(snapshot: snapshot, images: images);
  }

  ClubSnapshot mergeSnapshots(ClubSnapshot base, ClubSnapshot incoming) {
    List<T> mergeById<T>(
      List<T> current,
      List<T> next,
      String Function(T) getId, [
      T Function(T existing, T updated)? mergeItem,
    ]) {
      final result = List<T>.from(current);
      for (final item in next) {
        final id = getId(item);
        final idx = result.indexWhere((e) => getId(e) == id);
        if (idx != -1) {
          result[idx] = mergeItem != null
              ? mergeItem(result[idx], item)
              : item;
        } else {
          result.add(item);
        }
      }
      return result;
    }

    Member mergeMember(Member existing, Member updated) {
      final sigPath =
          (updated.consentSignaturePath != null &&
              updated.consentSignaturePath!.isNotEmpty)
          ? updated.consentSignaturePath
          : existing.consentSignaturePath;
      final photoPath =
          (updated.consentPhotoPath != null &&
              updated.consentPhotoPath!.isNotEmpty)
          ? updated.consentPhotoPath
          : existing.consentPhotoPath;
      final cDate = updated.consentDate ?? existing.consentDate;
      final cDoc =
          (updated.consentDocText != null &&
              updated.consentDocText!.isNotEmpty)
          ? updated.consentDocText
          : existing.consentDocText;
      final hasPreservedArtifact =
          sigPath != null || photoPath != null || cDate != null || cDoc != null;

      return Member(
        id: updated.id,
        firstName: updated.firstName,
        lastName: updated.lastName,
        address: updated.address,
        email: updated.email,
        dob: updated.dob,
        mobile: updated.mobile,
        homePhone: updated.homePhone,
        emergencyContact: updated.emergencyContact,
        medicalHistory: updated.medicalHistory,
        hasBeenSuspended: updated.hasBeenSuspended,
        suspendedDetails: updated.suspendedDetails,
        heardAbout: updated.heardAbout,
        legalGuardian: updated.legalGuardian,
        consentSigned:
            updated.consentSigned ||
            (existing.consentSigned && hasPreservedArtifact),
        familyGroupId: updated.familyGroupId,
        balance: existing.balance,
        consentSignaturePath: sigPath,
        consentPhotoPath: photoPath,
        consentDate: cDate,
        consentDocText: cDoc,
      );
    }

    final mergedConsentText =
        (incoming.consentDocumentText.isNotEmpty &&
            incoming.consentDocumentText !=
                ClubSnapshot.defaultConsentDocumentText)
        ? incoming.consentDocumentText
        : base.consentDocumentText;

    return ClubSnapshot(
      members: mergeById<Member>(
        base.members,
        incoming.members,
        (m) => m.id,
        mergeMember,
      ),
      transactions: mergeById<Transaction>(
        base.transactions,
        incoming.transactions,
        (t) => t.id,
      ),
      attendance: mergeById<ClassAttendance>(
        base.attendance,
        incoming.attendance,
        (a) => a.id,
      ),
      classSessions: mergeById<ClassSession>(
        base.classSessions,
        incoming.classSessions,
        (s) => s.id,
      ),
      gradeLevels: mergeById<GradeLevel>(
        base.gradeLevels,
        incoming.gradeLevels,
        (g) => g.id,
      ),
      studentGrades: mergeById<StudentGrade>(
        base.studentGrades,
        incoming.studentGrades,
        (sg) => sg.id,
      ),
      priceRules: mergeById<PriceRule>(
        base.priceRules,
        incoming.priceRules,
        (p) => p.id,
      ),
      consentDocumentText: mergedConsentText,
    );
  }
}

