#!/usr/bin/env bash
# Disconnect (logout) an instance. The instance record remains.
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"

curl -fsS -X DELETE "${BASE_URL}/instance/logout/${INSTANCE}" \
  -H "apikey: ${API_KEY}" | jq .
