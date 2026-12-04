const path = require('path');
const dotenv = require('dotenv');

// Muat .env lokal saat berjalan di mesin developer; di hosting PaaS env vars sudah tersedia di process.env.
dotenv.config({ path: path.resolve(__dirname, '../../.env') });

function trimTrailingSlash(value) {
  return (value || '').trim().replace(/\/+$/, '');
}

function isConfiguredValue(value) {
  const trimmed = (value || '').trim();
  return Boolean(trimmed) && !trimmed.startsWith('ISI_');
}

const env = {
  host: (process.env.HOST || '0.0.0.0').trim(),
  port: Number(process.env.PORT) || 3000,
  nodeEnv: (process.env.NODE_ENV || 'development').trim(),
  corsOrigin: (process.env.CORS_ORIGIN || '*').trim(),

  satusehat: {
    env: (process.env.SATUSEHAT_ENV || 'sandbox').trim(),
    authUrl: trimTrailingSlash(
      process.env.SATUSEHAT_AUTH_URL ||
        'https://api-satusehat-stg.dto.kemkes.go.id/oauth2/v1'
    ),
    baseUrl: trimTrailingSlash(
      process.env.SATUSEHAT_BASE_URL ||
        'https://api-satusehat-stg.dto.kemkes.go.id/fhir-r4/v1'
    ),
    clientId: (process.env.SATUSEHAT_CLIENT_ID || '').trim(),
    clientSecret: (process.env.SATUSEHAT_CLIENT_SECRET || '').trim(),
    orgId: (process.env.SATUSEHAT_ORG_ID || '').trim(),
    enableCreatePatient:
      String(process.env.SATUSEHAT_ENABLE_CREATE_PATIENT || 'false')
        .trim()
        .toLowerCase() === 'true',
  },

  firebase: {
    projectId: (process.env.FIREBASE_PROJECT_ID || 'stomachy-78ae9').trim(),
    serviceAccountPath: (process.env.FIREBASE_SERVICE_ACCOUNT_PATH || '').trim(),
    serviceAccountJson: (process.env.FIREBASE_SERVICE_ACCOUNT_JSON || '').trim(),
  },
};

function isSatusehatConfigured() {
  return (
    isConfiguredValue(env.satusehat.authUrl) &&
    isConfiguredValue(env.satusehat.baseUrl) &&
    isConfiguredValue(env.satusehat.clientId) &&
    isConfiguredValue(env.satusehat.clientSecret)
  );
}

function isFirebaseConfigured() {
  if (isConfiguredValue(env.firebase.serviceAccountJson)) {
    return true;
  }
  if (isConfiguredValue(env.firebase.serviceAccountPath)) {
    const fs = require('fs');
    const resolved = path.resolve(
      __dirname,
      '../..',
      env.firebase.serviceAccountPath
    );
    return fs.existsSync(resolved);
  }
  return Boolean((process.env.GOOGLE_APPLICATION_CREDENTIALS || '').trim());
}

module.exports = {
  env,
  isConfiguredValue,
  isSatusehatConfigured,
  isFirebaseConfigured,
};
