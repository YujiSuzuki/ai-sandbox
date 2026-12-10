#!/bin/bash
# test-add-nested-repos-to-git-exclude.sh
# Test script for add-nested-repos-to-git-exclude.py
#
# add-nested-repos-to-git-exclude.py のテストスクリプト
#
# Usage: ./test-add-nested-repos-to-git-exclude.sh
# 使用方法: ./test-add-nested-repos-to-git-exclude.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$SCRIPT_DIR/add-nested-repos-to-git-exclude.py"
TEST_WORKSPACE=""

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

# Setup test environment (fresh workspace per test)
# テスト環境のセットアップ（テストごとに新しいワークスペース）
setup_files_only() {
    mkdir -p "$TEST_WORKSPACE/.sandbox/scripts" "$TEST_WORKSPACE/.sandbox/config"
    cp "$SCRIPT_DIR/_python_common.py" "$TEST_WORKSPACE/.sandbox/scripts/"
    cp "$SCRIPT_DIR/../config/startup.conf" "$TEST_WORKSPACE/.sandbox/config/" 2>/dev/null || true
}

setup() {
    TEST_WORKSPACE=$(mktemp -d /tmp/.test-add-nested-XXXXXX)
    setup_files_only
    # The script writes to the outer repo's .git/info/exclude, so every test needs an outer repo.
    # スクリプトは外側リポジトリの .git/info/exclude に書くため、全テストに外側リポジトリが必要。
    git -C "$TEST_WORKSPACE" init -q
}

cleanup() {
    if [ -n "$TEST_WORKSPACE" ] && [ -d "$TEST_WORKSPACE" ]; then
        rm -rf "$TEST_WORKSPACE"
    fi
}

trap cleanup EXIT

# Make a fake nested repo ("$1" = path relative to the workspace)
# 偽のネストリポジトリを作る（$1 = ワークスペースからの相対パス）
mk_repo() {
    mkdir -p "$TEST_WORKSPACE/$1/.git"
}

# Run the script. $1 = stdin answers, remaining args = script args.
# Sets OUT (combined output) and RC (exit code). English locale unless LANG is overridden.
# スクリプトを実行する。$1 = 標準入力の回答、残りはスクリプト引数。
# OUT（出力）と RC（終了コード）を設定する。LANG を上書きしない限り英語ロケール。
run_script() {
    local answers="$1"
    shift
    RC=0
    OUT=$(printf '%b' "$answers" | LANG="${TEST_LANG:-en_US.UTF-8}" LC_ALL="${TEST_LANG:-en_US.UTF-8}" \
        SANDBOX_ENV=test WORKSPACE="$TEST_WORKSPACE" "$SCRIPT" "$@" 2>&1) || RC=$?
}

EXCLUDE_REL=".git/info/exclude"
gi() { cat "$TEST_WORKSPACE/$EXCLUDE_REL" 2>/dev/null || true; }
# Non-comment, non-blank lines of the exclude file (git init seeds it with comments only).
# exclude ファイルのコメント・空行以外の行（git init 直後はコメントのみ）。
gi_entries() { gi | grep -v '^#' | grep -v '^$' || true; }
# Item lines look like "📦 <path>/"; the title line also starts with 📦 but does not end in "/".
# 項目行は "📦 <path>/" の形。タイトル行も 📦 で始まるが "/" で終わらない。
prompt_count() { echo "$OUT" | grep -c '^📦 .*/$' || true; }

# Count offered items of any kind: repos/dirs end with "/", files are marked 📄 (the title does neither).
# 提示された項目数（種類を問わない）: リポジトリ/ディレクトリは末尾 "/"、ファイルは 📄（タイトルはどちらでもない）。
item_count() { echo "$OUT" | grep -cE '^(📦|📁) .*/$|^📄 ' || true; }

# Commit .sandbox so it counts as tracked, like the real workspace's own infrastructure; otherwise
# every --include-top-level test would also be asked about it.
# .sandbox を追跡済みにする（実ワークスペースの基盤ディレクトリと同じ扱い）。しないと
# --include-top-level の全テストで .sandbox も質問されてしまう。
track_sandbox() {
    git -C "$TEST_WORKSPACE" add .sandbox
    git -C "$TEST_WORKSPACE" -c user.name=t -c user.email=t@t commit -q -m sandbox
}

# $1 = test name; the test body runs after it.
begin() {
    echo ""
    echo "=== Test: $1 ==="
    cleanup
    setup
}

# ========================================
# Test Cases / テストケース
# ========================================

test_script_executable_and_valid() {
    begin "Script is executable and has valid syntax"
    if [ ! -f "$SCRIPT" ]; then fail "Script not found: $SCRIPT"; return; fi
    if [ ! -x "$SCRIPT" ]; then fail "Script is not executable"; return; fi
    if python3 -m py_compile "$SCRIPT" 2>/dev/null; then
        pass "Script is executable and has valid syntax"
    else
        fail "Script has syntax errors"
    fi
}

test_no_nested_repos() {
    begin "No nested repos -> nothing to do, nothing written"
    mkdir -p "$TEST_WORKSPACE/plain-dir"
    run_script ""
    if [ "$RC" -eq 0 ] && [ -z "$(gi_entries)" ] && [ ! -e "$TEST_WORKSPACE/.gitignore" ] && echo "$OUT" | grep -q "Nothing to add"; then
        pass "Reports nothing to do and writes nothing"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_yes_and_no() {
    begin "y adds '/<path>/', n leaves it out"
    mk_repo app-a
    mk_repo app-b
    run_script "y\nn\n"
    if [ "$RC" -eq 0 ] && gi | grep -qx '/app-a/' && ! gi | grep -q 'app-b' && [ ! -e "$TEST_WORKSPACE/.gitignore" ]; then
        pass "Only the accepted repo goes to .git/info/exclude (anchored); .gitignore is not created"
    else
        fail "rc=$RC gitignore=[$(gi)] out=$OUT"
    fi
}

test_default_is_no() {
    begin "Empty answer (just Enter) means No"
    mk_repo app-a
    run_script "\n"
    if [ "$RC" -eq 0 ] && [ -z "$(gi_entries)" ]; then
        pass "Enter alone does not add"
    else
        fail "rc=$RC gitignore=[$(gi)]"
    fi
}

test_invalid_input_reasks() {
    begin "Invalid answer re-asks the same item"
    mk_repo app-a
    run_script "x\nmaybe\ny\n"
    if [ "$RC" -eq 0 ] && gi | grep -qx '/app-a/' && [ "$(prompt_count)" -eq 1 ]; then
        pass "Re-asked until y/n, item shown once"
    else
        fail "rc=$RC gitignore=[$(gi)] out=$OUT"
    fi
}

test_appends_and_backs_up() {
    begin "Existing exclude file: content preserved, new line appended, backup made"
    printf '.DS_Store\n*.log' > "$TEST_WORKSPACE/$EXCLUDE_REL"   # no trailing newline on purpose
    mk_repo app-a
    run_script "y\n"
    local backups
    backups=$(ls "$TEST_WORKSPACE/.sandbox/backups" 2>/dev/null | grep -c 'exclude' || true)
    if gi | grep -qx '.DS_Store' && gi | grep -qx '\*.log' && gi | grep -qx '/app-a/' && [ "$backups" -ge 1 ]; then
        pass "Preserved, appended on its own line, backed up"
    else
        fail "gitignore=[$(gi)] backups=$backups"
    fi
}

test_already_listed_not_asked() {
    begin "Entries already in the exclude file (all spellings) are not asked again"
    printf 'a1\n/a2\na3/\n/a4/\n' > "$TEST_WORKSPACE/$EXCLUDE_REL"
    for r in a1 a2 a3 a4; do mk_repo "$r"; done
    run_script ""
    if [ "$RC" -eq 0 ] && [ "$(prompt_count)" -eq 0 ]; then
        pass "None of a1..a4 prompted"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_ignored_by_glob_in_git_repo() {
    begin "Ignored via a glob pattern (exclude file or .gitignore) -> not asked"
    printf 'apps/*\n' > "$TEST_WORKSPACE/$EXCLUDE_REL"
    mk_repo apps/web
    mk_repo other
    run_script "n\n"
    if echo "$OUT" | grep -q '📦 other' && ! echo "$OUT" | grep -q '📦 apps/web'; then
        pass "apps/web skipped via git check-ignore, other asked"
    else
        fail "out=$OUT"
    fi
}

test_parent_accepted_skips_child() {
    begin "Parent accepted -> nested child is not asked"
    mk_repo parent
    mk_repo parent/child
    run_script "y\n"
    if [ "$RC" -eq 0 ] && gi | grep -qx '/parent/' && ! gi | grep -q 'child' && [ "$(prompt_count)" -eq 1 ]; then
        pass "Child covered by the parent entry"
    else
        fail "rc=$RC gitignore=[$(gi)] out=$OUT"
    fi
}

test_parent_declined_asks_child() {
    begin "Parent declined -> nested child is still asked"
    mk_repo parent
    mk_repo parent/child
    run_script "n\ny\n"
    if [ "$RC" -eq 0 ] && gi | grep -qx '/parent/child/' && ! gi | grep -qx '/parent/' && [ "$(prompt_count)" -eq 2 ]; then
        pass "Child asked and added on its own"
    else
        fail "rc=$RC gitignore=[$(gi)] out=$OUT"
    fi
}

test_git_file_detected_and_root_git_excluded() {
    begin ".git as a file counts; the workspace's own .git is not a candidate"
    mkdir -p "$TEST_WORKSPACE/wt"
    echo "gitdir: /somewhere/else" > "$TEST_WORKSPACE/wt/.git"
    run_script "n\n"
    if [ "$(prompt_count)" -eq 1 ] && echo "$OUT" | grep -q '📦 wt'; then
        pass "wt (.git file) offered, workspace root not offered"
    else
        fail "out=$OUT"
    fi
}

test_depth_limit() {
    begin "Repos deeper than 2 levels are out of scope (same reach as the startup scan)"
    mk_repo a/b/c
    run_script ""
    if [ "$(prompt_count)" -eq 0 ]; then
        pass "a/b/c not offered"
    else
        fail "out=$OUT"
    fi
}

test_dry_run() {
    begin "--dry-run shows patterns, never prompts or writes"
    mk_repo app-a
    local before
    before=$(gi)
    run_script "" --dry-run
    if [ "$RC" -eq 0 ] && [ "$(gi)" = "$before" ] && echo "$OUT" | grep -q '/app-a/' \
        && [ ! -d "$TEST_WORKSPACE/.sandbox/backups" ]; then
        pass "Dry-run lists /app-a/ and changes nothing"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_idempotent_rerun() {
    begin "Second run after accepting finds nothing to do"
    mk_repo app-a
    run_script "y\n"
    run_script ""
    if [ "$(prompt_count)" -eq 0 ] && [ "$(gi | grep -c '/app-a/')" -eq 1 ]; then
        pass "No duplicate line, no re-prompt"
    else
        fail "gitignore=[$(gi)] out=$OUT"
    fi
}

test_eof_aborts_but_keeps_earlier_answers() {
    begin "EOF mid-way: exit 1, earlier y answers are already saved"
    mk_repo app-a
    mk_repo app-b
    run_script "y\n"
    if [ "$RC" -eq 1 ] && gi | grep -qx '/app-a/' && ! gi | grep -q 'app-b'; then
        pass "Aborted with rc=1, app-a kept"
    else
        fail "rc=$RC gitignore=[$(gi)]"
    fi
}

test_tracked_warning() {
    begin "Already tracked by the outer repo -> warn that the exclude file alone does not untrack"
    mkdir -p "$TEST_WORKSPACE/app"
    echo x > "$TEST_WORKSPACE/app/file.txt"
    git -C "$TEST_WORKSPACE" add app/file.txt
    git -C "$TEST_WORKSPACE" -c user.name=t -c user.email=t@t commit -q -m init
    mkdir -p "$TEST_WORKSPACE/app/.git"
    run_script "y\n"
    if gi | grep -qx '/app/' && echo "$OUT" | grep -q 'git rm -r --cached app'; then
        pass "Added, and the git rm --cached hint is shown (not executed)"
    else
        fail "gitignore=[$(gi)] out=$OUT"
    fi
    if git -C "$TEST_WORKSPACE" ls-files | grep -q 'app/file.txt'; then
        pass "Script did not untrack anything itself"
    else
        fail "Script modified the git index"
    fi
}

test_special_chars_escaped() {
    begin "Glob-special characters in a path are escaped"
    mk_repo 'we[ird]'
    run_script "y\n"
    if gi | grep -qxF '/we\[ird\]/'; then
        pass "Written as /we\\[ird\\]/"
    else
        fail "gitignore=[$(gi)]"
    fi
}

test_outer_not_a_git_repo() {
    begin "Workspace is not a git repo -> error, nothing written"
    rm -rf "$TEST_WORKSPACE/.git"
    mk_repo app-a
    run_script "y\n"
    if [ "$RC" -eq 1 ] && [ ! -e "$TEST_WORKSPACE/.gitignore" ] && echo "$OUT" | grep -q "not a git repository"; then
        pass "Fails clearly with rc=1 and does not fall back to .gitignore"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_workspace_inside_other_repo() {
    begin "Workspace without its own .git but inside another repo -> error, other repo untouched"
    rm -rf "$TEST_WORKSPACE/.git"
    local parent="$TEST_WORKSPACE-parent"
    git init -q "$parent"
    mkdir -p "$parent/ws"
    rm -rf "$TEST_WORKSPACE"
    TEST_WORKSPACE="$parent/ws"
    setup_files_only
    mk_repo app-a
    local before
    before=$(cat "$parent/.git/info/exclude")
    run_script "y\n"
    if [ "$RC" -eq 1 ] && [ "$(cat "$parent/.git/info/exclude")" = "$before" ]; then
        pass "Refuses instead of writing into the enclosing repo's exclude"
    else
        fail "rc=$RC out=$OUT"
    fi
    TEST_WORKSPACE="$parent"   # so the next begin()/cleanup removes it / 次の begin()/cleanup で削除されるように
}

test_outer_is_worktree_with_git_file() {
    begin "Outer workspace whose .git is a file (worktree) -> uses the real exclude path"
    local base="$TEST_WORKSPACE-base"
    git init -q "$base"
    git -C "$base" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    rm -rf "$TEST_WORKSPACE"
    git -C "$base" worktree add -q --detach "$TEST_WORKSPACE" 2>/dev/null
    setup_files_only
    mk_repo app-a
    run_script "y\n"
    if [ -f "$TEST_WORKSPACE/.git" ] && grep -qx '/app-a/' "$base/.git/info/exclude"; then
        pass "Written to the shared info/exclude resolved by git"
    else
        fail "rc=$RC out=$OUT"
    fi
    rm -rf "$base"
}

test_top_level_not_offered_by_default() {
    begin "Without --include-top-level, plain top-level files/dirs are not offered"
    echo x > "$TEST_WORKSPACE/notes.txt"
    mkdir -p "$TEST_WORKSPACE/plain" && echo x > "$TEST_WORKSPACE/plain/f"
    run_script ""
    if [ "$RC" -eq 0 ] && [ "$(item_count)" -eq 0 ]; then
        pass "Default behavior unchanged"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_top_level_files_dirs_and_repos() {
    begin "--include-top-level offers files, dirs and repos once each, with the right pattern shape"
    track_sandbox
    echo x > "$TEST_WORKSPACE/a-notes.txt"
    mkdir -p "$TEST_WORKSPACE/b-dir" && echo x > "$TEST_WORKSPACE/b-dir/f"
    mk_repo c-repo
    run_script "y\ny\nn\n" --include-top-level
    if [ "$RC" -eq 0 ] && [ "$(item_count)" -eq 3 ] && gi | grep -qx '/a-notes.txt' && ! gi | grep -qx '/a-notes.txt/' \
        && gi | grep -qx '/b-dir/' && ! gi | grep -q 'c-repo'; then
        pass "File -> /a-notes.txt, dir -> /b-dir/, repo asked once (not duplicated)"
    else
        fail "rc=$RC items=$(item_count) gitignore=[$(gi)] out=$OUT"
    fi
}

test_top_level_skips_tracked_and_ignored() {
    begin "--include-top-level skips tracked and already-ignored entries"
    track_sandbox
    echo x > "$TEST_WORKSPACE/README.md"
    git -C "$TEST_WORKSPACE" add README.md
    git -C "$TEST_WORKSPACE" -c user.name=t -c user.email=t@t commit -q -m readme
    echo x > "$TEST_WORKSPACE/skip.log"
    printf '*.log\n' >> "$TEST_WORKSPACE/$EXCLUDE_REL"
    echo x > "$TEST_WORKSPACE/z.txt"
    run_script "n\n" --include-top-level
    if [ "$RC" -eq 0 ] && [ "$(item_count)" -eq 1 ] && echo "$OUT" | grep -q '📄 z.txt'; then
        pass "Only the untracked, un-ignored z.txt is offered"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_top_level_symlink_to_dir() {
    begin "A symlink to a directory is a file to git -> no trailing slash"
    track_sandbox
    mkdir -p "$TEST_WORKSPACE/real" && echo x > "$TEST_WORKSPACE/real/f"
    ln -s real "$TEST_WORKSPACE/link"
    run_script "y\nn\n" --include-top-level
    if gi | grep -qx '/link' && ! gi | grep -qx '/link/'; then
        pass "Written as /link"
    else
        fail "gitignore=[$(gi)] out=$OUT"
    fi
}

test_top_level_parent_accepted_skips_repo_inside() {
    begin "Accepted top-level dir covers a repo inside it"
    track_sandbox
    mkdir -p "$TEST_WORKSPACE/p-dir" && echo x > "$TEST_WORKSPACE/p-dir/f"
    mk_repo p-dir/sub
    run_script "y\n" --include-top-level
    if [ "$RC" -eq 0 ] && [ "$(item_count)" -eq 1 ] && gi | grep -qx '/p-dir/' && ! gi | grep -q 'sub'; then
        pass "p-dir/sub is not asked"
    else
        fail "rc=$RC items=$(item_count) gitignore=[$(gi)] out=$OUT"
    fi
}

test_top_level_dir_holding_only_a_repo() {
    begin "A top-level dir that holds only a nested repo is offered as that repo, not as the dir"
    track_sandbox
    mk_repo only-repo/sub
    run_script "y\n" --include-top-level
    if [ "$(item_count)" -eq 1 ] && gi | grep -qx '/only-repo/sub/' && ! gi | grep -qx '/only-repo/'; then
        pass "Offered once, as /only-repo/sub/"
    else
        fail "items=$(item_count) gitignore=[$(gi)] out=$OUT"
    fi
}

test_top_level_tracked_dir_with_untracked_file() {
    begin "Untracked file inside a tracked dir is not a top-level entry"
    track_sandbox
    mkdir -p "$TEST_WORKSPACE/docs" && echo x > "$TEST_WORKSPACE/docs/a.md"
    git -C "$TEST_WORKSPACE" add docs
    git -C "$TEST_WORKSPACE" -c user.name=t -c user.email=t@t commit -q -m docs
    echo x > "$TEST_WORKSPACE/docs/new.md"
    run_script "" --include-top-level
    if [ "$RC" -eq 0 ] && [ "$(item_count)" -eq 0 ]; then
        pass "docs/new.md is not offered"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_top_level_dry_run() {
    begin "--include-top-level --dry-run lists top-level entries and writes nothing"
    track_sandbox
    echo x > "$TEST_WORKSPACE/a-notes.txt"
    local before
    before=$(gi)
    run_script "" --include-top-level --dry-run
    if [ "$RC" -eq 0 ] && [ "$(gi)" = "$before" ] && echo "$OUT" | grep -q '/a-notes.txt'; then
        pass "Listed, not written"
    else
        fail "rc=$RC out=$OUT"
    fi
}

test_japanese_messages() {
    begin "Japanese locale -> Japanese messages"
    mk_repo app-a
    TEST_LANG=ja_JP.UTF-8 run_script "n\n"
    if echo "$OUT" | grep -q 'ネスト'; then
        pass "Japanese output"
    else
        fail "out=$OUT"
    fi
}

# ========================================
# Run / 実行
# ========================================

test_script_executable_and_valid
test_no_nested_repos
test_yes_and_no
test_default_is_no
test_invalid_input_reasks
test_appends_and_backs_up
test_already_listed_not_asked
test_ignored_by_glob_in_git_repo
test_parent_accepted_skips_child
test_parent_declined_asks_child
test_git_file_detected_and_root_git_excluded
test_depth_limit
test_dry_run
test_idempotent_rerun
test_eof_aborts_but_keeps_earlier_answers
test_tracked_warning
test_special_chars_escaped
test_outer_not_a_git_repo
test_workspace_inside_other_repo
test_outer_is_worktree_with_git_file
test_top_level_not_offered_by_default
test_top_level_files_dirs_and_repos
test_top_level_skips_tracked_and_ignored
test_top_level_symlink_to_dir
test_top_level_parent_accepted_skips_repo_inside
test_top_level_dir_holding_only_a_repo
test_top_level_tracked_dir_with_untracked_file
test_top_level_dry_run
test_japanese_messages

echo ""
echo "================================"
echo "Passed: $TESTS_PASSED  Failed: $TESTS_FAILED"
[ "$TESTS_FAILED" -eq 0 ]
