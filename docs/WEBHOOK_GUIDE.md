# Webhook Guide

Evolution API delivers events over HTTP POST webhooks. This guide covers enabling them, the
payload contract, validation, retries, and the bundled receiver.

## Delivery contract

Each delivery is a `POST` with a JSON body:

```json
{
  "event": "messages.upsert",
  "instance": "movox-test",
  "data": { "...": "event-specific" },
  "destination": "https://receiver.example.com/webhook",
  "date_time": "2026-12-10T12:00:00.000Z",
  "sender": "...",
  "server_url": "https://wa-api.heymovox.com",
  "apikey": "<global-or-instance-key>"
}
```

| Field | Meaning |
| --- | --- |
| `event` | Dotted event name, e.g. `messages.upsert` |
| `instance` | Instance name |
| `data` | Event payload (never log message content) |
| `destination` | URL that received the event |
| `date_time` | Timestamp |
| `apikey` | Key used for the instance. Treat as secret; never log it |

Treat `apikey` in the body as sensitive. It is included so receivers can identify the instance,
not so it can be printed.

## Enabling webhooks

### Per instance (recommended)

```bash
curl -X POST "$BASE_URL/webhook/set/movox-test" \
  -H "apikey: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "webhook": {
      "enabled": true,
      "url": "https://receiver.example.com/webhook",
      "byEvents": false,
      "base64": false,
      "headers": { "jwt_key": "a-long-random-secret" },
      "events": [
        "MESSAGES_UPSERT",
        "MESSAGES_UPDATE",
        "SEND_MESSAGE",
        "SEND_MESSAGE_UPDATE",
        "CONNECTION_UPDATE",
        "QRCODE_UPDATED"
      ]
    }
  }'
```

With `headers.jwt_key` set, Evolution signs each delivery using **HS256** and sends it as
`Authorization: Bearer <token>`. The token expires after 10 minutes.

Read the config back:

```bash
curl "$BASE_URL/webhook/find/movox-test" -H "apikey: $API_KEY"
```

If `events` is empty and `enabled` is true, all events are subscribed.

### Globally (environment variables)

Set in Render:

| Variable | Value |
| --- | --- |
| `WEBHOOK_GLOBAL_ENABLED` | `true` |
| `WEBHOOK_GLOBAL_URL` | `https://receiver.example.com/webhook` |
| `WEBHOOK_GLOBAL_WEBHOOK_BY_EVENTS` | `false` (or `true` to append `/<event>`) |
| individual `WEBHOOK_EVENTS_*` | `true` for the events you want |

Global delivery uses the same retry policy and does not include custom instance headers.

## Event catalog

Event names below are the dotted values in `event`; switches use the upper-snake form.

| `event` | Switch | Typical use |
| --- | --- | --- |
| `application.startup` | `WEBHOOK_EVENTS_APPLICATION_STARTUP` | Service started |
| `qrcode.updated` | `_QRCODE_UPDATED` | New pairing QR available |
| `connection.update` | `_CONNECTION_UPDATE` | State changed (`open`/`close`) |
| `messages.upsert` | `_MESSAGES_UPSERT` | Incoming (and sometimes outgoing) message |
| `messages.set` | `_MESSAGES_SET` | History sync batch |
| `messages.update` | `_MESSAGES_UPDATE` | Message status/receipt update |
| `send.message` | `_SEND_MESSAGE` | Outgoing message accepted |
| `send.message.update` | `_SEND_MESSAGE_UPDATE` | Outgoing status change |
| `messages.edited` / `messages.delete` | `_MESSAGES_EDITED` / `_MESSAGES_DELETE` | Edits/deletes |
| `contacts.upsert` / `contacts.update` / `contacts.set` | `_CONTACTS_*` | Contact changes |
| `chats.*` | `_CHATS_*` | Chat list/sync changes |
| `groups.*` / `group-participants.update` | `_GROUPS_*`, `_GROUP_PARTICIPANTS_UPDATE` | Group metadata |
| `presence.update` | `_PRESENCE_UPDATE` | Presence changes |
| `call` | `_CALL` | Call events |
| `labels.edit` / `labels.association` | `_LABELS_*` | WhatsApp labels |
| `remove.instance` / `logout.instance` | `_REMOVE_INSTANCE` / `_LOGOUT_INSTANCE` | Instance removal |
| `creds.update` | not webhook-exposed by default | Credential rotation |

## Retries and idempotency

Evolution retries failed deliveries (configurable):

| Variable | Default here | Effect |
| --- | --- | --- |
| `WEBHOOK_RETRY_MAX_ATTEMPTS` | 10 | Total attempts |
| `WEBHOOK_RETRY_INITIAL_DELAY_SECONDS` | 5 | First delay |
| `WEBHOOK_RETRY_USE_EXPONENTIAL_BACKOFF` | true | Doubles the delay |
| `WEBHOOK_RETRY_MAX_DELAY_SECONDS` | 300 | Delay cap |
| `WEBHOOK_RETRY_JITTER_FACTOR` | 0.2 | Random jitter |
| `WEBHOOK_RETRY_NON_RETRYABLE_STATUS_CODES` | 400,401,403,404,422 | Stop on these responses |
| `WEBHOOK_REQUEST_TIMEOUT_MS` | 30000 | Per-attempt timeout |

Your receiver must be **idempotent**: the same event may arrive more than once because of retries
or duplicate emissions. Use a unique id from the payload
(`data.key.id`, `data.id`, `messageId`) plus the event name as a dedupe key, with a TTL window at
least as long as the maximum retry span (≥ ~10 minutes).

Return `2xx` quickly. Slow handlers cause timeouts and repeat deliveries. Move heavy work to a queue.

## Receiver requirements

The bundled sample ([`webhook-receiver/`](../webhook-receiver)) implements:

- **Authentication:** HS256 JWT validation (preferred) or `apikey` fallback. Set
  `WEBHOOK_JWT_SECRET` to the same value as the instance's `jwt_key` header.
- **Deduplication:** in-memory TTL map keyed by event + message id.
- **Redaction:** logs only metadata (event, instance, remote Jid, message type/status). Never logs
  message text, media, QR codes, or `apikey`.
- **Rate limiting:** per-IP fixed-window limiter.
- **Large payload rejection.**

Run it locally:

```bash
cd webhook-receiver
npm install
cp .env.example .env   # set WEBHOOK_JWT_SECRET
npm start              # http://localhost:3000/webhook
```

For production, deploy it behind HTTPS (Render, Cloudflare Tunnel, etc.) and make the dedupe store
shared across instances (e.g. Redis or Postgres) if you scale horizontally.

## Sample payloads

Incoming message (`messages.upsert`), abbreviated:

```json
{
  "event": "messages.upsert",
  "instance": "movox-test",
  "data": {
    "key": {
      "remoteJid": "919500000000@s.whatsapp.net",
      "fromMe": false,
      "id": "3EB0..."
    },
    "pushName": "Test Recipient",
    "messageType": "conversation",
    "message": { "conversation": "Hello MovoX" },
    "messageTimestamp": 1765000000,
    "source": "unknown"
  },
  "date_time": "2026-12-10T12:00:00.000Z",
  "server_url": "https://wa-api.heymovox.com"
}
```

Outgoing message (`send.message`), abbreviated:

```json
{
  "event": "send.message",
  "instance": "movox-test",
  "data": {
    "key": { "remoteJid": "919500000000@s.whatsapp.net", "fromMe": true, "id": "3EB0..." },
    "message": { "conversation": "Hello from MovoX WhatsApp Gateway" },
    "status": "PENDING"
  }
}
```

Connection state (`connection.update`):

```json
{
  "event": "connection.update",
  "instance": "movox-test",
  "data": { "state": "open", "instance": "movox-test" }
}
```

QR code (`qrcode.updated`): `data.qrcode.base64` contains the image. Do not store or publish it;
treat it as a session credential.

## Security checklist for receivers

- [ ] HTTPS-only endpoint.
- [ ] Validate JWT or otherwise authenticate every request.
- [ ] Reject unknown events; fail closed.
- [ ] Idempotency/dedupe before processing.
- [ ] Never log message bodies, media URLs, QR codes, or `apikey`.
- [ ] Return `2xx` fast; enqueue work asynchronously.
- [ ] Rate limit by IP/key.
- [ ] Alert on repeated auth failures or delivery errors.
