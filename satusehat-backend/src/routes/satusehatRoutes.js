const express = require('express');
const { env, isSatusehatConfigured, isFirebaseConfigured } = require('../config/env');
const { requireFirebaseAuth } = require('../middleware/authMiddleware');
const {
  SatusehatServiceError,
  searchPatientByNik,
  createPatientByNik,
  getPatientIntegrationStatus,
  syncAndLinkPatient,
} = require('../services/satusehatService');

const router = express.Router();

function handleError(res, err) {
  const statusCode = err?.statusCode || 500;
  const code = err?.code || 'INTERNAL_SERVER_ERROR';
  const message = err?.message || 'Terjadi kesalahan pada server.';
  const response = {
    success: false,
    code,
    message,
  };

  if (err instanceof SatusehatServiceError && err.details) {
    response.details = err.details;
  }

  return res.status(statusCode).json(response);
}

// Health check publik (tanpa membocorkan secret atau kredensial)
router.get('/health', (_req, res) => {
  res.json({
    success: true,
    service: 'stomachy-satusehat-backend',
    satusehatEnv: env.satusehat.env,
    satusehatConfigured: isSatusehatConfigured(),
    firebaseConfigured: isFirebaseConfigured(),
    createPatientEnabled: env.satusehat.enableCreatePatient,
    timestamp: new Date().toISOString(),
  });
});

// Cek status integrasi SATUSEHAT pasien yang sedang login
router.get('/satusehat/status', requireFirebaseAuth, async (req, res) => {
  try {
    const status = await getPatientIntegrationStatus(req.user.uid);
    return res.json({
      success: true,
      data: status,
    });
  } catch (err) {
    return handleError(res, err);
  }
});

// Pencarian pasien di SATUSEHAT berdasarkan NIK (read-only, tanpa mengubah Firestore)
router.post('/satusehat/patient/search', requireFirebaseAuth, async (req, res) => {
  try {
    const { nik } = req.body || {};
    const result = await searchPatientByNik(nik);
    return res.json({
      success: true,
      data: result,
    });
  } catch (err) {
    return handleError(res, err);
  }
});

// Uji pembuatan pasien baru langsung ke SATUSEHAT (untuk pengujian izin POST /Patient)
router.post('/satusehat/patient/create', requireFirebaseAuth, async (req, res) => {
  try {
    if (!env.satusehat.enableCreatePatient) {
      return res.status(403).json({
        success: false,
        code: 'CREATE_PATIENT_DISABLED',
        message: 'Fitur Create Patient dinonaktifkan pada konfigurasi server.',
      });
    }
    const result = await createPatientByNik(req.body || {});
    return res.status(201).json({
      success: true,
      data: result,
    });
  } catch (err) {
    return handleError(res, err);
  }
});

// Sinkronisasi penuh: lookup -> create (jika perlu & diizinkan) -> simpan nomor IHS ke Firestore
router.post('/satusehat/patient/sync', requireFirebaseAuth, async (req, res) => {
  try {
    const result = await syncAndLinkPatient({
      uid: req.user.uid,
      input: req.body || {},
      reverify: false,
    });
    return res.json({
      success: true,
      data: result,
    });
  } catch (err) {
    return handleError(res, err);
  }
});

// Verifikasi ulang jika identitas inti yang sudah dikunci perlu diperbarui
router.post('/satusehat/patient/reverify', requireFirebaseAuth, async (req, res) => {
  try {
    const body = req.body || {};
    if (body.confirmReverify !== true) {
      return res.status(400).json({
        success: false,
        code: 'REVERIFY_CONFIRMATION_REQUIRED',
        message: 'Sertakan confirmReverify: true untuk memproses verifikasi ulang identitas.',
      });
    }

    const result = await syncAndLinkPatient({
      uid: req.user.uid,
      input: body,
      reverify: true,
    });
    return res.json({
      success: true,
      data: result,
    });
  } catch (err) {
    return handleError(res, err);
  }
});

module.exports = router;
