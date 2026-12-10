#!/bin/bash
# test-github-release.sh
# Test github-release.py: version validation, --repo, draft generation, and publish (tag + push)
#
# github-release.py のテスト: バージョン検証、--repo、ドラフト生成、リリース実行（タグ作成・push）
#
# Usage: .sandbox/scripts/test-github-release.sh
#
# Category: test
# Env: container

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$SCRIPT_DIR/github-release.py"

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0
TEMP_DIRS=()

pass() { echo -e "${GREEN}✅ PASS${NC}: $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { echo -e "${RED}❌ FAIL${NC}: $1"; TESTS_FAILED=$((TESTS_FAILED + 1)); }

# Create a temp git repo with its own bare "origin" remote (real local push
# target, so tag-push tests exercise the actual `git push` path without
# touching the network / a real GitHub repo).
# 独自のbare "origin" リモートを持つ一時gitリポジトリを作成する（ネットワーク・
# 実際のGitHubリポジトリに触れずに、実際の `git push` の経路をテストできるよう
# 実際にpushできるローカルの対象を用意する）。
make_temp_repo() {
    local tmp bare
    tmp=$(mktemp -d)
    bare=$(mktemp -d)
    TEMP_DIRS+=("$tmp" "$bare")

    git init -q --bare "$bare"

    git -C "$tmp" init -q
    git -C "$tmp" config user.email "test@test.com"
    git -C "$tmp" config user.name "Test"
    git -C "$tmp" remote add origin "$bare"
    echo "hello" > "$tmp/hello.txt"
    git -C "$tmp" add hello.txt
    git -C "$tmp" commit -q -m "Add hello.txt"
    git -C "$tmp" branch -m main
    git -C "$tmp" push -q origin main

    echo "$tmp"
}

cleanup() {
    for d in "${TEMP_DIRS[@]:-}"; do
        [[ -d "$d" ]] && rm -rf "$d" || true
    done
}
trap cleanup EXIT

echo ""
echo "Testing github-release.py"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# ─── Test 1: rejects a non-semver version / Test 1: semver形式でないバージョンを拒否 ───
echo "Test 1: rejects a non-semver version argument"
REPO=$(make_temp_repo)
OUTPUT=$("$SCRIPT" v1 --repo "$REPO" 2>&1 || true)
if echo "$OUTPUT" | grep -qi "semver"; then
    pass "non-semver version rejected with a semver-format error"
else
    fail "non-semver version did not produce the expected error"
    echo "  Output: $OUTPUT"
fi

# ─── Test 2: requires a version argument / Test 2: バージョン引数が必須 ───────────
echo "Test 2: missing version argument exits with error"
REPO=$(make_temp_repo)
OUTPUT=$("$SCRIPT" --repo "$REPO" 2>&1 || true)
if echo "$OUTPUT" | grep -qi "version"; then
    pass "missing version argument exits with a version-related error"
else
    fail "missing version argument did not produce the expected error"
    echo "  Output: $OUTPUT"
fi

# ─── Test 3: --repo with non-existent path exits with error / Test 3: 存在しない --repo はエラー ───
echo "Test 3: non-existent --repo path exits with error"
OUTPUT=$("$SCRIPT" v0.1.0 --repo /nonexistent/path/xyz 2>&1 || true)
if echo "$OUTPUT" | grep -qi "not found\|no such\|directory"; then
    pass "non-existent --repo exits with error message"
else
    fail "non-existent --repo did not produce expected error"
    echo "  Output: $OUTPUT"
fi

# ─── Test 4: draft mode generates a categorized draft in the target repo / Test 4: draftモードで対象リポジトリにドラフト生成 ───
echo "Test 4: draft mode writes ReleaseNotes-draft.md into the target repo"
REPO=$(make_temp_repo)
OUTPUT=$("$SCRIPT" v0.1.0 --repo "$REPO" 2>&1 || true)
if [[ -f "$REPO/ReleaseNotes-draft.md" ]] && grep -q "Add hello.txt" "$REPO/ReleaseNotes-draft.md"; then
    pass "ReleaseNotes-draft.md written with the commit entry"
else
    fail "ReleaseNotes-draft.md missing or missing expected commit entry"
    echo "  Output: $OUTPUT"
fi
if echo "$OUTPUT" | grep -q "### Features"; then
    pass "draft categorizes an Add* commit under Features"
else
    fail "draft did not categorize the Add* commit as a Feature"
fi

# ─── Test 5: publish mode creates and pushes a tag / Test 5: publishモードでタグを作成・push ───
echo "Test 5: publish mode (--notes-file) creates and pushes the tag"
REPO=$(make_temp_repo)
"$SCRIPT" v0.1.0 --repo "$REPO" > /dev/null 2>&1 || true
sed -i.bak 's/<describe change>/Test release/g' "$REPO/ReleaseNotes-draft.md" && rm -f "$REPO/ReleaseNotes-draft.md.bak"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "Add release notes"
echo "y" | "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" > /dev/null 2>&1 || true
if git -C "$REPO" tag | grep -qx "v0.1.0"; then
    pass "publish mode created the local tag"
else
    fail "publish mode did not create the local tag v0.1.0"
fi
BARE_REMOTE=$(git -C "$REPO" remote get-url origin)
if git -C "$BARE_REMOTE" tag | grep -qx "v0.1.0"; then
    pass "publish mode pushed the tag to the remote"
else
    fail "publish mode did not push the tag v0.1.0 to the remote"
fi

# ─── Test 6: publish mode refuses to recreate an existing tag / Test 6: 既存タグの再作成を拒否 ───
echo "Test 6: publish mode refuses a version whose tag already exists"
OUTPUT=$(echo "y" | "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1 || true)
if echo "$OUTPUT" | grep -qi "already exists\|すでに存在します"; then
    pass "existing tag rejected with an already-exists error"
else
    fail "existing tag was not rejected as expected"
    echo "  Output: $OUTPUT"
fi

# ─── Test 7: publish mode with non-existent --notes-file exits with error / Test 7: 存在しない --notes-file はエラー ───
echo "Test 7: non-existent --notes-file exits with error"
REPO=$(make_temp_repo)
OUTPUT=$("$SCRIPT" v0.2.0 --repo "$REPO" --notes-file "$REPO/nonexistent-notes.md" 2>&1 || true)
if echo "$OUTPUT" | grep -qi "not found\|見つかりません"; then
    pass "non-existent --notes-file exits with error message"
else
    fail "non-existent --notes-file did not produce expected error"
    echo "  Output: $OUTPUT"
fi

# ─── Test 8: git push failure is reported, not shown as false success / Test 8: git push失敗を偽の成功と表示しない ───
echo "Test 8: git push failure (broken remote) is reported, not shown as false success"
REPO=$(make_temp_repo)
"$SCRIPT" v0.3.0 --repo "$REPO" > /dev/null 2>&1 || true
sed -i.bak 's/<describe change>/Test release/g' "$REPO/ReleaseNotes-draft.md" && rm -f "$REPO/ReleaseNotes-draft.md.bak"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "Add release notes"
git -C "$REPO" remote set-url origin /nonexistent/bare/path/xyz
set +e
OUTPUT=$(echo "y" | "$SCRIPT" v0.3.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1)
EXIT_CODE=$?
set -e
if [[ "$EXIT_CODE" -ne 0 ]] && ! echo "$OUTPUT" | grep -qi "pushed to origin\|originにpush"; then
    pass "git push failure exits non-zero and does not claim the tag was pushed"
else
    fail "git push failure was not surfaced correctly (exit=$EXIT_CODE)"
    echo "  Output: $OUTPUT"
fi

# ─── Test 9: uncommitted changes to tracked files block publishing / Test 9: 追跡中ファイルの未コミット変更があれば中止 ───
echo "Test 9: uncommitted changes to tracked files block publishing and are listed"
for kind in modified staged renamed copied; do
    REPO=$(make_temp_repo)
    "$SCRIPT" v0.1.0 --repo "$REPO" > /dev/null 2>&1 || true
    if [[ "$kind" == modified ]]; then
        changed="hello.txt"
        echo "changed" >> "$REPO/$changed"
    elif [[ "$kind" == staged ]]; then
        changed="staged-new.txt"
        echo "new" > "$REPO/$changed"
        git -C "$REPO" add "$changed"
    elif [[ "$kind" == renamed ]]; then
        changed="hello.txt -> renamed.txt"
        git -C "$REPO" mv hello.txt renamed.txt
    else
        # git status reports a copy only with this setting, and only when the
        # original is also changed.
        # git status がコピーを出すのは、この設定があり、元のファイルも変更されているときだけ。
        changed="hello.txt -> copied.txt"
        git -C "$REPO" config status.renames copies
        cp "$REPO/hello.txt" "$REPO/copied.txt"
        echo "changed" >> "$REPO/hello.txt"
        git -C "$REPO" add hello.txt copied.txt
    fi
    set +e
    OUTPUT=$(echo "y" | "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1)
    EXIT_CODE=$?
    set -e
    if [[ "$EXIT_CODE" -ne 0 ]] && [[ -z "$(git -C "$REPO" tag)" ]] && echo "$OUTPUT" | grep -qF "$changed"; then
        pass "$kind file blocks publishing and is named in the error"
    else
        fail "$kind file was not handled as expected (exit=$EXIT_CODE)"
        echo "  Output: $OUTPUT"
    fi
done

# ─── Test 10: untracked files are listed but don't block publishing / Test 10: 未追跡ファイルは一覧表示し、中止はしない ───
echo "Test 10: untracked files are listed before the prompt but don't block publishing"
REPO=$(make_temp_repo)
"$SCRIPT" v0.1.0 --repo "$REPO" > /dev/null 2>&1 || true
echo "wip" > "$REPO/作業中.txt"
OUTPUT=$(echo "y" | "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1 || true)
if git -C "$(git -C "$REPO" remote get-url origin)" tag | grep -qx "v0.1.0"; then
    pass "tag pushed although an untracked file exists"
else
    fail "untracked file blocked publishing"
    echo "  Output: $OUTPUT"
fi
NOTES_LINE=$(echo "$OUTPUT" | grep -n "What's Changed" | head -1 | cut -d: -f1 || true)
FILE_LINE=$(echo "$OUTPUT" | grep -nE "^ +作業中\.txt$" | head -1 | cut -d: -f1 || true)
if [[ -n "$NOTES_LINE" && -n "$FILE_LINE" && "$FILE_LINE" -gt "$NOTES_LINE" ]]; then
    pass "untracked file listed by its readable name, after the notes"
else
    fail "untracked file not listed as expected"
    echo "  Output: $OUTPUT"
fi
if echo "$OUTPUT" | grep -qE "^ +ReleaseNotes-draft\.md$"; then
    fail "the notes file itself was listed as left out of the release"
else
    pass "the notes file itself is not listed"
fi

# ─── Test 11: declining after the untracked-file list creates no tag / Test 11: 一覧を見て断ればタグを作らない ───
echo "Test 11: declining the prompt with untracked files present creates no tag"
REPO=$(make_temp_repo)
"$SCRIPT" v0.1.0 --repo "$REPO" > /dev/null 2>&1 || true
echo "wip" > "$REPO/wip.txt"
# Must be listed even when the user's git config hides untracked files.
# ユーザーの git 設定で未追跡ファイルが非表示でも、一覧に出なければならない。
git -C "$REPO" config status.showUntrackedFiles no
OUTPUT=$(echo "n" | "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1 || true)
if echo "$OUTPUT" | grep -qE "^ +wip\.txt$" && [[ -z "$(git -C "$REPO" tag)" ]]; then
    pass "file listed and no tag created"
else
    fail "declining did not behave as expected"
    echo "  Output: $OUTPUT"
fi

# ─── Test 12: names with spaces, and a notes file in an untracked folder / Test 12: 空白を含む名前と、未追跡フォルダ内のノート ───
echo "Test 12: untracked names with spaces are listed unquoted, and a notes file in an untracked folder is not listed"
REPO=$(make_temp_repo)
"$SCRIPT" v0.1.0 --repo "$REPO" > /dev/null 2>&1 || true
mkdir "$REPO/drafts"
mv "$REPO/ReleaseNotes-draft.md" "$REPO/drafts/Release Notes.md"
echo "wip" > "$REPO/my notes.txt"
OUTPUT=$(echo "n" | "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/drafts/Release Notes.md" 2>&1 || true)
if echo "$OUTPUT" | grep -qE "^ +my notes\.txt$"; then
    pass "name with a space listed as is"
else
    fail "name with a space not listed as is"
    echo "  Output: $OUTPUT"
fi
if echo "$OUTPUT" | grep -qE "^ +\"?drafts/"; then
    fail "the notes file or its folder was listed as left out of the release"
    echo "  Output: $OUTPUT"
else
    pass "the notes file in an untracked folder is not listed"
fi

# ─── Test 13: a long untracked list is cut short / Test 13: 長い未追跡ファイルの一覧は途中で省略する ───
echo "Test 13: only the first 20 untracked files are listed, followed by the count of the rest"
REPO=$(make_temp_repo)
"$SCRIPT" v0.1.0 --repo "$REPO" > /dev/null 2>&1 || true
mkdir "$REPO/build"
for i in $(seq 1 25); do echo "x" > "$REPO/build/f$i.txt"; done
for lang in C ja_JP.UTF-8; do
    if [[ "$lang" == C ]]; then more="^ +\.\.\. and 5 more$"; else more="^ +\.\.\.ほか 5 件$"; fi
    OUTPUT=$(echo "n" | LANG="$lang" LC_ALL="$lang" "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1 || true)
    LISTED=$(echo "$OUTPUT" | grep -cE "^ +build/f[0-9]+\.txt$" || true)
    if [[ "$LISTED" -eq 20 ]] && echo "$OUTPUT" | grep -qE "$more"; then
        pass "LANG=$lang: 20 files listed and the remaining 5 counted"
    else
        fail "LANG=$lang: long untracked list not cut short as expected (listed=$LISTED)"
        echo "  Output: $OUTPUT"
    fi
done
rm "$REPO"/build/f2[1-5].txt
OUTPUT=$(echo "n" | LANG=C LC_ALL=C "$SCRIPT" v0.1.0 --repo "$REPO" --notes-file "$REPO/ReleaseNotes-draft.md" 2>&1 || true)
LISTED=$(echo "$OUTPUT" | grep -cE "^ +build/f[0-9]+\.txt$" || true)
if [[ "$LISTED" -eq 20 ]] && ! echo "$OUTPUT" | grep -qE "and [0-9]+ more"; then
    pass "exactly 20 files: all listed, no count line"
else
    fail "exactly 20 files not listed as expected (listed=$LISTED)"
    echo "  Output: $OUTPUT"
fi

# ─── Test 14: draft output tells the reader not to cut the output / Test 14: ドラフトの出力に「出力を切らない」案内を出す ───
echo "Test 14: draft output tells the reader to read the whole output without head/tail"
REPO=$(make_temp_repo)
for lang in C ja_JP.UTF-8; do
    if [[ "$lang" == C ]]; then expect="read the whole output"; else expect="最後まですべて読む"; fi
    OUTPUT=$(LANG="$lang" LC_ALL="$lang" "$SCRIPT" v0.1.0 --repo "$REPO" 2>&1 || true)
    if echo "$OUTPUT" | grep -qi "$expect" && echo "$OUTPUT" | grep -q "head"; then
        pass "LANG=$lang: draft output carries the read-everything notice"
    else
        fail "LANG=$lang: draft output lacks the read-everything notice"
        echo "  Output: $OUTPUT"
    fi
done

# ─── Summary / まとめ ───────────────────────────────────────────────────────────────
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo -e "Results: ${GREEN}${TESTS_PASSED} passed${NC}, ${RED}${TESTS_FAILED} failed${NC}"
echo ""

[[ "$TESTS_FAILED" -eq 0 ]]
