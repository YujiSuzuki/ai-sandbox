# AI Sandbox の更新

[English version here](updating.md)

配布元の AI Sandbox から更新を取り込む方法を説明します。

[← README に戻る](../README.ja.md)

---

## 起動時の自動更新チェック

AI Sandbox の起動時に新しいリリースを自動チェックします。新バージョンがあると以下のような通知が表示されます：

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📦 更新チェック
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  現在のバージョン:  v1.1.0
  最新バージョン:   v1.2.0

  💡 AIに更新を依頼できます
   例: 「最新バージョンに更新して」

  リリースノート:
    https://github.com/YujiSuzuki/ai-sandbox/releases
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### 設定

更新チェックの設定は `.sandbox/config/template-source.conf` で管理します：

```bash
TEMPLATE_REPO="YujiSuzuki/ai-sandbox"
CHECK_UPDATES="true"           # "false" で無効化
CHECK_INTERVAL_HOURS="24"      # チェック間隔（0 = 毎回）
CHECK_CHANNEL="all"            # "all" = プレリリース含む, "stable" = 正式リリースのみ
```

| `CHECK_CHANNEL` | 動作 | ユースケース |
|---|---|---|
| `"all"`（デフォルト） | プレリリースを含む全リリースをチェック | バグ修正や改善をすぐに受け取りたい |
| `"stable"` | 正式リリースのみチェック | 安定版マイルストーンだけ追いたい |

---

## AI アシスタントで簡単に更新

もっとも手軽な方法は、AI アシスタントに頼むことです：

```
あなた: 「最新バージョンに更新して」
```

AI アシスタントが以下を行います：
1. 新バージョンの変更内容を確認
2. カスタマイズとの競合を検出
3. 変更内容と影響を説明
4. 確認を得てから更新を適用
5. 必要なコンポーネント（SandboxMCP等）をリビルド

clone・「Use this template」・ZIP のどの場合でも、AI アシスタントがセットアップ方法を判断して適切に対応します。

---

## 手動での更新

手順はプロジェクトのセットアップ方法によって異なります。

更新の前に、自分の変更をコミットしておいてください。コミットしていない変更があると、マージが途中で止まることがあります。

### git clone した場合

```bash
# 1. 新しい変更を確認
git fetch origin main
git log HEAD..origin/main --oneline

# 2. 変更を取り込む
git pull --no-rebase origin main

# 3. リビルド（下記「更新後の作業」参照）
```

`--no-rebase` は、自分のコミットを残したままマージするための指定です。付けないと、自分のコミットがある場合に Git がエラーで止まることがあります。

> **注意:** `origin` を自分のリポジトリに付け替えた場合は、上のコマンドの `origin` を `upstream` に読み替えてください。どちらが配布元かは `git remote -v` で確認できます。

### ZIP でダウンロードした場合

1. [リポジトリページ](https://github.com/YujiSuzuki/ai-sandbox)から最新の ZIP をダウンロード（**「Code」** → **「Download ZIP」**）
2. 新しいファイルと現在のプロジェクトを比較して、必要な変更を手動で適用
3. インフラ部分（`.sandbox/`、`.devcontainer/`、`cli_sandbox/`）を重点的に確認

### GitHub テンプレートから作成した場合

テンプレートから作成したリポジトリには **upstream との自動的な接続がありません**。以下のいずれかの方法で更新を取り込みます。

#### 方法A: リリースノートを見て手動適用（最もシンプル）

1. [リリースノート](https://github.com/YujiSuzuki/ai-sandbox/releases)で変更内容を確認
2. 必要な変更を手動でプロジェクトに適用

向いているケース：更新が小規模または頻度が低い場合、テンプレートから大きく変更している場合

#### 方法B: upstream remote を追加してマージ

テンプレートから作成したリポジトリは、元リポジトリと履歴がつながっていません。そのまま `git merge` を実行すると `refusing to merge unrelated histories` というエラーで止まります。

**初回のみ:** 作成時点のテンプレートのコミットを探し、履歴をつなぎます。

```bash
git remote add upstream https://github.com/YujiSuzuki/ai-sandbox.git
git fetch upstream main

# 最初のコミットと中身が同じ、元リポジトリのコミットを探す
first=$(git rev-list --max-parents=0 HEAD)
tree=$(git rev-parse "$first^{tree}")
base=$(git log upstream/main --format='%H %T' | awk -v t="$tree" '$2 == t { print $1; exit }')
echo "$base"
```

何も表示されなければ、該当するコミットが見つかっていません。次へ進まず、方法Aを使うか、AI アシスタントに相談してください。

コミットの ID が表示されたら、同じターミナルで履歴をつなぎます。ファイルの中身は変わりません。

```bash
git merge -s ours --allow-unrelated-histories --no-edit "$base"
```

**毎回:** 更新を取り込みます。

```bash
git pull --no-rebase upstream main
```

> **注意:** テンプレートと自分の両方で同じ箇所を変更している場合は、コンフリクトが発生します。手動で解消してください。

向いているケース：今後も更新を取り込んでいきたい場合

#### 方法C: GitHub Actions で自動同期

[actions-template-sync](https://github.com/AndreasAugustin/actions-template-sync) を使うと、テンプレートの更新を自動的にプルリクエストとして受け取れます：

```yaml
# .github/workflows/template-sync.yml
name: Template Sync
on:
  schedule:
    - cron: "0 0 * * 0"  # 毎週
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

テンプレートに変更があると PR が作成されるので、内容を確認してからマージできます。

向いているケース：最小限の手間で常に最新の状態を保ちたいチーム

---

更新で重要なのはインフラ部分（`.sandbox/`、`.devcontainer/`、`cli_sandbox/`）です。

---

## 更新後の作業

どの方法で更新しても、変更内容に応じてコンポーネントのリビルドが必要です。

> **注意:** SandboxMCPとHostMCPは、このリポジトリとは別のプロジェクト（[sandbox-mcp](https://github.com/YujiSuzuki/sandbox-mcp)、[hostmcp](https://github.com/YujiSuzuki/hostmcp)）で、それぞれ独自のリリースサイクルを持ちます。このリポジトリのサブディレクトリではないため、`git pull`／マージしても、インストール済みのバージョンが変わることはありません。`ai-sandbox` を更新したかどうかに関係なく、いつでも独立して更新してください：
>
> ```bash
> # SandboxMCP（AI Sandbox内で実行）
> .sandbox/scripts/check-sandbox-mcp-updates.py --auto-update
> # または: go install github.com/YujiSuzuki/sandbox-mcp@latest
>
> # HostMCP（ホストOS上で実行）
> go install github.com/YujiSuzuki/hostmcp@latest
> ```

### VS Code の再起動または MCP の再接続

- **簡易**: Claude Code で `/mcp` → 「Reconnect」
- **完全**: VS Code を再起動（macOS: Cmd+Q / Windows/Linux: Alt+F4）

### リビルドが必要かどうかの判断

更新の差分を確認して、どのディレクトリが変更されたかを見ます：

```bash
# 取り込む前（配布元が upstream の場合は、origin を upstream に読み替え）
git diff HEAD...origin/main --stat

# 取り込んだ直後
git diff ORIG_HEAD HEAD --stat
```

| 変更されたディレクトリ | 必要な作業 |
|---|---|
| `.devcontainer/` | DevContainer をリビルド |
| `.sandbox/scripts/` | リビルド不要（直接使用される） |
