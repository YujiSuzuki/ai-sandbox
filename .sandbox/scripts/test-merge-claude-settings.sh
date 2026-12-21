#!/bin/bash
# test-merge-claude-settings.sh
# Test script for merge-claude-settings.py
#
# merge-claude-settings.py のテストスクリプト
#
# Usage: ./test-merge-claude-settings.sh
# 使用方法: ./test-merge-claude-settings.sh

set -e

# Check if jq is available
if ! command -v jq &> /dev/null; then
    echo "Error: jq is required for this test"
    echo "エラー: このテストには jq が必要です"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$SCRIPT_DIR/merge-claude-settings.py"
TEST_WORKSPACE=""
ORIGINAL_HOME="$HOME"

# Colors for output
# 出力用の色定義
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color / 色なし

# Test counter
# テストカウンター
TESTS_PASSED=0
TESTS_FAILED=0

# Helper functions
# ヘルパー関数
pass() {
    echo -e "${GREEN}✅ $1${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
}

fail() {
    echo -e "${RED}❌ $1${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
}

info() {
    echo -e "${YELLOW}ℹ️  $1${NC}"
}

# Setup test environment
# テスト環境のセットアップ
setup() {
    info "Setting up test environment..."

    # Create temporary workspace
    # 一時ワークスペースを作成
    TEST_WORKSPACE=$(mktemp -d /tmp/.test-merge-settings-XXXXXX)
    TEST_HOME=$(mktemp -d /tmp/.test-home-XXXXXX)

    mkdir -p "$TEST_WORKSPACE/.sandbox/scripts"
    mkdir -p "$TEST_WORKSPACE/.sandbox/config"

    # Copy required config to test workspace (the SUT is a Python script and
    # imports its _python_common.py dependency from its own directory, not
    # from $WORKSPACE_ROOT, so no library file needs copying here)
    # テストワークスペースに設定をコピー（SUTはPythonスクリプトで、
    # 依存する _python_common.py は $WORKSPACE_ROOT からではなく自身の
    # ディレクトリからimportするため、ライブラリファイルのコピーは不要）
    cp "$SCRIPT_DIR/../config/startup.conf" "$TEST_WORKSPACE/.sandbox/config/" 2>/dev/null || true
    cp "$SCRIPT_DIR/../config/sync-ignore" "$TEST_WORKSPACE/.sandbox/config/" 2>/dev/null || true

    export WORKSPACE_ROOT="$TEST_WORKSPACE"
    export HOME="$TEST_HOME"
    export STARTUP_VERBOSITY="verbose"
}

# Cleanup test environment
# テスト環境のクリーンアップ
cleanup() {
    info "Cleaning up test environment..."

    if [ -n "$TEST_WORKSPACE" ] && [ -d "$TEST_WORKSPACE" ]; then
        rm -rf "$TEST_WORKSPACE"
    fi

    if [ -n "$TEST_HOME" ] && [ -d "$TEST_HOME" ]; then
        rm -rf "$TEST_HOME"
    fi

    export HOME="$ORIGINAL_HOME"
    unset WORKSPACE_ROOT
}

# Trap to ensure cleanup on exit
# 終了時にクリーンアップを保証するトラップ
trap cleanup EXIT

# ========================================
# Test Cases / テストケース
# ========================================

# Where the script remembers which project deny rules it has already seen
# スクリプトが「取り込み済みの deny ルール」を覚えておく場所
state_file() {
    echo "$TEST_WORKSPACE/.sandbox/.state/merge-claude-settings.json"
}

# Write a project's .claude/settings.json: write_project <dir> <json>
# プロジェクトの .claude/settings.json を書く: write_project <dir> <json>
write_project() {
    mkdir -p "$TEST_WORKSPACE/$1/.claude"
    echo "$2" > "$TEST_WORKSPACE/$1/.claude/settings.json"
}

# Test 1: No project settings to merge
# テスト1: マージするプロジェクト設定がない
test_no_project_settings() {
    info "Test 1: No project settings to merge"
    info "テスト1: マージするプロジェクト設定がない"

    setup

    # Run script
    output=$("$SCRIPT" 2>&1)

    if echo "$output" | grep -q "No project settings to merge\|マージするプロジェクト設定がありません"; then
        pass "Correctly detected no project settings"
    else
        fail "Should detect no project settings"
        echo "Output: $output"
    fi

    cleanup
}

# Test 2: Create settings by merging project deny rules
# テスト2: プロジェクトの deny ルールをマージして設定を作成
test_create_by_merge() {
    info "Test 2: Create settings by merging project deny rules"
    info "テスト2: プロジェクトの deny ルールをマージして設定を作成"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'

    "$SCRIPT" > /dev/null 2>&1

    if [ -f "$TEST_WORKSPACE/.claude/settings.json" ]; then
        pass "Workspace settings.json created"
    else
        fail "Workspace settings.json not created"
    fi

    if jq -e '.permissions.deny == ["Read(*.key)","Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Deny rules merged (sorted, deduplicated)"
    else
        fail "Deny rules not merged correctly"
        cat "$TEST_WORKSPACE/.claude/settings.json" 2>/dev/null
    fi

    if [ -f "$(state_file)" ] && [ ! -f "$TEST_HOME/.claude-settings-backup.json" ]; then
        pass "Merged rules recorded in the workspace state file (no backup in HOME)"
    else
        fail "State file missing, or a HOME backup was written"
    fi

    cleanup
}

# Test 3: A rule added to a project later is added to the workspace
# テスト3: プロジェクトに後から足したルールが、ワークスペースに足される
test_new_project_rule_is_added() {
    info "Test 3: A deny rule added to a project later is added to the workspace"
    info "テスト3: プロジェクトに後から足した deny ルールがワークスペースに足される"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(.env)","Read(*.key)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "New rule appended after the existing one"
    else
        fail "New project rule was not appended"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 4: The user's own edits survive, and new project rules still arrive
# テスト4: ユーザー自身の編集は保たれ、プロジェクトの新しいルールは届き続ける
test_user_edits_preserved_and_new_rules_still_arrive() {
    info "Test 4: User edits survive; new project rules still arrive"
    info "テスト4: ユーザーの編集は保たれ、プロジェクトの新ルールは届き続ける"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    # The user drops one merged rule and adds one of their own
    # ユーザーが取り込み済みルールを1つ外し、自分のルールを1つ足す
    jq '.permissions.deny = ["Read(.env)","Read(mine.txt)"]' "$TEST_WORKSPACE/.claude/settings.json" > "$TEST_WORKSPACE/edited.json"
    mv "$TEST_WORKSPACE/edited.json" "$TEST_WORKSPACE/.claude/settings.json"

    # The project gains a new rule
    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)","Read(*.pem)"]}}'
    output=$("$SCRIPT" 2>&1)

    if jq -e '.permissions.deny == ["Read(.env)","Read(mine.txt)","Read(*.pem)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Own rule kept, dropped rule not re-added, new rule appended"
    else
        fail "Edits were overwritten, or the new rule did not arrive"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    if echo "$output" | grep -qi "manual\|手動"; then
        fail "Output still talks about manual changes"
        echo "Output: $output"
    else
        pass "No manual-change handling in the output"
    fi

    cleanup
}

# Test 4b: Under ja_JP locale + quiet verbosity, the "cannot merge" warning
# must be fully Japanese -- not an English label glued to a Japanese message
# テスト4b: ja_JPロケール＋quiet詳細度では、「マージできない」警告が完全に
# 日本語でなければならない -- 英語のラベルに日本語メッセージが接続された
# 状態になってはいけない
test_invalid_settings_warning_ja_locale_not_mixed() {
    info "Test 4b: ja_JP locale + quiet verbosity warning is not English/Japanese mixed"
    info "テスト4b: ja_JPロケール＋quiet詳細度の警告が英日混在にならない"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    mkdir -p "$TEST_WORKSPACE/.claude"
    printf '{ not json' > "$TEST_WORKSPACE/.claude/settings.json"

    local output
    output=$(STARTUP_VERBOSITY=quiet LANG=ja_JP.UTF-8 LC_ALL=ja_JP.UTF-8 "$SCRIPT" 2>&1)

    if echo "$output" | grep -q "マージをスキップ"; then
        pass "Warning reported in Japanese under ja_JP locale + quiet verbosity"
    else
        fail "Warning should be reported in Japanese under ja_JP locale + quiet verbosity"
        echo "Output: $output"
    fi

    if echo "$output" | grep -qi "Claude settings:"; then
        fail "Warning still hardcodes the English 'Claude settings:' label under ja_JP locale"
        echo "Output: $output"
    else
        pass "Warning has no leftover English label under ja_JP locale"
    fi

    cleanup
}

# Test 5: An existing file with no memory of past merges gets every project
# rule added, and nothing the user wrote is lost
# テスト5: 取り込み履歴の無い既存ファイルには、全プロジェクトのルールが足され、
# ユーザーが書いたものは失われない
test_existing_file_without_state_gets_union() {
    info "Test 5: Existing file with no merge history gets the union of rules"
    info "テスト5: 取り込み履歴の無い既存ファイルには、ルールの和集合が入る"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    mkdir -p "$TEST_WORKSPACE/.claude"
    echo '{"theme":"dark","permissions":{"deny":["Read(mine.txt)"],"ask":["Bash(git push:*)"]}}' > "$TEST_WORKSPACE/.claude/settings.json"

    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(mine.txt)","Read(.env)"] and .permissions.ask == ["Bash(git push:*)"] and .theme == "dark"' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Project rule appended; own rule, ask and other keys kept"
    else
        fail "Existing content was lost or the rule was not appended"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 6: Merge multiple projects
# テスト6: 複数プロジェクトのマージ
test_merge_multiple_projects() {
    info "Test 6: Merge multiple projects"
    info "テスト6: 複数プロジェクトのマージ"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"],"allow":["Read(*.md)"]}}'
    write_project project-b '{"permissions":{"deny":["Read(*.key)"],"allow":["Read(*.txt)"]}}'

    "$SCRIPT" > /dev/null 2>&1

    local deny_count
    deny_count=$(jq '.permissions.deny | length' "$TEST_WORKSPACE/.claude/settings.json" 2>/dev/null || echo "0")

    if [ "$deny_count" -ge 2 ]; then
        pass "Multiple projects merged"
    else
        fail "Multiple projects not merged correctly (deny count: $deny_count)"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    # Only deny is merged: allow rules in subprojects are not carried over
    # deny のみマージ対象: サブプロジェクトの allow は引き継がない
    if jq -e '.permissions | has("allow") | not' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "allow rules from projects were not merged"
    else
        fail "allow rules from projects must not be merged"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 7: Preserve non-permissions keys (e.g. hooks) across re-merge
# テスト7: 再マージ時に permissions 以外のキー（hooksなど）を保持する
test_preserve_other_keys_on_remerge() {
    info "Test 7: Preserve non-permissions keys (e.g. hooks) across re-merge"
    info "テスト7: 再マージ時にpermissions以外のキー（hooksなど）を保持する"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    # Simulate another startup step adding a hooks key after the merge
    # (e.g. setup-language-hook.sh), without touching permissions.
    merged=$(jq '.hooks.UserPromptSubmit = [{"hooks":[{"type":"command","command":"echo hi"}]}]' \
        "$TEST_WORKSPACE/.claude/settings.json")
    echo "$merged" | jq '.' > "$TEST_WORKSPACE/.claude/settings.json"

    # Add a second project so a real re-merge has something new to pull in
    write_project project-b '{"permissions":{"deny":["Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.hooks.UserPromptSubmit' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "hooks key preserved across re-merge"
    else
        fail "hooks key was dropped by merge-claude-settings.py"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    if jq -e '.permissions.deny | index("Read(*.key)")' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "project-b's rules were merged in on top of the hooks key"
    else
        fail "project-b's rules were not merged"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 8: Merge subproject nested more than one level deep
# テスト8: 1階層より深くネストしたサブプロジェクトもマージする
test_merge_deeply_nested_project() {
    info "Test 8: Merge subproject nested more than one level deep"
    info "テスト8: 1階層より深くネストしたサブプロジェクトもマージする"

    setup

    # e.g. a repo checked out under a subdirectory, with a project
    # added/migrated into it afterwards (matches real ai-sandbox-demo layout:
    # <workspace>/mainte/ai-sandbox-demo/demo-apps-ios/.claude/settings.json)
    write_project group/project-c '{"permissions":{"deny":["Read(*.mobileprovision)"]}}'

    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny | index("Read(*.mobileprovision)")' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Deeply nested project settings were merged"
    else
        fail "Deeply nested project settings were NOT merged (blind spot)"
        cat "$TEST_WORKSPACE/.claude/settings.json" 2>/dev/null || echo "(no workspace settings.json created)"
    fi

    cleanup
}

# Test 9: allow is not merged, and an allow already in the workspace file is
# left alone by a re-merge (only deny is owned by the merge)
# テスト9: allow はマージしない。ワークスペース側に既にある allow は
# 再マージで触らない（マージが管理するのは deny のみ）
test_allow_not_merged_and_existing_allow_untouched() {
    info "Test 9: allow is not merged; an existing workspace allow survives a re-merge"
    info "テスト9: allow はマージせず、ワークスペース側の既存 allow は再マージ後も残る"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"],"allow":["Read(*.md)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '(.permissions.deny | index("Read(.env)")) and (.permissions | has("allow") | not)' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "deny merged, project allow ignored on first run"
    else
        fail "first run should merge deny only"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    # The user adds a workspace-level allow
    # ユーザーがワークスペース側に allow を足す
    jq '.permissions.allow = ["Bash(ls)"]' "$TEST_WORKSPACE/.claude/settings.json" > "$TEST_WORKSPACE/edited.json"
    mv "$TEST_WORKSPACE/edited.json" "$TEST_WORKSPACE/.claude/settings.json"

    # project-a gains a deny rule; the next run merges it
    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"],"allow":["Read(*.md)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '(.permissions.deny == ["Read(.env)","Read(*.key)"]) and (.permissions.allow == ["Bash(ls)"])' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "deny rule added, existing workspace allow left untouched"
    else
        fail "re-merge should add the deny rule and leave the workspace allow alone"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 11: a file without a permissions key (e.g. created by init-host-env.sh
# with only cleanupPeriodDays/attribution) gets the project deny rules, keeps
# its other keys, and keeps receiving new rules afterwards
# テスト11: permissions キーが無いファイル（例: init-host-env.sh が
# cleanupPeriodDays/attribution だけで作成したもの）にも deny ルールが入り、
# 他のキーは保持され、以降も新しいルールが届く
test_settings_without_permissions_key_gets_deny() {
    info "Test 11: Settings without a permissions key get the deny rules and keep their other keys"
    info "テスト11: permissions キーが無い設定にも deny ルールが入り、他のキーは保たれる"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    mkdir -p "$TEST_WORKSPACE/.claude"
    echo '{"cleanupPeriodDays":90,"attribution":{"commit":"","pr":""}}' > "$TEST_WORKSPACE/.claude/settings.json"

    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny | index("Read(.env)")' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Project rules merged into the existing file"
    else
        fail "deny rules were not merged"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    if jq -e '.cleanupPeriodDays == 90 and .attribution == {"commit":"","pr":""}' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Existing keys (cleanupPeriodDays, attribution) preserved"
    else
        fail "Existing keys were lost"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    write_project project-b '{"permissions":{"deny":["Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1
    if jq -e '.permissions.deny | index("Read(*.key)")' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Subsequent run merges rules of a new project"
    else
        fail "Merge stopped working after the first run"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 12: nothing to merge -> file untouched, no state file
# テスト12: マージ対象が無ければ、ファイルを変更せず状態ファイルも作らない
test_noop_when_nothing_to_merge() {
    info "Test 12: Settings are left untouched when no project has deny rules"
    info "テスト12: どのプロジェクトにも deny が無ければ設定を変更しない"

    setup

    mkdir -p "$TEST_WORKSPACE/.claude"
    printf '{"cleanupPeriodDays":90}' > "$TEST_WORKSPACE/.claude/settings.json"
    cp "$TEST_WORKSPACE/.claude/settings.json" "$TEST_WORKSPACE/before.json"

    "$SCRIPT" > /dev/null 2>&1

    if cmp -s "$TEST_WORKSPACE/.claude/settings.json" "$TEST_WORKSPACE/before.json" && [ ! -f "$(state_file)" ]; then
        pass "File untouched and no state file created"
    else
        fail "File changed or state file created unexpectedly"
    fi

    cleanup
}

# Test 13: unparsable settings are skipped, not overwritten
# テスト13: パースできない設定は、スキップして上書きしない
test_unparsable_settings_skipped() {
    info "Test 13: Unparsable settings are skipped, not overwritten"
    info "テスト13: パースできない設定はスキップし、上書きしない"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    mkdir -p "$TEST_WORKSPACE/.claude"
    printf '{ not json' > "$TEST_WORKSPACE/.claude/settings.json"

    "$SCRIPT" > /dev/null 2>&1

    if [ "$(cat "$TEST_WORKSPACE/.claude/settings.json")" = "{ not json" ]; then
        pass "Unparsable file left as is"
    else
        fail "Unparsable file was modified"
    fi

    if [ ! -f "$(state_file)" ]; then
        pass "Nothing recorded as merged, so the rules are retried once the file is fixed"
    else
        fail "State was recorded although the merge was skipped"
    fi

    cleanup
}

# Test 14: a rule the user removed from the workspace file stays removed
# テスト14: ユーザーがワークスペース側から外したルールは、外れたままになる
test_removed_rule_stays_removed() {
    info "Test 14: A rule the user removed stays removed across runs"
    info "テスト14: ユーザーが外したルールは、何度実行しても外れたまま"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    jq '.permissions.deny = ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > "$TEST_WORKSPACE/edited.json"
    mv "$TEST_WORKSPACE/edited.json" "$TEST_WORKSPACE/.claude/settings.json"

    "$SCRIPT" > /dev/null 2>&1
    "$SCRIPT" > /dev/null 2>&1
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Removed rule was not re-added"
    else
        fail "Removed rule came back"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 15: deleting the settings file resets everything: all project rules
# come back (the documented way to start over)
# テスト15: 設定ファイルを削除すると全てがリセットされ、全プロジェクトの
# ルールが戻る（やり直しの案内手順）
test_deleting_settings_restores_all_rules() {
    info "Test 15: Deleting the settings file brings every project rule back"
    info "テスト15: 設定ファイルを削除すると、全プロジェクトのルールが戻る"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    jq '.permissions.deny = ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > "$TEST_WORKSPACE/edited.json"
    mv "$TEST_WORKSPACE/edited.json" "$TEST_WORKSPACE/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1

    rm -f "$TEST_WORKSPACE/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(*.key)","Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Settings re-created with every project rule"
    else
        fail "Deleting the settings file did not restore every rule"
        cat "$TEST_WORKSPACE/.claude/settings.json" 2>/dev/null
    fi

    cleanup
}

# Test 16: a binary (non-UTF-8) settings file must not crash
# テスト16: バイナリ（UTF-8 でない）の設定ファイルでも落ちない
test_binary_settings_does_not_crash() {
    info "Test 16: Binary settings file does not crash"
    info "テスト16: バイナリの設定ファイルでクラッシュしない"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    mkdir -p "$TEST_WORKSPACE/.claude"
    printf '\xff\xfe\x00' > "$TEST_WORKSPACE/.claude/settings.json"

    output=$("$SCRIPT" 2>&1) && rc=0 || rc=$?

    if [ "$rc" -eq 0 ] && ! echo "$output" | grep -q "Traceback"; then
        pass "No traceback; skipped like any other unreadable file"
    else
        fail "Crashed on binary settings file (rc=$rc)"
        echo "$output" | tail -3
    fi

    cleanup
}

# Test 17: a rule removed from a project is NOT removed from the workspace
# (the merge only ever adds)
# テスト17: プロジェクトから消えたルールは、ワークスペースからは消さない
# （マージは足すだけ）
test_rule_removed_from_project_is_kept() {
    info "Test 17: A rule removed from a project stays in the workspace"
    info "テスト17: プロジェクトから消えたルールは、ワークスペースに残る"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(*.key)","Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Rule dropped by the project is still in the workspace"
    else
        fail "Merge removed a rule from the workspace"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 18: if the record of already-merged rules is lost, the rules a user
# removed come back (the safe direction: more protection, never less)
# テスト18: 取り込み済みの記録が失われると、ユーザーが外したルールが戻る
# （安全側: 保護が増える方向で、減ることは無い）
test_lost_state_re_adds_rules() {
    info "Test 18: With the merge record lost, removed rules come back"
    info "テスト18: 取り込み記録が失われると、外したルールが戻る"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    jq '.permissions.deny = ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > "$TEST_WORKSPACE/edited.json"
    mv "$TEST_WORKSPACE/edited.json" "$TEST_WORKSPACE/.claude/settings.json"
    rm -f "$(state_file)"

    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(.env)","Read(*.key)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Removed rule re-added once the record was lost"
    else
        fail "Rules were not re-added after the record was lost"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# Test 19: a permissions/deny of the wrong type is left alone, not crashed on
# or overwritten
# テスト19: permissions / deny の型が想定外のファイルは、落ちず上書きもしない
test_wrong_typed_permissions_skipped() {
    info "Test 19: A permissions/deny of the wrong type is skipped"
    info "テスト19: permissions / deny の型が想定外なら、スキップする"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)"]}}'
    mkdir -p "$TEST_WORKSPACE/.claude"

    local content output rc
    for content in '{"permissions":"nope"}' '{"permissions":{"deny":"nope"}}' '[1,2]'; do
        printf '%s' "$content" > "$TEST_WORKSPACE/.claude/settings.json"
        output=$("$SCRIPT" 2>&1) && rc=0 || rc=$?
        if [ "$rc" -eq 0 ] && ! echo "$output" | grep -q "Traceback" \
            && [ "$(cat "$TEST_WORKSPACE/.claude/settings.json")" = "$content" ]; then
            pass "Left as is: $content"
        else
            fail "Crashed or modified: $content (rc=$rc)"
            echo "$output" | tail -3
        fi
    done

    cleanup
}

# Test 20: a project whose settings.json is briefly unreadable, missing, or of
# an unexpected shape
# (e.g. while switching branches) keeps its record, so a rule the user removed
# from the workspace is not re-added when the project comes back
# テスト20: プロジェクトの settings.json が一時的に読めない・無い・形が想定外の
# 場合（ブランチ切替中など）も、そのプロジェクトの記録は保たれ、戻ってきても、ユーザーが
# workspace から外したルールは再び追加されない
test_unreadable_project_keeps_its_record() {
    info "Test 20: A briefly unreadable, missing or wrong-shaped project keeps its record"
    info "テスト20: 一時的に読めない・無い・形が想定外のプロジェクトも記録が保たれる"

    setup

    write_project project-a '{"permissions":{"deny":["Read(.env)","Read(*.key)"]}}'
    "$SCRIPT" > /dev/null 2>&1

    jq '.permissions.deny = ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > "$TEST_WORKSPACE/edited.json"
    mv "$TEST_WORKSPACE/edited.json" "$TEST_WORKSPACE/.claude/settings.json"

    cp "$TEST_WORKSPACE/project-a/.claude/settings.json" "$TEST_WORKSPACE/project-a.bak"

    # (a) the project file turns invalid for one run
    # (a) プロジェクトのファイルが1回だけ不正になる
    echo '{ broken' > "$TEST_WORKSPACE/project-a/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1
    cp "$TEST_WORKSPACE/project-a.bak" "$TEST_WORKSPACE/project-a/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Removed rule stayed removed after the project file was briefly invalid"
    else
        fail "Removed rule came back after the project file was briefly invalid"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    # (b) the project file is missing for one run
    # (b) プロジェクトのファイルが1回だけ無くなる
    rm -f "$TEST_WORKSPACE/project-a/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1
    cp "$TEST_WORKSPACE/project-a.bak" "$TEST_WORKSPACE/project-a/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Removed rule stayed removed after the project file was briefly missing"
    else
        fail "Removed rule came back after the project file was briefly missing"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    # (c) the project file parses but has the wrong shape ("deny" not a list)
    # (c) プロジェクトのファイルは読めるが形が違う（"deny" が配列でない）
    echo '{"permissions":{"deny":"oops"}}' > "$TEST_WORKSPACE/project-a/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1
    cp "$TEST_WORKSPACE/project-a.bak" "$TEST_WORKSPACE/project-a/.claude/settings.json"
    "$SCRIPT" > /dev/null 2>&1

    if jq -e '.permissions.deny == ["Read(.env)"]' "$TEST_WORKSPACE/.claude/settings.json" > /dev/null 2>&1; then
        pass "Removed rule stayed removed after the project file briefly had the wrong shape"
    else
        fail "Removed rule came back after the project file briefly had the wrong shape"
        cat "$TEST_WORKSPACE/.claude/settings.json"
    fi

    cleanup
}

# ========================================
# Run all tests / 全テストの実行
# ========================================

echo ""
echo "=========================================="
echo "Testing merge-claude-settings.py"
echo "merge-claude-settings.py のテスト"
echo "=========================================="
echo ""

test_no_project_settings
test_create_by_merge
test_new_project_rule_is_added
test_user_edits_preserved_and_new_rules_still_arrive
test_invalid_settings_warning_ja_locale_not_mixed
test_existing_file_without_state_gets_union
test_merge_multiple_projects
test_preserve_other_keys_on_remerge
test_merge_deeply_nested_project
test_allow_not_merged_and_existing_allow_untouched
test_settings_without_permissions_key_gets_deny
test_noop_when_nothing_to_merge
test_unparsable_settings_skipped
test_removed_rule_stays_removed
test_deleting_settings_restores_all_rules
test_binary_settings_does_not_crash
test_rule_removed_from_project_is_kept
test_lost_state_re_adds_rules
test_wrong_typed_permissions_skipped
test_unreadable_project_keeps_its_record

echo ""
echo "=========================================="
echo "Test Results / テスト結果"
echo "=========================================="
echo -e "${GREEN}Passed: $TESTS_PASSED${NC}"
echo -e "${RED}Failed: $TESTS_FAILED${NC}"

if [ $TESTS_FAILED -eq 0 ]; then
    echo -e "${GREEN}All tests passed! / 全テスト成功！${NC}"
    exit 0
else
    echo -e "${RED}Some tests failed. / 一部のテストが失敗しました。${NC}"
    exit 1
fi
