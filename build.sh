#!/bin/bash
# SecMon — сборка + MacAgent + деплой на iPad
set -euo pipefail
cd "$(dirname "$0")"

IPAD_UDID="0634489ec6e134b887816fa1007ffe59afa9cc26"
IPAD_WIFI_IP="${IPAD_WIFI_IP:-192.168.0.171}"
BUNDLE_ID="com.secmon.app"
MAC_LOG=~/Projects/APP-external-monitor/logs/e2e.log
LOG_DIR="$(pwd)/logs"
SECMON_LOG="$LOG_DIR/secmon.log"
ENDPOINTS_FILE="SecMon/NetworkEndpoints.swift"
MAC_HOST="$(ipconfig getifaddr en0 2>/dev/null || true)"
MAC_HOST="${MAC_HOST:-192.168.0.17}"

mkdir -p "$LOG_DIR"
: > "$SECMON_LOG"
echo "=== SecMon build session $(date -u +"%Y-%m-%dT%H:%M:%SZ") mac=$MAC_HOST ===" >> "$SECMON_LOG"

clean_cache() {
  echo "[0/5] Cleaning build cache (app on iPad is kept, will be updated)..."
  rm -rf ~/Library/Developer/Xcode/DerivedData/SecMon-* "$LOG_DIR/.device-pull" 2>/dev/null || true
}

update_mac_host() {
  cat > "$ENDPOINTS_FILE" <<EOF
import Foundation

/// Mac TCP host — updated by build.sh from \`ipconfig getifaddr en0\`.
enum NetworkEndpoints {
    static let host = "$MAC_HOST"
    static let videoPort: UInt16 = 9876
}
EOF
  echo "  Mac host for iPad: $MAC_HOST:9876"
}

check_network() {
  local mac_subnet="${MAC_HOST%.*}"
  local ipad_subnet="${IPAD_WIFI_IP%.*}"
  echo "  iPad WiFi: $IPAD_WIFI_IP"
  echo "  Mac WiFi:  $MAC_HOST"
  if [ "$mac_subnet" = "$ipad_subnet" ]; then
    echo "  Network: same subnet ($mac_subnet.0/24) ✓"
  else
    echo "  WARNING: different subnets — iPad may not reach Mac"
  fi
  if ping -c 1 -W 2 "$IPAD_WIFI_IP" >/dev/null 2>&1; then
    echo "  Ping iPad: OK"
  else
    echo "  WARNING: cannot ping iPad at $IPAD_WIFI_IP"
  fi
  if lsof -i :9876 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "  Mac port 9876: listening ✓"
  else
    echo "  WARNING: Mac port 9876 not listening"
  fi
}

pull_secmon_logs() {
  local tmp="$LOG_DIR/.device-pull"
  rm -rf "$tmp"
  mkdir -p "$tmp"
  if ios-deploy -i "$IPAD_UDID" -1 "$BUNDLE_ID" -w Documents/secmon.log -2 "$SECMON_LOG" >/dev/null 2>&1 \
     && [ -s "$SECMON_LOG" ]; then
    return 0
  fi
  if ios-deploy -i "$IPAD_UDID" -1 "$BUNDLE_ID" -w Documents -2 "$tmp" >/dev/null 2>&1; then
    local dev_log
    dev_log=$(find "$tmp" -name "secmon.log" -type f 2>/dev/null | head -1)
    if [ -n "$dev_log" ] && [ -f "$dev_log" ]; then
      cp "$dev_log" "$SECMON_LOG"
      return 0
    fi
  fi
  return 1
}

start_syslog_capture() {
  SYSLOG_LOG="$LOG_DIR/secmon-syslog.log"
  : > "$SYSLOG_LOG"
  if command -v idevicesyslog &>/dev/null; then
    idevicesyslog -u "$IPAD_UDID" 2>&1 \
      | grep --line-buffered -E '\[SecMon\]' \
      >> "$SYSLOG_LOG" &
    SYSLOG_PID=$!
    # Also append to combined log for live tail during build.
    tail -f "$SYSLOG_LOG" >> "$SECMON_LOG" 2>/dev/null &
    SYSLOG_TAIL_PID=$!
  fi
}

echo "=== SecMon Build + Deploy ==="
echo "  App log file: $SECMON_LOG"
update_mac_host
check_network

clean_cache

# ── 1. Убить старые процессы ──────────────────────────────────────────────────
echo "[1/5] Stopping old processes..."
killall iproxy "External Monitor" 2>/dev/null || true
sleep 1

# ── 2. Собрать iOS-приложение ─────────────────────────────────────────────────
echo "[2/5] Building SecMon..."
xcodegen generate
XCODEPROJ="$(pwd)/SecMon.xcodeproj"
[ ! -d "$XCODEPROJ" ] && { echo "ERROR: SecMon.xcodeproj not found after xcodegen"; exit 1; }
xcodebuild -project "$XCODEPROJ" -scheme SecMon -configuration Debug clean >/dev/null 2>&1 || true

xcodebuild \
  -project "$XCODEPROJ" \
  -scheme "SecMon" \
  -destination "id=$IPAD_UDID" \
  -allowProvisioningUpdates \
  -configuration Debug \
  build 2>&1 \
  | grep -E "(error:|BUILD (SUCCEEDED|FAILED))" \
  | grep -v deprecated \
  | head -10

APP=$(find ~/Library/Developer/Xcode/DerivedData/SecMon-* \
  -name "SecMon.app" -path "*/Debug-iphoneos/*" -not -path "*/Index.noindex/*" 2>/dev/null | head -1)
[ -z "$APP" ] && { echo "ERROR: SecMon.app not found after build"; exit 1; }
echo "  App: $APP"

# ── 3. Запустить MacAgent ─────────────────────────────────────────────────────
echo "[3/5] Starting MacAgent..."
MAC_APP=$(find ~/Library/Developer/Xcode/DerivedData/ExternalMonitorMac-* \
  -name "External Monitor.app" -maxdepth 8 2>/dev/null | head -1)
if [ -n "$MAC_APP" ]; then
  open "$MAC_APP" --args --start-ios
  sleep 2
  echo "  Started: $MAC_APP"
else
  echo "  WARNING: MacAgent not found in DerivedData"
fi

if ! lsof -i :9876 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "  WARNING: port 9876 not listening — MacAgent may not be ready"
fi

# ── 4. Установить + запустить SecMon на iPad ──────────────────────────────────
echo "[4/5] Deploying to iPad..."
start_syslog_capture

BIN="$APP/SecMon"
BUILD_UUID=$(dwarfdump --uuid "$BIN" 2>/dev/null | awk '/UUID:/ {print $2; exit}')
echo "  Build UUID: ${BUILD_UUID:-unknown}"

# ios-deploy reliably replaces the binary; ideviceinstaller sometimes leaves an old build.
if command -v ios-deploy &>/dev/null; then
  ios-deploy -i "$IPAD_UDID" -b "$APP" -W 2>&1 | tail -5 || true
elif command -v ideviceinstaller &>/dev/null; then
  ideviceinstaller -u "$IPAD_UDID" -U -i "$APP" 2>&1 | tail -5 || ideviceinstaller -u "$IPAD_UDID" -i "$APP" 2>&1 | tail -5 || true
else
  echo "  ERROR: neither ios-deploy nor ideviceinstaller found"
  exit 1
fi

sleep 1
echo "  Launch: открой SecMon на iPad вручную (auto-launch через lldb блокируется iOS 12)"
echo "  Waiting 30s — ОТКРОЙ SecMon на iPad СЕЙЧАС..."
sleep 30
pull_secmon_logs || true
echo "  SecMon log lines: $(grep -c '\[SecMon\]' "$SECMON_LOG" 2>/dev/null || echo 0)"
grep '\[SecMon\]' "$SECMON_LOG" 2>/dev/null | tail -15 || true

if [ "${DEPLOY_ONLY:-0}" = "1" ]; then
  kill "${SYSLOG_TAIL_PID:-}" "${SYSLOG_PID:-}" 2>/dev/null || true
  bash scripts/pull-logs.sh >/dev/null 2>&1 || true
  exit 0
fi

# ── 5. Логи ───────────────────────────────────────────────────────────────────
echo ""
echo "[5/5] Watching logs... (Ctrl+C to stop)"
echo "      SecMon log file: $SECMON_LOG"
echo "      MacAgent log:    $MAC_LOG"
echo "      KEY: 'Video client accepted' = iPad connected"
echo ""
sleep 1
(
  while true; do
    pull_secmon_logs >/dev/null 2>&1 || true
    sleep 5
  done
) &
PULL_PID=$!
trap 'kill "$PULL_PID" "${SYSLOG_TAIL_PID:-}" "${SYSLOG_PID:-}" 2>/dev/null || true' EXIT

touch "$SECMON_LOG"
tail -f "$SECMON_LOG" "$MAC_LOG" 2>/dev/null || {
  echo "  Log not found yet — waiting..."
  sleep 5
  tail -f "$MAC_LOG"
}
