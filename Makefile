# Third-party test suites run against a nanocct wheel: build123d and OCCT's GTests translated to Python.
#
#   make build123d-tests   build123d at BUILD123D_COMMIT + patches/build123d-nanocct.patch (BUILD123D_MODE=dev: fast)
#   make occt-tests        tests/ (OCCT's GTests in Python, one directory per toolkit)
#   make tests             all three, one after the other
#   make env               only (re)install the environment .venv
#   make clean             remove what .gitignore marks as generated: .venv/, sources/, wheels/, caches
#
# One uv environment (.venv) runs all three suites: nanocct, build123d and the ports of build123d's
# dependencies are resolved together, so every suite sees the same package versions. `make env` and `make tests`
# recreate it; a single suite target uses the existing one.
#
# No OCP in the environment, not even the cadquery-ocp-novtk shim: importing OCP patches nanocct's classes in place,
# which changes nanocct for every caller in the process (build123d imports ocpsvg and ocp_gordon). build123d's
# dependencies that import OCP are therefore installed as ports (PORTS) or in their dual-binding versions
# (DUAL), and `make env` fails if OCP is importable afterwards.
#
# nanocct comes from PyPI (its latest release), unless wheels/ holds a wheel: to test another build, copy its wheel into
# wheels/, and the highest nanocct version there that this Python accepts is installed instead (scripts/wheels.py); a
# wheel replaced under the same name is picked up too. Empty wheels/ to go back to PyPI.

SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

# Python version of the environment (uv venv --python)
PYTHON ?= 3.14

BUILD123D_REPO   := https://github.com/gumyr/build123d.git
# patches/build123d-nanocct.patch writes this commit's version, marked +nanocct, into src/build123d/_version.py
# (0.13.1.dev481+nanocct): a new commit needs it updated there
BUILD123D_COMMIT := 0a3c9748ad6f58bbf2bcb859015bf59072f56b1c

# Which of build123d's tests run (scripts/build123d_tests.py): release, the default, all but the bicycle tire tutorial,
# in parallel groups and the benchmarks after them; dev only the group of all other tests. nanocct's CI chooses it
# when a run is started and caches a wheel for a release only from a release run; its WebAssembly runner calls the
# same script.
BUILD123D_MODE ?= release
ifeq (,$(filter release dev,$(BUILD123D_MODE)))
$(error BUILD123D_MODE must be release or dev, not '$(BUILD123D_MODE)')
endif

# Ports of build123d's dependencies that import OCP, patched to run on OCP or nanocct (nanocct wherever it is
# installed): name-version|sha256|url of the PyPI sdist (PyPI's own digest,
# https://pypi.org/pypi/<name>/<version>/json), patched with patches/<name-version>.patch
PORTS := \
    ocpsvg-0.7.0|e8a03495e873943398df61e1cd02bd0d6f0f206665a2c9f86430b75bd2ecc152|https://files.pythonhosted.org/packages/77/93/6731a317aca67604914e69f4d92d544c5637c89d8fd54e5dde9ddbc93561/ocpsvg-0.7.0.tar.gz \
    ocp_gordon-0.3.1|e55e695fd421e4dc10fe91636e7f2fa376ad81572faaf74e7bbed4b78c7918b7|https://files.pythonhosted.org/packages/35/b2/66ed6601660648ad5bf84a571460cd57e9db4b28c6833c55e229211a418d/ocp_gordon-0.3.1.tar.gz
PORT_NAMES := $(foreach p,$(PORTS),$(firstword $(subst |, ,$(p))))
PORT_INSTALL := $(foreach n,$(PORT_NAMES),"sources/ports/$(n)")
# The sdists' checksum tool: sha256sum (GNU coreutils on Linux and in Git for Windows, /sbin/sha256sum on recent
# macOS), else Perl's shasum (older macOS). Both read "<sha256>  <file>" lines with -c.
SHA256SUM := $(if $(shell command -v sha256sum 2>/dev/null),sha256sum,shasum -a 256)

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

# $(1) checkout dir, $(2) repository, $(3) commit, $(4) patches: a pristine checkout of the commit with the patches
# applied. Cloned once; later runs reset the clone, so an edited patch is applied to the original sources again.
define checkout
	if [ ! -d $(1)/.git ]; then git clone --quiet --filter=blob:none $(2) $(1); fi
	git -C $(1) checkout --quiet --force $(3)
	git -C $(1) clean --quiet -fdx
	for p in $(4); do git -C $(1) apply --whitespace=nowarn $(CURDIR)/$$p; done
	touch $(1)/.patched
endef

.PHONY: help tests build123d-tests occt-tests env clean

help:
	@sed -n '3,8p' Makefile | sed 's/^# //'

tests: env build123d-tests occt-tests

sources/build123d/.patched: patches/build123d-nanocct.patch
	$(call checkout,sources/build123d,$(BUILD123D_REPO),$(BUILD123D_COMMIT),patches/build123d-nanocct.patch)

# $(1) ports (name-version|sha256|url): each sdist is downloaded once into sources/sdist and verified; its tree in
# sources/ports is unpacked and patched anew with patches/<name-version>.patch. The loop sets -e itself: GNU Make 3.81
# (Xcode's make, also on the macOS runners) ignores .SHELLFLAGS, and without -e a failing step of any port but the last
# (a checksum mismatch, tar, patch) would not end the recipe.
define ports
	mkdir -p sources/sdist sources/ports
	set -e; for entry in $(foreach p,$(1),'$(p)'); do \
	    IFS='|' read -r pkg sha url <<< "$$entry"; \
	    tarball="sources/sdist/$$pkg.tar.gz"; \
	    if [ ! -f "$$tarball" ]; then curl -fsSL -o "$$tarball.part" "$$url" && mv "$$tarball.part" "$$tarball"; fi; \
	    echo "$$sha  $$tarball" | $(SHA256SUM) -c --quiet -; \
	    rm -rf "sources/ports/$${pkg:?}"; \
	    tar -xzf "$$tarball" -C sources/ports; \
	    patch -p1 --forward --quiet -d "sources/ports/$$pkg" < "patches/$$pkg.patch"; \
	done
endef

sources/ports/.patched: $(PORT_NAMES:%=patches/%.patch)
	$(call ports,$(PORTS))
	touch $@

# vtk: build123d's VTK tests (test_jupyter.py, test_vtk_poly_data.py) skip themselves without it.
# Recreated (--clear), so nothing of an earlier install survives. packaging first: scripts/wheels.py reads the wheel
# tags this interpreter accepts (its stdout is only the wheel path, or "nanocct" for PyPI).
env: sources/build123d/.patched sources/ports/.patched
	uv venv --quiet --clear --python $(PYTHON) .venv
	uv pip install --quiet --python $(VENV_PY) packaging
	nanocct=$$($(VENV_PY) scripts/wheels.py); \
	if [ "$$nanocct" = "nanocct" ]; then echo "env: nanocct from PyPI"; else echo "env: $$(basename "$$nanocct")"; fi; \
	uv pip install --python $(VENV_PY) "$$nanocct" $(PORT_INSTALL) $(DUAL) \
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
