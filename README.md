# gastroflow-infra

Local Docker Compose stack for Gastroflow development: PostgreSQL 17 with the Gastroflow
database roles, Redis 7 and Mailpit (SMTP sink with a web UI). The backend, web and mobile
apps run against it.

## Prerequisites

- Docker with Compose v2
- [lefthook](https://lefthook.dev) and [gitleaks](https://github.com/gitleaks/gitleaks) for the
  local pre-commit secret scan
- A checkout of `gastroflow-back` next to this repository (its `db/bootstrap/001_roles.sql`
  creates the database roles):

  ```
  parent/
  ├── gastroflow-infra/
  └── gastroflow-back/
  ```

## Usage

```sh
lefthook install         # once per clone: enables the pre-commit gitleaks scan
cp .env.example .env     # dummy local passwords; edit if you like
docker compose up -d --wait
./scripts/smoke.sh       # starts the stack if needed and verifies it

docker compose down      # stop, keep data
docker compose down -v   # stop and delete all data (re-runs role setup on next start)
```

If the first start fails (for example `gastroflow-back` is missing or the SQL is broken), the
volume is already initialised without roles: run `docker compose down -v` before retrying.

The `GF_*_PASSWORD` values are interpolated into connection URLs, so use letters, digits, `-`,
`_` and `.` only (for example `openssl rand -hex 24`). The dummy values in `.env.example` match
`gastroflow-back/.env.example`.

Role passwords are applied only when the Postgres volume is created. After changing a
`GF_*_PASSWORD` value in `.env`, either reset with `docker compose down -v` (deletes all data) or
re-apply the roles and keep the data. `up -d` first recreates the Postgres container so it sees the
new values; the volume stays:

```sh
docker compose up -d --wait
docker compose exec -u postgres postgres /docker-entrypoint-initdb.d/01-roles.sh
```

## Run the backend on the host

Start the stack without `--profile app` (the `api` service would also use port 3000), then follow
the backend's own README with its `.env.example` copied to `.env`:

```sh
docker compose up -d --wait
cd ../gastroflow-back
pnpm db:migrate && pnpm db:seed && pnpm dev
```

Mail is sent by the queue worker; run `pnpm start:worker` in a second terminal (see the backend
README).

## Application profile (API, worker, migrations)

The `app` profile builds `../gastroflow-back` into one image (`gastroflow-back:local`) and
runs it as three services: `migrate` (runs once and exits), `api` and `worker`. `api` starts
only after `migrate` finished successfully.

Building the image installs private `@kvnann/*` packages from GitHub Packages, so export a
GitHub token with the `read:packages` scope first. Compose passes it to the build as a build
secret; it is not stored in the image.

```sh
export NODE_AUTH_TOKEN=<github token with read:packages>
docker compose --profile app up -d --wait --build
./scripts/smoke.sh --app      # also checks /health/ready and the migrate exit code
```

Add `--build` to `up` after pulling or changing `gastroflow-back`; without it Compose reuses
the existing image and runs old code. `smoke.sh --app` always builds.

The API listens on port 3000 (readiness: `/health/ready`). Browser clients must call
`http://localhost:3000`, not `127.0.0.1`: the refresh cookie is `SameSite=Strict`, and the web dev
server (`http://localhost:5173`) and `127.0.0.1` count as different sites, so the session would be
lost on every reload. Use `127.0.0.1` for curl and the smoke test. The services run with
`NODE_ENV=test` because `production` rejects the placeholder secrets and sets secure cookies
(which break over plain http), and `development` needs a dev-only logging package that the
production image does not contain.

Seed the fictional development users (for example `mia@example.com`, password
`gastroflow-dev-1`):

```sh
docker compose --profile app run --rm --no-deps api node dist/platform/seed-cli.js
```

Physical devices cannot reach the API because every port is bound to loopback. The Android
emulator uses `http://10.0.2.2:3000` and the iOS simulator `http://localhost:3000`. An Android
phone on USB can use `adb reverse tcp:3000 tcp:3000`; a physical iPhone has no path to the local
stack.

Mail sent by the API (password reset, verification) arrives in the Mailpit UI.

The `scheduler` service (profile `app`) builds `../gastroflow-scheduler` into
`gastroflow-scheduler:local`. It is a Python worker that takes schedule generation jobs from
Redis and has no published port; it uses the image health check and gets 90 seconds to finish a
running solve on shutdown. The API and worker get the generation limits
`SCHEDULE_TIME_LIMIT_SECONDS` (60) and `SCHEDULE_RUN_TIMEOUT_SECONDS` (600).
`smoke.sh --app` also runs the backend's `schedule-smoke` script in the worker container, which
adds a job and waits for the scheduler's completed event.

MinIO provides S3-compatible object storage for payroll exports. The console is at
http://localhost:9001 (login: `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` from `.env`) and the
private bucket `gastroflow-exports` is created by the one-shot `minio-init` service (safe to
re-run). The image is a pinned community mirror because `minio/minio` is no longer published. A
host-run API uses `S3_ENDPOINT=http://localhost:9000` (no `S3_PUBLIC_ENDPOINT`), `S3_BUCKET=gastroflow-exports`,
`S3_FORCE_PATH_STYLE=true` and the MinIO root credentials as `S3_ACCESS_KEY_ID` / `S3_SECRET_ACCESS_KEY`.

## Ports

All ports are bound to `127.0.0.1` only.

| Service | Port |
|---|---|
| PostgreSQL | 5432 |
| Redis | 6379 |
| MinIO S3 / console | 9000 / 9001 (http://localhost:9001) |
| Mailpit SMTP | 1025 |
| Mailpit UI | 8025 (http://127.0.0.1:8025) |
| API (profile `app`) | 3000 (http://localhost:3000 in browsers) |

Database `gastroflow`, roles `gastroflow_migrator`, `gastroflow_app` and
`gastroflow_platform`.

## CI

GitHub Actions scans the full history with gitleaks, validates the compose file (default and
`app` profile) and runs shellcheck on the shell scripts. The smoke test is not part of CI: it
needs the backend image and a package registry token.
