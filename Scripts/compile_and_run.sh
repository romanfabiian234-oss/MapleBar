#!/usr/bin/env bash
# Build and relaunch this checkout's MapleBar.app only; never signal CodexBar.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="${ROOT_DIR}/MapleBar.app"
APP_PROCESS_PATTERN="${APP_BUNDLE}/Contents/MacOS/MapleBar"
LOCK_KEY="$(printf '%s' "${ROOT_DIR}" | shasum -a 256 | cut -c1-8)"
LOCK_DIR="${TMPDIR:-/tmp}/maplebar-compile-and-run-${LOCK_KEY}"
LOCK_PID_FILE="${LOCK_DIR}/pid"
WAIT_FOR_LOCK=0
LOCK_HELD=0
STOP_ONLY=0
RUN_TESTS=0
DEBUG_LLDB=0
RELEASE_ARCHES=""
SIGNING_MODE="${CODEXBAR_SIGNING:-}"
CLEAR_ADHOC_KEYCHAIN=0

log()  { printf '%s\n' "$*"; }
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

delete_keychain_service_items() {
  local service="$1"
  security delete-generic-password -s "${service}" >/dev/null 2>&1 || true
  while security delete-generic-password -s "${service}" >/dev/null 2>&1; do
    :
  done
}

# Ensure Swift >= 5.5 (required for --arch flag in swift build)
ensure_swift_version() {
  local swift_output
  local swift_ver
  swift_output=$(swift --version 2>&1 || true)
  if [[ "$swift_output" =~ (Apple[[:space:]]+)?Swift[[:space:]]+version[[:space:]]+([0-9]+)\.([0-9]+)(\.[0-9]+)? ]]; then
    swift_ver="${BASH_REMATCH[2]}.${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
  else
    fail "Swift >= 5.5 required (found ${swift_output:-none}). Install Xcode or update swiftly."
  fi
  local major minor
  major=$(echo "$swift_ver" | cut -d. -f1)
  minor=$(echo "$swift_ver" | cut -d. -f2)
  if [[ "${major:-0}" -ge 6 ]] || { [[ "${major:-0}" -eq 5 ]] && [[ "${minor:-0}" -ge 5 ]]; }; then
    return 0
  fi
  # Try Xcode toolchain
  local xcrun_swift
  xcrun_swift=$(xcrun --find swift 2>/dev/null || true)
  if [[ -n "$xcrun_swift" && -x "$xcrun_swift" ]]; then
    log "WARN: PATH swift is v${swift_ver}; switching to Xcode toolchain at $(dirname "$xcrun_swift")"
    export PATH="$(dirname "$xcrun_swift"):$PATH"
    return 0
  fi
  fail "Swift >= 5.5 required (found ${swift_ver:-none}). Install Xcode or update swiftly."
}

has_signing_identity() {
  local identity="${1:-}"
  if [[ -z "${identity}" ]]; then
    return 1
  fi
  security find-identity -p codesigning -v 2>/dev/null | grep -F "${identity}" >/dev/null 2>&1
}

detect_codesigning_identity() {
  local identities
  identities="$(security find-identity -p codesigning -v 2>/dev/null || true)"
  awk '
    index($0, "\"Developer ID Application:") {
      sub(/^[^\"]*\"/, "")
      sub(/\".*$/, "")
      if ($0 ~ /\([A-Z0-9]{10}\)$/) {
        print
        exit
      }
    }
  ' <<<"${identities}"
}

resolve_signing_mode() {
  if [[ -n "$SIGNING_MODE" ]]; then
    if [[ "$SIGNING_MODE" == "identity" && -z "${APP_IDENTITY:-}" ]]; then
      fail "Provide your own APP_IDENTITY for identity signing."
    fi
    return
  fi
  # Preview installs are ad hoc. Never auto-select the original author's Developer ID.
  SIGNING_MODE="adhoc"
}


run_step() {
  local label="$1"; shift
  log "==> ${label}"
  if ! "$@"; then
    fail "${label} failed"
  fi
}

cleanup() {
  if [[ "$LOCK_HELD" == 1 && $(cat "$LOCK_PID_FILE" 2>/dev/null) == "$$" ]]; then
    rm -rf "${LOCK_DIR}"
  fi
}

acquire_lock() {
  while true; do
    if mkdir "${LOCK_DIR}" 2>/dev/null; then
      echo "$$" > "${LOCK_PID_FILE}"
      LOCK_HELD=1
      return 0
    fi

    local existing_pid=""
    if [[ -f "${LOCK_PID_FILE}" ]]; then
      existing_pid="$(cat "${LOCK_PID_FILE}" 2>/dev/null || true)"
    fi

    if [[ -n "${existing_pid}" ]] && kill -0 "${existing_pid}" 2>/dev/null; then
      if [[ "${WAIT_FOR_LOCK}" == "1" ]]; then
        log "==> Another agent is compiling (pid ${existing_pid}); waiting..."
        while kill -0 "${existing_pid}" 2>/dev/null; do
          sleep 1
        done
        continue
      fi
      log "==> Another agent is compiling (pid ${existing_pid}); re-run with --wait."
      exit 0
    fi

    rm -rf "${LOCK_DIR}"
  done
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

checkout_maplebar_pids() {
  local pid command
  while IFS= read -r pid; do
    command="$(ps -ww -p "$pid" -o comm= 2>/dev/null)" || continue
    if [[ "$command" == "$APP_PROCESS_PATTERN" ]]; then
      printf '%s\n' "$pid"
    fi
  done < <(pgrep -x MapleBar || true)
}

stop_checkout_maplebar() {
  # Match the actual executable path before signaling a candidate.
  local pid
  while IFS= read -r pid; do
    kill "$pid" 2>/dev/null || true
  done < <(checkout_maplebar_pids)
  for _ in {1..25}; do
    if [[ -z $(checkout_maplebar_pids) ]]; then
      return 0
    fi
    sleep 0.2
  done
  fail "Existing MapleBar from this checkout did not exit; close it manually."
}

# 1) Ensure a single runner instance.
for arg in "$@"; do
  case "${arg}" in
    --wait|-w) WAIT_FOR_LOCK=1 ;;
    --stop) STOP_ONLY=1 ;;
    --test|-t) RUN_TESTS=1 ;;
    --debug-lldb) DEBUG_LLDB=1 ;;
    --clear-adhoc-keychain) CLEAR_ADHOC_KEYCHAIN=1 ;;
    --release-universal) RELEASE_ARCHES="arm64 x86_64" ;;
    --release-arches=*) RELEASE_ARCHES="${arg#*=}" ;;
    --help|-h)
      log "Usage: $(basename "$0") [--stop] [--wait] [--test] [--debug-lldb] [--clear-adhoc-keychain] [--release-universal] [--release-arches=\"arm64 x86_64\"]"
      exit 0
      ;;
    *)
      ;;
  esac
done

if [[ "$STOP_ONLY" == 1 ]]; then
  acquire_lock
  stop_checkout_maplebar
  exit 0
fi

ensure_swift_version
resolve_signing_mode
if [[ "${CLEAR_ADHOC_KEYCHAIN}" == "1" && "${SIGNING_MODE}" != "adhoc" ]]; then
  fail "--clear-adhoc-keychain is only supported when using adhoc signing."
fi
if [[ "${SIGNING_MODE}" == "adhoc" ]]; then
  log "==> Signing: adhoc (set APP_IDENTITY or install a dev cert to avoid keychain prompts)"
else
  log "==> Signing: ${APP_IDENTITY:-Developer ID Application}"
fi

acquire_lock

# 2) Stop only this checkout's MapleBar executable.
log "==> Closing this checkout's MapleBar if running"
stop_checkout_maplebar

if [[ "$CLEAR_ADHOC_KEYCHAIN" == "1" ]]; then
  fail "Keychain reset is unavailable for MapleBar preview; existing credentials are preserved."
fi

# 3) Package (release build happens inside package_app.sh).
if [[ "${RUN_TESTS}" == "1" ]]; then
  run_step "sharded swift tests" "${ROOT_DIR}/Scripts/test.sh"
fi
if [[ "${DEBUG_LLDB}" == "1" && -n "${RELEASE_ARCHES}" ]]; then
  fail "--release-arches is only supported for release packaging"
fi
HOST_ARCH="$(uname -m)"
ARCHES_VALUE="${HOST_ARCH}"
if [[ -n "${RELEASE_ARCHES}" ]]; then
  ARCHES_VALUE="${RELEASE_ARCHES}"
fi
PACKAGE_ENV=(
  ARCHES="${ARCHES_VALUE}"
)
if [[ "${DEBUG_LLDB}" == "1" ]]; then
  run_step "package app" env CODEXBAR_ALLOW_LLDB=1 "${PACKAGE_ENV[@]}" "${ROOT_DIR}/Scripts/package_app.sh" debug
else
  if [[ -n "${SIGNING_MODE}" ]]; then
    run_step "package app" env CODEXBAR_SIGNING="${SIGNING_MODE}" "${PACKAGE_ENV[@]}" "${ROOT_DIR}/Scripts/package_app.sh"
  else
    run_step "package app" env "${PACKAGE_ENV[@]}" "${ROOT_DIR}/Scripts/package_app.sh"
  fi
fi

# 4) Launch the packaged app.
log "==> launch app"
if ! open "${APP_BUNDLE}"; then
  log "WARN: launch app returned non-zero; falling back to direct binary launch."
  "${APP_BUNDLE}/Contents/MacOS/MapleBar" >/dev/null 2>&1 &
  disown
fi

# 5) Verify the app stays up for at least a moment (launch can be >1s on some systems).
for _ in {1..10}; do
  if [[ -n $(checkout_maplebar_pids) ]]; then
    log "OK: MapleBar is running."
    exit 0
  fi
  sleep 0.4
done
fail "App exited immediately. Check crash logs in Console.app (User Reports)."
