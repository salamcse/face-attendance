import 'package:face_attendance/models/attendance_record.dart';
import 'package:face_attendance/models/person.dart';
import 'package:face_attendance/services/database_service.dart';
import 'package:face_attendance/services/face_recognition_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FaceRecognitionService matching', () {
    test('cosineSimilarity returns 1.0 for identical vectors and 0.0 for orthogonal', () {
      expect(
        FaceRecognitionService.cosineSimilarity([1, 0, 0], [1, 0, 0]),
        closeTo(1.0, 1e-6),
      );
      expect(
        FaceRecognitionService.cosineSimilarity([1, 0, 0], [0, 1, 0]),
        closeTo(0.0, 1e-6),
      );
    });

    test('findBestMatch identifies matching person above threshold', () {
      final alice = Person(
        id: 1,
        employeeId: 'EMP-001',
        name: 'Alice Smith',
        department: 'Engineering',
        embeddings: const [
          [0.8, 0.6, 0.0],
        ],
        createdAt: DateTime(2026, 1, 1),
      );
      final bob = Person(
        id: 2,
        employeeId: 'EMP-002',
        name: 'Bob Jones',
        department: 'Design',
        embeddings: const [
          [0.0, 0.0, 1.0],
        ],
        createdAt: DateTime(2026, 1, 1),
      );

      final result = FaceRecognitionService.instance.findBestMatch(
        const [0.79, 0.61, 0.02],
        [alice, bob],
      );

      expect(result.isMatch, isTrue);
      expect(result.person?.employeeId, 'EMP-001');
      expect(result.similarity, greaterThan(0.95));
    });

    test('findBestMatch rejects unknown embeddings below threshold', () {
      final alice = Person(
        id: 1,
        employeeId: 'EMP-001',
        name: 'Alice Smith',
        department: 'Engineering',
        embeddings: const [
          [1.0, 0.0, 0.0],
        ],
        createdAt: DateTime(2026, 1, 1),
      );

      final result = FaceRecognitionService.instance.findBestMatch(
        const [0.0, 1.0, 0.0],
        [alice],
      );

      expect(result.isMatch, isFalse);
      expect(result.person, isNull);
    });
  });

  group('Daily attendance rule & grouping', () {
    test('1st match Check In, 2nd Check Out, 3rd updates Final Check Out', () {
      final first = DatabaseService.evaluateDailyAttendanceRule(const []);
      expect(first.type, AttendanceType.checkIn);
      expect(first.existingCheckoutIdToUpdate, isNull);

      final checkIn = AttendanceRecord(
        id: 10,
        personId: 1,
        personName: 'Alice',
        employeeId: 'EMP-1',
        department: 'Engineering',
        type: AttendanceType.checkIn,
        confidence: 0.92,
        timestamp: DateTime(2026, 12, 24, 9, 0),
      );
      final second = DatabaseService.evaluateDailyAttendanceRule([checkIn]);
      expect(second.type, AttendanceType.checkOut);
      expect(second.existingCheckoutIdToUpdate, isNull);

      final firstCheckout = AttendanceRecord(
        id: 11,
        personId: 1,
        personName: 'Alice',
        employeeId: 'EMP-1',
        department: 'Engineering',
        type: AttendanceType.checkOut,
        confidence: 0.90,
        timestamp: DateTime(2026, 12, 24, 17, 0),
      );
      final third = DatabaseService.evaluateDailyAttendanceRule([
        firstCheckout,
        checkIn,
      ]);
      expect(third.type, AttendanceType.checkOut);
      expect(third.existingCheckoutIdToUpdate, 11);
    });

    test('groupRecordsByPerson combines Check In and Final Check Out into one row', () {
      final checkIn = AttendanceRecord(
        id: 10,
        personId: 1,
        personName: 'Alice',
        employeeId: 'EMP-1',
        department: 'Engineering',
        type: AttendanceType.checkIn,
        confidence: 0.92,
        timestamp: DateTime(2026, 12, 24, 9, 0),
      );
      final checkOut = AttendanceRecord(
        id: 11,
        personId: 1,
        personName: 'Alice',
        employeeId: 'EMP-1',
        department: 'Engineering',
        type: AttendanceType.checkOut,
        confidence: 0.91,
        timestamp: DateTime(2026, 12, 24, 18, 15),
      );

      final grouped = DatabaseService.groupRecordsByPerson([checkOut, checkIn]);
      expect(grouped.length, 1);
      expect(grouped.first.checkIn?.id, 10);
      expect(grouped.first.checkOut?.id, 11);
    });
  });

  group('Model serialization & CSV export', () {
    test('Person toMap/fromMap preserves embeddings and metadata', () {
      final person = Person(
        id: 7,
        employeeId: 'STU-102',
        name: 'Jane Doe',
        department: 'Computer Science',
        photoBase64: 'ZmFrZQ==',
        embeddings: const [
          [0.1, 0.2, 0.3],
          [0.4, 0.5, 0.6],
        ],
        createdAt: DateTime(2026, 12, 24, 9, 30),
      );

      final restored = Person.fromMap(person.toMap());
      expect(restored.id, 7);
      expect(restored.employeeId, 'STU-102');
      expect(restored.name, 'Jane Doe');
      expect(restored.embeddings.length, 2);
      expect(restored.embeddings[1], [0.4, 0.5, 0.6]);
    });

    test('buildCsv outputs valid header and escaped fields', () {
      final csv = DatabaseService.instance.buildCsv([
        AttendanceRecord(
          id: 1,
          personId: 7,
          personName: 'Doe, Jane',
          employeeId: 'STU-102',
          department: 'CS',
          type: AttendanceType.checkIn,
          confidence: 0.942,
          timestamp: DateTime(2026, 12, 24, 9, 5, 0),
        ),
      ]);

      expect(csv, contains('ID,Employee ID,Name,Department,Type,Confidence,Timestamp'));
      expect(csv, contains('1,STU-102,"Doe, Jane",CS,Check In,94.2%,2026-12-24 09:05:00'));
    });
  });
}
