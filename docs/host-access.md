# HostMCP Host Access

[日本語版はこちら](host-access.ja.md)

AI inside AI Sandbox, or in an app such as Claude Desktop, cannot operate on the host OS. HostMCP's host access lets you hand over only the operations you allow.

- **Host Tools** — run approved scripts on the host (e.g. `docker compose up`, Xcode builds)
- **Container Lifecycle** — start, stop, and restart containers
- **Host Commands** — run only whitelisted commands (e.g. `git status`, `df -h`)

[<- Back to README](../README.md)

---

## Table of Contents

- [Overview](#overview)
- [Host Tools](#host-tools)
- [Container Lifecycle](#container-lifecycle)
- [Host Commands](#host-commands)
- [MCP Tools Reference](#mcp-tools-reference)
- [CLI Commands Reference](#cli-commands-reference)
- [Security Considerations](#security-considerations)

---

## Overview

```
AI Sandbox (container)
  │
  │  MCP / HTTP
  ▼
HostMCP Server (host OS)
  ├── Container access     ← existing (logs, exec, stats, etc.)
  ├── Host Tools           ← NEW: run approved scripts on host
  ├── Container Lifecycle  ← NEW: start/stop/restart containers
  └── Host Commands        ← NEW: run whitelisted CLI commands on host
```

Host tools are enabled by default, while container lifecycle and host commands are disabled by default, both of which can be enabled in the configuration file.

---

## Host Tools

### What It Does

This feature allows AI to run scripts (`.sh`, `.go`, `.py`, etc.) placed in `.sandbox/host-tools/` through HostMCP.
Rather than running scripts placed here as is, by approving them through interactive input when starting the HostMCP server, the script will be placed on the host OS, which is inaccessible from containers, and you will be able to perform host-side operations (such as launching a demo container) through HostMCP.

This is a mechanism to prevent AI from arbitrarily modifying source code executed on the host from within a container.

### Approval Workflow

Tools proposed by AI or developers go through a two-stage process:

```
1. Place script in .sandbox/host-tools/     (staging — inside workspace)
2. Run: hostmcp tools sync                    (review & approve on host)
3. Approved copy goes to ~/.hostmcp/host-tools/<project-id>/
4. Only approved versions of AI can be run through HostMCP
```

Only the approved copy is executed. If the staging version changes, `hostmcp tools sync` detects the difference and prompts for re-approval.

> [!TIP]
> On macOS, `install-hostmcp.sh` creates a double-clickable `hostmcp-sync.command` launcher (with `--workspace` already baked in) in your project root — double-click it whenever the AI says newly staged host tools need approval, instead of retyping the command above in a terminal.

### Directory Layout

```
~/.hostmcp/host-tools/
├── _common/                    # Shared across all projects
│   └── shared-tool.sh
└── <project-id>/               # Per-project approved tools
    ├── .project                # Project metadata (workspace path, etc.)
    └── demo-build.sh           # Approved tool
```

- **`_common/`** — Tools available to all projects (enabled with `common: true`)
- **`<project-id>/`** — Derived from workspace path; isolates tools per project

### The `.project` Metadata File

`.project` is a JSON file (`{"workspace": "<absolute host path>"}`) written into each `<project-id>/` directory. It exists because approved tools run from `~/.hostmcp/host-tools/<project-id>/` on the host OS — a location outside the container's `/workspace` mount — so a tool has no built-in way to know which workspace it belongs to, especially when multiple AI Sandbox projects are approved on the same host.

- **Written by:** `hostmcp tools sync`, every time it runs (even when no tool content changed) — it's rewritten alongside the approved-directory setup, before any tool comparison happens.
- **Read by:** tools that resolve `WORKSPACE_DIR` from it (e.g. `xcode-build.sh`, `xcode-test.sh`, `xcode-archive.sh`, `xcode-install-app.sh`, `xcode-simulator-screenshot.sh`, `run-host-setup-tests.sh`) — they look for `.project` next to themselves and use its `workspace` value to auto-resolve `WORKSPACE_DIR`.
- **Also read by `docker-compose-up.sh` / `-down.sh` / `-build.sh`:** these take the compose file path as a plain (non-flag) argument. If that path isn't found as given — e.g. it's a workspace-relative path like `mainte/app/docker-compose.yml`, the only kind visible from inside the container — they retry it joined with `.project`'s `workspace` value before giving up. A host-OS absolute path always works regardless of `.project`.
- This file lives on the host OS only (`~/.hostmcp/...`); it is not visible from inside the container, since that path falls outside the `/workspace` volume mount.

### Configuration

```yaml
# hostmcp.yaml
host_access:
  host_tools:
    enabled: true
    approved_dir: "~/.hostmcp/host-tools"
    staging_dirs:
      - ".sandbox/host-tools"
    common: true
    allowed_extensions: [".sh", ".go", ".py"]
    timeout: 60  # seconds; used for tools that don't declare their own timeout
    max_tool_timeout: 1800  # seconds; ceiling for a tool's own declared timeout
```

A tool that regularly needs more time than the global `timeout` (e.g. `xcode-test.sh`, which declares `# @timeout: 600` in its own header) can declare its own timeout instead of raising the default for every tool. See the "Per-Tool Timeout Declaration" section of [HostMCP's README](https://github.com/YujiSuzuki/hostmcp#per-tool-timeout-declaration) for the exact syntax. The declared value only takes effect once approved via `hostmcp tools sync`, and is clamped to `max_tool_timeout` if it exceeds it.

### Included Tools

| Tool | Description |
|------|-------------|
| `mac-memory.sh` | macOS memory usage report |
| `run-host-setup-tests.sh` | Run `.sandbox/host-setup/test-*.sh` suites on the host OS |
| `xcode-build.sh` / `xcode-test.sh` / `xcode-archive.sh` / `xcode-install-app.sh` | Xcode build / test / archive / install to a fixed directory (macOS only) |
| `docker-compose-up.sh` / `docker-compose-down.sh` / `docker-compose-build.sh` | Generic wrappers around `docker compose up` / `down` / `build` |
| `docker-compose-config.sh` | Validate/render the merged config of one or more docker-compose files (read-only) |
| `check-gvisor.sh` | Check whether gVisor (runsc) is usable as a Docker runtime (read-only) |
| `check-xcode.sh` | Check whether Xcode is installed and usable (read-only) |
| `xcode-simulator-screenshot.sh` | Build, install, and launch an iOS app on a Simulator, then capture a screenshot |
| `xcode-simulator-app-run.sh` | Build, install, and launch an iOS app on a Simulator with launch arguments, wait for it to finish, then copy the files it wrote into the workspace (macOS only) |
| `restart-simulator.sh` | Shut down all Simulator devices and/or fully quit + reopen Simulator.app (macOS only) |
| `simulator-boot.sh` | Boot one Simulator device headlessly and wait until it is ready (macOS only) |
| `simulator-app-reset.sh` | Uninstall one app from a Simulator device and/or reset one of its privacy grants; needs a booted device (macOS only) |

> See [.sandbox/host-tools/README.md](../.sandbox/host-tools/README.md) for full usage details of each tool.

### Writing Your Own Host Tools

Place a script in `.sandbox/host-tools/` with a description header:

```bash
#!/bin/bash
# my-tool.sh
# Short description of what this tool does
#
# Usage:
#   my-tool.sh [options] <args>
#
# Examples:
#   my-tool.sh --verbose build
```

The header is parsed by HostMCP and shown to AI via `list_host_tools` and `get_host_tool_info`.

If the tool regularly needs more than the global `timeout` (60s by default), declare its own timeout instead of raising the default for every tool, by adding an `@timeout:` line to the header — see [Configuration](#configuration) above and `xcode-test.sh` for a real example:

```bash
#!/bin/bash
# my-slow-tool.sh
# @timeout: 600
# Short description of what this tool does
```

---

## Container Lifecycle

### What It Does

AI can start, stop, and restart Docker containers using the Docker API directly. This is useful when AI needs to recover a crashed container or apply configuration changes.

### How It Works

- Uses **Docker API** directly (not `docker` CLI execution)
- Requires `lifecycle: true` in security permissions
- Respects `allowed_containers` policy — AI can only manage containers it's allowed to access
- Optional timeout parameter for graceful shutdown

### Configuration

```yaml
# hostmcp.yaml
security:
  permissions:
    lifecycle: true  # default: false
```

### Usage

AI uses MCP tools (`restart_container`, `stop_container`, `start_container`) or the CLI fallback:

```bash
# From AI Sandbox
hostmcp client restart securenote-api
hostmcp client stop securenote-api --timeout 30
hostmcp client start securenote-api
```

---

## Host Commands

### What It Does

AI can execute whitelisted CLI commands on the host OS through HostMCP. This is useful for operations like checking git status, disk usage, or system info without giving AI full shell access.

### How It Works

Commands are controlled by three layers:

1. **Whitelist** — Base command + argument patterns must match
2. **Deny list** — Overrides whitelist for specific dangerous combinations
3. **Dangerous mode** — Separate command set requiring explicit `dangerously=true` flag

### Configuration

```yaml
# hostmcp.yaml
host_access:
  host_commands:
    enabled: true

    # Whitelisted commands (base command → allowed argument patterns)
    whitelist:
      "git":
        - "status"            # exact match
        - "diff *"            # prefix match: diff HEAD, diff --stat, etc.
        - "log --oneline *"   # prefix match
      "df":
        - "-h"
      "free":
        - "-m"

    # Deny list (overrides whitelist)
    # deny:
    #   "git":
    #     - "push --force *"

    # Dangerous mode (requires dangerously=true)
    dangerously:
      enabled: false
      commands:
        "git":
          - "checkout"
          - "pull"
```

### Argument Pattern Matching

| Pattern | Matches | Does Not Match |
|---------|---------|----------------|
| `"status"` | `git status` | `git status --short` |
| `"diff *"` | `git diff`, `git diff HEAD`, `git diff --stat` | — |
| `"-h"` | `df -h` | `df -h /tmp` |

### Built-in Protections

Regardless of whitelist configuration, the following are **always blocked**:

- **Pipes** (`|`) — prevents chaining commands
- **Redirects** (`>`, `<`) — prevents file manipulation
- **Path traversal** (`..`) — prevents escaping workspace
- **Blocked paths** — file arguments checked against `blocked_paths` policy

---

## MCP Tools Reference

| MCP Tool | Description | Feature |
|----------|-------------|---------|
| `list_host_tools` | List available host tools with descriptions | Host Tools |
| `get_host_tool_info` | Get detailed usage/examples for a tool | Host Tools |
| `run_host_tool` | Execute an approved host tool | Host Tools |
| `restart_container` | Restart a container (Docker API) | Lifecycle |
| `stop_container` | Stop a running container (Docker API) | Lifecycle |
| `start_container` | Start a stopped container (Docker API) | Lifecycle |
| `exec_host_command` | Execute a whitelisted host CLI command | Host Commands |

---

## CLI Commands Reference

### Host Tools Management (run on host OS)

```bash
# Review and approve tools from staging directories
hostmcp tools sync

# Show approved tools directory and project info
hostmcp tools list
```

### Host Tools Client (run from AI Sandbox)

```bash
hostmcp client host-tools list
hostmcp client host-tools info <tool-name>
hostmcp client host-tools run <tool-name> [args...]
```

### Container Lifecycle (run from AI Sandbox)

```bash
hostmcp client restart <container> [--timeout <seconds>]
hostmcp client stop <container> [--timeout <seconds>]
hostmcp client start <container>
```

### Host Commands (run from AI Sandbox)

```bash
hostmcp client host-exec "git status"
hostmcp client host-exec --dangerously "git pull"
```

---

## Security Considerations

### Host Tools

- **Approval required** — Tools must be explicitly approved before execution. The staging directory (inside workspace) is writable by AI, but the approved directory (`~/.hostmcp/host-tools/`) is not.
- **Change detection** — SHA256 hashing detects modifications. Changed tools require re-approval.
- **Timeout** — Tool execution has a configurable timeout (default: 60s) to prevent runaway scripts. A tool can declare its own longer timeout in its header (`# @timeout: <seconds>`), but that value only takes effect once approved via `hostmcp tools sync` — the approval prompt always shows any `@timeout:` declaration before asking for confirmation, so a human reviewer cannot approve one without seeing it. A declared value is also clamped to `max_tool_timeout`, which only an administrator can raise by editing `hostmcp.yaml` — a script cannot escape the ceiling just by declaring a larger number.
- **Extension whitelist** — Only `.sh`, `.go`, `.py` files can be registered as tools.

### Container Lifecycle

- **Opt-in** — Disabled by default (`lifecycle: false`).
- **Container scope** — Respects `allowed_containers` policy.
- **Docker API only** — Uses the Docker API directly, not shell execution.

### Host Commands

- **Whitelist-only** — Only explicitly listed base commands + argument patterns are allowed.
- **Deny overrides** — Deny list takes precedence over whitelist.
- **No pipes/redirects** — `|`, `>`, `<` are always blocked regardless of configuration.
- **No path traversal** — `..` is always blocked.
- **Blocked paths** — File path arguments are checked against the same `blocked_paths` policy used for container file access.
- **Dangerous mode** — Sensitive commands (e.g., `git pull`, `git checkout`) can be placed in a separate `dangerously` section, requiring the caller to explicitly pass `dangerously=true`.

### General

- **Audit logging** — All host access operations are recorded when audit logging is enabled.
- **Output masking** — Sensitive data in tool/command output is masked before returning to AI.
- **Host path masking** — Host OS paths (e.g., `/Users/username/`) are masked to prevent AI from seeing the host user's identity.
