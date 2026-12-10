# Updating Guide

[日本語版はこちら](updating.ja.md)

How to apply updates from the original AI Sandbox repository to your project.

[← Back to README](../README.md)

---

## Automatic Update Notifications

This project checks for new releases on startup. When a new version is available, you'll see a notification:

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📦 Update Check
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Current version:  v1.1.0
  Latest version:   v1.2.0

  💡 You can ask your AI assistant to help
     Example: "Please update to the latest version"

  Release notes:
    https://github.com/YujiSuzuki/ai-sandbox/releases
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Configuration

Update checks are configured in `.sandbox/config/template-source.conf`:

```bash
TEMPLATE_REPO="YujiSuzuki/ai-sandbox"
CHECK_UPDATES="true"           # "false" to disable
CHECK_INTERVAL_HOURS="24"      # Check interval (0 = every time)
CHECK_CHANNEL="all"            # "all" = including pre-releases, "stable" = stable releases only
```

| `CHECK_CHANNEL` | Behavior | Use Case |
|---|---|---|
| `"all"` (default) | Checks all releases including pre-releases | Want bug fixes and improvements ASAP |
| `"stable"` | Checks stable releases only | Only want to track stable milestones |

---

## Quick Update (with AI Assistance)

The easiest way to update is to ask your AI assistant:

```
You: "Please update to the latest version"
```

Your AI assistant will:
1. Check what changed in the new version
2. Detect any conflicts with your customizations
3. Explain the changes and potential impacts
4. Apply the update after your confirmation
5. Rebuild necessary components (SandboxMCP, etc.)

This works whether you cloned, used "Use this template", or downloaded the ZIP — the AI assistant will determine your setup and choose the right approach.

---

## Manual Update

The procedure depends on how you set up this project.

Commit your own changes before updating. Uncommitted changes can stop the merge partway.

### If you used git clone

```bash
# 1. Check what's new
git fetch origin main
git log HEAD..origin/main --oneline

# 2. Take in the changes
git pull --no-rebase origin main

# 3. Rebuild (see "After Updating" section below)
```

`--no-rebase` tells Git to merge while keeping your own commits. Without it, Git may stop with an error if you have commits of your own.

> **Note:** If you switched `origin` to your own repository, replace `origin` with `upstream` in the commands above. Run `git remote -v` to see which one is the original repository.

### If you downloaded the ZIP

1. Download the latest ZIP from [the repository](https://github.com/YujiSuzuki/ai-sandbox) (**"Code"** → **"Download ZIP"**)
2. Compare the new files with your current project and apply relevant changes manually
3. Focus on infrastructure directories: `.sandbox/`, `.devcontainer/`, `cli_sandbox/`

### If you created from the GitHub template

Template repositories have **no automatic upstream connection**. Choose one of these approaches:

#### Option A: Check release notes and apply manually (simplest)

1. Check [release notes](https://github.com/YujiSuzuki/ai-sandbox/releases) for changes
2. Apply relevant changes to your project manually

Best for: small or infrequent updates, projects that have diverged significantly.

#### Option B: Add upstream remote and merge

A repository created from the template doesn't share history with the original, so a plain `git merge` stops with `refusing to merge unrelated histories`.

**First time only:** find the template commit your repository was created from, and connect the histories.

```bash
git remote add upstream https://github.com/YujiSuzuki/ai-sandbox.git
git fetch upstream main

# Find the original commit whose contents match your first commit
first=$(git rev-list --max-parents=0 HEAD)
tree=$(git rev-parse "$first^{tree}")
base=$(git log upstream/main --format='%H %T' | awk -v t="$tree" '$2 == t { print $1; exit }')
echo "$base"
```

If nothing is printed, no matching commit was found. Stop here, and use Option A or ask your AI assistant for help.

If a commit ID is printed, connect the histories in the same terminal. File contents don't change.

```bash
git merge -s ours --allow-unrelated-histories --no-edit "$base"
```

**Every time:** take in the updates.

```bash
git pull --no-rebase upstream main
```

> **Note:** If you and the template both changed the same lines, you'll get merge conflicts that need to be resolved manually.

Best for: projects that will keep taking in updates.

#### Option C: Automated sync with GitHub Actions

Use [actions-template-sync](https://github.com/AndreasAugustin/actions-template-sync) to automatically receive updates as pull requests:

```yaml
# .github/workflows/template-sync.yml
name: Template Sync
on:
  schedule:
    - cron: "0 0 * * 0"  # Weekly
  workflow_dispatch:

jobs:
  sync:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: AndreasAugustin/actions-template-sync@v2
        with:
          source_repo_path: YujiSuzuki/ai-sandbox
          upstream_branch: main
```

This creates a PR whenever the template has new changes, so you can review and merge at your own pace.

Best for: teams that want to stay up-to-date with minimal effort.

---

The important parts of updates are the infrastructure files: `.sandbox/`, `.devcontainer/`, and `cli_sandbox/`.

---

## After Updating

Regardless of how you applied the update, you may need to rebuild components.

> **Note:** SandboxMCP and HostMCP are separate projects ([sandbox-mcp](https://github.com/YujiSuzuki/sandbox-mcp), [hostmcp](https://github.com/YujiSuzuki/hostmcp)) with their own release cycles — they are not subdirectories of this repo, and `git pull`/merging this repo never changes their installed version. Update them independently, any time, regardless of whether you just updated `ai-sandbox`:
>
> ```bash
> # SandboxMCP (inside AI Sandbox)
> .sandbox/scripts/check-sandbox-mcp-updates.py --auto-update
> # or: go install github.com/YujiSuzuki/sandbox-mcp@latest
>
> # HostMCP (on host OS)
> go install github.com/YujiSuzuki/hostmcp@latest
> ```

### Restart VS Code or reconnect MCP

- **Quick**: Run `/mcp` → "Reconnect" in Claude Code
- **Full**: Restart VS Code (Cmd+Q on macOS / Alt+F4 on Windows/Linux)

### How to tell what needs rebuilding

Check the update diff to see which directories were affected:

```bash
# Before updating (replace origin with upstream if that is the original repository)
git diff HEAD...origin/main --stat

# Right after updating
git diff ORIG_HEAD HEAD --stat
```

| Changed directory | Action needed |
|---|---|
| `.devcontainer/` | Rebuild DevContainer |
| `.sandbox/scripts/` | No rebuild needed (used directly) |
