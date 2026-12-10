# Troubleshooting

Failure modes and fixes for the MovoX WhatsApp API Gateway on the free tier.

## Quick diagnostics

```bash
# Is the service up?
curl -sS -o /dev/null -w '%{http_code}\n' "$BASE_URL/"

# Does it reach Postgres? (empty list is valid)
curl -sS "$BASE_URL/instance/fetchInstances" -H "apikey: $API_KEY" | head -c 400; echo

# Is the instance connected?
curl -sS "$BASE_URL/instance/connectionState/$INSTANCE" -H "apikey: $API_KEY"; echo

# Are migrations still retrying / failing?
# Render Dashboard > service > Logs, search for "[movox] Database"
```

---

## Database connection failures

**Symptoms:** startup loops with `Database migration attempt N/10`, then exits;
`P1001: Can't reach database server`, `P1002`, `connection terminated`, `timeout expired`.

**Causes and fixes:**

| Cause | Fix |
| --- | --- |
| `DATABASE_CONNECTION_URI` missing or wrong | Set the exact Neon string in Render env; include `sslmode=require`. |
| Neon compute scaled to zero | The entrypoint retries 10×10 s. Wait, or run a query in the Neon console to wake it. |
| Password contains special characters (`@`, `/`, `#`, `:`) unescaped | URL-encode the password or use Neon's generated string unchanged. |
| Neon project over its 1 GB / 100 CU-hour free quota | Upgrade or create a new Neon project; storage quota blocks writes. |
| Pooled endpoint used without `pgbouncer=true` | Add `?sslmode=require&pgbouncer=true&connection_limit=1`, or use the direct endpoint. |
| Prisma migration conflict after a failed deploy | Re-run the deploy; `db:deploy` is idempotent. If stuck, inspect `_prisma_migrations` in Neon. |

Check credentials never appear in logs. The MovoX entrypoint deliberately removes the upstream
`echo "Database URL: ..."` line.

## Invalid API key

**Symptoms:** `401 Unauthorized` on every business endpoint.

- Use the exact `AUTHENTICATION_API_KEY` from Render **Environment**, not the sample value in
  upstream `.env.example`.
- Send it as a header: `-H "apikey: <key>"`. It is not `Authorization: Bearer`.
- After rotating the key, update any webhook receiver that validates against the old one.
- The health endpoint `/` is intentionally public; do not use it to test auth.

## Missing instance

**Symptoms:** `400`/`404` such as `The "x" instance does not exist`.

- List instances: `GET /instance/fetchInstances` with the global key.
- Create it first: `POST /instance/create`.
- Instance names are case-sensitive in paths.
- With `DEL_INSTANCE=false` an instance is retained after disconnect. Set `DEL_INSTANCE=true`
  only if you want automatic cleanup after 5 minutes (not recommended for testing).

## QR code expiration

**Symptoms:** scanning fails, connection stays `close`/`connecting`.

- Generate a fresh code: `GET /instance/connect/{instanceName}`.
- `QRCODE_LIMIT` caps generations per connect call; default 30.
- Scan quickly; QR codes expire within roughly a minute.
- If QR scanning repeatedly fails, recreate the instance with `"number": "<countrycode><digits>"`
  and use WhatsApp's **Link with phone number instead** 8-digit pairing flow.
- Never log or commit QR images/base64.

## WhatsApp disconnection

**Symptoms:** `connection.update` shows `close`; messages fail with socket errors.

- Check Baileys logs: set `LOG_BAILEYS=warn` temporarily.
- One active socket per session: keep `numInstances: 1`, and avoid running a second Evolution
  instance or local copy with the same number.
- Free-tier spin-down will close the socket. Wake the service and reconnect; expect to re-scan on
  the next deploy/restart because signal keys are ephemeral (see below).
- Persistent `stream errored out` / status stanza issues: v2.3.8 includes an upstream patch for
  Baileys status acknowledgements; ensure you are on `v2.3.8`, not an older image.

## Session persistence after restart (free tier)

Expected behaviour:

- `creds` (account identity) live in PostgreSQL and survive restarts.
- Pre-keys, sessions, and app-state keys go to Redis (`CACHE_REDIS_ENABLED=true`) or
  `/evolution/instances` on the container filesystem.
- The free plan has no persistent disk and no durable Redis, so those keys disappear on redeploy,
  restart, or sleep. **A new QR scan is usually required.**

If you need durable sessions:

1. Move the web service to a paid plan.
2. Attach a persistent disk at `/evolution/instances` and keep `numInstances: 1`, or
3. Enable a persistent Redis and set `CACHE_REDIS_SAVE_INSTANCES=true`.

Do not claim 24/7 connectivity while on the free plan.

## Rate limiting

- Evolution has no built-in per-key limiter. Apply limits at the edge: Cloudflare rate rules, a
  future Cloudflare Worker gateway, or a reverse proxy.
- Upstream outbound calls to WhatsApp can be throttled by Meta; reduce send concurrency and back
  off on failures.
- Your webhook sender may retry aggressively; return `2xx` promptly and dedupe.

## Render cold starts

**Symptoms:** first request after idle takes ~30–90 seconds; returns a loading page.

- Expected for free services. Subsequent requests are fast.
- Health checks do not guarantee 24/7 availability.
- Increase `maxShutdownDelaySeconds` if long-running work must finish on SIGTERM (default 30).
- For production, use a paid always-on plan.

## Database timeouts

**Symptoms:** intermittent `500`s, `P1013`/`P1001`, slow queries under load.

- Neon free compute scales to zero; the first query after idle incurs wake-up latency.
- Keep queries small; disable heavy history sync (`DATABASE_SAVE_DATA_HISTORIC=false`).
- Monitor Neon's CU-hour usage (100/project/month free).
- Upgrade Neon or use the pooled endpoint for many short-lived connections.

## Webhook delivery failures

**Symptoms:** no events at the receiver, or repeated deliveries.

- Confirm the receiver URL is HTTPS and publicly reachable.
- Check `WEBHOOK_GLOBAL_ENABLED` / per-instance `webhook.enabled`.
- Verify selected event switches are `true`.
- Inspect Evolution logs with `LOG_LEVEL=...,WEBHOOKS`.
- Receiver returning `400/401/403/404/422` stops retries (non-retryable). Other statuses/timeouts
  retry with backoff.
- Ensure the receiver acknowledges within `WEBHOOK_REQUEST_TIMEOUT_MS` (30 s here).
- Validate JWT: secret mismatch, clock skew, or algorithm confusion produces `401` and gives up.
- Watch for duplicates; implement idempotency (see [`WEBHOOK_GUIDE.md`](./WEBHOOK_GUIDE.md)).

## Service-initiated traffic suspension

Render may suspend a free web service that makes unusually high-volume outbound calls (WhatsApp
Web polling, media fetches). If suspended, move to a paid plan.

## Out-of-memory restarts

The free plan provides 512 MB. Media processing (sharp/ffmpeg) can spike memory. If the service
restarts during media sends, upgrade the plan or offload media to URLs/S3.

## Wrong public URL in payloads

Webhook `server_url` and media links derive from `SERVER_URL`. After adding the custom domain,
set `SERVER_URL=https://wa-api.heymovox.com` and redeploy.

## CORS errors

Browser requests are blocked unless the origin is in `CORS_ORIGIN`. Add exact origins
(comma-separated), not `*`, when credentials are enabled. Server-to-server clients are unaffected.

## Deploy fails at build

- Confirm the repository is accessible to Render.
- The base image is pinned (`evoapicloud/evolution-api:v2.3.8`), avoiding a stale `latest` cache.
- If Docker Hub pulls are slow, retry; Render caches public images.
- Check build pipeline minutes on the free plan.
