#!/usr/bin/env python3
"""Reproducible formal verification runner for kcli (TLA+ TLC + CBMC 6.11.0). No production edits."""
import os
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE = "b8b088b5fc8a6495cc63e7a9ca8b0e41e9247aaa"

SKILLS_ROOT = Path(
    os.environ.get(
        "DMOKA_SKILLS",
        "/Users/roylin/.gemini/config/plugins/dmoka-skills/skills",
    )
)
TLA = SKILLS_ROOT / "model-check-design/scripts"
BMC = SKILLS_ROOT / "bounded-model-check/scripts"
SPEC = "specs/tla/MergePrecedence.tla"


def run(*args, expect=None):
    out = subprocess.run(
        args,
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    print(out.stdout, end="", flush=True)
    out.check_returncode()
    if expect and expect not in out.stdout:
        raise SystemExit(f"Missing expected evidence: {expect}")
    return out.stdout


def prepare():
    # Ensure production code has zero drift from frozen BASE commit.
    run("git", "diff", "--exit-code", BASE, "--", "src", "kcli.k")

    if Path("/opt/homebrew/opt/openjdk@21/bin/java").exists():
        os.environ.setdefault("JAVA", "/opt/homebrew/opt/openjdk@21/bin/java")
    tla_jar = ROOT.parent / "kact/build/tla2tools.jar"
    if tla_jar.is_file():
        os.environ.setdefault("TLA2TOOLS_JAR", str(tla_jar.resolve()))
    bundled = Path.home() / ".kani/kani-0.68.0/bin"
    if not shutil.which("cbmc") and (bundled / "cbmc").is_file():
        os.environ["PATH"] = str(bundled) + os.pathsep + os.environ["PATH"]

    run("cbmc", "--version")
    run("k", "--version")
    run(str(TLA / "setup.sh"), expect="READY")


def verify_tla():
    run(str(TLA / "anchors.sh"), SPEC, "--repo", ".", expect="ANCHORS OK")
    for cfg in ("specs/tla/MergePrecedence.cfg", "specs/tla/Larger.cfg"):
        run(str(TLA / "freeze.sh"), "check", SPEC, "--config", cfg)
        run(str(TLA / "model-check-design.sh"), SPEC, "--config", cfg, expect="VERDICT: PASS")

    spec_lines = (ROOT / SPEC).read_text().splitlines()

    def find_line(substr, occurrence=0):
        matches = [i for i, text in enumerate(spec_lines, 1) if substr in text]
        if not matches:
            raise SystemExit(f"Line not found for {substr!r}")
        return matches[occurrence]

    mutations = [
        (find_line('IF cli_val[f] /= "none" THEN SRC_CLI', -1), "SRC_CLI", "SRC_ENV", "StrictPrecedence"),
        (find_line('IF f \\in SwitchFlags THEN (pres[f] /\\ rval[f] = "true")'), 'rval[f] = "true"', "TRUE", "ActiveSemantics"),
        (find_line("/\\ ~HasConflict"), "~HasConflict", "TRUE", "ConflictSoundness"),
        (find_line("/\\ ~MissingDep"), "~MissingDep", "TRUE", "RequireSoundness"),
        (find_line("IF f \\notin SensFlags THEN emitted_plain"), "f \\notin SensFlags", "TRUE", "NoSensitiveLeak"),
    ]
    for line, old, new, inv in mutations:
        run(
            str(TLA / "able-to-fail.sh"),
            SPEC,
            "--config",
            "specs/tla/MergePrecedence.cfg",
            "--line",
            str(line),
            "--from",
            old,
            "--to",
            new,
            expect=f"Invariant {inv} is violated.",
        )
    run(str(TLA / "escape-hatches.sh"), BASE, expect="escape hatches: 0")


def verify_bmc():
    run(str(BMC / "freeze-rule.sh"), "--check", "verification/bmc-rules.md", expect="FROZEN")
    run("python3", "bmc/extract.py")

    # Target 1: strict_parse_i64 (0..21 symbolic bytes)
    cmd_parse = [
        "cbmc", "--sat-solver", "cadical", "-I.bmc",
        "bmc/parse_int_bmc.c", "--function", "harness", "--unwind", "22",
    ]
    v1 = run(str(BMC / "bmc-run.sh"), ".bmc/parse_int.log", *cmd_parse, expect="VERIFIED")
    if "covers 6/6 reached" not in v1:
        raise SystemExit("Incomplete covers in strict_parse_i64")

    hdr1 = ROOT / ".bmc/strict_parse_i64.h"
    orig1 = hdr1.read_bytes()
    l1, = [i for i, line in enumerate(hdr1.read_text().splitlines(), 1)
           if "limit_g = 9223372036854775808ULL;" in line]
    run(
        str(BMC / "plant-mutant.sh"), str(hdr1), str(l1),
        "9223372036854775808ULL", "9223372036854775807ULL", "--",
        str(BMC / "bmc-run.sh"), ".bmc/parse_int_mutant.log", *cmd_parse,
        expect="CAUGHT",
    )
    if hdr1.read_bytes() != orig1:
        raise SystemExit("strict_parse_i64.h was not restored")

    # Target 2: close_spelling (0..6 symbolic bytes x 2)
    cmd_spell = [
        "cbmc", "-I.bmc", "bmc/spelling_bmc.c", "--function", "harness", "--unwind", "8",
    ]
    v2 = run(str(BMC / "bmc-run.sh"), ".bmc/spelling.log", *cmd_spell, expect="VERIFIED")
    if "covers 7/7 reached" not in v2:
        raise SystemExit("Incomplete covers in close_spelling")

    hdr2 = ROOT / ".bmc/close_spelling.h"
    orig2 = hdr2.read_bytes()
    l2, = [i for i, line in enumerate(hdr2.read_text().splitlines(), 1)
           if "if (sub_ok_g)" in line]
    run(
        str(BMC / "plant-mutant.sh"), str(hdr2), str(l2),
        "if (sub_ok_g)", "if (0)", "--",
        str(BMC / "bmc-run.sh"), ".bmc/spelling_mutant.log", *cmd_spell,
        expect="CAUGHT",
    )
    if hdr2.read_bytes() != orig2:
        raise SystemExit("close_spelling.h was not restored")

    # Target 3: utf8_display_width (0..8 symbolic bytes)
    cmd_utf8 = [
        "cbmc", "-I.bmc", "bmc/utf8_width_bmc.c", "--function", "harness", "--unwind", "9",
    ]
    v3 = run(str(BMC / "bmc-run.sh"), ".bmc/utf8_width.log", *cmd_utf8, expect="VERIFIED")
    if "covers 8/8 reached" not in v3:
        raise SystemExit("Incomplete covers in utf8_display_width")

    hdr3 = ROOT / ".bmc/utf8_width.h"
    orig3 = hdr3.read_bytes()
    l3, = [i for i, line in enumerate(hdr3.read_text().splitlines(), 1)
           if "w_g = k_add_i64(w_g, 2," in line]
    run(
        str(BMC / "plant-mutant.sh"), str(hdr3), str(l3),
        "k_add_i64(w_g, 2,", "k_add_i64(w_g, 1,", "--",
        str(BMC / "bmc-run.sh"), ".bmc/utf8_width_mutant.log", *cmd_utf8,
        expect="CAUGHT",
    )
    if hdr3.read_bytes() != orig3:
        raise SystemExit("utf8_width.h was not restored")

    run(str(BMC / "escape-hatches.sh"), BASE, expect="0 new escape hatch")


if __name__ == "__main__":
    prepare()
    verify_tla()
    verify_bmc()
    print("\nALL FORMAL VERIFICATION CHECKS PASSED (TLA+ TLC [5 invariants] + CBMC 6.11.0 [3 targets]).")
