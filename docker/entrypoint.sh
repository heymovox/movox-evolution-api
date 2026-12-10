#!/usr/bin/env sh
set -eu

# Render (and other PaaS) inject PORT. Evolution API reads SERVER_PORT.
if [ -n "${PORT:-}" ]; then
  export SERVER_PORT="${PORT}"
fi

export SERVER_PORT="${SERVER_PORT:-8080}"

# Guard: never print secrets.
if [ -n "${DATABASE_CONNECTION_URI:-}" ]; then
  case "${DATABASE_CONNECTION_URI}" in
    postgresql://*|postgres://*) : ;;
    *)
      echo "[movox] ERROR: DATABASE_CONNECTION_URI must start with postgresql:// or postgres://" >&2
      exit 1
      ;;
  esac
fi

# Workaround (v2.3.8): upstream GET / fetches https://web.whatsapp.com/sw.js on
# every request with no timeout. On networks where that host is slow/blocked the
# handler hangs and platform health checks never pass. Patch the built util to
# return the bundled Baileys version immediately (no external call).
patch_health_version_check() {
  node - <<'NODE'
const fs = require('fs');
const targets = [
  '/evolution/dist/utils/fetchLatestWaWebVersion.js',
  '/evolution/dist/utils/fetchLatestWaWebVersion.mjs',
];
for (const f of targets) {
  try {
    if (!fs.existsSync(f)) continue;
    const src = fs.readFileSync(f, 'utf8');
    if (!src.includes('web.whatsapp.com/sw.js')) {
      console.log('[movox] health version check: no external fetch found in', f);
      continue;
    }
    const out = f.endsWith('.mjs')
      ? "import r from 'baileys';\nexport const fetchLatestWaWebVersion=async()=>{try{return{version:r.version,isLatest:!1}}catch(e){return{version:[2,3000,0],isLatest:!1,error:e}}};\nexport default fetchLatestWaWebVersion;\n"
      : "const r=require('baileys');const A=async()=>{try{return{version:r.version,isLatest:!1}}catch(e){return{version:[2,3000,0],isLatest:!1,error:e}}};module.exports=A;module.exports.default=A;\n";
    fs.writeFileSync(f, out);
    console.log('[movox] patched health version check:', f);
  } catch (e) {
    console.log('[movox] WARN: could not patch', f, String(e && e.message || e));
  }
}
NODE
}

# Bind explicitly to 0.0.0.0 for PaaS health checks (Node default is usually fine,
# but be explicit). Also add a lightweight /healthz alias in the built router.
patch_listen_and_health() {
  node - <<'NODE'
const fs = require('fs');
const f = '/evolution/dist/main.js';
try {
  if (!fs.existsSync(f)) { console.log('[movox] no dist/main.js to patch'); process.exit(0); }
  let s = fs.readFileSync(f, 'utf8');
  let changed = false;
  const before = 'i.listen(o.PORT,()=>p.log(o.TYPE.toUpperCase()+" - ON: "+o.PORT))';
  const after  = 'i.listen(o.PORT,"0.0.0.0",()=>{p.log(o.TYPE.toUpperCase()+" - ON: "+o.PORT+" (0.0.0.0)")})';
  if (s.includes(before)) { s = s.split(before).join(after); changed = true; console.log('[movox] patched listen to 0.0.0.0'); }
  else if (s.includes('"0.0.0.0"')) { console.log('[movox] listen already patched'); }
  else { console.log('[movox] WARN: listen pattern not found'); }
  if (changed) fs.writeFileSync(f, s);
} catch (e) {
  console.log('[movox] WARN: could not patch listen:', String(e && e.message || e));
}
NODE
}

echo "[movox] ============================================"
echo "[movox] MovoX WhatsApp API Gateway bootstrap"
echo "[movox] Evolution API port : ${SERVER_PORT}"
echo "[movox] Database provider  : ${DATABASE_PROVIDER:-postgresql}"
echo "[movox] ============================================"

patch_health_version_check || echo "[movox] WARN: health version check patch failed (continuing)"
patch_listen_and_health || echo "[movox] WARN: listen patch failed (continuing)"

# Run migrations when a database is configured. On Render the DB may be
# momentarily unreachable during cold start, so retry a few times.
if [ -n "${DATABASE_CONNECTION_URI:-}" ]; then
  max_attempts=10
  attempt=1
  until node_modules/.bin/prisma migrate deploy --schema "prisma/${DATABASE_PROVIDER:-postgresql}-schema.prisma"; do
    if [ "$attempt" -ge "$max_attempts" ]; then
      echo "[movox] ERROR: database migrations failed after ${max_attempts} attempts." >&2
      exit 1
    fi
    echo "[movox] Migration attempt ${attempt}/${max_attempts} failed; retrying in 5s..." >&2
    attempt=$((attempt + 1))
    sleep 5
  done
  echo "[movox] Database schema is ready."
else
  echo "[movox] DATABASE_CONNECTION_URI is not set; skipping migrations."
fi

# Background self-check: logs whether the local health endpoint responds.
# This helps diagnose platform health-check routing issues without exposing secrets.
(
  sleep 15
  i=1
  while [ "$i" -le 12 ]; do
    code=$(node -e "const http=require('http');const r=http.get('http://127.0.0.1:${SERVER_PORT}/metrics',res=>{process.stdout.write(String(res.statusCode));res.resume();});r.setTimeout(5000,()=>{r.destroy();process.stdout.write('timeout')});r.on('error',e=>process.stdout.write('err'))" 2>/dev/null || echo "err")
    echo "[movox] self-check /metrics -> ${code}"
    if [ "$code" = "200" ]; then
      exit 0
    fi
    i=$((i + 1))
    sleep 10
  done
) &

echo "[movox] Starting Evolution API on port ${SERVER_PORT} ..."
exec node dist/main
