#!/usr/bin/env zsh
set -euo pipefail

DEMO_ROOT="/tmp/porthole-demo"
PID_FILE="$DEMO_ROOT/pids.txt"
ACTION="${1:-start}"

stop_demo() {
  if [[ -f "$PID_FILE" ]]; then
    while IFS= read -r pid; do
      if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
      fi
    done < "$PID_FILE"
    rm -f "$PID_FILE"
    echo "Stopped Porthole demo sandbox processes."
  else
    echo "No running demo sandbox PIDs found."
  fi
}

start_demo() {
  stop_demo >/dev/null 2>&1 || true

  rm -rf "$DEMO_ROOT"
  mkdir -p "$DEMO_ROOT/acme-web" "$DEMO_ROOT/logs"

  # Initialize a realistic Git repository with two worktrees (main + feat/billing)
  git -C "$DEMO_ROOT/acme-web" init -b main >/dev/null 2>&1
  git -C "$DEMO_ROOT/acme-web" config user.name "Porthole Demo"
  git -C "$DEMO_ROOT/acme-web" config user.email "demo@porthole.local"

  cat > "$DEMO_ROOT/acme-web/package.json" <<'EOF'
{
  "name": "acme-web",
  "private": true,
  "scripts": {
    "dev": "node dev-server.mjs",
    "api": "node api-server.mjs"
  }
}
EOF

  cat > "$DEMO_ROOT/acme-web/dev-server.mjs" <<'EOF'
import http from 'node:http';
const port = Number(process.env.PORT || 5173);
const branch = process.env.BRANCH || 'main';
const server = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'text/plain' });
  res.end(`acme-web (${branch}) on :${port}\n`);
});
server.listen(port, '127.0.0.1', () => {
  console.log(`  VITE v6.1.0  ready in 142 ms (${branch})`);
  console.log(`  ➜  Local:   http://localhost:${port}/`);
});
setInterval(() => {
  console.log(`[vite:${branch}] hmr update /src/components/BillingCard.tsx (${Math.floor(8 + Math.random() * 16)}ms)`);
}, 4500);
EOF

  cat > "$DEMO_ROOT/acme-web/api-server.mjs" <<'EOF'
import http from 'node:http';
import fs from 'node:fs';

const port = Number(process.env.PORT || 8080);
const logFile = process.env.LOG_FILE;

const lines = [
  'INFO  GET /api/v1/projects 200 11ms request_id=req_01J9A4',
  'DEBUG {"event":"session.refresh","user":{"id":42,"plan":"pro"},"ports":[5173,5174,8080]}',
  'DEBUG SELECT p.id, p.name, p.port FROM projects p WHERE p.org_id = $1 ORDER BY p.updated_at DESC;',
  'INFO  POST /api/v1/billing/preview 200 24ms prisma.subscription.findMany({ where: { active: true } })',
  'WARN  Slow query detected (184ms) on table usage_events',
  'ERROR TypeError: Cannot read properties of undefined (reading \'customerId\')\n    at resolveBillingAccount (src/billing/accounts.ts:48:19)\n    at handlePreview (src/routes/billing.ts:112:24)'
];

function emit(line) {
  const stamped = `${new Date().toISOString()} ${line}`;
  console.log(stamped);
  if (logFile) {
    fs.appendFileSync(logFile, stamped + '\n');
  }
}

const server = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify({ ok: true, service: 'acme-api', port }));
});

server.listen(port, '127.0.0.1', () => {
  emit(`INFO  acme-api listening on http://127.0.0.1:${port}`);
});

let i = 0;
setInterval(() => {
  emit(lines[i % lines.length]);
  i += 1;
}, 1800);
EOF

  git -C "$DEMO_ROOT/acme-web" add . >/dev/null 2>&1
  git -C "$DEMO_ROOT/acme-web" commit -m "Initial demo workspace" >/dev/null 2>&1
  git -C "$DEMO_ROOT/acme-web" worktree add -b feat/billing "$DEMO_ROOT/acme-web-billing" >/dev/null 2>&1

  # Launch 3 realistic local servers across the two worktrees
  (
    cd "$DEMO_ROOT/acme-web"
    PORT=5173 BRANCH=main exec node dev-server.mjs >> "$DEMO_ROOT/logs/web-main.log" 2>&1
  ) &
  echo $! >> "$PID_FILE"

  (
    cd "$DEMO_ROOT/acme-web-billing"
    PORT=5174 BRANCH="feat/billing" exec node dev-server.mjs >> "$DEMO_ROOT/logs/web-billing.log" 2>&1
  ) &
  echo $! >> "$PID_FILE"

  (
    cd "$DEMO_ROOT/acme-web"
    PORT=8080 LOG_FILE="$DEMO_ROOT/logs/acme-api.log" exec node api-server.mjs >> "$DEMO_ROOT/logs/api-stdout.log" 2>&1
  ) &
  echo $! >> "$PID_FILE"

  sleep 0.6
  echo "Porthole demo sandbox started:"
  echo "  • acme-web (main)         → http://localhost:5173"
  echo "  • acme-web (feat/billing) → http://localhost:5174"
  echo "  • acme-api (main)         → http://localhost:8080"
  echo "  • Logs directory          → $DEMO_ROOT/logs"
  echo ""
  echo "Run './scripts/demo-sandbox.sh stop' when finished capturing screenshots or video."
}

case "$ACTION" in
  start) start_demo ;;
  stop) stop_demo ;;
  *)
    echo "Usage: $0 [start|stop]" >&2
    exit 1
    ;;
esac
