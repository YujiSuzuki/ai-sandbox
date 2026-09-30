#!/bin/bash
# check-bash-syntax.sh
# Read-only bash syntax check (`bash -n`) run against the host OS's real
# bash -- on macOS that's the ancient bundled bash 3.2, which can reject
# syntax that parses fine under the container's newer bash. Makes no
# changes: `-n` only parses each script, it never executes it.
#
# Why unqualified `bash`, not a hardcoded `/bin/bash`: HostMCP's own
# host-tools executor runs every `.sh` tool the same way -- `bash <path>`,
# resolved through ITS OWN PATH, not the script's shebang. So whatever
# `bash` this file's checks below resolve to is the same interpreter that
# will actually run the checked file for real via `run_host_tool`. Pinning
# `/bin/bash` here would make this check diverge from that real execution
# path whenever PATH doesn't put `/bin/bash` first (e.g. a Homebrew bash
# ahead of `/bin` on macOS) -- don't "fix" this to `/bin/bash` without also
# changing HostMCP's executor, or the two will disagree about what "the
# host's real bash" means.
#
# Usage:
#   check-bash-syntax.sh <file-or-dir> [<file-or-dir> ...]
#   check-bash-syntax.sh --synced
#
# Pass a file or directory (workspace-relative or absolute) to check it BEFORE
# running `hostmcp tools sync` -- this reads your current, possibly uncommitted
# edit straight from the repo, so you can catch a bash-3.2 syntax error without
# a sync/run/fix/re-sync round trip. A directory checks every *.sh directly
# inside it (not recursive).
#
# `--synced` instead checks whatever *.sh files sit next to this running
# script itself -- on the host OS that's the already-synced, approved copy
# (~/.hostmcp/host-tools/<project-id>/), so it reflects the last sync, not
# your latest edit. Only `.sandbox/host-tools` is ever synced there (see
# hostmcp.yaml's `staging_dirs`) -- `.sandbox/host-setup` is not, so pass it
# explicitly by path if you want to check it.
#
# One of the two forms above is required; running with no arguments at all
# is an error (there is no implicit default target).
#
# Examples:
#   check-bash-syntax.sh .sandbox/host-tools/xcode-build.sh   # check before sync
#   check-bash-syntax.sh .sandbox/host-tools .sandbox/host-setup   # check before sync, all of them
#   check-bash-syntax.sh --synced                              # check the already-synced copy
#
# Impact:   None (stdout only -- no files, ports, or processes touched)
# Risk:     None
# Recovery: Not applicable (no side effects)
# ---
# ホストOSの実際のbashで `bash -n` による構文チェックのみを行う、読み取り専用の
# 診断スクリプト。macOSではこれがAppleが同梱する古いbash 3.2であり、コンテナ内の
# 新しいbashでは通る構文がホスト側では構文エラーになることがある。`-n` は解析のみで
# 実行はしないため、変更は一切発生しない。
#
# なぜ`/bin/bash`に固定せず、無修飾の`bash`を呼んでいるか: HostMCP自身の
# ホストツール実行機構は、すべての`.sh`ツールを同じ方法 --
# `bash <path>`という形で、スクリプト自身のシェバンではなく**hostmcp自身の
# PATH解決**で起動している。そのため、このスクリプト内のチェックが解決する
# `bash`は、対象ファイルが実際に`run_host_tool`経由で実行される時に使われる
# インタプリタと必ず一致する。ここを`/bin/bash`に固定してしまうと、PATH上で
# `/bin/bash`が最優先にならない環境（例: macOSでHomebrewのbashが`/bin`より
# 前に来る場合）では、実際にスクリプトを動かすbashとは別のbashを検証する
# ことになる -- HostMCP側の実行機構も同時に直さない限り、ここを`/bin/bash`に
# 固定しないこと。
#
# 使い方:
#   check-bash-syntax.sh <ファイルまたはディレクトリ> [<ファイルまたはディレクトリ> ...]
#   check-bash-syntax.sh --synced
#
# ファイルまたはディレクトリ（ワークスペース相対 or 絶対パス）を渡すと、
# `hostmcp tools sync` を実行する**前に**チェックできる -- リポジトリ上の、
# コミットしていない編集中の中身をそのまま読むので、sync→実行→エラー→直す→
# 再syncという往復をせずにbash 3.2の構文エラーに気づける。ディレクトリを渡した
# 場合はその直下（再帰なし）の *.sh を全件チェックする。
#
# `--synced` を渡すと、このスクリプト自身の隣にある *.sh を代わりにチェックする --
# ホストOS上ではそれは既にsync済みの承認済みコピー（~/.hostmcp/host-tools/
# <project-id>/）なので、最新の編集ではなく「前回syncした時点」の中身を見る。
# sync されるのは `.sandbox/host-tools` のみ（hostmcp.yaml の `staging_dirs` 参照）
# であり、`.sandbox/host-setup` は sync 対象外なので、チェックしたい場合はパスを
# 明示的に渡すこと。
#
# 上記2つの形式のいずれかが必須で、引数なしで実行するとエラーになる
# （暗黙のデフォルト対象は存在しない）。
#
# 例:
#   check-bash-syntax.sh .sandbox/host-tools/xcode-build.sh   # sync前チェック
#   check-bash-syntax.sh .sandbox/host-tools .sandbox/host-setup   # sync前チェック（全件）
#   check-bash-syntax.sh --synced                              # sync済みコピーをチェック
#
# Impact:   なし（標準出力への表示のみ。ファイル・ポート・プロセスへの変更は一切なし）
# Risk:     なし
# Recovery: 不要（副作用がないため）

set -uo pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

# .project (written by `hostmcp tools sync`) holds this project's workspace
# root on the host OS. It lets a caller pass a workspace-relative path (the
# only kind visible from inside the container) instead of a host absolute path.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_META="${SCRIPT_DIR}/.project"
WORKSPACE_DIR=""
if [ -f "$PROJECT_META" ]; then
    if ! WORKSPACE_DIR=$(jq -r '.workspace // ""' "$PROJECT_META" 2>/dev/null); then
        echo "Warning: failed to parse ${PROJECT_META} (is jq installed and the file valid JSON?)" >&2
        WORKSPACE_DIR=""
    fi
fi

resolve_path() {
    local p="$1"
    if [ ! -e "$p" ] && [[ "$p" != /* ]] && [ -n "$WORKSPACE_DIR" ] && [ -e "${WORKSPACE_DIR}/${p}" ]; then
        p="${WORKSPACE_DIR}/${p}"
    fi
    echo "$p"
}

FILES=()

if [ $# -eq 0 ]; then
    echo "Error: no target specified." >&2
    echo "Usage: check-bash-syntax.sh <file-or-dir> [<file-or-dir> ...]" >&2
    echo "       check-bash-syntax.sh --synced   # check the already-synced, approved copy" >&2
    exit 1
fi

if [ "$1" = "--synced" ]; then
    if [ $# -gt 1 ]; then
        echo "Error: --synced cannot be combined with other arguments." >&2
        exit 1
    fi
    while IFS= read -r f; do
        FILES+=("$f")
    done < <(find -L "$SCRIPT_DIR" -maxdepth 1 -name '*.sh' -type f | sort)
else
    for arg in "$@"; do
        resolved=$(resolve_path "$arg")
        if [ -d "$resolved" ]; then
            while IFS= read -r f; do
                FILES+=("$f")
            done < <(find -L "$resolved" -maxdepth 1 -name '*.sh' -type f | sort)
        elif [ -f "$resolved" ]; then
            FILES+=("$resolved")
        else
            echo "Error: not found: ${arg}" >&2
            exit 1
        fi
    done
fi

if [ ${#FILES[@]} -eq 0 ]; then
    echo "No .sh files found to check." >&2
    exit 1
fi

echo -e "${BLUE}=== Host bash ===${NC}"
echo "  $(bash --version | head -1)"
echo "  $(uname -s) $(uname -m)"
echo ""

echo -e "${BLUE}=== Syntax check (bash -n) ===${NC}"
FAILED=0
for f in "${FILES[@]}"; do
    if OUTPUT=$(bash -n "$f" 2>&1); then
        echo -e "  ${GREEN}[OK]${NC} $f"
    else
        echo -e "  ${RED}[NG]${NC} $f"
        echo "$OUTPUT" | sed 's/^/         /'
        FAILED=$((FAILED + 1))
    fi
done

echo ""
if [ "$FAILED" -eq 0 ]; then
    echo -e "${GREEN}All ${#FILES[@]} file(s) passed.${NC}"
else
    echo -e "${RED}${FAILED} of ${#FILES[@]} file(s) failed syntax check.${NC}"
fi

echo ""
echo "Note: 'bash -n' only catches parse-time errors. A bash 4+ feature used"
echo "in a way that still parses under bash 3.2 (e.g. associative arrays,"
echo "'\${var,,}') can still fail at runtime without being caught here -- see"
echo "docs/ai-guide.md's 'macOS bash 3.2 Compatibility' section for known"
echo "runtime-only pitfalls."

if [ "$FAILED" -eq 0 ]; then
    exit 0
fi
exit 1
