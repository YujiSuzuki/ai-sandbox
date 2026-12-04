# Customization Guide

[日本語版はこちら](customization.ja.md)

There are three ways to get started with this project. Choose the one that fits your situation.

[← Back to README](../README.md)

---

## How to Get This Project

| Method | GitHub account | Taking in updates |
|---|---|---|
| **git clone** (recommended) | Not required | Git merges updates while keeping your changes |
| **Use this template** | Required | Histories aren't connected, so the first update needs extra setup |
| **ZIP download** | Not required | Download new ZIP, apply changes manually |

With any method, you'll be notified at AI Sandbox startup when a new release is available. See the [Updating Guide](updating.md) for how to update.

### Option 1: git clone (recommended)

```bash
git clone https://github.com/YujiSuzuki/ai-sandbox.git
cd ai-sandbox
```

Your own projects can live inside it as separate Git repositories, so you don't need to host the sandbox itself on your GitHub account.

**To keep it on your own GitHub (e.g. to share with a team):**

Right after cloning, `origin` is the original repository, so you can't push your settings to it. Create an empty repository on GitHub (without a README) and switch `origin` to it:

```bash
git remote rename origin upstream
git remote add origin https://github.com/your-username/your-repo.git
git push -u origin main
```

The original repository stays available as `upstream`, so you can keep taking in updates.

### Option 2: Use as a GitHub Template

Suited to cases where you rarely take in template updates, or want to start from a fresh Git history.

On GitHub, click **"Use this template"** → **"Create a new repository"**, then clone the repository you created:

```bash
git clone https://github.com/your-username/your-new-repo.git
cd your-new-repo
```

The new repository doesn't include this repository's commit history. To take in updates, you need to connect the histories once ([steps](updating.md#if-you-created-from-the-github-template)).

### Option 3: ZIP Download

If you don't use Git, download the ZIP from GitHub (**"Code"** → **"Download ZIP"**) and extract it.

Note: With this method, you'll need to download a new ZIP and manually apply changes when updating. The built-in update notification will still alert you when new versions are available.

---

## Project Customization

Whichever method you used, follow these steps to customize the environment.

### AI-assisted setup

Since this is an AI Sandbox, you can ask your AI assistant to handle most of the customization. Open the AI Sandbox and describe your project:

> "Customize this template for my project. My projects are:
> - `my-api/` (Node.js API with `.env` and `secrets/` directory)
> - `my-web/` (React frontend, no secrets)
>
> Container names: `my-api`, `my-web`. Allowed commands for my-api: `npm test`, `npm run lint`"

The AI will edit docker-compose.yml, create hostmcp.yaml, update AI configuration files, and run validation scripts. You only need to rebuild the DevContainer and start HostMCP yourself.

The sections below describe each step for manual setup.

### Add your projects

```bash
# Add your projects alongside the sandbox infrastructure
git clone https://github.com/your-org/your-api.git
git clone https://github.com/your-org/your-web.git
```

### Configure secret hiding

Edit both **`.devcontainer/docker-compose.yml`** and **`cli_sandbox/docker-compose.yml`**:

```yaml
services:
  ai-sandbox:
    volumes:
      # Hide secret files (mount to /dev/null)
      - /dev/null:/workspace/your-api/.env:ro
      - /dev/null:/workspace/your-api/config/secrets.json:ro

    tmpfs:
      # Make secret directories empty. The trailing "# @secret" tag marks
      # each entry for validate-secrets.py / check-secret-sync.py.
      - /workspace/your-api/secrets  # @secret
      - /workspace/your-api/keys  # @secret
```

**Key points:**
- `.env` files → mount to `/dev/null`
- `secrets/` directories → `tmpfs` for empty directories, tagged with a trailing `# @secret` comment — **required**: without the tag, `validate-secrets.py` silently skips the entry, while `check-secret-sync.py` instead reports it as a visible "missing" error
- Keep both docker-compose.yml files in sync

### Custom domains (optional)

If your project's containers are easier to reach via a hostname than `localhost`, add an `extra_hosts` entry to both `.devcontainer/docker-compose.yml` and `cli_sandbox/docker-compose.yml` (keep them in sync, same as above) — AI Sandbox resolves it automatically:

```yaml
services:
  ai-sandbox:
    extra_hosts:
      - "yourapp.test:host-gateway"
```

You'll also need the same entry in your host OS's `/etc/hosts` (or Windows equivalent) so the containers are reachable from your browser too. See [ai-sandbox-demo](https://github.com/YujiSuzuki/ai-sandbox-demo) for a working example.

**Automatic validation:**

These checks run automatically at startup:
1. `validate-secrets.py` - Verifies secrets are actually hidden (auto-reads paths from docker-compose.yml)
2. `compare-secret-config.py` - Warns if DevContainer and CLI configurations differ
3. `check-secret-sync.py` - Warns if files blocked in AI settings are not hidden in docker-compose.yml
   - Supports: `.claude/settings.json`, `.aiexclude`, `.geminiignore`
   - Note: `.gitignore` is intentionally **not supported** — it contains many non-secret patterns (`node_modules/`, `dist/`, `*.log`) that would create noise. List only secrets explicitly in AI-specific files.

**Manual sync tool:** If `check-secret-sync.py` reports unconfigured files, run `.sandbox/scripts/sync-secrets.py` to interactively add them. Use option `4` (preview) to check settings without modifying files.

**Recommended first-time setup flow:**
```bash
# 1. Enter container without AI (AI won't auto-start)
./cli_sandbox/ai_sandbox.sh

# 2. Inside container: interactively sync secret settings
.sandbox/scripts/sync-secrets.py

# 3. Exit and rebuild DevContainer
exit
# Then open DevContainer in VS Code
```

This ensures secret settings are complete before AI accesses any files.

Detection rules:
- `/dev/null:/workspace/...` in volumes → secret file
- `/workspace/...` with a trailing `# @secret` tag in tmpfs → secret directory

### HostMCP configuration

Generate and edit the config with `hostmcp init` (creates `.sandbox/config/hostmcp.yaml`):

```bash
hostmcp init --workspace /path/to/your-repo
```

```yaml
security:
  mode: "moderate"

  # Change to your container names
  allowed_containers:
    - "your-api-*"
    - "your-web-*"
    - "your-db-*"

  # Configure allowed commands
  exec_whitelist:
    "your-api":
      - "npm test"
      - "npm run lint"
      - "python manage.py test"
    "your-db":
      - "psql -c 'SELECT 1'"
```

For stricter configuration:

```yaml
security:
  mode: "strict"  # Read-only (logs, inspect, stats)

  allowed_containers:
    - "prod-*"      # Production containers only

  exec_whitelist: {}  # No command execution
```

For multiple instances and more, see [hostmcp README "Running Multiple Instances"](https://github.com/YujiSuzuki/hostmcp#running-multiple-instances).

### Host tools (optional)

For operations that need the Docker socket (starting/stopping containers, building images), add a script to `.sandbox/host-tools/` and approve it with `hostmcp tools sync` — the AI can then run it via HostMCP's `run_host_tool`, without ever touching the Docker socket directly. See [Direct Docker Access](../CLAUDE.md#what-ai-can-and-cannot-do) for why this is the pattern instead of giving AI the socket.

Generic samples are included as a starting point — copy and adapt them for your project:

| Script | What it does |
|--------|--------------|
| `docker-compose-up.sh` | `docker compose -f <compose-file> up -d`, plus any extra flags after `--` |
| `docker-compose-down.sh` | `docker compose -f <compose-file> down`, plus any extra flags after `--` |
| `docker-compose-build.sh` | `docker compose -f <compose-file> build`, plus any extra flags after `--` |

See [.sandbox/host-tools/README.md](../.sandbox/host-tools/README.md) for usage and how to write your own.

### AI assistant configuration

Edit these files so AI assistants correctly understand your project structure and secret policies.

**Automatically applied (no action needed):**

If subprojects already have `.claude/settings.json`, they are auto-merged at AI Sandbox startup (`merge-claude-settings.py`). No need to create new ones.

**Files to edit as needed:**

| File | Content | Action |
|------|---------|--------|
| `CLAUDE.md` | Shared sandbox rules for Claude Code | Keep mostly as is; put your own content in separate files (see below) |
| `GEMINI.md` | Shared sandbox rules for Gemini | Same as above |
| `.aiexclude` | Gemini Code Assist secret patterns | Add your secret paths as needed |
| `.geminiignore` | Gemini CLI secret patterns | Same as above |

**CLAUDE.md / GEMINI.md editing guidelines:**

The root `CLAUDE.md` holds rules that apply to any project, such as how to handle hidden secrets and how to use HostMCP. Rewriting it makes conflicts more likely when you update the template, so put your own content in these places instead:

| What you want to write | Where to put it |
|---|---|
| Project-specific rules (tech stack, how to run tests, etc.) | Each project's own `CLAUDE.md` (e.g. `my-api/CLAUDE.md`) |
| Workspace-wide notes (how the projects relate, etc.) | Create `PROJECT.md` in the root (`CLAUDE.md` imports it automatically) |
| Personal notes (not committed to Git) | Create `CLAUDE.local.md` in the root (loaded automatically) |
| Changes to the development workflow (TDD, commit steps, etc.) | Edit the root `CLAUDE.md` directly |

Workflow rules are the one thing to edit in place: writing the opposite rule in another file would give the AI contradictory instructions.

The same rules appear in several places in `CLAUDE.md` and in the files for other AI tools. Changing only some of them leaves old rules behind, so search for them and update every file for the AI tools you use:

```bash
grep -nE "commit-msg|github-release|TDD" CLAUDE.md GEMINI.md .cursorrules .github/copilot-instructions.md
```

**How `PROJECT.md` gets loaded:**

The root `CLAUDE.md` already ends with an `@PROJECT.md` line. `@filename` is an official Claude Code feature for importing another file. If you don't create `PROJECT.md`, the line is ignored. To check whether it was loaded, run `/context all` in Claude Code and look at the "Memory files" list.

`GEMINI.md` does not include this line. To load `PROJECT.md` in Gemini CLI as well, add `@./PROJECT.md` at the end of `GEMINI.md`.

See the official documentation for details:
- Claude Code: [Import additional files](https://code.claude.com/docs/en/memory#import-additional-files)
- Gemini CLI: [Memory Import Processor](https://github.com/google-gemini/gemini-cli/blob/main/docs/reference/memport.md)

### Plugins for multi-repo setups

When using Claude Code plugins with multi-repo setups (each project as an independent Git repository), some configuration is needed. See [Plugin Guide](plugins.md) for details.

> **Note**: This section is Claude Code-specific. Not available for Gemini Code Assist.

### Rebuild DevContainer

```bash
# Open Command Palette in VS Code (Cmd/Ctrl + Shift + P)
# Run "Dev Containers: Rebuild Container"
```

### Verify

```bash
# Verify secret files are hidden inside AI Sandbox
cat your-api/.env
# → Empty or "No such file"

# Verify container access via HostMCP
# Ask Claude Code "Show me the container list"
# Ask Claude Code "Show me your-api logs"
```

### Checklist

- [ ] Configure secret files in `.devcontainer/docker-compose.yml`
- [ ] Apply same configuration in `cli_sandbox/docker-compose.yml`
- [ ] Set container names in `hostmcp.yaml`
- [ ] Set allowed commands in `hostmcp.yaml`
- [ ] Write your project's rules in each project's `CLAUDE.md` or in `PROJECT.md` (if needed)
- [ ] Add secret paths to `.aiexclude` / `.geminiignore` (if needed)
- [ ] Rebuild DevContainer
- [ ] Verify secret files are hidden
- [ ] Verify log access via HostMCP
