/**
 * Script uji cepat CLI lokal untuk memverifikasi koneksi .env ke SATUSEHAT Sandbox
 * tanpa membuka endpoint tanpa autentikasi.
 *
 * Pemakaian:
 *   npm run test:satusehat -- 9271060312000001
 */

const { env, isSatusehatConfigured, isFirebaseConfigured } = require('../src/config/env');
const { getAccessToken, searchPatientByNik, maskNik } = require('../src/services/satusehatService');

async function main() {
  const testNik = process.argv[2] || '9271060312000001';

  console.log('=== STOMACHY SATUSEHAT Local CLI Smoke Test ===');
  console.log(`Environment       : ${env.satusehat.env}`);
  console.log(`Auth URL          : ${env.satusehat.authUrl}`);
  console.log(`Base URL          : ${env.satusehat.baseUrl}`);
  console.log(`SATUSEHAT ready   : ${isSatusehatConfigured()}`);
  console.log(`Firebase ready    : ${isFirebaseConfigured()}`);

  if (!isSatusehatConfigured()) {
    console.error('\n[GAGAL] File .env belum terisi lengkap (client_id / client_secret masih kosong atau placeholder).');
    process.exit(1);
  }

  console.log('\n1) Menguji OAuth2 Generate Access Token...');
  const token = await getAccessToken({ forceRefresh: true });
  console.log(`   -> Berhasil memperoleh access token (panjang: ${token.length} karakter).`);

  console.log(`\n2) Menguji GET /Patient dengan NIK uji ${maskNik(testNik)}...`);
  const result = await searchPatientByNik(testNik);
  console.log('   -> Hasil parsing Bundle:', JSON.stringify(result, null, 2));

  if (result.found && result.ihsNumber) {
    console.log(`\n[SUKSES] Nomor IHS berhasil diambil: ${result.ihsNumber}`);
  } else if (result.hasExistingRecordWithoutIhs) {
    console.log(
      '\n[INFO] Pasien ditemukan di Bundle, tetapi belum memiliki identifier https://fhir.kemkes.go.id/id/ihs-number.'
    );
  } else {
    console.log('\n[INFO] Token berhasil, tetapi NIK uji tersebut tidak ditemukan pada MPI Sandbox Anda.');
  }
}

main().catch((err) => {
  console.error('\n[ERROR]', err.message);
  if (err.details) {
    console.error('Detail:', err.details);
  }
  process.exit(1);
});
