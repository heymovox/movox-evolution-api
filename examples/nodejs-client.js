/**
 * MovoX WhatsApp Gateway - zero-dependency Node.js client example.
 *
 * Usage:
 *   BASE_URL=https://wa-api.heymovox.com API_KEY=... node nodejs-client.js send-text 919500000000 "Hello"
 */
const BASE_URL = process.env.BASE_URL || 'http://localhost:8080';
const API_KEY = process.env.API_KEY;
const INSTANCE = process.env.INSTANCE || 'movox-test';

if (!API_KEY) {
  console.error('Set API_KEY (and optionally BASE_URL / INSTANCE).');
  process.exit(1);
}

async function request(method, path, body) {
  const response = await fetch(`${BASE_URL}${path}`, {
    method,
    headers: { apikey: API_KEY, ...(body ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });

  const text = await response.text();
  let payload;
  try {
    payload = JSON.parse(text);
  } catch {
    payload = text;
  }

  if (!response.ok) {
    throw new Error(`${method} ${path} -> ${response.status}: ${text}`);
  }
  return payload;
}

const commands = {
  async 'create-instance'() {
    return request('POST', '/instance/create', {
      instanceName: INSTANCE,
      integration: 'WHATSAPP-BAILEYS',
      qrcode: true,
    });
  },
  async connect() {
    return request('GET', `/instance/connect/${INSTANCE}`);
  },
  async 'connection-state'() {
    return request('GET', `/instance/connectionState/${INSTANCE}`);
  },
  async 'fetch-instances'() {
    return request('GET', '/instance/fetchInstances');
  },
  async 'send-text'(number, text) {
    if (!number || !text) throw new Error('usage: send-text <number> <text>');
    return request('POST', `/message/sendText/${INSTANCE}`, { number, text });
  },
  async 'send-media-url'(number, mediaUrl, caption = '') {
    if (!number || !mediaUrl) throw new Error('usage: send-media-url <number> <url> [caption]');
    return request('POST', `/message/sendMedia/${INSTANCE}`, {
      number,
      media: mediaUrl,
      mediatype: 'image',
      caption,
    });
  },
  async logout() {
    return request('DELETE', `/instance/logout/${INSTANCE}`);
  },
  async restart() {
    return request('POST', `/instance/restart/${INSTANCE}`);
  },
  async 'delete-instance'() {
    return request('DELETE', `/instance/delete/${INSTANCE}`);
  },
};

const [command, ...args] = process.argv.slice(2);
const handler = commands[command];

if (!handler) {
  console.error(`Unknown command: ${command}`);
  console.error(`Available: ${Object.keys(commands).join(', ')}`);
  process.exit(1);
}

handler(...args)
  .then((result) => {
    console.log(JSON.stringify(result, null, 2));
  })
  .catch((error) => {
    console.error(error.message);
    process.exit(1);
  });
