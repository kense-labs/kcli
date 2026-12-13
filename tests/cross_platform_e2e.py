#!/usr/bin/env python3
"""Cross-platform native binary E2E verification suite for kcli (Linux / macOS / Windows ConPTY)."""
import argparse
import ctypes
import json
import os
import platform
import shutil
import signal
import subprocess
import sys
import threading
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


def run_pty_posix(cmd, env=None, send_input=None, send_ctrl_c_after=None):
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
    sent_input = False
    sent_ctrl_c = False
    chunks = []
    deadline = time.monotonic() + 8.0
    while time.monotonic() < deadline:
        if send_input is not None and not sent_input:
            time.sleep(0.05)
            os.write(master, send_input.encode("utf-8"))
            sent_input = True
        r, _, _ = select.select([master], [], [], 0.2)
        if r:
            try:
                data = os.read(master, 4096)
                if not data:
                    break
                chunks.append(data)
                if send_ctrl_c_after and not sent_ctrl_c and send_ctrl_c_after.encode() in b"".join(chunks):
                    proc.send_signal(signal.SIGINT)
                    sent_ctrl_c = True
            except OSError:
                break
        elif proc.poll() is not None:
            break
    os.close(master)
    rc = proc.wait(timeout=5)
    return rc, b"".join(chunks).decode("utf-8", errors="replace")


def run_conpty_windows(cmd, env=None, send_input=None, send_ctrl_c_after=None):
    """Run a native Windows executable inside a real Win32 ConPTY (CreatePseudoConsole)."""
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

    PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE = 0x00020016
    EXTENDED_STARTUPINFO_PRESENT = 0x00080000
    CREATE_UNICODE_ENVIRONMENT = 0x00000400
    INFINITE = 0xFFFFFFFF

    class COORD(ctypes.Structure):
        _fields_ = [("X", ctypes.c_short), ("Y", ctypes.c_short)]

    class STARTUPINFOW(ctypes.Structure):
        _fields_ = [
            ("cb", wintypes.DWORD),
            ("lpReserved", wintypes.LPWSTR),
            ("lpDesktop", wintypes.LPWSTR),
            ("lpTitle", wintypes.LPWSTR),
            ("dwX", wintypes.DWORD),
            ("dwY", wintypes.DWORD),
            ("dwXSize", wintypes.DWORD),
            ("dwYSize", wintypes.DWORD),
            ("dwXCountChars", wintypes.DWORD),
            ("dwYCountChars", wintypes.DWORD),
            ("dwFillAttribute", wintypes.DWORD),
            ("dwFlags", wintypes.DWORD),
            ("wShowWindow", wintypes.WORD),
            ("cbReserved2", wintypes.WORD),
            ("lpReserved2", ctypes.c_void_p),
            ("hStdInput", wintypes.HANDLE),
            ("hStdOutput", wintypes.HANDLE),
            ("hStdError", wintypes.HANDLE),
        ]

    class STARTUPINFOEXW(ctypes.Structure):
        _fields_ = [
            ("StartupInfo", STARTUPINFOW),
            ("lpAttributeList", ctypes.c_void_p),
        ]

    class PROCESS_INFORMATION(ctypes.Structure):
        _fields_ = [
            ("hProcess", wintypes.HANDLE),
            ("hThread", wintypes.HANDLE),
            ("dwProcessId", wintypes.DWORD),
            ("dwThreadId", wintypes.DWORD),
        ]

    kernel32.CreatePipe.argtypes = [
        ctypes.POINTER(wintypes.HANDLE),
        ctypes.POINTER(wintypes.HANDLE),
        ctypes.c_void_p,
        wintypes.DWORD,
    ]
    kernel32.CreatePipe.restype = wintypes.BOOL
    kernel32.CreatePseudoConsole.argtypes = [
        COORD,
        wintypes.HANDLE,
        wintypes.HANDLE,
        wintypes.DWORD,
        ctypes.POINTER(ctypes.c_void_p),
    ]
    kernel32.CreatePseudoConsole.restype = ctypes.c_long
    kernel32.ClosePseudoConsole.argtypes = [ctypes.c_void_p]
    kernel32.ClosePseudoConsole.restype = None
    kernel32.InitializeProcThreadAttributeList.argtypes = [
        ctypes.c_void_p,
        wintypes.DWORD,
        wintypes.DWORD,
        ctypes.POINTER(ctypes.c_size_t),
    ]
    kernel32.InitializeProcThreadAttributeList.restype = wintypes.BOOL
    kernel32.UpdateProcThreadAttribute.argtypes = [
        ctypes.c_void_p,
        wintypes.DWORD,
        ctypes.c_size_t,
        ctypes.c_void_p,
        ctypes.c_size_t,
        ctypes.c_void_p,
        ctypes.c_void_p,
    ]
    kernel32.UpdateProcThreadAttribute.restype = wintypes.BOOL
    kernel32.DeleteProcThreadAttributeList.argtypes = [ctypes.c_void_p]
    kernel32.DeleteProcThreadAttributeList.restype = None
    kernel32.CreateProcessW.argtypes = [
        wintypes.LPCWSTR,
        wintypes.LPWSTR,
        ctypes.c_void_p,
        ctypes.c_void_p,
        wintypes.BOOL,
        wintypes.DWORD,
        ctypes.c_void_p,
        wintypes.LPCWSTR,
        ctypes.POINTER(STARTUPINFOEXW),
        ctypes.POINTER(PROCESS_INFORMATION),
    ]
    kernel32.CreateProcessW.restype = wintypes.BOOL
    kernel32.ReadFile.argtypes = [
        wintypes.HANDLE,
        ctypes.c_void_p,
        wintypes.DWORD,
        ctypes.POINTER(wintypes.DWORD),
        ctypes.c_void_p,
    ]
    kernel32.ReadFile.restype = wintypes.BOOL
    kernel32.WriteFile.argtypes = [
        wintypes.HANDLE,
        ctypes.c_void_p,
        wintypes.DWORD,
        ctypes.POINTER(wintypes.DWORD),
        ctypes.c_void_p,
    ]
    kernel32.WriteFile.restype = wintypes.BOOL
    kernel32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel32.WaitForSingleObject.restype = wintypes.DWORD
    kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
    kernel32.GetExitCodeProcess.restype = wintypes.BOOL
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel32.CloseHandle.restype = wintypes.BOOL
    kernel32.SetConsoleCtrlHandler.argtypes = [ctypes.c_void_p, wintypes.BOOL]
    kernel32.SetConsoleCtrlHandler.restype = wintypes.BOOL
    # Clear any inherited CTRL_C_EVENT ignore state (e.g. from OpenSSH sshd) so ConPTY child receives Ctrl-C like Windows Terminal.
    kernel32.SetConsoleCtrlHandler(None, False)

    in_r, in_w = wintypes.HANDLE(), wintypes.HANDLE()
    out_r, out_w = wintypes.HANDLE(), wintypes.HANDLE()
    assert kernel32.CreatePipe(ctypes.byref(in_r), ctypes.byref(in_w), None, 0)
    assert kernel32.CreatePipe(ctypes.byref(out_r), ctypes.byref(out_w), None, 0)

    hpc = ctypes.c_void_p()
    hr = kernel32.CreatePseudoConsole(COORD(100, 30), in_r, out_w, 0, ctypes.byref(hpc))
    assert hr == 0, f"CreatePseudoConsole failed: HRESULT={hr:#x}"
    kernel32.CloseHandle(in_r)
    kernel32.CloseHandle(out_w)

    attr_size = ctypes.c_size_t(0)
    kernel32.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(attr_size))
    attr_buf = ctypes.create_string_buffer(attr_size.value)
    assert kernel32.InitializeProcThreadAttributeList(attr_buf, 1, 0, ctypes.byref(attr_size))
    assert kernel32.UpdateProcThreadAttribute(
        attr_buf,
        0,
        PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
        hpc.value,
        ctypes.sizeof(ctypes.c_void_p),
        None,
        None,
    )

    si = STARTUPINFOEXW()
    si.StartupInfo.cb = ctypes.sizeof(STARTUPINFOEXW)
    # Force child to bind stdio to the attached ConPTY instead of inheriting SSH/piped parent handles.
    si.StartupInfo.dwFlags = 0x00000100  # STARTF_USESTDHANDLES with NULL handles -> ConPTY console handles
    si.lpAttributeList = ctypes.cast(attr_buf, ctypes.c_void_p)
    pi = PROCESS_INFORMATION()

    cmdline = subprocess.list2cmdline(cmd)
    merged = dict(os.environ)
    if env is not None:
        merged.update(env)
    # Remove keys set to None so callers can clear NO_COLOR cleanly
    env_items = [f"{k}={v}" for k, v in merged.items() if v is not None]
    env_block = "\0".join(env_items) + "\0\0"
    env_buf = ctypes.create_unicode_buffer(env_block)

    ok = kernel32.CreateProcessW(
        None,
        ctypes.create_unicode_buffer(cmdline),
        None,
        None,
        False,
        EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT,
        env_buf,
        None,
        ctypes.byref(si),
        ctypes.byref(pi),
    )
    assert ok, f"CreateProcessW failed: err={ctypes.get_last_error()}"

    chunks = []
    ctrl_c_sent = threading.Event()

    def write_bytes(payload: bytes):
        written = wintypes.DWORD(0)
        kernel32.WriteFile(in_w, payload, len(payload), ctypes.byref(written), None)

    def reader_thread():
        buf = ctypes.create_string_buffer(4096)
        nread = wintypes.DWORD(0)
        while True:
            if not kernel32.ReadFile(out_r, buf, 4096, ctypes.byref(nread), None) or nread.value == 0:
                break
            chunks.append(buf.raw[: nread.value])
            if send_ctrl_c_after and not ctrl_c_sent.is_set():
                if send_ctrl_c_after.encode("utf-8") in b"".join(chunks):
                    ctrl_c_sent.set()
                    time.sleep(0.05)
                    write_bytes(b"\x03")

    t = threading.Thread(target=reader_thread, daemon=True)
    t.start()

    if send_input is not None:
        time.sleep(0.15)
        write_bytes(send_input.encode("utf-8"))

    wait_rc = kernel32.WaitForSingleObject(pi.hProcess, 10000)
    assert wait_rc == 0, f"ConPTY child timed out (wait_rc={wait_rc})"
    exit_code = wintypes.DWORD(0)
    kernel32.GetExitCodeProcess(pi.hProcess, ctypes.byref(exit_code))
    time.sleep(0.1)  # Allow ConPTY host to flush final screen diff bytes before closing

    kernel32.ClosePseudoConsole(hpc)
    t.join(timeout=3.0)
    kernel32.CloseHandle(in_w)
    kernel32.CloseHandle(out_r)
    kernel32.DeleteProcThreadAttributeList(attr_buf)
    kernel32.CloseHandle(pi.hThread)
    kernel32.CloseHandle(pi.hProcess)
    return int(exit_code.value), b"".join(chunks).decode("utf-8", errors="replace")


def run_tty(cmd, env=None, send_input=None, send_ctrl_c_after=None):
    if IS_WIN:
        return run_conpty_windows(cmd, env=env, send_input=send_input, send_ctrl_c_after=send_ctrl_c_after)
    return run_pty_posix(cmd, env=env, send_input=send_input, send_ctrl_c_after=send_ctrl_c_after)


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

    # Windows-style backslash path with spaces preserved verbatim
    win_path = r"C:\Program Files\My App\config.kcl"
    r = run([qs, win_path])
    assert r.returncode == 0 and r.stdout.strip() == f"Hello, {win_path}.", r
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

    # CLICOLOR_FORCE=1 and NO_COLOR=1 parity across ALL platforms
    r = run([mc, "--help"], env={"CLICOLOR_FORCE": "1", "NO_COLOR": ""})
    assert r.returncode == 0 and "\x1b[" in r.stdout, r
    passed += 1

    r = run([mc, "--help"], env={"CLICOLOR_FORCE": "1", "NO_COLOR": "1"})
    assert r.returncode == 0 and "\x1b[" not in r.stdout, r
    passed += 1

    # 4. Real interactive TTY / Windows ConPTY tests on ALL 3 OSes!
    #    (a) TTY ANSI color auto-enabled (os::is_tty + os::enable_vt)
    #    (b) NO_COLOR=1 suppresses ANSI color even inside real TTY / ConPTY
    #    (c) Real no-echo secret input (os::read_line_noecho) — secret NOT echoed!
    #    (d) Real Ctrl-C (\x03) / SIGINT -> exit 130 (os::install_cancel_handlers / SetConsoleCtrlHandler)
    tty_env = {"NO_COLOR": None, "TERM": "xterm-256color"} if IS_WIN else {
        **{k: v for k, v in clean_env.items() if k != "NO_COLOR"},
        "TERM": "xterm-256color",
    }
    rc_p, out_p = run_tty([mc, "--help"], env=tty_env)
    assert rc_p == 0 and "\x1b[" in out_p and "Usage:" in out_p, (rc_p, out_p)
    passed += 1

    rc_nc, out_nc = run_tty([mc, "--help"], env={**tty_env, "NO_COLOR": "1"})
    # ConPTY emits terminal cursor/title VT sequences on startup, so verify kcli's SGR color codes (36m/32m) are absent!
    assert rc_nc == 0 and "\x1b[36m" not in out_nc and "\x1b[32m" not in out_nc and "\x1b[1;36m" not in out_nc and "Usage:" in out_nc, (rc_nc, out_nc)
    passed += 1

    secret_in = "xplat-noecho-pw"
    rc_s, out_s = run_tty([e2e, "--os-smoke", "--read-secret"], env=tty_env, send_input=secret_in + "\r\n")
    assert rc_s == 0 and f"SEC_LEN:{len(secret_in)}" in out_s and secret_in not in out_s, (rc_s, out_s)
    passed += 1

    rc_c, out_c = run_tty([e2e, "--os-smoke", "--wait-sigint"], env=tty_env, send_ctrl_c_after="READY_SIG")
    assert rc_c == 130 and "GOT_SIGINT" in out_c, (rc_c, out_c)
    passed += 1

    print(f"PASS: All {passed} native E2E + interactive {'ConPTY' if IS_WIN else 'PTY'} checks succeeded on {platform.system()} {platform.machine()}!")


if __name__ == "__main__":
    main()
