#!/usr/bin/env bash
# Delete an instance and its session data.
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"

curl -fsS -X DELETE "${BASE_URL}/instance/delete/${INSTANCE}" \
  -H "apikey: ${API_KEY}" | jq .
