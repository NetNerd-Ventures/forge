.PHONY: verify lint json test

verify: lint json test

lint:
	@shellcheck $$(find . -name '*.sh' -not -path './node_modules/*')
	@echo "shellcheck ok"

json:
	@for f in $$(find . -name '*.json' -not -path './node_modules/*'); do \
	  jq empty "$$f" >/dev/null || { echo "invalid json: $$f"; exit 1; }; \
	done
	@echo "json ok"

test:
	@bash test/run.sh
