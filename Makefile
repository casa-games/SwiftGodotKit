.DEFAULT_GOAL := help
export PATH := /opt/homebrew/bin:$(PATH)
PYTHON = python3.15
ifndef GODOT_BIN
export GODOT_BIN := $(shell PATH="/opt/homebrew/bin:$$PATH" $(PYTHON) -IB ../GodotApple/scripts/editor.py path)
endif
export JOBS ?= 4
.PHONY: help doctor inventory outdated update report test runtime stage verify verify-modern engine-source verify-clean verify-stack release-check verify-host verify-bridge probe-metal

help:
	@echo 'doctor  inventory  outdated  update  report  test  runtime  stage  probe-metal  verify-bridge  review-runtime  verify-host  verify  verify-modern  verify-stack  engine-source  verify-clean  release-check  upstream-status  upstream-diff'

doctor:
	$(PYTHON) -IB ../GodotApple/scripts/editor.py verify
	$(MAKE) -C ../GodotApple doctor
	$(MAKE) -C ../SwiftGodot toolchain
	$(PYTHON) -IB scripts/maintenance.py doctor
	../SwiftGodot/scripts/check-engine-api --godot "$(GODOT_BIN)"

inventory outdated update report:
	@$(PYTHON) -IB scripts/maintenance.py $@ $(if $(GAME_ROOT),--game "$(GAME_ROOT)")

test:
	$(PYTHON) -EBs -m unittest discover -s Tests/Staging -v

# GodotApple validates its keyed artifact before returning on a cache hit.
runtime:
	$(MAKE) -C ../GodotApple build
	scripts/stage-runtime.sh

stage:
	$(MAKE) -C ../GodotApple verify-artifact
	scripts/stage-runtime.sh

probe-metal:
	$(MAKE) -C ../GodotApple probe-metal
	scripts/probe-metal

verify-bridge:
	scripts/test-bridge

.PHONY: verify-package verify-signal verify-demo
verify-package:
	scripts/check-ios.sh

verify-signal:
	Examples/AppleHost/verify.sh

verify-demo:
	$(MAKE) -C Samples/AxolotlDemo build-ios-simulator

verify-host: test
	scripts/stage-runtime.sh --check
	$(MAKE) verify-package
	$(MAKE) verify-signal
	$(MAKE) verify-demo

# The coordinated release lane exercises identical bindings on both editors.
# The mobile archives remain the normal GodotApple build.
verify verify-modern: doctor
	$(MAKE) -C ../GodotApple test
	$(MAKE) -C ../GodotApple verify
	$(MAKE) -C ../GodotApple test-gles
	$(MAKE) -C ../GodotApple test-abi GODOT_BIN="$(GODOT_BIN)"
	$(MAKE) -C ../SwiftGodot $@
	$(MAKE) -C ../SwiftGodot build-docs
	$(MAKE) verify-bridge
	@if [ "$@" = verify-modern ]; then \
	    strict=$$($(MAKE) --no-print-directory -s -C ../GodotApple strict-path) && \
	    $(MAKE) verify-bridge GODOT_BIN="$$strict"; \
	fi
	$(MAKE) verify-host

# Keep the normal lane incremental. The release proof must start with fresh sources.
verify-stack:
	$(MAKE) -C ../GodotApple editor
	$(MAKE) runtime
	$(MAKE) verify

engine-source:
	@$(PYTHON) -IB scripts/release.py source

verify-clean:
	@$(PYTHON) -IB scripts/release.py clean $(if $(filter 1,$(LIVE)),--live)

release-check:
	@$(PYTHON) -IB scripts/release.py check $(if $(RELEASE_TAG),--tag "$(RELEASE_TAG)") $(if $(GAME_ROOT),--game "$(GAME_ROOT)")

.PHONY: upstream-status upstream-diff
upstream-status upstream-diff:
	@$(PYTHON) -IB scripts/upstream.py $(@:upstream-%=%) $(if $(filter 1,$(LIVE)),--live) $(if $(filter 1,$(JSON)),--json) \
	    $(if $(GAME_ROOT),--game "$(GAME_ROOT)") $(if $(GODOT_SOURCE),--godot-source "$(GODOT_SOURCE)")

.PHONY: review-runtime
review-runtime:
	$(PYTHON) -IB scripts/review_runtime.py
