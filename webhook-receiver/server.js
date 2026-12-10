/**
 * MovoX WhatsApp Gateway - sample webhook receiver
 *
 * Responsibilities:
 *   - Authenticate Evolution webhooks (HS256 JWT preferred, apikey fallback).
 *   - Suppress duplicate deliveries so upstream retries are idempotent.
 *   - Log event metadata only (never message text, media, or credentials).
 *   - Apply basic rate limiting.
 *   - Return HTTP 200 immediately so Evolution stops retrying.
 *
 * See docs/WEBHOOK_GUIDE.md for wiring this to an Evolution instance.
 */
const express = require('express');
const jwt = require('jsonwebtoken');

const app = express();

const PORT = Number(process.env.PORT || 3000);
const JWT_SECRET = process.env.WEBHOOK_JWT_SECRET || '';
const API_KEY = process.env.WEBHOOK_API_KEY || '';
const AUTH_DISABLED = process.env.WEBHOOK_AUTH_DISABLED === 'true';
const DEDUPE_TTL_MS = Number(process.env.DEDUPE_TTL_MS || 15 * 60 * 1000);
const MAX_BODY_BYTES = process.env.MAX_BODY_BYTES || '5mb';

if (!AUTH_DISABLED && !JWT_SECRET && !API_KEY) {
  console.warn(
    '[webhook] WARNING: no WEBHOOK_JWT_SECRET or WEBHOOK_API_KEY is set. ' +
      'Set one of them, or explicitly set WEBHOOK_AUTH_DISABLED=true for local testing only.',
  );
}

/* ------------------------------------------------------------------ */
/* Duplicate suppression                                               */
/* ------------------------------------------------------------------ */
const seenEvents = new Map();

function pruneSeen(now) {
  for (const [key, expiry] of seenEvents) {
    if (expiry <= now) seenEvents.delete(key);
  }
}

function eventKey(body) {
  const data = body?.data || {};
  const id =
    data?.key?.id ||
    data?.id ||
    data?.messageId ||
    data?.msgId ||
    body?.message_id;

  if (id) return `${body.event}:${id}`;
  // Fall back to a stable fingerprint; date_time makes this best-effort only.
  return `${body.event}:${body.instance}:${body.date_time}`;
}

function isDuplicate(key) {
  const now = Date.now();
  pruneSeen(now);
  if (seenEvents.has(key)) return true;
  seenEvents.set(key, now + DEDUPE_TTL_MS);
  return false;
}

/* ------------------------------------------------------------------ */
/* Basic fixed-window rate limiter                                     */
/* ------------------------------------------------------------------ */
const buckets = new Map();
const RATE_LIMIT = Number(process.env.RATE_LIMIT_PER_MINUTE || 120);

function rateLimit(req, res, next) {
  const now = Date.now();
  const windowStart = Math.floor(now / 60000);
  const bucketKey = `${req.ip}:${windowStart}`;
  const current = (buckets.get(bucketKey) || 0) + 1;
  buckets.set(bucketKey, current);

  // Prune old windows occasionally.
  if (buckets.size > 5000) {
    for (const key of buckets.keys()) {
      if (Number(key.split(':')[1]) < windowStart - 5) buckets.delete(key);
    }
  }

  if (current > RATE_LIMIT) {
    return res.status(429).json({ ok: false, error: 'rate_limited' });
  }
  next();
}

/* ------------------------------------------------------------------ */
/* Authentication                                                     */
/* ------------------------------------------------------------------ */
function authenticate(req, res, next) {
  if (AUTH_DISABLED) {
    req.authMode = 'disabled';
    return next();
  }

  const authorization = req.get('authorization') || '';
  if (JWT_SECRET && authorization.startsWith('Bearer ')) {
    try {
      const payload = jwt.verify(authorization.slice(7), JWT_SECRET, {
        algorithms: ['HS256'],
      });
      req.authMode = 'jwt';
      req.jwtPayload = payload;
      return next();
    } catch (error) {
      return res.status(401).json({ ok: false, error: 'invalid_jwt' });
    }
  }

  if (API_KEY && req.body && req.body.apikey === API_KEY) {
    req.authMode = 'apikey';
    return next();
  }

  return res.status(401).json({ ok: false, error: 'unauthorized' });
}

/* ------------------------------------------------------------------ */
/* Safe logging: never include message bodies or secrets               */
/* ------------------------------------------------------------------ */
function summarize(body) {
  const data = body?.data || {};
  const summary = {
    event: body?.event,
    instance: body?.instance,
    date_time: body?.date_time,
  };

  if (data?.key?.id) summary.message_id = data.key.id;
  if (data?.key?.remoteJid) summary.remote_jid = data.key.remoteJid;
  if (data?.pushName) summary.push_name = data.pushName;
  if (data?.messageType) summary.message_type = data.messageType;
  if (data?.status) summary.status = data.status;
  if (body?.event === 'connection.update' && data?.state) summary.connection_state = data.state;
  if (body?.event === 'qrcode.updated') summary.qrcode = 'present (not logged)';

  return summary;
}

function handleEvent(body) {
  // Extend this switch with your own business logic.
  switch (body.event) {
    case 'messages.upsert':
      return { direction: 'incoming' };
    case 'sendMessage':
    case 'sendMessage.update':
      return { direction: 'outgoing' };
    case 'connection.update':
      return { connection_state: body?.data?.state };
    default:
      return {};
  }
}

/* ------------------------------------------------------------------ */
/* Routes                                                              */
/* ------------------------------------------------------------------ */
app.use(express.json({ limit: MAX_BODY_BYTES }));

app.get('/health', (_req, res) => {
  res.json({ ok: true, service: 'movox-webhook-receiver' });
});

app.post('/webhook', rateLimit, authenticate, (req, res) => {
  const body = req.body || {};
  const event = body.event || 'unknown';

  const key = eventKey(body);
  if (isDuplicate(key)) {
    console.log('[webhook] duplicate suppressed', { event, instance: body.instance });
    return res.json({ ok: true, duplicate: true, event });
  }

  const context = handleEvent(body);

  // Deliberately log metadata only. Do NOT log body.data.message.
  console.log('[webhook] accepted', {
    ...summarize(body),
    ...context,
    auth: req.authMode,
  });

  // ACK immediately. Expensive work belongs in a queue/worker.
  res.json({ ok: true, event });
});

app.use((err, _req, res, _next) => {
  if (err?.type === 'entity.too.large') {
    return res.status(413).json({ ok: false, error: 'payload_too_large' });
  }
  console.error('[webhook] request error', { name: err?.name, message: err?.message });
  res.status(400).json({ ok: false, error: 'bad_request' });
});

const server = app.listen(PORT, () => {
  console.log(`[webhook] listening on http://0.0.0.0:${PORT}/webhook`);
});

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    console.log(`[webhook] ${signal} received, shutting down`);
    server.close(() => process.exit(0));
  });
}
