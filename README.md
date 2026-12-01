# Stock Insider

Shows which listed companies have executives, directors and major owners buying their own
stock. Several insiders buying on the open market around the same time is the main signal.
Markets: **US** (SEC Form 4) and **Sweden** (Finansinspektionen's insider register).

```
jobs/us/        Zig   SEC EDGAR Form 4 ingester (one job per market)
jobs/se/        Zig   Finansinspektionen Insynsregistret ingester
backend/        Zig   read-only JSON API (Postgres builds the JSON)
shared/         Zig   libpq bindings, rate-limited HTTP client, CSV reader, dates
frontend/       Next.js 16 app (App Router, Cache Components, Tailwind)
db/migrations/  SQL schema shared by all markets
infrastructure/ Terraform: Hetzner server + firewall + data volume (state in Object Storage)
deploy/         crontab for the market jobs (installed on every deploy)
.github/        CI, Terraform plan on PRs, build + deploy pipeline
docker-compose.yml, Caddyfile, scripts/   production stack and deploy scripts
```

## Development

The whole stack runs locally in Docker using `docker-compose.dev.yml`, with `make` shortcuts.
No `.env` file or other configuration is needed to get started.

### Prerequisites

| Tool | Needed for |
|---|---|
| Docker with Compose v2 | running the dev stack (required) |
| GNU Make | the shortcuts below (optional, every target is a plain `docker compose` command) |
| Zig 0.17.1 + libpq (`postgresql-libs` / `libpq-dev`) | `make test`, editor tooling, running Zig code outside Docker |
| Node 24+ | running the frontend outside Docker, editor type-checking |

On Linux your user must be allowed to use Docker (`sudo usermod -aG docker $USER`, then log in again).

### Quick start

```sh
make dev        # build and start Postgres, migrations, API and the Next.js dev server
make seed-se    # load 30 days of Swedish insider trades (~1 min, no config needed)
SEC_USER_AGENT="Your Name you@example.com" make seed-us   # 3 days of US filings (~5 min)
```

Open http://localhost:3000. The first `make dev` takes a few minutes: it downloads Zig and
builds the API image, and `npm install` runs inside the web container.

### Services

| Service | URL / port | Notes |
|---|---|---|
| `web` | http://localhost:3000 | Next.js dev server. `frontend/` is bind-mounted, so edits hot reload |
| `api` | http://localhost:8080 | Zig API, built from `backend/Dockerfile`. Try http://localhost:8080/api/stats |
| `db` | `localhost:5432` | Postgres 17. Database, user and password are all `insider`. Data lives in the `db-data` volume |
| `migrate` | – | Runs every file in `db/migrations` on each `up`, then exits. The API waits for it |
| `job-us`, `job-se` | – | Market jobs. Run them on demand: `docker compose -f docker-compose.dev.yml run --rm job-se --days 7` |

Connection string from the host: `postgresql://insider:insider@localhost:5432/insider`.

### Make targets

| Command | What it does |
|---|---|
| `make dev` | build and start `db`, `migrate`, `api` and `web` in the background |
| `make logs` | follow the API and web logs |
| `make api` | rebuild and restart the API after changing Zig code in `backend/` or `shared/` |
| `make seed-se` | rebuild and run the Sweden job for the last 30 days |
| `make seed-us` | rebuild and run the US job for the last 3 days (needs `SEC_USER_AGENT`) |
| `make psql` | open a `psql` shell in the database |
| `make test` | run the Zig unit tests of `shared`, `jobs/us`, `jobs/se` and `backend` (local Zig) |
| `make down` | stop everything and keep the data |
| `make reset` | stop everything and delete the database and frontend caches |

### Everyday workflow

- **Frontend (`frontend/`):** edit and save, and the browser reloads. After changing
  `package.json`, run `docker compose -f docker-compose.dev.yml restart web` (it runs
  `npm install` on start). The frontend talks to the API server-side through `API_URL`
  (`http://api:8080` inside Compose).
- **API (`backend/`, `shared/`):** Zig is compiled into the image, so run `make api` after
  changes. Each endpoint's SQL is in `backend/src/queries.zig`, and every query returns one JSON value.
- **Jobs (`jobs/<market>/`):** `make seed-se` / `make seed-us` rebuild the job before running it.
  To pass other options, call Compose directly, for example
  `docker compose -f docker-compose.dev.yml run --rm --build job-us --from 2026-11-02 --to 2026-11-06`.
  For quick parser work without a database, run the job locally with `--dry-run` or `--file`
  (see the job sections below).
- **Schema (`db/migrations/`):**
  1. Add a new numbered file, e.g. `003_something.sql`.
  2. Make it idempotent (`CREATE ... IF NOT EXISTS`, `ADD COLUMN IF NOT EXISTS`,
     `INSERT ... ON CONFLICT`), because it runs on every start.
  3. Apply it with `make dev` (or `docker compose -f docker-compose.dev.yml up migrate`).
  4. Production gets it through `scripts/migrate.sh`, which `deploy.sh` runs.

### Configuration

All settings have defaults. Set them in your shell, or in a `.env` file next to `docker-compose.dev.yml`.

| Variable | Default | Purpose |
|---|---|---|
| `SEC_USER_AGENT` | empty | Required by the SEC for `job-us`: `"Your Name you@example.com"` |
| `FI_USER_AGENT` | `stock-insider-dev/0.1` | User-Agent for requests to Finansinspektionen |
| `DB_PORT` / `API_PORT` / `WEB_PORT` | `5432` / `8080` / `3000` | Host ports, change them if one is taken |
| `WATCHPACK_POLLING` | `false` | Set to `true` if hot reload misses changes (macOS/Windows file sharing) |

### Tests

```sh
make test                                  # all Zig unit tests (parsers, CSV/XML, dates, routing)
cd frontend && npx next build && npx eslint   # type-check, build and lint the frontend
```

The Zig tests use real SEC and FI files in `jobs/*/src/testdata/` and don't need a database.

### Running without Docker

Use any local Postgres, for example the `db` service on its own: `docker compose -f docker-compose.dev.yml up -d db migrate`.

```sh
export DATABASE_URL=postgresql://insider:insider@localhost:5432/insider
(cd jobs/se && zig build run -- --days 10)
(cd backend && zig build run)                                          # :8080
(cd frontend && npm install && API_URL=http://localhost:8080 npm run dev)   # :3000
```

### Troubleshooting

| Symptom | Fix |
|---|---|
| `permission denied ... docker.sock` | Add your user to the `docker` group and log in again |
| `port is already allocated` | Another service uses 5432/8080/3000. Set `DB_PORT`, `API_PORT` or `WEB_PORT` |
| `job-us` exits with `missing required environment variable SEC_USER_AGENT` | Set `SEC_USER_AGENT="Your Name you@example.com"` |
| `403 ... check the User-Agent` from the US job | The SEC rejects generic User-Agents. Use a real name and email |
| Pages show "Couldn't reach the API" | Run `make logs`. The API retries the database for about 60 s on start, then exits |
| Errors about missing tables or columns | A migration failed. Check `docker compose -f docker-compose.dev.yml logs migrate`, or run `make reset` |
| Hot reload doesn't pick up changes | Set `WATCHPACK_POLLING=true` and run `make dev` again |

### Dev vs. production

`docker-compose.dev.yml` is for your machine only. It has fixed credentials, exposed ports,
the Next.js dev server and no TLS. `docker-compose.yml` is the production stack used on
Hetzner: Caddy with automatic HTTPS, a production Next.js build, data on the attached volume,
and a `.env` file with real secrets is required (see [CI/CD](#cicd-github-actions)).

## How the US job works

1. Downloads the SEC daily form index `edgar/daily-index/YYYY/QTRn/form.YYYYMMDD.idx`.
2. Picks the unique Form `4` / `4/A` filings and fetches each full submission `.txt`.
   Requests are rate-limited to 8/s, below SEC's 10/s limit.
3. Parses the embedded ownership XML: issuer, reporting owners and roles, and every
   non-derivative and derivative transaction.
4. Stores everything in one database transaction per filing. Each fully processed day
   is recorded in `job_runs`, so re-running the job is cheap and safe.

```sh
cd jobs/us
zig build test
SEC_USER_AGENT="Your Name you@example.com" zig build run -- --dry-run --days 2 --limit 10
DATABASE_URL=postgresql://insider:insider@localhost:5432/insider \
SEC_USER_AGENT="Your Name you@example.com" zig build run -- --days 30
```

Options: `--days N` (default 5), `--from/--to YYYY-MM-DD`, `--limit N`, `--force`,
`--dry-run`, `--file submission.txt`.

## How the Sweden job works

FI publishes EU MAR article 19 notices from PDMRs (executives, board members) and their
closely associated persons (spouses, holding companies). The job:

1. Downloads FI's CSV export a week at a time (UTF-16LE, `;`-separated, decimal commas).
   The export stops at 1000 rows, so a window that reaches the cap is split in half. A single
   day that hits the cap is skipped rather than stored partially; busy days have 50–100 rows.
2. Keeps only `Status = Aktuell` rows. FI marks superseded rows `Reviderad` and withdrawn
   rows `Makulerad`.
3. Groups rows into notices (same publication time, issuer LEI, notifier and PDMR).
4. **Replaces each publication day atomically.** The export has no notice ids, and FI revises
   notices after publication. Every run re-syncs the last 7 days (`--days N`).

Mapping to the shared codes:

| FI `Karaktär` | code | counts as buying? |
|---|---|---|
| Förvärv (not share programme) | `P` | yes |
| Förvärv / Teckning in a share programme, Tilldelning | `A` | no |
| Teckning (subscription in a share issue) | `T` | no, shown separately |
| Avyttring | `S` | |
| Lösen ökning / minskning | `M` | |
| Interntransaktion, Pantsättning, Lån, … | `J` | |

Shares, BTA and BTU (paid subscribed shares/units) are non-derivative. Options, warrants and
swaps are stored as derivatives. Companies are keyed by LEI.

FI publishes **names only**, so Swedish insiders are keyed by a normalised name. Two people
with the same name are merged.

Amounts are kept in their reported currency (`transactions.currency`). Top-buys and company
totals only sum the market's own currency (USD for US, SEK for SE). The occasional CAD/CHF
trade on a Swedish listing still appears in the feeds.

```sh
cd jobs/se
zig build test
zig build run -- --dry-run --days 14
DATABASE_URL=postgresql://insider:insider@localhost:5432/insider zig build run -- --days 365   # backfill
```

## API

| Endpoint | |
|---|---|
| `GET /api/top-buys?market=US&days=30&min_value=0&min_buyers=1&limit=50` | Companies ranked by insider buying |
| `GET /api/transactions?market=&code=P&company_id=&insider_id=&days=&min_value=&limit=&offset=` | Transaction feed |
| `GET /api/companies/{id}` | Company, 12-month summary, monthly buy/sell, insiders |
| `GET /api/insiders/{id}` | Insider and the companies they trade |
| `GET /api/search?q=` | Ticker / company / insider search |
| `GET /api/markets` | Markets with currency and source |
| `GET /api/stats`, `GET /api/health` | |

Score = `distinct buyers × 2 + ln(1 + total $ / 100k) + 2 if CEO/CFO/President (1 if other officer)`.
Only open-market purchases (code `P`) count. US Form 4/A amendments are excluded.

## CI/CD (GitHub Actions)

| Workflow | Trigger | What it does |
|---|---|---|
| `ci.yml` | pull requests, pushes to other branches | Zig tests and release builds (all 4 projects), frontend lint and build, `terraform fmt`/`validate`, compose validation, ShellCheck |
| `terraform-plan.yml` | pull requests touching `infrastructure/` | `terraform plan` against the real state, posted as a PR comment |
| `deploy.yml` | push to `dev` (the main branch), or run manually | the pipeline below |

The deploy pipeline on `dev`:

```
changes ─► CI ─┬─► terraform apply           (only if infrastructure/ changed)
               └─► build & push 4 images     (only if app code changed: backend, shared, jobs,
                   to ghcr.io/<owner>/<repo>  frontend, db, deploy, scripts, compose, Caddyfile)
                          │
                          ▼
                  deploy over SSH: write .env from secrets, upload compose/Caddyfile/migrations/
                  scripts/crontab, pull images, start db, migrate, start everything,
                  install deploy/crontab, smoke test /api/health and /
```

- **Ordering:** if one push changes both infrastructure and code, Terraform runs first. A
  newly created server is provisioned and deployed in the same run: the pipeline waits for
  SSH and cloud-init.
- **Concurrency:** deploys are serialised (`concurrency: production`), so two runs never touch
  Terraform state or the server at once.
- **Images:** tagged with the commit SHA and `latest`. The server's `.env` pins `IMAGE_TAG` to
  the SHA. A run that only changes infrastructure keeps the image tag the server already runs.
- **Rollback:** open an earlier successful *Deploy* run and choose *Re-run all jobs*. Old images
  are pruned from the server after 7 days but remain in GHCR.
- **Manual run:** Actions → *Deploy* → *Run workflow*, choosing whether to run `terraform apply`
  and/or rebuild all images.

### One-time setup

1. **Hetzner Cloud API token** (Cloud Console → project → Security → API tokens, read and write).
2. **Terraform state bucket:** create a bucket in Hetzner Object Storage, e.g.
   `stock-insider-tfstate` in `fsn1`, plus S3 credentials for it. Turning on versioning lets
   you recover old state.
3. **Deploy SSH key** for GitHub Actions:
   ```sh
   ssh-keygen -t ed25519 -N "" -C github-actions-deploy -f deploy_key
   ```
4. **GitHub secrets and variables** (Settings → Secrets and variables → Actions):

   | Name | Kind | Value |
   |---|---|---|
   | `HCLOUD_TOKEN` | secret | Hetzner API token |
   | `TF_STATE_ACCESS_KEY` / `TF_STATE_SECRET_KEY` | secret | Object Storage credentials |
   | `TF_STATE_BUCKET` | variable | `stock-insider-tfstate` |
   | `TF_STATE_ENDPOINT` | variable | `https://fsn1.your-objectstorage.com` (your bucket's location) |
   | `DEPLOY_SSH_PRIVATE_KEY` | secret | contents of `deploy_key` |
   | `SSH_PUBLIC_KEYS` | variable | JSON list: `["ssh-ed25519 AAAA... you@laptop", "<contents of deploy_key.pub>"]` |
   | `POSTGRES_PASSWORD` | secret | long random string (no single quotes) |
   | `SEC_USER_AGENT` | secret | `Your Name you@example.com` |
   | `SITE_ADDRESS` | variable, optional | your domain for HTTPS, e.g. `insider.example.com`. Unset means plain HTTP on the IP |
   | `HCLOUD_LOCATION`, `HCLOUD_SERVER_TYPE`, `FI_USER_AGENT` | variable, optional | defaults: `nbg1`, `cx23`, `stock-insider/0.1` |

   With the GitHub CLI:
   ```sh
   gh secret set HCLOUD_TOKEN
   gh secret set DEPLOY_SSH_PRIVATE_KEY < deploy_key
   gh variable set SSH_PUBLIC_KEYS --body "[\"$(cat ~/.ssh/id_ed25519.pub)\", \"$(cat deploy_key.pub)\"]"
   # ...and the rest from the table
   ```
5. **Environment:** create a GitHub environment named `production` (Settings → Environments).
   Add required reviewers if applies and deploys should wait for approval. Secrets can live at
   repository or environment level, but `terraform-plan.yml` (on PRs) only sees repository-level ones.
6. **First deploy:** Actions → *Deploy* → *Run workflow* with *Run terraform apply* checked.
   This creates the server, firewall and data volume, then deploys. Afterwards, point your
   domain's A/AAAA records at the server IP (shown in the run log and the environment URL).
7. **Backfill once:**
   ```sh
   ssh root@<ip> 'cd /opt/stock-insider && docker compose run --rm job-us --days 90'   # ~1.5 min per day
   ssh root@<ip> 'cd /opt/stock-insider && docker compose run --rm job-se --days 365'  # ~5 min in total
   ```

### Running Terraform locally

State is remote, so your machine and CI share it:

```sh
cd infrastructure
cp backend.hcl.example backend.hcl                 # bucket + endpoint
export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=...   # Object Storage keys
export TF_VAR_hcloud_token=...
cp terraform.tfvars.example terraform.tfvars       # SSH keys etc.
terraform init -backend-config=backend.hcl         # add -migrate-state if you have a local terraform.tfstate
terraform plan
```

Notes:
- **Server changes:** `user_data`, `image` and `ssh_keys` are only read when the server is
  created; changes to them don't rebuild a running server. Add SSH keys to
  `/root/.ssh/authorized_keys` by hand.
- **Data volume:** it has `prevent_destroy`, so Terraform refuses to delete your database.
- **SSH access:** stays open to the internet by default (key-only, fail2ban), because
  GitHub-hosted runners deploy from changing IPs.

### Job schedules

Cron entries live in `deploy/crontab` and are installed on every deploy (UTC):
`job-us` at 04:15 and 12:15, `job-se` every 3 hours. Logs are in
`/var/log/stock-insider-job-*.log` on the server.

### Manual deploy (without GitHub Actions)

`./scripts/deploy.sh <ip>` rsyncs the repository and builds the images on the server.
It expects `/opt/stock-insider/.env` to exist (see `.env.example`, use `DATA_DIR=/mnt/data`).

## Adding a market

1. Copy `jobs/se` (CSV source) or `jobs/us` (per-filing documents) to `jobs/<market>`, then
   replace the source module and set `store.market`. Add the market to the `markets` table in
   a new migration.
2. Add a `job-<market>` service to `docker-compose.yml` and `docker-compose.dev.yml`, a cron
   line to `deploy/crontab`, and a matrix entry to the `images` job in `.github/workflows/deploy.yml`.
3. The API and frontend take `market=` already. Transaction codes other than P/S should be
   mapped onto the same codes so scoring keeps working.
