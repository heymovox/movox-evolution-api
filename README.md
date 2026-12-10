# MovoX WhatsApp API Gateway

**MovoX Beyond Digital** — self-hosted WhatsApp messaging gateway for development and testing,
built on the open-source [Evolution API](https://github.com/evolution-foundation/evolution-api).

This repository is a **Render deployment wrapper**. It pins a specific upstream Evolution API
release, adds a hardened container bootstrap, a Render Blueprint, PostgreSQL (Neon) configuration,
API examples, a webhook receiver sample, and full documentation.

> **Status:** initial testing configuration. Not a 24/7 production service. See
> [Free-tier limitations](#free-tier-limitations) and [WhatsApp compliance](#whatsapp-compliance).

---

## Table of contents

- [Architecture](#architecture)
- [Pinned components](#pinned-components)
- [Repository layout](#repository-layout)
- [Prerequisites](#prerequisites)
- [Quick start](#quick-start)
- [Configuration](#configuration)
- [Testing](#testing)
- [Documentation](#documentation)
- [Free-tier limitations](#free-tier-limitations)
- [Cost policy](#cost-policy)
- [WhatsApp compliance](#whatsapp-compliance)
- [License and attribution](#license-and-attribution)

---

## Architecture

```mermaid
flowchart LR
  app["MovoX app / n8n / CRM"] -->|REST + apikey| api["Evolution API 2.3.8"]
  admin["Operator"] -->|create instance + scan QR| api
  api <-->|WhatsApp Web| wa["WhatsApp (Baileys)"]
  api -->|"PostgreSQL"| db[("Neon Postgres")]
  api -->|webhooks| hook["MovoX webhook receiver"]
  cf["Cloudflare DNS + SSL"] --> api
```

| Piece | Choice | Notes |
| --- | --- | --- |
| Messaging engine | Evolution API **v2.3.8** | Baileys integration; pinned image tag |
| Runtime | Docker on Render Free web service | No persistent disk |
| Database | Neon PostgreSQL free tier | External; SSL required |
| Cache | Local in-process cache | Redis optional, not used initially |
| Public hostname | `wa-api.heymovox.com` | Cloudflare DNS + Render custom domain |
| Source control | GitHub (`heymovox/movox-evolution-api`) | Blueprint-driven deploys |

## Pinned components

| Component | Version / tag | Where pinned |
| --- | --- | --- |
| Evolution API | `2.3.8` | [`VERSION`](./VERSION), [`Dockerfile`](./Dockerfile) |
| Container image | `evoapicloud/evolution-api:v2.3.8` | [`Dockerfile`](./Dockerfile) |
| Node.js (inside image) | Node 24 Alpine (upstream image default) | upstream `Dockerfile` |
| PostgreSQL | Neon-managed, latest supported major | Neon console |
| Platform health check | `GET /metrics` (Prometheus, synchronous) | enabled for Render; see [health check note](#health-check-note) |
| Version/info endpoint | `GET /` | upstream handler makes an external WhatsApp request; can be slow if egress is restricted |

Do **not** change the base image to `latest`. A mutable tag would make deployments
irreproducible and can silently change Baileys behaviour.

## Repository layout

```
.
├── Dockerfile               # wraps pinned upstream image + hardened entrypoint
├── docker/entrypoint.sh     # port mapping, migration retries, safe logging
├── render.yaml              # Render Blueprint (free web service)
├── .env.example             # verified environment template
├── VERSION                  # pinned upstream release
├── examples/                # curl scripts + zero-dependency Node client
├── webhook-receiver/        # sample authenticated, idempotent receiver
├── docs/
│   ├── DEPLOYMENT.md        # step-by-step GitHub + Render + Neon + Cloudflare
│   ├── ENVIRONMENT.md       # every variable, verified against v2.3.8
│   ├── API_GUIDE.md         # endpoints, schemas, curl examples
│   ├── WEBHOOK_GUIDE.md     # events, JWT validation, idempotency
│   ├── TESTING.md           # complete test checklist
│   ├── TROUBLESHOOTING.md   # failure modes and fixes
│   └── SECURITY.md          # security review
├── LICENSE                  # upstream Apache-2.0 license + conditions
└── NOTICE                   # upstream attribution
```

## Prerequisites

- A GitHub account and this repository.
- A [Render](https://dashboard.render.com/) account (free plan is sufficient).
- A [Neon](https://console.neon.tech/) account (free plan is sufficient).
- Optional: a Cloudflare account with `heymovox.com` DNS access.
- A dedicated WhatsApp number **that is not your primary personal number**, and a phone that
  can scan a QR code.
- `curl` and `jq` for the tests; Node.js 20+ only if you run the Node client or webhook receiver.

## Quick start

### 1. Create the Render web service

Push this repository to GitHub, then either:

- **Blueprint (recommended):** in the Render Dashboard choose *New > Blueprint* and select this
  repository. Render creates one free Docker web service and wires the non-secret settings.
- **Manual:** create a *Web Service*, language *Docker*, pointing at this repository, plan *Free*.

After the first apply, open the service's **Environment** page and set:

| Variable | Value |
| --- | --- |
| `DATABASE_CONNECTION_URI` | Your Neon connection string, e.g. `postgresql://user:pass@endpoint/neondb?sslmode=require` |

`AUTHENTICATION_API_KEY` is generated by Render automatically (`generateValue: true`). Copy it;
you will use it as the `apikey` header.

### 2. Wait for the service to be Live

The first build pulls a ~400 MB image and runs Prisma migrations, so it can take several minutes.
Watch logs for `[movox] Database schema is ready.` and `HTTP - ON`.

Verify (liveness probe used by Render):

```bash
BASE_URL=https://<your-service>.onrender.com
curl -fsS "$BASE_URL/metrics" | head -n 1     # evolution_environment_info{...} 1
```

Version/info endpoint:

```bash
curl -fsS "$BASE_URL/" | jq .
# {"status":200,"message":"Welcome to the Evolution API, it is working!","version":"2.3.8", ...}
```

### Health check note

Upstream's `GET /` calls `https://web.whatsapp.com/sw.js` on **every** request with no timeout.
On networks where that host is slow or unreachable, `/` hangs. For this reason the Render
Blueprint enables Prometheus metrics (`PROMETHEUS_METRICS=true`) and probes `/metrics`, which is
synchronous. `GET /` still works for humans when outbound access is available. Restrict
`/metrics` at Cloudflare/a gateway before exposing the service beyond testing.

### 3. Create and connect a test instance

```bash
export BASE_URL=https://<your-service>.onrender.com
export API_KEY=<generated key>
export INSTANCE=movox-test
export NUMBER=919500000000   # dedicated test recipient

source examples/.env.example  # or export manually
./examples/create-instance.sh
./examples/connect-and-qr.sh
```

Open `/manager` (if enabled) or capture the `base64` QR field and render it on a phone, then scan
with **Linked devices**. Confirm state:

```bash
./examples/connection-state.sh   # expect "state": "open"
```

### 4. Send a test message

```bash
TEXT="Hello from MovoX WhatsApp Gateway" ./examples/send-text.sh
```

Full step-by-step instructions, including Cloudflare and Neon setup, are in
[`docs/DEPLOYMENT.md`](./docs/DEPLOYMENT.md).

## Configuration

All configuration is environment-driven. Use [`docs/ENVIRONMENT.md`](./docs/ENVIRONMENT.md) as the
authoritative variable reference. Highlights:

| Variable | Initial value | Purpose |
| --- | --- | --- |
| `SERVER_TYPE` / `SERVER_PORT` | `http` / `10000` | HTTP listener |
| `DATABASE_PROVIDER` | `postgresql` | Prisma provider |
| `DATABASE_CONNECTION_URI` | supplied in dashboard | Neon connection string |
| `CACHE_REDIS_ENABLED` | `false` | Redis off (free tier) |
| `CACHE_LOCAL_ENABLED` / `CACHE_LOCAL_TTL` | `true` / `600` | local cache |
| `AUTHENTICATION_API_KEY` | generated by Render | required `apikey` header |
| `AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES` | `false` | hide instances from listing |
| `DEL_INSTANCE` | `false` | keep disconnected instances |
| `TELEMETRY_ENABLED` | `false` | disable upstream telemetry |
| `LOG_LEVEL` | `ERROR,WARN,INFO,LOG` | log verbosity |
| `WEBHOOK_GLOBAL_ENABLED` | `false` | enable once a receiver exists |

> **Note:** `DATABASE_ENABLED` is **not** an Evolution API v2.3.8 variable. The database is used
> whenever `DATABASE_PROVIDER` is set. See [`docs/ENVIRONMENT.md`](./docs/ENVIRONMENT.md).

## Testing

Run the 15-point checklist in [`docs/TESTING.md`](./docs/TESTING.md): startup, health endpoint,
PostgreSQL connectivity, API-key authentication, instance creation, QR generation, connection
state, text sending, incoming/outgoing webhooks, error handling, restart behaviour, session
persistence limits, and Render sleep/wake behaviour.

## Documentation

| Document | Contents |
| --- | --- |
| [`docs/DEPLOYMENT.md`](./docs/DEPLOYMENT.md) | GitHub, Neon, Render Blueprint, Cloudflare, verification |
| [`docs/ENVIRONMENT.md`](./docs/ENVIRONMENT.md) | Every environment variable, with v2.3.8 verification notes |
| [`docs/API_GUIDE.md`](./docs/API_GUIDE.md) | Instance lifecycle, connection, send text/media, logout |
| [`docs/WEBHOOK_GUIDE.md`](./docs/WEBHOOK_GUIDE.md) | Event catalog, payload shape, JWT validation, dedupe |
| [`docs/TESTING.md`](./docs/TESTING.md) | Full testing checklist with expected responses |
| [`docs/TROUBLESHOOTING.md`](./docs/TROUBLESHOOTING.md) | Cold starts, DB timeouts, QR expiry, webhook failures |
| [`docs/SECURITY.md`](./docs/SECURITY.md) | Security controls and residual risks |

## Free-tier limitations

- Render Free web services **sleep after 15 minutes without inbound traffic** and take ~1 minute
  to wake. They cannot attach a persistent disk.
- Filesystem changes are **ephemeral**: every restart, redeploy, and spin-down wipes them.
- Evolution stores `creds` in PostgreSQL but keeps Baileys signal/session keys in Redis or on the
  local filesystem. With `CACHE_REDIS_ENABLED=false` and no disk, those keys are lost, so a
  **new QR scan is usually required after a restart or spin-down**.
- Neon Free compute scales to zero after 5 minutes idle; startup retries handle the wake-up.
- Render Free grants 750 instance hours per workspace per month, and Neon Free grants 100 CU-hours
  per project per month.

**Do not claim or rely on 24/7 WhatsApp connectivity from the free tier.** For production, move
the web service to a paid plan with a persistent disk (or Redis for signal keys) and use an
always-on database.

## Cost policy

Initial objective: **₹0 infrastructure spend**.

| Resource | Plan | Approximate cost |
| --- | --- | --- |
| GitHub | Free | ₹0 |
| Render web service | Free | ₹0 (usage limits apply) |
| Neon Postgres | Free | ₹0 (1 GB/project, 100 CU-hours/project) |
| Cloudflare DNS | Free / existing | ₹0 |
| Evolution API | Apache-2.0 open source | ₹0 |

Paid upgrades require a documented reason: a paid Render plan is needed for always-on availability,
persistent disks, or more memory; a paid Neon plan for larger storage or disabled scale-to-zero;
Redis only if you need shared/session-persistent caching.

## WhatsApp compliance

Baileys is an **unofficial WhatsApp Web integration**. It is not licensed by Meta, and accounts
that violate WhatsApp's terms may be restricted or banned. This gateway must only message
recipients who have given appropriate consent. Do not send unsolicited bulk messages and do not
attempt to bypass WhatsApp limits.

For business-critical messaging, plan a migration or parallel integration to the official
Meta WhatsApp Cloud API. Implement opt-out and suppression lists before any campaign functionality.

See [`docs/SECURITY.md`](./docs/SECURITY.md#whatsapp-abuse-prevention) and the upstream project.

## License and attribution

This deployment wrapper and its documentation are released under the Apache License 2.0.

The bundled Evolution API is Copyright 2026 Evolution Foundation and is licensed under the
Apache License 2.0 **with additional brand-protection conditions** (logo/copyright preservation
and a usage-notification requirement). Upstream source: `LICENSE` and `NOTICE` in this repository,
or the [upstream repository](https://github.com/evolution-foundation/evolution-api).

> MovoX Beyond Digital is a consumer of Evolution API and is not affiliated with, endorsed by, or
> sponsored by Evolution Foundation.
