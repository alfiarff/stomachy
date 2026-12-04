# STOMACHY - SATUSEHAT Backend (Firebase Spark Plan Compatible)

Backend Node.js/Express lokal untuk menghubungkan **STOMACHY** dengan **SATUSEHAT Kemenkes RI (FHIR R4 Patient & MPI)** secara aman **tanpa** membutuhkan Firebase Blaze Plan dan **tanpa** menaruh kredensial SATUSEHAT di aplikasi Flutter.

## Struktur Project

```text
satusehat-backend/
├── api/
│   └── index.js                 # Entrypoint serverless (Vercel ready)
├── scripts/
│   └── test-satusehat.js        # CLI smoke test koneksi .env -> SATUSEHAT
├── src/
│   ├── app.js                   # Konfigurasi aplikasi Express
│   ├── config/
│   │   ├── env.js               # Pembacaan .env & validasi konfigurasi
│   │   └── firebase.js          # Inisialisasi Firebase Admin SDK (Spark compatible)
│   ├── middleware/
│   │   └── authMiddleware.js    # Verifikasi Firebase ID Token (Authorization: Bearer)
│   ├── routes/
│   │   └── satusehatRoutes.js   # Endpoint /api/health & /api/satusehat/*
│   └── services/
│       └── satusehatService.js  # OAuth2 token cache, GET/POST Patient, lock Firestore
├── .env.example                 # Template environment lokal
├── .gitignore                   # Mengabaikan .env & serviceAccountKey.json
├── package.json
├── server.js                    # HTTP server lokal / Render / Railway / Koyeb
└── vercel.json                  # Konfigurasi routing Vercel
```

---

## Langkah 1–3: Uji `GET /Patient` dan `POST /Patient` di Postman Terlebih Dahulu

Gunakan `access_token` Sandbox yang sudah berhasil (`200 OK`) di Postman:

1. **Uji `GET /Patient` (Search by NIK):**
   - Method: `GET`
   - URL: `{{base_url}}/Patient?identifier=https://fhir.kemkes.go.id/id/nik|9271060312000001`
   - Authorization: `Bearer {{access_token}}`
   - Periksa respons:
     - Status `200 OK`, `resourceType: "Bundle"`, dan `entry[0].resource.id` berisi **Nomor IHS** (contoh untuk NIK `9271060312000001` di Sandbox staging umumnya mengembalikan `P02478375538`).
     - NIK dummy Sandbox lain yang bisa dicoba bila diperlukan: `9104025209000006`, `9104224509000003`, `9104224606000005`.

2. **Uji `POST /Patient` (Cek Izin Create Patient by NIK):**
   - Method: `POST`
   - URL: `{{base_url}}/Patient`
   - Authorization: `Bearer {{access_token}}`
   - Header: `Content-Type: application/json`
   - Body (JSON uji Sandbox, ubah NIK ke NIK dummy uji yang belum terdaftar jika ingin mengetes pembuatan): lihat payload FHIR R4 `Patient` di `src/services/satusehatService.js` (`buildFhirPatientPayload`).
   - Catat hasil status HTTP:
     - Jika `201 Created`: Organisasi Sandbox Anda sudah memiliki izin Create Patient by NIK.
     - Jika `403 Forbidden`: Organisasi Sandbox belum memiliki izin Create Patient by NIK (hanya `GET /Patient` yang aktif); atur `SATUSEHAT_ENABLE_CREATE_PATIENT=false` atau biarkan backend melaporkan error yang jelas bila NIK tidak ada di MPI.

---

## Langkah 4–6: Konfigurasi & Jalankan Backend Lokal

1. **Salin `.env.example` menjadi `.env`:**
   Isi nilai dari Postman Environment Sandbox Anda:
   - `SATUSEHAT_AUTH_URL`
   - `SATUSEHAT_BASE_URL`
   - `SATUSEHAT_CLIENT_ID`
   - `SATUSEHAT_CLIENT_SECRET`
   - `SATUSEHAT_ORG_ID`

2. **Siapkan Firebase Service Account Key (tetap gratis di Spark Plan):**
   - Buka **Firebase Console** -> project `stomachy-78ae9` -> **Project Settings** -> **Service Accounts** -> **Generate new private key**.
   - Simpan file JSON tersebut sebagai `satusehat-backend/serviceAccountKey.json` (file ini sudah di-ignore oleh `.gitignore`).

3. **Install dependencies & uji bertahap:**
   ```cmd
   cd c:\Document\stomachy\satusehat-backend
   npm.cmd install
   npm.cmd run test:unit
   npm.cmd run test:satusehat -- 9271060312000001
   npm.cmd run test:firebase
   npm.cmd run test:create-patient -- <NIK_UJI_BARU_16_DIGIT>
   ```

4. **Jalankan server lokal:**
   ```cmd
   npm.cmd run dev
   ```
   Cek `http://localhost:3000/api/health` di browser atau Postman.

---

## Daftar Endpoint API

| Method | Endpoint | Auth | Fungsi |
|---|---|---|---|
| `GET` | `/api/health` | Publik | Cek kesiapan server & konfigurasi (tanpa secret) |
| `GET` | `/api/satusehat/status` | Firebase ID Token | Membaca status linked, `ihsNumber`, dan lock milik user |
| `POST` | `/api/satusehat/patient/search` | Firebase ID Token | Uji `GET /Patient` by NIK (`{ "nik": "..." }`) tanpa mengubah Firestore |
| `POST` | `/api/satusehat/patient/create` | Firebase ID Token | Uji `POST /Patient` langsung ke SATUSEHAT |
| `POST` | `/api/satusehat/patient/sync` | Firebase ID Token | Lookup -> Create (jika perlu) -> simpan `ihsNumber` & kunci identitas inti |
| `POST` | `/api/satusehat/patient/reverify` | Firebase ID Token | Verifikasi ulang identitas inti setelah status `linked` (`confirmReverify: true`) |

---

## Langkah 7: Persiapan Deploy ke Hosting Gratis (Nanti)

Project ini sudah siap dideploy tanpa mengubah arsitektur:
- **Vercel (Gratis / Serverless):** Sudah tersedia `vercel.json` dan `api/index.js`. Cukup set Root Directory ke `satusehat-backend` lalu masukkan isi `.env` + `FIREBASE_SERVICE_ACCOUNT_JSON` di Environment Variables Vercel.
- **Render / Koyeb / Railway (Node Web Service):** Jalankan `npm install` dan `npm start` (`server.js`), lalu masukkan variabel environment yang sama pada dashboard penyedia hosting.
