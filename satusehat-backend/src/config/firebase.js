const fs = require('fs');
const path = require('path');
const admin = require('firebase-admin');
const { env, isConfiguredValue } = require('./env');

class FirebaseConfigError extends Error {
  constructor(message) {
    super(message);
    this.name = 'FirebaseConfigError';
    this.statusCode = 503;
    this.code = 'FIREBASE_NOT_CONFIGURED';
  }
}

function parseServiceAccountFromEnv() {
  const raw = env.firebase.serviceAccountJson;
  if (!isConfiguredValue(raw)) {
    return null;
  }

  try {
    if (raw.startsWith('{')) {
      return JSON.parse(raw);
    }
    const decoded = Buffer.from(raw, 'base64').toString('utf8');
    return JSON.parse(decoded);
  } catch (err) {
    throw new FirebaseConfigError(
      'FIREBASE_SERVICE_ACCOUNT_JSON tidak valid (harus JSON object atau Base64 dari JSON).'
    );
  }
}

function resolveServiceAccountFromFile() {
  const relOrAbsPath = env.firebase.serviceAccountPath;
  if (!isConfiguredValue(relOrAbsPath)) {
    return null;
  }

  const resolvedPath = path.isAbsolute(relOrAbsPath)
    ? relOrAbsPath
    : path.resolve(__dirname, '../..', relOrAbsPath);

  if (!fs.existsSync(resolvedPath)) {
    throw new FirebaseConfigError(
      `File Firebase Service Account tidak ditemukan di ${env.firebase.serviceAccountPath}. Unduh dari Firebase Console > Project Settings > Service Accounts.`
    );
  }

  try {
    const content = fs.readFileSync(resolvedPath, 'utf8');
    return JSON.parse(content);
  } catch (err) {
    throw new FirebaseConfigError(
      'Gagal membaca/parse file Firebase Service Account JSON.'
    );
  }
}

function getFirebaseApp() {
  if (admin.apps.length > 0) {
    return admin.app();
  }

  const fromJson = parseServiceAccountFromEnv();
  const fromFile = fromJson || resolveServiceAccountFromFile();

  if (fromFile) {
    return admin.initializeApp({
      credential: admin.credential.cert(fromFile),
      projectId: env.firebase.projectId || fromFile.project_id,
    });
  }

  if ((process.env.GOOGLE_APPLICATION_CREDENTIALS || '').trim()) {
    return admin.initializeApp({
      credential: admin.credential.applicationDefault(),
      projectId: env.firebase.projectId,
    });
  }

  throw new FirebaseConfigError(
    'Firebase Admin SDK belum dikonfigurasi. Isi FIREBASE_SERVICE_ACCOUNT_PATH atau FIREBASE_SERVICE_ACCOUNT_JSON pada environment.'
  );
}

function getFirestoreDb() {
  const app = getFirebaseApp();
  return admin.firestore(app);
}

async function verifyFirebaseIdToken(idToken) {
  const app = getFirebaseApp();
  return admin.auth(app).verifyIdToken(idToken);
}

module.exports = {
  admin,
  FirebaseConfigError,
  getFirebaseApp,
  getFirestoreDb,
  verifyFirebaseIdToken,
};
