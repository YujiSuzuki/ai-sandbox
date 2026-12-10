#!/usr/bin/env python3
# add-nested-repos-to-git-exclude.py
# Find git repositories nested in the workspace and, one by one with a Yes/No question,
# add them to the workspace repo's .git/info/exclude so the outer repository ignores them.
#
# Usage: .sandbox/scripts/add-nested-repos-to-git-exclude.py [--dry-run] [--include-top-level]
#   --dry-run:           List what would be offered and the line each would add; no prompts, no writes
#   --include-top-level: Also offer files and directories directly under the workspace that the
#                        outer repo neither tracks nor already ignores (tracked ones are skipped:
#                        ignoring them would have no effect)
#
# Why .git/info/exclude: same syntax as .gitignore, but local to this clone -- it is not
#        committed or shared, so the tracked .gitignore stays untouched.
# Scope: directories up to 2 levels below the workspace that contain .git (directory or file),
#        the same reach as the startup "nested repo" scan. Answers are saved immediately, so
#        aborting midway (Ctrl-C / EOF) keeps the earlier "yes" answers.
# Note:  Ignoring does not untrack files the outer repository already tracks. The script
#        only prints the `git rm -r --cached` command for those; it never runs it.
#
# IMPORTANT: Must run inside AI Sandbox container (not on host OS).
# @env: container
# ---
# ワークスペース内にあるネストされた git リポジトリを探し、1件ずつ Yes/No で確認しながら
# ワークスペースのリポジトリの .git/info/exclude に追加する（外側のリポジトリが無視するようにする）。
#
# 使用法: .sandbox/scripts/add-nested-repos-to-git-exclude.py [--dry-run] [--include-top-level]
#   --dry-run:           確認対象と追記される行を表示するのみ（質問も書き込みも行わない）
#   --include-top-level: ワークスペース直下のファイル・ディレクトリのうち、外側リポジトリが
#                        追跡も除外もしていないものも対象にする（追跡済みのものは、無視設定しても
#                        効果がないため対象外）
#
# .git/info/exclude を使う理由: 書式は .gitignore と同じだが、この clone 内だけで有効で
#       コミット・共有されないため、追跡対象の .gitignore には手を加えない。
# 対象: ワークスペースから2階層以内で .git（ディレクトリまたはファイル）を持つディレクトリ。
#       起動時の「ネストされたリポジトリ」スキャンと同じ範囲。回答は都度保存されるため、
#       途中で中断（Ctrl-C / EOF）しても、それまでの「yes」は残る。
# 注意: 無視設定は、外側のリポジトリが既に追跡しているファイルの追跡を解除しない。
#       その場合は `git rm -r --cached` コマンドを表示するだけで、実行はしない。

import os
import shlex
import subprocess
import sys
from pathlib import Path

from _python_common import backup_file, cleanup_backups, is_lang_ja, load_startup_config, print_footer, print_title

# ─── Host OS guard / ホストOSガード ─────────────────────────────

if not os.environ.get("SANDBOX_ENV") and not os.path.isfile("/.dockerenv"):
    if is_lang_ja():
        print("❌ このスクリプトはホストOSでは実行できません。")
        print()
        print("以下のいずれかの環境で実行してください：")
        print("  • AI Sandbox のターミナル")
        print("  • cli_sandbox/ai_sandbox.sh")
    else:
        print("❌ This script cannot be run on the host OS.")
        print()
        print("Please run in one of these environments:")
        print("  • AI Sandbox terminal")
        print("  • cli_sandbox/ai_sandbox.sh")
    sys.exit(1)

WORKSPACE = Path(os.environ.get("WORKSPACE", "/workspace"))

# Repos at depth 1..MAX_REPO_DEPTH below the workspace are offered (find -maxdepth 3 on ".git").
# ワークスペースの下 1..MAX_REPO_DEPTH 階層のリポジトリが対象（".git" に対する find -maxdepth 3 と同じ範囲）。
MAX_REPO_DEPTH = 2
SKIP_DIRS = {".git", "node_modules"}

SECTION_HEADER = "# Local excludes (add-nested-repos-to-git-exclude.py) / ローカル除外（add-nested-repos-to-git-exclude.py）"

DRY_RUN = "--dry-run" in sys.argv[1:]
INCLUDE_TOP_LEVEL = "--include-top-level" in sys.argv[1:]


def get_messages(lang_ja: bool) -> dict:
    if lang_ja:
        return {
            "TITLE": "📦 ネストされたリポジトリを .git/info/exclude に追加",
            "LOCAL_NOTE": "（.git/info/exclude はこの clone だけで有効です。コミットも共有もされません）",
            "NOT_GIT": "❌ ワークスペースは git リポジトリではありません（.git が見つかりません）:",
            "NONE_FOUND": "✅ 追加するものはありません。",
            "FOUND_COUNT": "件見つかりました。1件ずつ確認します。",
            "QUESTION": "を .git/info/exclude に追加しますか？ [y/N]",
            "INVALID": "   y か n で答えてください（Enter だけの場合は n 扱い）",
            "ADDED": "✅ 追加しました",
            "SKIPPED": "⏭️  追加しませんでした",
            "BACKUP": "バックアップを作成しました:",
            "TRACKED": "⚠️  外側のリポジトリが既に追跡しているため、除外設定だけでは追跡は外れません。追跡を外すには:",
            "ABORTED": "❌ 入力が終了したため中断しました（ここまでの回答は保存済み）",
            "SUMMARY_HEADER": "完了！",
            "SUMMARY_ADDED": "追加したもの:",
            "SUMMARY_SKIPPED": "追加しなかった件数:",
            "SUMMARY_NONE": "変更はありませんでした",
            "DRY_RUN_HEADER": "🔍 ドライラン: 変更は行われません",
            "DRY_RUN_ADD": "  追加される行 →",
        }
    return {
        "TITLE": "📦 Add nested repositories to .git/info/exclude",
        "LOCAL_NOTE": "(.git/info/exclude applies to this clone only -- it is never committed or shared)",
        "NOT_GIT": "❌ The workspace is not a git repository (no .git found):",
        "NONE_FOUND": "✅ Nothing to add.",
        "FOUND_COUNT": "item(s) found. Reviewing one at a time.",
        "QUESTION": "Add to .git/info/exclude? [y/N]",
        "INVALID": "   Please answer y or n (a bare Enter counts as n)",
        "ADDED": "✅ Added",
        "SKIPPED": "⏭️  Not added",
        "BACKUP": "Backup created:",
        "TRACKED": "⚠️  The outer repository already tracks this path, so ignoring alone will not untrack it. To untrack:",
        "ABORTED": "❌ Input ended, aborting (answers so far are already saved)",
        "SUMMARY_HEADER": "Done!",
        "SUMMARY_ADDED": "Added:",
        "SUMMARY_SKIPPED": "Not added:",
        "SUMMARY_NONE": "No changes were made",
        "DRY_RUN_HEADER": "🔍 Dry-run: no changes will be made",
        "DRY_RUN_ADD": "  Line to add ->",
    }


# ============================================================
# Outer repository / 外側リポジトリ
# ============================================================

def git(*args: str) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(WORKSPACE), *args], capture_output=True, text=True)


def exclude_path() -> Path | None:
    """The outer repo's info/exclude, or None if the workspace itself is not a repo.
    Asking git (instead of assuming .git/info/exclude) covers a .git *file* (worktree,
    submodule). The explicit .git check keeps a workspace that merely sits inside some
    other repository from writing into that one.

    外側リポジトリの info/exclude。ワークスペース自体がリポジトリでなければ None。
    パスは git に尋ねる（.git がファイルの worktree / submodule でも正しく解決される）。
    .git の存在確認を併用し、他リポジトリの内側にあるだけのワークスペースが
    そちらへ書き込むのを防ぐ。
    """
    if not os.path.lexists(WORKSPACE / ".git"):
        return None
    result = git("rev-parse", "--git-path", "info/exclude")
    if result.returncode != 0 or not result.stdout.strip():
        return None
    return WORKSPACE / result.stdout.strip()  # absolute stays absolute / 絶対パスはそのまま


def is_ignored_by_git(rel: str) -> bool:
    """Already covered by any rule the outer repo applies (.gitignore, exclude file,
    globs, any spelling). A git failure counts as "not ignored" so the item is still offered.

    外側のリポジトリが適用するいずれかの規則（.gitignore、exclude ファイル、グロブ、
    どの書き方でも）で既に除外されているか。git が失敗した場合は「除外されていない」
    扱いとし、項目は提示される。
    """
    return git("check-ignore", "-q", "--", rel).returncode == 0


def is_tracked_by_outer(rel: str) -> bool:
    return bool(git("ls-files", "--", rel).stdout.strip())


# ============================================================
# Discovery / 検出
# ============================================================

def find_nested_repos() -> list:
    """Relative paths (sorted, parents before children) of directories under the
    workspace that hold a .git entry. Symlinked directories are not followed, so a
    link into another repo is never offered.

    ワークスペース配下で .git を持つディレクトリの相対パス（親が子より先になるようソート済み）。
    シンボリックリンクのディレクトリは辿らないため、他リポジトリへのリンクは対象にならない。
    """
    found = []
    for dirpath, dirnames, _ in os.walk(WORKSPACE):
        rel = os.path.relpath(dirpath, WORKSPACE)
        depth = 0 if rel == "." else rel.count(os.sep) + 1
        if depth >= 1 and os.path.lexists(os.path.join(dirpath, ".git")):
            found.append(rel)
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS) if depth < MAX_REPO_DEPTH else []
    return sorted(found)


def find_top_level_untracked() -> list:
    """Names directly under the workspace that the outer repo neither tracks nor ignores.
    Asking git (--others --exclude-standard --directory) applies .gitignore, the exclude
    file and global ignores exactly as git would. A directory that holds any tracked file
    is reported by its inner untracked files only, so the "no slash left" filter drops it.

    ワークスペース直下で、外側リポジトリが追跡も除外もしていない名前。git に尋ねる
    （--others --exclude-standard --directory）ことで、.gitignore・exclude・グローバル除外を
    git と同じ規則で適用する。追跡済みファイルを含むディレクトリは配下の未追跡ファイルの
    パスで報告されるため、「スラッシュが残るものを除く」フィルタで落ちる。
    """
    result = git("ls-files", "-z", "--others", "--exclude-standard", "--directory", "--no-empty-directory")
    names = (e.rstrip("/") for e in result.stdout.split("\0") if e)
    return [n for n in names if "/" not in n]


def is_real_dir(rel: str) -> bool:
    """Directory in git's eyes: a symlink to a directory is a file (a trailing-slash
    pattern would not match it).

    git から見てディレクトリか。ディレクトリへのシンボリックリンクは git にとってファイル
    （末尾スラッシュ付きパターンにはマッチしない）。
    """
    path = WORKSPACE / rel
    return path.is_dir() and not path.is_symlink()


def escape_pattern(path: str) -> str:
    """Escape what a gitignore-style file would otherwise read as pattern syntax.

    gitignore 形式のファイルがパターン構文として解釈してしまう文字をエスケープする。
    """
    out = "".join("\\" + c if c in "\\*?[]" else c for c in path)
    if out.startswith(("#", "!")):
        out = "\\" + out
    if out.endswith(" "):
        out = out[:-1] + "\\ "
    return out


def pattern_for(rel: str) -> str:
    return f"/{escape_pattern(rel)}/" if is_real_dir(rel) else f"/{escape_pattern(rel)}"


def label_for(rel: str) -> str:
    """Item header: 📦 nested repo, 📁 plain directory, 📄 file.

    項目の見出し: 📦 ネストされたリポジトリ、📁 通常のディレクトリ、📄 ファイル。
    """
    if not is_real_dir(rel):
        return f"📄 {rel}"
    marker = "📦" if os.path.lexists(WORKSPACE / rel / ".git") else "📁"
    return f"{marker} {rel}/"


# ============================================================
# Writing / 書き込み
# ============================================================

class ExcludeWriter:
    """Appends lines to the exclude file, backing up an existing file once per run
    and adding the section header once.

    exclude ファイルへ行を追記する。既存ファイルのバックアップとセクション見出しの追加は
    実行ごとに1回だけ行う。
    """

    def __init__(self, path: Path, backup_keep_count: str, msgs: dict):
        self.path = path
        self.backup_keep_count = backup_keep_count
        self.msgs = msgs
        self.started = False

    def append(self, pattern: str) -> None:
        text = self.path.read_text() if self.path.is_file() else ""
        if not self.started:
            self.started = True
            if self.path.is_file():
                backup_path = backup_file(str(self.path), "workspace")
                cleanup_backups("workspace.exclude.*", self.backup_keep_count)
                print(f"   {self.msgs['BACKUP']} {backup_path}")
        add = ""
        if text and not text.endswith("\n"):
            add += "\n"
        if SECTION_HEADER not in text.splitlines():
            if text.strip():
                add += "\n"
            add += SECTION_HEADER + "\n"
        add += pattern + "\n"
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with open(self.path, "a") as f:
            f.write(add)


def ask_yes_no(msgs: dict) -> bool:
    """Read y/n from stdin (Enter = no), re-asking on anything else. EOF aborts.

    標準入力から y/n を読む（Enter は no）。それ以外は聞き直す。EOF で中断。
    """
    while True:
        try:
            answer = input().strip().lower()
        except EOFError:
            print(msgs["ABORTED"])
            sys.exit(1)
        if answer in ("y", "yes"):
            return True
        if answer in ("", "n", "no"):
            return False
        print(msgs["INVALID"])


# ============================================================
# Main / メイン処理
# ============================================================

def main() -> None:
    msgs = get_messages(is_lang_ja())
    config = load_startup_config()
    verbosity = config["verbosity"]

    print_title(msgs["TITLE"], verbosity)
    print(msgs["LOCAL_NOTE"])
    print()

    exclude = exclude_path()
    if exclude is None:
        print(f"{msgs['NOT_GIT']} {WORKSPACE}")
        sys.exit(1)

    covered = []  # rel paths whose subtree is already ignored / 配下が除外済みの相対パス
    candidates = []
    found = set(find_nested_repos())
    if INCLUDE_TOP_LEVEL:
        found.update(find_top_level_untracked())
    for rel in sorted(found):
        if any(rel.startswith(c + os.sep) for c in covered):
            continue
        if is_ignored_by_git(rel):
            covered.append(rel)
            continue
        candidates.append(rel)

    if not candidates:
        print(msgs["NONE_FOUND"])
        print_footer(verbosity)
        return

    if DRY_RUN:
        print(msgs["DRY_RUN_HEADER"])
        print()
        for rel in candidates:
            print(label_for(rel))
            print(f"{msgs['DRY_RUN_ADD']} {pattern_for(rel)}")
            print()
        print_footer(verbosity)
        return

    print(f"{len(candidates)} {msgs['FOUND_COUNT']}")
    print()

    writer = ExcludeWriter(exclude, config["backup_keep_count"], msgs)
    added = []
    skipped = 0
    accepted = []  # parents accepted in this run; their children are no longer asked / 今回追加した親（配下は聞かない）

    for rel in candidates:
        if any(rel.startswith(a + os.sep) for a in accepted):
            continue
        print(label_for(rel))
        print(f"   {pattern_for(rel)}  {msgs['QUESTION']}")
        if ask_yes_no(msgs):
            writer.append(pattern_for(rel))
            print(f"   {msgs['ADDED']}")
            added.append(rel)
            accepted.append(rel)
            if is_tracked_by_outer(rel):
                print(f"   {msgs['TRACKED']}")
                print(f"     git rm -r --cached {shlex.quote(rel)}")
        else:
            print(f"   {msgs['SKIPPED']}")
            skipped += 1
        print()

    print("━" * 60)
    print(msgs["SUMMARY_HEADER"])
    print()
    if not added:
        print(msgs["SUMMARY_NONE"])
    else:
        print(msgs["SUMMARY_ADDED"])
        for rel in added:
            print(f"   ✅ {pattern_for(rel)}")
        print(f"{msgs['SUMMARY_SKIPPED']} {skipped}")
    print_footer(verbosity)


if __name__ == "__main__":
    main()
