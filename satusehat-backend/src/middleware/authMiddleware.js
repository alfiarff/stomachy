const { verifyFirebaseIdToken, FirebaseConfigError } = require('../config/firebase');

async function requireFirebaseAuth(req, res, next) {
  try {
    const authHeader = req.headers.authorization || '';
    if (!authHeader.startsWith('Bearer ')) {
      return res.status(401).json({
        success: false,
        code: 'MISSING_AUTH_TOKEN',
        message: 'Header Authorization: Bearer <Firebase_ID_Token> wajib disertakan.',
      });
    }

    const token = authHeader.slice('Bearer '.length).trim();
    if (!token) {
      return res.status(401).json({
        success: false,
        code: 'EMPTY_AUTH_TOKEN',
        message: 'Firebase ID token tidak boleh kosong.',
      });
    }

    const decoded = await verifyFirebaseIdToken(token);
    req.user = {
      uid: decoded.uid,
      email: decoded.email || null,
      name: decoded.name || null,
    };

    return next();
  } catch (err) {
    if (err instanceof FirebaseConfigError) {
      return res.status(err.statusCode).json({
        success: false,
        code: err.code,
        message: err.message,
      });
    }

    return res.status(401).json({
      success: false,
      code: 'INVALID_AUTH_TOKEN',
      message: 'Token Firebase tidak valid atau sudah kedaluwarsa.',
    });
  }
}

module.exports = {
  requireFirebaseAuth,
};
