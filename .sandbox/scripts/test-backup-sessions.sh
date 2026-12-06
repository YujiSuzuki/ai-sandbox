#!/bin/bash
# test-backup-sessions.sh
# Test script for backup-sessions.py
#
# backup-sessions.py のテストスクリプト
#
# Usage: ./test-backup-sessions.sh
# 使用方法: ./test-backup-sessions.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$SCRIPT_DIR/backup-sessions.py"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Test counter
TESTS_PASSED=0
TESTS_FAILED=0

# Helper functions
pass() {
    echo -e "${GREEN}PASS: $1${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
}

fail() {
    echo -e "${RED}FAIL: $1${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
}

info() {
    echo -e "${YELLOW}TEST: $1${NC}"
}

# Every test runs against a throwaway Claude config dir and workspace,
# never the real ~/.claude or the real backup.
# 全テストは使い捨ての設定ディレクトリとワークスペースで動かし、
# 本物の ~/.claude とバックアップには触れない。
TMP_ROOT=""
PROJECT=""
DEST=""

setup() {
    TMP_ROOT=$(mktemp -d)
    PROJECT="$TMP_ROOT/claude/projects/-workspace"
    DEST="$TMP_ROOT/ws/.sandbox/backups/claude-projects"
    mkdir -p "$PROJECT/s1/subagents" "$PROJECT/s1/tool-results" "$PROJECT/memory" "$TMP_ROOT/ws"
    echo '{"n":1}' > "$PROJECT/s1.jsonl"
    echo '{"n":2}' > "$PROJECT/s2.jsonl"
    echo '{"agent":1}' > "$PROJECT/s1/subagents/agent-a.jsonl"
    echo 'tool output' > "$PROJECT/s1/tool-results/r.txt"
    echo 'memory' > "$PROJECT/memory/MEMORY.md"
}

teardown() {
    rm -rf "$TMP_ROOT"
}

# Sets OUTPUT and STATUS / OUTPUT と STATUS に結果を入れる
run() {
    STATUS=0
    OUTPUT=$(CLAUDE_CONFIG_DIR="$TMP_ROOT/claude" WORKSPACE="$TMP_ROOT/ws" "$SCRIPT" "$@" 2>&1) || STATUS=$?
}

# Same as run, but the script sees 512 MiB free: more than the files to copy,
# less than the 1 GiB it must leave free.
# run と同じだが、スクリプトからは空きが 512 MiB に見える。コピーするファイルより
# 多く、残すべき 1 GiB より少ない。
run_low_disk() {
    STATUS=0
    OUTPUT=$(CLAUDE_CONFIG_DIR="$TMP_ROOT/claude" WORKSPACE="$TMP_ROOT/ws" python3 -c '
import collections, runpy, shutil, sys
shutil.disk_usage = lambda path: collections.namedtuple("usage", "total used free")(0, 0, 512 * 1024**2)
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
' "$SCRIPT" "$@" 2>&1) || STATUS=$?
}

# check <description> <command...>: passes if the command succeeds
# check <説明> <コマンド...>: コマンドが成功すれば PASS
check() {
    local desc="$1"
    shift
    if "$@"; then
        pass "$desc"
    else
        fail "$desc"
        echo "  Status: $STATUS"
        echo "  Output: $OUTPUT"
    fi
}

output_has() { echo "$OUTPUT" | grep -q -- "$1"; }
output_lacks() { ! output_has "$1"; }
missing() { [ ! -e "$1" ]; }
regular_file() { [ -f "$1" ] && [ ! -L "$1" ]; }
status_is() { [ "$STATUS" -eq "$1" ]; }

test_help() {
    info "--help shows usage"
    run --help
    check "--help exits 0" status_is 0
    check "--help prints usage" output_has "usage:"
    check "--help does not back up" missing "$DEST"
}

test_first_backup() {
    info "First run copies transcripts, subagents and tool results"
    run
    check "exits 0" status_is 0
    check "session transcript copied" cmp -s "$PROJECT/s1.jsonl" "$DEST/-workspace/s1.jsonl"
    check "subagent transcript copied" cmp -s "$PROJECT/s1/subagents/agent-a.jsonl" "$DEST/-workspace/s1/subagents/agent-a.jsonl"
    check "tool result copied" cmp -s "$PROJECT/s1/tool-results/r.txt" "$DEST/-workspace/s1/tool-results/r.txt"
    check "memory/ is excluded" missing "$DEST/-workspace/memory"
    check "reports 4 new files" output_has "New: 4"
}

test_mtime_preserved() {
    info "Modification time is preserved"
    touch -d '2026-01-02 03:04:05' "$PROJECT/s1.jsonl"
    run
    check "mtime preserved" [ "$(stat -c %Y "$PROJECT/s1.jsonl")" = "$(stat -c %Y "$DEST/-workspace/s1.jsonl")" ]
}

test_incremental() {
    info "Second run copies only what changed"
    run
    echo '{"n":3}' >> "$PROJECT/s1.jsonl"
    echo '{"n":4}' > "$PROJECT/s3.jsonl"
    run
    check "reports 1 new, 1 updated" output_has "New: 1, updated: 1, unchanged: 3"
    check "appended transcript updated" cmp -s "$PROJECT/s1.jsonl" "$DEST/-workspace/s1.jsonl"
    check "new transcript copied" cmp -s "$PROJECT/s3.jsonl" "$DEST/-workspace/s3.jsonl"
}

test_deleted_source_is_kept() {
    info "A transcript deleted from the source stays in the backup"
    run
    rm -r "$PROJECT/s1.jsonl" "$PROJECT/s1"
    run
    check "exits 0" status_is 0
    check "transcript kept" grep -q '"n":1' "$DEST/-workspace/s1.jsonl"
    check "subagent transcript kept" grep -q '"agent":1' "$DEST/-workspace/s1/subagents/agent-a.jsonl"
}

test_shrunk_transcript_not_overwritten() {
    info "A transcript smaller than its backup is not overwritten"
    echo '{"n":"long original content"}' > "$PROJECT/s1.jsonl"
    run
    : > "$PROJECT/s1.jsonl"
    run
    check "backup keeps the larger content" grep -q "long original content" "$DEST/-workspace/s1.jsonl"
    check "warns with the file name" output_has "WARNING.*s1.jsonl"
    check "tells how to accept the smaller file" output_has "delete the backup: $DEST/-workspace/s1.jsonl"
    check "exits 1" status_is 1
}

test_same_size_rewrite_is_updated() {
    info "A file rewritten with the same size but a new mtime is updated"
    run
    echo 'tool OUTPUT' > "$PROJECT/s1/tool-results/r.txt"
    touch -d '2030-01-02 03:04:05' "$PROJECT/s1/tool-results/r.txt"
    run
    check "reports 1 updated" output_has "updated: 1,"
    check "rewritten file copied" cmp -s "$PROJECT/s1/tool-results/r.txt" "$DEST/-workspace/s1/tool-results/r.txt"
}

test_shrunk_non_transcript_is_updated() {
    info "Other files may legitimately shrink and are updated"
    run
    echo 'x' > "$PROJECT/s1/tool-results/r.txt"
    run
    check "exits 0" status_is 0
    check "smaller file copied" cmp -s "$PROJECT/s1/tool-results/r.txt" "$DEST/-workspace/s1/tool-results/r.txt"
}

test_dry_run() {
    info "--dry-run writes nothing"
    run --dry-run
    check "exits 0" status_is 0
    check "reports what would be copied" output_has "New: 4"
    check "destination not created" missing "$DEST"
}

test_custom_dest() {
    info "--dest changes the destination"
    run --dest "$TMP_ROOT/other"
    check "copied to --dest" cmp -s "$PROJECT/s1.jsonl" "$TMP_ROOT/other/-workspace/s1.jsonl"
    check "default destination untouched" missing "$DEST"
}

test_dest_inside_source_rejected() {
    info "--dest inside the source is rejected"
    run --dest "$TMP_ROOT/claude/projects/backup"
    check "exits 2" status_is 2
    check "nothing created" missing "$TMP_ROOT/claude/projects/backup"
}

test_bad_arguments() {
    info "Invalid arguments are rejected"
    run --dest ""
    check "empty --dest exits 2" status_is 2
    run --bogus-flag
    check "unknown option exits 2" status_is 2
    check "nothing backed up" missing "$DEST"
}

test_missing_source() {
    info "A missing source is an error"
    rm -r "$TMP_ROOT/claude/projects"
    run
    check "exits 2" status_is 2
    check "explains the problem" output_has "not found"
}

test_unsearchable_config_dir_is_an_error() {
    info "A Claude config dir that cannot be entered stops with exit 2, not a crash"
    if [ "$(id -u)" -eq 0 ]; then
        echo "  Skipping: root can enter every folder"
        return
    fi
    chmod 000 "$TMP_ROOT/claude"
    run
    chmod 755 "$TMP_ROOT/claude"
    check "exits 2" status_is 2
    check "no traceback" output_lacks "Traceback"
    check "explains the problem" output_has "Error:.*Permission denied"
}

test_uncreatable_dest_is_an_error() {
    info "A destination that cannot be created stops with exit 2, not a crash"
    if [ "$(id -u)" -eq 0 ]; then
        echo "  Skipping: root can write every folder"
        return
    fi
    mkdir "$TMP_ROOT/readonly"
    chmod 555 "$TMP_ROOT/readonly"
    run --dest "$TMP_ROOT/readonly/backup"
    chmod 755 "$TMP_ROOT/readonly"
    check "exits 2" status_is 2
    check "no traceback" output_lacks "Traceback"
    check "explains the problem" output_has "Error:.*Permission denied"
}

test_unreadable_file_does_not_stop_others() {
    info "One failing file does not stop the rest"
    if [ "$(id -u)" -eq 0 ]; then
        echo "  Skipping: root can read every file"
        return
    fi
    chmod 000 "$PROJECT/s1.jsonl"
    run
    check "exits 1" status_is 1
    check "reports the failed file" output_has "ERROR.*s1.jsonl"
    check "other transcript still copied" cmp -s "$PROJECT/s2.jsonl" "$DEST/-workspace/s2.jsonl"
}

test_unreadable_folder_is_reported() {
    info "A folder that cannot be read is reported, not silently skipped"
    if [ "$(id -u)" -eq 0 ]; then
        echo "  Skipping: root can read every folder"
        return
    fi
    chmod 000 "$PROJECT/s1/subagents"
    run
    chmod 755 "$PROJECT/s1/subagents"
    check "exits 1" status_is 1
    check "reports the folder" output_has "ERROR.*s1/subagents"
    check "other transcript still copied" cmp -s "$PROJECT/s2.jsonl" "$DEST/-workspace/s2.jsonl"
}

test_unsearchable_folder_is_reported() {
    info "A folder that can be listed but not entered is reported, not a crash"
    if [ "$(id -u)" -eq 0 ]; then
        echo "  Skipping: root can enter every folder"
        return
    fi
    echo 'note' > "$PROJECT/s1/note.txt"
    chmod 644 "$PROJECT/s1"
    run
    chmod 755 "$PROJECT/s1"
    check "exits 1" status_is 1
    check "no traceback" output_lacks "Traceback"
    check "reports the file inside" output_has "ERROR.*s1/note.txt"
    check "reports the folder inside once" [ "$(echo "$OUTPUT" | grep -c "ERROR.*s1/subagents")" -eq 1 ]
    check "other transcript still copied" cmp -s "$PROJECT/s2.jsonl" "$DEST/-workspace/s2.jsonl"
}

test_unreadable_source_is_named() {
    info "An unreadable source folder is reported by its path"
    if [ "$(id -u)" -eq 0 ]; then
        echo "  Skipping: root can read every folder"
        return
    fi
    chmod 000 "$TMP_ROOT/claude/projects"
    run
    chmod 755 "$TMP_ROOT/claude/projects"
    check "exits 1" status_is 1
    check "names the source folder" output_has "ERROR: $TMP_ROOT/claude/projects:"
}

test_file_symlinks() {
    info "A symlink to a file is backed up as a regular file; a broken symlink is skipped"
    ln -s s2.jsonl "$PROJECT/link.jsonl"
    ln -s nowhere "$PROJECT/broken.jsonl"
    run
    check "exits 0" status_is 0
    check "reports 5 new files" output_has "New: 5"
    check "linked file copied as a regular file" regular_file "$DEST/-workspace/link.jsonl"
    check "linked content copied" cmp -s "$PROJECT/s2.jsonl" "$DEST/-workspace/link.jsonl"
    check "broken symlink not copied" missing "$DEST/-workspace/broken.jsonl"
}

test_special_file_is_skipped() {
    info "A file that is not a regular file (a named pipe) is skipped"
    mkfifo "$PROJECT/pipe"
    run
    check "exits 0" status_is 0
    check "reports 4 new files" output_has "New: 4"
    check "pipe not copied" missing "$DEST/-workspace/pipe"
}

test_folder_symlink_is_reported() {
    info "A symlink to a folder is not followed, and is reported"
    mkdir "$TMP_ROOT/elsewhere"
    echo '{"n":9}' > "$TMP_ROOT/elsewhere/in.jsonl"
    ln -s "$TMP_ROOT/elsewhere" "$PROJECT/s1/linked"
    rm -r "$PROJECT/memory"
    ln -s "$TMP_ROOT/elsewhere" "$PROJECT/memory"
    run
    check "exits 1" status_is 1
    check "reports the linked folder" output_has "ERROR.*s1/linked"
    check "tells how to back it up" output_has "replace the link with the folder"
    check "linked folder not copied" missing "$DEST/-workspace/s1/linked"
    check "memory/ as a symlink is still excluded silently" output_lacks "memory"
    check "other transcript still copied" cmp -s "$PROJECT/s2.jsonl" "$DEST/-workspace/s2.jsonl"
}

test_failed_copy_leaves_no_temp_file() {
    info "A copy that fails after the temp file is written leaves nothing behind"
    # A directory where the backup file should be makes the final rename fail.
    # バックアップのファイルがあるべき場所をフォルダにすると、最後の置き換えが失敗する。
    mkdir -p "$DEST/-workspace/s1/tool-results/r.txt"
    echo 'keep' > "$DEST/-workspace/s1/tool-results/r.txt/keep"
    run
    check "exits 1" status_is 1
    check "reports the failed file" output_has "ERROR.*r.txt"
    check "no temp file left behind" [ -z "$(find "$DEST" -name '*.tmp')" ]
    check "other transcript still copied" cmp -s "$PROJECT/s2.jsonl" "$DEST/-workspace/s2.jsonl"
}

test_low_disk_leaves_nothing() {
    info "Not enough disk space stops before anything is created"
    run_low_disk
    check "exits 2" status_is 2
    check "explains the problem" output_has "not enough disk space"
    check "backup directory not created" missing "$DEST"
    check "no parent directory created" missing "$TMP_ROOT/ws/.sandbox"
}

test_backup_dir_is_private() {
    info "The backup directory is readable by the owner only"
    run
    check "mode is 700" [ "$(stat -c %a "$DEST")" = "700" ]
}

# Run all tests
main() {
    echo "========================================"
    echo "Testing backup-sessions.py"
    echo "backup-sessions.py のテスト"
    echo "========================================"
    echo ""

    trap teardown EXIT

    local t
    for t in \
        test_help \
        test_first_backup \
        test_mtime_preserved \
        test_incremental \
        test_deleted_source_is_kept \
        test_shrunk_transcript_not_overwritten \
        test_same_size_rewrite_is_updated \
        test_shrunk_non_transcript_is_updated \
        test_dry_run \
        test_custom_dest \
        test_dest_inside_source_rejected \
        test_bad_arguments \
        test_missing_source \
        test_unsearchable_config_dir_is_an_error \
        test_uncreatable_dest_is_an_error \
        test_unreadable_file_does_not_stop_others \
        test_unreadable_folder_is_reported \
        test_unsearchable_folder_is_reported \
        test_unreadable_source_is_named \
        test_file_symlinks \
        test_special_file_is_skipped \
        test_folder_symlink_is_reported \
        test_failed_copy_leaves_no_temp_file \
        test_low_disk_leaves_nothing \
        test_backup_dir_is_private
    do
        setup
        "$t"
        teardown
    done

    echo ""
    echo "========================================"
    echo "Results / 結果"
    echo "========================================"
    echo -e "Passed / 成功: ${GREEN}${TESTS_PASSED}${NC}"
    echo -e "Failed / 失敗: ${RED}${TESTS_FAILED}${NC}"

    if [ $TESTS_FAILED -gt 0 ]; then
        exit 1
    fi
}

main "$@"
