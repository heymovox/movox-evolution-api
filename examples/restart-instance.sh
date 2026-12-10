#!/usr/bin/env bash
# Restart an instance in place (keeps its session data).
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"

curl -fsS -X POST "${BASE_URL}/instance/restart/${INSTANCE}" \
  -H "apikey: ${API_KEY}" | jq .
