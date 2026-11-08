import 'dart:convert';
import 'package:uuid/uuid.dart';

enum TransactionType {
  payment,
  classFee,
  gradingFee,
  adjustment,
  merchandise,
  unknown
}

extension TransactionTypeExtension on TransactionType {
  String get name => toString().split('.').last;
  static TransactionType fromString(String str) {
    return TransactionType.values.firstWhere(
      (e) => e.name == str,
      orElse: () => TransactionType.unknown,
    );
  }
}

class PriceRule {
  final String id;
  final double price;
  final DateTime effectiveDate;
  DateTime updatedAt;
  DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  PriceRule({
    required this.id,
    required this.price,
    required this.effectiveDate,
    DateTime? updatedAt,
    this.deletedAt,
  }) : updatedAt = updatedAt ?? deletedAt ?? DateTime.now();

  factory PriceRule.create({
    required double price,
    required DateTime effectiveDate,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return PriceRule(
      id: const Uuid().v4(),
      price: price,
      effectiveDate: effectiveDate,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }

  PriceRule copyWith({
    String? id,
    double? price,
    DateTime? effectiveDate,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return PriceRule(
      id: id ?? this.id,
      price: price ?? this.price,
      effectiveDate: effectiveDate ?? this.effectiveDate,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'price': price,
    'effectiveDate': effectiveDate.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
  };

  factory PriceRule.fromJson(Map<String, dynamic> json) {
    final parsedDeletedAt = parseClubDate(json['deletedAt']?.toString() ?? '');
    return PriceRule(
      id: json['id'].toString(),
      price: (json['price'] is num)
          ? (json['price'] as num).toDouble()
          : double.parse(json['price'].toString()),
      effectiveDate: requireClubDate(
        json['effectiveDate']?.toString() ?? '',
        fieldName: 'PriceRule.effectiveDate',
      ),
      updatedAt:
          parseClubDate(json['updatedAt']?.toString() ?? '') ??
          parsedDeletedAt ??
          DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  factory PriceRule.fromRow(List<dynamic> row) {
    if (row.length < 3) {
      throw const FormatException('Invalid row received for PriceRule');
    }
    final price = double.tryParse(row[1].toString());
    if (price == null) {
      throw FormatException('Invalid price in PriceRule row: "${row[1]}"');
    }
    final parsedDeletedAt = row.length > 4
        ? parseClubDate(row[4].toString())
        : null;
    final parsedUpdatedAt = row.length > 3
        ? parseClubDate(row[3].toString())
        : null;
    return PriceRule(
      id: row[0].toString(),
      price: price,
      effectiveDate: requireClubDate(
        row[2].toString(),
        fieldName: 'PriceRule.effectiveDate',
      ),
      updatedAt: parsedUpdatedAt ?? parsedDeletedAt ?? DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  List<dynamic> toRow() => [
    id,
    price.toString(),
    effectiveDate.toIso8601String(),
    updatedAt.toIso8601String(),
    deletedAt?.toIso8601String() ?? '',
  ];
}

class MedicalHistory {
  bool backInjury;
  bool hernia;
  bool epilepsy;
  bool allergies;
  bool heartCondition;
  bool physicalDisability;
  bool asthma;
  bool psychological;
  bool other;
  String? otherDetails;

  MedicalHistory({
    this.backInjury = false,
    this.hernia = false,
    this.epilepsy = false,
    this.allergies = false,
    this.heartCondition = false,
    this.physicalDisability = false,
    this.asthma = false,
    this.psychological = false,
    this.other = false,
    this.otherDetails,
  });

  Map<String, dynamic> toJson() {
    return {
      'backInjury': backInjury,
      'hernia': hernia,
      'epilepsy': epilepsy,
      'allergies': allergies,
      'heartCondition': heartCondition,
      'physicalDisability': physicalDisability,
      'asthma': asthma,
      'psychological': psychological,
      'other': other,
      'otherDetails': otherDetails,
    };
  }

  factory MedicalHistory.fromJson(Map<String, dynamic> json) {
    return MedicalHistory(
      backInjury: json['backInjury'] ?? false,
      hernia: json['hernia'] ?? false,
      epilepsy: json['epilepsy'] ?? false,
      allergies: json['allergies'] ?? false,
      heartCondition: json['heartCondition'] ?? false,
      physicalDisability: json['physicalDisability'] ?? false,
      asthma: json['asthma'] ?? false,
      psychological: json['psychological'] ?? false,
      other: json['other'] ?? false,
      otherDetails: json['otherDetails'],
    );
  }

  @override
  String toString() {
    final List<String> conditions = [];
    if (backInjury) conditions.add("Back Injury");
    if (hernia) conditions.add("Hernia");
    if (epilepsy) conditions.add("Epilepsy");
    if (allergies) conditions.add("Allergies");
    if (heartCondition) conditions.add("Heart Condition");
    if (physicalDisability) conditions.add("Physical Disability");
    if (asthma) conditions.add("Asthma");
    if (psychological) conditions.add("Psychological");
    if (other) conditions.add("Other: ${otherDetails ?? ''}");

    if (conditions.isEmpty) return "None";
    return conditions.join(", ");
  }
}

class Member {
  final String id;
  String firstName;
  String lastName;
  String address;
  String email;
  DateTime dob;
  String mobile;
  String homePhone;
  String emergencyContact;
  MedicalHistory medicalHistory;
  bool hasBeenSuspended;
  String? suspendedDetails;
  String heardAbout;
  String? legalGuardian; // Required if age < 18
  bool consentSigned;

  String? familyGroupId;
  double balance;

  String? consentSignaturePath;
  String? consentPhotoPath;
  DateTime? consentDate;
  String? consentDocText;
  DateTime updatedAt;
  DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  Member({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.address,
    required this.email,
    required this.dob,
    required this.mobile,
    this.homePhone = "",
    required this.emergencyContact,
    required this.medicalHistory,
    this.hasBeenSuspended = false,
    this.suspendedDetails,
    required this.heardAbout,
    this.legalGuardian,
    this.consentSigned = false,
    this.familyGroupId,
    this.balance = 0.0,
    this.consentSignaturePath,
    this.consentPhotoPath,
    this.consentDate,
    this.consentDocText,
    DateTime? updatedAt,
    this.deletedAt,
  }) : updatedAt = updatedAt ?? deletedAt ?? DateTime.now();

  factory Member.create({
    required String firstName,
    required String lastName,
    required String address,
    required String email,
    required DateTime dob,
    required String mobile,
    String homePhone = "",
    required String emergencyContact,
    required MedicalHistory medicalHistory,
    bool hasBeenSuspended = false,
    String? suspendedDetails,
    required String heardAbout,
    String? legalGuardian,
    bool consentSigned = false,
    String? familyGroupId,
    String? consentSignaturePath,
    String? consentPhotoPath,
    DateTime? consentDate,
    String? consentDocText,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return Member(
      id: const Uuid().v4(),
      firstName: firstName,
      lastName: lastName,
      address: address,
      email: email,
      dob: dob,
      mobile: mobile,
      homePhone: homePhone,
      emergencyContact: emergencyContact,
      medicalHistory: medicalHistory,
      hasBeenSuspended: hasBeenSuspended,
      suspendedDetails: suspendedDetails,
      heardAbout: heardAbout,
      legalGuardian: legalGuardian,
      consentSigned: consentSigned,
      familyGroupId: familyGroupId,
      consentSignaturePath: consentSignaturePath,
      consentPhotoPath: consentPhotoPath,
      consentDate: consentDate,
      consentDocText: consentDocText,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }

  Member copyWith({
    String? id,
    String? firstName,
    String? lastName,
    String? address,
    String? email,
    DateTime? dob,
    String? mobile,
    String? homePhone,
    String? emergencyContact,
    MedicalHistory? medicalHistory,
    bool? hasBeenSuspended,
    String? suspendedDetails,
    String? heardAbout,
    String? legalGuardian,
    bool? consentSigned,
    String? familyGroupId,
    double? balance,
    String? consentSignaturePath,
    String? consentPhotoPath,
    DateTime? consentDate,
    String? consentDocText,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return Member(
      id: id ?? this.id,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      address: address ?? this.address,
      email: email ?? this.email,
      dob: dob ?? this.dob,
      mobile: mobile ?? this.mobile,
      homePhone: homePhone ?? this.homePhone,
      emergencyContact: emergencyContact ?? this.emergencyContact,
      medicalHistory: medicalHistory ?? this.medicalHistory,
      hasBeenSuspended: hasBeenSuspended ?? this.hasBeenSuspended,
      suspendedDetails: suspendedDetails ?? this.suspendedDetails,
      heardAbout: heardAbout ?? this.heardAbout,
      legalGuardian: legalGuardian ?? this.legalGuardian,
      consentSigned: consentSigned ?? this.consentSigned,
      familyGroupId: familyGroupId ?? this.familyGroupId,
      balance: balance ?? this.balance,
      consentSignaturePath: consentSignaturePath ?? this.consentSignaturePath,
      consentPhotoPath: consentPhotoPath ?? this.consentPhotoPath,
      consentDate: consentDate ?? this.consentDate,
      consentDocText: consentDocText ?? this.consentDocText,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  // Calculate age helper
  int get age {
    final now = DateTime.now();
    int age = now.year - dob.year;
    if (now.month < dob.month ||
        (now.month == dob.month && now.day < dob.day)) {
      age--;
    }
    return age;
  }

  String get contactInfo =>
      "$email | $mobile"; // Backwards compatibility helper for UI display

  String get medicalInfo =>
      medicalHistory.toString(); // Backwards compatibility for UI display

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'firstName': firstName,
      'lastName': lastName,
      'address': address,
      'email': email,
      'dob': dob.toIso8601String(),
      'mobile': mobile,
      'homePhone': homePhone,
      'emergencyContact': emergencyContact,
      'medicalHistory': medicalHistory.toJson(),
      'hasBeenSuspended': hasBeenSuspended,
      'suspendedDetails': suspendedDetails,
      'heardAbout': heardAbout,
      'legalGuardian': legalGuardian,
      'consentSigned': consentSigned,
      'familyGroupId': familyGroupId,
      'consentSignaturePath': consentSignaturePath,
      'consentPhotoPath': consentPhotoPath,
      'consentDate': consentDate?.toIso8601String(),
      'consentDocText': consentDocText,
      'updatedAt': updatedAt.toIso8601String(),
      'deletedAt': deletedAt?.toIso8601String(),
    };
  }

  factory Member.fromJson(Map<String, dynamic> json) {
    final rawId = json['id']?.toString() ?? '';
    if (rawId.isEmpty) {
      throw const FormatException('Member.id is required');
    }
    final medRaw = json['medicalHistory'];
    MedicalHistory medHist;
    if (medRaw is Map) {
      medHist = MedicalHistory.fromJson(Map<String, dynamic>.from(medRaw));
    } else if (medRaw is String && medRaw.isNotEmpty && medRaw != 'null') {
      try {
        medHist = MedicalHistory.fromJson(
          Map<String, dynamic>.from(jsonDecode(medRaw) as Map),
        );
      } catch (_) {
        medHist = MedicalHistory();
      }
    } else {
      medHist = MedicalHistory();
    }

    String? nonEmptyOrNull(dynamic value) {
      if (value == null) return null;
      final str = value.toString();
      if (str.isEmpty || str == 'null') return null;
      return str;
    }

    final parsedDeletedAt = parseClubDate(json['deletedAt']?.toString() ?? '');
    return Member(
      id: rawId,
      firstName: json['firstName']?.toString() ?? '',
      lastName: json['lastName']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      dob: requireClubDate(
        json['dob']?.toString() ?? '',
        fieldName: 'Member.dob',
      ),
      mobile: json['mobile']?.toString() ?? '',
      homePhone: json['homePhone']?.toString() ?? '',
      emergencyContact: json['emergencyContact']?.toString() ?? '',
      medicalHistory: medHist,
      hasBeenSuspended:
          json['hasBeenSuspended'] == true ||
          json['hasBeenSuspended']?.toString().toLowerCase() == 'true',
      suspendedDetails: nonEmptyOrNull(json['suspendedDetails']),
      heardAbout: json['heardAbout']?.toString() ?? '',
      legalGuardian: nonEmptyOrNull(json['legalGuardian']),
      consentSigned:
          json['consentSigned'] == true ||
          json['consentSigned']?.toString().toLowerCase() == 'true',
      familyGroupId: nonEmptyOrNull(json['familyGroupId']),
      balance: 0.0,
      consentSignaturePath: nonEmptyOrNull(json['consentSignaturePath']),
      consentPhotoPath: nonEmptyOrNull(json['consentPhotoPath']),
      consentDate: parseClubDate(json['consentDate']?.toString() ?? ''),
      consentDocText: nonEmptyOrNull(json['consentDocText']),
      updatedAt:
          parseClubDate(json['updatedAt']?.toString() ?? '') ??
          parsedDeletedAt ??
          DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  // From Google Sheet / Excel / Legacy Row
  factory Member.fromRow(List<dynamic> row) {
    if (row.isEmpty || row[0].toString().trim().isEmpty) {
      throw const FormatException('Invalid row received for Member');
    }

    // Safety check for index availability
    dynamic getCol(int index) => (index < row.length) ? row[index] : "";

    // Parse Medical History JSON
    MedicalHistory medHist;
    try {
      String jsonStr = getCol(9).toString();
      if (jsonStr.isNotEmpty && jsonStr != "null") {
        medHist = MedicalHistory.fromJson(jsonDecode(jsonStr));
      } else {
        medHist = MedicalHistory();
      }
    } catch (e) {
      medHist = MedicalHistory();
    }

    final parsedDeletedAt = parseClubDate(getCol(21).toString());
    final parsedUpdatedAt = parseClubDate(getCol(20).toString());

    return Member(
      id: getCol(0).toString(),
      firstName: getCol(1).toString(),
      lastName: getCol(2).toString(),
      address: getCol(3).toString(),
      email: getCol(4).toString(),
      dob: requireClubDate(getCol(5).toString(), fieldName: 'Member.dob'),
      mobile: getCol(6).toString(),
      homePhone: getCol(7).toString(),
      emergencyContact: getCol(8).toString(),
      medicalHistory: medHist,
      hasBeenSuspended: getCol(10).toString().toLowerCase() == 'true',
      suspendedDetails: getCol(11).toString(),
      heardAbout: getCol(12).toString(),
      legalGuardian: getCol(13).toString(),
      consentSigned: getCol(14).toString().toLowerCase() == 'true',
      familyGroupId:
          (getCol(15).toString() == 'null' || getCol(15).toString().isEmpty)
          ? null
          : getCol(15).toString(),
      balance: 0.0,
      consentSignaturePath: getCol(16).toString().isEmpty ? null : getCol(16).toString(),
      consentPhotoPath: getCol(17).toString().isEmpty ? null : getCol(17).toString(),
      consentDate: parseClubDate(getCol(18).toString()),
      consentDocText: getCol(19).toString().isEmpty ? null : getCol(19).toString(),
      updatedAt: parsedUpdatedAt ?? parsedDeletedAt ?? DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  List<dynamic> toRow() {
    return [
      id,
      firstName,
      lastName,
      address,
      email,
      dob.toIso8601String(),
      mobile,
      homePhone,
      emergencyContact,
      jsonEncode(medicalHistory.toJson()),
      hasBeenSuspended.toString(),
      suspendedDetails ?? "",
      heardAbout,
      legalGuardian ?? "",
      consentSigned.toString(),
      familyGroupId ?? "",
      consentSignaturePath ?? "",
      consentPhotoPath ?? "",
      consentDate?.toIso8601String() ?? "",
      consentDocText ?? "",
      updatedAt.toIso8601String(),
      deletedAt?.toIso8601String() ?? "",
    ];
  }
}

class Transaction {
  final String id;
  final String memberId;
  final double amount;
  final DateTime date;
  final String description; // e.g. "Payment", "Class Fee"
  final String? classSessionId; // New field
  final TransactionType type;

  Transaction({
    required this.id,
    required this.memberId,
    required this.amount,
    required this.date,
    required this.description,
    this.classSessionId,
    this.type = TransactionType.unknown,
  });

  factory Transaction.create({
    required String memberId,
    required double amount,
    required String description,
    String? classSessionId,
    TransactionType type = TransactionType.unknown,
  }) {
    return Transaction(
      id: const Uuid().v4(),
      memberId: memberId,
      amount: amount,
      date: DateTime.now(),
      description: description,
      classSessionId: classSessionId,
      type: type,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'memberId': memberId,
    'amount': amount,
    'date': date.toIso8601String(),
    'description': description,
    'classSessionId': classSessionId,
    'type': type.name,
  };

  factory Transaction.fromJson(Map<String, dynamic> json) {
    final amt = (json['amount'] is num)
        ? (json['amount'] as num).toDouble()
        : double.parse(json['amount'].toString());
    final rawSession = json['classSessionId']?.toString().trim();
    final sessionId =
        (rawSession == null || rawSession.isEmpty || rawSession == 'null')
        ? null
        : rawSession;
    final rawType = json['type']?.toString();
    final tType = (rawType != null && rawType.isNotEmpty)
        ? TransactionTypeExtension.fromString(rawType)
        : (amt > 0 ? TransactionType.payment : TransactionType.classFee);

    return Transaction(
      id: json['id'].toString(),
      memberId: json['memberId'].toString(),
      amount: amt,
      date: requireClubDate(
        json['date']?.toString() ?? '',
        fieldName: 'Transaction.date',
      ),
      description: json['description']?.toString() ?? '',
      classSessionId: sessionId,
      type: tType,
    );
  }

  factory Transaction.fromRow(List<dynamic> row) {
    if (row.length < 5) throw Exception("Invalid row received for Transaction");

    // Check for 6th column (classSessionId)
    String? sessionId;
    if (row.length > 5) {
      sessionId = row[5]?.toString().trim();
      if (sessionId == 'null' || sessionId!.isEmpty) sessionId = null;
    }

    TransactionType tType = TransactionType.unknown;
    double amt = double.tryParse(row[2].toString()) ?? 0.0;
    if (row.length > 6 && row[6].toString().trim().isNotEmpty) {
      tType = TransactionTypeExtension.fromString(row[6].toString().trim());
    } else {
      tType = amt > 0 ? TransactionType.payment : TransactionType.classFee;
    }

    return Transaction(
      id: row[0].toString(),
      memberId: row[1].toString(),
      amount: amt,
      date: requireClubDate(row[3].toString(), fieldName: 'Transaction.date'),
      description: row[4].toString(),
      classSessionId: sessionId,
      type: tType,
    );
  }

  List<dynamic> toRow() {
    return [
      id,
      memberId,
      amount.toString(),
      date.toIso8601String(),
      description,
      classSessionId ?? "",
      type.name,
    ];
  }
}

class ClassSession {
  final String id;
  final String name; // e.g., "Wednesday 5:00 PM"
  final DateTime dateTime;
  final bool isCompleted;
  final bool isGrading; // New field
  DateTime updatedAt;
  DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  ClassSession({
    required this.id,
    required this.name,
    required this.dateTime,
    this.isCompleted = false,
    this.isGrading = false,
    DateTime? updatedAt,
    this.deletedAt,
  }) : updatedAt = updatedAt ?? deletedAt ?? DateTime.now();

  factory ClassSession.create({
    required String name,
    bool isGrading = false,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    final now = DateTime.now();
    return ClassSession(
      id: const Uuid().v4(),
      name: name,
      dateTime: now,
      isCompleted: false,
      isGrading: isGrading,
      updatedAt: updatedAt ?? now,
      deletedAt: deletedAt,
    );
  }

  ClassSession copyWith({
    String? id,
    String? name,
    DateTime? dateTime,
    bool? isCompleted,
    bool? isGrading,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return ClassSession(
      id: id ?? this.id,
      name: name ?? this.name,
      dateTime: dateTime ?? this.dateTime,
      isCompleted: isCompleted ?? this.isCompleted,
      isGrading: isGrading ?? this.isGrading,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'dateTime': dateTime.toIso8601String(),
    'isCompleted': isCompleted,
    'isGrading': isGrading,
    'updatedAt': updatedAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
  };

  factory ClassSession.fromJson(Map<String, dynamic> json) {
    final parsedDeletedAt = parseClubDate(json['deletedAt']?.toString() ?? '');
    return ClassSession(
      id: json['id'].toString(),
      name: json['name']?.toString() ?? '',
      dateTime: requireClubDate(
        json['dateTime']?.toString() ?? '',
        fieldName: 'ClassSession.dateTime',
      ),
      isCompleted:
          json['isCompleted'] == true ||
          json['isCompleted']?.toString().toLowerCase() == 'true',
      isGrading:
          json['isGrading'] == true ||
          json['isGrading']?.toString().toLowerCase() == 'true',
      updatedAt:
          parseClubDate(json['updatedAt']?.toString() ?? '') ??
          parsedDeletedAt ??
          DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  factory ClassSession.fromRow(List<dynamic> row) {
    if (row.length < 3) {
      throw Exception("Invalid row received for ClassSession");
    }
    final parsedDeletedAt = row.length > 6
        ? parseClubDate(row[6].toString())
        : null;
    final parsedUpdatedAt = row.length > 5
        ? parseClubDate(row[5].toString())
        : null;
    return ClassSession(
      id: row[0].toString(),
      name: row[1].toString(),
      dateTime: requireClubDate(
        row[2].toString(),
        fieldName: 'ClassSession.dateTime',
      ),
      isCompleted: (row.length > 3)
          ? (row[3].toString().toLowerCase() == 'true')
          : false,
      isGrading: (row.length > 4)
          ? (row[4].toString().toLowerCase() == 'true')
          : false,
      updatedAt: parsedUpdatedAt ?? parsedDeletedAt ?? DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  List<dynamic> toRow() {
    return [
      id,
      name,
      dateTime.toIso8601String(),
      isCompleted.toString(),
      isGrading.toString(),
      updatedAt.toIso8601String(),
      deletedAt?.toIso8601String() ?? "",
    ];
  }
}

class ClassAttendance {
  final String id;
  final String memberId;
  final DateTime date;
  final String? classSessionId; // New field linking to specific session
  final String? classType; // Deprecated/Legacy ("Wednesday1", etc.)
  final bool isGrading;

  ClassAttendance({
    required this.id,
    required this.memberId,
    required this.date,
    this.classSessionId,
    this.classType,
    this.isGrading = false,
  });

  factory ClassAttendance.create({
    required String memberId,
    String? classSessionId,
    String? classType,
    bool isGrading = false,
  }) {
    return ClassAttendance(
      id: const Uuid().v4(),
      memberId: memberId,
      date: DateTime.now(),
      classSessionId: classSessionId,
      classType: classType,
      isGrading: isGrading,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'memberId': memberId,
    'date': date.toIso8601String(),
    'classType': classType,
    'classSessionId': classSessionId,
    'isGrading': isGrading,
  };

  factory ClassAttendance.fromJson(Map<String, dynamic> json) {
    String? nonEmptyOrNull(dynamic val) {
      if (val == null) return null;
      final str = val.toString();
      return (str.isEmpty || str == 'null') ? null : str;
    }

    return ClassAttendance(
      id: json['id'].toString(),
      memberId: json['memberId'].toString(),
      date: requireClubDate(
        json['date']?.toString() ?? '',
        fieldName: 'ClassAttendance.date',
      ),
      classType: nonEmptyOrNull(json['classType']),
      classSessionId: nonEmptyOrNull(json['classSessionId']),
      isGrading:
          json['isGrading'] == true ||
          json['isGrading']?.toString().toLowerCase() == 'true',
    );
  }

  factory ClassAttendance.fromRow(List<dynamic> row) {
    if (row.length < 3) throw Exception("Invalid row received for Attendance");
    // Row format: ID, MemberID, Date, ClassType (Legacy), ClassSessionID (New)
    // Legacy rows might only have 4 columns. New rows might have 5.

    String? legacyType;
    if (row.length > 3) legacyType = row[3]?.toString();

    String? sessionId;
    if (row.length > 4) sessionId = row[4]?.toString();
    
    bool isG = false;
    if (row.length > 5) {
      isG = row[5].toString().toLowerCase() == 'true';
    }

    return ClassAttendance(
      id: row[0].toString(),
      memberId: row[1].toString(),
      date: requireClubDate(
        row[2].toString(),
        fieldName: 'ClassAttendance.date',
      ),
      classType: legacyType,
      classSessionId: sessionId,
      isGrading: isG,
    );
  }

  List<dynamic> toRow() {
    return [
      id,
      memberId,
      date.toIso8601String(),
      classType ?? "",
      classSessionId ?? "",
      isGrading.toString(),
    ];
  }
}

class GradeLevel {
  final String id;
  String name;
  List<String> techniques;
  DateTime updatedAt;
  DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  GradeLevel({
    required this.id,
    required this.name,
    this.techniques = const [],
    DateTime? updatedAt,
    this.deletedAt,
  }) : updatedAt = updatedAt ?? deletedAt ?? DateTime.now();

  factory GradeLevel.create({
    required String name,
    List<String> techniques = const [],
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return GradeLevel(
      id: const Uuid().v4(),
      name: name,
      techniques: techniques,
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }

  GradeLevel copyWith({
    String? id,
    String? name,
    List<String>? techniques,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return GradeLevel(
      id: id ?? this.id,
      name: name ?? this.name,
      techniques: techniques ?? List<String>.from(this.techniques),
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'techniques': techniques,
    'updatedAt': updatedAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
  };

  factory GradeLevel.fromJson(Map<String, dynamic> json) {
    final rawTech = json['techniques'];
    List<String> parsedTechniques = [];
    if (rawTech is List) {
      parsedTechniques = rawTech.map((e) => e.toString()).toList();
    } else if (rawTech is String && rawTech.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTech) as List<dynamic>;
        parsedTechniques = decoded.map((e) => e.toString()).toList();
      } catch (_) {}
    }
    final parsedDeletedAt = parseClubDate(json['deletedAt']?.toString() ?? '');
    return GradeLevel(
      id: json['id'].toString(),
      name: json['name']?.toString() ?? '',
      techniques: parsedTechniques,
      updatedAt:
          parseClubDate(json['updatedAt']?.toString() ?? '') ??
          parsedDeletedAt ??
          DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  factory GradeLevel.fromRow(List<dynamic> row) {
    if (row.length < 2) throw Exception("Invalid row received for GradeLevel");
    
    List<String> parsedTechniques = [];
    if (row.length > 2 && row[2].toString().isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(row[2].toString());
        parsedTechniques = decoded.map((e) => e.toString()).toList();
      } catch (_) {}
    }

    final parsedDeletedAt = row.length > 4
        ? parseClubDate(row[4].toString())
        : null;
    final parsedUpdatedAt = row.length > 3
        ? parseClubDate(row[3].toString())
        : null;

    return GradeLevel(
      id: row[0].toString(),
      name: row[1].toString(),
      techniques: parsedTechniques,
      updatedAt: parsedUpdatedAt ?? parsedDeletedAt ?? DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  List<dynamic> toRow() {
    return [
      id,
      name,
      jsonEncode(techniques),
      updatedAt.toIso8601String(),
      deletedAt?.toIso8601String() ?? "",
    ];
  }
}

class StudentGrade {
  final String id;
  final String memberId;
  final String gradeId;
  final DateTime date;
  final String notes;
  final String areasOfImprovement;
  final Map<String, String> techniqueRatings;
  DateTime updatedAt;
  DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  StudentGrade({
    required this.id,
    required this.memberId,
    required this.gradeId,
    required this.date,
    this.notes = "",
    this.areasOfImprovement = "",
    this.techniqueRatings = const {},
    DateTime? updatedAt,
    this.deletedAt,
  }) : updatedAt = updatedAt ?? deletedAt ?? DateTime.now();

  factory StudentGrade.create({
    required String memberId,
    required String gradeId,
    String notes = "",
    String areasOfImprovement = "",
    Map<String, String> techniqueRatings = const {},
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    final now = DateTime.now();
    return StudentGrade(
      id: const Uuid().v4(),
      memberId: memberId,
      gradeId: gradeId,
      date: now,
      notes: notes,
      areasOfImprovement: areasOfImprovement,
      techniqueRatings: techniqueRatings,
      updatedAt: updatedAt ?? now,
      deletedAt: deletedAt,
    );
  }

  StudentGrade copyWith({
    String? id,
    String? memberId,
    String? gradeId,
    DateTime? date,
    String? notes,
    String? areasOfImprovement,
    Map<String, String>? techniqueRatings,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return StudentGrade(
      id: id ?? this.id,
      memberId: memberId ?? this.memberId,
      gradeId: gradeId ?? this.gradeId,
      date: date ?? this.date,
      notes: notes ?? this.notes,
      areasOfImprovement: areasOfImprovement ?? this.areasOfImprovement,
      techniqueRatings:
          techniqueRatings ?? Map<String, String>.from(this.techniqueRatings),
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'memberId': memberId,
    'gradeId': gradeId,
    'date': date.toIso8601String(),
    'notes': notes,
    'areasOfImprovement': areasOfImprovement,
    'techniqueRatings': techniqueRatings,
    'updatedAt': updatedAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
  };

  factory StudentGrade.fromJson(Map<String, dynamic> json) {
    final rawRatings = json['techniqueRatings'];
    Map<String, String> parsedRatings = {};
    if (rawRatings is Map) {
      parsedRatings = rawRatings.map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
    } else if (rawRatings is String && rawRatings.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawRatings) as Map<String, dynamic>;
        parsedRatings = decoded.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {}
    }

    final parsedDeletedAt = parseClubDate(json['deletedAt']?.toString() ?? '');

    return StudentGrade(
      id: json['id'].toString(),
      memberId: json['memberId'].toString(),
      gradeId: json['gradeId'].toString(),
      date: requireClubDate(
        json['date']?.toString() ?? '',
        fieldName: 'StudentGrade.date',
      ),
      notes: json['notes']?.toString() ?? '',
      areasOfImprovement: json['areasOfImprovement']?.toString() ?? '',
      techniqueRatings: parsedRatings,
      updatedAt:
          parseClubDate(json['updatedAt']?.toString() ?? '') ??
          parsedDeletedAt ??
          DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  factory StudentGrade.fromRow(List<dynamic> row) {
    if (row.length < 4) throw Exception("Invalid row received for StudentGrade");
    
    Map<String, String> parsedRatings = {};
    if (row.length > 6 && row[6].toString().isNotEmpty) {
      try {
        final Map<String, dynamic> decoded = jsonDecode(row[6].toString());
        parsedRatings = decoded.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {}
    }

    final parsedDeletedAt = row.length > 8
        ? parseClubDate(row[8].toString())
        : null;
    final parsedUpdatedAt = row.length > 7
        ? parseClubDate(row[7].toString())
        : null;

    return StudentGrade(
      id: row[0].toString(),
      memberId: row[1].toString(),
      gradeId: row[2].toString(),
      date: requireClubDate(row[3].toString(), fieldName: 'StudentGrade.date'),
      notes: row.length > 4 ? row[4].toString() : "",
      areasOfImprovement: row.length > 5 ? row[5].toString() : "",
      techniqueRatings: parsedRatings,
      updatedAt: parsedUpdatedAt ?? parsedDeletedAt ?? DateTime.now(),
      deletedAt: parsedDeletedAt,
    );
  }

  List<dynamic> toRow() {
    return [
      id,
      memberId,
      gradeId,
      date.toIso8601String(),
      notes,
      areasOfImprovement,
      jsonEncode(techniqueRatings),
      updatedAt.toIso8601String(),
      deletedAt?.toIso8601String() ?? "",
    ];
  }
}

class ClubSnapshot {
  static const String defaultConsentDocumentText =
      "I agree to participate and understand the risks involved. I release the club from any liability regarding injuries sustained during training.";

  static List<PriceRule> defaultPriceRules() => [
    PriceRule(
      id: 'default_price_rule',
      price: 6.0,
      effectiveDate: DateTime(2000, 1, 1),
      updatedAt: DateTime(2000, 1, 1),
    ),
  ];

  final List<Member> members;
  final List<Transaction> transactions;
  final List<ClassAttendance> attendance;
  final List<ClassSession> classSessions;
  final List<GradeLevel> gradeLevels;
  final List<StudentGrade> studentGrades;
  final List<PriceRule> priceRules;
  final String consentDocumentText;
  final DateTime consentDocumentUpdatedAt;

  List<Member> get activeMembers =>
      members.where((m) => m.deletedAt == null).toList();
  List<ClassSession> get activeClassSessions =>
      classSessions.where((s) => s.deletedAt == null).toList();
  List<GradeLevel> get activeGradeLevels =>
      gradeLevels.where((g) => g.deletedAt == null).toList();
  List<StudentGrade> get activeStudentGrades =>
      studentGrades.where((s) => s.deletedAt == null).toList();
  List<PriceRule> get activePriceRules =>
      priceRules.where((p) => p.deletedAt == null).toList();

  ClubSnapshot({
    List<Member>? members,
    List<Transaction>? transactions,
    List<ClassAttendance>? attendance,
    List<ClassSession>? classSessions,
    List<GradeLevel>? gradeLevels,
    List<StudentGrade>? studentGrades,
    List<PriceRule>? priceRules,
    String? consentDocumentText,
    DateTime? consentDocumentUpdatedAt,
  }) : members = members ?? [],
       transactions = transactions ?? [],
       attendance = attendance ?? [],
       classSessions = classSessions ?? [],
       gradeLevels = gradeLevels ?? [],
       studentGrades = studentGrades ?? [],
       priceRules = priceRules ?? defaultPriceRules(),
       consentDocumentText =
           (consentDocumentText != null && consentDocumentText.isNotEmpty)
           ? consentDocumentText
           : defaultConsentDocumentText,
       consentDocumentUpdatedAt =
           consentDocumentUpdatedAt ??
           ((consentDocumentText != null &&
                   consentDocumentText.isNotEmpty &&
                   consentDocumentText != defaultConsentDocumentText)
               ? DateTime.now()
               : DateTime(2000, 1, 1));

  Map<String, dynamic> toJson() => {
    'version': 2,
    'members': members.map((m) => m.toJson()).toList(),
    'transactions': transactions.map((t) => t.toJson()).toList(),
    'attendance': attendance.map((a) => a.toJson()).toList(),
    'classSessions': classSessions.map((c) => c.toJson()).toList(),
    'gradeLevels': gradeLevels.map((g) => g.toJson()).toList(),
    'studentGrades': studentGrades.map((s) => s.toJson()).toList(),
    'priceRules': priceRules.map((p) => p.toJson()).toList(),
    'consentDocumentText': consentDocumentText,
    'consentDocumentUpdatedAt': consentDocumentUpdatedAt.toIso8601String(),
  };

  factory ClubSnapshot.fromJson(Map<String, dynamic> json) {
    List<T> parseCollection<T>(
      dynamic rawList,
      T Function(Map<String, dynamic>) fromJsonMap,
      T Function(List<dynamic>) fromRowList,
    ) {
      if (rawList is! List) return <T>[];
      final results = <T>[];
      for (final item in rawList) {
        try {
          if (item is Map) {
            results.add(fromJsonMap(Map<String, dynamic>.from(item)));
          } else if (item is List) {
            results.add(fromRowList(item));
          } else if (item is String && item.trim().startsWith('{')) {
            final decoded = jsonDecode(item);
            if (decoded is Map) {
              results.add(fromJsonMap(Map<String, dynamic>.from(decoded)));
            }
          }
        } catch (_) {
          // Per-record isolation: skip malformed record without dropping valid siblings
        }
      }
      return results;
    }

    final parsedRules = parseCollection<PriceRule>(
      json['priceRules'],
      PriceRule.fromJson,
      PriceRule.fromRow,
    );

    final rawConsent = json['consentDocumentText']?.toString();
    final parsedConsentUpdatedAt = parseClubDate(
      json['consentDocumentUpdatedAt']?.toString() ?? '',
    );

    return ClubSnapshot(
      members: parseCollection<Member>(
        json['members'],
        Member.fromJson,
        Member.fromRow,
      ),
      transactions: parseCollection<Transaction>(
        json['transactions'],
        Transaction.fromJson,
        Transaction.fromRow,
      ),
      attendance: parseCollection<ClassAttendance>(
        json['attendance'],
        ClassAttendance.fromJson,
        ClassAttendance.fromRow,
      ),
      classSessions: parseCollection<ClassSession>(
        json['classSessions'],
        ClassSession.fromJson,
        ClassSession.fromRow,
      ),
      gradeLevels: parseCollection<GradeLevel>(
        json['gradeLevels'],
        GradeLevel.fromJson,
        GradeLevel.fromRow,
      ),
      studentGrades: parseCollection<StudentGrade>(
        json['studentGrades'],
        StudentGrade.fromJson,
        StudentGrade.fromRow,
      ),
      priceRules: parsedRules.isNotEmpty ? parsedRules : defaultPriceRules(),
      consentDocumentText: (rawConsent != null && rawConsent.isNotEmpty)
          ? rawConsent
          : defaultConsentDocumentText,
      consentDocumentUpdatedAt: parsedConsentUpdatedAt,
    );
  }
}

DateTime requireClubDate(String input, {String fieldName = 'date'}) {
  final parsed = parseClubDate(input);
  if (parsed == null) {
    throw FormatException('Invalid date for $fieldName: "$input"');
  }
  return parsed;
}

DateTime? parseClubDate(String input) {
  if (input.isEmpty || input == 'null') return null;
  final cleanInput = input.trim();
  if (cleanInput.isEmpty) return null;

  // 1. ISO 8601
  final iso = DateTime.tryParse(cleanInput);
  if (iso != null) return iso;

  // 2. DD/MM/YYYY with optional time (HH:mm or HH:mm:ss)
  try {
    final parts = cleanInput.split('/');
    if (parts.length == 3) {
      final day = int.parse(parts[0].trim());
      final month = int.parse(parts[1].trim());
      final yearAndTime = parts[2].trim().split(RegExp(r'\s+'));
      final year = int.parse(yearAndTime[0]);

      int hour = 0;
      int minute = 0;
      int second = 0;
      if (yearAndTime.length > 1 && yearAndTime[1].contains(':')) {
        final timeParts = yearAndTime[1].split(':');
        if (timeParts.length >= 2) {
          hour = int.parse(timeParts[0]);
          minute = int.parse(timeParts[1]);
        }
        if (timeParts.length >= 3) {
          second = int.parse(timeParts[2]);
        }
      }

      if (month < 1 || month > 12 || day < 1 || day > 31) {
        return null;
      }

      final candidate = DateTime(year, month, day, hour, minute, second);
      if (candidate.year == year &&
          candidate.month == month &&
          candidate.day == day) {
        return candidate;
      }
    }
  } catch (_) {}

  return null;
}
