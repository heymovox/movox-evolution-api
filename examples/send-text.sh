#!/usr/bin/env bash
# Send a text message to a recipient that has consented to receive it.
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"
NUMBER="${NUMBER:?set NUMBER (country code + number, digits only)}"
TEXT="${TEXT:-Hello from MovoX WhatsApp Gateway}"

curl -fsS -X POST "${BASE_URL}/message/sendText/${INSTANCE}" \
  -H "apikey: ${API_KEY}" \
  -H "Content-Type: application/json" \
  -d "{
    \"number\": \"${NUMBER}\",
    \"text\": \"${TEXT}\"
  }" | jq .
