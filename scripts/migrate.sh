#!/usr/bin/env bash
# Applies every SQL file in db/migrations in order. Migrations must be idempotent
# (CREATE ... IF NOT EXISTS etc.) - fresh databases also get them via initdb.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; set +a
for f in db/migrations/*.sql; do
  echo "applying $f"
  docker compose exec -T db psql -v ON_ERROR_STOP=1 -q -U "${POSTGRES_USER:-insider}" -d "${POSTGRES_DB:-insider}" < "$f"
done
