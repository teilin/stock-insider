#!/usr/bin/env bash
# Runs ON THE SERVER from /opt/stock-insider (called by GitHub Actions and deploy.sh).
#   BUILD=1  build images locally instead of pulling them from the registry
set -euo pipefail
cd "$(dirname "$0")/.."

# A freshly created server may still be running cloud-init (Docker install, volume mount).
if command -v cloud-init >/dev/null; then cloud-init status --wait >/dev/null || true; fi

test -f .env || { echo "missing $(pwd)/.env" >&2; exit 1; }
set -a; source .env; set +a
if [ "${DATA_DIR:-}" = "/mnt/data" ] && ! mountpoint -q /mnt/data; then
  echo "/mnt/data is not mounted - refusing to start Postgres on the root disk" >&2
  exit 1
fi

if [ "${BUILD:-0}" = "1" ]; then
  docker compose --profile jobs build
else
  docker compose --profile jobs pull --quiet
fi

# Database first, then schema, then the rest.
docker compose up -d --wait db
./scripts/migrate.sh
docker compose up -d --remove-orphans

install -m 0644 deploy/crontab /etc/cron.d/stock-insider

# Keep a week of old images around for quick rollbacks.
docker image prune -af --filter "until=168h" >/dev/null || true
docker compose ps
