#!/usr/bin/env bash
# ============================================================================
# MovoX WhatsApp API Gateway - container bootstrap
#
# Runs instead of the upstream entrypoint so that we can:
#   * use Render's injected PORT,
#   * retry Prisma migrations when the external PostgreSQL (Neon) is still
#     scaling up from zero on a cold start,
#   * avoid printing the database connection string in container logs.
# ============================================================================
set -uo pipefail

# Render injects PORT (default 10000); prefer it over SERVER_PORT so the app
# always binds where Render routes traffic. Evolution itself reads SERVER_PORT.
export SERVER_PORT="${PORT:-${SERVER_PORT:-10000}}"
export NODE_ENV="${NODE_ENV:-production}"

# Prisma CLI expects DATABASE_URL. Use the same URI Evolution uses.
if [ -z "${DATABASE_URL:-}" ]; then
  export DATABASE_URL="${DATABASE_CONNECTION_URI}"
fi

ATTEMPTS="${DB_MIGRATE_ATTEMPTS:-10}"
DELAY="${DB_MIGRATE_DELAY_SECONDS:-10}"

echo "[movox] ============================================"
echo "[movox] MovoX WhatsApp API Gateway bootstrap"
echo "[movox] Evolution API port : ${SERVER_PORT}"
echo "[movox] Database provider  : ${DATABASE_PROVIDER:-postgresql}"
echo "[movox] ============================================"

if [ -z "${DATABASE_CONNECTION_URI:-}" ]; then
  echo "[movox] ERROR: DATABASE_CONNECTION_URI is not set." >&2
  exit 1
fi

for attempt in $(seq 1 "${ATTEMPTS}"); do
  echo "[movox] Database migration attempt ${attempt}/${ATTEMPTS}"
  if npm run --silent db:deploy && npm run --silent db:generate; then
    echo "[movox] Database schema is ready."
    break
  fi

  if [ "${attempt}" -eq "${ATTEMPTS}" ]; then
    echo "[movox] ERROR: database unavailable after ${ATTEMPTS} attempts." >&2
    exit 1
  fi

  echo "[movox] Database not ready yet; retrying in ${DELAY}s..."
  sleep "${DELAY}"
done

echo "[movox] Starting Evolution API on port ${SERVER_PORT} ..."
exec npm run start:prod
