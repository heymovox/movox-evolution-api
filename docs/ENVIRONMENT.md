# Environment Variables

All configuration is read from process environment variables by Evolution API **v2.3.8**
(`src/config/env.config.ts`). Values here were checked against that release. For completeness,
variables from the upstream `.env.example` that matter to this deployment are included; disabled
integrations are listed once at the end.

## Conventions

- Booleans are parsed with a strict string comparison (`process.env.X === 'true'`). Use
  lowercase `true` / `false`; `TRUE`, `1`, or `yes` will be treated as **false**.
- Lists are comma-separated with no spaces, e.g. `LOG_LEVEL=ERROR,WARN,INFO`.
- Never quote values in Render. The upstream `.env` parser strips quotes, but Render passes values
  literally.
- Secrets (`AUTHENTICATION_API_KEY`, `DATABASE_CONNECTION_URI`) belong in the provider dashboard,
  not in this repository.

## Required for this deployment

| Variable | Example | Purpose |
| --- | --- | --- |
| `SERVER_TYPE` | `http` | Listener type. Keep `http`; Render terminates TLS. |
| `SERVER_PORT` | `10000` | Port Evolution binds to. Entrypoint derives it from Render's `PORT`. |
| `DATABASE_PROVIDER` | `postgresql` | Prisma provider. Also selects migrations folder. |
| `DATABASE_CONNECTION_URI` | `postgresql://user:pass@host/db?sslmode=require` | Postgres connection. Neon requires SSL. |
| `DATABASE_CONNECTION_CLIENT_NAME` | `movox_wa_gateway` | Isolates this installation if a DB is shared. |
| `CACHE_REDIS_ENABLED` | `false` | Redis off in the free-tier config. |
| `CACHE_LOCAL_ENABLED` | `true` | In-process cache on. |
| `CACHE_LOCAL_TTL` | `600` | Local cache TTL in seconds. |
| `AUTHENTICATION_API_KEY` | generated | Global key; sent as `apikey` header. |
| `AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES` | `false` | Hide instances from `fetchInstances` listing. |
| `DEL_INSTANCE` | `false` | Do not auto-delete disconnected instances after 5 min. |
| `TELEMETRY_ENABLED` | `false` | Disable anonymous upstream telemetry. |
| `LOG_LEVEL` | `ERROR,WARN,INFO,LOG` | Log verbosity. |
| `WEBHOOK_GLOBAL_ENABLED` | `false` | Global webhook delivery switch. |

### ⚠️ `DATABASE_ENABLED`

**`DATABASE_ENABLED` does not exist in Evolution API v2.3.8.** The database is always used when
`DATABASE_PROVIDER` is set, and Prisma migrations run on container start. Setting
`DATABASE_ENABLED=true/false` has no effect. This was confirmed in the v2.3.8 source tree
(`src/config/env.config.ts`).

## Server and security

| Variable | Default (upstream) | Recommended | Notes |
| --- | --- | --- | --- |
| `SERVER_NAME` | `evolution` | `movox-gateway` | Display name only. |
| `SERVER_URL` | `http://localhost:8080` | `https://wa-api.heymovox.com` | Used in webhooks/media links. |
| `SERVER_DISABLE_MANAGER` | `false` | `true` | Disables `/manager` UI (unauthenticated by default). |
| `CORS_ORIGIN` | `*` | exact origins | Comma-separated allow-list; `*` allows all. |
| `CORS_METHODS` | `GET,POST,PUT,DELETE` | same | |
| `CORS_CREDENTIALS` | `true` | `false` | Only needed for cookie-based browser auth. |
| `SSL_CONF_PRIVKEY` / `SSL_CONF_FULLCHAIN` | empty | empty | For direct TLS; leave empty behind Render/Cloudflare. |

## Database

| Variable | Default | Notes |
| --- | --- | --- |
| `DATABASE_PROVIDER` | `postgresql` | `postgresql`, `mysql`, or `psql_bouncer`. |
| `DATABASE_CONNECTION_URI` | (empty) | Full URL. Use `?sslmode=require` with Neon. |
| `DATABASE_CONNECTION_CLIENT_NAME` | `evolution` | Suffix/tag for shared databases. |
| `DATABASE_SAVE_DATA_INSTANCE` | `true` | Persist instance records. |
| `DATABASE_SAVE_DATA_NEW_MESSAGE` | `true` | Persist new messages. |
| `DATABASE_SAVE_MESSAGE_UPDATE` | `true` | Persist message status updates. |
| `DATABASE_SAVE_DATA_CONTACTS` | `true` | Persist contacts. |
| `DATABASE_SAVE_DATA_CHATS` | `true` | Persist chats. |
| `DATABASE_SAVE_DATA_HISTORIC` | `false` | Import full history; enable carefully. |
| `DATABASE_SAVE_DATA_LABELS` | `false` | WhatsApp labels. |
| `DATABASE_SAVE_IS_ON_WHATSAPP` | `false` | Store "on WhatsApp" checks. |
| `DATABASE_SAVE_IS_ON_WHATSAPP_DAYS` | `7` | Retention days for the above. |
| `DATABASE_DELETE_MESSAGE` | `false` | Store delete events. |
| `DATABASE_BOUNCER_CONNECTION_URI` | (commented) | Only for `psql_bouncer` provider. |

> **Reconnection:** the app relies on PostgreSQL/Prisma reconnect handling. Startup retries are
> provided by `docker/entrypoint.sh`, which re-runs migrations before the server starts. Runtime
> blips are logged; see [`TROUBLESHOOTING.md`](./TROUBLESHOOTING.md).

## Cache

| Variable | Default | Notes |
| --- | --- | --- |
| `CACHE_REDIS_ENABLED` | `false` here | Requires a reachable Redis. |
| `CACHE_REDIS_URI` | `redis://localhost:6379/6` | Set when Redis is enabled. |
| `CACHE_REDIS_PREFIX_KEY` | `evolution` | Key prefix. |
| `CACHE_REDIS_TTL` | `604800` | Seconds. |
| `CACHE_REDIS_SAVE_INSTANCES` | `false` | `true` stores Baileys keys in Redis instead of the local filesystem. Requires persistent Redis to survive restarts. |
| `CACHE_LOCAL_ENABLED` | `true` | In-process node-cache. |
| `CACHE_LOCAL_TTL` | `86400` upstream; `600` here | Seconds. |

## Authentication

| Variable | Default | Notes |
| --- | --- | --- |
| `AUTHENTICATION_API_KEY` | (upstream sample value) | **Change immediately.** Required header: `apikey: <value>`. |
| `AUTHENTICATION_EXPOSE_IN_FETCH_INSTANCES` | `true` upstream; `false` here | When false, instance listing requires the global key. |

Instance-specific tokens can also authenticate requests scoped to one instance; the global key
always works.

## Instances, sessions, QR

| Variable | Default | Notes |
| --- | --- | --- |
| `DEL_INSTANCE` | `false` | Minutes/memory cleanup of disconnected instances; `false` keeps them. |
| `CONFIG_SESSION_PHONE_CLIENT` | `Evolution API` | Name shown on linked devices. Set to `MovoX Beyond Digital`. |
| `CONFIG_SESSION_PHONE_NAME` | `Chrome` | Browser identity. |
| `QRCODE_LIMIT` | `30` | Max QR generations per connect. |
| `QRCODE_COLOR` | `'#175197'` | QR color. |

## Logging

| Variable | Default | Notes |
| --- | --- | --- |
| `LOG_LEVEL` | many levels | Valid tokens: `ERROR`, `WARN`, `DEBUG`, `INFO`, `LOG`, `VERBOSE`, `DARK`, `WEBHOOKS`, `WEBSOCKET`. |
| `LOG_COLOR` | `true` | Set `false` for plain container logs. |
| `LOG_BAILEYS` | `error` | fatal/error/warn/info/debug/trace. Keep at error initially. |
| `LANGUAGE` | `en` | API messages locale. |
| `TZ` | image default (`America/Sao_Paulo`) | Set `Asia/Kolkata` for MovoX. |

## Telemetry and metrics

| Variable | Default | Notes |
| --- | --- | --- |
| `TELEMETRY_ENABLED` | `true` upstream | Set `false` to disable anonymous usage reporting. |
| `TELEMETRY_URL` | empty | Leave empty. |
| `PROMETHEUS_METRICS` | `false` upstream; `true` here | Enables synchronous `/metrics`, used as the platform health probe because `GET /` makes an unbounded external request. |
| `METRICS_AUTH_REQUIRED` | `true` upstream; `false` here | Basic-auth gate; must stay off for the platform probe to work unauthenticated. |
| `METRICS_USER` / `METRICS_PASSWORD` | empty | Required if auth is required. |
| `METRICS_ALLOWED_IPS` | localhost | Restrict scrapers. |
| `SENTRY_DSN` | empty | Optional error tracking. |

## Webhooks

Global webhook switch and retry policy:

| Variable | Default | Notes |
| --- | --- | --- |
| `WEBHOOK_GLOBAL_ENABLED` | `false` | Deliver configured events to `WEBHOOK_GLOBAL_URL`. |
| `WEBHOOK_GLOBAL_URL` | empty | Receiver base URL. |
| `WEBHOOK_GLOBAL_WEBHOOK_BY_EVENTS` | `false` | Append `/<event>` to the URL per event. |
| `WEBHOOK_REQUEST_TIMEOUT_MS` | `60000` | Per-attempt timeout. |
| `WEBHOOK_RETRY_MAX_ATTEMPTS` | `10` | Total attempts. |
| `WEBHOOK_RETRY_INITIAL_DELAY_SECONDS` | `5` | First backoff delay. |
| `WEBHOOK_RETRY_USE_EXPONENTIAL_BACKOFF` | `true` | Exponential backoff on/off. |
| `WEBHOOK_RETRY_MAX_DELAY_SECONDS` | `300` | Backoff cap. |
| `WEBHOOK_RETRY_JITTER_FACTOR` | `0.2` | Jitter ratio. |
| `WEBHOOK_RETRY_NON_RETRYABLE_STATUS_CODES` | `400,401,403,404,422` | Responses that stop retries. |
| `WEBHOOK_EVENTS_ERRORS` / `WEBHOOK_EVENTS_ERRORS_WEBHOOK` | `false` / empty | Separate error webhook. |

Per-event switches (all accept `true`/`false`):

`WEBHOOK_EVENTS_APPLICATION_STARTUP`, `_QRCODE_UPDATED`, `_MESSAGES_SET`,
`_MESSAGES_UPSERT`, `_MESSAGES_EDITED`, `_MESSAGES_UPDATE`, `_MESSAGES_DELETE`,
`_SEND_MESSAGE`, `_SEND_MESSAGE_UPDATE`, `_CONTACTS_SET`, `_CONTACTS_UPSERT`,
`_CONTACTS_UPDATE`, `_PRESENCE_UPDATE`, `_CHATS_SET`, `_CHATS_UPSERT`, `_CHATS_UPDATE`,
`_CHATS_DELETE`, `_GROUPS_UPSERT`, `_GROUPS_UPDATE`, `_GROUP_PARTICIPANTS_UPDATE`,
`_CONNECTION_UPDATE`, `_REMOVE_INSTANCE`, `_LOGOUT_INSTANCE`, `_LABELS_EDIT`,
`_LABELS_ASSOCIATION`, `_CALL`, `_TYPEBOT_START`, `_TYPEBOT_CHANGE_STATUS`.

Webhooks can also be configured per instance via `POST /webhook/set/{instanceName}`, which
overrides/augments global settings. See
[`WEBHOOK_GUIDE.md`](./WEBHOOK_GUIDE.md).

## Event integrations (disabled)

| Variable | Default | Notes |
| --- | --- | --- |
| `WEBSOCKET_ENABLED` | `false` here | Socket.IO events. |
| `WEBSOCKET_GLOBAL_EVENTS` | `false` | Broadcast across instances. |
| `WEBSOCKET_ALLOWED_HOSTS` | localhost | Comma-separated. |
| `PUSHER_ENABLED`, `RABBITMQ_ENABLED`, `KAFKA_ENABLED`, `NATS_ENABLED`, `SQS_ENABLED` | `false` | External brokers. |

## Optional integrations (disabled)

`TYPEBOT_ENABLED`, `CHATWOOT_ENABLED`, `OPENAI_ENABLED`, `DIFY_ENABLED`, `N8N_ENABLED`,
`EVOAI_ENABLED`, `FLOWISE_ENABLED`, `S3_ENABLED` all default to `false`. Their sub-variables are
listed in the upstream `.env.example` and are out of scope for the initial deployment.

## Proxy

`PROXY_HOST`, `PROXY_PORT`, `PROXY_PROTOCOL`, `PROXY_USERNAME`, `PROXY_PASSWORD` — leave empty
unless your network requires an outbound HTTP proxy. If set, WhatsApp connectivity will route
through it.

## Local development

```bash
cp .env.example .env
# edit .env, then:
docker build -t movox-evolution-api .
docker run --rm -p 8080:8080 --env-file .env movox-evolution-api
```

The entrypoint maps `PORT`/`SERVER_PORT` and runs migrations. For a local Postgres you can use
the upstream compose file; the initial goal here is Neon.
