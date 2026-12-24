import 'dotenv/config';
import cors from 'cors';
import express from 'express';
import mysql from 'mysql2/promise';

const app = express();
app.use(cors());
app.use(express.json({ limit: '10mb' }));

const pool = mysql.createPool({
  host: process.env.MYSQL_HOST || '127.0.0.1',
  port: Number(process.env.MYSQL_PORT || 3306),
  user: process.env.MYSQL_USER || 'root',
  password: process.env.MYSQL_PASSWORD || '',
  database: process.env.MYSQL_DATABASE || 'face_attendance',
  waitForConnections: true,
  connectionLimit: 10,
});

function toMysqlDateTime(isoString) {
  const d = isoString ? new Date(isoString) : new Date();
  return d.toISOString().slice(0, 19).replace('T', ' ');
}

function serializePerson(row) {
  return {
    id: row.id,
    employee_id: row.employee_id,
    name: row.name,
    department: row.department,
    photo_base64: row.photo_base64,
    embeddings_json: row.embeddings_json,
    created_at: new Date(row.created_at).toISOString(),
  };
}

function serializeRecord(row) {
  return {
    id: row.id,
    person_id: row.person_id,
    person_name: row.person_name,
    employee_id: row.employee_id,
    department: row.department,
    type: row.type,
    confidence: Number(row.confidence),
    timestamp: new Date(row.timestamp).toISOString(),
    photo_base64: row.photo_base64,
  };
}

app.get('/api/health', async (_req, res) => {
  try {
    await pool.query('SELECT 1');
    res.json({ ok: true, database: 'mysql' });
  } catch (err) {
    res.status(500).json({ ok: false, error: err.message });
  }
});

app.get('/api/people', async (_req, res) => {
  try {
    const [rows] = await pool.query('SELECT * FROM people ORDER BY created_at DESC');
    res.json(rows.map(serializePerson));
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/people', async (req, res) => {
  try {
    const { employee_id, name, department, photo_base64, embeddings_json, created_at } =
      req.body;
    const [result] = await pool.query(
      `INSERT INTO people (employee_id, name, department, photo_base64, embeddings_json, created_at)
       VALUES (?, ?, ?, ?, ?, ?)`,
      [
        employee_id,
        name,
        department || 'General',
        photo_base64 || null,
        embeddings_json,
        toMysqlDateTime(created_at),
      ]
    );
    res.status(201).json({ id: result.insertId });
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({ error: 'Employee ID already exists' });
    }
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/people/:id', async (req, res) => {
  try {
    await pool.query('DELETE FROM people WHERE id = ?', [req.params.id]);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

/**
 * Daily attendance rule in MySQL:
 * - 1st match on a date => Check In
 * - 2nd match on the same date => Check Out
 * - 3rd+ match on the same date => updates that date's Check Out timestamp
 *   so the last check-out of the date is always the final check-out.
 */
app.post('/api/attendance/record', async (req, res) => {
  try {
    const { person_id, confidence, timestamp, forced_type } = req.body;
    const [peopleRows] = await pool.query('SELECT * FROM people WHERE id = ?', [person_id]);
    if (peopleRows.length === 0) {
      return res.status(404).json({ error: 'Person not found' });
    }
    const person = peopleRows[0];
    const dt = timestamp ? new Date(timestamp) : new Date();
    const datePrefix = dt.toISOString().slice(0, 10);
    const mysqlTs = toMysqlDateTime(dt.toISOString());

    const [todaysRows] = await pool.query(
      `SELECT * FROM attendance_records
       WHERE person_id = ? AND DATE(timestamp) = ?
       ORDER BY timestamp DESC`,
      [person_id, datePrefix]
    );

    const hasCheckIn = todaysRows.some((r) => r.type === 'check_in');
    const existingCheckout = todaysRows.find((r) => r.type === 'check_out');

    let targetType = forced_type || (hasCheckIn ? 'check_out' : 'check_in');
    let checkoutIdToUpdate = null;

    if (targetType === 'check_out' && existingCheckout) {
      checkoutIdToUpdate = existingCheckout.id;
    }

    if (checkoutIdToUpdate) {
      await pool.query(
        'UPDATE attendance_records SET timestamp = ?, confidence = ? WHERE id = ?',
        [mysqlTs, confidence, checkoutIdToUpdate]
      );
      const [updatedRows] = await pool.query(
        'SELECT * FROM attendance_records WHERE id = ?',
        [checkoutIdToUpdate]
      );
      return res.json({
        record: serializeRecord(updatedRows[0]),
        updated_existing_checkout: true,
      });
    }

    const [insertRes] = await pool.query(
      `INSERT INTO attendance_records
       (person_id, person_name, employee_id, department, type, confidence, timestamp, photo_base64)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      [
        person.id,
        person.name,
        person.employee_id,
        person.department,
        targetType,
        confidence,
        mysqlTs,
        person.photo_base64,
      ]
    );

    const [createdRows] = await pool.query(
      'SELECT * FROM attendance_records WHERE id = ?',
      [insertRes.insertId]
    );
    res.status(201).json({
      record: serializeRecord(createdRows[0]),
      updated_existing_checkout: false,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/attendance', async (req, res) => {
  try {
    const { date, q } = req.query;
    const clauses = [];
    const params = [];

    if (date) {
      clauses.push('DATE(timestamp) = ?');
      params.push(date);
    }
    if (q && String(q).trim()) {
      const pattern = `%${String(q).trim()}%`;
      clauses.push('(person_name LIKE ? OR employee_id LIKE ? OR department LIKE ?)');
      params.push(pattern, pattern, pattern);
    }

    const where = clauses.length ? `WHERE ${clauses.join(' AND ')}` : '';
    const [rows] = await pool.query(
      `SELECT * FROM attendance_records ${where} ORDER BY timestamp DESC`,
      params
    );
    res.json(rows.map(serializeRecord));
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.get('/api/attendance/summary', async (req, res) => {
  try {
    const date = req.query.date || new Date().toISOString().slice(0, 10);
    const [[{ total_enrolled }]] = await pool.query(
      'SELECT COUNT(*) AS total_enrolled FROM people'
    );
    const [[{ present_today }]] = await pool.query(
      `SELECT COUNT(DISTINCT person_id) AS present_today
       FROM attendance_records
       WHERE type = 'check_in' AND DATE(timestamp) = ?`,
      [date]
    );
    const [[{ checked_out_today }]] = await pool.query(
      `SELECT COUNT(DISTINCT person_id) AS checked_out_today
       FROM attendance_records
       WHERE type = 'check_out' AND DATE(timestamp) = ?`,
      [date]
    );
    res.json({ total_enrolled, present_today, checked_out_today });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/attendance/:id', async (req, res) => {
  try {
    await pool.query('DELETE FROM attendance_records WHERE id = ?', [req.params.id]);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

const port = Number(process.env.PORT || 3000);
app.listen(port, () => {
  console.log(`Face Attendance MySQL API running at http://localhost:${port}`);
});
