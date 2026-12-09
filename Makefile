APP_NAME := SFMBar
BUILD_DIR := build
DIST_DIR := dist
INSTALL_PATH := $(HOME)/Applications/$(APP_NAME).app
VERSION := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist 2>/dev/null || echo "1.0.0")

.PHONY: all build install run daemon-install daemon-uninstall icon dist clean

all: build

build:
	@./Scripts/build.sh --no-launch "$(BUILD_DIR)/$(APP_NAME).app"

install:
	@./Scripts/build.sh "$(INSTALL_PATH)"

run: install

daemon-install:
	@sudo ./Scripts/install_daemon.sh

daemon-uninstall:
	@sudo ./Scripts/uninstall_daemon.sh

icon:
	@swift ./Scripts/gen_icon.swift

dist: build
	@mkdir -p "$(DIST_DIR)"
	@rm -f "$(DIST_DIR)/$(APP_NAME)-$(VERSION)-macos.zip"
	@ditto -c -k --sequesterRsrc --keepParent "$(BUILD_DIR)/$(APP_NAME).app" "$(DIST_DIR)/$(APP_NAME)-$(VERSION)-macos.zip"
	@echo "Release archive created: $(DIST_DIR)/$(APP_NAME)-$(VERSION)-macos.zip"

clean:
	@rm -rf "$(BUILD_DIR)" "$(DIST_DIR)"
