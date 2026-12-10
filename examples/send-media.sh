#!/usr/bin/env bash
# Send a media file. MEDIA_PATH may be a local path or a public URL.
set -euo pipefail

: "${BASE_URL:?set BASE_URL}"
: "${API_KEY:?set API_KEY}"
INSTANCE="${INSTANCE:-movox-test}"
NUMBER="${NUMBER:?set NUMBER}"
MEDIA_PATH="${MEDIA_PATH:?set MEDIA_PATH to a file path or URL}"
CAPTION="${CAPTION:-}"

if [[ "${MEDIA_PATH}" =~ ^https?:// ]]; then
  # URL form: JSON body
  curl -fsS -X POST "${BASE_URL}/message/sendMedia/${INSTANCE}" \
    -H "apikey: ${API_KEY}" \
    -H "Content-Type: application/json" \
    -d "{
      \"number\": \"${NUMBER}\",
      \"media\": \"${MEDIA_PATH}\",
      \"mediatype\": \"image\",
      \"caption\": \"${CAPTION}\"
    }" | jq .
else
  # Multipart upload form (matches Evolution's multipart route).
  curl -fsS -X POST "${BASE_URL}/message/sendMedia/${INSTANCE}" \
    -H "apikey: ${API_KEY}" \
    -F "file=@${MEDIA_PATH}" \
    -F "number=${NUMBER}" \
    -F "mediatype=image" \
    -F "caption=${CAPTION}" | jq .
fi
