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
    'UpdatedAt',
    'DeletedAt',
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
    'UpdatedAt',
    'DeletedAt',
  ];

  static const List<String> gradeLevelHeaders = [
    'ID',
    'Name',
    'Techniques',
    'UpdatedAt',
    'DeletedAt',
  ];

  static const List<String> studentGradeHeaders = [
    'ID',
    'MemberID',
    'GradeID',
    'Date',
    'Notes',
    'AreasOfImprovement',
    'TechniqueRatings',
    'UpdatedAt',
    'DeletedAt',
  ];

  static const List<String> priceRuleHeaders = [
    'ID',
    'Price',
    'EffectiveDate',
    'UpdatedAt',
    'DeletedAt',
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
    sheetObject.appendRow(
      _convertToCells([
        'consentDocumentUpdatedAt',
        snapshot.consentDocumentUpdatedAt.toIso8601String(),
      ]),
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
    DateTime? parsedConsentUpdatedAt;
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
        } else if (strRow[0] == 'consentDocumentUpdatedAt' &&
            strRow[1].isNotEmpty) {
          parsedConsentUpdatedAt = parseClubDate(strRow[1]);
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
      consentDocumentUpdatedAt: parsedConsentUpdatedAt,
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

    T selectWinner<T>(
      T existing,
      T updated,
      DateTime Function(T) getUpdatedAt,
      DateTime? Function(T) getDeletedAt,
    ) {
      final existingDeleted = getDeletedAt(existing);
      final updatedDeleted = getDeletedAt(updated);

      if (existingDeleted != null && updatedDeleted != null) {
        return !updatedDeleted.isBefore(existingDeleted) ? updated : existing;
      }
      if (updatedDeleted != null) {
        return !updatedDeleted.isBefore(getUpdatedAt(existing))
            ? updated
            : existing;
      }
      if (existingDeleted != null) {
        return getUpdatedAt(updated).isAfter(existingDeleted)
            ? updated
            : existing;
      }
      return !getUpdatedAt(updated).isBefore(getUpdatedAt(existing))
          ? updated
          : existing;
    }

    Member mergeMember(Member existing, Member updated) {
      final winner = selectWinner<Member>(
        existing,
        updated,
        (m) => m.updatedAt,
        (m) => m.deletedAt,
      );
      final loser = identical(winner, updated) ? existing : updated;

      final sigPath =
          (winner.consentSignaturePath != null &&
              winner.consentSignaturePath!.isNotEmpty)
          ? winner.consentSignaturePath
          : loser.consentSignaturePath;
      final photoPath =
          (winner.consentPhotoPath != null &&
              winner.consentPhotoPath!.isNotEmpty)
          ? winner.consentPhotoPath
          : loser.consentPhotoPath;
      final cDate = winner.consentDate ?? loser.consentDate;
      final cDoc =
          (winner.consentDocText != null &&
              winner.consentDocText!.isNotEmpty)
          ? winner.consentDocText
          : loser.consentDocText;
      final hasPreservedArtifact =
          sigPath != null || photoPath != null || cDate != null || cDoc != null;

      final effectiveUpdatedAt =
          (winner.deletedAt != null &&
              winner.updatedAt.isBefore(winner.deletedAt!))
          ? winner.deletedAt!
          : winner.updatedAt;

      return Member(
        id: winner.id,
        firstName: winner.firstName,
        lastName: winner.lastName,
        address: winner.address,
        email: winner.email,
        dob: winner.dob,
        mobile: winner.mobile,
        homePhone: winner.homePhone,
        emergencyContact: winner.emergencyContact,
        medicalHistory: winner.medicalHistory,
        hasBeenSuspended: winner.hasBeenSuspended,
        suspendedDetails: winner.suspendedDetails,
        heardAbout: winner.heardAbout,
        legalGuardian: winner.legalGuardian,
        consentSigned:
            winner.consentSigned ||
            (loser.consentSigned && hasPreservedArtifact),
        familyGroupId: winner.familyGroupId,
        balance: existing.balance,
        consentSignaturePath: sigPath,
        consentPhotoPath: photoPath,
        consentDate: cDate,
        consentDocText: cDoc,
        updatedAt: effectiveUpdatedAt,
        deletedAt: winner.deletedAt,
      );
    }

    final bool useIncomingConsent;
    if (incoming.consentDocumentUpdatedAt.isAfter(
      base.consentDocumentUpdatedAt,
    )) {
      useIncomingConsent = true;
    } else if (base.consentDocumentUpdatedAt.isAfter(
      incoming.consentDocumentUpdatedAt,
    )) {
      useIncomingConsent = false;
    } else {
      useIncomingConsent =
          incoming.consentDocumentText.isNotEmpty &&
          incoming.consentDocumentText !=
              ClubSnapshot.defaultConsentDocumentText;
    }

    final mergedConsentText = useIncomingConsent
        ? incoming.consentDocumentText
        : base.consentDocumentText;
    final mergedConsentUpdatedAt = useIncomingConsent
        ? incoming.consentDocumentUpdatedAt
        : base.consentDocumentUpdatedAt;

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
        (existing, updated) => selectWinner<ClassSession>(
          existing,
          updated,
          (s) => s.updatedAt,
          (s) => s.deletedAt,
        ),
      ),
      gradeLevels: mergeById<GradeLevel>(
        base.gradeLevels,
        incoming.gradeLevels,
        (g) => g.id,
        (existing, updated) => selectWinner<GradeLevel>(
          existing,
          updated,
          (g) => g.updatedAt,
          (g) => g.deletedAt,
        ),
      ),
      studentGrades: mergeById<StudentGrade>(
        base.studentGrades,
        incoming.studentGrades,
        (sg) => sg.id,
        (existing, updated) => selectWinner<StudentGrade>(
          existing,
          updated,
          (sg) => sg.updatedAt,
          (sg) => sg.deletedAt,
        ),
      ),
      priceRules: mergeById<PriceRule>(
        base.priceRules,
        incoming.priceRules,
        (p) => p.id,
        (existing, updated) => selectWinner<PriceRule>(
          existing,
          updated,
          (p) => p.updatedAt,
          (p) => p.deletedAt,
        ),
      ),
      consentDocumentText: mergedConsentText,
      consentDocumentUpdatedAt: mergedConsentUpdatedAt,
    );
  }
}

