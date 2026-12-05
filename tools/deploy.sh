#!/usr/bin/env bash
set -euo pipefail

# tools/deploy.sh
# Unified test + deploy script for BossMeter:
#   ./tools/deploy.sh          -> run LuaJIT tests, sync local DST client + remote dev server
#   ./tools/deploy.sh --local  -> run LuaJIT tests, sync local DST client only (fast path for UI iteration)
#
# Optional remote settings can be placed in .env.local (gitignored):
#   BOSSMETER_REMOTE_HOST="your-ssh-alias"
#   BOSSMETER_CLUSTER_NAME="YourCluster"
#   BOSSMETER_REMOTE_DIR="~/dst/BossMeter"
#   BOSSMETER_REMOTE_MODS_DIR="~/dst/dst_server/mods"
#   BOSSMETER_REMOTE_CTL="~/dst/dst_ctl.sh"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ -f "$REPO_DIR/.env.local" ]]; then
    # shellcheck disable=SC1091
    source "$REPO_DIR/.env.local"
fi

REMOTE_HOST="${BOSSMETER_REMOTE_HOST:-}"
CLUSTER_NAME="${BOSSMETER_CLUSTER_NAME:-}"
REMOTE_DIR="${BOSSMETER_REMOTE_DIR:-~/dst/BossMeter}"
REMOTE_MODS_DIR="${BOSSMETER_REMOTE_MODS_DIR:-~/dst/dst_server/mods}"
REMOTE_CTL="${BOSSMETER_REMOTE_CTL:-~/dst/dst_ctl.sh}"
DEFAULT_LOCAL_MOD_DIR="$HOME/Library/Application Support/Steam/steamapps/common/Don't Starve Together/dontstarve_steam.app/Contents/mods/BossMeter"
LOCAL_MOD_DIR="${BOSSMETER_LOCAL_MOD_DIR:-$DEFAULT_LOCAL_MOD_DIR}"

LOCAL_ONLY=false

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Test and deploy BossMeter to local DST client and optional remote dev server.

Options:
  --local        Fast path: run tests and sync local DST mods dir only
                 (skip remote push and server restart). Use for UI iteration.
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

echo "=== [2/3] Syncing BossMeter to local DST client ==="
if [[ -d "$(dirname "$LOCAL_MOD_DIR")" ]]; then
    mkdir -p "$LOCAL_MOD_DIR"
    rsync -a --delete \
        --exclude='.git' \
        --exclude='.DS_Store' \
        --exclude='.vscode' \
        --exclude='.luarc.json' \
        --exclude='.env*' \
        --exclude='tests' \
        --exclude='docs' \
        --exclude='tools' \
        --exclude='AGENTS.md' \
        "$REPO_DIR/" "$LOCAL_MOD_DIR/"
    echo "[sync] Local client updated: $LOCAL_MOD_DIR"
fi

if [[ "$LOCAL_ONLY" == true ]]; then
    echo "[done] Local sync complete (--local). Remote server untouched."
    exit 0
fi

if [[ -z "$REMOTE_HOST" || -z "$CLUSTER_NAME" ]]; then
    echo "[info] BOSSMETER_REMOTE_HOST / BOSSMETER_CLUSTER_NAME not set (configure in .env.local to enable remote deploy)."
    exit 0
fi

echo "=== [3/3] Syncing BossMeter + BossMeterSelfTest to $REMOTE_HOST & restarting $CLUSTER_NAME ==="
rsync -a --delete \
    --exclude='.git' \
    --exclude='.DS_Store' \
    --exclude='.vscode' \
    --exclude='.luarc.json' \
    --exclude='.env*' \
    --exclude='tests' \
    --exclude='docs' \
    --exclude='tools' \
    --exclude='AGENTS.md' \
    "$REPO_DIR/" "$REMOTE_HOST:$REMOTE_DIR/"

rsync -a --delete \
    "$REPO_DIR/tools/BossMeterSelfTest/" \
    "$REMOTE_HOST:$REMOTE_MODS_DIR/BossMeterSelfTest/"

ssh "$REMOTE_HOST" bash -s -- "$CLUSTER_NAME" "$REMOTE_CTL" <<'REMOTE_EOF'
set -euo pipefail
CLUSTER_NAME="$1"
REMOTE_CTL="$2"
CLUSTER_DIR="$HOME/.klei/DoNotStarveTogether/$CLUSTER_NAME"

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

eval "$REMOTE_CTL" restart
REMOTE_EOF

echo "[done] Deployed to both local client and $REMOTE_HOST ($CLUSTER_NAME)."
echo "       In-game spectator test commands: #bmtest | #bmtest <prefab> | #bmtest list | #bmtest stop"
