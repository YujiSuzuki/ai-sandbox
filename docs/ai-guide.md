# AI Assistant Reference Guide

Detailed reference information for AI assistants working in this project.
This file is referenced from [CLAUDE.md](../CLAUDE.md) — read sections on demand, not all at once.

[← Back to CLAUDE.md](../CLAUDE.md)

---

## HostMCP Setup and Troubleshooting

### Initial Setup

**Step 1: Start HostMCP on Host OS**

```bash
# On Host OS (NOT in AI Sandbox)
.sandbox/host-setup/install-hostmcp.sh   # installs hostmcp + generates config (or offers to update/reinstall it if already installed)
hostmcp serve --workspace /path/to/your-repo
```

`hostmcp` is a separate project from `ai-sandbox` (https://github.com/YujiSuzuki/hostmcp), installed independently — not a subdirectory of this repo.

If HostMCP server is restarted, SSE connections drop. Inform user to run `/mcp` → "Reconnect".

**Step 2: Configure MCP in AI Sandbox**

```bash
# Inside AI Sandbox
claude mcp add --transport sse --scope user hostmcp http://host.docker.internal:18080/sse
```

18080 is the default port; if `.sandbox/config/hostmcp.yaml`'s `server.port` was customized (or `hostmcp serve --port` was passed a different value in Step 1), use that port instead.

After adding, restart VS Code for it to connect.

**Step 3: Verify**

Check if tools like `list_containers`, `get_logs` are available.

### Troubleshooting

1. **Find the configured port**: read `server.port` from `.sandbox/config/hostmcp.yaml` (defaults to 18080 if unset)
2. **Check VS Code Ports panel**: stop forwarding that port if listed (most common cause)
3. **Verify HostMCP is running**: `curl http://localhost:<port>/health` (on host OS, using the port from step 1)
4. **Try MCP Reconnect**: `/mcp` → "Reconnect" in Claude Code
5. **Restart VS Code completely**: Cmd+Q (macOS) / Alt+F4 (Windows/Linux)

If issues persist, verify MCP configuration:

```bash
cat ~/.claude.json | jq '.mcpServers.hostmcp'
# Should show: "url": "http://host.docker.internal:<port>/sse" (using the port from step 1)
```

**"Client not initialized" error:** Even when `/mcp` shows "connected", MCP tools may fail. This is caused by VS Code extension session management timing issues. Try:
1. `/mcp` → "Reconnect" first
2. If that fails, use `hostmcp client` fallback (below)
3. Last resort: restart VS Code completely

---

## HostMCP Client Fallback

When MCP tools are unavailable, use `hostmcp client` commands via Bash:

```bash
# List containers
hostmcp client list

# Get logs
hostmcp client logs securenote-api
hostmcp client logs --tail 50 securenote-api

# Execute whitelisted command
hostmcp client exec securenote-api "npm test"

# Host tools
hostmcp client host-tools list
hostmcp client host-tools info my-tool.sh
hostmcp client host-tools run my-tool.sh arg1 arg2
# Flag-like args need a "--" separator so they aren't parsed as flags of
# this CLI command itself; for a tool whose declared @timeout exceeds
# HostMCP's server-side default, also raise --timeout to at least that many
# seconds (it doubles as this CLI's own wait budget and as the value it
# reports to the server so the run isn't refused upfront):
hostmcp client --timeout 300 host-tools run my-slow-tool.sh -- --wait 5 --scheme MyApp

# Container lifecycle (if enabled)
hostmcp client restart securenote-api
hostmcp client stop securenote-api
hostmcp client start securenote-api
hostmcp client restart securenote-api --timeout 30

# Host commands (if enabled)
hostmcp client host-exec "git status"
hostmcp client host-exec --dangerously "git pull"
```

**Custom server URL:**
```bash
hostmcp client list --url http://host.docker.internal:9090
# or
export HOSTMCP_SERVER_URL=http://host.docker.internal:9090
```

**If `hostmcp` not found:** `startup.sh` installs the `hostmcp` CLI automatically on container start (via `go install` or a prebuilt binary download from GitHub Releases), so it should already be on PATH. If it's still missing, tell the user to run `go install github.com/YujiSuzuki/hostmcp@latest` inside AI Sandbox (Go is available). Client commands connect to host via HTTP.

---

## Updating AI Sandbox

### Find the Original Repository's Remote

Don't assume `origin` is the original AI Sandbox repository: users may have pointed it at their own repository. Run `git remote -v` and compare with `TEMPLATE_REPO` in `.sandbox/config/template-source.conf`:

| Situation | `<remote>` to use below |
|---|---|
| `upstream` points to the original repository | `upstream` |
| `origin` points to the original repository | `origin` |
| Neither does (created via "Use this template") | `upstream`, after connecting the histories once — follow [updating.md](updating.md#if-you-created-from-the-github-template) Option B, with user approval |
| Not a Git repository (ZIP download) | None — follow [updating.md](updating.md#if-you-downloaded-the-zip) |

For the "neither" case, if no matching base commit is found, don't merge with `--allow-unrelated-histories` alone: every file that differs would conflict. Work out with the user which release they started from, and use that tag as the base.

### Detecting Updates

```bash
# Method 1: State file
cat .sandbox/.state/update-check
# Format: <unix_timestamp>:<version>

# Method 2: Git
git fetch <remote> main
git log HEAD..<remote>/main --oneline

# Method 3: SandboxMCP
# run_tool("update-check.go"), or:
go run .sandbox/tools/update-check.go
```

### Update Procedure

1. **Check what changed**
   ```bash
   git fetch <remote> main
   git log HEAD..<remote>/main --oneline
   git diff HEAD...<remote>/main --stat   # three dots: upstream changes only
   ```

2. **Identify affected components**
   - `.devcontainer/` or `cli_sandbox/` → Container restart required
   - `.sandbox/scripts/` → Scripts updated (may need re-run)
   - Note: SandboxMCP and HostMCP are separate projects (their own repos, own release
     cadence), not part of this repo. Their versions aren't tied to `ai-sandbox`'s.

3. **Detect conflicts** — Check if user customized:
   - `.devcontainer/docker-compose.yml`
   - `cli_sandbox/docker-compose.yml`
   - `.claude/settings.json`
   - `CLAUDE.md`

4. **Explain changes and risks** to user before applying

5. **Apply the update** — Have the user commit their own changes first (check `git status --short`)
   ```bash
   git pull --no-rebase --no-edit <remote> main
   ```
   If there are conflicts, keep the user's customizations and confirm the resolution with them.

   To update SandboxMCP or HostMCP themselves (independent of this repo's version):
   ```bash
   # SandboxMCP (inside AI Sandbox)
   .sandbox/scripts/check-sandbox-mcp-updates.py --auto-update
   # or: go install github.com/YujiSuzuki/sandbox-mcp@latest

   # HostMCP (on host OS)
   go install github.com/YujiSuzuki/hostmcp@latest
   # No Go? Re-run install-hostmcp.sh instead — it detects the existing
   # install and offers to update it via a prebuilt binary re-download.
   # Already on the latest version? It offers a "Reinstall anyway" option
   # too, useful for recovering a corrupted binary or a broken install dir.
   .sandbox/host-setup/install-hostmcp.sh
   ```

6. **Verify** — Check SandboxMCP tools, HostMCP connection

### What You CAN/CANNOT Do

- ✅ Read state files, `git fetch`, `git diff`, `git pull`; `git remote add` and `git merge` with user approval
- ✅ Rebuild SandboxMCP, build HostMCP client
- ❌ Rebuild/restart HostMCP server (host OS)
- ❌ Restart DevContainer, run Docker commands

Do not check for updates proactively unless user asks or is experiencing issues.

### Updating sandbox-mcp (the binary)

The check above is for the **AI Sandbox** repo. The `sandbox-mcp` binary itself (installed separately via `go install`) is versioned independently and has its own check:

```bash
# Detect: compares the installed `sandbox-mcp version` against the latest
# GitHub release tag for YujiSuzuki/sandbox-mcp
cat .sandbox/.state/update-check-sandbox-mcp
# Format: <unix_timestamp>:<latest_version_seen>

sandbox-mcp version   # installed version
```

`check-sandbox-mcp-updates.py` runs automatically near the start of `startup.sh`'s SandboxMCP registration step, right after detecting that `sandbox-mcp` is already installed and before the CLI registration call (`claude mcp add`) that follows. Unlike the AI Sandbox update check, it notifies on every check while the installed version is behind the latest release (not just once) since there's a real installed-version ground truth to compare against.

To update manually:
```bash
go install github.com/YujiSuzuki/sandbox-mcp@latest
```

To update automatically instead, pass `--auto-update` (or set `AUTO_UPDATE_SANDBOX_MCP=true`). This is off by default — opt in explicitly, since it changes an installed binary as a side effect:
```bash
.sandbox/scripts/check-sandbox-mcp-updates.py --auto-update
```
When an update is available, this installs it the same way `startup.sh` installs `sandbox-mcp` fresh: `go install` if Go is available, otherwise a prebuilt binary download from GitHub Releases (`install_sandbox_mcp_binary` — the script's own Python port of the same-named bash function in `_startup_common.sh`, which `startup.sh` itself still uses independently). Success is judged by the install command's own exit status, not by re-reading and comparing the installed version — a plain `go install pkg@latest` has no `-ldflags`, so the binary keeps its source default version (`dev`) and would never match a real release tag even on success.

Other flags and env vars:
- `--debug` / `DEBUG_UPDATE_CHECK=1` — print debug logging to stderr
- `CHECK_CHANNEL` — `all` (default, includes pre-releases) or `stable` (official releases only)
- `CHECK_INTERVAL_HOURS` — throttle interval between checks, default `24`; `0` checks every time
- `CHECK_UPDATES` — set to `false` to disable the check entirely, default `true`

---

## Customization Workflow

When a user wants to adapt AI Sandbox for their project, **do the work yourself**.

### Step 1: Gather project information

Use `AskUserQuestion` to collect:
1. **Project paths** — Directories in `/workspace/`
2. **Secret files** — Files with secrets (`.env`, `config/secrets.json`)
3. **Secret directories** — Directories to hide (`secrets/`, `keys/`)
4. **Container names** — Docker container names for HostMCP
5. **Allowed commands** — Commands per container (`npm test`, etc.)

### Step 2: Configure secret hiding

Edit **both** docker-compose files:
```yaml
volumes:
  - /dev/null:/workspace/my-api/.env:ro
tmpfs:
  - /workspace/my-api/secrets  # @secret
```

### Step 3: Configure HostMCP

```bash
hostmcp init --workspace /path/to/your-repo
```
Update `allowed_containers` and `exec_whitelist` in the generated `.sandbox/config/hostmcp.yaml`.

### Step 4: Update AI configuration

- `.claude/settings.json` — AI Sandbox ships none. Add deny patterns for the user's secrets to each project's own `.claude/settings.json`; they are merged into the root file at startup (see [Merge Behavior](#claudesettingsjson-merge-behavior))
- `.aiexclude` — Update secret patterns (gitignore syntax; HostMCP imports them as blocked paths)
- `CLAUDE.md` — Keep the shipped text. Put project-specific rules in each project's own `CLAUDE.md`, and workspace-wide notes in a root `PROJECT.md` (create it if missing; `CLAUDE.md` already imports it)
  - Ask user about the development workflow rules (TDD, `commit-msg.py` / `github-release.py`): keep, remove, or customize? Edit these in place, in every spot they appear: `grep -nE "commit-msg|github-release|TDD" CLAUDE.md`

### Step 5: Run validation

```bash
.sandbox/scripts/validate-secrets.py
.sandbox/scripts/compare-secret-config.py
.sandbox/scripts/check-secret-sync.py
```

### Step 6: Hand off to user

Tell them to: rebuild DevContainer, start HostMCP on host OS, verify.

### Scope

- ✅ Edit docker-compose, hostmcp.yaml, CLAUDE.md, settings files, run validation
- ❌ Rebuild DevContainer, start HostMCP, run Docker commands, add user's project files

---

## SandboxMCP Extensions

### Adding Custom Tools

Place Go files in `.sandbox/tools/`. Auto-discovered via `list_tools`, `get_tool_info`, `run_tool`.

**Header format:**
```go
// Short description (first line = description)
//
// Usage:
//   go run .sandbox/tools/my-tool.go [options] <args>
//
// Examples:
//   go run .sandbox/tools/my-tool.go "hello"
//
// --- (stops parsing, content below for human readers only)
//
// 日本語説明（任意）
package main
```

### Adding Custom Scripts

Place shell scripts in `.sandbox/scripts/`. Auto-discovered via `list_scripts`, `get_script_info`, `run_script`.

**Header format:**
```bash
#!/bin/bash
# my-script.sh
# English description
# @advertise: true    # optional — see "Header tags" below
# ---
# Japanese description (optional, not parsed)
```

Since scripts can call other languages, you can build tools in any language.

**Header tags** (all optional; parsed by `sandbox-mcp` — see the "Adding Scripts and Tools" section of
[sandbox-mcp's README.md](https://raw.githubusercontent.com/YujiSuzuki/sandbox-mcp/refs/heads/main/README.md)
for the authoritative reference; raw URL because this guide is AI-facing — human-facing docs like README.md
should link `github.com/<owner>/<repo>#<anchor>` instead):
- `@advertise: true` — the script is listed in `<system-reminder>` at the start of every conversation, so the AI knows about it without calling `list_scripts` first.
- `@hidden: true` — excludes the script from `list_scripts` (e.g. a human-facing CLI entry point not meant to be run by the AI). Default `false`. Scripts with a `_` prefix (e.g. `_common.sh`) are treated as libraries and excluded automatically, without needing this tag.
- `@env: container` — marks the script as container-only. Default `any` (runnable anywhere); `@env: any` can be written explicitly too.
- `@category: test` / `@category: utility` — overrides the filename-based category (`test-` prefix → `test`, everything else → `utility`).

### Manual Registration

`startup.sh` installs and registers `sandbox-mcp` automatically. To do it by hand:

```bash
claude mcp add sandbox-mcp sandbox-mcp   # Register
claude mcp remove sandbox-mcp            # Remove
```

### Cost Estimation Workflow

When user asks about usage cost:
1. Run `usage-report.go -json` via `run_tool`
2. Use `WebFetch` to get pricing from `https://docs.anthropic.com/en/docs/about-claude/pricing`
3. Calculate API costs and compare with Pro/Max plan pricing

---

## TDD Workflow

When fixing bugs or implementing features, follow TDD:

1. **Write test first** — Detect the bug or verify expected behavior
2. **Verify test fails** — Proves the bug exists or feature is missing
3. **Implement/Fix** — Write minimum code to make the test pass
4. **Verify test passes** — Confirms the fix/implementation works
5. **Run all tests** — Ensure no regressions (`go test ./...` or equivalent)

### When to Apply

- Bug fixes: Always write test that reproduces the bug first
- New features: Write tests for expected behavior first
- Refactoring: Ensure tests exist before changing code
- Exploratory changes: May write tests after understanding the problem

## Writing Meaningful Tests

Tests must exercise real code paths, not duplicate logic.

**Bad** (duplicates logic):
```go
func TestClientLogLevel(t *testing.T) {
    clientName := "hostmcp-go-client"
    if clientName == "hostmcp-go-client" {
        expected := "DEBUG"  // Same logic as code!
    }
}
```

**Good** (tests actual behavior):
```go
func TestClientLogLevel(t *testing.T) {
    server := NewServer(...)
    ts := httptest.NewServer(server.handler)
    // Send real request, capture logs, verify output
}
```

If unsure whether a test is meaningful, ask the user before writing.

---

## XCUITest Screenshot Automation

`xcode-simulator-screenshot.sh`'s default flow only captures an app's launch screen (no tap capability). Its `--ui-test` mode instead runs one XCUITest method that navigates to a specific screen and captures its own screenshot — this is how a screen beyond the launch screen gets captured. The host-tool script itself is app-agnostic; only the per-app UI test code below is specific to each app, the same way any UI testing (XCUITest, Espresso, Playwright, ...) inherently is. Follow this recipe so adding the capability to a new app is a small, repeatable step rather than a bespoke redesign:

1. **Add a UI test target if the app doesn't have one.** XcodeGen projects: add a `bundle.ui-testing` target (`dependencies: [{target: <App>}]`, `settings.base.TEST_TARGET_NAME: <App>`), wire it into the scheme's `build`/`test` targets, then regenerate via `xcodegen-generate.sh`. Plain Xcode projects created via the New Project wizard often already have an empty `<App>UITests` target from the "Include Tests" checkbox — check with `xcodebuild -list` before adding a new one.
2. **Add a launch-argument-gated seeding hook** at the app's entry point (e.g. `@main` App struct's `init()`), wrapped in `#if DEBUG` so it never ships in a Release build. Gate it on a `--ui-testing` launch argument. Reuse the app's own existing idiomatic fixture-construction pattern (e.g. copy from its own unit tests) rather than inventing a new one. If reaching the target screen needs data to exist (a seeded record, a completed onboarding step, a bypassed "first launch" gate, an async status check that would otherwise stall waiting on a state the test environment can never produce — e.g. network/cloud-sync availability), bypass or seed it here too; a fresh app install can hit more than one such gate before the target screen is reachable, so check each screen the flow actually passes through, not just the destination.
3. **Add `.accessibilityIdentifier("<Name>Screen")`** to each target screen's outermost view (naming: the view's type name minus `View`, plus `Screen`). Also add an identifier to any interactive element needed to *reach* that screen if its default accessibility label isn't guaranteed stable (icon-only buttons — an SF Symbol's accessibility label isn't guaranteed to match its system name).
4. **Write one XCUITest method per target screen**, each with a real `XCTAssert`/`waitForExistence` on the identifier *before* taking the screenshot (never screenshot an unconfirmed state) — this is what makes it a meaningful test per the section above, not just a screenshot with no verification. Attach via `XCTAttachment(screenshot:)` with `.lifetime = .keepAlways` (attachments are discarded on a passing test otherwise) and a descriptive `.name`. Query elements via `app.descendants(matching: .any).matching(identifier:).firstMatch` rather than `.buttons[...]`/`.otherElements[...]`, since SwiftUI doesn't guarantee which accessibility trait an element surfaces as.
5. **Invoke via the host tool**: `xcode-simulator-screenshot.sh --ui-test <Target>/<Class>/<method> --output <path>`. Validate the test itself first via `xcode-test.sh --only "<Target>/<Class>/<method>" --no-skip-ui-tests` — app-logic/navigation failures are easier to diagnose there than through the screenshot-extraction path.

---

## Writing Comments

Comments should state a durable constraint on the current code, not narrate how a change was made. That narrative belongs in the commit message or PR description, not permanent code.

This is a particularly common failure mode in AI-authored refactor comments: right after making a change, the assistant has the "why did I just do this" reasoning maximally active in context, and externalizes it directly into a comment — even though a future reader only needs to know what still holds true today, not the process that led here.

If a sentence mixes both — history plus a live constraint (e.g. a warning against re-merging two concerns) — keep the constraint and cut the narrative rather than deleting the whole comment.

The same "why did I just do this" reasoning being maximally active is just as likely to leak into the commit message itself, not only code comments — moving the narrative out of the comment doesn't automatically make it good commit-message content. A commit message should still state the rationale for the change directly (what changed, why it was needed now), not narrate the discovery process that led there. "Found and fixed X while testing Y" or "the fix learned during Z's earlier work" adds no information beyond just stating X — cut the discovery-journey framing and keep the fact.

A separate failure mode from the narrative one above: a comment or commit message that only ever states durable, present-tense facts can still be too dense to parse, because several distinct claims get merged into one run-on sentence or paragraph instead of being separated. Watch for:

- **Pre-justification embedded inline** — the claim and the defense of why it's designed this way (vs. some alternative) share one sentence, instead of being split so each can be read on its own (e.g. "requires both X and Y, since either alone would misfire on Z" crams a rule, a rejected alternative, and a counter-example into one clause).
- **Counter-examples breaking up the main claim** — a parenthetical example is inserted mid-sentence rather than after the claim is finished, forcing the reader to hold the incomplete sentence in mind while parsing the example.
- **Unstructured multi-condition prose** — two or more conditions, steps, or reasons are listed as flowing prose ("when A and B, or when C, unless D") instead of a short numbered/bulleted list, even though the code itself checks them as discrete conditions.

The fix in each case is structural, not a search for more concise wording: separate the claim from its justification (state what, then why, as separate sentences or paragraphs), pull examples out to follow the claim rather than interrupt it, and turn enumerable conditions into a list that mirrors the code's own branches.

`/ais-local-comment-review`'s Agent #4 (Whether It's Worth Having) checks for this.

---

## Host OS Test Scripts

Test scripts on the host OS (e.g., `hostmcp/scripts/`) can cause real side effects. Display before execution:

1. **Impact** — Ports, temp files, processes
2. **Risk** — Level and reasoning
3. **Recovery** — Commands to clean up

Display recovery commands in failure summary.

**Examples:**
- `hostmcp/scripts/server-log-test.sh` — `show_prerun_info()` / `print_summary()`
- `.sandbox/scripts/test-advanced-features.sh` — `confirm_section()` per section

**Verifying changes to scripts that can write to real host files**: Scripts under `host-setup/`/`host-tools/` can write to real locations on the developer's host machine (installed binaries, shell rc files, etc.) — e.g., a test-isolation bug that forgot to isolate `$HOME` could overwrite a developer's real, already-installed `hostmcp` binary with a test mock. Before running such a script (or its test suite) via `run_host_tool` against the real host, first verify it in an isolated copy inside the AI Sandbox container itself:
1. Copy the script(s) to a scratch directory, preserving the surrounding `.sandbox/` directory structure (e.g. `init-host-env.sh` runs `install-hostmcp.sh` from its own directory, and hooks source `scripts/_startup_common.sh`) — some scripts silently no-op parts of their behavior if a sourced dependency goes missing, rather than erroring.
2. Strip the container guard (the `/.dockerenv` / `/workspace`-existence check at the top) from the copy only — never from the real file.
3. Run the copy inside the container, and diff the container's own real file locations (e.g. `~/go/bin`, `~/.local/bin`) before/after to confirm nothing outside the script's own `mktemp -d` temp dirs was touched.
4. Only after that passes, run the real script via `run_host_tool` on the actual host.

### macOS bash 3.2 Compatibility

Host-side scripts (`.sandbox/host-setup/`, `.sandbox/host-tools/`) run under whatever bash the host provides. On macOS that's bash 3.2 — Apple ships this ancient GPLv2 release and never updates it, so bash 4+ features (`${var,,}`, `mapfile`, associative arrays, etc.) will fail there. Check the host OS/arch before assuming a newer feature is available: `.sandbox/.host-os` (written by `init-host-env.sh` on the host) or the "Host OS: ..." line sandbox-mcp reports at session start.

"Whatever bash the host provides" means whatever `bash` resolves to via PATH when HostMCP's own executor runs a `.sh` host-tool (`bash <path>`, not the script's shebang) — not necessarily `/bin/bash` specifically. `.sandbox/host-tools/check-bash-syntax.sh` deliberately checks against unqualified `bash` for this reason: hardcoding `/bin/bash` there would validate against a different interpreter than the one that actually runs host-tools whenever PATH doesn't resolve `bash` to `/bin/bash` (e.g. a Homebrew bash ahead of `/bin` on macOS).

A specific bash 3.2 pitfall: a bare `$var` immediately followed by a non-ASCII character (e.g. Japanese text, no space or punctuation in between) can be misparsed as part of the variable name under some locales, producing an `unbound variable` error under `set -u` even though the variable is set. Always wrap the variable in braces (`${var}`) when non-ASCII text follows it directly.

---

## Project Structure (Full)

```
/workspace/
├── .sandbox/               # Shared sandbox infrastructure
│   ├── Dockerfile          # Node.js base with limited sudo
│   ├── backups/            # Backup files from sync scripts (gitignored)
│   ├── config/             # Startup configuration
│   │   ├── startup.conf    # Verbosity settings, README URLs, backup retention
│   │   └── sync-ignore     # Patterns to exclude from sync warnings
│   ├── scripts/            # Shared scripts (run: .sandbox/scripts/help.sh)
│   │   ├── help.sh                   # Show script list with descriptions
│   │   ├── _startup_common.sh        # Common functions for startup scripts
│   │   ├── validate-secrets.py       # 🐳 Secret hiding verification
│   │   ├── compare-secret-config.py  # 🐳 DevContainer/CLI config diff check
│   │   ├── check-secret-sync.py      # 🐳 Check if Claude deny files are hidden
│   │   ├── sync-secrets.py           # 🐳 Interactive secret sync tool
│   │   ├── sync-compose-secrets.py   # 🐳 Sync between DevContainer/CLI compose
│   │   ├── merge-claude-settings.py  # Merge subproject .claude/settings.json
│   │   ├── check-undeclared-secrets.py # 🐳 Manual scan for secrets declared nowhere
│   │   ├── triage-undeclared-secrets.py # 🐳 Interactively act on that scan's findings
│   │   ├── run-all-tests.sh          # Run all test scripts
│   │   └── test-*.sh                 # Test scripts
│   ├── host-setup/            # 🖥️ Host initialization scripts (manual execution only)
│   │   ├── init-host-env.sh          # Host-side init: language/timezone, env files, host OS info, Claude Code settings
│   │   └── install-hostmcp.sh        # HostMCP install/config/update wizard
│   ├── host-tools/            # 🖥️ Host-only tool scripts
│   │   ├── mac-memory.sh             # macOS memory usage check
│   │   ├── xcode-build.sh            # Xcode build (syntax check)
│   │   ├── xcode-test.sh             # Xcode test runner
│   │   └── xcode-archive.sh          # Xcode archive (App Store submission)
│   ├── tools/               # Utility tools
│   │   ├── search-history.go         # Conversation history search
│   │   ├── usage-report.go           # Token usage report
│   │   └── update-check.go           # AI Sandbox update check
│   └── sandbox-mcp-setup/    # Startup context scripts run by SandboxMCP
│
├── .devcontainer/          # VS Code Dev Container
│   ├── docker-compose.yml  # ⚠️ Secret hiding configuration
│   └── devcontainer.json   # VS Code DevContainer settings
│
├── cli_sandbox/            # CLI environment (backup)
│   ├── claude.sh / ai_sandbox.sh
│   └── docker-compose.yml  # ⚠️ Secret hiding configuration
│
└── <your-project>/         # Your application code (add here)
```

Note: `hostmcp` (https://github.com/YujiSuzuki/hostmcp, installed on the host OS) and `sandbox-mcp` (https://github.com/YujiSuzuki/sandbox-mcp, installed inside the container) are separate projects — they are not subdirectories of this repo, even though some workspaces clone them alongside `ai-sandbox` for convenience.

**Script icons:** 🐳 = container only, 🖥️ = host OS only

---

## Two Environment Strategy

Two AI Sandbox environments exist:

1. **DevContainer** (`.devcontainer/`) — Primary, VS Code integration
2. **CLI Sandbox** (`cli_sandbox/`) — Backup, terminal-based

**Why both?** If DevContainer config breaks, user can run `./cli_sandbox/claude.sh` to get AI help fixing it.

### Environment Detection

```bash
echo $SANDBOX_ENV
```

| Value | Environment |
|-------|-------------|
| `devcontainer` | DevContainer (VS Code) |
| `cli_claude` | CLI Sandbox (Claude) |
| `cli_ai_sandbox` | CLI Sandbox (Shell) |

---

## Multiple DevContainer Instances

Use `COMPOSE_PROJECT_NAME` for isolated instances. Different names create separate volumes (home directory not shared automatically).

See [docs/reference.md](reference.md) → "Running Multiple DevContainers" for details on isolating and backing up home directories.

---

## AI Settings Files

### Secret Sync

`check-undeclared-secrets.py` (heuristic scan) only reports files that look like secrets but aren't hidden in `docker-compose.yml`; it never determines whether a finding is a real secret. To act on those findings, run `triage-undeclared-secrets.py`, which walks through them one at a time and lets the user judge each — hide it via `docker-compose.yml` if it's a real secret, or add it to `sync-ignore` if it's not — and never writes without that per-item confirmation.

`check-secret-sync.py` reads patterns from the files below. It runs only when `.claude/settings.json` exists; without it, the script exits without reading `.aiexclude` / `.geminiignore` either.
- `.claude/settings.json` — Claude Code deny rules of the form `Read(...)`
- `.aiexclude` — gitignore-syntax secret patterns (Gemini Code Assist's exclusion-file format; HostMCP also imports it as blocked paths)
- `.geminiignore` — same format (Gemini CLI's file name); not shipped with AI Sandbox; read if present

`.gitignore` is intentionally **not supported** — it contains many non-secret patterns (`node_modules/`, `dist/`, `*.log`, `.DS_Store`) that would create noise in sync checks. AI exclusion files should explicitly list only secrets, keeping the intent clear and maintenance easy. If a user asks why `.gitignore` isn't checked, explain this design decision.

### `.claude/settings.json` Merge Behavior

Only `permissions.deny` is merged, and the merge only **adds** rules: nothing already in the workspace file is removed or rewritten (including `allow`, `ask` and every other key).

| State | What happens |
|-------|--------------|
| File doesn't exist | Created from every subproject's deny rules |
| A subproject gained a deny rule since the last run | The new rule is appended to the workspace deny list |
| You removed a rule from the workspace file | Not put back (it is not new) |
| A subproject dropped a deny rule | Not removed from the workspace file |
| A subproject's file is unreadable, missing, or of an unexpected shape for a moment (e.g. switching branches) | Its earlier record is kept, so rules you removed are not re-added when it returns |
| File can't be edited safely (invalid JSON, wrong type) | Left untouched; retried once it is fixed |

Which rules were already seen is remembered per subproject in `.sandbox/.state/merge-claude-settings.json`. If that record is lost, every subproject rule counts as new again, so rules you had removed come back (more protection, never less). To start over completely, delete the workspace `.claude/settings.json`.

Source files: `<your-project>/.claude/settings.json` from each subproject directory.

---

## Security Architecture Details

### Secret Hiding (Volume Mounts)

```yaml
# In docker-compose.yml
volumes:
  - /dev/null:/workspace/your-api/.env:ro
tmpfs:
  - /workspace/your-api/secrets  # @secret
```

AI sees empty files/directories. Real containers access actual secrets.

The trailing `# @secret` tag on a `tmpfs:` entry is required — it's how `validate-secrets.py` / `check-secret-sync.py` recognize the entry as secret-hiding, since (unlike a `/dev/null` bind mount, which is unambiguous) a bare tmpfs path under `$WORKSPACE` could plausibly serve some other, non-secret purpose too.

### HostMCP Security Policy

```yaml
security:
  mode: "moderate"  # strict | moderate | permissive
  allowed_containers:
    - "securenote-*"
  exec_whitelist:
    "securenote-api":
      - "npm test"
      - "npm run lint"
```

### Sandbox Protection

- Non-root user (`node`)
- Limited sudo (only `apt`, `npm`, `pip3`)
- No Docker socket access
