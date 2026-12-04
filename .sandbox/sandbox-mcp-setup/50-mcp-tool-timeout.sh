#!/bin/bash
# @output: file  (see https://github.com/YujiSuzuki/sandbox-mcp/blob/main/README.md#setup-scripts-sandboxsandbox-mcp-setup)
# Report whether MCP_TOOL_TIMEOUT limits the AI's own MCP tool calls, so it
# doesn't have to guess how to call slow host tools.
# MCP_TOOL_TIMEOUT (milliseconds) is Claude Code's limit on a whole tool call,
# independent of anything the MCP server is configured with. When it is unset or
# 0, the limit is about 28 hours; a value below 1000 is raised to 1000. A
# `timeout` on the server's own entry in the MCP settings takes precedence.
# An invalid value that starts with digits is not ignored: Claude Code reads the
# digits as milliseconds, so "300s" becomes a 1-second limit.
# Claude Code also aborts a call that receives nothing for 300 seconds, but
# HostMCP prevents that by sending progress notifications while a host tool runs.
# ---
# AI自身のMCPツール呼び出しにMCP_TOOL_TIMEOUTによる上限があるかを報告し、時間の
# かかるホストツールの呼び方を推測させないようにする。
# MCP_TOOL_TIMEOUT（ミリ秒）は、Claude Codeがツール呼び出し全体に設ける上限で、
# MCPサーバー側の設定とは無関係。未設定か0なら約28時間になり、1000未満は1000に
# 切り上げられる。MCP設定のサーバーごとの`timeout`があれば、そちらが優先される。
# 数字で始まる不正な値は無視されない。Claude Codeが数字の部分をミリ秒として読むので、
# 「300s」は1秒の上限になる。
# Claude Codeは何も届かないまま300秒たった呼び出しも打ち切るが、HostMCPがホストツールの
# 実行中に進捗通知を送るため、こちらには当たらない。

no_limit_guidance="HostMCP sends progress notifications while a host tool runs, so Claude Code keeps waiting and slow host tools can be called directly via run_host_tool. If a tool's declared @timeout (see get_host_tool_info) exceeds HostMCP's global default, pass client_timeout_seconds equal to that @timeout; HostMCP refuses to run the tool otherwise. Exception: if the HostMCP entry in your MCP settings has its own \`timeout\`, that limits the whole call -- for a tool whose @timeout exceeds it, use \`hostmcp client --timeout <the tool's @timeout> ...\` via a backgrounded Bash call instead."

if [[ "$MCP_TOOL_TIMEOUT" =~ ^0+$ ]]; then
    echo "MCP tool-call timeout: no overall limit configured (Claude Code treats MCP_TOOL_TIMEOUT=${MCP_TOOL_TIMEOUT} as unset). ${no_limit_guidance}"
elif [[ "$MCP_TOOL_TIMEOUT" =~ ^[0-9]+$ ]]; then
    timeout_sec=$(( 10#$MCP_TOOL_TIMEOUT / 1000 ))
    if (( timeout_sec < 1 )); then timeout_sec=1; fi
    echo "MCP tool-call timeout: ${timeout_sec}s (MCP_TOOL_TIMEOUT=${MCP_TOOL_TIMEOUT}ms). This limits the whole call, and HostMCP's progress notifications do not extend it. A host tool whose declared @timeout (see get_host_tool_info) is ${timeout_sec}s or less can be called directly via run_host_tool; if that @timeout exceeds HostMCP's global default, pass client_timeout_seconds=${timeout_sec}. For a tool whose @timeout is longer than ${timeout_sec}s, use \`hostmcp client --timeout <the tool's @timeout> ...\` via a backgrounded Bash call instead; declaring a larger client_timeout_seconds does not make your client wait longer. Exception: if the HostMCP entry in your MCP settings has its own \`timeout\`, that replaces MCP_TOOL_TIMEOUT as the limit (values below 1000ms are ignored); use that value instead of ${timeout_sec}s."
elif [[ "$MCP_TOOL_TIMEOUT" =~ ^[[:space:]]*[+]?[0-9] ]]; then
    echo "MCP tool-call timeout: MCP_TOOL_TIMEOUT is set to an invalid value '${MCP_TOOL_TIMEOUT}' (expected an integer number of milliseconds). Claude Code may read only its leading digits as milliseconds ('300s' becomes 300ms, raised to the 1s minimum), so MCP tool calls may be cut off much earlier than intended. Tell the user to fix or unset it. Until then, use \`hostmcp client --timeout <the tool's @timeout> ...\` via a backgrounded Bash call for host tools that take more than a moment."
elif [[ -n "$MCP_TOOL_TIMEOUT" ]]; then
    echo "MCP tool-call timeout: MCP_TOOL_TIMEOUT is set to an invalid value '${MCP_TOOL_TIMEOUT}' (expected an integer number of milliseconds); fix or unset it. The following assumes it has no effect. ${no_limit_guidance}"
else
    echo "MCP tool-call timeout: no overall limit configured (MCP_TOOL_TIMEOUT is unset). ${no_limit_guidance}"
fi
