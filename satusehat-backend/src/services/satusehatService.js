const { env, isSatusehatConfigured } = require('../config/env');
const { admin, getFirestoreDb } = require('../config/firebase');

const NIK_SYSTEM = 'https://fhir.kemkes.go.id/id/nik';
const IHS_NUMBER_SYSTEM = 'https://fhir.kemkes.go.id/id/ihs-number';
const ADMIN_CODE_EXTENSION_URL =
  'https://fhir.kemkes.go.id/r4/StructureDefinition/administrativeCode';
const BIRTH_PLACE_EXTENSION_URL =
  'https://fhir.kemkes.go.id/r4/StructureDefinition/birthPlace';

class SatusehatServiceError extends Error {
  constructor(message, { statusCode = 500, code = 'SATUSEHAT_ERROR', details = null } = {}) {
    super(message);
    this.name = 'SatusehatServiceError';
    this.statusCode = statusCode;
    this.code = code;
    this.details = details;
  }
}

// Cache OAuth2 token in memory (aman dari leak karena hanya ada di RAM server)
let tokenCache = {
  accessToken: null,
  expiresAtMs: 0,
};
let pendingTokenPromise = null;

function maskNik(nik) {
  const digits = String(nik || '').replace(/\D/g, '');
  if (digits.length < 8) return '****';
  return `${digits.slice(0, 4)}********${digits.slice(-4)}`;
}

function assertSatusehatConfigured() {
  if (!isSatusehatConfigured()) {
    throw new SatusehatServiceError(
      'Kredensial SATUSEHAT belum dikonfigurasi di environment (.env).',
      { statusCode: 503, code: 'SATUSEHAT_NOT_CONFIGURED' }
    );
  }
}

function invalidateAccessToken() {
  tokenCache = { accessToken: null, expiresAtMs: 0 };
}

async function getAccessToken({ forceRefresh = false } = {}) {
  assertSatusehatConfigured();

  const now = Date.now();
  if (!forceRefresh && tokenCache.accessToken && now < tokenCache.expiresAtMs) {
    return tokenCache.accessToken;
  }

  if (pendingTokenPromise) {
    return pendingTokenPromise;
  }

  pendingTokenPromise = (async () => {
    const tokenEndpoint = `${env.satusehat.authUrl}/accesstoken?grant_type=client_credentials`;
    const body = new URLSearchParams({
      client_id: env.satusehat.clientId,
      client_secret: env.satusehat.clientSecret,
    });

    const response = await fetch(tokenEndpoint, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: body.toString(),
    });

    const data = await safeParseJson(response);

    if (!response.ok || !data?.access_token) {
      invalidateAccessToken();
      throw new SatusehatServiceError(
        'Gagal mendapatkan access token dari SATUSEHAT.',
        {
          statusCode: response.status >= 400 ? response.status : 502,
          code: 'SATUSEHAT_AUTH_FAILED',
          details: extractSafeErrorDetails(data),
        }
      );
    }

    const expiresInSec = Number(data.expires_in) || 1400;
    const bufferMs = 60 * 1000;
    tokenCache = {
      accessToken: data.access_token,
      expiresAtMs: Date.now() + Math.max(expiresInSec * 1000 - bufferMs, 30 * 1000),
    };

    return tokenCache.accessToken;
  })();

  try {
    return await pendingTokenPromise;
  } finally {
    pendingTokenPromise = null;
  }
}

async function fetchSatusehat(url, options = {}) {
  let token = await getAccessToken();

  let response = await fetch(url, {
    ...options,
    headers: {
      Accept: 'application/json',
      ...(options.headers || {}),
      Authorization: `Bearer ${token}`,
    },
  });

  if (response.status === 401) {
    invalidateAccessToken();
    token = await getAccessToken({ forceRefresh: true });
    response = await fetch(url, {
      ...options,
      headers: {
        Accept: 'application/json',
        ...(options.headers || {}),
        Authorization: `Bearer ${token}`,
      },
    });
  }

  return response;
}

async function safeParseJson(response) {
  const text = await response.text();
  if (!text) return null;
  try {
    return JSON.parse(text);
  } catch {
    return { rawText: text.slice(0, 500) };
  }
}

function extractOperationOutcome(data) {
  if (!data || data.resourceType !== 'OperationOutcome' || !Array.isArray(data.issue)) {
    return null;
  }
  return data.issue
    .map((item) => item?.diagnostics || item?.details?.text || item?.code)
    .filter(Boolean)
    .join('; ');
}

function extractSafeErrorDetails(data) {
  const outcome = extractOperationOutcome(data);
  if (outcome) return outcome;
  if (data?.issue?.[0]?.diagnostics) return data.issue[0].diagnostics;
  if (typeof data?.Error === 'string') return data.Error;
  if (typeof data?.error_description === 'string') return data.error_description;
  if (typeof data?.message === 'string') return data.message;
  return null;
}

function normalizeNik(nik) {
  const digits = String(nik || '').replace(/\D/g, '');
  if (!/^\d{16}$/.test(digits)) {
    throw new SatusehatServiceError('NIK harus terdiri dari tepat 16 digit angka.', {
      statusCode: 400,
      code: 'INVALID_NIK',
    });
  }
  return digits;
}

function normalizeGender(gender) {
  const value = String(gender || '').trim().toLowerCase();
  if (value === 'male' || value === 'laki-laki' || value === 'pria' || value === 'l') {
    return 'male';
  }
  if (value === 'female' || value === 'perempuan' || value === 'wanita' || value === 'p') {
    return 'female';
  }
  throw new SatusehatServiceError(
    'Jenis kelamin harus valid (Laki-laki/male atau Perempuan/female).',
    { statusCode: 400, code: 'INVALID_GENDER' }
  );
}

function normalizeBirthDate(birthDate) {
  const trimmed = String(birthDate || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) {
    throw new SatusehatServiceError(
      'Tanggal lahir harus berformat YYYY-MM-DD.',
      { statusCode: 400, code: 'INVALID_BIRTH_DATE' }
    );
  }
  const parsed = new Date(`${trimmed}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime())) {
    throw new SatusehatServiceError('Tanggal lahir tidak valid.', {
      statusCode: 400,
      code: 'INVALID_BIRTH_DATE',
    });
  }
  return trimmed;
}

function normalizeAdminCode(code) {
  return String(code || '').replace(/\./g, '').trim();
}

function extractIdentifierBySystem(resource, targetSystem) {
  if (!resource || !Array.isArray(resource.identifier)) {
    return null;
  }

  for (const item of resource.identifier) {
    if (!item || typeof item !== 'object') continue;
    const system = String(item.system || '').trim();
    const value = String(item.value || '').trim();
    if (system === targetSystem && value) {
      return value;
    }
  }

  return null;
}

function extractIhsFromResource(resource) {
  return extractIdentifierBySystem(resource, IHS_NUMBER_SYSTEM);
}

function extractPatientSummary(resource, { fallbackResourceId = false } = {}) {
  if (!resource || resource.resourceType !== 'Patient') {
    return null;
  }

  const ihsFromIdentifier = extractIhsFromResource(resource);
  const ihsNumber =
    ihsFromIdentifier ||
    (fallbackResourceId && resource.id ? String(resource.id).trim() : null);

  const officialName =
    Array.isArray(resource.name) && resource.name.length > 0
      ? resource.name.find((n) => n.use === 'official')?.text ||
        resource.name[0]?.text ||
        null
      : null;

  return {
    ihsNumber,
    fhirResourceId: resource.id ? String(resource.id).trim() : null,
    hasIhsIdentifier: Boolean(ihsFromIdentifier),
    hasNikIdentifier: Boolean(extractIdentifierBySystem(resource, NIK_SYSTEM)),
    name: officialName,
    gender: resource.gender || null,
    birthDate: resource.birthDate || null,
    active: typeof resource.active === 'boolean' ? resource.active : null,
  };
}

/**
 * Memilih resource Patient dari FHIR Bundle yang benar-benar memiliki identifier
 * dengan system https://fhir.kemkes.go.id/id/ihs-number.
 */
function selectPatientFromBundle(bundleData) {
  const entries = Array.isArray(bundleData?.entry) ? bundleData.entry : [];
  const patientResources = entries
    .map((entry) => entry?.resource)
    .filter((resource) => resource && resource.resourceType === 'Patient');

  const withIhs = patientResources
    .map((resource) => ({
      resource,
      ihsNumber: extractIhsFromResource(resource),
    }))
    .filter((item) => Boolean(item.ihsNumber));

  const selected =
    withIhs.find((item) => item.resource.active !== false) || withIhs[0] || null;

  return {
    found: Boolean(selected),
    hasExistingRecordWithoutIhs: !selected && patientResources.length > 0,
    total: typeof bundleData?.total === 'number' ? bundleData.total : entries.length,
    matchedPatientCount: patientResources.length,
    ihsPatientCount: withIhs.length,
    ihsNumber: selected ? selected.ihsNumber : null,
    patient: selected ? extractPatientSummary(selected.resource) : null,
  };
}

/**
 * GET /Patient?identifier=https://fhir.kemkes.go.id/id/nik|<NIK>
 */
async function searchPatientByNik(nik) {
  const cleanNik = normalizeNik(nik);
  const query = encodeURIComponent(`${NIK_SYSTEM}|${cleanNik}`);
  const url = `${env.satusehat.baseUrl}/Patient?identifier=${query}`;

  const response = await fetchSatusehat(url, { method: 'GET' });
  const data = await safeParseJson(response);

  if (!response.ok) {
    throw new SatusehatServiceError(
      `Gagal mencari pasien di SATUSEHAT (HTTP ${response.status}).`,
      {
        statusCode: response.status,
        code: response.status === 403 ? 'SEARCH_PATIENT_FORBIDDEN' : 'SEARCH_PATIENT_FAILED',
        details: extractSafeErrorDetails(data),
      }
    );
  }

  return selectPatientFromBundle(data);
}

function buildFhirPatientPayload(input) {
  const cleanNik = normalizeNik(input.nik);
  const name = String(input.name || '').trim();
  if (!name) {
    throw new SatusehatServiceError('Nama lengkap wajib diisi.', {
      statusCode: 400,
      code: 'INVALID_NAME',
    });
  }

  const gender = normalizeGender(input.gender);
  const birthDate = normalizeBirthDate(input.birthDate);

  const addressLine = String(input.addressLine || input.address || '').trim();
  const provinceCode = normalizeAdminCode(input.provinceCode);
  const cityCode = normalizeAdminCode(input.cityCode);
  const districtCode = normalizeAdminCode(input.districtCode);
  const villageCode = normalizeAdminCode(input.villageCode);

  if (!addressLine || !provinceCode || !cityCode || !districtCode || !villageCode) {
    throw new SatusehatServiceError(
      'Data alamat lengkap dan kode wilayah administratif (provinsi, kota/kabupaten, kecamatan, kelurahan) wajib diisi untuk pendaftaran pasien baru.',
      { statusCode: 400, code: 'INCOMPLETE_ADDRESS_FOR_CREATE' }
    );
  }

  const adminExtensions = [
    { url: 'province', valueCode: provinceCode },
    { url: 'city', valueCode: cityCode },
    { url: 'district', valueCode: districtCode },
    { url: 'village', valueCode: villageCode },
  ];

  const rt = String(input.rt || '').trim();
  const rw = String(input.rw || '').trim();
  const formattedLine =
    rt || rw
      ? `${addressLine}, RT ${rt.padStart(3, '0')}/RW ${rw.padStart(3, '0')}`
      : addressLine;

  const telecom = [];
  const phone = String(input.phone || '').trim();
  const email = String(input.email || '').trim();
  if (phone) {
    telecom.push({ system: 'phone', value: phone, use: 'mobile' });
  }
  if (email) {
    telecom.push({ system: 'email', value: email, use: 'home' });
  }

  const addressItem = {
    use: 'home',
    type: 'physical',
    line: [formattedLine],
    city: String(input.cityName || '').trim() || undefined,
    postalCode: String(input.postalCode || '').trim() || undefined,
    country: 'ID',
    extension: [
      {
        url: ADMIN_CODE_EXTENSION_URL,
        extension: adminExtensions,
      },
    ],
  };

  const payload = {
    resourceType: 'Patient',
    meta: {
      profile: ['https://fhir.kemkes.go.id/r4/StructureDefinition/Patient'],
    },
    identifier: [
      {
        use: 'official',
        system: NIK_SYSTEM,
        value: cleanNik,
      },
    ],
    active: true,
    name: [
      {
        use: 'official',
        text: name,
      },
    ],
    gender,
    birthDate,
    address: [addressItem],
    multipleBirthInteger: 0,
    communication: [
      {
        language: {
          coding: [
            {
              system: 'urn:ietf:bcp:47',
              code: 'id',
              display: 'Indonesian',
            },
          ],
          text: 'Indonesian',
        },
        preferred: true,
      },
    ],
  };

  if (telecom.length > 0) {
    payload.telecom = telecom;
  }

  return payload;
}

/**
 * POST /Patient (Create Patient by NIK)
 */
async function createPatientByNik(input) {
  const payload = buildFhirPatientPayload(input);
  const url = `${env.satusehat.baseUrl}/Patient`;

  const response = await fetchSatusehat(url, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(payload),
  });

  const data = await safeParseJson(response);

  if (!response.ok) {
    const details = extractSafeErrorDetails(data);
    const code =
      response.status === 403
        ? 'CREATE_PATIENT_FORBIDDEN'
        : response.status === 400 || response.status === 422
          ? 'SATUSEHAT_VALIDATION_ERROR'
          : 'CREATE_PATIENT_FAILED';

    const isStagingRule10621 =
      response.status === 400 &&
      typeof details === 'string' &&
      details.includes('RuleNumber: 10621');

    const defaultMsg =
      response.status === 403
        ? 'Organisasi Sandbox belum memiliki izin POST Create Patient by NIK (KYC) atau akses ditolak.'
        : isStagingRule10621
          ? 'NIK belum terdaftar di SATUSEHAT Sandbox dan endpoint POST /Patient Staging menolak payload alamat (konflik RuleNumber 10621 vs 10622-10624 di server SATUSEHAT Staging). Gunakan NIK dummy terdaftar Sandbox untuk uji koneksi atau hubungi Helpdesk SATUSEHAT.'
          : `Gagal mendaftarkan pasien ke SATUSEHAT (HTTP ${response.status}).`;

    throw new SatusehatServiceError(defaultMsg, {
      statusCode: response.status,
      code,
      details,
    });
  }

  const ihsNumber =
    extractIhsFromResource(data) ||
    data?.data?.patient_id ||
    data?.id ||
    null;

  if (!ihsNumber) {
    throw new SatusehatServiceError(
      'SATUSEHAT tidak mengembalikan nomor IHS pada respons pembuatan pasien.',
      { statusCode: 502, code: 'MISSING_IHS_IN_RESPONSE' }
    );
  }

  return {
    created: true,
    ihsNumber,
    patient: extractPatientSummary(data, { fallbackResourceId: true }) || {
      ihsNumber,
      name: input.name,
      gender: normalizeGender(input.gender),
      birthDate: normalizeBirthDate(input.birthDate),
    },
  };
}

function getPrivateIdentityRef(db, uid) {
  return db.collection('users').doc(uid).collection('private_identity').doc('satusehat');
}

function getRootUserRef(db, uid) {
  return db.collection('users').doc(uid);
}

async function getPatientIntegrationStatus(uid) {
  const db = getFirestoreDb();
  const snap = await getPrivateIdentityRef(db, uid).get();

  if (!snap.exists) {
    return {
      satusehatStatus: 'unlinked',
      ihsNumber: null,
      locked: false,
      syncedAt: null,
      error: null,
      identity: null,
    };
  }

  const data = snap.data() || {};
  return {
    satusehatStatus: data.satusehatStatus || 'unlinked',
    ihsNumber: data.ihsNumber || null,
    locked: Boolean(data.satusehatLocked),
    syncedAt: data.satusehatSyncedAt?.toDate?.()?.toISOString?.() || null,
    error: data.satusehatError || null,
    identity: {
      nikMasked: data.nik ? maskNik(data.nik) : null,
      name: data.name || null,
      birthPlace: data.birthPlace || null,
      birthDate: data.birthDate || null,
      gender: data.gender || null,
      provinceCode: data.provinceCode || null,
      provinceName: data.provinceName || null,
      cityCode: data.cityCode || null,
      cityName: data.cityName || null,
      districtCode: data.districtCode || null,
      districtName: data.districtName || null,
      villageCode: data.villageCode || null,
      villageName: data.villageName || null,
      rt: data.rt || null,
      rw: data.rw || null,
      postalCode: data.postalCode || null,
      addressLine: data.addressLine || null,
    },
  };
}

/**
 * Sinkronisasi & verifikasi identitas pasien ke SATUSEHAT lalu tulis hasil terpercaya ke Firestore.
 * Mendukung mode `reverify` untuk perubahan identitas inti (NIK / tanggal lahir) setelah `linked`.
 */
async function syncAndLinkPatient({
  uid,
  input,
  reverify = false,
  dbOverride = null,
  searchFn = searchPatientByNik,
  createFn = createPatientByNik,
  allowAutoCreate = env.satusehat.enableCreatePatient,
}) {
  const cleanNik = normalizeNik(input.nik);
  const cleanBirthDate = normalizeBirthDate(input.birthDate);
  const cleanGender = normalizeGender(input.gender);
  const cleanName = String(input.name || '').trim();

  if (!cleanName) {
    throw new SatusehatServiceError('Nama lengkap wajib diisi.', {
      statusCode: 400,
      code: 'INVALID_NAME',
    });
  }

  const db = dbOverride || getFirestoreDb();
  const privateRef = getPrivateIdentityRef(db, uid);
  const rootRef = getRootUserRef(db, uid);
  const existingSnap = await privateRef.get();
  const existing = existingSnap.exists ? existingSnap.data() || {} : {};

  // Kunci identitas inti setelah linked (persyaratan #6)
  if (existing.satusehatStatus === 'linked' && existing.ihsNumber) {
    const coreChanged =
      (existing.nik && existing.nik !== cleanNik) ||
      (existing.birthDate && existing.birthDate !== cleanBirthDate);

    if (coreChanged && !reverify) {
      throw new SatusehatServiceError(
        'Identitas inti (NIK/tanggal lahir) sudah dikunci setelah terhubung ke SATUSEHAT. Gunakan proses verifikasi ulang untuk mengubahnya.',
        { statusCode: 409, code: 'IDENTITY_LOCKED' }
      );
    }
  }

  const normalizedPayload = {
    nik: cleanNik,
    name: cleanName,
    birthPlace: String(input.birthPlace || '').trim(),
    birthDate: cleanBirthDate,
    gender: cleanGender,
    phone: String(input.phone || '').trim(),
    email: String(input.email || '').trim(),
    addressLine: String(input.addressLine || input.address || '').trim(),
    provinceCode: normalizeAdminCode(input.provinceCode),
    provinceName: String(input.provinceName || '').trim(),
    cityCode: normalizeAdminCode(input.cityCode),
    cityName: String(input.cityName || '').trim(),
    districtCode: normalizeAdminCode(input.districtCode),
    districtName: String(input.districtName || '').trim(),
    villageCode: normalizeAdminCode(input.villageCode),
    villageName: String(input.villageName || '').trim(),
    rt: String(input.rt || '').trim(),
    rw: String(input.rw || '').trim(),
    postalCode: String(input.postalCode || '').trim(),
  };

  console.info(`[SATUSEHAT] Memulai verifikasi uid=${uid} nik=${maskNik(cleanNik)} reverify=${reverify}`);

  try {
    // 1. Cari di SATUSEHAT MPI berdasarkan NIK (hanya menerima Patient dengan identifier IHS)
    const searchResult = await searchFn(cleanNik);
    let ihsNumber = searchResult.ihsNumber;
    let syncSource = 'satusehat_lookup';

    // 2. Cegah duplikasi jika pasien sudah ditemukan di SATUSEHAT
    if (!ihsNumber && searchResult.hasExistingRecordWithoutIhs) {
      throw new SatusehatServiceError(
        'Data pasien dengan NIK tersebut ditemukan di SATUSEHAT namun belum memiliki identifier nomor IHS (https://fhir.kemkes.go.id/id/ihs-number). Pembuatan pasien baru dibatalkan untuk mencegah duplikasi.',
        { statusCode: 422, code: 'PATIENT_FOUND_WITHOUT_IHS' }
      );
    }

    // 3. Jika belum ditemukan di SATUSEHAT MPI, lakukan POST /Patient otomatis bila akses Create Patient diaktifkan
    if (!ihsNumber) {
      if (!allowAutoCreate) {
        throw new SatusehatServiceError(
          'Pasien tidak ditemukan di SATUSEHAT berdasarkan NIK dan pembuatan pasien otomatis dinonaktifkan.',
          { statusCode: 404, code: 'PATIENT_NOT_FOUND' }
        );
      }
      const createResult = await createFn(normalizedPayload);
      ihsNumber = createResult.ihsNumber;
      syncSource = 'satusehat_create';
    }

    const serverTimestamp = admin.firestore.FieldValue.serverTimestamp();

    // Tulis identitas sensitif + nomor IHS ke subkoleksi privat pemilik akun
    await privateRef.set(
      {
        ...normalizedPayload,
        ihsNumber,
        satusehatStatus: 'linked',
        satusehatLocked: true,
        satusehatEnv: env.satusehat.env,
        satusehatOrgId: env.satusehat.orgId || null,
        syncSource,
        satusehatError: null,
        satusehatSyncedAt: serverTimestamp,
        updatedAt: serverTimestamp,
      },
      { merge: true }
    );

    // Tulis hanya status ringkas NON-SENSITIF ke root users/{uid} agar fitur dokter/chat tetap aman
    await rootRef.set(
      {
        satusehatLinked: true,
        satusehatStatus: 'linked',
        satusehatSyncedAt: serverTimestamp,
        updatedAt: serverTimestamp,
      },
      { merge: true }
    );

    return {
      linked: true,
      ihsNumber,
      satusehatStatus: 'linked',
      locked: true,
      syncSource,
    };
  } catch (err) {
    // Jangan timpa ihsNumber yang sudah valid bila reverify gagal
    if (!(existing.satusehatStatus === 'linked' && existing.ihsNumber && reverify)) {
      const serverTimestamp = admin.firestore.FieldValue.serverTimestamp();
      const errorMessage = err?.details
        ? `${err.message} (${err.details})`
        : err?.message || 'Verifikasi SATUSEHAT gagal.';

      await privateRef.set(
        {
          ...normalizedPayload,
          satusehatStatus: 'failed',
          satusehatLocked: false,
          satusehatError: errorMessage,
          updatedAt: serverTimestamp,
        },
        { merge: true }
      );

      await rootRef.set(
        {
          satusehatLinked: false,
          satusehatStatus: 'failed',
          updatedAt: serverTimestamp,
        },
        { merge: true }
      );
    }

    throw err;
  }
}

module.exports = {
  NIK_SYSTEM,
  IHS_NUMBER_SYSTEM,
  SatusehatServiceError,
  maskNik,
  extractIdentifierBySystem,
  extractIhsFromResource,
  extractPatientSummary,
  selectPatientFromBundle,
  buildFhirPatientPayload,
  getAccessToken,
  searchPatientByNik,
  createPatientByNik,
  getPatientIntegrationStatus,
  syncAndLinkPatient,
};
