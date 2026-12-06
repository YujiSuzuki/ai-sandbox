#!/bin/bash
# test-setup-hostmcp.sh
# Test script for setup-hostmcp.py
#
# Usage: ./test-setup-hostmcp.sh
# ---
# setup-hostmcp.py のテストスクリプト
#
# 使用方法: ./test-setup-hostmcp.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$SCRIPT_DIR/setup-hostmcp.py"
TEST_WORKSPACE=""

# Colors for output
# 出力用の色定義
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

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
    TEST_WORKSPACE=$(mktemp -d)
}

# Cleanup test environment
# テスト環境のクリーンアップ
cleanup() {
    if [ -n "$TEST_WORKSPACE" ] && [ -d "$TEST_WORKSPACE" ]; then
        rm -rf "$TEST_WORKSPACE"
    fi
    TEST_WORKSPACE=""
}

# Trap to ensure cleanup runs
# クリーンアップが必ず実行されるようトラップ設定
trap cleanup EXIT

# ─── Tests / テスト ────────────────────────────────────────────────────

# Test 1: --help exits 0 and shows expected options (smoke test)
# テスト1: --help が exit 0 で終了し、期待するオプションを表示するか（スモークテスト）
test_script_runs_and_shows_help() {
    echo ""
    echo "=== Test: Script runs and --help shows expected options ==="

    if [ ! -f "$SCRIPT" ] || [ ! -x "$SCRIPT" ]; then
        fail "Script not found or not executable: $SCRIPT"
        return
    fi

    local exit_code=0
    local output
    output=$("$SCRIPT" --help 2>&1) || exit_code=$?

    if [ "$exit_code" -eq 0 ] && \
       echo "$output" | grep -q -- "--check" && \
       echo "$output" | grep -q -- "--unregister"; then
        pass "Script runs, --help exits 0 and shows expected options"
    else
        fail "--help exited $exit_code or missing expected options"
    fi
}

# Test 2: --help shows usage
# テスト2: --help がヘルプを表示するか
test_help() {
    echo ""
    echo "=== Test: --help shows usage ==="

    local output
    output=$("$SCRIPT" --help 2>&1)

    if echo "$output" | grep -q -- "--check" && \
       echo "$output" | grep -q -- "--status" && \
       echo "$output" | grep -q -- "--unregister"; then
        pass "--help shows all options"
    else
        fail "--help output is missing expected options"
    fi
}

# Test 3: --check returns 1 when not registered
# テスト3: 未登録時に --check が exit 1 を返すか
test_check_not_registered() {
    echo ""
    echo "=== Test: --check returns 1 when not registered ==="

    setup

    # Empty workspace with no .mcp.json and no Claude config
    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" "$SCRIPT" --check 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 1 ]; then
        pass "--check returns 1 when not registered"
    else
        fail "--check returned $exit_code, expected 1"
    fi

    cleanup
}

# Test 4: --check returns 2 when registered but server offline
# テスト4: 登録済だがサーバーオフライン時に --check が exit 2 を返すか
test_check_registered_but_offline() {
    echo ""
    echo "=== Test: --check returns 2 when registered but offline ==="

    setup

    # Create .mcp.json with hostmcp entry
    cat > "$TEST_WORKSPACE/.mcp.json" << 'EOF'
{
  "mcpServers": {
    "hostmcp": {
      "type": "sse",
      "url": "http://host.docker.internal:18080/sse"
    }
  }
}
EOF

    local exit_code=0
    # Use a URL that won't connect (localhost:1 should refuse)
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" \
        "$SCRIPT" --check --url "http://localhost:1/sse" 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 2 ]; then
        pass "--check returns 2 when registered but offline"
    else
        fail "--check returned $exit_code, expected 2"
    fi

    cleanup
}

# Test 4b: --check returns 1 (not registered) when the hostmcp entry's value
# is JSON null -- matches jq -e's treatment of a null result as failure;
# merely finding the key present is not enough.
# テスト4b: hostmcpエントリの値がJSON nullの場合、--check が1（未登録）を
# 返すか -- jq -e がnullを失敗として扱う挙動に合わせる。キーが存在する
# だけでは登録済みと判定してはいけない。
test_check_null_entry_treated_as_not_registered() {
    echo ""
    echo "=== Test: --check treats a null hostmcp entry as not registered ==="

    setup

    cat > "$TEST_WORKSPACE/.mcp.json" << 'EOF'
{
  "mcpServers": {
    "hostmcp": null
  }
}
EOF

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" \
        "$SCRIPT" --check --url "http://localhost:1/sse" 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 1 ]; then
        pass "--check returns 1 when the hostmcp entry's value is null"
    else
        fail "--check returned $exit_code, expected 1 (null entry should not count as registered)"
    fi

    cleanup
}

# Test 5: Default mode creates .mcp.json via fallback when claude CLI not in PATH
# テスト5: claude CLI 不在時にフォールバックで .mcp.json を作成するか
test_register_fallback_creates_mcp_json() {
    echo ""
    echo "=== Test: Fallback creates .mcp.json when claude not in PATH ==="

    setup

    # Create .mcp.json.example as template
    cat > "$TEST_WORKSPACE/.mcp.json.example" << 'EOF'
{
  "mcpServers": {
    "hostmcp": {
      "type": "sse",
      "url": "http://host.docker.internal:18080/sse"
    }
  }
}
EOF

    # Run with PATH that excludes claude to force fallback
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" 2>/dev/null || true

    if [ -f "$TEST_WORKSPACE/.mcp.json" ] && \
       jq -e '.mcpServers.hostmcp' "$TEST_WORKSPACE/.mcp.json" >/dev/null 2>&1; then
        pass "Fallback creates .mcp.json with hostmcp entry"
    else
        fail "Fallback did not create .mcp.json with hostmcp entry"
    fi

    cleanup
}

# Test 6: Fallback preserves existing entries in .mcp.json
# テスト6: フォールバックで既存エントリが保持されるか
test_register_preserves_existing_entries() {
    echo ""
    echo "=== Test: Registration preserves existing .mcp.json entries ==="

    setup

    # Create .mcp.json with an existing entry
    cat > "$TEST_WORKSPACE/.mcp.json" << 'EOF'
{
  "mcpServers": {
    "sandbox-mcp": {
      "type": "stdio",
      "command": "/workspace/.sandbox/sandbox-mcp/sandbox-mcp"
    }
  }
}
EOF

    # Run with PATH that excludes claude
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" 2>/dev/null || true

    if jq -e '.mcpServers.hostmcp' "$TEST_WORKSPACE/.mcp.json" >/dev/null 2>&1 && \
       jq -e '.mcpServers["sandbox-mcp"]' "$TEST_WORKSPACE/.mcp.json" >/dev/null 2>&1; then
        pass "Registration preserves existing entries"
    else
        fail "Registration did not preserve existing entries"
    fi

    cleanup
}

# Test 7: --unregister removes hostmcp from .mcp.json
# テスト7: --unregister が .mcp.json から hostmcp を削除するか
test_unregister_removes_hostmcp() {
    echo ""
    echo "=== Test: --unregister removes hostmcp from .mcp.json ==="

    setup

    # Create .mcp.json with both hostmcp and sandbox-mcp
    cat > "$TEST_WORKSPACE/.mcp.json" << 'EOF'
{
  "mcpServers": {
    "hostmcp": {
      "type": "sse",
      "url": "http://host.docker.internal:18080/sse"
    },
    "sandbox-mcp": {
      "type": "stdio",
      "command": "/workspace/.sandbox/sandbox-mcp/sandbox-mcp"
    }
  }
}
EOF

    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" --unregister 2>/dev/null || true

    if ! jq -e '.mcpServers.hostmcp' "$TEST_WORKSPACE/.mcp.json" >/dev/null 2>&1 && \
       jq -e '.mcpServers["sandbox-mcp"]' "$TEST_WORKSPACE/.mcp.json" >/dev/null 2>&1; then
        pass "--unregister removes only hostmcp, preserves others"
    else
        fail "--unregister did not correctly remove only hostmcp"
    fi

    cleanup
}

# Test 8: --url applies custom URL
# テスト8: --url でカスタム URL が適用されるか
test_custom_url() {
    echo ""
    echo "=== Test: --url applies custom URL ==="

    setup

    local custom_url="http://custom-host:9999/sse"

    # Need .mcp.json.example so can_register_claude returns true without CLI
    cat > "$TEST_WORKSPACE/.mcp.json.example" << 'EOF'
{
  "mcpServers": {}
}
EOF

    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" --url "$custom_url" 2>/dev/null || true

    if [ -f "$TEST_WORKSPACE/.mcp.json" ]; then
        local url_in_file
        url_in_file=$(jq -r '.mcpServers.hostmcp.url' "$TEST_WORKSPACE/.mcp.json" 2>/dev/null)
        if [ "$url_in_file" = "$custom_url" ]; then
            pass "Custom URL is applied correctly"
        else
            fail "URL in .mcp.json is '$url_in_file', expected '$custom_url'"
        fi
    else
        fail ".mcp.json was not created"
    fi

    cleanup
}

# Test 8b: server.port from hostmcp.yaml is detected and used as the default URL
# テスト8b: hostmcp.yaml の server.port が検出され、デフォルトURLに使われるか
test_port_detected_from_config() {
    echo ""
    echo "=== Test: server.port detected from hostmcp.yaml ==="

    setup

    mkdir -p "$TEST_WORKSPACE/.sandbox/config"
    cat > "$TEST_WORKSPACE/.sandbox/config/hostmcp.yaml" << 'EOF'
server:
  port: 8180
  host: "127.0.0.1"
EOF

    # Need .mcp.json.example so can_register_claude returns true without CLI
    cat > "$TEST_WORKSPACE/.mcp.json.example" << 'EOF'
{
  "mcpServers": {}
}
EOF

    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" 2>/dev/null || true

    if [ -f "$TEST_WORKSPACE/.mcp.json" ]; then
        local url_in_file
        url_in_file=$(jq -r '.mcpServers.hostmcp.url' "$TEST_WORKSPACE/.mcp.json" 2>/dev/null)
        if [ "$url_in_file" = "http://host.docker.internal:8180/sse" ]; then
            pass "Port from hostmcp.yaml is detected and used in the default URL"
        else
            fail "URL in .mcp.json is '$url_in_file', expected 'http://host.docker.internal:8180/sse'"
        fi
    else
        fail ".mcp.json was not created"
    fi

    cleanup
}

# Test 8c: --url still overrides even when hostmcp.yaml has a server.port
# テスト8c: hostmcp.yaml に server.port があっても --url が優先されるか
test_url_flag_overrides_detected_port() {
    echo ""
    echo "=== Test: --url overrides detected port ==="

    setup

    mkdir -p "$TEST_WORKSPACE/.sandbox/config"
    cat > "$TEST_WORKSPACE/.sandbox/config/hostmcp.yaml" << 'EOF'
server:
  port: 8180
EOF

    local custom_url="http://custom-host:9999/sse"

    cat > "$TEST_WORKSPACE/.mcp.json.example" << 'EOF'
{
  "mcpServers": {}
}
EOF

    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" --url "$custom_url" 2>/dev/null || true

    if [ -f "$TEST_WORKSPACE/.mcp.json" ]; then
        local url_in_file
        url_in_file=$(jq -r '.mcpServers.hostmcp.url' "$TEST_WORKSPACE/.mcp.json" 2>/dev/null)
        if [ "$url_in_file" = "$custom_url" ]; then
            pass "--url still overrides the config-detected port"
        else
            fail "URL in .mcp.json is '$url_in_file', expected '$custom_url'"
        fi
    else
        fail ".mcp.json was not created"
    fi

    cleanup
}

# Test 8d: the yq branch of detect_hostmcp_port is actually used when yq is
# on PATH, using the bare-filter form (no "eval" subcommand). Tests 8b/8c run
# with PATH="/usr/bin:/bin", which excludes /usr/local/bin (where the
# Dockerfile installs yq), so they only ever exercise the awk fallback. This
# test stubs yq with a value that differs from the real hostmcp.yaml port, so
# the result can only match if the yq branch (not awk) produced it.
# テスト8d: yqがPATH上にある場合、detect_hostmcp_portのyq分岐が実際に
# （"eval"サブコマンド無しの素のフィルタ形式で）使われるか。テスト8b/8cは
# PATH="/usr/bin:/bin"で実行されるため、yqがインストールされる/usr/local/binが
# 除外され、awkフォールバックしか検証されていなかった。このテストでは、実際の
# hostmcp.yamlのポートとは異なる値を返すyqスタブを使い、結果がその値と一致する
# ことでyq分岐（awkではなく）が使われたことを証明する。
test_yq_branch_is_used_when_available() {
    echo ""
    echo "=== Test: yq branch of detect_hostmcp_port is used when yq is available ==="

    setup

    mkdir -p "$TEST_WORKSPACE/.sandbox/config"
    cat > "$TEST_WORKSPACE/.sandbox/config/hostmcp.yaml" << 'EOF'
server:
  port: 8180
EOF

    # Stub yq: only responds to the exact bare-filter invocation
    # `yq '.server.port' "$cfg"` (no "eval" subcommand), and returns a port
    # distinct from the real config's 8180 so its use is unambiguous.
    local stub_dir="$TEST_WORKSPACE/bin"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/yq" << 'STUB'
#!/bin/bash
if [[ "$1" == ".server.port" ]]; then
    echo "9321"
    exit 0
fi
exit 1
STUB
    chmod +x "$stub_dir/yq"

    # Need .mcp.json.example so can_register_claude returns true without CLI
    cat > "$TEST_WORKSPACE/.mcp.json.example" << 'EOF'
{
  "mcpServers": {}
}
EOF

    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" 2>/dev/null || true

    if [ -f "$TEST_WORKSPACE/.mcp.json" ]; then
        local url_in_file
        url_in_file=$(jq -r '.mcpServers.hostmcp.url' "$TEST_WORKSPACE/.mcp.json" 2>/dev/null)
        if [ "$url_in_file" = "http://host.docker.internal:9321/sse" ]; then
            pass "yq branch is used (stub's port reached the URL) when yq is on PATH"
        else
            fail "URL in .mcp.json is '$url_in_file', expected 'http://host.docker.internal:9321/sse' (stub yq's port)"
        fi
    else
        fail ".mcp.json was not created"
    fi

    cleanup
}

# Test 9: --status shows tool status and connectivity
# テスト9: --status がツール状態と接続情報を表示するか
test_status_output() {
    echo ""
    echo "=== Test: --status shows tool status and connectivity ==="

    setup

    local output
    output=$(WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" "$SCRIPT" --status 2>&1) || true

    local ok=true

    # Should contain tool names
    if ! echo "$output" | grep -qi "Claude"; then
        fail "--status missing tool names"
        ok=false
    fi

    # Should contain connectivity section
    if ! echo "$output" | grep -qi "connect\|接続"; then
        fail "--status missing connectivity information"
        ok=false
    fi

    if [ "$ok" = true ]; then
        pass "--status shows tool status and connectivity"
    fi

    cleanup
}

# Test 10: No tools found exits with error
# テスト10: AI ツールもファイルもない場合に exit 1 で終了するか
test_no_tools_found() {
    echo ""
    echo "=== Test: No tools found exits with error ==="

    setup
    # No claude CLI, no .mcp.json, no .mcp.json.example

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 1 ] && [ ! -f "$TEST_WORKSPACE/.mcp.json" ]; then
        pass "No tools found exits 1 and does not create .mcp.json"
    else
        fail "Expected exit 1 and no .mcp.json, got exit $exit_code"
    fi

    cleanup
}

# Test 11: Detection finds hostmcp in ~/.claude.json user scope
# テスト11: ~/.claude.json のユーザースコープで hostmcp を検出するか
test_detect_claude_user_scope() {
    echo ""
    echo "=== Test: Detection finds hostmcp in ~/.claude.json user scope ==="

    setup

    # Create ~/.claude.json with hostmcp at user scope
    cat > "$TEST_WORKSPACE/.claude.json" << 'EOF'
{
  "mcpServers": {
    "hostmcp": {
      "type": "sse",
      "url": "http://host.docker.internal:18080/sse"
    }
  }
}
EOF

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" \
        "$SCRIPT" --check --url "http://localhost:1/sse" 2>/dev/null || exit_code=$?

    # Should be 2 (registered but offline), not 1 (not registered)
    if [ "$exit_code" -eq 2 ]; then
        pass "Detection finds hostmcp in ~/.claude.json user scope"
    else
        fail "Detection returned $exit_code, expected 2 (registered but offline)"
    fi

    cleanup
}

# Test 12: Detection finds hostmcp in ~/.claude.json project scope
# テスト12: ~/.claude.json のプロジェクトスコープで hostmcp を検出するか
test_detect_claude_project_scope() {
    echo ""
    echo "=== Test: Detection finds hostmcp in ~/.claude.json project scope ==="

    setup

    # Create ~/.claude.json with hostmcp at project scope
    # Note: project key must match WORKSPACE
    local project_key="$TEST_WORKSPACE"
    cat > "$TEST_WORKSPACE/.claude.json" << EOF
{
  "projects": {
    "$project_key": {
      "mcpServers": {
        "hostmcp": {
          "type": "sse",
          "url": "http://host.docker.internal:18080/sse"
        }
      }
    }
  }
}
EOF

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" \
        "$SCRIPT" --check --url "http://localhost:1/sse" 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 2 ]; then
        pass "Detection finds hostmcp in ~/.claude.json project scope"
    else
        fail "Detection returned $exit_code, expected 2 (registered but offline)"
    fi

    cleanup
}

# Test 13: Registration failure shows error message (not crash)
# テスト13: 登録失敗時にエラーメッセージが表示され、クラッシュしないか
test_register_failure_shows_error() {
    echo ""
    echo "=== Test: Registration failure shows error message ==="

    setup

    # Create claude stub that always fails
    local stub_dir="$TEST_WORKSPACE/bin"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/claude" << 'STUB'
#!/bin/bash
# Stub: simulate claude mcp add failure
exit 1
STUB
    chmod +x "$stub_dir/claude"

    local output
    local exit_code=0
    output=$(WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" 2>&1) || exit_code=$?

    # Should not crash (exit 0 is ok, script continues after failed registration)
    # Output should contain error message, not success message
    if echo "$output" | grep -qi "failed\|失敗"; then
        pass "Registration failure shows error message"
    else
        fail "Registration failure did not show error message (exit=$exit_code)"
    fi

    cleanup
}

# Test 13b: Malformed .mcp.json (JSON array, not an object) does not crash
# the script -- it should be treated as a registration failure, same as
# invalid JSON, not propagate an unhandled exception.
# テスト13b: .mcp.json がJSONオブジェクトでない場合（配列など）にクラッシュ
# せず、不正なJSONと同様に登録失敗として扱われるか
test_malformed_mcp_json_root_does_not_crash() {
    echo ""
    echo "=== Test: Malformed .mcp.json (array root) does not crash ==="

    setup

    # A valid JSON array is not a valid mcpServers root -- register_claude's
    # fallback path must treat this as failure, not crash with AttributeError.
    echo '[]' > "$TEST_WORKSPACE/.mcp.json"

    local output
    local exit_code=0
    output=$(WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="/usr/bin:/bin" \
        "$SCRIPT" 2>&1) || exit_code=$?

    if echo "$output" | grep -qi "traceback\|attributeerror"; then
        fail "Script crashed with an unhandled Python exception: $output"
    elif echo "$output" | grep -qi "failed\|失敗"; then
        pass "Malformed .mcp.json root is treated as a graceful registration failure"
    else
        fail "Expected a graceful failure message, got: $output"
    fi

    cleanup
}

# ─── Claude Code only: Gemini config is ignored / Claude Code のみ: Gemini の設定は無視する ───
#
# setup-hostmcp.py registers HostMCP with Claude Code only. These tests put a
# gemini stub on PATH and a .gemini/settings.json in the workspace, and check
# that neither is read, written, or invoked. setup() creates neither, so each
# test creates its own .gemini directory and stub. The stub must be
# executable -- otherwise it would not be found on PATH and the "not called"
# checks would pass vacuously. PATH excludes /usr/local/bin, where the real
# claude and gemini CLIs live.
# setup-hostmcp.py は HostMCP を Claude Code にだけ登録する。以下のテストは、
# PATH に gemini スタブを、ワークスペースに .gemini/settings.json を置き、
# どちらも読み書き・呼び出しされないことを確かめる。setup() はどちらも作らない
# ので、.gemini ディレクトリとスタブは各テストが自分で作る。スタブには実行権限が
# 必要で、ないと PATH で見つからず「呼ばれない」確認が無条件に通ってしまう。
# PATH には、本物の claude / gemini CLI がある /usr/local/bin を含めない。

# Create a gemini stub that records each invocation in $TEST_WORKSPACE/gemini-called
# 呼ばれるたびに $TEST_WORKSPACE/gemini-called に記録する gemini スタブを作る
create_recording_gemini_stub() {
    local stub_dir="$1"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/gemini" << STUB
#!/bin/bash
echo "\$*" >> "$TEST_WORKSPACE/gemini-called"
exit 0
STUB
    chmod +x "$stub_dir/gemini"
}

# Write a .gemini/settings.json that already has a hostmcp entry
# hostmcp のエントリを持つ .gemini/settings.json を書く
write_gemini_settings_with_hostmcp() {
    mkdir -p "$TEST_WORKSPACE/.gemini"
    cat > "$TEST_WORKSPACE/.gemini/settings.json" << 'EOF'
{
  "mcpServers": {
    "hostmcp": {
      "url": "http://host.docker.internal:18080/sse",
      "type": "sse"
    }
  }
}
EOF
}

# Test 14: --check ignores a hostmcp entry in .gemini/settings.json
# テスト14: --check は .gemini/settings.json の hostmcp を登録とみなさない
test_check_ignores_gemini_settings() {
    echo ""
    echo "=== Test: --check ignores hostmcp in .gemini/settings.json ==="

    setup
    local stub_dir="$TEST_WORKSPACE/bin"
    create_recording_gemini_stub "$stub_dir"
    write_gemini_settings_with_hostmcp

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" --check --url "http://localhost:1/sse" 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 1 ]; then
        pass "--check returns 1 when only .gemini/settings.json has hostmcp"
    else
        fail "--check returned $exit_code, expected 1 (Gemini config must not count as registered)"
    fi

    # With .gemini/settings.json still present, a Claude registration must be
    # seen (2 = registered but offline). A crash would also exit 1, so this
    # second run is what tells "ignored Gemini" apart from "failed".
    # .gemini/settings.json を残したまま Claude 側に登録すると、2（登録済みだが
    # オフライン）が返るはず。異常終了も 1 になるので、この2回目で「Gemini を
    # 無視した」と「失敗した」を区別する。
    cat > "$TEST_WORKSPACE/.mcp.json" << 'EOF'
{"mcpServers": {"hostmcp": {"type": "sse", "url": "http://host.docker.internal:18080/sse"}}}
EOF
    exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" --check --url "http://localhost:1/sse" 2>/dev/null || exit_code=$?

    if [ "$exit_code" -eq 2 ]; then
        pass "--check still sees the Claude registration while .gemini/settings.json exists"
    else
        fail "--check returned $exit_code with .mcp.json registered, expected 2"
    fi

    cleanup
}

# Test 15: --status shows no [Gemini] line
# テスト15: --status に [Gemini] の行が出ない
test_status_has_no_gemini_line() {
    echo ""
    echo "=== Test: --status shows no [Gemini] line ==="

    setup
    local stub_dir="$TEST_WORKSPACE/bin"
    create_recording_gemini_stub "$stub_dir"
    write_gemini_settings_with_hostmcp

    local output exit_code=0
    output=$(WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" --status --url "http://localhost:1/sse" 2>&1) || exit_code=$?

    if [ "$exit_code" -eq 0 ]; then
        pass "--status exits 0 while .gemini/settings.json exists"
    else
        fail "--status exited $exit_code, expected 0: $output"
    fi

    if echo "$output" | grep -q "\[Claude\]"; then
        pass "--status output has a [Claude] line"
    else
        fail "--status output should contain a [Claude] line"
    fi

    if ! echo "$output" | grep -q "\[Gemini\]"; then
        pass "--status output has no [Gemini] line"
    else
        fail "--status output should not contain a [Gemini] line"
    fi

    cleanup
}

# Test 16: Default mode neither invokes gemini nor writes .gemini/settings.json
# テスト16: 既定モードは gemini を呼ばず、.gemini/settings.json も書き換えない
test_register_ignores_gemini() {
    echo ""
    echo "=== Test: Default mode does not register with Gemini ==="

    setup
    local stub_dir="$TEST_WORKSPACE/bin"
    create_recording_gemini_stub "$stub_dir"
    # .gemini/settings.json exists but has no hostmcp entry yet
    # .gemini/settings.json はあるが、hostmcp のエントリはまだない
    mkdir -p "$TEST_WORKSPACE/.gemini"
    echo '{"mcpServers": {}}' > "$TEST_WORKSPACE/.gemini/settings.json"
    local before
    before=$(cat "$TEST_WORKSPACE/.gemini/settings.json")
    # Claude side can register through the .mcp.json.example fallback
    # Claude 側は .mcp.json.example のフォールバックで登録できる状態にする
    echo '{"mcpServers": {}}' > "$TEST_WORKSPACE/.mcp.json.example"

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" --url "http://localhost:1/sse" >/dev/null 2>&1 || exit_code=$?

    if [ "$exit_code" -eq 0 ]; then
        pass "Default mode exits 0 while .gemini/settings.json exists"
    else
        fail "Default mode exited $exit_code, expected 0"
    fi

    if [ -f "$TEST_WORKSPACE/.mcp.json" ] && grep -q '"hostmcp"' "$TEST_WORKSPACE/.mcp.json"; then
        pass "Default mode registers hostmcp in .mcp.json"
    else
        fail "Default mode should create .mcp.json with a hostmcp entry"
    fi

    if [ ! -e "$TEST_WORKSPACE/gemini-called" ]; then
        pass "gemini CLI is not invoked in default mode"
    else
        fail "gemini CLI should not be invoked (called with: $(cat "$TEST_WORKSPACE/gemini-called"))"
    fi

    if [ "$(cat "$TEST_WORKSPACE/.gemini/settings.json")" = "$before" ]; then
        pass ".gemini/settings.json is left unchanged in default mode"
    else
        fail ".gemini/settings.json should not be modified"
    fi

    cleanup
}

# Test 17: --unregister leaves .gemini/settings.json untouched
# テスト17: --unregister は .gemini/settings.json に触れない
test_unregister_ignores_gemini() {
    echo ""
    echo "=== Test: --unregister does not touch .gemini/settings.json ==="

    setup
    local stub_dir="$TEST_WORKSPACE/bin"
    create_recording_gemini_stub "$stub_dir"
    write_gemini_settings_with_hostmcp
    local before
    before=$(cat "$TEST_WORKSPACE/.gemini/settings.json")
    # Register hostmcp on the Claude side so --unregister has work to do there
    # Claude 側にも hostmcp を登録しておき、--unregister が Claude 側で動く状態にする
    cat > "$TEST_WORKSPACE/.mcp.json" << 'EOF'
{"mcpServers": {"hostmcp": {"type": "sse", "url": "http://host.docker.internal:18080/sse"}}}
EOF

    local exit_code=0
    WORKSPACE="$TEST_WORKSPACE" HOME="$TEST_WORKSPACE" PATH="$stub_dir:/usr/bin:/bin" \
        "$SCRIPT" --unregister --url "http://localhost:1/sse" >/dev/null 2>&1 || exit_code=$?

    if [ "$exit_code" -eq 0 ]; then
        pass "--unregister exits 0 while .gemini/settings.json exists"
    else
        fail "--unregister exited $exit_code, expected 0"
    fi

    if ! grep -q '"hostmcp"' "$TEST_WORKSPACE/.mcp.json"; then
        pass "--unregister removes hostmcp from .mcp.json"
    else
        fail "--unregister should remove hostmcp from .mcp.json"
    fi

    if [ "$(cat "$TEST_WORKSPACE/.gemini/settings.json")" = "$before" ]; then
        pass ".gemini/settings.json is left unchanged by --unregister"
    else
        fail ".gemini/settings.json should not be modified by --unregister"
    fi

    if [ ! -e "$TEST_WORKSPACE/gemini-called" ]; then
        pass "gemini CLI is not invoked by --unregister"
    else
        fail "gemini CLI should not be invoked by --unregister"
    fi

    cleanup
}

# ─── Run all tests / 全テスト実行 ─────────────────────────────

main() {
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  setup-hostmcp.py Test Suite"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    test_script_runs_and_shows_help
    test_help
    test_check_not_registered
    test_check_registered_but_offline
    test_check_null_entry_treated_as_not_registered
    test_register_fallback_creates_mcp_json
    test_register_preserves_existing_entries
    test_unregister_removes_hostmcp
    test_custom_url
    test_port_detected_from_config
    test_url_flag_overrides_detected_port
    test_yq_branch_is_used_when_available
    test_status_output
    test_no_tools_found
    test_detect_claude_user_scope
    test_detect_claude_project_scope
    test_register_failure_shows_error
    test_malformed_mcp_json_root_does_not_crash
    test_check_ignores_gemini_settings
    test_status_has_no_gemini_line
    test_register_ignores_gemini
    test_unregister_ignores_gemini

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  Results: $TESTS_PASSED passed, $TESTS_FAILED failed"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""

    if [ "$TESTS_FAILED" -gt 0 ]; then
        exit 1
    fi
}

main "$@"
