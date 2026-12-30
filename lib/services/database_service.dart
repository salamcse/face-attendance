import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/attendance_record.dart';
import '../models/person.dart';

class DailyAttendanceResult {
  final AttendanceRecord record;
  final bool updatedExistingCheckout;

  const DailyAttendanceResult({
    required this.record,
    required this.updatedExistingCheckout,
  });
}

class DailyPersonAttendance {
  final int personId;
  final String personName;
  final String employeeId;
  final String department;
  final String? photoBase64;
  final AttendanceRecord? checkIn;
  final AttendanceRecord? checkOut;

  const DailyPersonAttendance({
    required this.personId,
    required this.personName,
    required this.employeeId,
    required this.department,
    this.photoBase64,
    this.checkIn,
    this.checkOut,
  });

  DateTime get latestTimestamp {
    if (checkOut != null && checkIn != null) {
      return checkOut!.timestamp.isAfter(checkIn!.timestamp)
          ? checkOut!.timestamp
          : checkIn!.timestamp;
    }
    return checkOut?.timestamp ?? checkIn!.timestamp;
  }
}

class DatabaseService {
  DatabaseService._();
  static final DatabaseService instance = DatabaseService._();

  static const _webPeopleKey = 'face_attendance_people_v1';
  static const _webRecordsKey = 'face_attendance_records_v1';
  static const _lastScannedPersonIdKey = 'face_attendance_last_scanned_person_id';
  static const _deviceEnrolledIdKey = 'face_attendance_device_enrolled_person_id';
  static const _deviceEnrolledNameKey = 'face_attendance_device_enrolled_person_name';

  /// The backend is always the production API — not user-configurable.
  static const String _productionApiUrl = 'https://accounts.humanaidbd.com';

  Database? _db;

  /// Attendance Logs shows only this person's records — whoever this device
  /// most recently recognized via the Scanner. Enrollment itself stays
  /// unrestricted; this is purely a display filter.
  Future<void> setLastScannedPerson(int personId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastScannedPersonIdKey, personId);
  }

  Future<int?> getLastScannedPersonId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_lastScannedPersonIdKey);
  }

  /// Each device may only enroll one person. Stored in SharedPreferences,
  /// which the OS automatically wipes on app uninstall — so the lock never
  /// outlives the install. Returns that person's (personId, name) if this
  /// device has already enrolled someone.
  Future<({int personId, String name})?> getDeviceEnrollment() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(_deviceEnrolledIdKey);
    final name = prefs.getString(_deviceEnrolledNameKey);
    if (id == null || name == null) return null;
    return (personId: id, name: name);
  }

  Future<void> setDeviceEnrollment(int personId, String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_deviceEnrolledIdKey, personId);
    await prefs.setString(_deviceEnrolledNameKey, name);
  }

  static const _geofenceLatKey = 'face_attendance_geofence_lat';
  static const _geofenceLngKey = 'face_attendance_geofence_lng';
  static const _geofenceRadiusKey = 'face_attendance_geofence_radius';

  /// Office location + allowed radius for the on-scan geofence check.
  /// Fetched fresh from the backend (admin-configurable, no app update
  /// needed) and cached locally so a scan still works if the network call
  /// itself fails right at that moment.
  Future<({double latitude, double longitude, double radiusMeters})> getGeofenceConfig() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final res = await http
          .get(Uri.parse('$_productionApiUrl/api/attendance/geofence'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final lat = (data['latitude'] as num).toDouble();
        final lng = (data['longitude'] as num).toDouble();
        final radius = (data['radius_meters'] as num).toDouble();
        await prefs.setDouble(_geofenceLatKey, lat);
        await prefs.setDouble(_geofenceLngKey, lng);
        await prefs.setDouble(_geofenceRadiusKey, radius);
        return (latitude: lat, longitude: lng, radiusMeters: radius);
      }
    } catch (_) {
      // fall through to cached/default values below
    }

    return (
      latitude: prefs.getDouble(_geofenceLatKey) ?? 23.779336,
      longitude: prefs.getDouble(_geofenceLngKey) ?? 90.3552009,
      radiusMeters: prefs.getDouble(_geofenceRadiusKey) ?? 50.0,
    );
  }

  Future<String?> getMysqlApiUrl() async => _productionApiUrl;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  Future<Database> _initDatabase() async {
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'face_attendance.db');

    return openDatabase(
      dbPath,
      version: 4,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE people (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            employee_id TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            department TEXT NOT NULL,
            photo_base64 TEXT,
            embeddings_json TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE attendance_records (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            person_id INTEGER NOT NULL,
            person_name TEXT NOT NULL,
            employee_id TEXT NOT NULL,
            department TEXT NOT NULL,
            type TEXT NOT NULL,
            confidence REAL NOT NULL,
            timestamp TEXT NOT NULL,
            photo_base64 TEXT,
            latitude REAL,
            longitude REAL,
            distance_meters REAL,
            ip_address TEXT,
            address TEXT,
            FOREIGN KEY (person_id) REFERENCES people (id) ON DELETE CASCADE
          )
        ''');

        await db.execute(
          'CREATE INDEX idx_attendance_timestamp ON attendance_records (timestamp DESC)',
        );
        await db.execute(
          'CREATE INDEX idx_attendance_person ON attendance_records (person_id, timestamp DESC)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE attendance_records ADD COLUMN latitude REAL');
          await db.execute('ALTER TABLE attendance_records ADD COLUMN longitude REAL');
          await db.execute('ALTER TABLE attendance_records ADD COLUMN ip_address TEXT');
        }
        if (oldVersion < 3) {
          await db.execute('ALTER TABLE attendance_records ADD COLUMN address TEXT');
        }
        if (oldVersion < 4) {
          await db.execute('ALTER TABLE attendance_records ADD COLUMN distance_meters REAL');
        }
      },
    );
  }

  Future<List<Person>> _loadWebPeople() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_webPeopleKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => Person.fromMap(Map<String, Object?>.from(e as Map)))
        .toList();
  }

  Future<void> _saveWebPeople(List<Person> people) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _webPeopleKey,
      jsonEncode(people.map((e) => e.toMap()).toList()),
    );
  }

  Future<List<AttendanceRecord>> _loadWebRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_webRecordsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => AttendanceRecord.fromMap(Map<String, Object?>.from(e as Map)))
        .toList();
  }

  Future<void> _saveWebRecords(List<AttendanceRecord> records) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _webRecordsKey,
      jsonEncode(records.map((e) => e.toMap()).toList()),
    );
  }

  /// Pure daily attendance rule:
  /// - 1st match on a date => Check In (entry)
  /// - 2nd match on the same date => Final Check Out
  /// - 3rd+ match on the same date => updates that date's Check Out timestamp
  ///   so the last checkout of the date is always the final checkout.
  static ({
    AttendanceType type,
    int? existingCheckoutIdToUpdate,
  }) evaluateDailyAttendanceRule(List<AttendanceRecord> todaysRecordsForPerson) {
    final hasCheckIn = todaysRecordsForPerson.any(
      (r) => r.type == AttendanceType.checkIn,
    );
    if (!hasCheckIn) {
      return (type: AttendanceType.checkIn, existingCheckoutIdToUpdate: null);
    }

    final checkouts = todaysRecordsForPerson
        .where((r) => r.type == AttendanceType.checkOut)
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    if (checkouts.isEmpty) {
      return (type: AttendanceType.checkOut, existingCheckoutIdToUpdate: null);
    }

    return (
      type: AttendanceType.checkOut,
      existingCheckoutIdToUpdate: checkouts.first.id,
    );
  }

  /// Groups a day's attendance records by person so the UI shows BOTH Check In
  /// and Final Check Out clearly for each person on that date.
  static List<DailyPersonAttendance> groupRecordsByPerson(
    List<AttendanceRecord> records,
  ) {
    final byPerson = <int, List<AttendanceRecord>>{};
    for (final r in records) {
      byPerson.putIfAbsent(r.personId, () => []).add(r);
    }

    final grouped = <DailyPersonAttendance>[];
    for (final entry in byPerson.entries) {
      final list = entry.value;
      final checkIns = list.where((r) => r.type == AttendanceType.checkIn).toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      final checkOuts = list.where((r) => r.type == AttendanceType.checkOut).toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

      final sample = list.first;
      grouped.add(
        DailyPersonAttendance(
          personId: sample.personId,
          personName: sample.personName,
          employeeId: sample.employeeId,
          department: sample.department,
          photoBase64: sample.photoBase64,
          checkIn: checkIns.isEmpty ? null : checkIns.first,
          checkOut: checkOuts.isEmpty ? null : checkOuts.first,
        ),
      );
    }

    grouped.sort((a, b) => b.latestTimestamp.compareTo(a.latestTimestamp));
    return grouped;
  }

  Future<int> insertPerson(Person person) async {
    final apiUrl = await getMysqlApiUrl();
    if (apiUrl != null) {
      final res = await http.post(
        Uri.parse('$apiUrl/api/people'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(person.toMap()),
      );
      if (res.statusCode == 409) {
        throw Exception('UNIQUE constraint failed: people.employee_id');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('MySQL API error (${res.statusCode}): ${res.body}');
      }
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      return (body['id'] as num).toInt();
    }

    if (kIsWeb) {
      final people = await _loadWebPeople();
      final exists = people.any(
        (p) => p.employeeId.toLowerCase() == person.employeeId.toLowerCase(),
      );
      if (exists) {
        throw Exception('UNIQUE constraint failed: people.employee_id');
      }
      final nextId = people.isEmpty
          ? 1
          : (people.map((e) => e.id ?? 0).reduce((a, b) => a > b ? a : b) + 1);
      people.insert(0, person.copyWith(id: nextId));
      await _saveWebPeople(people);
      return nextId;
    }

    final db = await _database;
    return db.insert(
      'people',
      person.toMap(),
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  Future<List<Person>> getAllPeople() async {
    final apiUrl = await getMysqlApiUrl();
    if (apiUrl != null) {
      final res = await http.get(Uri.parse('$apiUrl/api/people'));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List;
        return list
            .map((e) => Person.fromMap(Map<String, Object?>.from(e as Map)))
            .toList();
      }
    }

    if (kIsWeb) {
      final people = await _loadWebPeople();
      people.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return people;
    }

    final db = await _database;
    final rows = await db.query('people', orderBy: 'created_at DESC');
    return rows.map(Person.fromMap).toList();
  }

  /// Automatically records Check In on 1st match of the day, Final Check Out on 2nd,
  /// and updates the existing Check Out timestamp on subsequent matches of that date.
  Future<DailyAttendanceResult> recordDailyAttendance({
    required Person person,
    required double confidence,
    DateTime? timestamp,
    AttendanceType? forcedType,
    double? latitude,
    double? longitude,
    double? distanceMeters,
    String? address,
  }) async {
    final now = timestamp ?? DateTime.now();
    final apiUrl = await getMysqlApiUrl();

    if (apiUrl != null) {
      final res = await http.post(
        Uri.parse('$apiUrl/api/attendance/record'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'person_id': person.id,
          'confidence': confidence,
          'timestamp': now.toIso8601String(),
          if (forcedType != null) 'forced_type': forcedType.value,
          if (latitude != null) 'latitude': latitude,
          if (longitude != null) 'longitude': longitude,
          if (distanceMeters != null) 'distance_meters': distanceMeters,
          if (address != null) 'address': address,
        }),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return DailyAttendanceResult(
          record: AttendanceRecord.fromMap(
            Map<String, Object?>.from(data['record'] as Map),
          ),
          updatedExistingCheckout: data['updated_existing_checkout'] == true,
        );
      }
      throw Exception('MySQL API error (${res.statusCode}): ${res.body}');
    }

    final start = DateTime(now.year, now.month, now.day);
    final end = start.add(const Duration(days: 1));
    final personId = person.id!;

    final todaysRecords = await _getRecordsForPersonInRange(personId, start, end);

    final AttendanceType targetType;
    int? checkoutIdToUpdate;

    if (forcedType != null) {
      targetType = forcedType;
      if (forcedType == AttendanceType.checkOut) {
        final existingCheckouts = todaysRecords
            .where((r) => r.type == AttendanceType.checkOut)
            .toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
        if (existingCheckouts.isNotEmpty) {
          checkoutIdToUpdate = existingCheckouts.first.id;
        }
      }
    } else {
      final decision = evaluateDailyAttendanceRule(todaysRecords);
      targetType = decision.type;
      checkoutIdToUpdate = decision.existingCheckoutIdToUpdate;
    }

    if (checkoutIdToUpdate != null) {
      final updated = AttendanceRecord(
        id: checkoutIdToUpdate,
        personId: personId,
        personName: person.name,
        employeeId: person.employeeId,
        department: person.department,
        type: AttendanceType.checkOut,
        confidence: confidence,
        timestamp: now,
        photoBase64: person.photoBase64,
        latitude: latitude,
        longitude: longitude,
        distanceMeters: distanceMeters,
        address: address,
      );
      await _updateAttendanceTimestamp(
        id: checkoutIdToUpdate,
        timestamp: now,
        confidence: confidence,
        latitude: latitude,
        longitude: longitude,
        distanceMeters: distanceMeters,
        address: address,
      );
      return DailyAttendanceResult(
        record: updated,
        updatedExistingCheckout: true,
      );
    }

    final newRecord = AttendanceRecord(
      personId: personId,
      personName: person.name,
      employeeId: person.employeeId,
      department: person.department,
      type: targetType,
      confidence: confidence,
      timestamp: now,
      photoBase64: person.photoBase64,
      latitude: latitude,
      longitude: longitude,
      distanceMeters: distanceMeters,
      address: address,
    );
    final insertedId = await insertAttendance(newRecord);
    return DailyAttendanceResult(
      record: AttendanceRecord(
        id: insertedId,
        personId: newRecord.personId,
        personName: newRecord.personName,
        employeeId: newRecord.employeeId,
        department: newRecord.department,
        type: newRecord.type,
        confidence: newRecord.confidence,
        timestamp: newRecord.timestamp,
        photoBase64: newRecord.photoBase64,
        latitude: newRecord.latitude,
        longitude: newRecord.longitude,
        distanceMeters: newRecord.distanceMeters,
        address: newRecord.address,
      ),
      updatedExistingCheckout: false,
    );
  }

  Future<List<AttendanceRecord>> _getRecordsForPersonInRange(
    int personId,
    DateTime start,
    DateTime end,
  ) async {
    if (kIsWeb) {
      final records = await _loadWebRecords();
      return records
          .where(
            (r) =>
                r.personId == personId &&
                !r.timestamp.isBefore(start) &&
                r.timestamp.isBefore(end),
          )
          .toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    }

    final db = await _database;
    final rows = await db.query(
      'attendance_records',
      where: 'person_id = ? AND timestamp >= ? AND timestamp < ?',
      whereArgs: [personId, start.toIso8601String(), end.toIso8601String()],
      orderBy: 'timestamp DESC',
    );
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  Future<void> _updateAttendanceTimestamp({
    required int id,
    required DateTime timestamp,
    required double confidence,
    double? latitude,
    double? longitude,
    double? distanceMeters,
    String? address,
  }) async {
    if (kIsWeb) {
      final records = await _loadWebRecords();
      final idx = records.indexWhere((r) => r.id == id);
      if (idx >= 0) {
        final existing = records[idx];
        records[idx] = AttendanceRecord(
          id: existing.id,
          personId: existing.personId,
          personName: existing.personName,
          employeeId: existing.employeeId,
          department: existing.department,
          type: existing.type,
          confidence: confidence,
          timestamp: timestamp,
          photoBase64: existing.photoBase64,
          latitude: latitude,
          longitude: longitude,
          distanceMeters: distanceMeters,
          address: address,
        );
        await _saveWebRecords(records);
      }
      return;
    }

    final db = await _database;
    await db.update(
      'attendance_records',
      {
        'timestamp': timestamp.toIso8601String(),
        'confidence': confidence,
        'latitude': latitude,
        'longitude': longitude,
        'distance_meters': distanceMeters,
        'address': address,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> insertAttendance(AttendanceRecord record) async {
    if (kIsWeb) {
      final records = await _loadWebRecords();
      final nextId = records.isEmpty
          ? 1
          : (records.map((e) => e.id ?? 0).reduce((a, b) => a > b ? a : b) + 1);
      final map = record.toMap()..['id'] = nextId;
      records.insert(0, AttendanceRecord.fromMap(map));
      await _saveWebRecords(records);
      return nextId;
    }

    final db = await _database;
    return db.insert('attendance_records', record.toMap());
  }

  Future<List<AttendanceRecord>> getAttendanceRecords({
    DateTime? date,
    String? searchQuery,
  }) async {
    final apiUrl = await getMysqlApiUrl();
    if (apiUrl != null) {
      final params = <String, String>{};
      if (date != null) {
        params['date'] = DateFormat('yyyy-MM-dd').format(date);
      }
      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        params['q'] = searchQuery.trim();
      }
      final uri = Uri.parse('$apiUrl/api/attendance').replace(queryParameters: params);
      final res = await http.get(uri);
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List;
        return list
            .map((e) => AttendanceRecord.fromMap(Map<String, Object?>.from(e as Map)))
            .toList();
      }
    }

    if (kIsWeb) {
      var records = await _loadWebRecords();
      if (date != null) {
        final start = DateTime(date.year, date.month, date.day);
        final end = start.add(const Duration(days: 1));
        records = records
            .where((r) => !r.timestamp.isBefore(start) && r.timestamp.isBefore(end))
            .toList();
      }
      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        final q = searchQuery.trim().toLowerCase();
        records = records
            .where(
              (r) =>
                  r.personName.toLowerCase().contains(q) ||
                  r.employeeId.toLowerCase().contains(q) ||
                  r.department.toLowerCase().contains(q),
            )
            .toList();
      }
      records.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return records;
    }

    final db = await _database;
    final whereClauses = <String>[];
    final whereArgs = <Object?>[];

    if (date != null) {
      final start = DateTime(date.year, date.month, date.day);
      final end = start.add(const Duration(days: 1));
      whereClauses.add('timestamp >= ? AND timestamp < ?');
      whereArgs.addAll([start.toIso8601String(), end.toIso8601String()]);
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final pattern = '%${searchQuery.trim()}%';
      whereClauses.add(
        '(person_name LIKE ? OR employee_id LIKE ? OR department LIKE ?)',
      );
      whereArgs.addAll([pattern, pattern, pattern]);
    }

    final rows = await db.query(
      'attendance_records',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'timestamp DESC',
    );
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  Future<AttendanceSummary> getSummaryForDate(DateTime date) async {
    final apiUrl = await getMysqlApiUrl();
    if (apiUrl != null) {
      final dateStr = DateFormat('yyyy-MM-dd').format(date);
      final res = await http.get(
        Uri.parse('$apiUrl/api/attendance/summary?date=$dateStr'),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return AttendanceSummary(
          totalEnrolled: (data['total_enrolled'] as num).toInt(),
          presentToday: (data['present_today'] as num).toInt(),
          checkedOutToday: (data['checked_out_today'] as num).toInt(),
        );
      }
    }

    final start = DateTime(date.year, date.month, date.day);
    final end = start.add(const Duration(days: 1));

    if (kIsWeb) {
      final people = await _loadWebPeople();
      final records = await _loadWebRecords();
      final dayRecords = records
          .where((r) => !r.timestamp.isBefore(start) && r.timestamp.isBefore(end))
          .toList();
      final presentIds = dayRecords
          .where((r) => r.type == AttendanceType.checkIn)
          .map((r) => r.personId)
          .toSet();
      final checkedOutIds = dayRecords
          .where((r) => r.type == AttendanceType.checkOut)
          .map((r) => r.personId)
          .toSet();

      return AttendanceSummary(
        totalEnrolled: people.length,
        presentToday: presentIds.length,
        checkedOutToday: checkedOutIds.length,
      );
    }

    final db = await _database;
    final peopleCountResult = await db.rawQuery(
      'SELECT COUNT(*) as count FROM people',
    );
    final totalEnrolled = (peopleCountResult.first['count'] as int?) ?? 0;

    final presentResult = await db.rawQuery(
      '''
      SELECT COUNT(DISTINCT person_id) as count
      FROM attendance_records
      WHERE type = ? AND timestamp >= ? AND timestamp < ?
      ''',
      [AttendanceType.checkIn.value, start.toIso8601String(), end.toIso8601String()],
    );
    final presentToday = (presentResult.first['count'] as int?) ?? 0;

    final checkedOutResult = await db.rawQuery(
      '''
      SELECT COUNT(DISTINCT person_id) as count
      FROM attendance_records
      WHERE type = ? AND timestamp >= ? AND timestamp < ?
      ''',
      [AttendanceType.checkOut.value, start.toIso8601String(), end.toIso8601String()],
    );
    final checkedOutToday = (checkedOutResult.first['count'] as int?) ?? 0;

    return AttendanceSummary(
      totalEnrolled: totalEnrolled,
      presentToday: presentToday,
      checkedOutToday: checkedOutToday,
    );
  }

  String buildCsv(List<AttendanceRecord> records) {
    final buffer = StringBuffer();
    buffer.writeln('ID,Employee ID,Name,Department,Type,Confidence,Timestamp');
    final fmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    for (final r in records) {
      final fields = [
        r.id?.toString() ?? '',
        _escapeCsv(r.employeeId),
        _escapeCsv(r.personName),
        _escapeCsv(r.department),
        r.type.label,
        '${(r.confidence * 100).toStringAsFixed(1)}%',
        fmt.format(r.timestamp),
      ];
      buffer.writeln(fields.join(','));
    }
    return buffer.toString();
  }

  String _escapeCsv(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
