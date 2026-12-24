# Face Attendance (Flutter + MySQL)

Cross-platform Flutter Face Attendance app (Android, iOS, Web) with automatic daily **Check In** & **Final Check Out** tracking and optional **MySQL** backend sync.

## Features
- **Automatic Face Recognition Attendance**:
  - 1st face match of the day records **Check In (Entry)**.
  - 2nd face match on the same date records **Final Check Out**.
  - Subsequent matches on the same date update that date's **Final Check Out** timestamp (so the last check-out of the date is always final).
- **Attendance List**: Displays both **Check In** and **Final Check Out** times side-by-side for each person per date, with date navigation, search, and CSV export.
- **Person Enrollment**: Enroll people with up to 5 face samples via live camera capture or gallery photo upload.
- **MySQL Database Backend (`backend/`)**: Ready-to-run Node/Express + MySQL REST API with `schema.sql`, configurable right inside the app (**Attendance → Storage icon**). Falls back to local on-device storage when offline.

## MySQL Backend Setup
1. Import the schema into MySQL:
   ```bash
   mysql -u root -p < backend/schema.sql
   ```
2. Configure environment variables and start the API:
   ```bash
   cd backend
   cp .env.example .env
   # edit .env with your MySQL credentials
   npm install
   npm start
   ```
3. In the Flutter app, open **Attendance → Storage icon (top-right)** and enter your backend URL (e.g. `http://YOUR_SERVER_IP:3000`).

## Android APK
Every push to `main` automatically builds and publishes `app-release.apk` via GitHub Actions under **Releases (`latest-apk`)**.
