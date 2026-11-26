SHELL := /bin/bash
SWIFTFLAGS := -swift-version 6 -O -target arm64-apple-macos15.0 -module-cache-path build/modules
PRODUCT := build/macosdragfix
PACKAGE := macosdragfix-macos-arm64
PACKAGE_FILES := macosdragfix dragfixctl README.md it.m6i.macosdragfix.plist

.PHONY: all test package
all: $(PRODUCT)

$(PRODUCT): macosdragfix.swift Makefile
	mkdir -p build
	xcrun swiftc $(SWIFTFLAGS) $< -o $@
	codesign --force --sign - --identifier it.m6i.macosdragfix $@

build/tests: macosdragfix.swift tests/regression.swift Makefile
	mkdir -p build
	cat macosdragfix.swift tests/regression.swift > build/tests.swift
	xcrun swiftc $(SWIFTFLAGS) -D TESTING build/tests.swift -o $@

test: $(PRODUCT) build/tests
	./build/tests
	bash tests/manager.sh
	bash tests/startup.sh
	codesign --verify --strict $(PRODUCT)
	./$(PRODUCT) --help >/dev/null

package: test
	mkdir -p build/$(PACKAGE)
	cp $(PRODUCT) dragfixctl README.md it.m6i.macosdragfix.plist build/$(PACKAGE)/
	cd build && COPYFILE_DISABLE=1 tar -czf $(PACKAGE).tar.gz $(addprefix $(PACKAGE)/,$(PACKAGE_FILES))
	cd build && shasum -a 256 $(PACKAGE).tar.gz > SHA256SUMS
