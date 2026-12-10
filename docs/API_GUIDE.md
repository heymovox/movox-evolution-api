# API Guide

Endpoints and request schemas below were confirmed against **Evolution API v2.3.8**
(`src/api/routes/*`, `src/validate/*`). Preserve upstream compatibility: these are the native
endpoints, not reimplementations.

## Base URL and authentication

```
Base URL:  https://wa-api.heymovox.com
Header:    apikey: <AUTHENTICATION_API_KEY>
```

Every business endpoint requires the `apikey` header. Two exceptions:

| Endpoint | Auth | Reason |
| --- | --- | --- |
| `GET /` | none | Health/version probe used by Render |
| `POST /verify-creds` | `apikey` required but returns only config presence | Meta credentials check |

Instance-specific tokens are also accepted in place of the global key for requests scoped to that
instance. The global key always works.

Error responses use this shape:

```json
{
  "status": 401,
  "error": "Unauthorized",
  "response": { "message": ["..."] }
}
```

Common statuses: `400` bad request/validation, `401` missing or invalid key, `404` unknown route
or missing instance, `500` internal error.

## Endpoint summary

| Operation | Method | Path |
| --- | --- | --- |
| Create instance | `POST` | `/instance/create` |
| Connect / generate QR | `GET` | `/instance/connect/{instanceName}` |
| Connection state | `GET` | `/instance/connectionState/{instanceName}` |
| Fetch instances | `GET` | `/instance/fetchInstances` |
| Restart instance | `POST` | `/instance/restart/{instanceName}` |
| Logout | `DELETE` | `/instance/logout/{instanceName}` |
| Delete instance | `DELETE` | `/instance/delete/{instanceName}` |
| Send text | `POST` | `/message/sendText/{instanceName}` |
| Send media | `POST` | `/message/sendMedia/{instanceName}` |

---

## Instance lifecycle

### Create instance — `POST /instance/create`

Body fields (`instanceSchema`): `instanceName`, `integration`, `qrcode`, `number`, `token`,
`businessId`, plus optional settings (`rejectCall`, `alwaysOnline`, `readMessages`,
`syncFullHistory`, webhook fields).

`integration` enum values: `WHATSAPP-BAILEYS`, `WHATSAPP-BUSINESS`, `EVOLUTION`.

```bash
curl -X POST "$BASE_URL/instance/create" \
  -H "apikey: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "instanceName": "movox-test",
    "integration": "WHATSAPP-BAILEYS",
    "qrcode": true
  }'
```

Response (HTTP 201) includes the created `instance`, a generated `hash` (instance token), and
when `qrcode: true`, a `qrcode` object with `base64` and possibly `pairingCode`.

> Use `qrcode: true` on create, then call `/instance/connect/{name}` to refresh an expired code.

### Connect / QR — `GET /instance/connect/{instanceName}`

- If state is `open`, returns the current connection state.
- If `connecting`, returns the existing QR.
- If `close`, starts connection and returns a fresh QR after ~2 seconds.

```bash
curl "$BASE_URL/instance/connect/movox-test" -H "apikey: $API_KEY"
```

Render the `base64` image (`data:image/png;base64,...`) or use the `pairingCode` with WhatsApp's
**Link with phone number instead** flow.

### Connection state — `GET /instance/connectionState/{instanceName}`

```json
{ "instance": { "instanceName": "movox-test", "state": "open" } }
```

States: `open` (connected), `connecting`, `close`.

### Fetch instances — `GET /instance/fetchInstances`

With the global key, lists instances. With `AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES=false`, only
the global key can enumerate all instances; an instance token returns just that instance.

Optional filters: `?instanceName=`, `?instanceId=`, `?number=`.

### Restart — `POST /instance/restart/{instanceName}`

Restarts the Baileys socket while keeping the session data. Requires state other than `close`.
Useful after changing settings. Expect a brief disconnect.

### Logout — `DELETE /instance/logout/{instanceName}`

Disconnects the instance but keeps its database record and session data.

### Delete — `DELETE /instance/delete/{instanceName}`

Logs out (if connected), emits `instance.delete`, removes the instance and its session. This cannot
be undone; you will need to scan a new QR code.

---

## Messaging

### Send text — `POST /message/sendText/{instanceName}`

Required: `number`, `text`. Optional: `linkPreview`, `delay`, `quoted`, `mentioned`, `everyOne`.

```bash
curl -X POST "$BASE_URL/message/sendText/movox-test" \
  -H "apikey: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "number": "919500000000",
    "text": "Hello from MovoX WhatsApp Gateway"
  }'
```

Response (HTTP 201) contains the accepted message key/id:

```json
{
  "key": { "remoteJid": "919500000000@s.whatsapp.net", "fromMe": true, "id": "..." },
  "message": { "conversation": "Hello from MovoX WhatsApp Gateway" },
  "status": "PENDING"
}
```

The recipient must have consented to receive the message.

### Send media — `POST /message/sendMedia/{instanceName}`

Two supported forms.

**1. URL or base64 (JSON):** required `number`, `mediatype`; provide `media` (URL or base64 data).
For `document` sent as base64, `fileName` is required.

```bash
curl -X POST "$BASE_URL/message/sendMedia/movox-test" \
  -H "apikey: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "number": "919500000000",
    "mediatype": "image",
    "media": "https://example.com/image.png",
    "caption": "MovoX test image"
  }'
```

**2. Multipart upload:** `file` field plus `number`, `mediatype`, optional `caption`/`fileName`.

```bash
curl -X POST "$BASE_URL/message/sendMedia/movox-test" \
  -H "apikey: $API_KEY" \
  -F "number=919500000000" \
  -F "mediatype=image" \
  -F "caption=MovoX test image" \
  -F "file=@./assets/sample.png"
```

`mediatype` enum: `image`, `document`, `video`, `audio`.

> Note: the JSON field is `media`, not `mediaUrl`. The base64 payload can be large; the server
> accepts bodies up to 136 MB.

---

## Rate limits and validation

- Request bodies are validated with JSON Schema; invalid bodies return `400` with an array of
  messages under `response.message`.
- There is no built-in per-key rate limiter in Evolution. Apply rate limiting at a gateway layer
  (Cloudflare, a reverse proxy, or a future Cloudflare Worker) before enabling public traffic.
- Keep `CORS_ORIGIN` restricted to your dashboard origins.

## Version and health

```bash
curl "$BASE_URL/"
# {"status":200,"message":"Welcome to the Evolution API, it is working!","version":"2.3.8", ...}
```

Use `version` in your deployment report to confirm the pinned release.

## Client examples

- Shell scripts: [`examples/`](../examples)
- Zero-dependency Node client: [`examples/nodejs-client.js`](../examples/nodejs-client.js)

```bash
export BASE_URL=https://wa-api.heymovox.com
export API_KEY=...
export INSTANCE=movox-test

node examples/nodejs-client.js create-instance
node examples/nodejs-client.js connect
node examples/nodejs-client.js connection-state
node examples/nodejs-client.js send-text 919500000000 "Hello from MovoX"
```
