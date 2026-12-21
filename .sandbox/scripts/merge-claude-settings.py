#!/usr/bin/env python3
# merge-claude-settings.py
# Merge .claude/settings.json from subprojects into workspace root
#
# What is merged: only "permissions.deny". The merge only ever ADDS rules to
# the workspace file; it never removes or rewrites anything already there
# (other "permissions" keys such as allow/ask, and every other top-level key,
# are left as they are).
#
# On every run:
#   - Each subproject's deny rules are compared with what the previous run
#     saw (kept per project in .sandbox/.state/merge-claude-settings.json).
#     Rules that are NEW since then are appended to the workspace deny list,
#     unless it already has them.
#   - A rule the user removed from the workspace file is not new, so it is not
#     put back. A rule that disappeared from a project is not removed from the
#     workspace either.
#   - No workspace settings file: it is created from every project's deny
#     rules, ignoring the record. Deleting the file is how to start over.
#   - A workspace file that cannot be edited safely (invalid JSON, not UTF-8,
#     or "permissions"/"deny" of an unexpected type) is left untouched and
#     nothing is recorded, so the same rules are retried once it is fixed.
#   - A project whose settings.json is unreadable, missing, or of an unexpected
#     shape for a moment (e.g. while switching branches) keeps its earlier
#     record, so rules the user removed are not re-added when it comes back.
#   - If the record is lost, every project rule counts as new again and any
#     rule the user had removed comes back: more protection, never less.
#
# Why allow is not merged: this merge exists to carry secret-hiding deny rules
# up to the workspace. Merging allow would also spread one project's approvals
# to every other project.
#
# Also note: this script resolves ITS OWN workspace root via $WORKSPACE_ROOT,
# which is a different env var from the $WORKSPACE that _python_common.py's
# load_startup_config() reads for startup.conf/STARTUP_VERBOSITY.
# _startup_common.sh likewise fixes its own config path via $WORKSPACE,
# independent of this script's $WORKSPACE_ROOT.
# ---
# サブプロジェクトの .claude/settings.json を workspace 直下にマージ
#
# マージする対象: "permissions.deny" のみ。マージは workspace 側のファイルに
# ルールを足すだけで、既にある内容を削除したり書き換えたりしない
# （"permissions" 配下のallow/askなど他のキーも、他のトップレベルキーも、
# そのまま残す）。
#
# 毎回の実行:
#   - 各サブプロジェクトの deny ルールを、前回の実行で見た内容
#     （プロジェクトごとに .sandbox/.state/merge-claude-settings.json に保存）と
#     比べる。前回から新しく増えたルールを、workspace の deny に足す
#     （既にあれば足さない）。
#   - ユーザーが workspace 側から外したルールは「新しい」ものではないので、
#     戻さない。プロジェクトから消えたルールも、workspace からは消さない。
#   - workspace の設定ファイルが無い場合: 記録を無視して、全プロジェクトの
#     deny ルールから作成する。ファイルを削除すれば、やり直せる。
#   - 安全に編集できない workspace のファイル（不正なJSON、UTF-8でない、
#     "permissions"/"deny" の型が想定外）は変更せず、何も記録しない。
#     直した後に同じルールをもう一度試せる。
#   - settings.json が一時的に読めない・無い・形が想定外のプロジェクト
#     （例: ブランチ切替中）は、以前の記録を保つので、戻ってきても、ユーザーが
#     外したルールは再び追加されない。
#   - 記録が失われた場合、全プロジェクトのルールが再び「新しい」扱いになり、
#     ユーザーが外したルールも戻る。保護が増える方向で、減ることは無い。
#
# allow をマージしない理由: このマージの目的は、秘密を隠す deny ルールを
# workspace に引き上げることである。allow をマージすると、あるプロジェクトの
# 許可が他の全プロジェクトにも及んでしまう。
#
# なお、このスクリプト自身のworkspace rootは $WORKSPACE_ROOT で解決する。
# これは _python_common.py の load_startup_config() が
# startup.conf/STARTUP_VERBOSITY のために読む $WORKSPACE とは別の環境変数である。
# _startup_common.sh も、このスクリプトの $WORKSPACE_ROOT とは独立に、
# 自身の設定パスを $WORKSPACE で決めている。

import json
import os
import sys
from pathlib import Path

from _python_common import is_verbose, load_startup_config, print_default, print_detail, print_warning

_PRUNE_DIR_NAMES = {
    "node_modules", ".git", "vendor", "Pods", "dist", "build",
    ".build", "DerivedData", "Carthage", ".venv", "__pycache__",
}
_MAX_DEPTH = 8


def _workspace_root() -> Path:
    return Path(os.environ.get("WORKSPACE_ROOT", "/workspace"))


def get_messages(lang_ja: bool) -> dict:
    if lang_ja:
        return {
            "NO_SETTINGS": "workspace の .claude/settings.json が見つかりません。",
            "NO_PROJECT": "マージするプロジェクト設定がありません。",
            "CREATED": "プロジェクトの deny ルールをマージして workspace 設定を作成しました。",
            "ADDED": "プロジェクトの新しい deny ルールを %d 件、workspace 設定に追加しました。",
            "UP_TO_DATE": "新しく追加する deny ルールはありません。",
            "INVALID": "workspace の .claude/settings.json を安全に編集できない形式のため、マージをスキップします（ファイルは変更していません）。",
            "SUMMARY_CREATED": "✓ Claude 設定: 作成しました（%d 件のソース）",
            "SUMMARY_MERGED": "✓ Claude 設定: 新しい deny を %d 件追加しました",
            "SUMMARY_UP_TO_DATE": "✓ Claude 設定: 追加するルールはありません",
        }
    return {
        "NO_SETTINGS": "No workspace .claude/settings.json found.",
        "NO_PROJECT": "No project settings to merge.",
        "CREATED": "Created workspace settings by merging project deny rules.",
        "ADDED": "Added %d new deny rule(s) from project settings to the workspace settings.",
        "UP_TO_DATE": "No new deny rules to add.",
        "INVALID": "Workspace .claude/settings.json is not in a form that can be edited safely; skipping the merge (the file was not changed).",
        "SUMMARY_CREATED": "✓ Claude settings: created (%d sources)",
        "SUMMARY_MERGED": "✓ Claude settings: added %d new deny rule(s)",
        "SUMMARY_UP_TO_DATE": "✓ Claude settings: nothing new to add",
    }


GREEN = "\033[0;32m"
YELLOW = "\033[1;33m"
NC = "\033[0m"


def find_project_settings(workspace_root: Path) -> list:
    """Finds every subproject .claude/settings.json under workspace_root, up
    to maxdepth 8 (matches a repo checked out under a subdirectory with
    projects added/migrated into it afterwards, e.g.
    <workspace>/mainte/ai-sandbox-demo/demo-apps-ios/.claude/settings.json
    at depth 5), pruning known heavy/irrelevant directories, excluding the
    workspace root's own settings.json.

    ワークスペース直下のサブプロジェクトの .claude/settings.json を
    maxdepth 8まで検索する（リポジトリがサブディレクトリ配下にあり、
    後からプロジェクトを追加/移行する構成 -- 例:
    <workspace>/mainte/ai-sandbox-demo/demo-apps-ios/.claude/settings.json
    は深さ5 -- に対応できる余裕を持たせている）。既知の重い/無関係な
    ディレクトリはプルーンし、workspace自身の settings.json は除外する。
    """
    workspace_settings = workspace_root / ".claude" / "settings.json"
    results = []

    for dirpath, dirnames, filenames in os.walk(workspace_root):
        rel = Path(dirpath).relative_to(workspace_root)
        depth = 0 if rel == Path(".") else len(rel.parts)

        dirnames[:] = sorted(d for d in dirnames if d not in _PRUNE_DIR_NAMES)
        if depth >= _MAX_DEPTH:
            dirnames[:] = []

        if Path(dirpath).name == ".claude" and "settings.json" in filenames and depth + 1 <= _MAX_DEPTH:
            candidate = Path(dirpath) / "settings.json"
            if candidate != workspace_settings:
                results.append(candidate)

    return sorted(results, key=str)


_STATE_REL = Path(".sandbox") / ".state" / "merge-claude-settings.json"


def _state_path(workspace_root: Path) -> Path:
    return workspace_root / _STATE_REL


def collect_project_deny(workspace_root: Path) -> dict:
    """Returns {project settings path relative to workspace_root: sorted,
    deduplicated deny rules} for every subproject settings.json that parses.
    A file that cannot be read or parsed, or whose "permissions"/"deny" has an
    unexpected type, is left out, so it is neither merged nor recorded as seen
    this time (its earlier record is kept). A file with no "deny" at all counts
    as having no rules.

    ワークスペースからの相対パスをキーに、各サブプロジェクト settings.json の
    deny ルール（ソート+重複排除）を返す。読み込み・パースできないファイルと、
    "permissions"/"deny" の型が想定外のファイルは含めないので、今回はマージも
    記録もされない（以前の記録は残る）。"deny" が無いファイルは、ルール無しとして扱う。
    """
    result = {}
    for settings_file in find_project_settings(workspace_root):
        try:
            data = json.loads(settings_file.read_text())
        except (OSError, ValueError):
            continue
        if not isinstance(data, dict):
            continue
        perms = data.get("permissions", {})
        if not isinstance(perms, dict):
            continue
        deny = perms.get("deny", [])
        if not isinstance(deny, list):
            continue
        rules = sorted({str(item) for item in deny})
        result[settings_file.relative_to(workspace_root).as_posix()] = rules
    return result


def load_seen_rules(state_path: Path) -> dict:
    """Returns {project path: set of deny rules already seen}. A missing or
    unreadable record counts as "nothing seen yet", so every rule is treated
    as new (the safe direction: more protection, never less).

    {プロジェクトのパス: 取り込み済みの deny ルールの集合} を返す。記録が無い、
    または読めない場合は「まだ何も見ていない」扱いで、全ルールが新しい扱いに
    なる（安全側: 保護が増える方向で、減ることは無い）。
    """
    try:
        data = json.loads(state_path.read_text())
    except (OSError, ValueError):
        return {}
    projects = data.get("projects") if isinstance(data, dict) else None
    if not isinstance(projects, dict):
        return {}
    return {
        path: {str(rule) for rule in rules}
        for path, rules in projects.items()
        if isinstance(rules, list)
    }


def save_seen_rules(state_path: Path, projects: dict) -> None:
    """Records the deny rules each project has now. Entries of projects that
    are not in `projects` this time (unreadable, or missing for a moment, e.g.
    while switching branches) are kept as they were, so the rules the user
    removed from the workspace are not re-added when the project comes back.
    The file is rewritten only when the record changes.

    各プロジェクトが今持つ deny ルールを記録する。今回 `projects` に無い
    プロジェクト（読めない、または一時的に無い。例: ブランチ切替中）の記録は
    そのまま残すので、プロジェクトが戻ってきても、ユーザーが workspace から
    外したルールは再び追加されない。記録が変わる場合のみ書き換える。
    """
    merged = {path: sorted(rules) for path, rules in load_seen_rules(state_path).items()}
    merged.update({path: list(rules) for path, rules in projects.items()})
    record = {"projects": dict(sorted(merged.items()))}
    try:
        if json.loads(state_path.read_text()) == record:
            return
    except (OSError, ValueError):
        pass
    _write_json(state_path, record)


def _write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")


def read_workspace_settings(path: Path):
    """Returns the parsed workspace settings, or None when the file cannot be
    edited safely: unreadable, not valid JSON (including non-UTF-8), a
    top-level value that is not an object, or "permissions" / "permissions.deny"
    of an unexpected type.

    workspace の設定をパースして返す。安全に編集できない場合（読めない、不正な
    JSON（UTF-8でないものを含む）、トップレベルがオブジェクトでない、
    "permissions" / "permissions.deny" の型が想定外）は None を返す。
    """
    try:
        data = json.loads(path.read_text())
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict):
        return None
    perms = data.get("permissions")
    if perms is not None and not isinstance(perms, dict):
        return None
    if isinstance(perms, dict) and "deny" in perms and not isinstance(perms["deny"], list):
        return None
    return data


def new_rules(projects: dict, seen: dict) -> list:
    """Deny rules that some project has now but did not have when the record
    was last saved (sorted, deduplicated).

    いずれかのプロジェクトが今持っていて、前回の記録時には持っていなかった
    deny ルール（ソート+重複排除）。
    """
    added = set()
    for path, rules in projects.items():
        added.update(set(rules) - seen.get(path, set()))
    return sorted(added)


def main() -> None:
    lang_ja = os.environ.get("LANG", "").startswith("ja_JP") or os.environ.get("LC_ALL", "").startswith("ja_JP")
    msgs = get_messages(lang_ja)

    config = load_startup_config()
    verbosity = config["verbosity"]

    workspace_root = _workspace_root()
    workspace_settings = workspace_root / ".claude" / "settings.json"
    state_path = _state_path(workspace_root)

    projects = collect_project_deny(workspace_root)
    all_rules = sorted({rule for rules in projects.values() for rule in rules})

    if not workspace_settings.is_file():
        # No workspace file: create it from every project rule, ignoring the
        # record (deleting the file is how the user starts over).
        # workspace のファイルが無い: 記録は無視して全プロジェクトのルールから
        # 作成する（ファイルの削除がやり直しの手順）。
        print_detail(msgs["NO_SETTINGS"], verbosity)
        if not all_rules:
            print_detail(msgs["NO_PROJECT"], verbosity)
            sys.exit(0)
        _write_json(workspace_settings, {"permissions": {"deny": all_rules}})
        save_seen_rules(state_path, projects)
        if is_verbose(verbosity):
            print(f"{GREEN}{msgs['CREATED']}{NC}")
        else:
            print_default(msgs["SUMMARY_CREATED"] % len(projects), verbosity)
        sys.exit(0)

    data = read_workspace_settings(workspace_settings)
    if data is None:
        print_warning(msgs["INVALID"])
        sys.exit(0)

    permissions = data.get("permissions") or {}
    current_deny = list(permissions.get("deny", []))
    to_add = [rule for rule in new_rules(projects, load_seen_rules(state_path)) if rule not in current_deny]

    if to_add:
        data["permissions"] = {**permissions, "deny": current_deny + to_add}
        _write_json(workspace_settings, data)

    # Nothing to record when no project has settings at all (keeps a fresh
    # workspace free of an empty state file).
    # プロジェクトの設定が1つも無いときは記録しない（空の状態ファイルを作らない）。
    if projects or state_path.exists():
        save_seen_rules(state_path, projects)

    if to_add:
        if is_verbose(verbosity):
            print(f"{GREEN}{msgs['ADDED'] % len(to_add)}{NC}")
        else:
            print_default(msgs["SUMMARY_MERGED"] % len(to_add), verbosity)
    elif is_verbose(verbosity):
        print(f"{GREEN}{msgs['UP_TO_DATE']}{NC}")
    else:
        print_default(msgs["SUMMARY_UP_TO_DATE"], verbosity)


if __name__ == "__main__":
    main()
