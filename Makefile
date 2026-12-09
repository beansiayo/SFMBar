APP_NAME := SFMBar
BUILD_DIR := build
DIST_DIR := dist
INSTALL_PATH := $(HOME)/Applications/$(APP_NAME).app
VERSION := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist 2>/dev/null || echo "1.0.0")
ARCHIVE := $(DIST_DIR)/$(APP_NAME)-$(VERSION)-macos-universal.zip

.PHONY: all build universal install run daemon-install daemon-uninstall icon dist clean

all: build

build:
	@./Scripts/build.sh --no-launch "$(BUILD_DIR)/$(APP_NAME).app"

universal:
	@./Scripts/build.sh --no-launch --universal "$(BUILD_DIR)/$(APP_NAME).app"

install:
	@./Scripts/build.sh "$(INSTALL_PATH)"

run: install

daemon-install:
	@sudo ./Scripts/install_daemon.sh

daemon-uninstall:
	@sudo ./Scripts/uninstall_daemon.sh

icon:
	@swift ./Scripts/gen_icon.swift

dist: universal
	@mkdir -p "$(DIST_DIR)"
	@rm -f "$(ARCHIVE)" "$(ARCHIVE).sha256"
	@ditto -c -k --sequesterRsrc --keepParent "$(BUILD_DIR)/$(APP_NAME).app" "$(ARCHIVE)"
	@(cd "$(DIST_DIR)" && shasum -a 256 "$(notdir $(ARCHIVE))" > "$(notdir $(ARCHIVE)).sha256")
	@echo "Release archive created: $(ARCHIVE)"
	@cat "$(ARCHIVE).sha256"

clean:
	@rm -rf "$(BUILD_DIR)" "$(DIST_DIR)"
