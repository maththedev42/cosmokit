#!/usr/bin/env bash
set -euo pipefail

# Probe iPhone Duo foldable Simulator capture with cosmokit.
#
# Inspects the local Xcode/simctl environment and, when a foldable (iPhone Duo)
# simulator runtime is installed (or a device is passed via --device), runs
# `cosmokit --json capture` and `cosmokit --json record --duration 2` across
# default, --display internal and --display external, measuring each artifact.
#
# Non-destructive: when no compatible foldable runtime is installed it prints a
# SKIP diagnostic and exits 0 without creating or booting any simulator. Any
# simulator it creates or boots and all temporary artifacts are cleaned up on
# exit unless KEEP_ARTIFACTS=1 is set.
#
# Usage: bash cli/scripts/probe-foldable-capture.sh [--device <udid|name>]

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEVICE_ARG=""

usage() {
  echo "usage: $0 [--device <udid|name>]"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)
      [[ $# -ge 2 ]] || { echo "error: --device requires a value" >&2; exit 2; }
      DEVICE_ARG=$2
      shift 2
      ;;
    --device=*)
      DEVICE_ARG=${1#*=}
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$DEVICE_ARG" ]]; then
        echo "error: unexpected argument: $1" >&2
        usage >&2
        exit 2
      fi
      DEVICE_ARG=$1
      shift
      ;;
  esac
done

for command in xcrun jq sips; do
  command -v "$command" >/dev/null 2>&1 || { echo "error: $command is required" >&2; exit 2; }
done

first_line() {
  local line
  line=$(awk 'NF { print; exit }' "$1" 2>/dev/null || true)
  if [[ -n "$line" ]]; then printf '%s\n' "$line"; else printf '%s\n' "-"; fi
}

probe_help() {
  local label=$1
  shift
  local out rc=0 line
  out=$("$@" 2>&1) || rc=$?
  line=$(awk 'NF { print; exit }' <<< "$out")
  [[ -n "$line" ]] || line="-"
  printf '%s: exit=%s first-line=%s\n' "$label" "$rc" "$line"
}

image_size() {
  local file=$1 info width height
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

file_size_bytes() {
  local file=$1
  if command -v stat >/dev/null 2>&1; then
    stat -f '%z' "$file" 2>/dev/null && return 0
  fi
  wc -c < "$file" | tr -d ' '
}

video_metadata() {
  local file=$1
  if command -v ffprobe >/dev/null 2>&1; then
    ffprobe -v error -select_streams v:0 \
      -show_entries stream=codec_name,width,height -show_entries format=duration \
      -of default=noprint_wrappers=1:nokey=1 "$file" 2>/dev/null | paste -sd ',' - - - - 2>/dev/null && return 0
  fi
  if command -v mdls >/dev/null 2>&1; then
    mdls -name kMDItemCodecs -name kMDItemPixelWidth -name kMDItemPixelHeight -name kMDItemDurationSeconds "$file" 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g' && return 0
  fi
  printf '%s\n' "n/a"
}

# --- Diagnostics -----------------------------------------------------------

echo "== foldable capture probe =="
XCODE_VERSION=$(xcodebuild -version 2>&1 | paste -sd ' ' - || echo "unavailable")
echo "xcode: ${XCODE_VERSION:-unavailable}"

IO_HELP=$(xcrun simctl io --help 2>&1 || true)
if grep -q -- '--display' <<< "$IO_HELP"; then
  echo "simctl-io: --display supported"
else
  echo "simctl-io: --display NOT found in help"
fi
if grep -q -- '--mask' <<< "$IO_HELP"; then
  echo "simctl-io: --mask supported"
else
  echo "simctl-io: --mask NOT found in help"
fi

probe_help "simctl-io-screenshot-help" xcrun simctl io screenshot --help
probe_help "simctl-io-recordVideo-help" xcrun simctl io recordVideo --help

RUNTIMES_JSON=$(xcrun simctl list runtimes --json)
DEVICETYPES_JSON=$(xcrun simctl list devicetypes --json)
DEVICES_JSON=$(xcrun simctl list devices --json)

RUNTIME_LINES=$(jq -r '.runtimes[]? | "\(.name) (\(.version) - \(.buildversion // "?")) identifier=\(.identifier) available=\(.isAvailable)"' <<< "$RUNTIMES_JSON")
echo "runtimes:"
if [[ -n "$RUNTIME_LINES" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && echo "  - $line"
  done <<< "$RUNTIME_LINES"
else
  echo "  - none"
fi

DUO_TYPE_LINES=$(jq -r '.devicetypes[]? | select(((.name // "") | test("duo|foldable"; "i")) or ((.identifier // "") | test("duo|foldable"; "i"))) | "\(.name) identifier=\(.identifier) minRuntime=\(.minRuntimeVersionString // "n/a") model=\(.modelIdentifier // "n/a")"' <<< "$DEVICETYPES_JSON")
echo "duo-device-type:"
if [[ -n "$DUO_TYPE_LINES" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && echo "  - $line"
  done <<< "$DUO_TYPE_LINES"
else
  echo "  - not found"
fi

DUO_RUNTIME_LINES=$(jq -r '.runtimes[]? | select(.isAvailable == true) | select((.supportedDeviceTypes // []) | any((.identifier // "") | test("duo|foldable"; "i"))) | "\(.name) (\(.version)) identifier=\(.identifier)"' <<< "$RUNTIMES_JSON")
echo "duo-runtime:"
if [[ -n "$DUO_RUNTIME_LINES" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && echo "  - $line"
  done <<< "$DUO_RUNTIME_LINES"
else
  echo "  - none compatible with iPhone Duo installed"
fi

EXISTING_DUO_LINES=$(jq -r '.devices | to_entries[] | .key as $rt | .value[]? | select((.deviceTypeIdentifier // "") | test("duo|foldable"; "i")) | "\(.name) udid=\(.udid) state=\(.state) runtime=\($rt)"' <<< "$DEVICES_JSON")
echo "duo-devices:"
if [[ -n "$EXISTING_DUO_LINES" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && echo "  - $line"
  done <<< "$EXISTING_DUO_LINES"
else
  echo "  - none"
fi

# --- Resolve a Duo simulator ----------------------------------------------

UDID=""
BOOTED_BY_SCRIPT=0
CREATED_BY_SCRIPT=0
ARTIFACTS=""

cleanup() {
  local rc=$?
  if [[ "$BOOTED_BY_SCRIPT" == 1 && -n "$UDID" ]]; then
    xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
  fi
  if [[ "$CREATED_BY_SCRIPT" == 1 && -n "$UDID" ]]; then
    xcrun simctl delete "$UDID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$ARTIFACTS" && -d "$ARTIFACTS" ]]; then
    if [[ "${KEEP_ARTIFACTS:-0}" == 1 ]]; then
      echo "Artifacts kept: $ARTIFACTS"
    else
      rm -rf "$ARTIFACTS"
      echo "Cleaned temporary artifacts: $ARTIFACTS"
    fi
  fi
  exit "$rc"
}
trap cleanup EXIT

if [[ -n "$DEVICE_ARG" ]]; then
  UDID=$(jq -r --arg q "$DEVICE_ARG" '.devices[][]? | select(.udid == $q or .name == $q) | .udid' <<< "$DEVICES_JSON" | head -n 1)
  if [[ -z "$UDID" ]]; then
    echo "error: no simulator matches --device \"$DEVICE_ARG\"" >&2
    exit 1
  fi
  echo "device: $DEVICE_ARG -> $UDID"
else
  if [[ -z "$DUO_RUNTIME_LINES" || -z "$DUO_TYPE_LINES" ]]; then
    echo "SKIP: no compatible foldable/iPhone Duo simulator runtime installed; detected runtimes: $(printf '%s' "$RUNTIME_LINES" | paste -sd ';' - | sed 's/  */ /g'); Duo device type: $(printf '%s' "$DUO_TYPE_LINES" | paste -sd ';' - || echo 'not found')"
    exit 0
  fi
  UDID=$(printf '%s\n' "$EXISTING_DUO_LINES" | awk 'NF { sub(/^.*udid=/, ""); sub(/ .*$/, ""); print; exit }')
  if [[ -z "$UDID" ]]; then
    DUO_TYPE_ID=$(jq -r '.devicetypes[]? | select(((.name // "") | test("duo|foldable"; "i")) or ((.identifier // "") | test("duo|foldable"; "i"))) | .identifier' <<< "$DEVICETYPES_JSON" | head -n 1)
    DUO_RUNTIME_ID=$(jq -r '.runtimes[]? | select(.isAvailable == true) | select((.supportedDeviceTypes // []) | any((.identifier // "") | test("duo|foldable"; "i"))) | .identifier' <<< "$RUNTIMES_JSON" | head -n 1)
    UDID=$(xcrun simctl create "CosmoKit Duo Probe" "$DUO_TYPE_ID" "$DUO_RUNTIME_ID")
    CREATED_BY_SCRIPT=1
    echo "device: created temporary Duo $UDID"
  else
    echo "device: using existing Duo $UDID"
  fi
fi

DEVICE_STATE=$(jq -r --arg u "$UDID" '.devices[][]? | select(.udid == $u) | .state' <<< "$DEVICES_JSON" | head -n 1)
if [[ "$DEVICE_STATE" != "Booted" ]]; then
  xcrun simctl boot "$UDID"
  BOOTED_BY_SCRIPT=1
  xcrun simctl bootstatus "$UDID" -b >/dev/null
  echo "device: booted $UDID"
fi

ARTIFACTS=$(mktemp -d "${TMPDIR:-/tmp}/cosmokit-foldable-probe.XXXXXX")
echo "udid: $UDID"
echo "artifacts: $ARTIFACTS"

# --- Exercise cosmokit capture and record ---------------------------------

cosmokit_cmd() {
  if [[ -n "${COSMOKIT_BIN:-}" ]]; then
    "$COSMOKIT_BIN" "$@"
  elif [[ -x "$ROOT_DIR/cli/.build/debug/cosmokit" ]]; then
    "$ROOT_DIR/cli/.build/debug/cosmokit" "$@"
  elif [[ -x "$ROOT_DIR/cli/.build/release/cosmokit" ]]; then
    "$ROOT_DIR/cli/.build/release/cosmokit" "$@"
  else
    swift run --package-path "$ROOT_DIR/cli" cosmokit "$@"
  fi
}

probe_capture() {
  local name=$1
  shift
  local dir="$ARTIFACTS/capture-$name"
  local out_file="$dir/stdout.json"
  local err_file="$dir/stderr"
  local rc=0
  mkdir -p "$dir"
  cosmokit_cmd --json capture "$UDID" --output "$dir" "$@" >"$out_file" 2>"$err_file" || rc=$?
  printf 'case=capture-%s exit=%s stderr=%s\n' "$name" "$rc" "$(first_line "$err_file")"
  if [[ "$rc" == 0 ]]; then
    local paths path size
    paths=$(jq -r '([.path] + ((.displays // []) | map(.path))) | unique | .[]' "$out_file" 2>/dev/null || true)
    if [[ -n "$paths" ]]; then
      while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        if [[ -f "$path" ]]; then
          size=$(image_size "$path")
        else
          size="missing"
        fi
        printf 'case=capture-%s image=%s pixels=%s\n' "$name" "$path" "$size"
      done <<< "$paths"
    else
      printf 'case=capture-%s image=n/a pixels=n/a\n' "$name"
    fi
  fi
}

probe_record() {
  local name=$1
  shift
  local dir="$ARTIFACTS/record-$name"
  local out_file="$dir/stdout.json"
  local err_file="$dir/stderr"
  local rc=0
  mkdir -p "$dir"
  cosmokit_cmd --json record "$UDID" --output "$dir" --duration 2 "$@" >"$out_file" 2>"$err_file" || rc=$?
  printf 'case=record-%s exit=%s stderr=%s\n' "$name" "$rc" "$(first_line "$err_file")"
  if [[ "$rc" == 0 ]]; then
    local path size metadata
    path=$(jq -r '.path // empty' "$out_file" 2>/dev/null || true)
    if [[ -n "$path" && -f "$path" ]]; then
      size=$(file_size_bytes "$path")
      metadata=$(video_metadata "$path")
    else
      path="missing"
      size="n/a"
      metadata="n/a"
    fi
    printf 'case=record-%s video=%s size_bytes=%s metadata=%s\n' "$name" "$path" "$size" "$metadata"
  fi
}

for target in default internal external; do
  case "$target" in
    default)
      probe_capture "default"
      probe_record "default"
      ;;
    internal)
      probe_capture "$target" --display internal
      probe_record "$target" --display internal
      ;;
    external)
      probe_capture "$target" --display external
      probe_record "$target" --display external
      ;;
  esac
done

echo "== probe complete =="
