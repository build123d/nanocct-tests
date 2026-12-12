# Third-party test suites run against a nanocct wheel: build123d and OCCT's GTests translated to Python.
#
#   make build123d-tests   build123d at BUILD123D_REF, unchanged (BUILD123D_MODE=dev: fast)
#   make occt-tests        tests/ (OCCT's GTests in Python, one directory per toolkit)
#   make tests             all three, one after the other
#   make env               only (re)install the environment .venv
#   make clean             remove what .gitignore marks as generated: .venv/, sources/, wheels/, caches
#
# One uv environment (.venv) runs all three suites: nanocct, build123d and its dependencies are resolved together, so
# every suite sees the same package versions. `make env` and `make tests` recreate it; a single suite target uses the
# existing one.
#
# No OCP in the environment: importing OCP next to nanocct patches nanocct's classes in place, which changes nanocct
# for every caller in the process. build123d and its dependencies run on nanocct; `make env` fails if OCP is
# importable afterwards, so a dependency that brings it back is noticed.
#
# nanocct comes from PyPI (its latest release), unless wheels/ holds a wheel: to test another build, copy its wheel into
# wheels/, and the highest nanocct version there that this Python accepts is installed instead (scripts/wheels.py); a
# wheel replaced under the same name is picked up too. Empty wheels/ to go back to PyPI.

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

# Python version of the environment (uv venv --python)
PYTHON ?= 3.14

BUILD123D_REPO := https://github.com/build123d/build123d.git
# The build123d tested: a branch (at its current head, fetched on every `make env`), a tag or a full commit. nanocct
# should work with every build123d that runs on nanocct, so the default follows main; `make env BUILD123D_REF=<commit>`
# repeats a run on the commit its log names.
BUILD123D_REF ?= main

# Which of build123d's tests run (scripts/build123d_tests.py): release, the default, all but the bicycle tire tutorial,
# in parallel groups and the benchmarks after them; dev only the group of all other tests. nanocct's CI chooses it
# when a run is started and caches a wheel for a release only from a release run; its WebAssembly runner calls the
# same script.
BUILD123D_MODE ?= release
ifeq (,$(filter release dev,$(BUILD123D_MODE)))
$(error BUILD123D_MODE must be release or dev, not '$(BUILD123D_MODE)')
endif

# The packages that run on OCP or nanocct, whichever is installed, all from PyPI: bd_materials since its release 0.2.5,
# the viewer's core since ocp_viewer_core 1.2.0 (which requires ocp_tessellate 3.7.x; its [cli] extra: ocp_vscode then
# needs nothing else). The viewer core's bounds are those of ocp_vscode 4.3.0, so an ocp_vscode from PyPI installs
# next to it without replacing it.
DUAL := "bd_materials>=0.2.5" "ocp-viewer-core[cli]>=1.2.0,<1.3.0"

ifeq ($(OS),Windows_NT)
VENV_PY := $(CURDIR)/.venv/Scripts/python.exe
else
VENV_PY := $(CURDIR)/.venv/bin/python
endif

# $(1) checkout dir, $(2) repository, $(3) ref (a branch, a tag or a full commit), $(4) patches: a pristine checkout of
# the ref with the patches applied, and the commit it is printed. Cloned once (without file contents until checked
# out); every run points the clone at the repository, fetches the tags (setuptools_scm derives the version from them)
# and the ref, and resets the clone, so a branch is taken at its current head and an edited patch is applied to the
# original sources again. The loop sets -e itself: GNU Make 3.81 (Xcode's make, also on the macOS runners) ignores
# .SHELLFLAGS, and without -e a failing patch but the last would not end the recipe.
define checkout
	if [ ! -d $(1)/.git ]; then git clone --quiet --filter=blob:none $(2) $(1); fi
	git -C $(1) remote set-url origin $(2)
	git -C $(1) fetch --quiet --tags origin
	git -C $(1) fetch --quiet origin $(3)
	git -C $(1) checkout --quiet --force FETCH_HEAD
	git -C $(1) clean --quiet -fdx
	set -e; for p in $(4); do git -C $(1) apply --whitespace=nowarn $(CURDIR)/$$p; done
	@echo "$(1): $(3) = $$(git -C $(1) rev-parse HEAD) ($$(git -C $(1) describe --tags))"
endef

.PHONY: help tests build123d-tests occt-tests env clean build123d-source

help:
	@sed -n '3,8p' Makefile | sed 's/^# //'

tests: env build123d-tests occt-tests

# Phony: BUILD123D_REF is fetched on every run. nanocct's WebAssembly runner makes this target too.
build123d-source:
	$(call checkout,sources/build123d,$(BUILD123D_REPO),$(BUILD123D_REF),)

# vtk: build123d's VTK tests (test_jupyter.py, test_vtk_poly_data.py) skip themselves without it.
# Recreated (--clear), so nothing of an earlier install survives. packaging first: scripts/wheels.py reads the wheel
# tags this interpreter accepts (its stdout is only the wheel path, or "nanocct" for PyPI).
env: build123d-source
	uv venv --quiet --clear --python $(PYTHON) .venv
	uv pip install --quiet --python $(VENV_PY) packaging
	nanocct=$$($(VENV_PY) scripts/wheels.py); \
	if [ "$$nanocct" = "nanocct" ]; then echo "env: nanocct from PyPI"; else echo "env: $$(basename "$$nanocct")"; fi; \
	uv pip install --python $(VENV_PY) "$$nanocct" $(DUAL) \
	    -e "sources/build123d[development]" vtk pytest
	$(VENV_PY) -c "import nanocct.all"
	$(VENV_PY) -c 'import importlib.util, sys; sys.exit("OCP is importable in .venv" if importlib.util.find_spec("OCP") is not None else 0)'

# -c: the upstream config file explicitly, or pytest walks up to this directory's pytest.ini (measured).
# In parallel groups, the benchmarks after them (scripts/build123d_tests.py).
build123d-tests: 
	$(VENV_PY) scripts/build123d_tests.py --python $(VENV_PY) --mode $(BUILD123D_MODE)



occt-tests: 
	$(VENV_PY) -m pytest tests

# Everything untracked that the tracked .gitignore marks as generated, nested clones in sources/ included. Not what
# .git/info/exclude or a global ignore file hides (work in progress kept out of the repository): `git clean -X`
# would remove those too.
clean:
	cd "$(CURDIR)" && git ls-files -z --others --ignored --exclude-from=.gitignore --directory | xargs -0 rm -rf
