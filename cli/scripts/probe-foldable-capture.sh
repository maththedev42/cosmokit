#!/usr/bin/env bash
set -euo pipefail

# Probe how simctl capture behaves on the foldable iPhone Duo simulator:
# per-display screenshots and recordings, so CosmoKit can choose displays
# before the device is widely available. Read-only: never creates, boots or
# downloads a simulator. Without a booted Duo it prints SKIP and exits 0.
#
# Usage: bash cli/scripts/probe-foldable-capture.sh [udid]

SKIP_LINE="SKIP: iPhone Duo needs a booted simulator on the iOS 27.1 runtime"
UDID_ARG=${1:-}

for command in jq xcrun sips; do
  command -v "$command" >/dev/null 2>&1 || { echo "error: $command is required" >&2; exit 2; }
done

DEVICES_JSON=$(xcrun simctl list devices --json)
DUO_UDIDS=$(jq -r '.devices[][] | select(.state == "Booted" and ((.deviceTypeIdentifier // "") | endswith("iPhone-Duo"))) | .udid' <<< "$DEVICES_JSON")

UDID=""
if [[ -n "$UDID_ARG" ]]; then
  if grep -qxF "$UDID_ARG" <<< "$DUO_UDIDS"; then
    UDID=$UDID_ARG
  fi
else
  UDID=$(printf '%s\n' "$DUO_UDIDS" | head -n 1)
fi

if [[ -z "$UDID" ]]; then
  echo "$SKIP_LINE"
  exit 0
fi

ARTIFACTS=$(mktemp -d "${TMPDIR:-/tmp}/cosmokit-duo-probe.XXXXXX")

first_line() {
  local line
  line=$(head -n 1 "$1" 2>/dev/null || true)
  if [[ -n "$line" ]]; then printf '%s\n' "$line"; else printf '%s\n' "-"; fi
}

image_size() {
  local file=$1
  local info width height
  if info=$(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null); then
    width=$(awk '/pixelWidth/ { print $2 }' <<< "$info")
    height=$(awk '/pixelHeight/ { print $2 }' <<< "$info")
    if [[ -n "$width" && -n "$height" ]]; then
      printf '%sx%s\n' "$width" "$height"
      return 0
    fi
  fi
  printf '%s\n' "n/a"
}

report_case() {
  local name=$1 exit_code=$2 stderr_file=$3 artifact=$4
  local size="n/a"
  if [[ -f "$artifact" ]]; then
    size=$(image_size "$artifact")
  fi
  printf 'case=%s exit=%s stderr=%s size=%s artifact=%s\n' \
    "$name" "$exit_code" "$(first_line "$stderr_file")" "$size" "$artifact"
}

run_screenshot() {
  local name=$1
  shift
  local artifact="$ARTIFACTS/$name.png"
  local stderr_file="$ARTIFACTS/$name.stderr"
  local rc=0
  xcrun simctl io "$UDID" screenshot "$@" "$artifact" >/dev/null 2>"$stderr_file" || rc=$?
  report_case "$name" "$rc" "$stderr_file" "$artifact"
}

run_record() {
  local name=$1
  shift
  local artifact="$ARTIFACTS/$name.mov"
  local stderr_file="$ARTIFACTS/$name.stderr"
  local rc=0
  xcrun simctl io "$UDID" recordVideo "$@" "$artifact" >/dev/null 2>"$stderr_file" &
  local pid=$!
  sleep 3
  kill -INT "$pid" 2>/dev/null || true
  (
    sleep 10
    kill -TERM "$pid" 2>/dev/null || true
  ) &
  local watchdog=$!
  wait "$pid" || rc=$?
  kill "$watchdog" 2>/dev/null || true
  wait "$watchdog" 2>/dev/null || true
  report_case "$name" "$rc" "$stderr_file" "$artifact"
}

echo "UDID: $UDID"
echo "Artifacts: $ARTIFACTS"

ENUMERATE_OUT="$ARTIFACTS/enumerate.txt"
ENUMERATE_ERR="$ARTIFACTS/enumerate.stderr"
ENUMERATE_RC=0
xcrun simctl io "$UDID" enumerate >"$ENUMERATE_OUT" 2>"$ENUMERATE_ERR" || ENUMERATE_RC=$?
printf 'case=enumerate exit=%s stderr=%s size=n/a artifact=%s\n' \
  "$ENUMERATE_RC" "$(first_line "$ENUMERATE_ERR")" "$ENUMERATE_OUT"

for display in none 1 3; do
  for mask in ignored black alpha; do
    if [[ "$display" == "none" ]]; then
      name="screenshot-no-display-mask-$mask"
      run_screenshot "$name" --mask="$mask"
    else
      name="screenshot-display-$display-mask-$mask"
      run_screenshot "$name" --display="$display" --mask="$mask"
    fi
  done
done

for display in none 1 3; do
  if [[ "$display" == "none" ]]; then
    name="record-no-display"
    run_record "$name"
  else
    name="record-display-$display"
    run_record "$name" --display="$display"
  fi
done

echo "Artifacts: $ARTIFACTS"
