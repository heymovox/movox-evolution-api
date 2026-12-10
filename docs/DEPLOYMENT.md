# Deployment Guide

Step-by-step deployment of the MovoX WhatsApp API Gateway on Render with a Neon PostgreSQL
database and a Cloudflare-managed hostname.

**Target state:** one Evolution API v2.3.8 Docker service on the Render Free plan, external Neon
free-tier Postgres, custom domain `wa-api.heymovox.com`.

> This configuration is for **development and testing**. It does not provide reliable 24/7
> WhatsApp connectivity. Read [Free-tier limitations](#free-tier-limitations) before proceeding.

---

## 0. Prerequisites and authorization

You need:

| Requirement | Why |
| --- | --- |
| GitHub account | hosts this repository |
| Render account | runs the web service |
| Neon account | provides PostgreSQL |
| Cloudflare account managing `heymovox.com` | DNS + SSL |
| Dedicated WhatsApp number + phone | scan the QR code |

If you do not have credentials for Render, Neon, or Cloudflare, this guide pauses at the relevant
step. Do not embed tokens in files or chat messages; paste secrets only into the provider's own
dashboard.

Required local tools: `git`, `curl`, `jq`. Optional: Node.js 20+ for the webhook receiver.

---

## 1. Create the Neon PostgreSQL database

1. Sign in at <https://console.neon.tech/> and create an organization/project (Free plan).
2. Choose a region close to your Render region. This deployment uses **Singapore** to match the
   Neon database (`ap-southeast-1`).
3. Create a database, e.g. `movox_gateway`.
4. From the **Connection Details** panel copy the connection string. Two forms are available:

   **Direct connection (recommended for this test):**

   ```
   postgresql://<user>:<password>@<endpoint>.neon.tech/movox_gateway?sslmode=require
   ```

   **Pooled connection (better if you later scale horizontally):**

   ```
   postgresql://<user>:<password>@<pooler-endpoint>.neon.tech/movox_gateway?sslmode=require&pgbouncer=true&connection_limit=1
   ```

5. Keep the direct string for now. Neon requires TLS; `sslmode=require` is mandatory.

### Neon free-tier limits

| Limit | Value |
| --- | --- |
| Postgres storage | 1 GB per project |
| Compute | 100 CU-hours per project per month |
| Scale-to-zero | after 5 minutes idle (cannot be disabled on Free) |
| Egress | 5 GB per project per month |
| Manual snapshots | 1 |

Backups: the Free plan has no automated backups and a 6-hour history window. Use manual snapshots
for critical moments. Data written by Evolution (instances, contacts, chats, sessions' `creds`)
lives here; **Baileys signal keys do not** (see below).

---

## 2. Publish this repository to GitHub

If starting from a clone:

```bash
git init -b main
git add .
git commit -m "feat: MovoX WhatsApp API Gateway - Evolution API 2.3.8 on Render"
gh repo create heymovox/movox-evolution-api --source=. --public --push
```

Or create the repository in the GitHub UI and push normally. Verify that `.env` is **not** present
in the commit (`.gitignore` excludes it).

---

## 3. Deploy to Render

### Option A — Blueprint (recommended)

1. In the Render Dashboard choose **New > Blueprint**.
2. Select the `heymovox/movox-evolution-api` repository and branch `main`.
3. Render parses `render.yaml` and creates:
   - a Docker web service named `movox-whatsapp-gateway`,
   - one generated secret `AUTHENTICATION_API_KEY`.
4. Before applying, set **`DATABASE_CONNECTION_URI`** to your Neon string from step 1. The
   Blueprint marks it `sync: false`, so Render prompts for it on first apply.
5. Apply the Blueprint.

### Option B — Manual web service

1. **New > Web Service >** select the repository.
2. Set **Language = Docker**, **Plan = Free**, **Region = Singapore** (matches the Neon region).
3. Set **Health Check Path = `/metrics`** (synchronous; see the health check note below).
4. Add the environment variables listed in [`ENVIRONMENT.md`](./ENVIRONMENT.md), at minimum:

   | Key | Value |
   | --- | --- |
   | `PORT` | `10000` |
   | `SERVER_PORT` | `10000` |
   | `SERVER_TYPE` | `http` |
   | `SERVER_URL` | `https://wa-api.heymovox.com` |
   | `SERVER_DISABLE_MANAGER` | `true` |
   | `DATABASE_PROVIDER` | `postgresql` |
   | `DATABASE_CONNECTION_URI` | Neon string with `sslmode=require` (add `pgbouncer=true&connection_limit=1` when using the pooled endpoint) |
   | `DATABASE_CONNECTION_CLIENT_NAME` | `movox_wa_gateway` |
   | `CACHE_REDIS_ENABLED` | `false` |
   | `CACHE_LOCAL_ENABLED` | `true` |
   | `CACHE_LOCAL_TTL` | `600` |
   | `AUTHENTICATION_API_KEY` | strong random value (`openssl rand -base64 32`) |
   | `AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES` | `false` |
   | `DEL_INSTANCE` | `false` |
   | `TELEMETRY_ENABLED` | `false` |
   | `PROMETHEUS_METRICS` | `true` |
   | `METRICS_AUTH_REQUIRED` | `false` |
   | `LOG_LEVEL` | `ERROR,WARN,INFO,LOG` |
   | `WEBHOOK_GLOBAL_ENABLED` | `false` |

5. Deploy.

### What happens at startup

The image's entrypoint (`docker/entrypoint.sh`):

1. Maps `PORT` to `SERVER_PORT`.
2. Exports `DATABASE_URL` from `DATABASE_CONNECTION_URI` without printing it.
3. Runs `prisma migrate deploy` then `prisma generate`, retrying up to 10 times with a 10-second
   delay. This covers Neon scale-to-zero and cold starts.
4. Starts `npm run start:prod`.

Use the Render **Logs** tab. Expected markers:

```
[movox] Database migration attempt 1/10
[movox] Database schema is ready.
[movox] Starting Evolution API on port 10000 ...
HTTP - ON: 10000
```

### Restart / redeploy behaviour

- Auto-deploy is enabled (`autoDeployTrigger: commit`); pushes to `main` redeploy.
- Keep `numInstances: 1`. Multiple instances sharing one Baileys session will kick each other
  offline.
- Free services cannot attach a persistent disk; zero-downtime overlap is therefore possible,
  and restarts require a fresh QR scan in practice (see next section).

### Session persistence on the free tier

Evolution persists `creds` (account identity) in PostgreSQL. Non-credential Baileys keys
(pre-keys, sessions, app-state keys) are written either to Redis (`CACHE_REDIS_ENABLED=true`) or
to the local filesystem (`/evolution/instances`). On the free tier both are ephemeral, so:

- after a **redeploy, restart, or spin-down**, expect to reconnect and **scan a new QR code**;
- do not treat a free deployment as session-persistent.

For durable sessions, move to a paid Render plan with a persistent disk mounted at
`/evolution/instances` (and `numInstances: 1`), or enable a persistent Redis and set
`CACHE_REDIS_SAVE_INSTANCES=true`.

---

## 4. Configure the custom domain (Cloudflare)

Goal: `https://wa-api.heymovox.com` points at the Render service with HTTPS.

1. In Render, open the service > **Settings > Custom Domains > Add Custom Domain**, enter
   `wa-api.heymovox.com`, and follow the wizard. Render shows a target hostname such as
   `<service>-abc.onrender.com` and may ask you to verify ownership.
2. In Cloudflare DNS for `heymovox.com`, add a **CNAME**:
   - Name: `wa-api`
   - Target: the Render-provided `onrender.com` hostname
   - Proxy status: start with **DNS only** (grey cloud) while Render issues its certificate.
3. Back in Render, verify the domain. Once the certificate is issued, switch the Cloudflare record
   to **Proxied** (orange cloud) so traffic uses Cloudflare's network.
4. Set SSL/TLS encryption mode to **Full (strict)**. Confirm a certificate exists on the Render
   side first; otherwise Full (strict) will fail.
5. Update `SERVER_URL=https://wa-api.heymovox.com` on the Render service and redeploy, so webhook
   payloads and media links use the public URL.

Validate:

```bash
curl -fsSI https://wa-api.heymovox.com/ | head -n 1     # HTTP/2 200
curl -fsS  https://wa-api.heymovox.com/ | jq .version  # "2.3.8"
```

Do **not** deploy Evolution API itself to Cloudflare Workers or Pages. Workers may be added later
as an optional API gateway layer.

---

## 5. Connect a dedicated WhatsApp test number

Use a number that is **not** your primary personal WhatsApp account.

1. Create the instance:

   ```bash
   export BASE_URL=https://wa-api.heymovox.com
   export API_KEY=<AUTHENTICATION_API_KEY>
   export INSTANCE=movox-test
   ./examples/create-instance.sh
   ```

2. Generate the QR code:

   ```bash
   ./examples/connect-and-qr.sh
   ```

3. Scan the returned `base64` QR with the phone: **WhatsApp > Settings > Linked devices >
   Link a device**.
4. If scanning fails (common with new/VoIP numbers), recreate the instance with `"number":
   "<countrycode><digits>"` and on the phone use **Link with phone number instead** to enter the
   8-digit pairing code.
5. Confirm state:

   ```bash
   ./examples/connection-state.sh    # {"instance":"movox-test","state":"open"}
   ```

QR codes expire. Call `/instance/connect/{name}` again to refresh them. Do not log or publish QR
images or base64 values — they grant account access.

---

## 6. Verify the deployment

Run the full checklist in [`TESTING.md`](./TESTING.md). Minimum smoke test:

```bash
# 1. Liveness (platform health endpoint)
curl -fsS "$BASE_URL/metrics" | head -n 1

# 1b. Version/info (may be slow if web.whatsapp.com is unreachable)
curl -fsS --max-time 30 "$BASE_URL/" | jq -c '{status,version}' || true

# 2. Authentication is enforced (expect 401 without a key)
curl -sS -o /dev/null -w '%{http_code}\n' "$BASE_URL/instance/fetchInstances"

# 3. Create + connect + send
./examples/create-instance.sh
./examples/connect-and-qr.sh
./examples/send-text.sh
```

Record results in the deployment report (below).

---

## Deployment report template

Copy this into your final handover:

| Item | Result |
| --- | --- |
| Render service name / URL | |
| Render plan | Free |
| Health check path | `/metrics` |
| Evolution API version | 2.3.8 |
| Container image digest/tag | `evoapicloud/evolution-api:v2.3.8` |
| Neon project / region | |
| Database migrations applied | yes / no |
| `DATABASE_CONNECTION_URI` source | Render env (secret) |
| `AUTHENTICATION_API_KEY` source | Render generated secret |
| Custom domain | `https://wa-api.heymovox.com` |
| Cloudflare SSL mode | Full (strict) / DNS only |
| Test instance name | `movox-test` |
| Connection state reached | open |
| Text message sent to consented test recipient | yes / no |
| Incoming webhook received | yes / no |
| Free-tier session persistence limitation observed | yes / no |
| Known issues / next actions | |

> Only mark the deployment successful after the actual service responds at the configured URL
> with a connected test instance.
