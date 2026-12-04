/**
 * Script uji cepat untuk memverifikasi koneksi Firebase Admin SDK & Firestore
 * pada project Firebase Spark Plan tanpa mengubah data user produksi.
 *
 * Pemakaian:
 *   npm run test:firebase
 *   npm run test:firebase -- <UID_PASIEN_UJI>
 */

const { env, isFirebaseConfigured } = require('../src/config/env');
const { getFirebaseApp, getFirestoreDb } = require('../src/config/firebase');
const { getPatientIntegrationStatus } = require('../src/services/satusehatService');

async function main() {
  const targetUid = process.argv[2] || null;

  console.log('=== STOMACHY Firebase Admin SDK Test (Spark Plan Compatible) ===');
  console.log(`Project ID        : ${env.firebase.projectId}`);
  console.log(`Service Account   : ${isFirebaseConfigured() ? 'Tersedia' : 'BELUM ADA'}`);

  if (!isFirebaseConfigured()) {
    console.error(
      '\n[GAGAL] serviceAccountKey.json atau FIREBASE_SERVICE_ACCOUNT_JSON belum dikonfigurasi.'
    );
    console.error(
      'Unduh dari Firebase Console > Project Settings > Service Accounts > Generate new private key.'
    );
    process.exit(1);
  }

  const app = getFirebaseApp();
  const db = getFirestoreDb();

  console.log('\n1) Menguji Firebase Auth Admin (listUsers limit 1)...');
  const usersResult = await app.auth().listUsers(1);
  console.log(`   -> Auth Admin OK. Contoh jumlah user terambil: ${usersResult.users.length}`);

  console.log('\n2) Menguji Firestore Admin read (collection users limit 1)...');
  const snap = await db.collection('users').limit(1).get();
  console.log(`   -> Firestore Admin OK. Dokumen terambil: ${snap.size}`);

  if (targetUid) {
    console.log(`\n3) Memeriksa status integrasi SATUSEHAT untuk uid=${targetUid}...`);
    const status = await getPatientIntegrationStatus(targetUid);
    console.log('   -> Status Firestore:', JSON.stringify(status, null, 2));
  }

  console.log('\n[SUKSES] Koneksi Firebase Admin SDK berjalan normal pada Spark Plan.');
}

main().catch((err) => {
  console.error('\n[ERROR]', err.message);
  process.exit(1);
});
