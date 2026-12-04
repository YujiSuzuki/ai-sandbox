# host-tools

[日本語版はこちら](README.ja.md)

Scripts in this directory are executed on the host OS via HostMCP's `run_host_tool`.

## ⚠️ Run after adding or modifying scripts

```bash
hostmcp tools sync
```

Run this on the **host OS** — changes won't take effect in HostMCP until you do.

### Why is this needed?

This directory is inside the container (staging area).
Scripts are only executed from the approved copy at `~/.hostmcp/host-tools/<project-id>/`.

```
1. Place scripts in .sandbox/host-tools/   ← AI and developers can edit here
2. Run hostmcp tools sync                    ← Review and approve changes on host OS
3. Approved copy goes to ~/.hostmcp/host-tools/<project-id>/  ← Only this is executed
```

Changes are detected via SHA256 hash, so **re-approval is required after every edit**.

If a script declares its own timeout (`# @timeout: <seconds>` in its header — see `xcode-test.sh`), `hostmcp tools sync` always shows that declaration before asking for approval, so review it there before typing `y`.

**`@timeout` is not the only timeout layer.** It only raises how long HostMCP lets the script run on the host OS before force-killing it. How long the caller waits for the result is a separate layer. If the caller gives up first, the script keeps running on the host, but its result is lost.

- **Claude Code, `MCP_TOOL_TIMEOUT` not set:** HostMCP sends progress notifications while the script runs, so Claude Code keeps waiting and you can call `run_host_tool` directly. If the script's `@timeout` exceeds HostMCP's default (`host_access.host_tools.timeout`, 60s), pass `client_timeout_seconds` with the same value as `@timeout`; HostMCP refuses to run the script otherwise.
- **Claude Code, `MCP_TOOL_TIMEOUT` set:** that value limits the whole call, and progress notifications do not extend it. Neither does `client_timeout_seconds`, which only tells HostMCP how long the caller will wait. For a script whose `@timeout` is longer, use `hostmcp client --timeout <seconds> ...` (matching the script's own `@timeout`) via a backgrounded Bash call. A per-server `timeout` in the MCP settings works the same way and takes precedence over `MCP_TOOL_TIMEOUT`.

See `xcode-test.sh`'s header for a worked example of both layers together.

Details: [docs/host-access.md](../../docs/host-access.md)

---

## Scripts

| File | Purpose | Platform |
|------|---------|----------|
| `xcode-build.sh` | Xcode build (syntax check) | macOS only |
| `xcode-test.sh` | Xcode test runner | macOS only |
| `xcode-archive.sh` | Xcode archive (for TestFlight / App Store submission) | macOS only |
| `xcode-install-app.sh` | Build and copy the resulting .app to a fixed directory (default: `~/.hostmcp/Applications`) | macOS only |
| `mac-memory.sh` | macOS memory usage report | macOS only |
| `run-host-setup-tests.sh` | Run all (or one, via `--test-script`) `.sandbox/host-setup/test-*.sh` files | Cross-platform |
| `docker-compose-up.sh` | Start containers from any docker-compose file | Cross-platform |
| `docker-compose-down.sh` | Stop containers from any docker-compose file | Cross-platform |
| `docker-compose-build.sh` | Build images from any docker-compose file | Cross-platform |
| `docker-compose-config.sh` | Validate/render the merged config of one or more docker-compose files (read-only) | Cross-platform |
| `xcodegen-generate.sh` | Generate an `.xcodeproj` from an XcodeGen `project.yml` spec | macOS only |
| `check-gvisor.sh` | Check whether gVisor (runsc) is usable as a Docker runtime (read-only) | Cross-platform |
| `check-xcode.sh` | Check whether Xcode is installed and usable (read-only) | Cross-platform (macOS-specific checks) |
| `check-bash-syntax.sh` | Bash syntax check (`bash -n`) run under the host's real bash (read-only) | Cross-platform (most useful on macOS's bundled bash 3.2) |
| `xcode-simulator-screenshot.sh` | Build, install, and launch an iOS app on a Simulator, then capture a screenshot (or, via `--ui-test`, a specific screen beyond the launch screen) | macOS only |
| `restart-simulator.sh` | Shut down all Simulator devices and/or fully quit + reopen Simulator.app | macOS only |
| `simulator-boot.sh` | Boot one Simulator device headlessly and wait until it is ready (needed before `simulator-app-reset.sh`) | macOS only |
| `simulator-app-reset.sh` | Uninstall one app from a Simulator device and/or reset one of its privacy grants (e.g. photos, location), without restarting the whole Simulator. Notification permission: use `--uninstall` | macOS only |
| `xcode-simulator-app-run.sh` | Build an iOS app, install it on a Simulator, launch it with launch arguments, wait for a "done" marker file the app writes, and copy the files it wrote (e.g. a log directory) under WORKSPACE_DIR. For headless jobs triggered by a launch argument (measurements, batch runs) | macOS only |

---

## xcode-build.sh / xcode-test.sh / xcode-archive.sh

> **macOS only.** Requires Xcode installed on the host OS.

Auto-detects `.xcodeproj` and runs the build/test/archive.

```bash
# Auto-detect (searches within 2 levels of WORKSPACE_DIR)
./xcode-build.sh

# Specify project explicitly (absolute path)
./xcode-build.sh --project /path/to/MyApp.xcodeproj

# Specify project explicitly (relative to WORKSPACE_DIR — also works, and is
# the simplest form when the project sits deeper than auto-detect reaches,
# e.g. a nested sub-repo's own ios/ subdirectory)
./xcode-build.sh --project myapp/ios/MyApp.xcodeproj

# Specify scheme (default: base name of .xcodeproj)
./xcode-build.sh --scheme MyAppDebug
```

> Auto-detect only searches **2 levels** under `WORKSPACE_DIR` (`find -maxdepth 2`). A project
> nested deeper — e.g. `WORKSPACE_DIR/myapp/ios/MyApp.xcodeproj` (3 levels: `myapp` → `ios` →
> `MyApp.xcodeproj`) inside a sub-repo — won't be found automatically and needs an explicit
> `--project`, even though it's still "under the workspace" in the everyday sense.

### `--only` option in xcode-test.sh

`--only` takes a **Swift `struct` name**, not a file name.

```bash
# ✅ Specify by struct name
./xcode-test.sh --only MyFeatureTests

# ❌ Specify by file name → 0 tests run
./xcode-test.sh --only MyFeature   # file name
```

Use `--test-target` to specify a test target explicitly.

```bash
# Default: <Scheme>Tests/MyFeatureTests
./xcode-test.sh --only MyFeatureTests

# Specify a different target
./xcode-test.sh --test-target MyAppIntegrationTests --only MyFeatureTests
```

Recommended: wrap tests in an outer struct named after the file, with inner nested structs. This keeps the struct name matching the file name (so `--only` works as expected) while still letting you group related tests:

```swift
// FeatureTests.swift
struct FeatureTests {
    struct Loading { /* @Test funcs */ }
    struct Saving { /* @Test funcs */ }
}
```

UI tests are skipped by default. Pass `--no-skip-ui-tests` to include them.

**Single test method, when the XCTest class shares its name with its target**: `--only`'s
2-segment `Class/Method` shorthand only works because `xcodebuild -only-testing:`'s first
segment is normally read as the *target* — the script's 2-segment example works because the
target name (`MyAppTests`) and class name (`MyFeatureTests`) differ, so xcodebuild falls back to
reading the first segment as a class. But a UI test target's class is conventionally named the
same as its target (e.g. class `MyAppUITests` inside target `MyAppUITests`), and in that case the
2-segment form is read as `Target/Class` and silently matches 0 tests — the class-name segment
is missing. Pass all **three** segments instead:

```bash
# ❌ 0 tests — read as Target=MyAppUITests / Class=testSomething (no such class)
./xcode-test.sh --no-skip-ui-tests --test-target MyAppUITests --only "MyAppUITests/testSomething"

# ✅ Target/Class/Method
./xcode-test.sh --no-skip-ui-tests --test-target MyAppUITests --only "MyAppUITests/MyAppUITests/testSomething"

# ✅ Same, plus the project nested deeper than auto-detect's 2 levels (see above)
./xcode-test.sh --project myapp/ios/MyApp.xcodeproj --no-skip-ui-tests \
  --test-target MyAppUITests --only "MyAppUITests/MyAppUITests/testSomething"
```

### Checking build errors

After running `xcode-build.sh`, any errors are saved to:

```
<workspace>/tmp/xcode-build-errors.txt
```

Readable from inside the container with the Read tool.

---

## xcode-install-app.sh

> **macOS only.** Requires Xcode installed on the host OS.

Builds the app and copies the resulting `.app` from Xcode's DerivedData (an
unpredictable, hashed path) to a fixed directory — `~/.hostmcp/Applications` by default. This gives
the container a stable, known path to reference instead of having to locate
DerivedData's hashed build folder.

> **How overwriting works**: `--dest-dir` can only resolve to a path under `$HOME` (enforced
> by the script — anything outside is rejected). Within that directory, only the subfolder
> matching the built app's name (e.g. `MyApp.app`) is synced with `rsync --delete` (removing
> anything not present in the fresh build), so reinstalling the same app never leaves a mix
> of old and new files behind — other apps sharing the same `--dest-dir` are untouched. Note
> that if a project's built app name changes between installs, the old, differently-named
> folder is left behind rather than removed.

```bash
# Build and install to ~/.hostmcp/Applications
./xcode-install-app.sh --project /path/to/MyApp.xcodeproj

# Install to a custom directory
./xcode-install-app.sh --scheme MyApp --dest-dir ~/.local/App
```

This only affects where the *installed copy* lives — it doesn't change where Xcode
itself builds (DerivedData), so building the same project from the Xcode GUI later
still works exactly as normal.

---

## run-host-setup-tests.sh

Runs `.sandbox/host-setup/test-*.sh` on the host OS — all of them by default, or a single
one via `--test-script <name>`. This exists because those test suites exercise real
network calls, a real `go`/`curl`, and real shell rc files, so they refuse to run inside
the AI Sandbox container itself.

```bash
./run-host-setup-tests.sh
./run-host-setup-tests.sh --test-script test-install-hostmcp.sh
```

Full output per suite is also saved to:

```
<workspace>/.sandbox/tmp/<test-script-name>-output.log
```

Readable from inside the container with the Read tool.

---

## mac-memory.sh

> **macOS only.** Reports memory usage on macOS.

---

## docker-compose-up.sh / docker-compose-down.sh / docker-compose-build.sh

Generic wrappers around `docker compose up -d` / `down` / `build`, executed on the host OS.
These are sample scripts — a working starting point, not a full solution for every project.

```bash
# Start containers
./docker-compose-up.sh /path/to/docker-compose.yml

# Stop containers
./docker-compose-down.sh /path/to/docker-compose.yml

# Build images
./docker-compose-build.sh /path/to/docker-compose.yml

# Extra docker compose flags after --
./docker-compose-up.sh ./docker-compose.yml -- --build
./docker-compose-down.sh ./docker-compose.yml -- --remove-orphans
./docker-compose-build.sh ./docker-compose.yml -- --no-cache
```

`docker-compose-down.sh` rejects destructive flags (`-v`/`--volumes`, `--rmi`) — it only stops/removes containers, never volumes or images.

Since these run through HostMCP's `run_host_tool`, you can start/stop/build containers
from inside the AI Sandbox even without Docker socket access — no need to ask the user
to run `docker compose` manually. Copy and adapt these scripts if your project needs
project-specific defaults (fixed compose file path, extra env vars, service names in
log messages, etc.).

---

## docker-compose-config.sh

Read-only diagnostic: renders the merged config of one or more docker-compose files via
`docker compose config`. Makes no changes — no images built, no containers started. Use
it to validate compose YAML (e.g. an override file meant to be merged with a base
`docker-compose.yml`) without needing the user to run `docker compose` manually.

```bash
# Validate a single file
./docker-compose-config.sh /path/to/docker-compose.yml

# Validate an override merged on top of a base file (order matters, same as -f -f)
./docker-compose-config.sh ./docker-compose.yml ./docker-compose.override.yml

# Extra docker compose flags after --
./docker-compose-config.sh ./docker-compose.yml -- --services
```

---

## xcodegen-generate.sh

> **macOS only.** Requires [XcodeGen](https://github.com/yonaskolb/XcodeGen) on the host: `brew install xcodegen`.

Generates an `.xcodeproj` from an XcodeGen `project.yml` spec.

```bash
# Generate next to the spec file
./xcodegen-generate.sh /path/to/project.yml

# Extra xcodegen flags after --
./xcodegen-generate.sh ./project.yml -- --use-cache
```

The `.xcodeproj` is written into the same directory as the spec file.

---

## check-gvisor.sh

A read-only diagnostic that checks whether gVisor (`runsc`) is usable as a Docker
runtime on the host OS. Makes no changes.

```bash
./check-gvisor.sh
```

What it checks:
- Whether the Docker daemon is reachable
- Whether `runsc` is already registered as a Docker runtime (`docker info`'s `Runtimes`)
- Whether a `runsc` binary is found on the host PATH
- OS-specific (Linux / macOS) next-step guidance

On macOS, Docker Desktop / OrbStack already run containers inside their own Linux VM,
and that VM boundary provides a layer of isolation on its own, so adding gVisor on top
is generally unnecessary (see [docs/comparison.md](../../docs/comparison.md#where-this-project-sits-among-isolation-technologies)
for details).

---

## check-xcode.sh

A read-only diagnostic that checks whether Xcode is installed and usable on the
host OS. Makes no changes. Run this before `xcode-build.sh` / `xcode-test.sh` /
`xcode-archive.sh` / `xcode-install-app.sh` / `xcodegen-generate.sh` to find out
in advance whether they'll work on this host, instead of discovering it from a
build failure.

```bash
./check-xcode.sh
```

What it checks:
- Whether the host OS is macOS (the other scripts above are macOS-only)
- Whether Command Line Tools or full Xcode is the active developer directory (`xcode-select -p`)
- Whether `xcodebuild` runs (including license-not-accepted errors)
- Which iOS Simulator runtimes are installed (via `xcrun simctl`)

---

## check-bash-syntax.sh

A read-only syntax check (`bash -n`) run against the host OS's **real** bash —
on macOS that's the ancient bundled bash 3.2 (see [docs/ai-guide.md's "macOS
bash 3.2 Compatibility"](../../docs/ai-guide.md#macos-bash-32-compatibility)).
Since the container ships a newer bash, a script that parses fine when
syntax-checked from inside the container can still fail to even parse on the
actual host. `-n` only parses, it never executes — makes no changes.

It resolves `bash` via PATH rather than hardcoding `/bin/bash`, deliberately:
HostMCP's own host-tools executor runs every `.sh` tool as `bash <path>`,
resolved through its own PATH rather than the script's shebang, so this
check's `bash` is guaranteed to be the same interpreter that will actually
run the checked file for real via `run_host_tool`. Hardcoding `/bin/bash`
would make the check diverge from that real execution path on any host
where PATH doesn't resolve `bash` to `/bin/bash` (e.g. a Homebrew bash
ahead of `/bin` on macOS).

Pass a file or directory (workspace-relative or absolute) to check it **before**
running `hostmcp tools sync` — it reads your current, possibly uncommitted edit
straight from the repo, so you catch a bash-3.2 syntax error without a
sync/run/fix/re-sync round trip.

```bash
# Check before sync: one file
./check-bash-syntax.sh .sandbox/host-tools/xcode-build.sh

# Check before sync: every *.sh directly inside one or more directories (not recursive)
./check-bash-syntax.sh .sandbox/host-tools .sandbox/host-setup

# --synced: checks whatever *.sh sits next to this running script itself --
# on the host OS that's the already-synced, approved copy, so it reflects the
# last sync, not your latest edit. Only .sandbox/host-tools is ever synced
# there — pass .sandbox/host-setup explicitly (as above) to check it.
./check-bash-syntax.sh --synced
```

A target is required — running with no arguments at all is an error.

**Limitation:** `bash -n` only catches parse-time errors. A bash 4+ feature
that still *parses* under bash 3.2 but fails only when it *runs* (e.g.
associative arrays, `${var,,}`) won't be caught here — see
[docs/ai-guide.md's "macOS bash 3.2 Compatibility"](../../docs/ai-guide.md#macos-bash-32-compatibility)
for known runtime-only pitfalls.

---

## xcode-simulator-screenshot.sh

> **macOS only.** Requires Xcode and at least one iOS Simulator runtime installed on the host OS.

Builds an iOS app, installs and launches it on a Simulator, and saves a screenshot to a
path under `WORKSPACE_DIR` — the shared workspace mount is the only channel back to the
AI, since there's no other way to see what's on the host's screen.

```bash
# Auto-detect the .xcodeproj, save to tmp/simulator-screenshot.png
./xcode-simulator-screenshot.sh

# Specify scheme and output path (relative to WORKSPACE_DIR)
./xcode-simulator-screenshot.sh --scheme MyApp --output tmp/home.png

# Wait longer after launch before capturing (default: 3s)
./xcode-simulator-screenshot.sh --wait 5

# Capture a screen beyond the launch screen, via a UI test that navigates
# there itself and takes its own screenshot (see docs/ai-guide.md's
# "XCUITest Screenshot Automation" section for how to write that test)
./xcode-simulator-screenshot.sh --scheme MyApp --ui-test "MyAppUITests/MyAppUITests/testSettingsScreenshot" --output tmp/settings.png
```

`--output` must be a `WORKSPACE_DIR`-relative path (no `..`, no absolute paths). Build
output is also saved to:

```
<workspace>/tmp/xcode-simulator-screenshot-build.log
```

`--ui-test <Target>/<Class>/<method>` runs that one XCUITest method via `xcodebuild test`
and extracts the screenshot it captured (via `XCTAttachment`) using `xcresulttool`,
instead of the default simctl install/launch/screenshot flow — this is how a screen
beyond the app's launch screen gets captured. `--wait` is ignored in this mode, since
the test's own `waitForExistence` controls timing. This mode's build+test run needs more
headroom than a plain build, so this script declares `@timeout: 600` — after pulling a
change to this script, re-run `hostmcp tools sync` on the host to approve it, and pass
`--timeout 600` (CLI) or `client_timeout_seconds: 600` (`run_host_tool`) when calling it.

---

## restart-simulator.sh

> **macOS only.** Requires Xcode / Command Line Tools (`xcrun`) on the host OS.

Shuts down all booted Simulator devices (`xcrun simctl shutdown all`) and, by default,
also fully quits Simulator.app (without relaunching it). Use it when a Simulator is
stuck — frozen UI, stale app state, a device that won't boot — and a normal relaunch
from Xcode doesn't clear it.

> **Impact is host-wide, not project-scoped.** Simulator.app and the CoreSimulator
> daemon are shared by the whole Mac. Running this interrupts any Simulator session
> the developer has open for unrelated work (other projects, manual testing, an
> attached debugger), not just this project's.

> **Reopening is opt-in on purpose.** `xcode-test.sh` (`xcodebuild test`) and
> `xcode-simulator-screenshot.sh` (`xcrun simctl bootstatus -b` + `simctl
> install`/`launch`) both boot/use the target device headlessly regardless of
> whether Simulator.app's GUI is open, so running this script right before a
> build/test needs no reopen. Pass `--reopen` only when you want to look at the
> simulator yourself afterward.

```bash
# Shut down all devices and quit Simulator.app (stays closed)
./restart-simulator.sh

# Only shut down devices -- leaves Simulator.app running untouched
./restart-simulator.sh --shutdown-only

# Shut down devices, quit, and relaunch Simulator.app -- for manual/visual use
./restart-simulator.sh --reopen

# Force-kill a frozen Simulator.app instead of a graceful quit
./restart-simulator.sh --force
```

---

## simulator-boot.sh

> **macOS only.** Requires Xcode / Command Line Tools (`xcrun`) and `jq` on the host OS.

Boots one Simulator device headlessly (Simulator.app's window is not opened) and waits
until it is ready. A device that is already booted is left as it is. Without `--device`
it picks the same device as `simulator-app-reset.sh` and `xcode-test.sh` (the latest
available iOS iPhone simulator).

> **Why this exists.** `simulator-app-reset.sh` only works on a booted device, and a device
> is usually Shutdown between runs — right after `xcode-test.sh` it was observed to be
> Shutdown (`xcodebuild` seems to shut down a device it booted itself; not confirmed).
> This is how to bring the device up before a reset.

> **The device stays booted.** It keeps using memory and CPU, and may stay booted after
> a later `xcode-test.sh` run. To shut it down, use `restart-simulator.sh --shutdown-only`
> — which shuts down **all** booted devices on this Mac.

```bash
# Boot the auto-selected device
./simulator-boot.sh

# Boot a specific device
./simulator-boot.sh --device <udid>
```

This script declares `@timeout: 180`. After pulling a change to it, re-run
`hostmcp tools sync` on the host to approve it, and pass `--timeout 180` (CLI) or
`client_timeout_seconds: 180` (`run_host_tool`) when calling it.

---

## simulator-app-reset.sh

> **macOS only.** Requires Xcode / Command Line Tools (`xcrun`) and `jq` on the host OS.

Uninstalls one app from a Simulator device and/or resets one of its privacy permission
grants (photos, location, ...), without restarting the whole Simulator.

> **The device must be booted.** `simctl uninstall` / `simctl privacy` fail on a Shutdown
> device, so this script checks the state first and exits with an error if the device is
> not `Booted`. Boot it with `simulator-boot.sh`.

> **Notification permission: use `--uninstall`.** `--reset-privacy` only accepts the
> services that `xcrun simctl help privacy` lists, and that list depends on the Xcode
> version. On Xcode 26.2 it is `all`, `calendar`, `contacts-limited`, `contacts`,
> `location`, `location-always`, `photos-add`, `photos`, `media-library`, `microphone`,
> `motion`, `reminders` and `siri` — `notifications` and `camera` are not in it.
> `--reset-privacy notifications` failed there with `Operation not permitted`; the error
> text does not say that the service is unsupported. To reset the notification
> permission, remove the app with `--uninstall`.
>
> *Observed on Xcode 26.2 / macOS 26 (Darwin 25, arm64) on 2026-11-12; other versions were
> not tried. After `--uninstall` and a fresh build, a UI test that depends on the
> notification permission being undetermined behaved as if it had been reset — the
> permission value itself was not read directly.*

> **Why this exists.** iOS/iPadOS remembers a permission decision (e.g. "Allow"/"Don't
> Allow" on the notification prompt) per bundle ID in the device's privacy database, not
> inside the app's own container. Reinstalling the same app via a normal build+install
> (`xcode-build.sh`, `xcode-test.sh`, `xcode-simulator-screenshot.sh`) does **not** clear
> that decision. A UI test (or manual check) that needs to see the permission prompt
> again — to verify what a fresh user actually sees, or to unblock a run stuck on a
> stale "Don't Allow" from an earlier attempt — has no way back to a clean state without
> this script.

```bash
# Uninstall the app entirely (also clears every privacy grant for it)
./simulator-app-reset.sh --bundle-id com.example.MyApp --uninstall

# Keep the app installed, just re-arm the photo library permission prompt
./simulator-app-reset.sh --bundle-id com.example.MyApp --reset-privacy photos

# Both at once, on a specific device
./simulator-app-reset.sh --bundle-id com.example.MyApp --device <udid> --uninstall --reset-privacy all
```

## xcode-simulator-app-run.sh

> **macOS only.** Requires Xcode (`xcodebuild`, `xcrun`) and `jq` on the host OS.

Builds an app, installs it on a Simulator, **launches it with launch arguments**, waits until the
app writes a "done" marker file, then copies the files the app wrote (e.g. a log directory) from its
data container to a path under `WORKSPACE_DIR`, where the container can read them. Use it for apps
that run a headless job at launch (a measurement, a batch run) and save the results to `Documents/`.

> **Why this exists.** `xcode-simulator-screenshot.sh` launches an app with no arguments and only
> returns a screenshot. There was no way to start a job inside an app on the Simulator and get the
> files it produces back to the container.

- `--launch-arg <arg>` (repeatable) is passed to the app. `--done-file <path>` and `--collect <path>`
  are relative to the app's **data container** (e.g. `Documents/done.txt`, `Documents/logs`).
- Before launch, the `--done-file` and `--collect` paths in the container are **deleted**, so only this
  run's files are collected. Files are still collected after a timeout or a crash, so partial results
  are not lost.
- The `--output` directory must be empty or not exist yet; otherwise the script stops before building.
  It never clears that directory itself. `--output` needs `--collect` or `--done-file`; without them
  nothing is copied, and passing it is an error.
- Exit codes: `0` done, `2` timed out waiting for the marker, `3` the app exited before writing it
  (crash?), any other non-zero value (normally `1`): other error, such as a failed build.
  If the `--collect` path does not exist after the run or a copy fails, that is an error too: `1`, or
  `2` / `3` if the run also timed out or the app exited early.
  Launch arguments are passed as separate arguments, never through a shell.
- Simulator only. It does not install anything on a real device.
- The script declares `@timeout: 1500`, which covers the whole run including the build. After pulling a
  change to it, re-run `hostmcp tools sync` on the host to approve it, and pass `--timeout 1500` (CLI) or
  `client_timeout_seconds: 1500` (`run_host_tool`) when calling it.
- Waiting for `--done-file` ends 60 seconds before that limit at the latest, so that the files can still be
  collected. If needed, `--wait-timeout` (default: 900) is reduced for this. A fixed `--wait` is not reduced.
  For longer jobs, raise the `@timeout` declaration (HostMCP's `max_tool_timeout`, 1800s by default, is the
  ceiling).

```bash
# Run the app's autorun mode and collect its logs
./xcode-simulator-app-run.sh --project myapp/MyApp.xcodeproj --scheme MyApp \
    --launch-arg -MyAutorun --launch-arg all \
    --done-file Documents/done.txt --collect Documents/logs --output tmp/run1 --wait-timeout 1200
```
