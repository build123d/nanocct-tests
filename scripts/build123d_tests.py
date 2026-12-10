"""Run build123d's test suite (sources/build123d) the same way on every platform: in groups that run at the same time.

    python scripts/build123d_tests.py [--python <interpreter>] [--mode release|dev] [-- <pytest arguments>]

release (the default) runs three groups in parallel -- tests/test_docs_examples.py, tests/test_example_modes.py and
all other tests -- and then tests/test_benchmarks.py alone, so its timings are not taken under that load. dev runs only
the group of all other tests, without the benchmarks, docs and example-mode tests. Both modes deselect the bicycle tire
tutorial: it alone took about 36 minutes on WebAssembly, longer than the rest of the suite, and build123d's own tests
run it.

Each group is a pytest of its own, with its own --basetemp and without the shared .pytest_cache, so no two write the
same files; its output goes to a log that is printed when the group ends. <interpreter> starts every pytest (this
interpreter by default; nanocct's WebAssembly runner passes its Pyodide launcher), and the pytest arguments after `--`
are added to each of them. Exit code: 0 when every group passed, else 1.
"""

import argparse
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD123D = ROOT / "sources" / "build123d"

DOCS = "tests/test_docs_examples.py"
EXAMPLE_MODES = "tests/test_example_modes.py"
BENCHMARKS = "tests/test_benchmarks.py"
DESELECT = [
    "tests/test_docs_examples.py::TestDocsExamples::test_tutorials_bicycle_tire",
    "tests/test_docs_examples.py::TestDocsExamples::test_tutorials_bicycle_tire_shots",
]
OTHER = [f"--ignore={f}" for f in (DOCS, EXAMPLE_MODES, BENCHMARKS)]   # pytest's own testpaths, without those three


def groups(mode: str) -> tuple[list[tuple[str, list[str]]], list[tuple[str, list[str]]]]:
    """(the groups that run in parallel, the groups that run after them, one by one): (name, what pytest selects)."""
    if mode == "dev":
        return [("all other tests", OTHER)], []
    return [("docs examples", [DOCS]), ("example modes", [EXAMPLE_MODES]), ("all other tests", OTHER)], \
        [("benchmarks", [BENCHMARKS])]


def pytest_command(python: str, selection: list[str], basetemp: Path, extra: list[str]) -> list[str]:
    return [python, "-m", "pytest", "-c", "pyproject.toml", "-p", "no:cacheprovider", f"--basetemp={basetemp}",
            *[f"--deselect={d}" for d in DESELECT], *selection, *extra]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Run build123d's tests in parallel groups.")
    parser.add_argument("--python", default=sys.executable, help="interpreter that runs pytest (default: this one)")
    parser.add_argument("--mode", choices=("release", "dev"), default="release")
    parser.add_argument("extra", nargs="*", help="pytest arguments for every group (after --)")
    args = parser.parse_args(argv)
    parallel, after = groups(args.mode)
    tmp = Path(tempfile.mkdtemp(prefix="build123d-tests-"))
    failed: list[str] = []
    running: list[tuple[str, Path, float, subprocess.Popen]] = []
    try:
        for name, selection in parallel:
            log = tmp / f"{name.replace(' ', '-')}.log"
            command = pytest_command(args.python, selection, tmp / name.replace(" ", "-"), args.extra)
            print(f"[build123d] start: {name}", flush=True)
            with log.open("wb") as out:
                running.append((name, log, time.monotonic(),
                                subprocess.Popen(command, cwd=BUILD123D, stdout=out, stderr=subprocess.STDOUT)))
        pending = list(running)
        while len(pending) > 0:                          # each group printed as soon as it ends, with its own time
            for entry in list(pending):
                name, log, started, proc = entry
                rc = proc.poll()
                if rc is None:
                    continue
                pending.remove(entry)
                print(f"\n=== build123d: {name} (rc={rc}, {time.monotonic() - started:.0f} s) ===", flush=True)
                sys.stdout.write(log.read_text(errors="replace"))
                sys.stdout.flush()
                if rc != 0:
                    failed.append(name)
            time.sleep(1)
        for name, selection in after:
            print(f"\n=== build123d: {name} ===", flush=True)
            started = time.monotonic()
            rc = subprocess.run(pytest_command(args.python, selection, tmp / name, args.extra), cwd=BUILD123D).returncode
            print(f"=== build123d: {name} (rc={rc}, {time.monotonic() - started:.0f} s) ===", flush=True)
            if rc != 0:
                failed.append(name)
    finally:
        for _, _, _, proc in running:                     # a failure above leaves none of them behind
            if proc.poll() is None:
                proc.kill()
        shutil.rmtree(tmp, ignore_errors=True)
    if len(failed) > 0:
        print(f"[build123d] failed: {', '.join(failed)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
