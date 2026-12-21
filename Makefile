APP := build/ClaudeSessionSwitcher.app
INSTALLED := $(HOME)/Applications/ClaudeSessionSwitcher.app
IDENTITY ?= $(shell security find-identity -v -p codesigning | awk '/Apple Development/ {print $$2; exit}')

.PHONY: app install run stop hooks-preview hooks-install hooks-uninstall clean

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/ClaudeSessionSwitcher $(APP)/Contents/MacOS/
	cp Resources/Info.plist $(APP)/Contents/
	mkdir -p $(APP)/Contents/Resources
	cp -R Resources/cats $(APP)/Contents/Resources/
	codesign --force --sign "$(if $(IDENTITY),$(IDENTITY),-)" $(APP)

# The installed copy is the one that starts at login, so run and install both use it.
install: app
	mkdir -p $(HOME)/Applications
	rm -rf $(INSTALLED)
	ditto $(APP) $(INSTALLED)
	cp hooks/hook.sh "$(HOME)/Library/Application Support/ClaudeSessionSwitcher/hook.sh"

run: install stop
	open $(INSTALLED)

stop:
	-pkill -x ClaudeSessionSwitcher

hooks-preview:
	python3 scripts/install_hooks.py

hooks-install:
	python3 scripts/install_hooks.py --write

hooks-uninstall:
	python3 scripts/install_hooks.py --uninstall --write

clean:
	rm -rf .build build
