#!/usr/bin/env bash
# Create a WhatsApp Baileys instance.
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"

curl -fsS -X POST "${BASE_URL}/instance/create" \
  -H "apikey: ${API_KEY}" \
  -H "Content-Type: application/json" \
  -d "{
    \"instanceName\": \"${INSTANCE}\",
    \"integration\": \"WHATSAPP-BAILEYS\",
    \"qrcode\": true,
    \"number\": \"${NUMBER:-}\"
  }" | jq .
