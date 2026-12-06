#!/usr/bin/env python3
# backup-sessions.py
# Backs up Claude Code session transcripts (all projects, including subagent transcripts and
# tool results) to .sandbox/backups/claude-projects/. Copies only new or changed files and
# never deletes from the backup. memory/ is excluded; use claude-data.py --copy for that.
# @advertise: true
# ---
# Claude Code の会話記録（全プロジェクト。サブエージェントの記録とツール出力を含む）を
# .sandbox/backups/claude-projects/ にバックアップする。新しいファイルと変わったファイルだけを
# コピーし、バックアップ側からは削除しない。memory/ は対象外（claude-data.py --copy を使う）。

import argparse
import os
import shutil
import stat
import sys
from collections.abc import Callable
from pathlib import Path

CLAUDE_DIR = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
WORKSPACE = Path(os.environ.get("WORKSPACE") or "/workspace")
SOURCE = CLAUDE_DIR / "projects"
DEFAULT_DEST = WORKSPACE / ".sandbox" / "backups" / "claude-projects"

# Filesystems store timestamps with different precision, so a copied mtime may
# not match its source exactly.
# ファイルシステムごとに時刻の精度が違い、コピーした mtime が完全には一致しないことがある。
MTIME_TOLERANCE_SECONDS = 1.0

# Left free on the destination disk after the copy.
# コピー後に保存先ディスクへ残す空き容量。
RESERVED_FREE_BYTES = 1024**3


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        usage="%(prog)s [--dest <dir>] [--dry-run]",
        description="Back up Claude Code session transcripts. / Claude Code の会話記録をバックアップする。",
        epilog="Exit codes: 0 = everything is backed up, 1 = some files were not backed up, "
        "2 = nothing was done (bad arguments, missing source, or not enough disk space)",
    )
    parser.add_argument(
        "--dest",
        default=str(DEFAULT_DEST),
        help="backup directory / 保存先 (default: %(default)s)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="show what would be copied without writing / 書き込まずに内容だけ表示",
    )
    args = parser.parse_args()
    if not args.dest:
        parser.error("--dest requires a directory")
    return args


def abort(message: str) -> None:
    print(f"Error: {message}", file=sys.stderr)
    sys.exit(2)


def describe(error: OSError) -> str:
    return error.strerror or str(error)


def human_size(size: int) -> str:
    return f"{size / 1024**2:.1f} MB"


def source_files(on_error: Callable[[Path, str], None]) -> list[Path]:
    """Files to back up, relative to SOURCE (<project>/..., without <project>/memory/).
    A file or folder that cannot be read or checked, or a symlink to a folder
    (not followed), is passed to on_error, not skipped silently.
    読めない・調べられないファイルやフォルダと、フォルダへのシンボリックリンク
    （たどらない）は、黙って飛ばさず on_error に渡す。"""

    def walk_error(error: OSError) -> None:
        rel = Path(error.filename).relative_to(SOURCE)
        # SOURCE itself would otherwise be shown as ".".
        # そのままだと SOURCE 自身が "." と表示されてしまう。
        on_error(rel if rel.parts else SOURCE, describe(error))

    files = []
    for dirpath, dirnames, filenames in os.walk(SOURCE, onerror=walk_error):
        folder = Path(dirpath)
        if folder.parent == SOURCE and "memory" in dirnames:
            dirnames.remove("memory")
        # os.lstat / os.stat, not Path.is_symlink / is_file: since Python 3.14 the
        # Path methods return False for an entry that cannot be accessed (such as
        # one in a folder that can be listed but not entered), which would skip
        # it silently instead of reporting it.
        # Path.is_symlink / is_file ではなく os.lstat / os.stat を使う。Python 3.14
        # 以降の Path のメソッドは、アクセスできない項目（一覧はできても中に
        # 入れないフォルダの中など）に False を返すので、報告されずに飛ばされてしまう。
        for name in list(dirnames):
            path = folder / name
            try:
                linked = stat.S_ISLNK(os.lstat(path).st_mode)
            except OSError as error:
                on_error(path.relative_to(SOURCE), describe(error))
                dirnames.remove(name)
                continue
            if linked:
                on_error(
                    path.relative_to(SOURCE),
                    "symlink to a folder, not followed (replace the link with the folder, "
                    "or back up its target separately) / フォルダへのリンクはたどりません"
                    "（リンクを実際のフォルダに置き換えるか、リンク先を別にバックアップしてください）",
                )
        for name in filenames:
            path = folder / name
            try:
                mode = os.stat(path).st_mode
            except FileNotFoundError:
                # A broken symlink, or a file deleted since the folder was listed.
                # 壊れたシンボリックリンクか、一覧を取ったあとで消えたファイル。
                continue
            except OSError as error:
                on_error(path.relative_to(SOURCE), describe(error))
                continue
            if stat.S_ISREG(mode):
                files.append(path.relative_to(SOURCE))
    return sorted(files)


def classify(src: Path, dest: Path) -> str:
    """Returns "new", "updated", "unchanged" or "shrunk".

    Claude Code only appends to transcripts (*.jsonl). One that is smaller than
    its backup has probably lost data, so the backup must not be overwritten.

    会話記録（*.jsonl）は追記されるだけなので、バックアップより小さい場合は
    中身が失われた可能性が高い。そのためバックアップを上書きしてはならない。
    """
    if not dest.exists():
        return "new"
    s, d = src.stat(), dest.stat()
    if src.suffix == ".jsonl" and s.st_size < d.st_size:
        return "shrunk"
    if s.st_size == d.st_size and abs(s.st_mtime - d.st_mtime) <= MTIME_TOLERANCE_SECONDS:
        return "unchanged"
    return "updated"


def copy_atomic(src: Path, dest: Path) -> None:
    """Copies via a temp file, so an interrupted run never damages an existing backup.
    一時ファイル経由でコピーし、中断しても既存のバックアップを壊さないようにする。"""
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.tmp")
    try:
        shutil.copy2(src, tmp)
        os.replace(tmp, dest)
    finally:
        tmp.unlink(missing_ok=True)


def main() -> None:
    args = parse_args()
    dest_root = Path(args.dest).expanduser().resolve()

    # os.stat, not Path.is_dir, for the reason given in source_files.
    # Path.is_dir ではなく os.stat を使う。理由は source_files のコメントと同じ。
    try:
        source_is_dir = stat.S_ISDIR(os.stat(SOURCE).st_mode)
    except FileNotFoundError:
        source_is_dir = False
    except OSError as e:
        abort(f"cannot read the source: {SOURCE}: {describe(e)}")
    if not source_is_dir:
        abort(f"source not found: {SOURCE}")
    if dest_root.is_relative_to(SOURCE.resolve()):
        abort(f"--dest must be outside the source: {SOURCE}")

    counts = {"new": 0, "updated": 0, "unchanged": 0, "shrunk": 0}
    to_copy: list[tuple[Path, str]] = []
    copy_bytes = 0
    errors = 0

    def report_error(rel: Path, message: str) -> None:
        nonlocal errors
        errors += 1
        print(f"ERROR: {rel}: {message}", file=sys.stderr)

    for rel in source_files(report_error):
        try:
            state = classify(SOURCE / rel, dest_root / rel)
            size = (SOURCE / rel).stat().st_size
        except OSError as e:
            report_error(rel, describe(e))
            continue
        if state in ("new", "updated"):
            to_copy.append((rel, state))
            copy_bytes += size
            continue
        counts[state] += 1
        if state == "shrunk":
            print(
                f"WARNING: {rel} is smaller than its backup; the backup was kept as is. "
                f"To accept the smaller file, delete the backup: {dest_root / rel} "
                "/ バックアップより小さいため、上書きしませんでした。"
                "小さいほうを受け入れるなら、バックアップを削除してください。",
                file=sys.stderr,
            )

    if not args.dry_run and to_copy:
        try:
            # Checked before creating dest_root, so that exit 2 leaves nothing behind.
            # dest_root を作る前に確かめ、exit 2 のときに何も残さないようにする。
            existing = dest_root
            while not existing.exists():
                existing = existing.parent
            free = shutil.disk_usage(existing).free
            if copy_bytes + RESERVED_FREE_BYTES > free:
                abort(f"not enough disk space: need {human_size(copy_bytes)}, free {human_size(free)} ({dest_root})")
            if not dest_root.exists():
                # Transcripts can contain secrets that appeared in a conversation.
                # 会話記録には、会話中に出た秘密情報が含まれることがある。
                dest_root.mkdir(parents=True)
                dest_root.chmod(0o700)
        except OSError as e:
            abort(f"cannot prepare the backup directory: {dest_root}: {describe(e)}")

    for rel, state in to_copy:
        if not args.dry_run:
            try:
                copy_atomic(SOURCE / rel, dest_root / rel)
            except OSError as e:
                report_error(rel, describe(e))
                continue
        counts[state] += 1

    if args.dry_run:
        print("Dry run: nothing was written. / 確認のみ。書き込みはしていません。")
    print(f"New: {counts['new']}, updated: {counts['updated']}, unchanged: {counts['unchanged']}")
    print(f"Size to copy: {human_size(copy_bytes)}")
    if counts["shrunk"] or errors:
        print(f"Not backed up: {counts['shrunk']} smaller than backup, {errors} error(s)")
    print(f"Backup: {dest_root}")

    sys.exit(1 if counts["shrunk"] or errors else 0)


if __name__ == "__main__":
    main()
