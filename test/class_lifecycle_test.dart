import 'package:flutter_test/flutter_test.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/club_repository.dart';

void main() {
  group('Class Lifecycle Logic', () {
    late InMemoryClubRepository repository;
    late ClubController controller;

    setUp(() async {
      repository = InMemoryClubRepository();
      controller = ClubController(repository: repository);
      await controller.init();
    });

    test('Active vs Past Sessions', () async {
      final pastSession = ClassSession(
        id: 'completed_1',
        name: 'Past Class',
        dateTime: DateTime.now().subtract(const Duration(days: 1)),
        isCompleted: true,
      );

      final activeSession = ClassSession(
        id: 'active_1',
        name: 'Active Class',
        dateTime: DateTime.now(),
        isCompleted: false,
      );

      controller.classSessions.add(pastSession);
      controller.classSessions.add(activeSession);

      expect(controller.activeSession?.id, 'active_1');
      expect(controller.pastSessions.length, 1);
      expect(controller.pastSessions.first.id, 'completed_1');
    });

    test('End Class moves session to history and preserves isGrading', () async {
      final s = ClassSession(
        id: 's1',
        name: 'My Grading Class',
        dateTime: DateTime.now(),
        isCompleted: false,
        isGrading: true,
      );

      controller.classSessions.add(s);

      expect(controller.activeSession?.id, 's1');
      expect(controller.pastSessions, isEmpty);

      await controller.endClass(s);

      expect(controller.activeSession, isNull);
      expect(controller.pastSessions.length, 1);
      expect(controller.pastSessions.first.id, 's1');
      expect(controller.pastSessions.first.isCompleted, true);
      expect(controller.pastSessions.first.isGrading, true);

      // Verify persisted to repository
      final saved = await repository.loadSnapshot();
      expect(saved.classSessions.single.isCompleted, true);
      expect(saved.classSessions.single.isGrading, true);
    });

    test('Create Class logic persists to repository', () async {
      await controller.createClassForNow();

      expect(controller.classSessions.length, 1);
      expect(controller.activeSession, isNotNull);
      expect(controller.activeSession!.isCompleted, false);

      expect(
        controller.activeSession!.name,
        contains(DateTime.now().month.toString()),
      );

      final saved = await repository.loadSnapshot();
      expect(saved.classSessions.length, 1);
    });
  });
}
