const os = require('os');
const app = require('./src/app');
const { env, isSatusehatConfigured, isFirebaseConfigured } = require('./src/config/env');

function getLanIpv4Addresses() {
  const addresses = [];
  const interfaces = os.networkInterfaces();
  for (const entries of Object.values(interfaces)) {
    for (const entry of entries || []) {
      if (entry.family === 'IPv4' && !entry.internal) {
        addresses.push(entry.address);
      }
    }
  }
  return addresses;
}

app.listen(env.port, env.host, () => {
  console.log(`[STOMACHY-SATUSEHAT] Listen pada ${env.host}:${env.port}`);
  console.log(`[STOMACHY-SATUSEHAT] Local URL : http://localhost:${env.port}`);
  for (const ip of getLanIpv4Addresses()) {
    console.log(`[STOMACHY-SATUSEHAT] LAN URL   : http://${ip}:${env.port}`);
  }
  console.log(`[STOMACHY-SATUSEHAT] Environment SATUSEHAT : ${env.satusehat.env}`);
  console.log(`[STOMACHY-SATUSEHAT] SATUSEHAT configured  : ${isSatusehatConfigured()}`);
  console.log(`[STOMACHY-SATUSEHAT] Firebase configured   : ${isFirebaseConfigured()}`);
});
