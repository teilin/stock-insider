# Local development shortcuts (see docker-compose.dev.yml)
DEV := docker compose -f docker-compose.dev.yml

.PHONY: dev down reset logs api seed-se seed-us psql test

dev:            ## start db, migrations, api and web (hot reload)
	$(DEV) up --build -d
	@echo "web: http://localhost:3000   api: http://localhost:8080"

down:           ## stop the stack (keeps data)
	$(DEV) --profile jobs down

reset:          ## stop and delete all dev data
	$(DEV) --profile jobs down -v

logs:
	$(DEV) logs -f api web

api:            ## rebuild and restart the API after Zig changes
	$(DEV) up -d --build api

seed-se:        ## load 30 days of Swedish data (no config needed)
	$(DEV) run --rm --build job-se --days 30

seed-us:        ## load 3 days of US data (needs SEC_USER_AGENT="Name email")
	$(DEV) run --rm --build job-us --days 3

psql:
	$(DEV) exec db psql -U insider -d insider

test:           ## run all Zig unit tests
	cd shared && zig build test
	cd jobs/us && zig build test
	cd jobs/se && zig build test
	cd backend && zig build test
