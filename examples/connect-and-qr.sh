#!/usr/bin/env bash
# Generate / refresh the pairing QR code.
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"

curl -fsS "${BASE_URL}/instance/connect/${INSTANCE}" \
  -H "apikey: ${API_KEY}" | jq .
