const express = require('express');
const cors = require('cors');
const { env } = require('./config/env');
const satusehatRoutes = require('./routes/satusehatRoutes');

const app = express();

app.use(
  cors({
    origin: env.corsOrigin === '*' ? '*' : env.corsOrigin.split(',').map((s) => s.trim()),
  })
);
app.use(express.json({ limit: '1mb' }));

app.get('/', (_req, res) => {
  res.json({
    success: true,
    message: 'STOMACHY SATUSEHAT Backend API',
    health: '/api/health',
  });
});

app.use('/api', satusehatRoutes);

app.use((_req, res) => {
  res.status(404).json({
    success: false,
    code: 'NOT_FOUND',
    message: 'Endpoint tidak ditemukan.',
  });
});

module.exports = app;
