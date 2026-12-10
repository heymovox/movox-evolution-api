# Testing Checklist

Complete test plan for the MovoX WhatsApp API Gateway. Run items in order. Record pass/fail and
observed output in the deployment report.

Variables used below:

```bash
export BASE_URL=https://wa-api.heymovox.com     # or your onrender.com URL during setup
export API_KEY=<AUTHENTICATION_API_KEY>
export INSTANCE=movox-test
export NUMBER=919500000000                        # consented dedicated test recipient
```

> Use a dedicated test number, not a primary personal WhatsApp account. Only message recipients
> who have opted in.

---

## 1. Application startup

**Goal:** container boots, migrations run, server listens.

In Render **Logs**, expect:

```
[movox] Database migration attempt 1/10
[movox] Database schema is ready.
[movox] Starting Evolution API on port 10000 ...
HTTP - ON: 10000
```

**Check (liveness probe used by Render):**

```bash
curl -fsS "$BASE_URL/metrics" | head -n 1
# evolution_environment_info{version="2.3.8",clientName="movox_wa_gateway",...} 1
```

Also check the version/info endpoint:

```bash
curl -fsS --max-time 30 "$BASE_URL/" | jq .
```

Expected: HTTP 200 with `"version": "2.3.8"` (may be slow if outbound access to
`web.whatsapp.com` is restricted).

- [ ] Migration attempts succeeded.
- [ ] Server logs show the listener on the correct port.
- [ ] No credential value appears in logs.

## 2. Health endpoint

```bash
curl -sS -o /dev/null -w '%{http_code}\n' "$BASE_URL/metrics"
# 200
```

The metrics payload includes `evolution_environment_info{version="2.3.8",clientName="movox_wa_gateway"}`.

> Why not `/`? Upstream's `GET /` fetches `https://web.whatsapp.com/sw.js` on every request with
> no timeout, so it can hang when egress is restricted. `/metrics` is synchronous and is the
> configured `healthCheckPath`.

- [ ] `/metrics` returns 200.
- [ ] Version/client name are present.

## 3. PostgreSQL connectivity

```bash
curl -fsS "$BASE_URL/instance/fetchInstances" -H "apikey: $API_KEY" | jq .
```

Expected: HTTP 200 and a JSON array/object (empty list is fine). A `500`/timeout indicates database
problems.

Also confirm in Neon console that tables exist (`Instance`, `Session`, `Message`, etc.) after
startup.

- [ ] API can read from Postgres.
- [ ] Prisma migrations created tables.

## 4. API key authentication

Missing key must be rejected:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' "$BASE_URL/instance/fetchInstances"
# 401
```

Wrong key:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' \
  "$BASE_URL/instance/fetchInstances" -H "apikey: definitely-wrong"
# 401
```

Correct key returns `200`.

- [ ] No key → 401.
- [ ] Bad key → 401.
- [ ] Good key → 200.

## 5. Instance creation

```bash
curl -X POST "$BASE_URL/instance/create" \
  -H "apikey: $API_KEY" -H "Content-Type: application/json" \
  -d "{\"instanceName\":\"$INSTANCE\",\"integration\":\"WHATSAPP-BAILEYS\",\"qrcode\":true}" \
  | jq .
```

Expected: HTTP 201; body has `instance.instanceName == movox-test` and a generated token/hash.

- [ ] 201 returned.
- [ ] Instance name matches.
- [ ] Token generated.

## 6. QR code generation

```bash
curl -fsS "$BASE_URL/instance/connect/$INSTANCE" -H "apikey: $API_KEY" | jq '.qrcode.base64'
```

Expected: non-empty base64 string (or `pairingCode`). Save/print and scan within the expiry window.

- [ ] QR/base64 present.
- [ ] Refresh call `/instance/connect/$INSTANCE` works if expired.

## 7. WhatsApp connection

Scan the QR with the dedicated number's phone (**Linked devices**). Then verify:

```bash
curl -fsS "$BASE_URL/instance/connectionState/$INSTANCE" -H "apikey: $API_KEY" | jq .
# { "instance": { "instanceName": "movox-test", "state": "open" } }
```

- [ ] State reaches `open`.
- [ ] Phone shows the device as linked.

## 8. Connection state

Repeat `connectionState` after a restart or logout to observe transitions:

| Action | Expected state |
| --- | --- |
| After connect + scan | `open` |
| During reconnect | `connecting` |
| After logout | `close` |

- [ ] States match expectations.

## 9. Text message sending

```bash
curl -X POST "$BASE_URL/message/sendText/$INSTANCE" \
  -H "apikey: $API_KEY" -H "Content-Type: application/json" \
  -d "{\"number\":\"$NUMBER\",\"text\":\"Hello from MovoX WhatsApp Gateway\"}" \
  | jq .
```

Expected: HTTP 201 with `key.remoteJid`, `key.id`, `status`.

- [ ] 201 returned.
- [ ] Recipient receives the message on the test phone.
- [ ] Message id is stable for later status checks.

## 10. Incoming message webhook

With a receiver configured ([`WEBHOOK_GUIDE.md`](./WEBHOOK_GUIDE.md)):

1. Send a message **to** the connected test number from another phone.
2. Expect an `messages.upsert` delivery at the receiver.

Receiver log (metadata only):

```
[webhook] accepted {"event":"messages.upsert","instance":"movox-test","message_id":"...","direction":"incoming"}
```

- [ ] Event delivered.
- [ ] JWT/auth validated.
- [ ] Duplicate suppression works on repeated retries.

## 11. Outgoing message webhook

Send a text via the API (step 9) and expect `send.message` then `send.message.update` events.

- [ ] `send.message` received.
- [ ] Status update received.
- [ ] Receiver does not log message content.

## 12. Error handling

| Scenario | Command | Expected |
| --- | --- | --- |
| Missing instance | `GET /instance/connectionState/nope` | 4xx with clear message |
| Invalid body | `POST /message/sendText/$INSTANCE` with `{}` | 400 validation errors |
| Unknown route | `GET /nope` | 404 JSON |
| DB down | stop Neon compute / bad URI | startup retries, then crash/restart |

- [ ] Errors return JSON, not stack traces.
- [ ] Logs contain no secrets.

## 13. Restart behaviour

```bash
curl -X POST "$BASE_URL/instance/restart/$INSTANCE" -H "apikey: $API_KEY" | jq .
```

Expect HTTP 200 and reconnection to `open` within seconds.

Then trigger a Render redeploy (push an empty commit or use **Manual Deploy**) and observe:
Baileys disconnects, container rebuilds, app reconnects using stored session data.

- [ ] Instance restart returns 200 and state returns to `open`.
- [ ] Redeploy completes and service becomes healthy again.
- [ ] Note whether the number stayed paired or required a new QR (expected: see item 14).

## 14. Session persistence limitations

On the free tier there is **no persistent disk and Redis is disabled**. Non-credential Baileys keys
live on the ephemeral filesystem.

Test: connect, then redeploy or wait for the service to sleep. Observe:

- [ ] Service comes back.
- [ ] A new QR scan was (or was not) required. On the free tier this is expected to be **required**.
- [ ] Document the observed behaviour honestly; do not claim persistence.

## 15. Render sleep and wake behaviour

1. Leave the free service idle for > 15 minutes.
2. Request `$BASE_URL/` and time it (~1 minute cold start).
3. Check Render logs for the spin-up.

- [ ] First request wakes the service.
- [ ] Subsequent requests respond quickly.
- [ ] Note that a sleeping gateway cannot receive webhooks or maintain a WhatsApp socket.

---

## Regression script (happy path)

```bash
set -euo pipefail
: "${BASE_URL:?}" "${API_KEY:?}" "${INSTANCE:?}" "${NUMBER:?}"

echo '== health =='
curl -fsS "$BASE_URL/metrics" | head -n 1

echo '== auth enforcement =='
test "$(curl -sS -o /dev/null -w '%{http_code}' "$BASE_URL/instance/fetchInstances")" = "401"

echo '== create instance =='
curl -fsS -X POST "$BASE_URL/instance/create" \
  -H "apikey: $API_KEY" -H "Content-Type: application/json" \
  -d "{\"instanceName\":\"$INSTANCE\",\"integration\":\"WHATSAPP-BAILEYS\",\"qrcode\":true}" \
  | jq -c '{instance}'

echo '== connect =='
curl -fsS "$BASE_URL/instance/connect/$INSTANCE" -H "apikey: $API_KEY" | jq -c '{state:(.instance.state // "qr"), qr: (.qrcode.base64 != null)}'

echo '== state =='
curl -fsS "$BASE_URL/instance/connectionState/$INSTANCE" -H "apikey: $API_KEY" | jq -c .

echo '== send text =='
curl -fsS -X POST "$BASE_URL/message/sendText/$INSTANCE" \
  -H "apikey: $API_KEY" -H "Content-Type: application/json" \
  -d "{\"number\":\"$NUMBER\",\"text\":\"Hello from MovoX WhatsApp Gateway\"}" \
  | jq -c '{key,status}'
```

The send step requires the instance to be `open` first.

## Sign-off

| Item | Pass/Fail | Evidence |
| --- | --- | --- |
| 1 Startup | | |
| 2 Health | | |
| 3 Database | | |
| 4 Auth | | |
| 5 Create instance | | |
| 6 QR | | |
| 7 Connection | | |
| 8 State | | |
| 9 Send text | | |
| 10 Incoming webhook | | |
| 11 Outgoing webhook | | |
| 12 Error handling | | |
| 13 Restart | | |
| 14 Session limits | | |
| 15 Sleep/wake | | |
