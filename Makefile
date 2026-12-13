BUILD ?= .build
APP := $(BUILD)/KeyFlip.app
BIN := $(APP)/Contents/MacOS/KeyFlip
SOURCES := $(wildcard Sources/*.swift)
SWIFTC := xcrun swiftc -swift-version 5 -module-cache-path "$(BUILD)/modules"
SIGN_IDENTITY ?= -

.PHONY: app test

app: $(SOURCES) Info.plist KeyFlip.icns Makefile
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp Info.plist "$(APP)/Contents/"
	cp KeyFlip.icns "$(APP)/Contents/Resources/"
	$(SWIFTC) -O -target arm64-apple-macosx13.0 $(SOURCES) -o "$(BIN)"
	codesign --force --sign "$(SIGN_IDENTITY)" --options runtime "$(APP)"
	codesign --verify --strict "$(APP)"

test:
	mkdir -p "$(BUILD)"
	$(SWIFTC) $(filter-out Sources/main.swift,$(SOURCES)) Tests/main.swift -o "$(BUILD)/tests"
	"$(BUILD)/tests"
