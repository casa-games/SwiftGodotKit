export PATH := /opt/homebrew/bin:$(PATH)
.PHONY: all pck project build-ios-simulator
all: project

pck:
	./Scripts/build-pck.sh

project: pck
	xcodegen generate
	mkdir -p AxolotlDemo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
	cp Package.resolved AxolotlDemo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/

build-ios-simulator: project
	@set -eu; root="$$(../../scripts/build-root)/Axolotl"; mkdir -p "$$root"; \
	lock=AxolotlDemo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved; \
	xcodebuild -project AxolotlDemo.xcodeproj -scheme AxolotlDemo-iOS \
	  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$$root" \
	  -onlyUsePackageVersionsFromResolvedFile -jobs "$${JOBS:-4}" ARCHS=arm64 \
	  CODE_SIGNING_ALLOWED=NO build > "$$root/simulator.log" 2>&1 || { tail -30 "$$root/simulator.log"; exit 1; }; \
	cmp Package.resolved "$$lock"; \
	python3.15 -IB ../../scripts/check_graph.py --derived-data "$$root" --log "$$root/simulator.log" \
	  --lock "$$lock" --product-dir "$$root/Build/Products/Debug-iphonesimulator" --slice ios-arm64-simulator \
	  --app "$$root/Build/Products/Debug-iphonesimulator/AxolotlDemo.app"
	python3.15 -IB ../../scripts/runtime_product.py Resources/main.pck --app "$$(../../scripts/build-root)/Axolotl/Build/Products/Debug-iphonesimulator/AxolotlDemo.app"
