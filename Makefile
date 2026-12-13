.PHONY: check

# Formatting and lint, warnings as errors. Run by .githooks/pre-commit.
check:
	cargo fmt --check
	cargo clippy --all-targets -- -D warnings
	cargo clippy --test e2e -- -D warnings
