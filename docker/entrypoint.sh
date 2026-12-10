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
# handler hangs and platform health checks never pass. Patch the built util and
# the bundled main.js to avoid that external call.
patch_health_version_check() {
  node - <<'NODE'
const fs = require('fs');
const targets = [
  '/evolution/dist/utils/fetchLatestWaWebVersion.js',
  '/evolution/dist/utils/fetchLatestWaWebVersion.mjs',
  '/evolution/dist/main.js',
];
for (const f of targets) {
  try {
    if (!fs.existsSync(f)) continue;
    let src = fs.readFileSync(f, 'utf8');
    if (!src.includes('web.whatsapp.com/sw.js')) {
      console.log('[movox] health version check: no external fetch found in', f);
      continue;
    }
    if (f.endsWith('main.js')) {
      const before = src;
      // Replace the inlined WA web version fetch so GET / never makes an external call.
      src = src.replace(/async\s+\w+\s*=>\{try\{let\{data:\w+\}=await\s+\w+\.default\.get\("https:\/\/web\.whatsapp\.com\/sw\.js"[\s\S]*?catch\(\w+\)\{return\{version:\(await\(0,\w+\.fetchLatestBaileysVersion\)\(\)\)\.version,isLatest:!1,error:\w+\}\}\}/,
        'async()=>{try{const v=(await(0,Hn.fetchLatestBaileysVersion)()).version;return{version:v||[2,3000,1024],isLatest:!1}}catch(e){return{version:[2,3000,1024],isLatest:!1,error:e}}}');
      if (src === before) {
        src = src.split('https://web.whatsapp.com/sw.js').join('http://127.0.0.1:9/sw.js');
        console.log('[movox] WARN: neutered WA version URL fallback in', f);
      } else {
        console.log('[movox] patched inlined WA version fetch in', f);
      }
      if (src !== before) fs.writeFileSync(f, src);
      continue;
    }
    const out = f.endsWith('.mjs')
      ? "import r from 'baileys';\nexport const fetchLatestWaWebVersion=async()=>{try{return{version:r.version,isLatest:!1}}catch(e){return{version:[2,3000,1024],isLatest:!1,error:e}}};\nexport default fetchLatestWaWebVersion;\n"
      : "const r=require('baileys');const A=async()=>{try{return{version:r.version,isLatest:!1}}catch(e){return{version:[2,3000,1024],isLatest:!1,error:e}}};module.exports=A;module.exports.default=A;\n";
    fs.writeFileSync(f, out);
    console.log('[movox] patched health version check:', f);
  } catch (e) {
    console.log('[movox] WARN: could not patch', f, String(e && e.message || e));
  }
}
NODE
}

# Bind explicitly to 0.0.0.0 for PaaS health checks.
# Also allow missing Origin headers so platform health checks / server-to-server
# calls are not rejected by browser-oriented CORS restrictions.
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

  const corsBefore = 'origin(r,a){let{ORIGIN:c}=E.get("CORS");return c.includes("*")||c.indexOf(r)!==-1?a(null,!0):a(new Error("Not allowed by CORS"))}';
  const corsAfter  = 'origin(r,a){let{ORIGIN:c}=E.get("CORS");return !r||c.includes("*")||c.indexOf(r)!==-1?a(null,!0):a(new Error("Not allowed by CORS"))}';
  if (s.includes(corsBefore)) { s = s.split(corsBefore).join(corsAfter); changed = true; console.log('[movox] patched CORS to allow missing Origin'); }
  else if (s.includes('return !r||c.includes("*")')) { console.log('[movox] CORS already patched'); }
  else { console.log('[movox] WARN: CORS pattern not found'); }

  if (changed) fs.writeFileSync(f, s);
} catch (e) {
  console.log('[movox] WARN: could not patch listen/CORS:', String(e && e.message || e));
}
NODE
}

echo "[movox] ============================================"
echo "[movox] MovoX WhatsApp API Gateway bootstrap"
echo "[movox] Evolution API port : ${SERVER_PORT}"
echo "[movox] Database provider  : ${DATABASE_PROVIDER:-postgresql}"
echo "[movox] ============================================"

patch_health_version_check || echo "[movox] WARN: health version check patch failed (continuing)"
patch_listen_and_health || echo "[movox] WARN: listen/CORS patch failed (continuing)"

# Run migrations when a database is configured.
if [ "${SKIP_MIGRATIONS:-false}" = "true" ]; then
  echo "[movox] SKIP_MIGRATIONS=true; skipping Prisma migrations."
elif [ -n "${DATABASE_CONNECTION_URI:-}" ]; then
  max_attempts=10
  attempt=1
  echo "[movox] Running database migrations (attempt ${attempt}/${max_attempts})..."
  until node_modules/.bin/prisma migrate deploy --schema "prisma/${DATABASE_PROVIDER:-postgresql}-schema.prisma"; do
    if [ "$attempt" -ge "$max_attempts" ]; then
      echo "[movox] ERROR: database migrations failed after ${max_attempts} attempts." >&2
      exit 1
    fi
    echo "[movox] Migration attempt ${attempt}/${max_attempts} failed; retrying in 5s..." >&2
    attempt=$((attempt + 1))
    echo "[movox] Running database migrations (attempt ${attempt}/${max_attempts})..."
    sleep 5
  done
  echo "[movox] Database schema is ready."
else
  echo "[movox] DATABASE_CONNECTION_URI is not set; skipping migrations."
fi

# Background self-check: logs status + small body for diagnostics (no secrets).
(
  sleep 15
  i=1
  while [ "$i" -le 12 ]; do
    node -e "const http=require('http');const r=http.get('http://127.0.0.1:${SERVER_PORT}/metrics',res=>{let b='';res.on('data',d=>{if(b.length<400)b+=d.toString()});res.on('end',()=>{console.log('[movox] self-check /metrics -> '+res.statusCode+' '+b.replace(/\n/g,'\\\\n').slice(0,400))});});r.setTimeout(5000,()=>{r.destroy();console.log('[movox] self-check /metrics -> timeout')});r.on('error',e=>console.log('[movox] self-check /metrics -> err '+e.message))" 2>/dev/null || echo "[movox] self-check /metrics -> err"
    i=$((i + 1))
    sleep 10
  done
) &

echo "[movox] Starting Evolution API on port ${SERVER_PORT} ..."
exec node dist/main
