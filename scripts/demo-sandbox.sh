#!/usr/bin/env zsh
set -euo pipefail

DEMO_ROOT="/tmp/porthole-demo"
PID_FILE="$DEMO_ROOT/pids.txt"
COMPOSE_FILE="$DEMO_ROOT/docker/docker-compose.yml"
COMPOSE_PROJECT="porthole-demo"
ACTION="${1:-start}"

is_port_listening() {
  local port="$1"
  lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1
}

pick_free_port() {
  for candidate in "$@"; do
    if ! is_port_listening "$candidate"; then
      echo "$candidate"
      return 0
    fi
  done
  echo "$1"
}

docker_available() {
  command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1
}

stop_demo() {
  local stopped_any=0

  if [[ -f "$PID_FILE" ]]; then
    while IFS= read -r pid; do
      if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        stopped_any=1
      fi
    done < "$PID_FILE"

    # Wait briefly for processes to exit and release ports
    if [[ "$stopped_any" == "1" ]]; then
      for _ in {1..20}; do
        local alive=0
        while IFS= read -r pid; do
          if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            alive=1
            break
          fi
        done < "$PID_FILE"
        [[ "$alive" == "0" ]] && break
        sleep 0.1
      done
    fi

    rm -f "$PID_FILE"
    echo "Stopped Porthole demo sandbox Node processes."
  else
    echo "No running demo sandbox PIDs found."
  fi

  if docker_available; then
    if [[ -f "$COMPOSE_FILE" ]]; then
      docker compose -f "$COMPOSE_FILE" -p "$COMPOSE_PROJECT" down --remove-orphans >/dev/null 2>&1 || true
    else
      docker compose -p "$COMPOSE_PROJECT" down --remove-orphans >/dev/null 2>&1 || true
    fi
  fi
}

start_demo() {
  stop_demo >/dev/null 2>&1 || true

  rm -rf "$DEMO_ROOT"
  mkdir -p "$DEMO_ROOT/acme-web" "$DEMO_ROOT/logs" "$DEMO_ROOT/docker"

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

const port = Number(process.env.PORT || 8080);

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
}

const server = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify({ ok: true, service: 'acme-api', port }));
});

server.listen(port, '127.0.0.1', () => {
  emit(`INFO  acme-api listening on http://127.0.0.1:${port}`);
  for (const line of lines) {
    emit(line);
  }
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

  # Generate ready-to-import mprocs.yaml for Saved Projects screenshot
  cat > "$DEMO_ROOT/mprocs.yaml" <<EOF
# Generated for Porthole demo sandbox
procs:
  acme-web:
    shell: "PORT=5173 BRANCH=main node dev-server.mjs"
    cwd: "$DEMO_ROOT/acme-web"
  acme-web-billing:
    shell: "PORT=5174 BRANCH=feat/billing node dev-server.mjs"
    cwd: "$DEMO_ROOT/acme-web-billing"
  acme-api:
    shell: "PORT=8080 node api-server.mjs"
    cwd: "$DEMO_ROOT/acme-web"
EOF

  # Generate mixed structured Notes sample fixture
  cat > "$DEMO_ROOT/notes-sample.txt" <<'EOF'
{"data": [
  {"id": 1},
  {"id": 2}
]}
SELECT * FROM (SELECT id FROM users)
WHERE id = 2;
User.find({ age: { $gt: 18 } }).populate("team")
prisma.user.findMany({ where: { active: true } })
User.findAll({ where: { active: true } })
repo.findBy({ active: true })
TypeError: invalid id
    at read (api.js:12:3)
    at main (app.js:3:1)
EOF

  # Launch 3 realistic local servers across the two worktrees with isolated FD 1 stdout and FD 2 stderr
  (
    cd "$DEMO_ROOT/acme-web"
    PORT=5173 BRANCH=main exec node dev-server.mjs \
      >> "$DEMO_ROOT/logs/web-main-stdout.log" \
      2>> "$DEMO_ROOT/logs/web-main-stderr.log"
  ) &
  echo $! >> "$PID_FILE"

  (
    cd "$DEMO_ROOT/acme-web-billing"
    PORT=5174 BRANCH="feat/billing" exec node dev-server.mjs \
      >> "$DEMO_ROOT/logs/web-billing-stdout.log" \
      2>> "$DEMO_ROOT/logs/web-billing-stderr.log"
  ) &
  echo $! >> "$PID_FILE"

  (
    cd "$DEMO_ROOT/acme-web"
    PORT=8080 exec node api-server.mjs \
      >> "$DEMO_ROOT/logs/api-stdout.log" \
      2>> "$DEMO_ROOT/logs/api-stderr.log"
  ) &
  echo $! >> "$PID_FILE"

  # Stage Docker Compose fixture (postgres, redis, web) with conflict-safe host port binding
  PG_PORT="$(pick_free_port 5432 5433 15432)"
  REDIS_PORT="$(pick_free_port 6379 6380 16379)"
  NGINX_PORT="$(pick_free_port 8088 8089 18088)"

  cat > "$COMPOSE_FILE" <<EOF
services:
  postgres:
    image: postgres:16-alpine
    environment:
      POSTGRES_USER: porthole
      POSTGRES_PASSWORD: demo_password
      POSTGRES_DB: acme_dev
    ports:
      - "${PG_PORT}:5432"
  redis:
    image: redis:7-alpine
    ports:
      - "${REDIS_PORT}:6379"
  web:
    image: nginx:alpine
    ports:
      - "${NGINX_PORT}:80"
EOF

  DOCKER_STATUS="skipped (Docker/OrbStack daemon is offline)"
  if docker_available; then
    if docker compose -f "$COMPOSE_FILE" -p "$COMPOSE_PROJECT" up -d >/dev/null 2>&1; then
      DOCKER_STATUS="running (postgres :${PG_PORT}, redis :${REDIS_PORT}, web :${NGINX_PORT})"
    else
      DOCKER_STATUS="warning (docker compose up failed — check 'docker compose -f $COMPOSE_FILE -p $COMPOSE_PROJECT up -d')"
    fi
  fi

  sleep 0.6
  echo "Porthole demo sandbox started:"
  echo "  • acme-web (main)         → http://localhost:5173 (stdout: $DEMO_ROOT/logs/web-main-stdout.log)"
  echo "  • acme-web (feat/billing) → http://localhost:5174 (stdout: $DEMO_ROOT/logs/web-billing-stdout.log)"
  echo "  • acme-api (main)         → http://localhost:8080 (stdout: $DEMO_ROOT/logs/api-stdout.log)"
  echo "  • mprocs.yaml fixture     → $DEMO_ROOT/mprocs.yaml"
  echo "  • Notes sample fixture    → $DEMO_ROOT/notes-sample.txt"
  echo "  • Docker Compose stack    → $DOCKER_STATUS"
  if [[ "$DOCKER_STATUS" == skipped* ]]; then
    echo ""
    echo "Notice: Start Docker Desktop or OrbStack and re-run './scripts/demo-sandbox.sh start'"
    echo "to populate the Porthole DB tab (postgres, redis) and Docker tab (porthole-demo) for screenshots."
  fi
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
