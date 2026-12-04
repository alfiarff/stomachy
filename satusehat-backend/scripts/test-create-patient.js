/**
 * Script uji terpisah untuk memeriksa izin POST /Patient (Create Patient by NIK)
 * di SATUSEHAT Sandbox menggunakan NIK uji khusus (bukan NIK yang sudah ada).
 *
 * Pemakaian:
 *   npm run test:create-patient -- <NIK_UJI_BARU_16_DIGIT>
 */

const { env, isSatusehatConfigured } = require('../src/config/env');
const {
  searchPatientByNik,
  createPatientByNik,
  maskNik,
} = require('../src/services/satusehatService');

async function main() {
  const testNik = process.argv[2];

  console.log('=== STOMACHY SATUSEHAT POST Create Patient Permission Test ===');
  console.log(`Environment       : ${env.satusehat.env}`);
  console.log(`Base URL          : ${env.satusehat.baseUrl}`);

  if (!isSatusehatConfigured()) {
    console.error('\n[GAGAL] File .env belum terisi lengkap.');
    process.exit(1);
  }

  if (!testNik) {
    console.error(
      '\n[INFO] Sertakan NIK uji 16 digit khusus pembuatan pasien sebagai argumen CLI.'
    );
    console.error('Contoh: npm.cmd run test:create-patient -- 3273246309870001');
    process.exit(1);
  }

  console.log(`\n1) Cek GET /Patient terlebih dahulu untuk NIK ${maskNik(testNik)} (cegah duplikasi)...`);
  const existing = await searchPatientByNik(testNik);

  if (existing.found || existing.hasExistingRecordWithoutIhs) {
    console.log(
      `[STOP] NIK ${maskNik(testNik)} sudah ditemukan di SATUSEHAT (matchedPatientCount=${existing.matchedPatientCount}, ihsNumber=${existing.ihsNumber}).`
    );
    console.log('Gunakan NIK uji lain yang belum terdaftar di Sandbox untuk menguji izin POST /Patient.');
    process.exit(0);
  }

  console.log('\n2) Menguji POST /Patient dengan payload FHIR R4 uji Sandbox...');
  const result = await createPatientByNik({
    nik: testNik,
    name: 'Pasien Uji Sandbox Stomachy',
    gender: 'male',
    birthDate: '1995-05-10',
    birthPlace: 'Bandung',
    phone: '081234567890',
    email: 'uji.sandbox@example.com',
    addressLine: 'Jl. Merdeka No. 123',
    provinceCode: '32',
    cityCode: '3273',
    cityName: 'Bandung',
    districtCode: '327324',
    villageCode: '3273241001',
    rt: '001',
    rw: '005',
    postalCode: '40111',
  });

  console.log('\n[SUKSES] Organisasi Sandbox memiliki izin POST /Patient!');
  console.log(JSON.stringify(result, null, 2));
}

main().catch((err) => {
  console.error(`\n[HASIL] Kode: ${err.code || 'ERROR'} | HTTP: ${err.statusCode || '-'}`);
  console.error('Pesan :', err.message);
  if (err.details) {
    console.error('Detail:', err.details);
  }
  process.exit(1);
});
