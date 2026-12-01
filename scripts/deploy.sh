#!/usr/bin/env bash
# Manual deploy without GitHub Actions: syncs the repo, builds images ON the server.
#   ./scripts/deploy.sh <server-ip>
# Normally deploys happen from GitHub Actions (.github/workflows/deploy.yml).
# The server needs /opt/stock-insider/.env (see .env.example); CI writes it from secrets.
set -euo pipefail
cd "$(dirname "$0")/.."
SERVER="${1:-${SERVER:?usage: deploy.sh <server-ip>}}"
REMOTE=/opt/stock-insider

rsync -az --delete \
  --exclude .git --exclude .github --exclude .env --exclude 'data/' \
  --exclude node_modules --exclude .next \
  --exclude zig-out --exclude .zig-cache \
  --exclude .terraform --exclude '*.tfstate*' --exclude '*.tfvars' --exclude backend.hcl \
  ./ "root@${SERVER}:${REMOTE}/"

ssh "root@${SERVER}" "BUILD=1 ${REMOTE}/scripts/server-deploy.sh"
