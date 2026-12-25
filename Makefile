SHELL   := /bin/bash
PREFIX  ?= /usr/local
DESTDIR ?=

BINDIR := $(PREFIX)/bin
MANDIR := $(PREFIX)/share/man/man1

SCRIPT  := xeph_open.sh
MANPAGE := man/xeph_open.1

# Globs are left to the shell on purpose: an unmatched pattern is passed on
# literally, so missing test files are an error instead of being skipped.
BASH_FILES := $(SCRIPT) tests/helpers.bash tests/stubs/*
LINT_FILES := $(BASH_FILES) tests/*.bats

.DEFAULT_GOAL := help
.PHONY: help lint test test-cli test-integration check install uninstall

help: ## Show this help
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "  %-18s %s\n", $$1, $$2 }' $(firstword $(MAKEFILE_LIST))
	@echo "Variables: PREFIX (default /usr/local), DESTDIR (default empty)"

lint: ## Run bash -n and shellcheck
	set -e; for f in $(BASH_FILES); do bash -n "$$f"; done
	shellcheck $(LINT_FILES)

test: test-cli test-integration ## Run all tests

test-cli: ## Run the command line tests (no X server needed)
	bats tests/cli.bats

test-integration: ## Run the tests with real Xephyr and sshd (REQUIRE_X11=1 forbids skipping)
	bats tests/integration.bats

check: lint test ## Run lint and all tests

install: ## Install script and man page below $(DESTDIR)$(PREFIX)
	install -d "$(DESTDIR)$(BINDIR)" "$(DESTDIR)$(MANDIR)"
	install -m 0755 $(SCRIPT) "$(DESTDIR)$(BINDIR)/xeph_open.sh"
	install -m 0644 $(MANPAGE) "$(DESTDIR)$(MANDIR)/xeph_open.1"

uninstall: ## Remove the installed files
	rm -f "$(DESTDIR)$(BINDIR)/xeph_open.sh" "$(DESTDIR)$(MANDIR)/xeph_open.1"
