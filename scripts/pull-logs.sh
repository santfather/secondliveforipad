#!/bin/bash
# Скопировать secmon.log с iPad и объединить с Mac syslog-копией.
set -euo pipefail
cd "$(dirname "$0")/.."

IPAD_UDID="0634489ec6e134b887816fa1007ffe59afa9cc26"
BUNDLE_ID="com.secmon.app"
LOG_DIR="$(pwd)/logs"
DEVICE_LOG="$LOG_DIR/secmon-device.log"
COMBINED_LOG="$LOG_DIR/secmon.log"
tmp="$LOG_DIR/.device-pull"

mkdir -p "$LOG_DIR"
rm -rf "$tmp"
mkdir -p "$tmp"

pulled=0
if ios-deploy -i "$IPAD_UDID" -1 "$BUNDLE_ID" -w Documents/secmon.log -2 "$DEVICE_LOG" 2>/dev/null \
   && [ -s "$DEVICE_LOG" ]; then
  pulled=1
elif ios-deploy -i "$IPAD_UDID" -1 "$BUNDLE_ID" -w Documents -2 "$tmp" 2>/dev/null; then
  dev_log=$(find "$tmp" -name "secmon.log" -type f 2>/dev/null | head -1)
  if [ -n "$dev_log" ] && [ -s "$dev_log" ]; then
    cp "$dev_log" "$DEVICE_LOG"
    pulled=1
  fi
fi

{
  echo "=== Pulled $(date -u +"%Y-%m-%dT%H:%M:%SZ") ==="
  if [ "$pulled" = "1" ]; then
    echo "--- iPad Documents/secmon.log ---"
    cat "$DEVICE_LOG"
  else
    echo "--- iPad Documents/secmon.log: (empty or app not launched yet) ---"
  fi
  if [ -f "$LOG_DIR/secmon-syslog.log" ] && [ -s "$LOG_DIR/secmon-syslog.log" ]; then
    echo "--- Mac syslog capture [SecMon] ---"
    cat "$LOG_DIR/secmon-syslog.log"
  fi
} > "$COMBINED_LOG"

if [ "$pulled" = "1" ]; then
  echo "$COMBINED_LOG (device log: $DEVICE_LOG)"
  exit 0
fi

echo "Device log empty — launch SecMon on iPad, then run again." >&2
echo "$COMBINED_LOG (syslog only)"
exit 0
