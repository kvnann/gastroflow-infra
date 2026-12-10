#!/usr/bin/env bash
# Runs once, on an empty data volume only. Changed passwords need `docker compose down -v`.
set -euo pipefail

psql -v ON_ERROR_STOP=1 \
  -v migrator_password="$GF_MIGRATOR_PASSWORD" \
  -v app_password="$GF_APP_PASSWORD" \
  -v platform_password="$GF_PLATFORM_PASSWORD" \
  --username "$POSTGRES_USER" -d gastroflow -f /bootstrap/001_roles.sql
