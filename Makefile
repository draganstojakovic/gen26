ODIN ?= odin

ifeq ($(OS),Windows_NT)
EXE  := .exe
PLAT := windows
PY   ?= python
else
EXE  :=
PLAT := linux
PY   ?= python3
endif

BIN := build/gen26$(EXE)

# Release flags: full speed optimization, no runtime checks. -o:aggressive was measured to give no
# gain and is documented as risky; -lto is not usable with the bundled LLVM, so neither is used.
RELEASE_FLAGS := -o:speed -no-bounds-check -disable-assert -no-type-assert

.PHONY: all dev release test clean core package-linux

all: dev

core:
	$(PY) tools/fetch_core.py --platform $(PLAT)

dev: core
	@mkdir -p build
	$(ODIN) build src -out:$(BIN) -debug

release: core
	@mkdir -p build
	$(ODIN) build src -out:$(BIN) $(RELEASE_FLAGS)

test:
	$(ODIN) test src -define:ODIN_TEST_THREADS=1

# Release packages come from package.sh / package.bat (CI runs them; see .github/workflows/build.yml).
package-linux: core
	./package.sh

clean:
	rm -rf build dist
