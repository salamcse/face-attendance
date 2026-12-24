CREATE DATABASE IF NOT EXISTS face_attendance
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE face_attendance;

CREATE TABLE IF NOT EXISTS people (
  id INT AUTO_INCREMENT PRIMARY KEY,
  employee_id VARCHAR(100) NOT NULL UNIQUE,
  name VARCHAR(255) NOT NULL,
  department VARCHAR(255) NOT NULL DEFAULT 'General',
  photo_base64 LONGTEXT NULL,
  embeddings_json LONGTEXT NOT NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS attendance_records (
  id INT AUTO_INCREMENT PRIMARY KEY,
  person_id INT NOT NULL,
  person_name VARCHAR(255) NOT NULL,
  employee_id VARCHAR(100) NOT NULL,
  department VARCHAR(255) NOT NULL,
  type ENUM('check_in', 'check_out') NOT NULL,
  confidence DOUBLE NOT NULL,
  timestamp DATETIME NOT NULL,
  photo_base64 LONGTEXT NULL,
  INDEX idx_attendance_timestamp (timestamp DESC),
  INDEX idx_attendance_person_date (person_id, timestamp DESC),
  CONSTRAINT fk_attendance_person
    FOREIGN KEY (person_id) REFERENCES people (id)
    ON DELETE CASCADE
);
