# MovoX Webhook Receiver (sample)

A minimal, security-conscious Evolution API webhook receiver.

## Run locally

```bash
cd webhook-receiver
npm install
cp .env.example .env      # then edit
npm start
```

The receiver listens on `POST /webhook` and exposes `GET /health`.

## Wire it to Evolution

Per-instance webhook (recommended while testing):

```bash
curl -X POST "$BASE_URL/webhook/set/movox-test" \
  -H "apikey: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "webhook": {
      "enabled": true,
      "url": "https://your-receiver.example.com/webhook",
      "byEvents": false,
      "base64": false,
      "events": ["MESSAGES_UPSERT", "SEND_MESSAGE", "CONNECTION_UPDATE", "QRCODE_UPDATED"],
      "headers": { "jwt_key": "the same value as WEBHOOK_JWT_SECRET" }
    }
  }'
```

With `headers.jwt_key` set, Evolution signs each delivery with HS256 and sends it
as `Authorization: Bearer <token>`. This is the strongest validation option.

If you cannot use JWT, set `WEBHOOK_API_KEY` to the global
`AUTHENTICATION_API_KEY`; the receiver then compares the `apikey` field in the
payload. Treat this as weaker validation.

## Security properties

- JWT or apikey authentication (auth can be disabled only for local testing).
- Duplicate suppression with a configurable TTL, matching Evolution's retry
  behaviour (exponential backoff, up to 10 attempts by default).
- Metadata-only logging: message text, media, and QR codes are never written to
  logs.
- Per-IP fixed-window rate limiting.
- Large payload rejection.

See [`../docs/WEBHOOK_GUIDE.md`](../docs/WEBHOOK_GUIDE.md) for event reference
and production considerations.
