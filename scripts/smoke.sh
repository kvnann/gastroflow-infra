#!/usr/bin/env bash
# Starts the stack and verifies it. Pass --app to also check the API (profile "app").
set -euo pipefail

cd "$(dirname "$0")/.."

fail() {
  echo "smoke: FAIL - $*" >&2
  exit 1
}

with_app=0
for arg in "$@"; do
  case "$arg" in
    --app) with_app=1 ;;
    *) fail "unknown argument: $arg" ;;
  esac
done

back_dir=../gastroflow-back
[ -f "$back_dir/db/bootstrap/001_roles.sql" ] || fail "sibling repository gastroflow-back not found at $back_dir (clone it next to gastroflow-infra)"
scheduler_dir=../gastroflow-scheduler
if [ "$with_app" -eq 1 ]; then
  [ -f "$scheduler_dir/Dockerfile" ] || fail "sibling repository gastroflow-scheduler not found at $scheduler_dir (clone it next to gastroflow-infra)"
fi
[ -f compose.yaml ] || fail "compose.yaml not found"
[ -f .env ] || fail ".env not found (cp .env.example .env)"
if [ "$with_app" -eq 1 ] && [ -z "${NODE_AUTH_TOKEN:-}" ]; then
  fail "NODE_AUTH_TOKEN is not set (GitHub token with read:packages, needed to build ../gastroflow-back)"
fi

if [ "$with_app" -eq 1 ]; then
  docker compose --profile app up -d --wait --build || fail "docker compose up failed"
else
  docker compose up -d --wait || fail "docker compose up failed"
fi

roles=$(docker compose exec -T postgres psql -U postgres -d gastroflow -Atc \
  "select string_agg(rolname, ',' order by rolname) from pg_roles where rolname like 'gastroflow_%'") \
  || fail "could not query postgres roles"
[ "$roles" = "gastroflow_app,gastroflow_migrator,gastroflow_platform" ] || fail "roles missing: $roles"

pong=$(docker compose exec -T redis redis-cli ping) || fail "could not query redis"
[ "$pong" = "PONG" ] || fail "redis not responding"

curl -fsS http://127.0.0.1:9000/minio/health/live >/dev/null || fail "minio not live"
docker compose exec -T minio sh -c 'mc alias set local http://127.0.0.1:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" >/dev/null && mc ls local/gastroflow-exports >/dev/null' \
  || fail "minio bucket gastroflow-exports missing"

curl -fsS http://127.0.0.1:8025/ >/dev/null || fail "mailpit ui not reachable"

ps_json=$(docker compose --profile app ps --format json) || fail "could not list containers"
# Ports the image only EXPOSEs (no host mapping) appear with an empty URL.
urls=$(echo "$ps_json" | grep -o '"URL":"[^"]*"' | grep -v '"URL":""' || true)
[ -n "$urls" ] || fail "no published ports found"
if echo "$urls" | grep -v '"URL":"127.0.0.1"' >/dev/null; then
  fail "port bound to all interfaces: $(echo "$urls" | grep -v '"URL":"127.0.0.1"' | sort -u | tr '\n' ' ')"
fi

if [ "$with_app" -eq 1 ]; then
  health=$(curl -fsS http://127.0.0.1:3000/health/ready) || fail "api /health/ready not reachable"
  case "$health" in
    *'"status":"ok"'*) ;;
    *) fail "api /health/ready is not ok: $health" ;;
  esac

  migrate_state=$(docker compose --profile app ps -a migrate --format '{{.State}}') || fail "could not inspect migrate"
  [ "$migrate_state" = "exited" ] || fail "migrate state is '$migrate_state', expected exited"
  migrate_exit=$(docker compose --profile app ps -a migrate --format '{{.ExitCode}}') || fail "could not inspect migrate"
  [ "$migrate_exit" = "0" ] || fail "migrate exited with code $migrate_exit"

  # The worker has no healthcheck, and the verification and reset mails go through it.
  worker_state=$(docker compose --profile app ps -a worker --format '{{.State}}') || fail "could not inspect worker"
  [ "$worker_state" = "running" ] || fail "worker state is '$worker_state', expected running"
  worker_id=$(docker compose --profile app ps -q worker) || fail "could not inspect worker"
  worker_restarts=$(docker inspect -f '{{.RestartCount}}' "$worker_id") || fail "could not inspect worker"
  [ "$worker_restarts" = "0" ] || fail "worker restarted $worker_restarts times (crash loop)"

  # Node adds a job, the Python scheduler solves it, Node sees the completed event.
  docker compose --profile app exec -T worker node dist/modules/schedule-runs/schedule-smoke.js \
    || fail "schedule generation round trip failed"
fi

echo "smoke: OK"
