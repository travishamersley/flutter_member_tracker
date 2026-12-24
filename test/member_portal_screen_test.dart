import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/screens/lock_screen.dart';
import 'package:membership_tracker/screens/member_portal_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/club_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Member makeMember({
    required String id,
    required String firstName,
    String lastName = 'Smith',
    String? familyGroupId,
    bool consentSigned = true,
  }) {
    return Member(
      id: id,
      firstName: firstName,
      lastName: lastName,
      address: '10 Dojo St',
      email: '${firstName.toLowerCase()}@example.com',
      dob: DateTime(1990, 3, 15),
      mobile: '0411111111',
      homePhone: '',
      emergencyContact: 'ICE Contact',
      medicalHistory: MedicalHistory(asthma: true),
      hasBeenSuspended: false,
      heardAbout: 'Friend',
      consentSigned: consentSigned,
      consentDate: consentSigned ? DateTime(2026, 1, 10) : null,
      familyGroupId: familyGroupId,
    );
  }

  Future<AuthService> signInWithUser(Map<String, dynamic> userJson) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/api/auth.php') && request.method == 'POST') {
        return http.Response(
          jsonEncode({'token': 'tok_portal', 'user': userJson}),
          200,
        );
      }
      if (request.url.path.endsWith('/api/sync.php')) {
        return http.Response(
          jsonEncode({
            'version': 2,
            'members': [],
            'transactions': [],
            'attendance': [],
            'classSessions': [],
            'gradeLevels': [],
            'studentGrades': [],
            'priceRules': [],
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });
    final auth = AuthService(httpClient: client, isWeb: true);
    await auth.init();
    await auth.setServerUrl('https://dojo.example.com/api');
    await auth.login(username: userJson['username'] as String, password: 'pw');
    return auth;
  }

  group('MemberPortalScreen & role routing', () {
    testWidgets('LockScreen routes Admin to DashboardScreen and non-admin Member to MemberPortalScreen', (tester) async {
      final adminAuth = await signInWithUser({
        'id': 'u_admin',
        'username': 'admin',
        'email': 'admin@example.com',
        'displayName': 'Admin',
        'roles': ['Admin'],
        'linkedMemberIds': [],
      });
      final adminController = ClubController(
        repository: InMemoryClubRepository(),
        authService: adminAuth,
      );
      await adminController.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: adminController, authService: adminAuth),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(MemberPortalScreen), findsNothing);

      final memberAuth = await signInWithUser({
        'id': 'u_mem',
        'username': 'jane',
        'email': 'jane@example.com',
        'displayName': 'Jane',
        'roles': ['Member'],
        'linkedMemberIds': [],
      });
      final memberController = ClubController(
        repository: InMemoryClubRepository(),
        authService: memberAuth,
      );
      await memberController.init();

      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(controller: memberController, authService: memberAuth),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MemberPortalScreen), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
    });

    testWidgets('single linked member displays name directly without multi-member switcher', (tester) async {
      final auth = await signInWithUser({
        'id': 'u_single',
        'username': 'solo',
        'email': 'solo@example.com',
        'displayName': 'Solo Member',
        'roles': ['Member'],
        'linkedMemberIds': ['m_solo'],
      });
      final controller = ClubController(
        repository: InMemoryClubRepository(
          ClubSnapshot(
            members: [makeMember(id: 'm_solo', firstName: 'Solo', lastName: 'Kid')],
          ),
        ),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: MemberPortalScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('portal_member_switcher')), findsNothing);
      expect(find.text('Solo Kid'), findsOneWidget);
      expect(find.text('Member Balance'), findsOneWidget);
      expect(find.byKey(const Key('portal_register_family_button')), findsOneWidget);
    });

    testWidgets('0 linked members shows self-registration prompt and hides Admin actions', (tester) async {
      final auth = await signInWithUser({
        'id': 'u_0',
        'username': 'newuser',
        'email': 'new@example.com',
        'displayName': 'New User',
        'roles': ['Member'],
        'linkedMemberIds': [],
      });
      final controller = ClubController(
        repository: InMemoryClubRepository(
          ClubSnapshot(
            members: [
              makeMember(id: 'other_m', firstName: 'HiddenAdminMember'),
            ],
          ),
        ),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: MemberPortalScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('portal_self_register_button')), findsOneWidget);
      expect(find.textContaining('HiddenAdminMember'), findsNothing);
      expect(find.text('Start Class Session'), findsNothing);
      expect(find.text('Manage Members'), findsNothing);
    });

    testWidgets('1 linked member shows profile, shared Family Group balance, transactions, attendance, and grades', (tester) async {
      final gradeLevel = GradeLevel(
        id: 'gl_blue',
        name: 'Blue Belt',
        techniques: ['Mae Geri', 'Oi Zuki'],
      );
      final snapshot = ClubSnapshot(
        members: [
          makeMember(id: 'm1', firstName: 'Alice', familyGroupId: 'fam_smith', consentSigned: false),
          makeMember(id: 'm2', firstName: 'Bob', familyGroupId: 'fam_smith'),
          makeMember(id: 'm_stranger', firstName: 'Stranger'),
        ],
        transactions: [
          Transaction(
            id: 't1',
            memberId: 'm1',
            amount: -6.0,
            date: DateTime(2026, 6, 1),
            description: 'Class attendance fee',
            type: TransactionType.classFee,
          ),
          Transaction(
            id: 't2',
            memberId: 'm2',
            amount: 20.0,
            date: DateTime(2026, 6, 2),
            description: 'Family top-up',
            type: TransactionType.payment,
          ),
        ],
        attendance: [
          ClassAttendance(
            id: 'a1',
            memberId: 'm1',
            date: DateTime(2026, 6, 1, 18, 0),
            classType: 'Evening Karate',
          ),
        ],
        gradeLevels: [gradeLevel],
        studentGrades: [
          StudentGrade(
            id: 'sg1',
            memberId: 'm1',
            gradeId: 'gl_blue',
            date: DateTime(2026, 5, 20),
            notes: 'Strong stance',
            areasOfImprovement: 'Keep guard high',
            techniqueRatings: {'Mae Geri': 'Pass', 'Oi Zuki': 'Merit'},
          ),
        ],
      );

      final auth = await signInWithUser({
        'id': 'u_alice',
        'username': 'alice',
        'email': 'alice@example.com',
        'displayName': 'Alice',
        'roles': ['Member'],
        'linkedMemberIds': ['m1', 'm2'],
      });
      final controller = ClubController(
        repository: InMemoryClubRepository(snapshot),
        authService: auth,
      );
      await controller.init();

      await tester.pumpWidget(
        MaterialApp(
          home: MemberPortalScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Switcher should offer both linked family members and hide unlinked Stranger
      expect(find.byKey(const Key('portal_member_switcher')), findsOneWidget);
      expect(find.textContaining('Alice Smith'), findsWidgets);
      expect(find.textContaining('Stranger'), findsNothing);

      // Shared Family Group balance (+20 - 6 = +$14.00)
      expect(find.textContaining('\$14.00'), findsWidgets);
      expect(find.byKey(const Key('portal_edit_member_button')), findsOneWidget);
      expect(find.byKey(const Key('portal_sign_waiver_button')), findsOneWidget);

      // Check History & Gradings tabs
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Evening Karate'), findsOneWidget);
      expect(find.textContaining('Class attendance fee'), findsOneWidget);

      await tester.tap(find.text('Gradings'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Blue Belt'), findsOneWidget);
      expect(find.textContaining('Curriculum: Mae Geri, Oi Zuki'), findsOneWidget);
      expect(find.textContaining('Strong stance'), findsOneWidget);

      // Switch to Bob via dropdown
      await tester.tap(find.byKey(const Key('portal_member_switcher')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bob Smith').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.textContaining('bob@example.com'), findsOneWidget);
    });
  });
}
