#!/usr/bin/env bash
set -euo pipefail

# tools/deploy.sh
# Unified test + deploy script for BossMeter:
#   ./tools/deploy.sh          -> run LuaJIT tests, sync Mac client + oci-dev (with BossMeterSelfTest), restart BossMeterTest
#   ./tools/deploy.sh --local  -> run LuaJIT tests, sync Mac client only (fast path for UI iteration)

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REMOTE_HOST="${BOSSMETER_REMOTE_HOST:-oci-dev}"
LOCAL_MOD_DIR="$HOME/Library/Application Support/Steam/steamapps/common/Don't Starve Together/dontstarve_steam.app/Contents/mods/BossMeter"

LOCAL_ONLY=false

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Test and deploy BossMeter to local Mac DST client and oci-dev BossMeterTest server.

Options:
  --local        Fast path: run tests and sync local Mac DST mods dir only
                 (skip oci-dev push and server restart). Use for UI iteration.
  -h, --help     Show this help message
EOF
}

for arg in "$@"; do
    case "$arg" in
        --local)   LOCAL_ONLY=true ;;
        -h|--help) usage; exit 0 ;;
        *)
            echo "[error] Unknown option: $arg" >&2
            usage >&2
            exit 1
            ;;
    esac
done

echo "=== [1/3] Running L1 + L2 local LuaJIT tests ==="
(cd "$REPO_DIR" && /usr/local/bin/luajit tests/run_tests.lua)

echo "=== [2/3] Syncing BossMeter to local Mac DST client ==="
if [[ -d "$(dirname "$LOCAL_MOD_DIR")" ]]; then
    mkdir -p "$LOCAL_MOD_DIR"
    rsync -a --delete \
        --exclude='.git' \
        --exclude='.DS_Store' \
        --exclude='.vscode' \
        --exclude='.luarc.json' \
        --exclude='tests' \
        --exclude='docs' \
        --exclude='tools' \
        --exclude='AGENTS.md' \
        "$REPO_DIR/" "$LOCAL_MOD_DIR/"
    echo "[sync] Local client updated: $LOCAL_MOD_DIR"
fi

if [[ "$LOCAL_ONLY" == true ]]; then
    echo "[done] Local sync complete (--local). $REMOTE_HOST untouched."
    exit 0
fi

echo "=== [3/3] Syncing BossMeter + BossMeterSelfTest to $REMOTE_HOST & restarting BossMeterTest ==="
rsync -a --delete \
    --exclude='.git' \
    --exclude='.DS_Store' \
    --exclude='.vscode' \
    --exclude='.luarc.json' \
    --exclude='tests' \
    --exclude='docs' \
    --exclude='tools' \
    --exclude='AGENTS.md' \
    "$REPO_DIR/" "$REMOTE_HOST:~/dst/BossMeter/"

rsync -a --delete \
    "$REPO_DIR/tools/BossMeterSelfTest/" \
    "$REMOTE_HOST:~/dst/dst_server/mods/BossMeterSelfTest/"

ssh "$REMOTE_HOST" bash -s <<'REMOTE_EOF'
set -euo pipefail
CLUSTER_DIR="$HOME/.klei/DoNotStarveTogether/BossMeterTest"

for shard in Master Caves; do
    f="$CLUSTER_DIR/$shard/modoverrides.lua"
    if [[ -f "$f" ]] && ! grep -q '"BossMeterSelfTest"' "$f"; then
        python3 - "$f" <<'PYEOF'
import sys
p = sys.argv[1]
txt = open(p, "r", encoding="utf-8").read()
idx = txt.rfind("}")
if idx != -1:
    insert = '    ["BossMeterSelfTest"] = {\n        enabled = true,\n        configuration_options = {},\n    },\n'
    txt = txt[:idx] + insert + txt[idx:]
    open(p, "w", encoding="utf-8").write(txt)
PYEOF
        echo "[config] Enabled BossMeterSelfTest in $f"
    fi
done

"$HOME/dst/dst_ctl.sh" restart
REMOTE_EOF

echo "[done] Deployed to both Mac client and $REMOTE_HOST."
echo "       In-game spectator test commands: /bmtest | /bmtest <prefab> | /bmtest list | /bmtest stop"
