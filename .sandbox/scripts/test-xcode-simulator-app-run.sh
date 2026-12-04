#!/bin/bash
# test-xcode-simulator-app-run.sh
# Test .sandbox/host-tools/xcode-simulator-app-run.sh with fake xcodebuild / xcrun commands,
# so no Xcode or Simulator is needed.
# .sandbox/host-tools/xcode-simulator-app-run.sh の動作テスト。偽の xcodebuild / xcrun を使うので、
# Xcode もシミュレータも不要。

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE="${WORKSPACE:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
TARGET_SCRIPT="$WORKSPACE/.sandbox/host-tools/xcode-simulator-app-run.sh"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

# Counters
TESTS_PASSED=0
TESTS_FAILED=0

# Test helpers
pass() { echo -e "${GREEN}PASS${NC}: $1"; ((TESTS_PASSED++)) || true; }
fail() { echo -e "${RED}FAIL${NC}: $1"; ((TESTS_FAILED++)) || true; }

TEST_ROOT=""
PROJECT_DIR=""
OUTPUT=""
EXIT_CODE=0

# The workspace path contains a space on purpose.
# ワークスペースのパスには、わざと空白を入れてある。
setup() {
    TEST_ROOT=$(mktemp -d)
    PROJECT_DIR="$TEST_ROOT/My Project"
    mkdir -p "$PROJECT_DIR/App.xcodeproj" "$TEST_ROOT/bin" "$TEST_ROOT/tool" \
        "$TEST_ROOT/products/App.app" "$TEST_ROOT/container"
    cp "$TARGET_SCRIPT" "$TEST_ROOT/tool/"
    printf '{"workspace":"%s"}' "$PROJECT_DIR" > "$TEST_ROOT/tool/.project"

    cat > "$TEST_ROOT/bin/xcodebuild" <<EOF
#!/bin/bash
echo "xcodebuild" >> "$TEST_ROOT/calls"
case "\$*" in
    *-showBuildSettings*)
        if [ -n "\${FAKE_SETTINGS_EXIT:-}" ]; then exit "\$FAKE_SETTINGS_EXIT"; fi
        if [ -n "\${FAKE_SETTINGS_OUTPUT:-}" ]; then echo "\$FAKE_SETTINGS_OUTPUT"; exit 0; fi
        echo '[{"target":"App","buildSettings":{"BUILT_PRODUCTS_DIR":"$TEST_ROOT/products","WRAPPER_NAME":"App.app","PRODUCT_BUNDLE_IDENTIFIER":"com.example.App"}}]'
        ;;
    *)
        sleep "\${FAKE_BUILD_SECONDS:-0}"
        exit "\${FAKE_BUILD_EXIT:-0}"
        ;;
esac
EOF
    # The fake app writes a log directory and the done marker as soon as it is launched.
    # 偽のアプリは、起動されるとすぐにログのディレクトリと完了の印を書く。
    cat > "$TEST_ROOT/bin/xcrun" <<EOF
#!/bin/bash
echo "\$2" >> "$TEST_ROOT/simctl-calls"
case "\$2" in
    install) exit "\${FAKE_INSTALL_EXIT:-0}" ;;
    get_app_container) echo "$TEST_ROOT/container" ;;
    launch)
        # One argument per line, after "simctl launch <device> <bundle-id>".
        # 「simctl launch <デバイス> <バンドルID>」より後の引数を、1行に1つずつ記録する。
        for arg in "\${@:5}"; do echo "[\$arg]"; done > "$TEST_ROOT/launch-args"
        if [ -n "\${FAKE_LAUNCH_EXIT:-}" ]; then exit "\$FAKE_LAUNCH_EXIT"; fi
        echo "com.example.App: \${FAKE_APP_PID:-$$}"
        mkdir -p "$TEST_ROOT/container/Documents/logs"
        echo log > "$TEST_ROOT/container/Documents/logs/a.log"
        echo ok > "$TEST_ROOT/container/Documents/done.txt"
        ;;
esac
EOF
    # cp, ls and find do their real work, then return the requested exit code.
    # cp、ls、find は本物の処理をしてから、指定された終了コードを返す。
    printf '#!/bin/bash\n/bin/cp "$@"\nexit "${FAKE_CP_EXIT:-0}"\n' > "$TEST_ROOT/bin/cp"
    printf '#!/bin/bash\n/bin/ls "$@"\nexit "${FAKE_LS_EXIT:-0}"\n' > "$TEST_ROOT/bin/ls"
    printf '#!/bin/bash\n/usr/bin/find "$@"\nexit "${FAKE_FIND_EXIT:-0}"\n' > "$TEST_ROOT/bin/find"
    chmod +x "$TEST_ROOT/bin/"*
}

teardown() {
    if [ -n "$TEST_ROOT" ]; then rm -rf "$TEST_ROOT"; fi
    TEST_ROOT=""
}
trap teardown EXIT

run_tool() {
    EXIT_CODE=0
    # timeout: a wait that never ends must fail the test instead of hanging it.
    # timeout: 待機が終わらないときに、テストを止めずに失敗させる。
    OUTPUT=$(PATH="$TEST_ROOT/bin:$PATH" timeout 30 bash "$TEST_ROOT/tool/xcode-simulator-app-run.sh" \
        --device AAAA-1111 "$@" 2>&1) || EXIT_CODE=$?
}

# ============================================================
# Test: --output without anything to copy
# ============================================================
test_output_without_collect_is_rejected() {
    echo ""
    echo "=== Testing --output without --collect / --done-file ==="
    setup
    mkdir -p "$PROJECT_DIR/docs"
    echo keep > "$PROJECT_DIR/docs/important.md"

    run_tool --output docs --wait 0

    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"--output needs --collect or --done-file"* ]]; then
        pass "Rejected with an explanation"
    else
        fail "Expected exit 1 with an explanation, got exit $EXIT_CODE: $OUTPUT"
    fi
    if [ ! -e "$TEST_ROOT/calls" ]; then
        pass "Stopped before building"
    else
        fail "Should stop before running xcodebuild"
    fi
    if [[ "$OUTPUT" != *"rm -rf"* ]]; then
        pass "Never suggests deleting the directory"
    else
        fail "Should not print rm -rf for a directory it did not fill: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: nothing to copy, no --output
# ============================================================
test_no_collect_uses_no_output_directory() {
    echo ""
    echo "=== Testing a run that copies nothing ==="
    setup

    run_tool --wait 0

    if [ "$EXIT_CODE" -eq 0 ]; then
        pass "Succeeds"
    else
        fail "Expected exit 0, got $EXIT_CODE: $OUTPUT"
    fi
    if [ ! -e "$PROJECT_DIR/tmp/xcode-simulator-app-run" ]; then
        pass "Does not create the default output directory"
    else
        fail "Should not create an output directory when nothing is copied"
    fi
    if [[ "$OUTPUT" == *"Recovery: simulator-app-reset.sh"* && "$OUTPUT" != *"rm -rf"* && "$OUTPUT" != *"copy files to"* ]]; then
        pass "Impact / Recovery do not mention copied files"
    else
        fail "Impact / Recovery should not mention copied files: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: the printed recovery command
# ============================================================
test_recovery_command_removes_only_the_copy() {
    echo ""
    echo "=== Testing the printed recovery command (workspace path with a space) ==="
    setup
    # What an unquoted path would delete instead: the part before the space.
    # 引用符がない場合に誤って消されるパス(空白より前の部分)。
    mkdir -p "$TEST_ROOT/My"

    run_tool --done-file Documents/done.txt --collect Documents/logs --output tmp/run1

    if [ "$EXIT_CODE" -eq 0 ] && [ -f "$PROJECT_DIR/tmp/run1/a.log" ] && [ -f "$PROJECT_DIR/tmp/run1/done.txt" ]; then
        pass "Files are collected"
    else
        fail "Expected collected files, got exit $EXIT_CODE: $OUTPUT"
    fi

    local command
    command=$(echo "$OUTPUT" | sed -n 's/.*\(rm -rf .*\)$/\1/p')
    (cd "$TEST_ROOT" && bash -c "$command")
    if [ -n "$command" ] && [ ! -e "$PROJECT_DIR/tmp/run1" ] && [ -d "$TEST_ROOT/My" ] && [ -d "$PROJECT_DIR/App.xcodeproj" ]; then
        pass "Running it removes the collected copy and nothing else"
    else
        fail "Recovery command removed the wrong paths: $command"
    fi
    teardown
}

# ============================================================
# Test: the printed recovery command when --output contains quotes
# ============================================================
test_recovery_command_with_quotes_in_output() {
    echo ""
    echo "=== Testing the printed recovery command (--output with quotes) ==="
    setup
    # If the quotes were not escaped, "outside" would be a separate argument of rm.
    # 「'」がエスケープされていないと、outside が rm の別の引数になる。
    mkdir -p "$TEST_ROOT/outside"

    run_tool --done-file Documents/done.txt --output "r' outside '"

    if [ "$EXIT_CODE" -eq 0 ] && [ -f "$PROJECT_DIR/r' outside '/done.txt" ]; then
        pass "Files are collected"
    else
        fail "Expected collected files, got exit $EXIT_CODE: $OUTPUT"
    fi

    local command
    command=$(echo "$OUTPUT" | sed -n 's/.*\(rm -rf .*\)$/\1/p')
    (cd "$TEST_ROOT" && bash -c "$command")
    if [ -n "$command" ] && [ ! -e "$PROJECT_DIR/r' outside '" ] && [ -d "$TEST_ROOT/outside" ]; then
        pass "Running it removes the collected copy and nothing else"
    else
        fail "Recovery command removed the wrong paths: $command"
    fi
    teardown
}

# ============================================================
# Test: a newline in --output
# ============================================================
test_newline_in_output_is_rejected() {
    echo ""
    echo "=== Testing --output with a trailing newline ==="
    setup
    mkdir -p "$PROJECT_DIR/docs"

    run_tool --done-file Documents/done.txt --output $'docs\n'

    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" != *"rm -rf"* ]] && [ ! -e "$TEST_ROOT/calls" ]; then
        pass "Rejected before building"
    else
        fail "Expected exit 1 before building, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: a non-empty --output is still rejected
# ============================================================
test_non_empty_output_is_rejected() {
    echo ""
    echo "=== Testing a non-empty --output with --collect ==="
    setup
    mkdir -p "$PROJECT_DIR/docs"
    echo keep > "$PROJECT_DIR/docs/important.md"

    run_tool --collect Documents/logs --output docs --wait 0

    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"--output is not empty"* ]] && [ -f "$PROJECT_DIR/docs/important.md" ] && [ ! -e "$TEST_ROOT/calls" ]; then
        pass "Rejected before building, and the directory is untouched"
    else
        fail "Expected exit 1 before building, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: the --collect path does not exist after the run
# ============================================================
test_missing_collect_path_is_an_error() {
    echo ""
    echo "=== Testing a --collect path that does not exist ==="

    setup
    run_tool --done-file Documents/done.txt --collect Documents/log --output tmp/run1
    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"--collect path not found"*"Documents/log"* ]]; then
        pass "Done marker found, but the missing path is an error"
    else
        fail "Expected exit 1 naming the missing path, got exit $EXIT_CODE: $OUTPUT"
    fi
    if [ -f "$PROJECT_DIR/tmp/run1/done.txt" ]; then
        pass "The done marker is still copied"
    else
        fail "The done marker should still be copied: $OUTPUT"
    fi
    teardown

    setup
    run_tool --collect Documents/log --wait 0
    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"--collect path not found"* ]]; then
        pass "Also an error without --done-file"
    else
        fail "Expected exit 1 without --done-file, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: a timeout keeps its own exit code
# ============================================================
test_timeout_exit_code_is_kept() {
    echo ""
    echo "=== Testing --collect after a timeout ==="

    setup
    run_tool --done-file Documents/never.txt --wait-timeout 0 --collect Documents/log --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [[ "$OUTPUT" == *"--collect path not found"* ]]; then
        pass "Missing path: reported, exit code stays 2"
    else
        fail "Expected exit 2 with the missing path reported, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    setup
    run_tool --done-file Documents/never.txt --wait-timeout 0 --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [ -f "$PROJECT_DIR/tmp/run1/a.log" ]; then
        pass "Existing path: collected, exit code stays 2"
    else
        fail "Expected exit 2 with collected files, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: an early exit of the app keeps its own exit code
# ============================================================
test_early_exit_code_is_kept() {
    echo ""
    echo "=== Testing --collect after the app exited early ==="
    setup
    # The PID of a process that has already ended stands in for a crashed app.
    # すでに終了したプロセスのPIDで、クラッシュしたアプリの代わりをする。
    local dead_pid
    true &
    dead_pid=$!
    wait "$dead_pid"

    FAKE_APP_PID="$dead_pid" run_tool --done-file Documents/never.txt --wait-timeout 10 --collect Documents/log --output tmp/run1

    if [ "$EXIT_CODE" -eq 3 ] && [[ "$OUTPUT" == *"--collect path not found"* ]]; then
        pass "Missing path: reported, exit code stays 3"
    else
        fail "Expected exit 3 with the missing path reported, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: the wait ends before HostMCP's @timeout
# ============================================================
test_wait_ends_before_host_timeout() {
    echo ""
    echo "=== Testing --wait-timeout longer than @timeout allows ==="

    # 62s: only about 2s are left after the 60s reserved for collecting.
    # 62秒: 回収のために残す60秒を引くと、待てるのは約2秒だけになる。
    setup
    sed -i 's/^# @timeout: .*/# @timeout: 62/' "$TEST_ROOT/tool/xcode-simulator-app-run.sh"
    run_tool --done-file Documents/never.txt --wait-timeout 900 --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [ -f "$PROJECT_DIR/tmp/run1/a.log" ] && [[ "$OUTPUT" == *"--wait-timeout reduced from 900s"* ]]; then
        pass "Stops early, says so, and still collects"
    else
        fail "Expected exit 2 with collected files, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    # The build takes the 2s that would be left.
    # 残るはずの2秒を、ビルドが使い切る。
    setup
    sed -i 's/^# @timeout: .*/# @timeout: 62/' "$TEST_ROOT/tool/xcode-simulator-app-run.sh"
    FAKE_BUILD_SECONDS=3 run_tool --done-file Documents/never.txt --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [[ "$OUTPUT" == *"to 0s"* ]]; then
        pass "Build time counts toward the limit"
    else
        fail "Expected no waiting time left after the build, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    # Less than the reserved time: do not wait at all.
    # 残しておく時間より短い: まったく待たない。
    setup
    sed -i 's/^# @timeout: .*/# @timeout: 30/' "$TEST_ROOT/tool/xcode-simulator-app-run.sh"
    run_tool --done-file Documents/never.txt --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [ -f "$PROJECT_DIR/tmp/run1/a.log" ] && [[ "$OUTPUT" == *"to 0s"* ]]; then
        pass "Never waits a negative time"
    else
        fail "Expected exit 2 with collected files, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    # HostMCP uses the first valid "@timeout:" line, ignores spaces around it, and reads 08 as 8.
    # HostMCPは最初の有効な「@timeout:」の行を使い、前後の空白を無視し、08を8と読む。
    setup
    sed -i 's/^# @timeout: .*/#  @timeout:  08 \n# @timeout: 1500/' "$TEST_ROOT/tool/xcode-simulator-app-run.sh"
    run_tool --done-file Documents/never.txt --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [ -f "$PROJECT_DIR/tmp/run1/a.log" ] && [[ "$OUTPUT" == *"to 0s"* ]]; then
        pass "Uses the first @timeout declaration, ignoring spaces and leading zeros"
    else
        fail "Expected exit 2 with collected files, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    setup
    run_tool --done-file Documents/done.txt --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 0 ] && [[ "$OUTPUT" == *"Waiting up to 900s"* && "$OUTPUT" != *"reduced"* ]]; then
        pass "The default wait is not reduced when there is enough time"
    else
        fail "The default wait should stay 900s, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: exit codes 2 and 3 are not used for other failures
# ============================================================
test_other_failures_do_not_use_2_or_3() {
    echo ""
    echo "=== Testing the exit code when a command fails with 2 or 3 ==="
    local step message code
    while IFS='|' read -r step message; do
        for code in 2 3; do
            setup
            export "FAKE_${step}_EXIT=$code"
            run_tool --done-file Documents/done.txt --output tmp/run1
            unset "FAKE_${step}_EXIT"
            if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"$message"* ]]; then
                pass "$step failing with $code: exit 1 with an explanation"
            else
                fail "$step failing with $code: expected exit 1 and '$message', got exit $EXIT_CODE: $OUTPUT"
            fi
            teardown
        done
    done <<'EOF'
BUILD|BUILD FAILED (exit code:
SETTINGS|Could not determine build product / bundle ID
INSTALL|Could not install the app
LAUNCH|Could not launch the app
EOF

    setup
    FAKE_SETTINGS_OUTPUT="not json" run_tool --done-file Documents/done.txt --output tmp/run1
    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"Could not determine build product / bundle ID"* ]]; then
        pass "Unreadable build settings: exit 1 with an explanation"
    else
        fail "Unreadable build settings: expected exit 1 with an explanation, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: a failure while collecting
# ============================================================
test_copy_failure_while_collecting() {
    echo ""
    echo "=== Testing a copy that fails while collecting ==="

    setup
    FAKE_CP_EXIT=1 run_tool --done-file Documents/done.txt --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"Could not copy"*"Documents/logs"*"Could not copy"*"Documents/done.txt"* ]]; then
        pass "Reported for both paths, exit 1"
    else
        fail "Expected exit 1 naming both paths, got exit $EXIT_CODE: $OUTPUT"
    fi
    if [ "$(tail -1 "$TEST_ROOT/simctl-calls")" = "terminate" ]; then
        pass "The app is still terminated"
    else
        fail "The app should be terminated at the end: $(cat "$TEST_ROOT/simctl-calls")"
    fi
    teardown

    setup
    FAKE_CP_EXIT=1 run_tool --done-file Documents/never.txt --wait-timeout 0 --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 2 ] && [[ "$OUTPUT" == *"Could not copy"* ]]; then
        pass "After a timeout: reported, exit code stays 2"
    else
        fail "Expected exit 2 with the copy failure reported, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    setup
    FAKE_CP_EXIT=2 run_tool --collect Documents/logs/a.log --output tmp/run1 --wait 0
    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"Could not copy"*"Documents/logs/a.log"* ]]; then
        pass "--collect naming a single file: reported, exit 1"
    else
        fail "Expected exit 1 naming the file, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    setup
    FAKE_LS_EXIT=2 run_tool --done-file Documents/done.txt --collect Documents/logs --output tmp/run1
    if [ "$EXIT_CODE" -eq 0 ]; then
        pass "A failing file listing does not change the exit code"
    else
        fail "Expected exit 0, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

# ============================================================
# Test: files left in the container by an earlier run
# ============================================================
test_earlier_files_are_not_used() {
    echo ""
    echo "=== Testing files left by an earlier run ==="
    setup
    mkdir -p "$TEST_ROOT/container/Documents/logs"
    echo old > "$TEST_ROOT/container/Documents/logs/old.log"
    echo old > "$TEST_ROOT/container/Documents/old-done.txt"

    run_tool --done-file Documents/old-done.txt --wait-timeout 0 --collect Documents/logs --output tmp/run1

    if [ "$EXIT_CODE" -eq 2 ]; then
        pass "An old done marker is not taken for this run's"
    else
        fail "Expected exit 2 because this run writes no marker, got exit $EXIT_CODE: $OUTPUT"
    fi
    if [ -f "$PROJECT_DIR/tmp/run1/a.log" ] && [ ! -e "$PROJECT_DIR/tmp/run1/old.log" ]; then
        pass "Only this run's files are collected"
    else
        fail "Expected a.log without old.log, got: $(ls "$PROJECT_DIR/tmp/run1")"
    fi
    teardown
}

# ============================================================
# Test: launch arguments
# ============================================================
test_launch_args_are_passed_unchanged() {
    echo ""
    echo "=== Testing --launch-arg ==="
    setup
    run_tool --wait 0 --launch-arg -Mode --launch-arg "two words" --launch-arg ""
    if [ "$(cat "$TEST_ROOT/launch-args")" = $'[-Mode]\n[two words]\n[]' ]; then
        pass "Each value reaches the app as one argument, in order"
    else
        fail "Unexpected launch arguments: $(cat "$TEST_ROOT/launch-args")"
    fi
    teardown
}

# ============================================================
# Test: --output through a symlink that leaves the workspace
# ============================================================
test_output_through_symlink_is_rejected() {
    echo ""
    echo "=== Testing --output through a symlink to the outside ==="
    setup
    mkdir -p "$TEST_ROOT/outside"
    ln -s "$TEST_ROOT/outside" "$PROJECT_DIR/link"

    run_tool --collect Documents/logs --output link/new --wait 0

    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"outside the allowed range"* ]] && [ ! -e "$TEST_ROOT/calls" ]; then
        pass "Rejected before building"
    else
        fail "Expected exit 1 before building, got exit $EXIT_CODE: $OUTPUT"
    fi
    if [ -z "$(ls -A "$TEST_ROOT/outside")" ]; then
        pass "Nothing is created outside the workspace"
    else
        fail "Created outside the workspace: $(ls -A "$TEST_ROOT/outside")"
    fi
    teardown
}

# ============================================================
# Test: project auto-detection when find reports an error
# ============================================================
test_project_is_found_despite_find_error() {
    echo ""
    echo "=== Testing auto-detection when find cannot read some directory ==="
    setup
    FAKE_FIND_EXIT=1 run_tool --wait 0
    if [ "$EXIT_CODE" -eq 0 ] && [[ "$OUTPUT" == *"BUILD SUCCEEDED"* ]]; then
        pass "Uses the project that was found"
    else
        fail "Expected exit 0, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown

    setup
    rmdir "$PROJECT_DIR/App.xcodeproj"
    FAKE_FIND_EXIT=1 run_tool --wait 0
    if [ "$EXIT_CODE" -eq 1 ] && [[ "$OUTPUT" == *"No .xcodeproj found"* ]]; then
        pass "Explains it when no project was found"
    else
        fail "Expected exit 1 with an explanation, got exit $EXIT_CODE: $OUTPUT"
    fi
    teardown
}

main() {
    echo "========================================"
    echo "Testing xcode-simulator-app-run.sh"
    echo "========================================"

    test_output_without_collect_is_rejected
    test_no_collect_uses_no_output_directory
    test_recovery_command_removes_only_the_copy
    test_recovery_command_with_quotes_in_output
    test_newline_in_output_is_rejected
    test_non_empty_output_is_rejected
    test_missing_collect_path_is_an_error
    test_timeout_exit_code_is_kept
    test_early_exit_code_is_kept
    test_wait_ends_before_host_timeout
    test_other_failures_do_not_use_2_or_3
    test_copy_failure_while_collecting
    test_earlier_files_are_not_used
    test_launch_args_are_passed_unchanged
    test_output_through_symlink_is_rejected
    test_project_is_found_despite_find_error

    echo ""
    echo "========================================"
    echo "Test Results"
    echo "========================================"
    echo -e "Passed: ${GREEN}${TESTS_PASSED}${NC}"
    echo -e "Failed: ${RED}${TESTS_FAILED}${NC}"
    echo ""

    if [ "$TESTS_FAILED" -gt 0 ]; then
        exit 1
    fi
}

main "$@"
