#!/usr/bin/env bash
set -euo pipefail

# tools/selftest_bossmeter.sh
# End-to-end L1 + L2 + L3 automated verification for BossMeter:
#   1. Runs L1 + L2 local LuaJIT tests (including real DST components & scenarios)
#   2. Syncs BossMeter + standalone BossMeterSelfTest mod to oci-dev
#   3. Provisions a fresh isolated Cluster_SelfTest (Master + Caves, pause_when_empty=false)
#   4. Runs headless Master + Caves, waits for [BossMeterTest] DONE, checks PASS/FAIL & LUA ERROR
#   5. Tears down Cluster_SelfTest tmux session cleanly

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REMOTE_HOST="${BOSSMETER_REMOTE_HOST:-oci-dev}"
TIMEOUT_SEC="${BOSSMETER_SELFTEST_TIMEOUT:-240}"

echo "=== [1/4] Running L1 + L2 local LuaJIT tests ==="
(cd "$REPO_DIR" && /usr/local/bin/luajit tests/run_tests.lua)

echo "=== [2/4] Syncing BossMeter and BossMeterSelfTest to $REMOTE_HOST ==="
rsync -a --delete \
    --exclude='.git' \
    --exclude='tests' \
    --exclude='docs' \
    --exclude='tools' \
    --exclude='AGENTS.md' \
    "$REPO_DIR/" "$REMOTE_HOST:~/dst/dst_server/mods/BossMeter/"

rsync -a --delete \
    "$REPO_DIR/tools/BossMeterSelfTest/" \
    "$REMOTE_HOST:~/dst/dst_server/mods/BossMeterSelfTest/"

echo "=== [3/4] Provisioning and running isolated Cluster_SelfTest on $REMOTE_HOST ==="
ssh "$REMOTE_HOST" bash -s -- "$TIMEOUT_SEC" <<'REMOTE_EOF'
set -euo pipefail
TIMEOUT_SEC="$1"
DST_DIR="$HOME/dst/dst_server"
CLUSTER_NAME="Cluster_SelfTest"
CLUSTER_DIR="$HOME/.klei/DoNotStarveTogether/$CLUSTER_NAME"
SRC_TOKEN="$HOME/.klei/DoNotStarveTogether/BossMeterTest/cluster_token.txt"
TMUX_SESSION="dst_selftest"
WAS_DST_RUNNING=0
if tmux has-session -t "dst" 2>/dev/null; then
    WAS_DST_RUNNING=1
    echo "[prep] Temporarily stopping idle dev server 'dst' for isolated offline self-test..."
    "$HOME/dst/dst_ctl.sh" stop >/dev/null 2>&1 || tmux kill-session -t "dst" 2>/dev/null || true
    sleep 2
fi

cleanup() {
    tmux kill-session -t "$TMUX_SESSION" 2>/dev/null || true
    if (( WAS_DST_RUNNING == 1 )); then
        echo "[cleanup] Restoring dev server 'dst'..."
        "$HOME/dst/dst_ctl.sh" start >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

tmux kill-session -t "$TMUX_SESSION" 2>/dev/null || true
rm -rf "$CLUSTER_DIR"
mkdir -p "$CLUSTER_DIR/Master" "$CLUSTER_DIR/Caves"

if [[ -f "$SRC_TOKEN" ]]; then
    cp "$SRC_TOKEN" "$CLUSTER_DIR/cluster_token.txt"
    chmod 600 "$CLUSTER_DIR/cluster_token.txt"
fi

cat > "$CLUSTER_DIR/cluster.ini" <<'EOF'
[GAMEPLAY]
game_mode = endless
max_players = 6
pvp = false
pause_when_empty = false

[NETWORK]
tick_rate = 30
lan_only_cluster = false
offline_cluster = false
cluster_name = BossMeter SelfTest
cluster_description = Automated headless self-test cluster
cluster_password = selftest_private
autosaver_enabled = false
cluster_language = zh

[MISC]
console_enabled = true

[SHARD]
shard_enabled = true
bind_ip = 127.0.0.1
master_ip = 127.0.0.1
master_port = 11888
cluster_key = bossmeter_selftest_key
EOF

cat > "$CLUSTER_DIR/Master/server.ini" <<'EOF'
[NETWORK]
server_port = 11999

[SHARD]
is_master = true
name = Master
id = 1

[STEAM]
master_server_port = 27028
authentication_port = 8778

[ACCOUNT]
encode_user_path = true
EOF

cat > "$CLUSTER_DIR/Caves/server.ini" <<'EOF'
[NETWORK]
server_port = 11998

[SHARD]
is_master = false
name = Caves
id = 2

[STEAM]
master_server_port = 27027
authentication_port = 8777

[ACCOUNT]
encode_user_path = true
EOF

cat > "$CLUSTER_DIR/Caves/worldgenoverride.lua" <<'EOF'
KLEI     1 return {
    override_enabled = true,
    worldgen_preset = "DST_CAVE",
    settings_preset = "DST_CAVE",
}
EOF

MODOVERRIDES='return {
    ["BossMeter"] = {
        enabled = true,
        configuration_options = {
            hud_indicator = true,
            toggle_key = "KEY_K",
            history_limit = 50,
            combat_timeout = 15,
        },
    },
    ["BossMeterSelfTest"] = {
        enabled = true,
        configuration_options = {},
    },
}'
printf '%s\n' "$MODOVERRIDES" > "$CLUSTER_DIR/Master/modoverrides.lua"
printf '%s\n' "$MODOVERRIDES" > "$CLUSTER_DIR/Caves/modoverrides.lua"

tmux new-session -d -s "$TMUX_SESSION" -n Master \
    "cd \"$DST_DIR/bin64\" && exec box64 ./dontstarve_dedicated_server_nullrenderer_x64 -console -cluster \"$CLUSTER_NAME\" -shard Master -port 11999"
tmux new-window -t "$TMUX_SESSION:" -n Caves \
    "cd \"$DST_DIR/bin64\" && exec box64 ./dontstarve_dedicated_server_nullrenderer_x64 -console -cluster \"$CLUSTER_NAME\" -shard Caves -port 11998"

MASTER_LOG="$CLUSTER_DIR/Master/server_log.txt"
CAVES_LOG="$CLUSTER_DIR/Caves/server_log.txt"

echo "[wait] Waiting up to ${TIMEOUT_SEC}s for [BossMeterTest] DONE..."
elapsed=0
done_found=0
while (( elapsed < TIMEOUT_SEC )); do
    if [[ -f "$MASTER_LOG" ]] && grep -q "\[BossMeterTest\] DONE" "$MASTER_LOG"; then
        done_found=1
        break
    fi
    if [[ -f "$MASTER_LOG" ]] && grep -q "ID_DST_INITIALIZATION_FAILED" "$MASTER_LOG"; then
        echo "[error] Master failed to initialize!"
        break
    fi
    if ! tmux has-session -t "$TMUX_SESSION" 2>/dev/null; then
        echo "[error] tmux session exited unexpectedly"
        break
    fi
    sleep 2
    elapsed=$((elapsed + 2))
done

echo "=== [4/4] Self-Test Summary (elapsed ${elapsed}s) ==="
if [[ -f "$MASTER_LOG" ]]; then
    grep "\[BossMeterTest\]" "$MASTER_LOG" || true
fi
if [[ -f "$CAVES_LOG" ]]; then
    grep "\[BossMeterTest\]" "$CAVES_LOG" || true
fi

lua_errs=0
for logf in "$MASTER_LOG" "$CAVES_LOG"; do
    if [[ -f "$logf" ]] && grep -q "LUA ERROR" "$logf"; then
        echo "--- LUA ERRORS in $logf ---"
        grep -A 8 "LUA ERROR" "$logf" | head -40
        lua_errs=1
    fi
done

if (( done_found == 0 )); then
    echo "[error] Timed out waiting for [BossMeterTest] DONE!"
    [[ -f "$MASTER_LOG" ]] && tail -30 "$MASTER_LOG"
    exit 1
fi
if grep -q "\[BossMeterTest\] FAIL" "$MASTER_LOG" 2>/dev/null || grep -q "\[BossMeterTest\] CAVES_FAIL" "$CAVES_LOG" 2>/dev/null; then
    echo "[error] One or more BossMeterTest assertions FAILED!"
    exit 1
fi
if (( lua_errs != 0 )); then
    echo "[error] LUA ERROR detected in server logs!"
    exit 1
fi
echo "[ok] All L3 headless server self-tests PASSED with 0 LUA ERRORs!"
REMOTE_EOF
