# gastroflow-infra

Local Docker Compose stack for Gastroflow development: PostgreSQL 17 with the Gastroflow
database roles, Redis 7 and Mailpit (SMTP sink with a web UI). The backend, web and mobile
apps run against it.

## Prerequisites

- Docker with Compose v2
- A checkout of `gastroflow-back` next to this repository (its `db/bootstrap/001_roles.sql`
  creates the database roles):

  ```
  parent/
  ├── gastroflow-infra/
  └── gastroflow-back/
  ```

## Usage

```sh
cp .env.example .env     # dummy local passwords; edit if you like
docker compose up -d --wait
./scripts/smoke.sh       # starts the stack if needed and verifies it

docker compose down      # stop, keep data
docker compose down -v   # stop and delete all data (re-runs role setup on next start)
```

If the first start fails (for example `gastroflow-back` is missing or the SQL is broken), the
volume is already initialised without roles: run `docker compose down -v` before retrying.

Role passwords are applied only when the Postgres volume is created. After changing a
`GF_*_PASSWORD` value in `.env`, reset with `docker compose down -v`.

## Ports

All ports are bound to `127.0.0.1` only.

| Service | Port |
|---|---|
| PostgreSQL | 5432 |
| Redis | 6379 |
| Mailpit SMTP | 1025 |
| Mailpit UI | 8025 (http://127.0.0.1:8025) |

Database `gastroflow`, roles `gastroflow_migrator`, `gastroflow_app` and
`gastroflow_platform`.
