#!/bin/bash
# @timeout: 1500
# xcode-simulator-app-run.sh
# Build an iOS app, install it on a Simulator, launch it with launch arguments, wait for the
# app to write a "done" marker file, then copy files the app wrote (e.g. a log directory) from
# its data container to a path under WORKSPACE_DIR so they can be read from the container
# (the shared workspace mount is the only channel back to the AI).
# For apps that run a headless job at launch (e.g. a measurement or batch job that is
# triggered by a launch argument and saves its results to Documents/).
# Invoked from the container via HostMCP's run_host_tool.
#
# Impact:   Builds the project (xcodebuild; writes DerivedData), (re)installs the app on one
#           Simulator device and launches it. If --done-file / --collect are given, those paths
#           inside the app's data container are deleted before launch so only this run's files
#           are collected, and the collected files are copied to WORKSPACE_DIR/<--output>.
# Risk:     Low. Simulator only; the host's real device and files are not touched. The app runs
#           whatever its own code does at launch (e.g. network calls), so use it only for apps
#           you trust.
# Recovery: simulator-app-reset.sh --bundle-id <id> --uninstall   (removes the app and its data)
#           rm -rf '<WORKSPACE_DIR>/<--output>'                   (removes the collected copy;
#           only when --collect / --done-file was given)
#
# Usage:
#   ./xcode-simulator-app-run.sh [options]
#
# Options:
#   --project <path>       Path to the .xcodeproj (auto-detected under WORKSPACE_DIR if omitted;
#                          pass it explicitly when the project is nested deeper than 2 levels)
#   --scheme <scheme>      Xcode scheme name (default: the .xcodeproj's base name)
#   --launch-arg <arg>     One launch argument passed to the app. Repeat for several
#                          (e.g. --launch-arg -FMAutorun --launch-arg all)
#   --done-file <path>     Path of the "done" marker, relative to the app's data container
#                          (e.g. Documents/done.txt). The tool waits until it exists. Without it,
#                          the tool just waits --wait seconds.
#   --collect <path>       Directory (or file), relative to the app's data container, to copy to
#                          --output after the run (e.g. Documents/logs)
#   --output <path>        Destination relative to WORKSPACE_DIR (default: tmp/xcode-simulator-app-run)
#                          Must be empty or not exist yet. Only valid with --collect / --done-file
#   --wait-timeout <sec>   Max seconds to wait for --done-file (default: 900). Reduced if needed, so
#                          that the files can be collected before @timeout (see the note below)
#   --wait <sec>           Seconds to wait when --done-file is not given (default: 10)
#   --device <udid>        Simulator UDID (default: the latest iOS runtime's first iPhone)
#   --help, -h             Show this help
#
# Exit codes: 0 = done marker found (or --wait elapsed), 2 = timed out waiting,
#             3 = the app exited before writing the done marker (crash?),
#             any other non-zero (normally 1) = other error, such as a failed build. Also 1 if the
#             --collect path does not exist after the run or a copy fails, unless 2 or 3 applies.
#
# Note: "@timeout: 1500" above is how long HostMCP lets the whole run take, including the build.
#   At that point it force-kills this script, and nothing is collected. The wait for --done-file
#   therefore ends 60s before it at the latest; a fixed --wait is not shortened. For longer jobs,
#   raise the @timeout declaration (clamped to max_tool_timeout in hostmcp.yaml, 1800s by default).
#   How long the caller waits is a separate layer. When calling this via MCP's run_host_tool, pass
#   client_timeout_seconds=1500 (the same value as @timeout). If MCP_TOOL_TIMEOUT limits your client
#   to less than that, use `hostmcp client --timeout 1500 ...` via a backgrounded Bash call instead
#   (see README.md for the two-layer explanation).
#
# Examples:
#   ./xcode-simulator-app-run.sh --project myapp/MyApp.xcodeproj --launch-arg -Autorun --launch-arg all \
#       --done-file Documents/done.txt --collect Documents/logs --output tmp/run1
#
# ---
# xcode-simulator-app-run.sh
# iOSアプリをビルドしてシミュレータにインストールし、起動引数つきで起動して、アプリが
# 「完了」の印のファイルを書くまで待ち、アプリが書いたファイル(例: ログのディレクトリ)を
# データコンテナからWORKSPACE_DIR配下へコピーする(コンテナからそれを読めるようにするため。
# 共有ワークスペースのマウントが、AIに結果を返す唯一の経路)。
# 起動引数で始まるヘッドレスな処理(計測・バッチなど)を実行し、結果をDocuments/に保存する
# アプリ向け。HostMCPのrun_host_tool経由でコンテナから呼び出す。
#
# 影響:   プロジェクトをビルドし(xcodebuild。DerivedDataに書く)、1つのシミュレータに
#         アプリを(再)インストールして起動する。--done-file / --collect を指定した場合、
#         今回のファイルだけを集めるため、アプリのデータコンテナ内のそれらのパスを起動前に
#         削除し、集めたファイルをWORKSPACE_DIR/<--output>にコピーする。
# リスク: 低。シミュレータ内だけで、ホストの実機やファイルには触れない。アプリは起動時に
#         自身のコードどおり動く(例: 通信)ので、信頼できるアプリにだけ使うこと。
# 復旧:   simulator-app-reset.sh --bundle-id <id> --uninstall   (アプリとデータを削除)
#         rm -rf '<WORKSPACE_DIR>/<--output>'                   (集めたコピーを削除。
#         --collect / --done-file を指定した場合だけ)
#
# Usage:
#   ./xcode-simulator-app-run.sh [options]
#
# Options:
#   --project <path>       .xcodeprojのパス(省略時はWORKSPACE_DIR内を自動検出。2階層より
#                          深い場所にあるときは明示的に指定する)
#   --scheme <scheme>      Xcodeのスキーム名(既定: .xcodeprojのベース名)
#   --launch-arg <arg>     アプリへ渡す起動引数1つ。複数ならこのオプションを繰り返す
#                          (例: --launch-arg -FMAutorun --launch-arg all)
#   --done-file <path>     「完了」の印のファイルのパス(アプリのデータコンテナからの相対パス。
#                          例: Documents/done.txt)。これが現れるまで待つ。省略時は--wait秒だけ待つ
#   --collect <path>       実行後に--outputへコピーするディレクトリ(またはファイル)。
#                          アプリのデータコンテナからの相対パス(例: Documents/logs)
#   --output <path>        コピー先。WORKSPACE_DIRからの相対パス(既定: tmp/xcode-simulator-app-run)
#                          空か、まだ存在しないこと。--collect / --done-file と一緒のときだけ指定できる
#   --wait-timeout <sec>   --done-fileを待つ最大秒数(既定: 900)。@timeoutの前にファイルを回収できる
#                          よう、必要なら短くする(下の注を参照)
#   --wait <sec>           --done-file無しのときに待つ秒数(既定: 10)
#   --device <udid>        シミュレータのUDID(既定: 最新iOSランタイムの最初のiPhone)
#   --help, -h             このヘルプを表示
#
# 終了コード: 0 = 完了の印あり(または--waitの経過)、2 = 待機がタイムアウト、
#             3 = 完了の印を書く前にアプリが終了した(クラッシュの疑い)、
#             それ以外の0でない値(通常は1) = ビルド失敗など、その他のエラー。実行後に--collectの
#             パスが存在しないときや、コピーに失敗したときも1。ただし2か3に当たるときはそちらを返す。
#
# 注: 冒頭の「@timeout: 1500」は、ビルドも含めた実行全体にHostMCPが許す時間。これを過ぎると
#   HostMCPがこのスクリプトを強制終了し、何も回収されない。そのため--done-fileの待機は、遅くとも
#   その60秒前に終える(--waitの固定の待ち時間は短くしない)。もっと長い処理には、@timeoutの宣言を
#   延ばす(hostmcp.yamlのmax_tool_timeout(既定1800秒)が上限)。
#   呼び出し側が待つ時間は、これとは別に決まる。MCPのrun_host_toolで呼び出すときは、
#   client_timeout_seconds=1500(@timeoutと同じ値)を渡す。MCP_TOOL_TIMEOUTによる上限がそれより
#   短い場合は、Bashのバックグラウンド実行で `hostmcp client --timeout 1500 ...` を使う
#   (二層構造の詳細はREADME.mdを参照)。

set -euo pipefail

# ────────────────────────────────────────────
# Color output
# ────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

info()    { echo -e "${GREEN}[INFO]${NC} $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
header()  { echo -e "${BLUE}=== $* ===${NC}"; }

# HostMCP doesn't validate arguments once a Host Tool is approved, so these checks are the
# only line of defense that keeps paths inside WORKSPACE_DIR / the app container.
# HostMCPは承認済みのHost Toolの引数を検証しないため、パスをWORKSPACE_DIR・アプリの
# コンテナの中に留める確認は、ここが唯一の防衛線になる。
require_relative() {
    local value="$1" label="$2"
    case "$value" in
        ""|/*|*..*|*$'\n'*)
            error "${label} must be a non-empty relative path without '..' or newlines: ${value}"
            exit 1
            ;;
    esac
}

require_within() {
    local target="$1" base="$2" label="$3"
    local resolved_base resolved_target
    resolved_base="$(cd "$base" 2>/dev/null && pwd -P)" || { error "${label}: cannot resolve base directory: ${base}"; exit 1; }
    resolved_target="$(cd "$(dirname "$target")" 2>/dev/null && pwd -P)" || { error "${label}: cannot resolve path: ${target}"; exit 1; }
    case "$resolved_target" in
        "$resolved_base"|"$resolved_base"/*) ;;
        *)
            error "${label} is outside the allowed range: ${target}"
            error "Allowed range: under ${resolved_base} only"
            exit 1
            ;;
    esac
}

# ────────────────────────────────────────────
# Defaults
# ────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

PROJECT_META="${SCRIPT_DIR}/.project"
WORKSPACE_DIR=""
if [ -f "$PROJECT_META" ]; then
    WORKSPACE_DIR=$(jq -r '.workspace // ""' "$PROJECT_META" 2>/dev/null) || WORKSPACE_DIR=""
fi

XCODEPROJ=""
SCHEME=""
LAUNCH_ARGS=()
DONE_FILE=""
COLLECT=""
OUTPUT_REL="tmp/xcode-simulator-app-run"
OUTPUT_GIVEN=0
WAIT_TIMEOUT=900
WAIT_SECONDS=10
SIM_ID=""

show_help() {
    sed -n '2,/^$/p' "$0" | grep '^#' | sed 's/^# \{0,1\}//'
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --project)      [[ $# -lt 2 ]] && { error "--project requires an argument"; exit 1; }; XCODEPROJ="$2"; shift 2 ;;
        --scheme)       [[ $# -lt 2 ]] && { error "--scheme requires an argument"; exit 1; }; SCHEME="$2"; shift 2 ;;
        --launch-arg)   [[ $# -lt 2 ]] && { error "--launch-arg requires an argument"; exit 1; }; LAUNCH_ARGS+=("$2"); shift 2 ;;
        --done-file)    [[ $# -lt 2 ]] && { error "--done-file requires an argument"; exit 1; }; DONE_FILE="$2"; shift 2 ;;
        --collect)      [[ $# -lt 2 ]] && { error "--collect requires an argument"; exit 1; }; COLLECT="$2"; shift 2 ;;
        --output)       [[ $# -lt 2 ]] && { error "--output requires an argument"; exit 1; }; OUTPUT_REL="$2"; OUTPUT_GIVEN=1; shift 2 ;;
        --wait-timeout) [[ $# -lt 2 ]] && { error "--wait-timeout requires an argument"; exit 1; }; WAIT_TIMEOUT="$2"; shift 2 ;;
        --wait)         [[ $# -lt 2 ]] && { error "--wait requires an argument"; exit 1; }; WAIT_SECONDS="$2"; shift 2 ;;
        --device)       [[ $# -lt 2 ]] && { error "--device requires an argument"; exit 1; }; SIM_ID="$2"; shift 2 ;;
        --help|-h)      show_help ;;
        *)              error "Unknown option: $1"; exit 1 ;;
    esac
done

if [ -z "$WORKSPACE_DIR" ]; then
    error "Cannot determine the workspace path."
    error "Check that a .project file exists."
    exit 1
fi

require_relative "$OUTPUT_REL" "--output"
[ -n "$DONE_FILE" ] && require_relative "$DONE_FILE" "--done-file"
[ -n "$COLLECT" ] && require_relative "$COLLECT" "--collect"
if [ "$OUTPUT_GIVEN" -eq 1 ] && [ -z "${COLLECT}${DONE_FILE}" ]; then
    error "--output needs --collect or --done-file; without them nothing is copied."
    exit 1
fi
case "$WAIT_TIMEOUT" in ''|*[!0-9]*) error "--wait-timeout must be a number of seconds: ${WAIT_TIMEOUT}"; exit 1 ;; esac
case "$WAIT_SECONDS" in ''|*[!0-9]*) error "--wait must be a number of seconds: ${WAIT_SECONDS}"; exit 1 ;; esac
if [ -n "$SIM_ID" ]; then
    case "$SIM_ID" in *[!0-9A-Fa-f-]*) error "--device must be a simulator UDID: ${SIM_ID}"; exit 1 ;; esac
fi

# Resolve .xcodeproj (auto-detect if not specified)
if [ -z "$XCODEPROJ" ]; then
    # find also fails when it cannot read some unrelated directory; what it found is still valid.
    # findは、無関係なディレクトリを読めないだけでも失敗する。その場合も、見つかった結果は使える。
    XCODEPROJ_LIST=$(find "$WORKSPACE_DIR" -maxdepth 2 -name "*.xcodeproj" -type d 2>/dev/null || true)
    XCODEPROJ_COUNT=$(echo "$XCODEPROJ_LIST" | grep -c . 2>/dev/null || true)
    if [ "$XCODEPROJ_COUNT" -eq 0 ]; then
        error "No .xcodeproj found (searched up to 2 levels under WORKSPACE_DIR): ${WORKSPACE_DIR}"
        error "Specify one explicitly with --project."
        exit 1
    elif [ "$XCODEPROJ_COUNT" -gt 1 ]; then
        error "Multiple .xcodeproj found. Specify one explicitly with --project:"
        echo "$XCODEPROJ_LIST" >&2
        exit 1
    fi
    XCODEPROJ=$(echo "$XCODEPROJ_LIST" | head -1)
fi
# A relative --project is relative to WORKSPACE_DIR (same as xcode-build.sh).
case "$XCODEPROJ" in
    /*) ;;
    *) XCODEPROJ="${WORKSPACE_DIR}/${XCODEPROJ}" ;;
esac

if [ -z "$SCHEME" ]; then
    SCHEME=$(basename "$XCODEPROJ" .xcodeproj)
fi
case "$SCHEME" in
    */*|*..*) error "--scheme must not contain path separators or '..': ${SCHEME}"; exit 1 ;;
esac

# Empty when nothing will be copied, so that no directory is created and the recovery steps
# below never suggest deleting one.
# コピーするものがないときは空のまま。ディレクトリを作らず、下の復旧手順にも削除を表示しない。
OUTPUT_PATH=""
if [ -n "${COLLECT}${DONE_FILE}" ]; then
    OUTPUT_PATH="${WORKSPACE_DIR}/${OUTPUT_REL}"
    # Validate the nearest existing ancestor first so mkdir -p cannot escape through a symlink.
    OUTPUT_ANCESTOR="$OUTPUT_PATH"
    while [ ! -d "$OUTPUT_ANCESTOR" ]; do
        OUTPUT_ANCESTOR="$(dirname "$OUTPUT_ANCESTOR")"
    done
    require_within "${OUTPUT_ANCESTOR}/." "$WORKSPACE_DIR" "--output"
    mkdir -p "$OUTPUT_PATH"
    require_within "${OUTPUT_PATH}/." "$WORKSPACE_DIR" "--output"
    # Files from an earlier run (e.g. its done marker) must not be mistaken for this run's. Not
    # cleared automatically, because --output can point at any directory in the workspace.
    # 前回のファイル(完了の印など)を今回のものと取り違えないため。--outputにはワークスペース内の
    # どのディレクトリも指定できるので、自動では消さない。
    if [ -n "$(ls -A "$OUTPUT_PATH")" ]; then
        error "--output is not empty: ${OUTPUT_PATH}"
        error "Pass a different --output, or delete the earlier run's files if that is what they are."
        exit 1
    fi
fi

# ────────────────────────────────────────────
# Preflight
# ────────────────────────────────────────────
for bin in xcodebuild xcrun jq; do
    if ! command -v "$bin" &>/dev/null; then
        error "${bin} not found."
        exit 1
    fi
done
if [ ! -d "$XCODEPROJ" ]; then
    error "Xcode project not found: ${XCODEPROJ}"
    exit 1
fi

if [ -z "$SIM_ID" ]; then
    SIM_ID=$(xcrun simctl list devices available -j 2>/dev/null | jq -r '
        .devices
        | to_entries
        | map(select(.key | test("com.apple.CoreSimulator.SimRuntime.iOS")))
        | sort_by(.key) | reverse
        | .[0].value
        | map(select(.name | test("^iPhone")))
        | .[0].udid // ""
    ' 2>/dev/null || true)
fi
if [ -z "$SIM_ID" ] || [ "$SIM_ID" = "null" ]; then
    error "No available iOS simulator found."
    exit 1
fi
DESTINATION="platform=iOS Simulator,id=${SIM_ID}"

header "Impact / Risk / Recovery"
echo "  Impact  : build ${XCODEPROJ} (scheme ${SCHEME}); install + launch on Simulator ${SIM_ID}"
if [ -n "$OUTPUT_PATH" ]; then echo "            copy files to ${OUTPUT_PATH}"; fi
echo "  Risk    : low (Simulator only; the app runs its own launch-time code)"
echo "  Recovery: simulator-app-reset.sh --bundle-id <id> --uninstall"
# Quoted and with ' escaped, because a space or ' in the path would otherwise make the printed
# command delete other paths.
# 引用符で囲み、「'」をエスケープする。そうしないと、パスに空白や「'」があるとき、表示した
# コマンドが別のパスを消してしまう。
if [ -n "$OUTPUT_PATH" ]; then
    OUTPUT_QUOTED=$(printf '%s' "$OUTPUT_PATH" | sed "s/'/'\\\\''/g")
    echo "            rm -rf '${OUTPUT_QUOTED}'"
fi

# ────────────────────────────────────────────
# Build
# ────────────────────────────────────────────
header "Building"
LOG_FILE="${WORKSPACE_DIR}/tmp/xcode-simulator-app-run-build.log"
mkdir -p "${WORKSPACE_DIR}/tmp"
info "Log: ${LOG_FILE}"
# Failures below exit with 1 instead of the failed command's own code, which could be 2 or 3.
# 以下の失敗では、失敗したコマンドの終了コード(2や3かもしれない)ではなく、1で終了する。
set +e
xcodebuild build -project "${XCODEPROJ}" -scheme "${SCHEME}" -destination "${DESTINATION}" > "$LOG_FILE" 2>&1
EXIT_CODE=$?
set -e
if [ "$EXIT_CODE" -ne 0 ]; then
    error "BUILD FAILED (exit code: ${EXIT_CODE})"
    grep -E "error:" "$LOG_FILE" | head -40 || true
    exit 1
fi
info "BUILD SUCCEEDED"

SETTINGS_JSON=$(xcodebuild -showBuildSettings -json \
    -project "${XCODEPROJ}" -scheme "${SCHEME}" -destination "${DESTINATION}" 2>/dev/null) || SETTINGS_JSON=""
TARGET_SETTINGS=$(echo "$SETTINGS_JSON" | jq -c --arg t "$SCHEME" \
    '([.[] | select(.target == $t)] + .)[0].buildSettings // {}') || TARGET_SETTINGS=""
BUILT_PRODUCTS_DIR=$(echo "$TARGET_SETTINGS" | jq -r '.BUILT_PRODUCTS_DIR // empty')
WRAPPER_NAME=$(echo "$TARGET_SETTINGS" | jq -r '.WRAPPER_NAME // empty')
BUNDLE_ID=$(echo "$TARGET_SETTINGS" | jq -r '.PRODUCT_BUNDLE_IDENTIFIER // empty')
if [ -z "$BUILT_PRODUCTS_DIR" ] || [ -z "$WRAPPER_NAME" ] || [ -z "$BUNDLE_ID" ]; then
    error "Could not determine build product / bundle ID (xcodebuild -showBuildSettings)."
    exit 1
fi
APP_PATH="${BUILT_PRODUCTS_DIR}/${WRAPPER_NAME}"
if [ ! -d "$APP_PATH" ]; then
    error "Build product not found: ${APP_PATH}"
    exit 1
fi

# ────────────────────────────────────────────
# Install, clean stale files, launch
# ────────────────────────────────────────────
header "Installing and launching"
xcrun simctl bootstatus "$SIM_ID" -b >/dev/null 2>&1 || true
xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1 || true
if ! xcrun simctl install "$SIM_ID" "$APP_PATH"; then
    error "Could not install the app on Simulator ${SIM_ID}."
    exit 1
fi

container_path() {
    xcrun simctl get_app_container "$SIM_ID" "$BUNDLE_ID" data 2>/dev/null || true
}

CONTAINER="$(container_path)"
if [ -n "$CONTAINER" ]; then
    # Only this run's files must be collected, so remove what an earlier run left behind.
    if [ -n "$DONE_FILE" ]; then rm -f "${CONTAINER}/${DONE_FILE}"; fi
    if [ -n "$COLLECT" ]; then rm -rf "${CONTAINER}/${COLLECT}"; fi
fi

if ! LAUNCH_OUT=$(xcrun simctl launch "$SIM_ID" "$BUNDLE_ID" ${LAUNCH_ARGS[@]+"${LAUNCH_ARGS[@]}"}); then
    error "Could not launch the app (${BUNDLE_ID}) on Simulator ${SIM_ID}."
    exit 1
fi
echo "$LAUNCH_OUT"
APP_PID=$(echo "$LAUNCH_OUT" | sed -n 's/.*: *\([0-9][0-9]*\)$/\1/p' | tail -1)
CONTAINER="$(container_path)"
if [ -z "$CONTAINER" ]; then
    error "Could not resolve the app's data container."
    exit 1
fi
info "Container: ${CONTAINER}"

# ────────────────────────────────────────────
# Wait
# ────────────────────────────────────────────
STATUS=0
if [ -n "$DONE_FILE" ]; then
    # HostMCP force-kills this script at its @timeout, so stop waiting early enough to collect.
    # SECONDS counts from the start of this script, so it includes the build.
    # HostMCPは@timeoutでこのスクリプトを強制終了するので、回収する時間を残して待つのをやめる。
    # SECONDSはスクリプトの開始からの秒数なので、ビルドの時間も含む。
    # Like HostMCP, use the first declaration and ignore spaces around it.
    # HostMCPと同様に、最初の宣言を使い、前後の空白を無視する。
    HOST_TIMEOUT=$(sed -n 's/^#[[:space:]]*@timeout:[[:space:]]*\([0-9][0-9]*\)[[:space:]]*$/\1/p' "$0" | head -1)
    if [ -n "$HOST_TIMEOUT" ]; then
        MAX_WAIT=$((10#$HOST_TIMEOUT - SECONDS - 60))
        if [ "$MAX_WAIT" -lt 0 ]; then MAX_WAIT=0; fi
        if [ "$WAIT_TIMEOUT" -gt "$MAX_WAIT" ]; then
            warn "--wait-timeout reduced from ${WAIT_TIMEOUT}s to ${MAX_WAIT}s, to collect before HostMCP's ${HOST_TIMEOUT}s limit (@timeout)."
            WAIT_TIMEOUT="$MAX_WAIT"
        fi
    fi
    info "Waiting up to ${WAIT_TIMEOUT}s for ${DONE_FILE} ..."
    WAITED=0
    while [ ! -e "${CONTAINER}/${DONE_FILE}" ]; do
        if [ "$WAITED" -ge "$WAIT_TIMEOUT" ]; then
            error "Timed out after ${WAIT_TIMEOUT}s waiting for ${DONE_FILE}"
            STATUS=2
            break
        fi
        if [ -n "$APP_PID" ] && ! kill -0 "$APP_PID" 2>/dev/null; then
            # Give the app a moment: it may have just written the marker and exited.
            sleep 1
            if [ ! -e "${CONTAINER}/${DONE_FILE}" ]; then
                error "The app exited before writing ${DONE_FILE} (crash?)"
                STATUS=3
                break
            fi
        fi
        sleep 2
        WAITED=$((WAITED + 2))
    done
    if [ "$STATUS" -eq 0 ]; then info "Done marker found after about ${WAITED}s"; fi
else
    info "No --done-file: waiting ${WAIT_SECONDS}s ..."
    sleep "$WAIT_SECONDS"
fi

# ────────────────────────────────────────────
# Collect (also after a timeout or crash, so partial results are not lost)
# ────────────────────────────────────────────
header "Collecting"
# Missing results must not look like success. A timeout or crash explains more, so keep its code.
# 結果がないのに成功と見えないようにする。タイムアウトやクラッシュのほうが原因を表すので、
# そのときは元のコードを残す。
collect_failed() {
    error "$*"
    if [ "$STATUS" -eq 0 ]; then STATUS=1; fi
}
COPIED=0
if [ -n "$COLLECT" ] && [ -e "${CONTAINER}/${COLLECT}" ]; then
    if [ -d "${CONTAINER}/${COLLECT}" ]; then
        cp -R "${CONTAINER}/${COLLECT}/." "${OUTPUT_PATH}/" || collect_failed "Could not copy everything in --collect: ${COLLECT}"
    else
        cp "${CONTAINER}/${COLLECT}" "${OUTPUT_PATH}/" || collect_failed "Could not copy --collect: ${COLLECT}"
    fi
    COPIED=1
elif [ -n "$COLLECT" ]; then
    collect_failed "--collect path not found in the app's data container: ${COLLECT}"
    error "Check the path, and whether the app wrote it."
fi
if [ -n "$DONE_FILE" ] && [ -e "${CONTAINER}/${DONE_FILE}" ]; then
    cp "${CONTAINER}/${DONE_FILE}" "${OUTPUT_PATH}/" || collect_failed "Could not copy --done-file: ${DONE_FILE}"
    COPIED=1
fi
if [ "$COPIED" -eq 1 ]; then
    info "Copied to: ${OUTPUT_PATH}"
    ls -la "$OUTPUT_PATH" || true
elif [ -n "$OUTPUT_PATH" ]; then
    warn "Nothing was collected."
else
    info "Nothing to collect (no --collect / --done-file given)."
fi

xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1 || true
exit "$STATUS"
