import 'dart:convert';
import 'dart:typed_data';

class Person {
  final int? id;
  final String employeeId;
  final String name;
  final String department;
  final String? photoBase64;
  final List<List<double>> embeddings;
  final DateTime createdAt;

  const Person({
    this.id,
    required this.employeeId,
    required this.name,
    required this.department,
    this.photoBase64,
    required this.embeddings,
    required this.createdAt,
  });

  Uint8List? get photoBytes =>
      photoBase64 == null || photoBase64!.isEmpty ? null : base64Decode(photoBase64!);

  Person copyWith({
    int? id,
    String? employeeId,
    String? name,
    String? department,
    String? photoBase64,
    List<List<double>>? embeddings,
    DateTime? createdAt,
  }) {
    return Person(
      id: id ?? this.id,
      employeeId: employeeId ?? this.employeeId,
      name: name ?? this.name,
      department: department ?? this.department,
      photoBase64: photoBase64 ?? this.photoBase64,
      embeddings: embeddings ?? this.embeddings,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      if (id != null) 'id': id,
      'employee_id': employeeId,
      'name': name,
      'department': department,
      'photo_base64': photoBase64,
      'embeddings_json': jsonEncode(embeddings),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory Person.fromMap(Map<String, Object?> map) {
    final rawEmbeddings = jsonDecode(map['embeddings_json'] as String) as List;
    final parsedEmbeddings = rawEmbeddings
        .map<List<double>>(
          (vec) => (vec as List).map<double>((v) => (v as num).toDouble()).toList(),
        )
        .toList();

    return Person(
      id: map['id'] as int?,
      employeeId: map['employee_id'] as String,
      name: map['name'] as String,
      department: map['department'] as String,
      photoBase64: map['photo_base64'] as String?,
      embeddings: parsedEmbeddings,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}
