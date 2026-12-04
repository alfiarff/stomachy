const test = require('node:test');
const assert = require('node:assert/strict');

const {
  NIK_SYSTEM,
  IHS_NUMBER_SYSTEM,
  selectPatientFromBundle,
  syncAndLinkPatient,
  SatusehatServiceError,
} = require('../src/services/satusehatService');

function createMockFirestore(initialDocs = {}) {
  const store = new Map(Object.entries(initialDocs));

  function makeDocRef(docPath) {
    return {
      path: docPath,
      async get() {
        const data = store.get(docPath);
        return {
          exists: data !== undefined,
          data: () => (data ? { ...data } : undefined),
        };
      },
      async set(payload, options = {}) {
        const prev = store.get(docPath) || {};
        store.set(docPath, options.merge ? { ...prev, ...payload } : { ...payload });
      },
      collection(subName) {
        return {
          doc(subDocId) {
            return makeDocRef(`${docPath}/${subName}/${subDocId}`);
          },
        };
      },
    };
  }

  return {
    store,
    collection(name) {
      return {
        doc(docId) {
          return makeDocRef(`${name}/${docId}`);
        },
      };
    },
  };
}

test('selectPatientFromBundle memilih Patient yang memiliki identifier IHS meski berada di entry kedua', () => {
  const bundleFromPostman = {
    resourceType: 'Bundle',
    type: 'searchset',
    total: 2,
    entry: [
      {
        resource: {
          resourceType: 'Patient',
          id: 'nik-only-record',
          active: true,
          identifier: [
            {
              use: 'official',
              system: NIK_SYSTEM,
              value: '9271060312000001',
            },
          ],
          name: [{ use: 'official', text: 'Record Tanpa IHS' }],
        },
      },
      {
        resource: {
          resourceType: 'Patient',
          id: 'P02478375538',
          active: true,
          identifier: [
            {
              use: 'official',
              system: IHS_NUMBER_SYSTEM,
              value: 'P02478375538',
            },
            {
              use: 'official',
              system: NIK_SYSTEM,
              value: '9271060312000001',
            },
          ],
          name: [{ use: 'official', text: 'Budi Santoso' }],
          gender: 'male',
          birthDate: '2000-12-03',
        },
      },
    ],
  };

  const result = selectPatientFromBundle(bundleFromPostman);

  assert.equal(result.found, true);
  assert.equal(result.hasExistingRecordWithoutIhs, false);
  assert.equal(result.total, 2);
  assert.equal(result.matchedPatientCount, 2);
  assert.equal(result.ihsPatientCount, 1);
  assert.equal(result.ihsNumber, 'P02478375538');
  assert.equal(result.patient.name, 'Budi Santoso');
  assert.equal(result.patient.hasIhsIdentifier, true);
});

test('selectPatientFromBundle memprioritaskan Patient aktif yang memiliki identifier IHS', () => {
  const bundle = {
    resourceType: 'Bundle',
    total: 2,
    entry: [
      {
        resource: {
          resourceType: 'Patient',
          id: 'P00000000001',
          active: false,
          identifier: [{ system: IHS_NUMBER_SYSTEM, value: 'P00000000001' }],
        },
      },
      {
        resource: {
          resourceType: 'Patient',
          id: 'P02478375538',
          active: true,
          identifier: [{ system: IHS_NUMBER_SYSTEM, value: 'P02478375538' }],
        },
      },
    ],
  };

  const result = selectPatientFromBundle(bundle);
  assert.equal(result.found, true);
  assert.equal(result.ihsNumber, 'P02478375538');
});

test('selectPatientFromBundle menandai hasExistingRecordWithoutIhs bila Patient ada tanpa identifier IHS', () => {
  const bundle = {
    resourceType: 'Bundle',
    total: 1,
    entry: [
      {
        resource: {
          resourceType: 'Patient',
          id: 'temp-uuid-123',
          identifier: [{ system: NIK_SYSTEM, value: '9271060312000001' }],
        },
      },
    ],
  };

  const result = selectPatientFromBundle(bundle);
  assert.equal(result.found, false);
  assert.equal(result.hasExistingRecordWithoutIhs, true);
  assert.equal(result.ihsNumber, null);
});

test('syncAndLinkPatient menyimpan IHS ke private_identity/satusehat tanpa memanggil POST Create saat ditemukan', async () => {
  const mockDb = createMockFirestore({
    'users/user-123': { name: 'Budi Santoso', role: 'user' },
  });

  let createCalled = 0;

  const result = await syncAndLinkPatient({
    uid: 'user-123',
    dbOverride: mockDb,
    input: {
      nik: '9271060312000001',
      name: 'Budi Santoso',
      birthDate: '2000-12-03',
      gender: 'Laki-laki',
    },
    searchFn: async () => ({
      found: true,
      hasExistingRecordWithoutIhs: false,
      total: 2,
      matchedPatientCount: 2,
      ihsPatientCount: 1,
      ihsNumber: 'P02478375538',
      patient: { ihsNumber: 'P02478375538' },
    }),
    createFn: async () => {
      createCalled += 1;
      return { created: true, ihsNumber: 'P99999999999' };
    },
  });

  assert.equal(createCalled, 0);
  assert.equal(result.linked, true);
  assert.equal(result.ihsNumber, 'P02478375538');
  assert.equal(result.syncSource, 'satusehat_lookup');

  const privateDoc = mockDb.store.get('users/user-123/private_identity/satusehat');
  assert.equal(privateDoc.ihsNumber, 'P02478375538');
  assert.equal(privateDoc.satusehatStatus, 'linked');
  assert.equal(privateDoc.satusehatLocked, true);
  assert.equal(privateDoc.nik, '9271060312000001');

  const rootDoc = mockDb.store.get('users/user-123');
  assert.equal(rootDoc.satusehatLinked, true);
  assert.equal(rootDoc.satusehatStatus, 'linked');
  assert.equal(rootDoc.nik, undefined);
  assert.equal(rootDoc.ihsNumber, undefined);
});

test('syncAndLinkPatient menolak pembuatan duplikat saat record NIK ditemukan tanpa IHS', async () => {
  const mockDb = createMockFirestore();
  let createCalled = 0;

  await assert.rejects(
    () =>
      syncAndLinkPatient({
        uid: 'user-456',
        dbOverride: mockDb,
        input: {
          nik: '9271060312000001',
          name: 'Pasien Tanpa IHS',
          birthDate: '2000-12-03',
          gender: 'male',
        },
        searchFn: async () => ({
          found: false,
          hasExistingRecordWithoutIhs: true,
          total: 1,
          matchedPatientCount: 1,
          ihsPatientCount: 0,
          ihsNumber: null,
          patient: null,
        }),
        createFn: async () => {
          createCalled += 1;
          return { created: true, ihsNumber: 'P00000000000' };
        },
      }),
    (err) => err instanceof SatusehatServiceError && err.code === 'PATIENT_FOUND_WITHOUT_IHS'
  );

  assert.equal(createCalled, 0);
});

test('syncAndLinkPatient mengunci NIK dan tanggal lahir setelah status linked tanpa reverify', async () => {
  const mockDb = createMockFirestore({
    'users/user-789/private_identity/satusehat': {
      nik: '9271060312000001',
      birthDate: '2000-12-03',
      ihsNumber: 'P02478375538',
      satusehatStatus: 'linked',
      satusehatLocked: true,
    },
  });

  await assert.rejects(
    () =>
      syncAndLinkPatient({
        uid: 'user-789',
        dbOverride: mockDb,
        input: {
          nik: '3273246309870001',
          name: 'Budi Santoso',
          birthDate: '2000-12-03',
          gender: 'male',
        },
        reverify: false,
      }),
    (err) => err instanceof SatusehatServiceError && err.code === 'IDENTITY_LOCKED'
  );
});

test('syncAndLinkPatient tidak membuat Patient baru secara otomatis saat allowAutoCreate=false', async () => {
  const mockDb = createMockFirestore();
  let createCalled = 0;

  await assert.rejects(
    () =>
      syncAndLinkPatient({
        uid: 'user-404',
        dbOverride: mockDb,
        allowAutoCreate: false,
        input: {
          nik: '3273246309870001',
          name: 'Siti Aminah',
          birthPlace: 'Bandung',
          birthDate: '1995-08-17',
          gender: 'Perempuan',
        },
        searchFn: async () => ({
          found: false,
          hasExistingRecordWithoutIhs: false,
          total: 0,
          matchedPatientCount: 0,
          ihsPatientCount: 0,
          ihsNumber: null,
          patient: null,
        }),
        createFn: async () => {
          createCalled += 1;
          return { created: true, ihsNumber: 'P00000000000' };
        },
      }),
    (err) => err instanceof SatusehatServiceError && err.code === 'PATIENT_NOT_FOUND'
  );

  assert.equal(createCalled, 0);

  const privateDoc = mockDb.store.get('users/user-404/private_identity/satusehat');
  assert.equal(privateDoc.nik, '3273246309870001');
  assert.equal(privateDoc.birthPlace, 'Bandung');
  assert.equal(privateDoc.satusehatStatus, 'failed');

  const rootDoc = mockDb.store.get('users/user-404');
  assert.equal(rootDoc.satusehatLinked, false);
  assert.equal(rootDoc.satusehatStatus, 'failed');
  assert.equal(rootDoc.nik, undefined);
});

test('syncAndLinkPatient otomatis memanggil POST Create Patient saat NIK belum ditemukan dan allowAutoCreate=true', async () => {
  const mockDb = createMockFirestore({
    'users/user-201': { name: 'Siti Aminah', role: 'user' },
  });
  let createCalled = 0;

  const result = await syncAndLinkPatient({
    uid: 'user-201',
    dbOverride: mockDb,
    allowAutoCreate: true,
    input: {
      nik: '3273246309870999',
      name: 'Siti Aminah',
      birthPlace: 'Bandung',
      birthDate: '1995-08-17',
      gender: 'Perempuan',
      addressLine: 'Jl. Merdeka No. 1',
      provinceCode: '32',
      cityCode: '3273',
      districtCode: '327324',
      villageCode: '3273241001',
    },
    searchFn: async () => ({
      found: false,
      hasExistingRecordWithoutIhs: false,
      total: 0,
      matchedPatientCount: 0,
      ihsPatientCount: 0,
      ihsNumber: null,
      patient: null,
    }),
    createFn: async () => {
      createCalled += 1;
      return { created: true, ihsNumber: 'P99988877766' };
    },
  });

  assert.equal(createCalled, 1);
  assert.equal(result.linked, true);
  assert.equal(result.ihsNumber, 'P99988877766');
  assert.equal(result.syncSource, 'satusehat_create');

  const privateDoc = mockDb.store.get('users/user-201/private_identity/satusehat');
  assert.equal(privateDoc.ihsNumber, 'P99988877766');
  assert.equal(privateDoc.satusehatStatus, 'linked');
  assert.equal(privateDoc.syncSource, 'satusehat_create');

  const rootDoc = mockDb.store.get('users/user-201');
  assert.equal(rootDoc.satusehatLinked, true);
  assert.equal(rootDoc.satusehatStatus, 'linked');
  assert.equal(rootDoc.ihsNumber, undefined);
});
