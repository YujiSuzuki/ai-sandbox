#!/bin/bash
# init-host-env.sh
# Host-side initialization: language/timezone selection, env files from
# templates, host OS info, and (interactive only) Claude Code settings.
#
# Interactive mode: prompts for language (English/Japanese) and, when
# Japanese is selected, timezone (Asia/Tokyo default). If HostMCP isn't
# configured yet, it offers to hand off to install-hostmcp.sh. Finally it
# offers to set three Claude Code keys in <project_root>/.claude/settings.json:
# cleanupPeriodDays, attribution.commit and attribution.pr (needs python3;
# other keys in the file are left untouched).
#
# Architecture conversion: x86_64→amd64, aarch64→arm64 for cross-build compatibility
#
# Usage:
#   Interactive (default): init-host-env.sh [project_root]
#   Silent (startup):      init-host-env.sh --silent [project_root]
#                          init-host-env.sh -s [project_root]
#
# This script is called from:
#   - cli_sandbox/_common.sh (CLI sandbox startup) — with --silent
#   - .devcontainer/devcontainer.json initializeCommand (DevContainer startup) — with --silent
#
# Writes host OS info to .sandbox/.host-os for cross-build support (used by hostmcp/Makefile build-host)
# Must run on the host OS — refuses to run inside the AI Sandbox container (see guard below).
# @env: host
# ---
# ホスト側の初期化: 言語/タイムゾーン選択、テンプレートからのenvファイル作成、ホストOS情報の書き出し。
#
# 対話モード: 言語（英語/日本語）を確認し、日本語選択時はタイムゾーン（デフォルト Asia/Tokyo）も確認する。
# HostMCPが未設定であれば install-hostmcp.sh への引き継ぎも提案する。最後に、
# <project_root>/.claude/settings.json の Claude Code 設定3項目 cleanupPeriodDays・
# attribution.commit・attribution.pr の設定も提案する（python3 が必要。
# ファイル内のその他のキーは変更しない）。
#
# 使用法:
#   対話式（デフォルト）: init-host-env.sh [project_root]
#   サイレント（起動時）: init-host-env.sh --silent [project_root]
#                         init-host-env.sh -s [project_root]
#
# クロスビルド用にホストOS情報を .sandbox/.host-os に書き出す
# ホストOS上で実行する必要があります — AI Sandbox コンテナ内では実行を拒否します（下記ガード参照）。

set -euo pipefail

# Refuse to run inside the AI Sandbox container — this script writes host OS
# info to .sandbox/.host-os for cross-build use (see header), which would be
# silently corrupted with the container's own OS/arch if run from inside it.
# Note: $SANDBOX_ENV is NOT a reliable signal here — it can be exported on
# the HOST shell too (cli_sandbox/_common.sh sets it before invoking this
# script, and a user could also `export SANDBOX_ENV=...` manually outside
# any container), so its presence alone doesn't prove we're inside one.
# /.dockerenv is Docker's own marker file, created only inside a container.
# AI Sandbox コンテナ内では実行を拒否する — このスクリプトはクロスビルド用に
# ホストOS情報を .sandbox/.host-os に書き出すため（ヘッダー参照）、コンテナ内で
# 実行するとコンテナ自身のOS/アーキテクチャで情報が黙って上書きされてしまう。
# 注意: $SANDBOX_ENV はここでは判定に使えない — ホストOS側のシェルでも
# 設定されうる値のため（cli_sandbox/_common.sh がこのスクリプトを呼び出す前に
# 設定する場合や、ユーザーが手動で export した場合も含む）、
# これが設定されているだけではコンテナ内にいる証拠にならない。
# /.dockerenv は Docker がコンテナ内にのみ作成する専用のマーカーファイル。
if [[ -f "/.dockerenv" ]]; then
    if [[ "${LANG:-}" == ja_JP* ]] || [[ "${LC_ALL:-}" == ja_JP* ]]; then
        echo "❌ このスクリプトは AI Sandbox コンテナ内では実行できません。" >&2
        echo "" >&2
        echo "ホストOS上のターミナルから実行してください:" >&2
        echo "  .sandbox/host-setup/init-host-env.sh" >&2
    else
        echo "❌ This script cannot be run inside the AI Sandbox container." >&2
        echo "" >&2
        echo "Please run it from a terminal on the host OS:" >&2
        echo "  .sandbox/host-setup/init-host-env.sh" >&2
    fi
    exit 1
fi

# Parse arguments / 引数のパース
INTERACTIVE=true
PROJECT_ROOT="."

while [[ $# -gt 0 ]]; do
    case "$1" in
        -s|--silent)
            INTERACTIVE=false
            shift
            ;;
        -h|--help)
            echo "Usage: init-host-env.sh [--silent] [project_root]"
            echo "  -s, --silent  Silent mode: skip interactive prompts (used on startup)"
            echo "                サイレントモード: 対話をスキップ（起動時自動実行用）"
            echo "  project_root  Project root directory (default: current directory)"
            echo "                プロジェクトルート（デフォルト: カレントディレクトリ）"
            exit 0
            ;;
        *)
            PROJECT_ROOT="$1"
            shift
            ;;
    esac
done

created=0
SELECTED_LANG=""
SELECTED_TZ=""

# Output a message in the selected language / 選択した言語でメッセージを出力する
msg() {
    local en="$1"
    local ja="$2"
    if [ "$SELECTED_LANG" = "ja_JP.UTF-8" ]; then
        echo "$ja"
    else
        echo "$en"
    fi
}

# Interactive language selection / 対話式の言語選択
# (Always bilingual — language not yet known)
select_language() {
    echo ""
    echo "Select language / 言語を選択してください:"
    echo "  1) English (default)"
    echo "  2) 日本語"
    echo ""
    read -r -p "Enter 1 or 2 [1]: " choice
    case "$choice" in
        2)
            SELECTED_LANG="ja_JP.UTF-8"
            echo "→ 日本語 (ja_JP.UTF-8) を選択しました"
            echo ""
            # Prompt for timezone when Japanese is selected
            # 日本語選択時にタイムゾーンを確認
            select_timezone_for_japanese
            ;;
        *)
            SELECTED_LANG="C.UTF-8"
            echo "→ Selected English (C.UTF-8)"
            ;;
    esac
    echo ""
}

# Interactive timezone selection for Japanese users / 日本語ユーザー向けタイムゾーン選択
# (Only called after Japanese is selected, so Japanese-only messages are correct)
select_timezone_for_japanese() {
    echo "タイムゾーンを Asia/Tokyo に設定しますか?"
    echo "  1) はい (default)"
    echo "  2) いいえ"
    echo ""
    read -r -p "1 または 2 を入力 [1]: " tz_choice
    case "$tz_choice" in
        2)
            echo "→ タイムゾーンは変更しません"
            ;;
        *)
            SELECTED_TZ="Asia/Tokyo"
            echo "→ TZ=Asia/Tokyo を設定します"
            ;;
    esac
}

# Canonical OS name for hostmcp binary filenames and cross-build info (.host-os)
# MINGW/MSYS/CYGWIN (git-bash etc.) report their own uname, not "windows"
# hostmcpバイナリのファイル名・クロスビルド情報(.host-os)用に正規化したOS名を返す
# MINGW/MSYS/CYGWIN（git-bash等）は "windows" ではなく独自の uname を返すため
_detect_os_name() {
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*) echo "windows" ;;
        *) uname -s | tr '[:upper:]' '[:lower:]' ;;
    esac
}

# Apply language setting to .env.sandbox / .env.sandbox に言語設定を適用
apply_language_setting() {
    local env_file="$1"
    if [ -n "$SELECTED_LANG" ] && [ -f "$env_file" ]; then
        # Replace LANG= line with selected language
        if grep -q "^LANG=" "$env_file"; then
            # Use temp file for portability (BSD sed vs GNU sed)
            local tmp_file
            tmp_file=$(mktemp)
            sed "s/^LANG=.*/LANG=$SELECTED_LANG/" "$env_file" > "$tmp_file"
            mv "$tmp_file" "$env_file"
        else
            echo "LANG=$SELECTED_LANG" >> "$env_file"
        fi
    fi
}

# Apply timezone setting to .env.sandbox / .env.sandbox にタイムゾーン設定を適用
apply_timezone_setting() {
    local env_file="$1"
    if [ -n "$SELECTED_TZ" ] && [ -f "$env_file" ]; then
        if grep -q "^# *TZ=" "$env_file"; then
            # Uncomment and set TZ line / コメントアウトされた TZ 行を有効化
            local tmp_file
            tmp_file=$(mktemp)
            sed "s|^# *TZ=.*|TZ=$SELECTED_TZ|" "$env_file" > "$tmp_file"
            mv "$tmp_file" "$env_file"
        elif grep -q "^TZ=" "$env_file"; then
            # Replace existing TZ line / 既存の TZ 行を置換
            local tmp_file
            tmp_file=$(mktemp)
            sed "s|^TZ=.*|TZ=$SELECTED_TZ|" "$env_file" > "$tmp_file"
            mv "$tmp_file" "$env_file"
        else
            # Append TZ line / TZ 行を追加
            echo "TZ=$SELECTED_TZ" >> "$env_file"
        fi
    fi
}

# In interactive mode, prompt for language selection
# 対話モードの場合、言語選択を行う
if [ "$INTERACTIVE" = true ]; then
    select_language
fi

# --- .env.sandbox ---
env_sandbox_created=false
if [ ! -f "$PROJECT_ROOT/.env.sandbox" ]; then
    if [ -f "$PROJECT_ROOT/.env.sandbox.example" ]; then
        cp "$PROJECT_ROOT/.env.sandbox.example" "$PROJECT_ROOT/.env.sandbox"
        msg "Created .env.sandbox from .env.sandbox.example (first-time setup)" \
            ".env.sandbox.example から .env.sandbox を作成しました（初回セットアップ）"
        created=$((created + 1))
        env_sandbox_created=true
    else
        touch "$PROJECT_ROOT/.env.sandbox"
        msg "Created empty .env.sandbox (.env.sandbox.example not found)" \
            ".env.sandbox.example が見つからないため、空の .env.sandbox を作成しました"
        created=$((created + 1))
        env_sandbox_created=true
    fi
elif [ "$INTERACTIVE" = true ]; then
    msg ".env.sandbox already exists." ".env.sandbox は既に存在します。"
    _update_prompt=$(msg "Update language setting? [y/N]: " "言語設定を更新しますか? [y/N]: ")
    read -r -p "$_update_prompt" update_lang || true
    if [[ "$update_lang" =~ ^[Yy] ]]; then
        env_sandbox_created=true
    fi
fi

# Apply language setting if selected / 言語設定を適用
if [ "$env_sandbox_created" = true ] && [ -n "$SELECTED_LANG" ]; then
    apply_language_setting "$PROJECT_ROOT/.env.sandbox"
    msg "  Language set to: $SELECTED_LANG" "  言語を設定しました: $SELECTED_LANG"
fi
# Apply timezone setting if selected / タイムゾーン設定を適用
if [ "$env_sandbox_created" = true ] && [ -n "$SELECTED_TZ" ]; then
    apply_timezone_setting "$PROJECT_ROOT/.env.sandbox"
    msg "  Timezone set to: $SELECTED_TZ" "  タイムゾーンを設定しました: $SELECTED_TZ"
fi
if [ "$env_sandbox_created" = true ]; then
    msg "  Edit .env.sandbox to customize." "  設定変更は .env.sandbox を編集してください。"
    echo ""
fi

# --- cli_sandbox/.env ---
if [ -d "$PROJECT_ROOT/cli_sandbox" ] && [ ! -f "$PROJECT_ROOT/cli_sandbox/.env" ]; then
    if [ -f "$PROJECT_ROOT/cli_sandbox/.env.example" ]; then
        cp "$PROJECT_ROOT/cli_sandbox/.env.example" "$PROJECT_ROOT/cli_sandbox/.env"
        msg "Created cli_sandbox/.env from cli_sandbox/.env.example (first-time setup)" \
            "cli_sandbox/.env.example から cli_sandbox/.env を作成しました（初回セットアップ）"
        msg "  Edit cli_sandbox/.env to customize." "  設定変更は cli_sandbox/.env を編集してください。"
        echo ""
        created=$((created + 1))
    else
        touch "$PROJECT_ROOT/cli_sandbox/.env"
        msg "Created empty cli_sandbox/.env (cli_sandbox/.env.example not found)" \
            "cli_sandbox/.env.example が見つからないため、空の cli_sandbox/.env を作成しました"
        echo ""
        created=$((created + 1))
    fi
fi

if [ "$created" -gt 0 ]; then
    msg "--- $created env file(s) initialized. These files are git-ignored. ---" \
        "--- $created 個の環境変数ファイルを初期化しました。これらのファイルは git 管理対象外です。 ---"
    echo ""
fi

# Write host OS info for cross-build (used by hostmcp/Makefile build-host)
# クロスビルド用にホストOS情報を書き出し（hostmcp/Makefile build-host で使用）
HOST_OS_FILE="$PROJECT_ROOT/.sandbox/.host-os"
mkdir -p "$(dirname "$HOST_OS_FILE")"
_detect_os_name > "$HOST_OS_FILE"
uname -m | sed 's/x86_64/amd64/' | sed 's/aarch64/arm64/' >> "$HOST_OS_FILE"

# Offer to hand off to install-hostmcp.sh if HostMCP isn't set up yet. This
# script only invokes it (never inlines its logic — see header), so
# install-hostmcp.sh remains the single place that owns HostMCP
# install/init/update, whether reached from here or run directly.
# HostMCPが未設定の場合、install-hostmcp.shへの引き継ぎを提案する。このスクリプトは
# 呼び出すだけでロジックはインライン化しない（ヘッダー参照）ため、ここから実行しても
# 直接実行しても、HostMCPのインストール/init/更新を担うのは常に install-hostmcp.sh のみ。
if [ "$INTERACTIVE" = true ] && [ ! -f "$PROJECT_ROOT/.sandbox/config/hostmcp.yaml" ]; then
    echo ""
    _install_hostmcp_prompt=$(msg "Install and configure HostMCP now? [y/N]: " "HostMCPを今すぐインストール・設定しますか？ [y/N]: ")
    read -r -p "$_install_hostmcp_prompt" install_hostmcp_choice || true
    if [[ "$install_hostmcp_choice" =~ ^[Yy] ]]; then
        _INIT_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        "$_INIT_SCRIPT_DIR/install-hostmcp.sh" "$PROJECT_ROOT"
    else
        msg "To install and configure HostMCP later, run:" "後でHostMCPをインストール・設定するには、以下を実行してください:"
        echo "  .sandbox/host-setup/install-hostmcp.sh"
    fi
fi

# --- Claude Code settings (.claude/settings.json) ---
# Edits only cleanupPeriodDays / attribution.commit / attribution.pr and keeps
# every other key. Claude Code skips the file or the entry when a value is
# rejected (e.g. cleanupPeriodDays: 0 fails validation), so input is validated
# before writing, and an unparsable or unreadable file is never overwritten.
# --- Claude Code 設定 (.claude/settings.json) ---
# 編集するのは cleanupPeriodDays / attribution.commit / attribution.pr のみで、
# 他のキーはそのまま残す。Claude Code は拒否される値（例: cleanupPeriodDays: 0 は
# 検証エラー）があると、ファイルまたはそのエントリを読み飛ばすため、書き込み前に
# 入力を検証する。また、パースできない/読み込めないファイルは上書きしない。

# JSON helper (python3). Modes: get <file> <key> | set <file> <key> <num|str> <value>
# | unset <file> <key>. <key> is dot-separated. Exit codes: 0 ok, 2 file is not a
# valid JSON object, 3 key not set (get), 4 a parent of the key is not an object,
# 5 nothing to remove (unset; the file is not written), 6 file could not be read
# (e.g. it is a directory or permission denied). A symlinked <file> is
# resolved first so the link itself is kept and its target is updated.
# JSON操作用ヘルパー（python3）。終了コード: 0 成功, 2 ファイルが有効なJSONオブジェクト
# でない, 3 キー未設定(get), 4 キーの親がオブジェクトでない, 5 削除対象なし(unset。
# ファイルは書き込まない), 6 ファイルを読み込めない（ディレクトリである・権限エラー
# など）。<file> がシンボリックリンクなら先に実体へ解決し、
# リンク自体は保ったまま参照先を更新する。
_CLAUDE_SETTINGS_PY='
import json, os, stat, sys, tempfile
mode, path, key = sys.argv[1:4]
path = os.path.realpath(path)
def load():
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if not text.strip():
        return {}
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError("top-level value is not an object")
    return data
try:
    data = load()
except OSError:
    sys.exit(6)
except ValueError:
    sys.exit(2)
keys = key.split(".")
if mode == "get":
    cur = data
    for k in keys:
        if not isinstance(cur, dict) or k not in cur:
            sys.exit(3)
        cur = cur[k]
    print(cur if isinstance(cur, str) else json.dumps(cur, ensure_ascii=False))
    sys.exit(0)
parent = data
for k in keys[:-1]:
    nxt = parent.get(k)
    if nxt is None:
        if mode == "unset":
            sys.exit(5)
        nxt = parent[k] = {}
    elif not isinstance(nxt, dict):
        sys.exit(4)
    parent = nxt
if mode == "set":
    typ, val = sys.argv[4:6]
    parent[keys[-1]] = int(val) if typ == "num" else val
else:
    if keys[-1] not in parent:
        sys.exit(5)
    parent.pop(keys[-1], None)
    if len(keys) > 1 and not parent:
        data.pop(keys[0], None)
d = os.path.dirname(path) or "."
os.makedirs(d, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=d, prefix=".settings.", suffix=".tmp")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.chmod(tmp, stat.S_IMODE(os.stat(path).st_mode) if os.path.exists(path) else 0o644)
    os.replace(tmp, path)
except BaseException:
    if os.path.exists(tmp):
        os.unlink(tmp)
    raise
'

_cs_py() {
    python3 -I -c "$_CLAUDE_SETTINGS_PY" "$@"
}

# Print "<current value>" for a key, or a "not set" label. Sets nothing.
# キーの現在値、または未設定の表示を出力する。
_cs_current_label() {
    local value
    if value=$(_cs_py get "$CLAUDE_SETTINGS_FILE" "$1" 2>/dev/null); then
        if [ -z "$value" ]; then
            msg '"" (empty = hidden)' '"" (空文字 = 非表示)'
        else
            echo "$value"
        fi
    elif [[ "$1" == attribution.* ]] && [ "$(_cs_py get "$CLAUDE_SETTINGS_FILE" attribution 2>/dev/null)" = "false" ]; then
        # "attribution": false hides every attribution, which is the opposite
        # of "not set" (default text is added).
        # "attribution": false は全て非表示で、「未設定」（デフォルトの文言が
        # 付く）とは逆の状態。
        msg "false (all attribution hidden)" "false (attribution を全て非表示)"
    else
        msg "not set (Claude Code default)" "未設定 (Claude Code のデフォルト)"
    fi
}

# Ask what to do with one attribution key. Sets _ATTR_MODE (keep|set|unset) and
# _ATTR_VAL. $1 = key name, $2 = what the text is added to (en), $3 (ja).
# attribution の1キーについて操作を尋ねる。_ATTR_MODE（keep|set|unset）と
# _ATTR_VAL を設定する。$1 = キー名, $2 = 文言の追加先(英), $3 = (日)。
_prompt_attribution() {
    local key="$1" what_en="$2" what_ja="$3" choice text
    _ATTR_MODE="keep"
    _ATTR_VAL=""
    echo ""
    msg "$key — text added to $what_en" "$key — $what_ja に追加される文言"
    msg "  current: $(_cs_current_label "$key")" "  現在: $(_cs_current_label "$key")"
    msg "  1) Keep as is (default)" "  1) 変更しない (default)"
    msg "  2) Hide it (empty string)" "  2) 非表示にする (空文字)"
    msg "  3) Custom text (write \\n for a line break)" "  3) 任意の文言にする (改行は \\n と入力)"
    msg "  4) Restore Claude Code's default (remove the key)" "  4) Claude Code のデフォルトに戻す (キーを削除)"
    # Anything but 1-4 or Enter is asked again (like the cleanupPeriodDays
    # menu); Enter, or running out of input, keeps as is.
    # 1〜4 と Enter 以外は再質問する（cleanupPeriodDays のメニューと同じ）。
    # Enter、または入力が尽きた場合は変更しない。
    while true; do
        choice=""
        read -r -p "$(msg "Enter 1-4 [1]: " "1〜4 を入力 [1]: ")" choice || true
        case "$choice" in
            ""|1|2|3|4) break ;;
            *) msg "  Choose 1-4, or press Enter to keep as is." "  1〜4 を選ぶか、変更しない場合は Enter を押してください。" ;;
        esac
    done
    case "$choice" in
        2) _ATTR_MODE="set"; _ATTR_VAL="" ;;
        3)
            read -r -p "$(msg "Text: " "文言: ")" text || true
            if [ -n "$text" ]; then
                _ATTR_MODE="set"
                # Convert only the two characters \n to a real newline (other
                # backslashes stay literal; bash 3.2 safe).
                # 2文字の \n だけを実際の改行へ変換（他のバックスラッシュはそのまま。
                # bash 3.2 でも動く方式）。
                _ATTR_VAL="${text//\\n/$'\n'}"
            else
                msg "→ Empty text: left unchanged" "→ 文言が空のため変更しません"
            fi
            ;;
        4) _ATTR_MODE="unset" ;;
    esac
}

# Run one write and report the outcome. $1 = label, rest = _cs_py arguments.
# 1件の書き込みを実行して結果を表示する。$1 = 表示名, 残り = _cs_py の引数。
_cs_apply() {
    local label="$1" rc=0
    shift
    _cs_py "$@" || rc=$?
    case "$rc" in
        0) msg "  ✓ $label updated" "  ✓ $label を更新しました" ;;
        4) msg "  ⚠️  $label not changed: its parent (e.g. \"attribution\") is not an object (such as false). Edit $CLAUDE_SETTINGS_FILE by hand." \
               "  ⚠️  $label は変更していません: 親 (例: \"attribution\") がオブジェクトではありません (false など)。$CLAUDE_SETTINGS_FILE を手で編集してください。" ;;
        5) msg "  - $label is already unset (no change)" "  - $label は既に未設定です (変更なし)" ;;
        *) msg "  ❌ $label could not be written (exit $rc)" "  ❌ $label を書き込めませんでした (exit $rc)" ;;
    esac
}

configure_claude_settings() {
    CLAUDE_SETTINGS_FILE="$PROJECT_ROOT/.claude/settings.json"
    local want days_input cur_days rc

    echo ""
    read -r -p "$(msg "Configure Claude Code settings (cleanupPeriodDays / attribution) in .claude/settings.json? [y/N]: " \
        ".claude/settings.json の Claude Code 設定 (cleanupPeriodDays / attribution) を設定しますか？ [y/N]: ")" want || true
    [[ "$want" =~ ^[Yy] ]] || return 0

    if ! python3 -c 'import json' >/dev/null 2>&1; then
        msg "python3 is required to edit $CLAUDE_SETTINGS_FILE safely; skipping. To set these by hand, add for example:" \
            "$CLAUDE_SETTINGS_FILE を安全に編集するには python3 が必要なためスキップします。手で設定する場合は例えば次を追記してください:"
        echo '  {"cleanupPeriodDays": 30, "attribution": {"commit": "", "pr": ""}}'
        return 0
    fi

    rc=0
    _cs_py get "$CLAUDE_SETTINGS_FILE" cleanupPeriodDays >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ]; then
        msg "⚠️  $CLAUDE_SETTINGS_FILE is not valid JSON, so it was left untouched. Fix or remove it, then run this script again." \
            "⚠️  $CLAUDE_SETTINGS_FILE が有効な JSON ではないため変更していません。修正または削除してから、もう一度実行してください。"
        return 0
    fi
    if [ "$rc" -eq 6 ]; then
        msg "⚠️  $CLAUDE_SETTINGS_FILE could not be read (is it a directory, or is permission denied?), so it was left untouched." \
            "⚠️  $CLAUDE_SETTINGS_FILE を読み込めないため（ディレクトリである、または権限エラーの可能性があります）変更していません。"
        return 0
    fi

    # cleanupPeriodDays: pick a preset (1-3) or "4" and then type a whole
    # number >= 1 (0 fails Claude Code's validation). The menu only accepts
    # 1-4: typing a day count there (e.g. 45) is re-asked rather than guessed,
    # because "1"-"3" already mean the presets, not 1-3 days.
    # cleanupPeriodDays: プリセット（1〜3）を選ぶか、「4」を選んでから1以上の整数を
    # 入力する（0 は Claude Code の検証エラーになる）。メニューで受け付けるのは
    # 1〜4 のみで、日数（例: 45）を直接入力された場合は推測せず再質問する
    # （「1」〜「3」は1〜3日ではなくプリセットを意味するため）。
    echo ""
    msg "cleanupPeriodDays — days to keep session transcripts before deletion" \
        "cleanupPeriodDays — セッション履歴 (transcript) を削除せず保持する日数"
    msg "  (current: $(_cs_current_label cleanupPeriodDays); Claude Code default: 30)" \
        "  (現在: $(_cs_current_label cleanupPeriodDays)、Claude Code のデフォルト: 30)"
    msg "  1) 365 days" "  1) 365 日"
    msg "  2) 180 days" "  2) 180 日"
    msg "  3) 90 days" "  3) 90 日"
    msg "  4) Other (enter a number)" "  4) その他 (数値を入力)"
    cur_days=""
    while true; do
        read -r -p "$(msg "Enter 1-4, or press Enter to skip: " "1〜4 を入力 (スキップは Enter): ")" days_input || true
        case "$days_input" in
            "") break ;;
            1) cur_days=365; break ;;
            2) cur_days=180; break ;;
            3) cur_days=90; break ;;
            4)
                while true; do
                    read -r -p "$(msg "Days (whole number >= 1, Enter to skip): " "日数 (1以上の整数、スキップは Enter): ")" days_input || true
                    [ -z "$days_input" ] && break
                    if [[ "$days_input" =~ ^[0-9]{1,9}$ ]] && [ "$((10#$days_input))" -ge 1 ]; then
                        cur_days="$((10#$days_input))"
                        break
                    fi
                    msg "  Enter a whole number of 1 or more (or press Enter to skip)." \
                        "  1以上の整数を入力してください (スキップは Enter)。"
                done
                break
                ;;
            *) msg "  Choose 1-4, or press Enter to skip." "  1〜4 を選ぶか、スキップは Enter を押してください。" ;;
        esac
    done

    _prompt_attribution "attribution.commit" "git commits" "git コミット"
    local commit_mode="$_ATTR_MODE" commit_val="$_ATTR_VAL"
    _prompt_attribution "attribution.pr" "pull request descriptions" "プルリクエストの説明文"
    local pr_mode="$_ATTR_MODE" pr_val="$_ATTR_VAL"

    echo ""
    if [ -z "$cur_days" ] && [ "$commit_mode" = "keep" ] && [ "$pr_mode" = "keep" ]; then
        msg "No changes." "変更はありません。"
        return 0
    fi
    [ -n "$cur_days" ] && _cs_apply "cleanupPeriodDays" set "$CLAUDE_SETTINGS_FILE" cleanupPeriodDays num "$cur_days"
    case "$commit_mode" in
        set)   _cs_apply "attribution.commit" set "$CLAUDE_SETTINGS_FILE" attribution.commit str "$commit_val" ;;
        unset) _cs_apply "attribution.commit" unset "$CLAUDE_SETTINGS_FILE" attribution.commit ;;
    esac
    case "$pr_mode" in
        set)   _cs_apply "attribution.pr" set "$CLAUDE_SETTINGS_FILE" attribution.pr str "$pr_val" ;;
        unset) _cs_apply "attribution.pr" unset "$CLAUDE_SETTINGS_FILE" attribution.pr ;;
    esac
    msg "Claude Code reads settings at startup; restart a running session to apply them." \
        "Claude Code は起動時に設定を読み込みます。実行中のセッションは再起動すると反映されます。"
}

if [ "$INTERACTIVE" = true ]; then
    configure_claude_settings
fi
