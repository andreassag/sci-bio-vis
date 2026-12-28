.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash

COMPOSE_FILE := docker/docker-compose.yml
BAKE_FILE    := docker/docker-bake.hcl
INKSCAPE_IMG := sci-bio-vis/inkscape-mcp:dev
BIOCARTOON_IMG := sci-bio-vis/biocartoon-mcp:dev

.PHONY: help validate test-plugin test-installer test-smoke test \
        build build-inkscape build-biocartoon bake-print test-docker \
        up down logs ps sync sync-sample shell-inkscape shell-biocartoon \
        act-validate act-docker act-installer act

help: ## Show available targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

validate: ## Validate JSONs, plugin manifest, SVG, workflows, ShellCheck, and Docker configs
	python3 -m json.tool mcp.json > /dev/null
	python3 -m json.tool plugin/plugin.json > /dev/null
	python3 -c "import glob, yaml; [yaml.safe_load(open(f)) for f in sorted(glob.glob('.github/workflows/*.yml'))]"
	python3 -c "import xml.etree.ElementTree as ET; ET.parse('plugin/assets/logo.svg'); ET.parse('plugin/skills/sci-bio-illustration/resources/bioinfo_template.svg')"
	bash -n scripts/install.sh
	shellcheck --shell=bash scripts/install.sh
	@if command -v docker >/dev/null 2>&1; then \
		docker compose -f $(COMPOSE_FILE) --env-file docker/.env.example config --quiet; \
		docker buildx bake -f $(BAKE_FILE) --print > /dev/null; \
		echo "[OK] Docker Compose & Bake configs valid"; \
	else \
		echo "[INFO] docker not installed locally; skipping compose/bake validation"; \
	fi
	@echo "[OK] All static validations passed"

test-plugin: ## Run check_credits_and_bbox.py pass & failure tests
	python3 plugin/skills/sci-bio-illustration/scripts/check_credits_and_bbox.py \
		--svg plugin/skills/sci-bio-illustration/resources/bioinfo_template.svg --no-credits
	@echo "[OK] Plugin QA script passed"

test-installer: ## Run isolated temp-HOME tests for scripts/install.sh
	@set -euo pipefail; \
	TMP_ROOT="$$(mktemp -d)"; trap 'rm -rf "$$TMP_ROOT"' EXIT; \
	FAKE_HOME="$$TMP_ROOT/home"; PROJ="$$TMP_ROOT/project"; WS="$$TMP_ROOT/ws"; CACHE="$$TMP_ROOT/cache"; BIN="$$TMP_ROOT/bin"; \
	mkdir -p "$$FAKE_HOME/.gemini/config" "$$PROJ" "$$WS" "$$CACHE" "$$BIN"; \
	printf '#!/usr/bin/env bash\necho Inkscape 1.4.0\n' > "$$BIN/inkscape"; \
	printf '#!/usr/bin/env bash\nexit 0\n' > "$$BIN/uvx"; \
	printf '#!/usr/bin/env bash\nif [[ "$${1:-}" == "compose" && "$${2:-}" == "version" ]]; then echo Docker Compose v2.29.0; fi\nexit 0\n' > "$$BIN/docker"; \
	chmod +x "$$BIN/inkscape" "$$BIN/uvx" "$$BIN/docker"; \
	HOME="$$FAKE_HOME" PATH="$$BIN:$$PATH" bash scripts/install.sh --help >/dev/null; \
	HOME="$$FAKE_HOME" PATH="$$BIN:$$PATH" bash scripts/install.sh --mode hybrid --scope global --workspace-dir "$$WS" --asset-cache-dir "$$CACHE" --source-dir . --yes --dry-run >/dev/null; \
	test ! -f "$$FAKE_HOME/.gemini/config/mcp_config.json"; \
	printf '{"mcpServers":{"existing":{"command":"echo","args":["hi"]}}}\n' > "$$FAKE_HOME/.gemini/config/mcp_config.json"; \
	HOME="$$FAKE_HOME" PATH="$$BIN:$$PATH" bash scripts/install.sh --mode hybrid --scope global --workspace-dir "$$WS" --asset-cache-dir "$$CACHE" --source-dir . --yes --skip-verify >/dev/null; \
	test -f "$$FAKE_HOME/.gemini/config/plugins/sci-bio-vis/plugin.json"; \
	test -f "$$FAKE_HOME/.mcp/sci-bio-vis/docker-compose.yml"; \
	HOME="$$FAKE_HOME" python3 -c 'import json, os; d=json.load(open(os.path.expanduser("~/.gemini/config/mcp_config.json")))["mcpServers"]; assert "existing" in d and "inkscape-mcp" in d and d["biocartoon-mcp"]["serverUrl"]=="http://127.0.0.1:8080/mcp", d'; \
	touch "$$WS/keep.svg" "$$CACHE/keep.svg"; \
	HOME="$$FAKE_HOME" PATH="$$BIN:$$PATH" bash scripts/install.sh --uninstall --scope global --yes >/dev/null; \
	test ! -d "$$FAKE_HOME/.gemini/config/plugins/sci-bio-vis"; \
	test ! -d "$$FAKE_HOME/.mcp/sci-bio-vis"; \
	test -f "$$WS/keep.svg" && test -f "$$CACHE/keep.svg"; \
	echo "[OK] Installer tests passed"

test-smoke: ## Run native Inkscape MCP headless smoke test
	python3 scripts/test_headless_smoke.py

test: validate test-plugin test-installer ## Run all local validations and tests

build-inkscape: ## Build local Inkscape MCP container (debian:trixie-slim)
	docker build -t $(INKSCAPE_IMG) docker/inkscape

build-biocartoon: ## Build local BioCartoon MCP container (alpine:3.21)
	docker build -t $(BIOCARTOON_IMG) docker/biocartoon

build: build-inkscape build-biocartoon ## Build both local containers

bake-print: ## Print resolved multi-arch tags from docker/docker-bake.hcl
	docker buildx bake -f $(BAKE_FILE) --print

test-docker: build ## Build and smoke-test both containers locally
	docker run --rm --entrypoint inkscape $(INKSCAPE_IMG) --version
	docker run --rm $(INKSCAPE_IMG) --help
	docker run --rm $(BIOCARTOON_IMG) --version
	docker run --rm $(BIOCARTOON_IMG) mcp --help
	docker images --format "table {{.Repository}}:{{.Tag}}\t{{.Size}}" | grep "sci-bio-vis/"

up: ## Start biocartoon-mcp HTTP server in background via docker compose
	docker compose -f $(COMPOSE_FILE) up -d biocartoon-mcp

down: ## Stop docker compose services
	docker compose -f $(COMPOSE_FILE) down

logs: ## Follow biocartoon-mcp logs
	docker compose -f $(COMPOSE_FILE) logs -f biocartoon-mcp

ps: ## Show compose service status
	docker compose -f $(COMPOSE_FILE) ps

sync: ## Run full BioCartoon SVG + SQLite mirror into asset-cache
	docker compose -f $(COMPOSE_FILE) --profile sync run --rm biocartoon-sync

sync-sample: ## Warm BioCartoon cache with first 50 icons (--limit 50)
	BIOCARTOON_SYNC_ARGS="--limit 50" docker compose -f $(COMPOSE_FILE) --profile sync run --rm biocartoon-sync

shell-inkscape: ## Open a debugging shell inside inkscape-mcp container
	docker run --rm -it --entrypoint bash $(INKSCAPE_IMG)

shell-biocartoon: ## Open a debugging shell inside biocartoon-mcp container
	docker run --rm -it --entrypoint sh $(BIOCARTOON_IMG)

act-validate: ## Run CI validate job locally with gh act
	gh act -j validate

act-docker: ## Run CI docker-test job locally with gh act
	gh act -j docker-test

act-installer: ## Run CI installer-test job locally with gh act
	gh act -j installer-test

act: ## Run full CI workflow locally with gh act
	gh act
