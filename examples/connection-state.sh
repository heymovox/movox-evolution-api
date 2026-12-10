#!/usr/bin/env bash
# Inspect connection state (open / connecting / close).
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"

curl -fsS "${BASE_URL}/instance/connectionState/${INSTANCE}" \
  -H "apikey: ${API_KEY}" | jq .
