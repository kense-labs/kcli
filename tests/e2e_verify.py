#!/usr/bin/env python3
"""End-to-end verification & real LLVM line/function coverage report for kcli."""
import json
import os
import pty
import select
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
BUILD.mkdir(exist_ok=True)


def run(cmd, env=None, input_text=None, cwd=ROOT):
    merged_env = dict(os.environ)
    if env:
        merged_env.update(env)
    return subprocess.run(
        cmd,
        cwd=cwd,
        env=merged_env,
        input=input_text,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )


def run_pty(cmd, env=None):
    merged_env = dict(os.environ)
    if env:
        merged_env.update(env)
    master, slave = pty.openpty()
    proc = subprocess.Popen(
        cmd,
        cwd=ROOT,
        env=merged_env,
        stdin=slave,
        stdout=slave,
        stderr=slave,
        close_fds=True,
    )
    os.close(slave)
    chunks = []
    while True:
        r, _, _ = select.select([master], [], [], 2.0)
        if not r:
            if proc.poll() is not None:
                break
            continue
        try:
            data = os.read(master, 4096)
            if not data:
                break
            chunks.append(data)
        except OSError:
            break
    os.close(master)
    rc = proc.wait(timeout=5)
    return rc, b"".join(chunks).decode("utf-8", errors="replace")


def check_e2e_binaries():
    print("[1/3] Building example binaries...")
    for name in ("quickstart", "multi_cmd"):
        r = run(["k", "build", "-O1", "-o", f"build/{name}", f"examples/{name}.k"])
        assert r.returncode == 0, f"build {name} failed: {r.stderr}"

    qs = str(BUILD / "quickstart")
    mc = str(BUILD / "multi_cmd")

    print("[2/3] Running real-binary E2E matrix (24 scenarios)...")
    scenarios = 0

    # quickstart scenarios
    r = run([qs])
    assert r.returncode == 0 and r.stdout == "Hello, world.\n", r
    scenarios += 1

    r = run([qs, "-n", "2", "-l", "K"])
    assert r.returncode == 0 and r.stdout == "HELLO, K!\nHELLO, K!\n", r
    scenarios += 1

    r = run([qs, "Env"], env={"GREET_TIMES": "2"})
    assert r.returncode == 0 and r.stdout == "Hello, Env.\nHello, Env.\n", r
    scenarios += 1

    r = run([qs, "--version"])
    assert r.returncode == 0 and r.stdout == "greet 0.1.0\n", r
    scenarios += 1

    r = run([qs, "--help"])
    assert r.returncode == 0 and "\x1b[" not in r.stdout and "[env: GREET_TIMES]" in r.stdout, r
    scenarios += 1

    r = run([qs, "--tims", "2"])
    assert r.returncode == 2 and "Did you mean '--times'?" in r.stderr, r
    scenarios += 1

    # multi_cmd: Config -> Env -> CLI precedence
    clean_env = {k: v for k, v in os.environ.items() if not k.startswith("KCLI_DEMO_")}
    r = subprocess.run([mc, "server", "start"], cwd=ROOT, env=clean_env, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert r.returncode == 0 and "127.0.0.1:8081 mode=dev" in r.stdout, r
    scenarios += 1

    env_layer = dict(clean_env, KCLI_DEMO_PORT="9090", KCLI_DEMO_HOST="0.0.0.0")
    r = subprocess.run([mc, "server", "start"], cwd=ROOT, env=env_layer, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert r.returncode == 0 and "0.0.0.0:9090 mode=dev" in r.stdout, r
    scenarios += 1

    r = subprocess.run([mc, "--json", "-vvv", "server", "s", "-p", "7070", "--mode", "prod"],
                       cwd=ROOT, env=env_layer, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert r.returncode == 0, r
    payload = json.loads(r.stdout)
    assert payload == {"host": "0.0.0.0", "port": 7070, "mode": "prod", "verbose": 3, "has_token": False}, payload
    scenarios += 1

    # Constraints (requires + conflicts)
    r = run([mc, "server", "start", "--tls"])
    assert r.returncode == 2 and "requires '--cert'" in r.stderr, r
    scenarios += 1

    r = run([mc, "server", "start", "--tls", "--cert", "a.pem", "--insecure"])
    assert r.returncode == 2 and "conflicts with '--insecure'" in r.stderr, r
    scenarios += 1

    # Sensitive non-leakage E2E
    secret = "TOP_SECRET_E2E_TOKEN_MUST_NOT_LEAK"
    r = run([mc, "server", "start", "--token", secret])
    assert r.returncode == 2 and "<redacted>" in r.stderr and secret not in r.stderr, r
    scenarios += 1

    # Spelling hint on subcommand & option
    r = run([mc, "servre"])
    assert r.returncode == 2 and "Did you mean 'server'?" in r.stderr, r
    scenarios += 1

    r = run([mc, "server", "start", "--prot", "80"])
    assert r.returncode == 2 and "Did you mean '--port'?" in r.stderr, r
    scenarios += 1

    # Passthrough exec
    r = run([mc, "exec", "echo", "--raw-flag", "-xyz"])
    assert r.returncode == 0 and r.stdout == "echo --raw-flag -xyz\n", r
    scenarios += 1

    # Status table (pipe clean), status --json, status --show-sources
    r = run([mc, "status"])
    assert r.returncode == 0 and "\x1b[" not in r.stdout and "Service  State" in r.stdout, r
    scenarios += 1

    r = run([mc, "status", "--json"])
    assert r.returncode == 0 and json.loads(r.stdout) == [{"name": "api", "state": "up"}], r
    scenarios += 1

    r = run([mc, "status", "--show-sources"])
    assert r.returncode == 0 and "--json=false [default]" in r.stdout, r
    scenarios += 1

    # Completions (bash syntax-checked with `bash -n`, zsh, fish)
    r = run([mc, "completion", "bash"])
    assert r.returncode == 0 and "__complete" in r.stdout, r
    bchk = run(["bash", "-n"], input_text=r.stdout)
    assert bchk.returncode == 0, f"bash -n failed: {bchk.stderr}"
    scenarios += 1

    for sh in ("zsh", "fish"):
        r = run([mc, "completion", sh])
        assert r.returncode == 0 and "__complete" in r.stdout, r
        scenarios += 1

    # Dynamic __complete
    r = run([mc, "__complete", "server", "start", "--mode=p"])
    assert r.returncode == 0 and r.stdout == "--mode=prod\n", r
    scenarios += 1

    # Real PTY vs NO_COLOR parity
    pty_env = {k: v for k, v in clean_env.items() if k != "NO_COLOR"}
    pty_env["TERM"] = "xterm-256color"
    rc_pty, out_pty = run_pty([mc, "--help"], env=pty_env)
    assert rc_pty == 0 and "\x1b[" in out_pty and "Usage:" in out_pty, (rc_pty, out_pty)
    scenarios += 1

    rc_nc, out_nc = run_pty([mc, "--help"], env=dict(pty_env, NO_COLOR="1"))
    assert rc_nc == 0 and "\x1b[" not in out_nc and "Usage:" in out_nc, (rc_nc, out_nc)
    scenarios += 1

    print(f"  -> All {scenarios} real-binary E2E scenarios PASSED.")


def check_llvm_coverage():
    print("[3/3] Measuring real LLVM source coverage on kcli/src/*.k ...")
    c_out = BUILD / "e2e_all_cov.c"
    bin_out = BUILD / "e2e_all_cov"
    prof_raw = BUILD / "e2e_all.profraw"
    prof_data = BUILD / "e2e_all.profdata"

    r = run(["k", "-o", str(c_out), "--standalone", "--debug", "tests/e2e_all.k"])
    assert r.returncode == 0, f"k emit C failed: {r.stderr}"

    r = run([
        "clang", "-O0", "-g", "-fprofile-instr-generate", "-fcoverage-mapping",
        str(c_out), "-o", str(bin_out), "-lm", "-lpthread",
    ])
    assert r.returncode == 0, f"clang coverage build failed: {r.stderr}"

    # Run instrumented E2E binary: (1) full suite, (2) OS stdio smoke, (3) OS stdin read
    if prof_raw.exists():
        prof_raw.unlink()
    cov_env = {"LLVM_PROFILE_FILE": str(BUILD / "e2e_%p.profraw")}
    for f in BUILD.glob("e2e_*.profraw"):
        f.unlink()

    r1 = run([str(bin_out)], env=cov_env)
    assert r1.returncode == 0 and "E2E_ALL_OK" in r1.stdout, (r1.returncode, r1.stdout, r1.stderr)

    r2 = run([str(bin_out), "--os-smoke"], env=cov_env)
    assert r2.returncode == 0 and "OS_SMOKE_OK" in r2.stdout and "OS_ERR_OK" in r2.stderr, r2

    r3 = run([str(bin_out), "--os-smoke", "--read-stdin"], env=cov_env, input_text="hello-os\n")
    assert r3.returncode == 0 and "ECHO:hello-os\n" in r3.stdout, r3

    # Also run --os-smoke under real PTY so tty==true OS branches are executed!
    rc4, out4 = run_pty([str(bin_out), "--os-smoke"], env=cov_env)
    assert rc4 == 0 and "OS_SMOKE_OK" in out4, (rc4, out4)

    raws = [str(p) for p in sorted(BUILD.glob("e2e_*.profraw"))]
    assert raws, "No profraw files generated"
    r = run(["xcrun", "llvm-profdata", "merge", "-sparse", *raws, "-o", str(prof_data)])
    assert r.returncode == 0, r.stderr

    # Map C #line directives back to exact kcli/src/**/*.k source lines.
    import re
    c_lines = c_out.read_text().splitlines()
    cur_file = "<runtime>"
    cur_kline = 0
    c_to_k = {}
    for idx, line in enumerate(c_lines, 1):
        m = re.match(r'^#line\s+(\d+)\s+"([^"]+)"', line)
        if m:
            cur_kline = int(m.group(1))
            cur_file = m.group(2)
            continue
        c_to_k[idx] = (cur_file, cur_kline)

    rj = run(["xcrun", "llvm-cov", "export", str(bin_out), f"-instr-profile={prof_data}"])
    assert rj.returncode == 0, rj.stderr
    exp = json.loads(rj.stdout)["data"][0]

    file_lines = {}
    for fn in exp["functions"]:
        for reg in fn["regions"]:
            ls, cs, le, ce, cnt, fid, exp_fid, kind = reg
            if kind != 0:
                continue
            for cl in range(ls, le + 1):
                kf, kl = c_to_k.get(cl, ("", 0))
                if "/kcli/src/" in kf:
                    rel = kf.split("/kcli/")[1]
                    d = file_lines.setdefault(rel, {})
                    d[kl] = max(d.get(kl, 0), cnt)

    total_cov = 0
    total_lines = 0
    any_missed = False
    print(f"  {'File':<28} {'Covered':>10} {'Total':>8} {'Line %':>9}")
    print("  " + "-" * 58)
    for kf in sorted(file_lines):
        d = file_lines[kf]
        cov = sum(1 for v in d.values() if v > 0)
        tot = len(d)
        total_cov += cov
        total_lines += tot
        pct = 100.0 * cov / tot if tot else 100.0
        missed = sorted(k for k, v in d.items() if v == 0)
        suffix = f"  missed={missed}" if missed else ""
        print(f"  {kf:<28} {cov:>10} {tot:>8} {pct:>8.2f}%{suffix}")
        if missed:
            any_missed = True

    overall = 100.0 * total_cov / total_lines if total_lines else 0.0
    print("  " + "-" * 58)
    print(f"  {'TOTAL kcli/src/**/*.k':<28} {total_cov:>10} {total_lines:>8} {overall:>8.2f}%")

    if any_missed or total_lines == 0:
        sys.exit(1)


if __name__ == "__main__":
    check_e2e_binaries()
    check_llvm_coverage()
