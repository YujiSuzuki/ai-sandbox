#!/bin/bash
# simulator-boot.sh
# @timeout: 180
# Boot an iOS Simulator device headlessly and wait until it is ready.
#
# Why this exists: simulator-app-reset.sh (`simctl privacy` / `simctl uninstall`)
# only works on a booted device, but a device is usually shut down between
# runs -- xcodebuild may shut down a device it booted itself, so right after
# xcode-test.sh the device is typically Shutdown. This is the way to bring it up
# before a reset. Does not open Simulator.app. A device that is already booted
# is left as it is.
#
# Usage:
#   simulator-boot.sh [--device <udid>]
#
#   --device <udid>  Simulator device UDID. Auto-selects the latest available
#                     iOS iPhone simulator if omitted (same logic as
#                     simulator-app-reset.sh and xcode-test.sh).
#
# Examples:
#   simulator-boot.sh
#   simulator-boot.sh --device <udid>
# ---
# iOS シミュレータのデバイスをヘッドレスで起動し、準備完了まで待つスクリプトです。
#
# 存在理由: simulator-app-reset.sh(`simctl privacy` / `simctl uninstall`)は
# 起動中のデバイスにしか使えませんが、デバイスは通常、実行と実行の間は
# シャットダウンされています。xcodebuild は自分で起動したデバイスを終了する
# ことがあるため、xcode-test.sh の直後は Shutdown になっているのが普通です。
# リセットの前にデバイスを起動する手段がこれです。Simulator.app の画面は
# 開きません。すでに起動済みのデバイスはそのままにします。
#
# 使い方:
#   simulator-boot.sh [--device <udid>]
#
#   --device <udid>  シミュレータデバイスのUDID。省略時は simulator-app-reset.sh
#                     や xcode-test.sh と同じロジックで最新のiPhoneシミュレータを
#                     自動選択。
#
# 例:
#   simulator-boot.sh
#   simulator-boot.sh --device <udid>

set -uo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

header() { echo -e "${BLUE}=== $* ===${NC}"; }
info()   { echo -e "${GREEN}[INFO]${NC} $*"; }
ok()     { echo -e "${GREEN}[OK]${NC} $*"; }
warn()   { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail()   { echo -e "${RED}[NG]${NC} $*"; }

DEVICE=""

while [ $# -gt 0 ]; do
    case "$1" in
        --device)
            [ $# -lt 2 ] && { fail "--device requires an argument"; exit 1; }
            DEVICE="$2"
            shift 2
            ;;
        *)
            echo "Error: unknown argument '$1'" >&2
            echo "Usage: simulator-boot.sh [--device <udid>]" >&2
            exit 1
            ;;
    esac
done

OS="$(uname -s)"
if [ "$OS" != "Darwin" ]; then
    fail "This script requires macOS (xcrun simctl). Host is '$OS'."
    exit 1
fi

for bin in xcrun jq; do
    if ! command -v "$bin" >/dev/null 2>&1; then
        fail "${bin} not found."
        exit 1
    fi
done

if [ -z "$DEVICE" ]; then
    DEVICE=$(xcrun simctl list devices available -j 2>/dev/null | jq -r '
        .devices
        | to_entries
        | map(select(.key | test("com.apple.CoreSimulator.SimRuntime.iOS")))
        | sort_by(.key) | reverse
        | .[0].value
        | map(select(.name | test("^iPhone")))
        | .[0].udid // ""
    ' 2>/dev/null || true)
    if [ -z "$DEVICE" ] || [ "$DEVICE" = "null" ]; then
        fail "Could not auto-select a Simulator device. Pass --device <udid> explicitly."
        exit 1
    fi
    info "Simulator auto-selected: ${DEVICE}"
fi

device_state() {
    xcrun simctl list devices -j 2>/dev/null | jq -r --arg u "$DEVICE" \
        '[.devices[][] | select(.udid == $u) | .state] | .[0] // ""' 2>/dev/null || true
}

header "Impact"
echo "  Target device: ${DEVICE}"
echo "  - Boots the device headlessly (Simulator.app's window is not opened)."
echo "    It keeps using memory and CPU until it is shut down."
echo "  Risk: low. Scoped to one Simulator device; does not touch the host Mac,"
echo "  other apps, or any app data."
echo "  Recovery: a device booted by this script may stay booted after a later"
echo "  xcode-test.sh run. To shut it down: restart-simulator.sh --shutdown-only"
echo "  (note: that shuts down ALL booted devices on this host)."
echo ""

STATE="$(device_state)"
if [ -z "$STATE" ]; then
    fail "Device ${DEVICE} was not found. Check the UDID."
    exit 1
fi

if [ "$STATE" = "Booted" ]; then
    ok "Already booted -- nothing to do."
    exit 0
fi

header "Booting ${DEVICE} (was: ${STATE})"
# -b boots the device if needed and blocks until it is fully ready.
if OUTPUT="$(xcrun simctl bootstatus "${DEVICE}" -b 2>&1)"; then
    :
else
    fail "simctl bootstatus failed:"
    echo "$OUTPUT"
    exit 1
fi

STATE="$(device_state)"
if [ "$STATE" != "Booted" ]; then
    fail "Device is not Booted after bootstatus (state: ${STATE:-unknown})."
    echo "$OUTPUT"
    exit 1
fi

echo ""
ok "Device is booted and ready."
