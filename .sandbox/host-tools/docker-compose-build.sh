#!/bin/bash
# docker-compose-build.sh
# @timeout: 300
# Build images defined in a docker-compose file (host OS execution).
#
# Some images (e.g. a Rust build compiling from scratch) take well over the
# default 60s host-tools timeout, hence the @timeout override above.
#
# Note: @timeout only raises the host-side kill timer. How long the caller
#   waits is a separate layer. When calling this via MCP's run_host_tool, pass
#   client_timeout_seconds=300 (the same value as @timeout). If MCP_TOOL_TIMEOUT
#   limits your client to less than that, use `hostmcp client --timeout 300 ...`
#   via a backgrounded Bash call instead — see README.md and xcode-test.sh's
#   header for the two-layer explanation and a worked example.
#
# Usage:
#   docker-compose-build.sh <compose-file> [-- <extra docker compose args>]
#
# Examples:
#   docker-compose-build.sh /path/to/docker-compose.yml
#   docker-compose-build.sh ./docker-compose.yml -- --no-cache
#
# Command-line usage example (client-side --timeout must match @timeout above)
# hostmcp client --timeout 300 --url http://host.docker.internal:18080 host-tools run docker-compose-build.sh -- /path/to/docker-compose.yml
# ---
# 指定した docker-compose ファイルのイメージをホスト OS 上でビルドする汎用スクリプトです。
#
# 注: @timeout はホスト側の強制終了タイマーを延ばすだけです。呼び出し側が
#   待つ時間は、これとは別に決まります。MCP の run_host_tool で呼び出すときは、
#   client_timeout_seconds=300（@timeout と同じ値）を渡してください。
#   MCP_TOOL_TIMEOUT による上限がそれより短い場合は、Bash のバックグラウンド
#   実行で `hostmcp client --timeout 300 ...` を使ってください
#   （二層構造の詳細と実例は README.md と xcode-test.sh のヘッダーを参照）。

set -e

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

COMPOSE_FILE="$1"
shift || true

if [ -z "$COMPOSE_FILE" ]; then
    echo "Error: compose file not found: <none>" >&2
    echo "Usage: docker-compose-build.sh <compose-file> [-- <extra docker compose args>]" >&2
    exit 1
fi

if [ ! -f "$COMPOSE_FILE" ] && [[ "$COMPOSE_FILE" != /* ]] && [ -n "$WORKSPACE_DIR" ] && [ -f "${WORKSPACE_DIR}/${COMPOSE_FILE}" ]; then
    COMPOSE_FILE="${WORKSPACE_DIR}/${COMPOSE_FILE}"
fi

if [ ! -f "$COMPOSE_FILE" ]; then
    echo "Error: compose file not found: ${COMPOSE_FILE}" >&2
    if [ -z "$WORKSPACE_DIR" ]; then
        echo "  (.project not found — run 'hostmcp tools sync' on the host OS, or pass a host-absolute path)" >&2
    fi
    echo "Usage: docker-compose-build.sh <compose-file> [-- <extra docker compose args>]" >&2
    exit 1
fi

echo "Building images..."
echo "  Compose file: $COMPOSE_FILE"
docker compose -f "$COMPOSE_FILE" build "$@"

echo ""
echo "Build complete. Images:"
docker compose -f "$COMPOSE_FILE" images
