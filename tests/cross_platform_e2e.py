#!/usr/bin/env python3
"""Cross-platform native binary E2E verification suite for kcli (Linux / macOS / Windows)."""
import argparse
import json
import os
import platform
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

IS_WIN = platform.system() == "Windows"


def run(cmd, env=None, input_text=None):
    merged = dict(os.environ)
    if env:
        merged.update(env)
    return subprocess.run(
        cmd,
        env=merged,
        input=input_text,
        text=True,
        encoding="utf-8",
        errors="replace",
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )


def run_pty_posix(cmd, env=None, send_input=None):
    import pty
    import select

    merged = dict(os.environ)
    if env:
        merged.update(env)
    master, slave = pty.openpty()
    proc = subprocess.Popen(
        cmd,
        env=merged,
        stdin=slave,
        stdout=slave,
        stderr=slave,
        close_fds=True,
    )
    os.close(slave)
    if send_input is not None:
        time.sleep(0.05)
        os.write(master, send_input.encode("utf-8"))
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin-dir", required=True)
    args = ap.parse_args()
    bdir = Path(args.bin_dir)
    ext = ".exe" if IS_WIN else ""
    qs = str(bdir / f"quickstart{ext}")
    mc = str(bdir / f"multi_cmd{ext}")
    e2e = str(bdir / f"e2e_all{ext}")

    print(f"=== kcli Cross-Platform Native E2E ({platform.system()} {platform.machine()}) ===")
    passed = 0

    # 1. Full in-binary e2e_all suite (all unit/derive/ui/GA checks compiled natively on target OS)
    r = run([e2e])
    assert r.returncode == 0 and "E2E_ALL_OK" in r.stdout, (r.returncode, r.stdout, r.stderr)
    passed += 1

    r = run([e2e, "--os-smoke"])
    assert r.returncode == 0 and "OS_SMOKE_OK" in r.stdout and "OS_ERR_OK" in r.stderr, r
    passed += 1

    r = run([e2e, "--os-smoke", "--read-stdin"], input_text="hello-xplat\r\n")
    assert r.returncode == 0 and "ECHO:hello-xplat" in r.stdout, r
    passed += 1

    # 2. quickstart native binary
    r = run([qs])
    assert r.returncode == 0 and r.stdout.strip() == "Hello, world.", r
    passed += 1

    r = run([qs, "-n", "2", "-l", "K"])
    assert r.returncode == 0 and r.stdout.replace("\r\n", "\n") == "HELLO, K!\nHELLO, K!\n", r
    passed += 1

    r = run([qs, "Env"], env={"GREET_TIMES": "2"})
    assert r.returncode == 0 and r.stdout.replace("\r\n", "\n") == "Hello, Env.\nHello, Env.\n", r
    passed += 1

    r = run([qs, "--version"])
    assert r.returncode == 0 and r.stdout.strip() == "greet 0.1.0", r
    passed += 1

    r = run([qs, "--help"])
    assert r.returncode == 0 and "\x1b[" not in r.stdout and "[env: GREET_TIMES]" in r.stdout, r
    passed += 1

    r = run([qs, "--tims", "2"])
    assert r.returncode == 2 and "Did you mean '--times'?" in r.stderr, r
    passed += 1

    # Single-command CLI must NOT hijack `help` or `completion`
    r = run([qs, "help"])
    assert r.returncode == 0 and r.stdout.strip() == "Hello, help.", r
    passed += 1

    r = run([qs, "completion"])
    assert r.returncode == 0 and r.stdout.strip() == "Hello, completion.", r
    passed += 1

    # 3. multi_cmd native binary: Config -> Env -> CLI precedence
    clean_env = {k: v for k, v in os.environ.items() if not k.startswith("KCLI_DEMO_")}
    r = subprocess.run([mc, "server", "start"], env=clean_env, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert r.returncode == 0 and "127.0.0.1:8081 mode=dev" in r.stdout, r
    passed += 1

    env_layer = dict(clean_env, KCLI_DEMO_PORT="9090", KCLI_DEMO_HOST="0.0.0.0")
    r = subprocess.run([mc, "server", "start"], env=env_layer, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert r.returncode == 0 and "0.0.0.0:9090 mode=dev" in r.stdout, r
    passed += 1

    r = subprocess.run([mc, "--json", "-vvv", "server", "s", "-p", "7070", "--mode", "prod"],
                       env=env_layer, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert r.returncode == 0, r
    assert json.loads(r.stdout) == {"host": "0.0.0.0", "port": 7070, "mode": "prod", "verbose": 3, "has_token": False}
    passed += 1

    # Constraints + switch active semantics (--tls=false --insecure succeeds!)
    r = run([mc, "server", "start", "--tls"])
    assert r.returncode == 2 and "requires '--cert'" in r.stderr, r
    passed += 1

    r = run([mc, "server", "start", "--tls", "--cert", "a.pem", "--insecure"])
    assert r.returncode == 2 and "conflicts with '--insecure'" in r.stderr, r
    passed += 1

    r = run([mc, "server", "start", "--tls=false", "--insecure"])
    assert r.returncode == 0 and "starting 127.0.0.1:8081" in r.stdout, r
    passed += 1

    # Sensitive non-leakage
    secret = "XPLAT_TOP_SECRET_TOKEN_MUST_NOT_LEAK"
    r = run([mc, "server", "start", "--token", secret])
    assert r.returncode == 2 and "<redacted>" in r.stderr and secret not in r.stderr, r
    passed += 1

    # Spelling hints, global flags before help, --help before subcommand
    r = run([mc, "servre"])
    assert r.returncode == 2 and "Did you mean 'server'?" in r.stderr, r
    passed += 1

    r = run([mc, "server", "start", "--prot", "80"])
    assert r.returncode == 2 and "Did you mean '--port'?" in r.stderr, r
    passed += 1

    r = run([mc, "--json", "help", "server", "start"])
    assert r.returncode == 0 and "kcli-demo server start" in r.stdout, r
    passed += 1

    r = run([mc, "--help", "server", "start"])
    assert r.returncode == 0 and "kcli-demo server start" in r.stdout, r
    passed += 1

    # Passthrough, status table/json/sources
    r = run([mc, "exec", "echo", "--raw-flag", "-xyz"])
    assert r.returncode == 0 and r.stdout.strip() == "echo --raw-flag -xyz", r
    passed += 1

    r = run([mc, "status"])
    assert r.returncode == 0 and "\x1b[" not in r.stdout and "Service  State" in r.stdout, r
    passed += 1

    r = run([mc, "status", "--json"])
    assert r.returncode == 0 and json.loads(r.stdout) == [{"name": "api", "state": "up"}], r
    passed += 1

    r = run([mc, "status", "--show-sources"])
    assert r.returncode == 0 and "--json=false [default]" in r.stdout, r
    passed += 1

    # Shell completions + __complete
    for sh in ("bash", "zsh", "fish"):
        r = run([mc, "completion", sh])
        assert r.returncode == 0 and "__complete" in r.stdout, r
        if sh == "bash" and shutil.which("bash") and not IS_WIN:
            chk = run(["bash", "-n"], input_text=r.stdout)
            assert chk.returncode == 0, chk.stderr
        passed += 1

    r = run([mc, "__complete", "server", "start", "--mode=p"])
    assert r.returncode == 0 and r.stdout.strip() == "--mode=prod", r
    passed += 1

    r = run([mc, "__complete", "completion", "b"])
    assert r.returncode == 0 and r.stdout.strip() == "bash", r
    passed += 1

    r = run([mc, "__complete", "help", "ser"])
    assert r.returncode == 0 and r.stdout.strip() == "server", r
    passed += 1

    # CLICOLOR_FORCE=1 and NO_COLOR=1 parity across ALL platforms (including Windows!)
    r = run([mc, "--help"], env={"CLICOLOR_FORCE": "1", "NO_COLOR": ""})
    assert r.returncode == 0 and "\x1b[" in r.stdout, r
    passed += 1

    r = run([mc, "--help"], env={"CLICOLOR_FORCE": "1", "NO_COLOR": "1"})
    assert r.returncode == 0 and "\x1b[" not in r.stdout, r
    passed += 1

    # POSIX-specific real PTY (ANSI, NO_COLOR, read_line_noecho) + real SIGINT -> 130
    if not IS_WIN:
        pty_env = {k: v for k, v in clean_env.items() if k != "NO_COLOR"}
        pty_env["TERM"] = "xterm-256color"
        rc_p, out_p = run_pty_posix([mc, "--help"], env=pty_env)
        assert rc_p == 0 and "\x1b[" in out_p, (rc_p, out_p)
        passed += 1

        rc_nc, out_nc = run_pty_posix([mc, "--help"], env=dict(pty_env, NO_COLOR="1"))
        assert rc_nc == 0 and "\x1b[" not in out_nc, (rc_nc, out_nc)
        passed += 1

        rc_s, out_s = run_pty_posix([e2e, "--os-smoke", "--read-secret"], env=pty_env, send_input="linux-secret\n")
        assert rc_s == 0 and "SEC_LEN:12" in out_s, (rc_s, out_s)
        passed += 1

        p_sig = subprocess.Popen(
            [e2e, "--os-smoke", "--wait-sigint"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        assert "READY_SIG" in p_sig.stdout.readline()
        p_sig.send_signal(signal.SIGINT)
        out_sig, err_sig = p_sig.communicate(timeout=5)
        assert p_sig.returncode == 130 and "GOT_SIGINT" in out_sig, (p_sig.returncode, out_sig, err_sig)
        passed += 1

    print(f"PASS: All {passed} native E2E checks succeeded on {platform.system()} {platform.machine()}!")


if __name__ == "__main__":
    main()
