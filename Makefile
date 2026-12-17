.DEFAULT_GOAL := help
export PATH := /opt/homebrew/bin:$(CURDIR)/../SwiftGodot/.build/tools:$(PATH)
export GODOT_BIN ?= $(or $(wildcard $(CURDIR)/../SwiftGodot/.build/tools/godot),$(shell command -v godot),/Applications/Godot.app/Contents/MacOS/Godot)
export JOBS ?= 4
PYTHON = python3.15
.PHONY: help doctor inventory outdated update report test stage verify verify-modern verify-clean verify-host verify-bridge probe-metal

help:
	@echo 'doctor  inventory  outdated  update  report  test  stage  probe-metal  verify-bridge  verify-host  verify  verify-modern  verify-clean'

doctor:
	$(MAKE) -C ../GodotApple doctor
	$(MAKE) -C ../SwiftGodot toolchain
	$(PYTHON) -IB scripts/maintenance.py doctor
	../SwiftGodot/scripts/check-engine-api --godot "$(GODOT_BIN)"

inventory outdated update report:
	$(PYTHON) -IB scripts/maintenance.py $@ $(if $(GAME_ROOT),--game "$(GAME_ROOT)")

test:
	$(PYTHON) -EBs -m unittest discover -s Tests/Staging -v

stage:
	$(MAKE) -C ../GodotApple verify-artifact
	scripts/stage-runtime.sh

probe-metal:
	$(MAKE) -C ../GodotApple probe-metal
	scripts/probe-metal

verify-bridge:
	scripts/test-bridge

verify-host: test
	scripts/stage-runtime.sh --check
	scripts/check-ios.sh
	Examples/AppleHost/verify.sh
	$(MAKE) -C Samples/AxolotlDemo build-ios-simulator

# The coordinated release lane exercises identical bindings on both editors.
# The mobile archives remain the normal GodotApple build.
verify verify-modern: doctor
	$(MAKE) -C ../GodotApple test
	$(MAKE) -C ../GodotApple verify
	$(MAKE) -C ../GodotApple test-abi GODOT_BIN="$(GODOT_BIN)"
	$(MAKE) -C ../SwiftGodot $@
	$(MAKE) -C ../SwiftGodot build-docs
	$(MAKE) verify-bridge
	@if [ "$@" = verify-modern ]; then \
	    strict=$$($(MAKE) --no-print-directory -s -C ../GodotApple strict-path) && \
	    $(MAKE) verify-bridge GODOT_BIN="$$strict"; \
	fi
	$(MAKE) verify-host

# Always use a new directory. Never erase a developer's DerivedData.
verify-clean:
	@set -eu; work=$$(mktemp -d "$${TMPDIR:-/tmp}/kit-check.XXXXXXXX"); \
	echo "Fresh SwiftPM and Xcode outputs: $$work"; \
	KIT_BUILD_ROOT="$$work/ios" SWIFTGODOT_SCRATCH="$$work/bindings" $(MAKE) verify

.PHONY: upstream-status upstream-diff
upstream-status upstream-diff:
	@$(PYTHON) -IB scripts/upstream.py $(@:upstream-%=%) $(if $(filter 1,$(LIVE)),--live) $(if $(filter 1,$(JSON)),--json) \
	    $(if $(GAME_ROOT),--game "$(GAME_ROOT)") $(if $(GODOT_SOURCE),--godot-source "$(GODOT_SOURCE)")
