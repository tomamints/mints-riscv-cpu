"""Stage an immutable ACT4 fixture or compare two runs on identical inputs."""

import argparse
from collections import Counter, defaultdict
from hashlib import sha256
from pathlib import Path
import re
import shutil

ELFS = Path("generated/mints-rv64/elfs")
ELF_ROOT = f"/{ELFS.as_posix()}/"


def test_path(path):
    _, found, name = ("/" + path).partition(ELF_ROOT)
    key = Path(name)
    if not found or not key.parts or key.is_absolute() or ".." in key.parts:
        raise ValueError(f"Unrecognized ACT4 path: {path}")
    return key.as_posix()


def manifest(run):
    files = {}
    for line in (run / "elf.sha256").read_text().splitlines():
        digest, name = line.split(maxsplit=1)
        key = test_path(name)
        if not re.fullmatch(r"[0-9a-f]{64}", digest) or not key.endswith(".elf") or key in files:
            raise ValueError(f"Invalid or duplicate ELF manifest entry: {line}")
        files[key] = digest
    if not files:
        raise ValueError(f"No ACT4 ELFs in {run}")
    return files


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def contents(path):
    return path.read_bytes() if path.is_file() else b""


def check_generation(run):
    status = run / "generation-exit"
    if status.exists() and status.read_text().strip() != "0":
        raise ValueError(f"ACT4 generation failed in {run}")


def stage(source, output):
    if source.resolve() == output.resolve():
        raise ValueError("Stage a fixture to a new directory")
    check_generation(source)
    files = manifest(source)
    if set(files) != {p.relative_to(source / ELFS).as_posix() for p in (source / ELFS).rglob("*.elf")}:
        raise ValueError("ELF manifest and fixture file lists differ")
    for name in ("source-revision", "source-status", "generator-image"):
        if (source / name).exists() or name != "source-status":
            shutil.copyfile(source / name, output / name)
    if (source / "profile").is_file():
        shutil.copyfile(source / "profile", output / "profile")
    shutil.copytree(source / "config", output / "config")
    for name, expected in files.items():
        elf = source / ELFS / name
        if digest(elf) != expected:
            raise ValueError(f"Fixture ELF differs from recorded SHA-256: {name}")
        dst = output / ELFS / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(elf, dst)


def test_results(run, files):
    result = {}
    summary, *lines = (run / "results/result.txt").read_text().splitlines()
    counts = re.fullmatch(r"Test Result : (\d+) / (\d+)", summary)
    for line in lines:
        status, sep, path = line.partition(" : ")
        if not sep or status not in ("PASS", "FAIL") or not path.endswith(".bin.hex"):
            raise ValueError(f"Unexpected test result: {line}")
        key = test_path(path).removesuffix(".bin.hex")
        if key in result:
            raise ValueError(f"Duplicate test result: {key}")
        result[key] = status == "PASS"
    if set(result) != set(files) or not counts or (sum(result.values()), len(result)) != tuple(map(int, counts.groups())):
        raise ValueError("Results are incomplete or inconsistent with the ELF manifest")
    return result


def compare(baseline, candidate):
    check_generation(baseline)
    check_generation(candidate)
    if run_profile(baseline) != run_profile(candidate):
        raise ValueError("ACT4 simulator profiles differ")
    for name in ("source-revision", "generator-image"):
        if not contents(baseline / name) or contents(baseline / name) != contents(candidate / name):
            raise ValueError(f"ACT4 fixture metadata missing or changed: {name}")
    if contents(baseline / "source-status") != contents(candidate / "source-status"):
        raise ValueError("ACT4 source checkout status changed")
    for name in ("simulator-image", "test-timeout", "boot/bootrom.hex"):
        old, new = contents(baseline / name), contents(candidate / name)
        if old and new and old != new:
            raise ValueError(f"Execution setting changed: {name}")
    old_config, new_config = (run / "config" for run in (baseline, candidate))
    def config_files(path):
        return {p.relative_to(path).as_posix(): digest(p) for p in path.rglob("*") if p.is_file()}
    old_configs = config_files(old_config)
    if "sail.json" not in old_configs or old_configs != config_files(new_config):
        raise ValueError("ACT4 fixture configuration missing or changed")
    a, b = manifest(baseline), manifest(candidate)
    if a != b:
        changed = sorted(name for name in a.keys() | b.keys() if a.get(name) != b.get(name))
        raise ValueError(f"ACT4 test identities changed ({len(changed)}), first: {changed[0]}")
    old, new = test_results(baseline, a), test_results(candidate, b)
    for path in sorted(new):
        if old[path] and not new[path]:
            print(f"REGRESSION {path}")
        elif new[path] and not old[path]:
            print(f"IMPROVEMENT {path}")
    regressions = sum(old[p] and not new[p] for p in new)
    improvements = sum(new[p] and not old[p] for p in new)
    print(f"ACT4 {sum(old.values())}/{len(old)} -> {sum(new.values())}/{len(new)}"
          f" ({improvements} improved, {regressions} regressed)")
    return int(bool(regressions))


def run_profile(run):
    return contents(run / "profile").decode().strip() or "rv64imac"


def report(run):
    check_generation(run)
    results = test_results(run, manifest(run))
    suites = defaultdict(list)
    for name, passed in sorted(results.items()):
        suites[Path(name).parent].append((name, passed))
    print(f"ACT4 {run_profile(run)}: {sum(results.values())}/{len(results)} pass")
    for suite, tests in sorted(suites.items()):
        print(f"{suite}: {sum(passed for _, passed in tests)}/{len(tests)} pass")
        for name, passed in tests:
            if not passed:
                print(f"  FAIL {name}")


def triage(run):
    """Group failed cases by observed log outcome, without inferring a cause."""
    check_generation(run)
    results = test_results(run, manifest(run))
    log_files = defaultdict(list)
    marker = "_" + ELFS.as_posix().replace("/", "_") + "_"
    for log in (run / "results").glob("*.bin.hex.txt"):
        _, found, name = log.name.rpartition(marker)
        if found:
            log_files[name].append(log)
    groups = defaultdict(Counter)
    totals = Counter()
    for name, passed in results.items():
        if passed:
            continue
        logs = log_files[name.replace("/", "_") + ".bin.hex.txt"]
        if len(logs) > 1:
            raise ValueError(f"Ambiguous log files for {name}")
        detail = logs[0].read_text(errors="replace") if logs else ""
        if not logs:
            outcome = "missing-log"
        elif not detail.strip():
            outcome = "no-output"
        elif "test failed!" in detail.splitlines():
            outcome = "self-check-failed"
        elif "%Error" in detail or "%Fatal" in detail:
            outcome = "simulation-error"
        else:
            outcome = "other-output"
        groups[Path(name).parent][outcome] += 1
        totals[outcome] += 1
    print(f"ACT4 {run_profile(run)}: {sum(results.values())}/{len(results)} pass")
    for suite, counts in sorted(groups.items()):
        print(f"{suite}: " + ", ".join(f"{name}={count}" for name, count in sorted(counts.items())))
    print("Total failed: " + (", ".join(f"{name}={count}" for name, count in sorted(totals.items())) or "0"))
    print("Log outcomes are observations, not architectural causes.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("stage", "compare", "report", "triage"))
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path, nargs="?")
    args = parser.parse_args()
    if args.action in ("report", "triage"):
        if args.candidate is not None:
            parser.error(f"{args.action} takes one run directory")
    elif args.candidate is None:
        parser.error(f"{args.action} takes two run directories")
    try:
        if args.action == "stage":
            stage(args.baseline, args.candidate)
            return 0
        if args.action == "report":
            report(args.baseline)
            return 0
        if args.action == "triage":
            triage(args.baseline)
            return 0
        return compare(args.baseline, args.candidate)
    except (OSError, ValueError, IndexError) as error:
        parser.exit(2, f"ACT4 fixture error: {error}\n")


if __name__ == "__main__":
    raise SystemExit(main())
