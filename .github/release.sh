#!/usr/bin/env bash
set -euo pipefail

PLATFORM="${PLATFORM:?PLATFORM must be set (macos-arm64|linux-arm64|linux-x64|windows-x64)}"
TAG="${TAG:-v1.0.0}"
K_BIN="${K:-/Users/roylin/.local/bin/k}"
ORB_BIN="${ORB:-/usr/local/bin/orb}"
WIN_HOST="${WIN_HOST:-4090}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

mkdir -p dist
BUNDLE="kcli-${TAG}-${PLATFORM}"

stage_common() {
    local dst="$1"
    mkdir -p "$dst/bin"
    cp kcli.k k.kcl README.md DESIGN.md CHANGELOG.md LICENSE "$dst/"
    cp -R src "$dst/src"
}

case "$PLATFORM" in
  macos-arm64)
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    mkdir -p "$WORK/bin"
    "$K_BIN" build -O2 examples/quickstart.k -o "$WORK/bin/quickstart"
    "$K_BIN" build -O2 examples/multi_cmd.k -o "$WORK/bin/multi_cmd"
    "$K_BIN" build -O2 tests/e2e_all.k -o "$WORK/bin/e2e_all"
    python3 tests/cross_platform_e2e.py --bin-dir "$WORK/bin"

    stage_common "$WORK/$BUNDLE"
    cp "$WORK/bin/quickstart" "$WORK/bin/multi_cmd" "$WORK/$BUNDLE/bin/"
    tar czf "dist/${BUNDLE}.tar.gz" -C "$WORK" "$BUNDLE"
    echo "[release] built dist/${BUNDLE}.tar.gz"
    ;;

  linux-arm64|linux-x64)
    VM="krun-arm64"
    if [ "$PLATFORM" = "linux-x64" ]; then
        VM="krun-x86"
    fi
    STAGE="$ROOT/.release-stage-${PLATFORM}"
    rm -rf "$STAGE" && mkdir -p "$STAGE/c" "$STAGE/bin"
    trap 'rm -rf "$STAGE"' EXIT

    "$K_BIN" -o "$STAGE/c/quickstart.c" --standalone -O2 examples/quickstart.k
    "$K_BIN" -o "$STAGE/c/multi_cmd.c" --standalone -O2 examples/multi_cmd.k
    "$K_BIN" -o "$STAGE/c/e2e_all.c" --standalone -O2 tests/e2e_all.k

    "$ORB_BIN" -m "$VM" bash -lc "
      set -euo pipefail
      S='$STAGE'
      B=\"\$(mktemp -d)\"
      trap 'rm -rf \"\$B\"' EXIT
      for name in quickstart multi_cmd e2e_all; do
        gcc -O2 -pthread \"\$S/c/\$name.c\" -lm -o \"\$B/\$name\"
      done
      python3 '$ROOT/tests/cross_platform_e2e.py' --bin-dir \"\$B\"
      cp \"\$B/quickstart\" \"\$B/multi_cmd\" \"\$S/bin/\"
    " < /dev/null

    stage_common "$STAGE/$BUNDLE"
    cp "$STAGE/bin/quickstart" "$STAGE/bin/multi_cmd" "$STAGE/$BUNDLE/bin/"
    tar czf "dist/${BUNDLE}.tar.gz" -C "$STAGE" "$BUNDLE"
    echo "[release] built dist/${BUNDLE}.tar.gz"
    ;;

  windows-x64)
    STAGE="$(mktemp -d)"
    trap 'rm -rf "$STAGE"' EXIT
    mkdir -p "$STAGE/c" "$STAGE/bin"

    "$K_BIN" -o "$STAGE/c/quickstart.c" --standalone -O2 examples/quickstart.k
    "$K_BIN" -o "$STAGE/c/multi_cmd.c" --standalone -O2 examples/multi_cmd.k
    "$K_BIN" -o "$STAGE/c/e2e_all.c" --standalone -O2 tests/e2e_all.k

    WIN_DIR="C:\\Temp\\kcli-rel-${TAG}"
    WIN_SCP_DIR="C:/Temp/kcli-rel-${TAG}"
    ssh -n "$WIN_HOST" "python -c \"import pathlib,shutil; p=pathlib.Path(r'${WIN_DIR}'); shutil.rmtree(p, True); (p/'c').mkdir(parents=True, exist_ok=True); (p/'bin').mkdir(parents=True, exist_ok=True)\""
    scp -q "$STAGE/c/quickstart.c" "$STAGE/c/multi_cmd.c" "$STAGE/c/e2e_all.c" "${WIN_HOST}:${WIN_SCP_DIR}/c/"
    scp -q "$ROOT/tests/cross_platform_e2e.py" "${WIN_HOST}:${WIN_SCP_DIR}/"

    cat > "$STAGE/build_win.py" << 'PYEOF'
import os, subprocess, sys
from pathlib import Path

root = Path(sys.argv[1])
cdir = root / "c"
bdir = root / "bin"

for name in ("quickstart", "multi_cmd", "e2e_all"):
    cmd = ["zig", "cc", "-O2", str(cdir / f"{name}.c"), "-lws2_32", "-lbcrypt", "-o", str(bdir / f"{name}.exe")]
    print("[win-build]", " ".join(cmd), flush=True)
    subprocess.run(cmd, check=True)

subprocess.run([sys.executable, str(root / "cross_platform_e2e.py"), "--bin-dir", str(bdir)], check=True)
PYEOF
    scp -q "$STAGE/build_win.py" "${WIN_HOST}:${WIN_SCP_DIR}/"
    ssh -n "$WIN_HOST" "python ${WIN_DIR}\\build_win.py ${WIN_DIR}"
    scp -q "${WIN_HOST}:${WIN_SCP_DIR}/bin/quickstart.exe" "${WIN_HOST}:${WIN_SCP_DIR}/bin/multi_cmd.exe" "$STAGE/bin/"
    ssh -n "$WIN_HOST" "python -c \"import shutil; shutil.rmtree(r'${WIN_DIR}', True)\""

    stage_common "$STAGE/$BUNDLE"
    cp "$STAGE/bin/quickstart.exe" "$STAGE/bin/multi_cmd.exe" "$STAGE/$BUNDLE/bin/"
    (cd "$STAGE" && zip -qr "$ROOT/dist/${BUNDLE}.zip" "$BUNDLE")
    echo "[release] built dist/${BUNDLE}.zip"
    ;;

  *)
    echo "Unsupported PLATFORM: $PLATFORM" >&2
    exit 1
    ;;
esac
