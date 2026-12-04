# 自分のプロジェクトへの適用

[English version here](customization.md)

このプロジェクトを始める方法は3つあります。状況に合ったものを選んでください。

[← README に戻る](../README.ja.md)

---

## プロジェクトの入手方法

| 方法 | GitHub アカウント | 更新の取り込みやすさ |
|---|---|---|
| **git clone**（推奨） | 不要 | 自分の変更を残したまま、Git でマージできる |
| **Use this template** | 必要 | 履歴がつながっていないため、初回だけ準備が必要 |
| **ZIP ダウンロード** | 不要 | 新しい ZIP をダウンロードして手動で適用 |

どの方法でも、AI Sandbox の起動時に新しいリリースがあれば通知されます。更新の手順は[更新ガイド](updating.ja.md)を参照してください。

### 方法1: git clone（推奨）

```bash
git clone https://github.com/YujiSuzuki/ai-sandbox.git
cd ai-sandbox
```

自分のプロジェクトは、この中に別の Git リポジトリとして置けます。そのため、サンドボックス自体を自分の GitHub に置かなくても使えます。

**自分の GitHub に保存したい場合（チームでの共有など）:**

クローンした直後の `origin` は配布元なので、自分の設定は push できません。GitHub で空のリポジトリ（README なし）を作り、`origin` を付け替えてください。

```bash
git remote rename origin upstream
git remote add origin https://github.com/your-username/your-repo.git
git push -u origin main
```

配布元は `upstream` という名前で残るので、更新も引き続き取り込めます。

### 方法2: GitHub テンプレートとして使う

テンプレートの更新をあまり取り込まない場合や、新しい Git 履歴から始めたい場合に向いています。

GitHub で **「Use this template」** → **「Create a new repository」** をクリックし、作成したリポジトリをクローンします。

```bash
git clone https://github.com/your-username/your-new-repo.git
cd your-new-repo
```

作成されるリポジトリには、このリポジトリのコミット履歴が含まれません。更新を取り込むには、初回だけ履歴をつなぐ作業が必要です（[手順](updating.ja.md#github-テンプレートから作成した場合)）。

### 方法3: ZIP ダウンロード

Git を使わない場合は、GitHub から ZIP をダウンロード（**「Code」** → **「Download ZIP」**）して展開します。

この方法では、更新時に新しい ZIP をダウンロードして変更を手動で適用する必要があります。新バージョンがリリースされると、起動時の更新通知で知ることができます。

---

## プロジェクトのカスタマイズ

どの方法で入手した場合も、以下の手順で環境をカスタマイズします。

### AI アシスタントによるセットアップ

AI Sandbox 環境で AI アシスタントにカスタマイズを任せることができます。AI Sandbox を開いて、プロジェクトの情報を伝えてください：

> 「このテンプレートを自分のプロジェクトに合わせてカスタマイズして。構成は：
> - `my-api/`（Node.js API、`.env` と `secrets/` ディレクトリあり）
> - `my-web/`（React フロントエンド、秘匿ファイルなし）
>
> コンテナ名は `my-api`、`my-web`。my-api で許可するコマンド: `npm test`, `npm run lint`」

AI が docker-compose.yml の編集、hostmcp.yaml の作成、AI 設定ファイルの更新、バリデーションスクリプトの実行を行います。DevContainer のリビルドと HostMCP の起動だけはユーザー自身で行ってください。

以下は手動でセットアップする場合の手順です。

### 自分のプロジェクトを追加

```bash
# サンドボックス基盤の隣に自分のプロジェクトを配置
git clone https://github.com/your-org/your-api.git
git clone https://github.com/your-org/your-web.git
```

### 秘匿ファイルの隠蔽設定

**`.devcontainer/docker-compose.yml`** と **`cli_sandbox/docker-compose.yml`** の両方を編集：

```yaml
services:
  ai-sandbox:
    volumes:
      # 秘匿ファイルを隠す（/dev/null にマウント）
      - /dev/null:/workspace/your-api/.env:ro
      - /dev/null:/workspace/your-api/config/secrets.json:ro

    tmpfs:
      # 秘匿ディレクトリを空にする。末尾の "# @secret" タグは
      # validate-secrets.py / check-secret-sync.py がこのエントリを
      # 秘匿設定として認識するための目印。
      - /workspace/your-api/secrets  # @secret
      - /workspace/your-api/keys  # @secret
```

**ポイント:**
- `.env` ファイル → `/dev/null` にマウント
- `secrets/` ディレクトリ → `tmpfs` で空のディレクトリに、末尾の `# @secret` タグを付ける — **必須**: タグを付け忘れると `validate-secrets.py` はサイレントに除外するが、`check-secret-sync.py` は逆に「欠落」として可視化されたエラーを報告する
- 両方の docker-compose.yml を同じ設定にする

### カスタムドメイン（任意）

プロジェクトのコンテナに `localhost` よりホスト名でアクセスしたい場合は、`.devcontainer/docker-compose.yml` と `cli_sandbox/docker-compose.yml` の両方に `extra_hosts` を追加してください（上記と同様、両ファイルの設定を揃えます）。AI Sandbox が自動的に解決します：

```yaml
services:
  ai-sandbox:
    extra_hosts:
      - "yourapp.test:host-gateway"
```

ブラウザからもコンテナにアクセスできるように、ホストOS側の `/etc/hosts`（Windowsの場合は該当ファイル）にも同じエントリを追加してください。動作する具体例は [ai-sandbox-demo](https://github.com/YujiSuzuki/ai-sandbox-demo) を参照してください。

**自動検証:**

起動時に以下のチェックが自動実行されます：
1. `validate-secrets.py` - 秘匿が実際に機能しているか検証（docker-compose.yml からパスを自動読み込み）
2. `compare-secret-config.py` - DevContainer と CLI の設定に差異があれば警告
3. `check-secret-sync.py` - AI設定でブロックされたファイルが docker-compose.yml で隠蔽されていなければ警告
   - 対応: `.claude/settings.json`, `.aiexclude`, `.geminiignore`
   - 注意: `.gitignore` は意図的に**非対応**です — 秘匿情報以外のパターン（`node_modules/`, `dist/`, `*.log`）が多く含まれノイズになります。AI専用ファイルに秘匿情報のみを明示的に記載してください。

**手動同期ツール:** `check-secret-sync.py` で未設定ファイルが報告された場合、`.sandbox/scripts/sync-secrets.py` を実行して対話的に追加できます。オプション `4`（プレビュー）でファイルを変更せずに設定内容を確認できます。

**初回セットアップの推奨フロー:**
```bash
# 1. AIなしでコンテナに入る（AIは自動起動しない）
./cli_sandbox/ai_sandbox.sh

# 2. コンテナ内で: 対話的に秘匿設定を同期
.sandbox/scripts/sync-secrets.py

# 3. 終了して DevContainer をリビルド
exit
# その後 VS Code で DevContainer を開く
```

これにより、AIがファイルにアクセスする前に秘匿設定が完了します。

判定ルール：
- `/dev/null:/workspace/...` の volumes → 秘匿ファイル
- 末尾に `# @secret` タグが付いた `/workspace/...` の tmpfs → 秘匿ディレクトリ

### HostMCP設定

`hostmcp init` で設定ファイルを生成して編集（`.sandbox/config/hostmcp.yaml` が作成されます）：

```bash
hostmcp init --workspace /path/to/your-repo
```

```yaml
security:
  mode: "moderate"

  # あなたのコンテナ名に変更
  allowed_containers:
    - "your-api-*"
    - "your-web-*"
    - "your-db-*"

  # 許可するコマンドを設定
  exec_whitelist:
    "your-api":
      - "npm test"
      - "npm run lint"
      - "python manage.py test"
    "your-db":
      - "psql -c 'SELECT 1'"
```

より厳格な設定例：

```yaml
security:
  mode: "strict"  # 読み取り専用（logs, inspect, stats）

  allowed_containers:
    - "prod-*"      # 本番コンテナのみ

  exec_whitelist: {}  # コマンド実行なし
```

複数インスタンスの起動など、詳細は [hostmcp README「Running Multiple Instances」](https://github.com/YujiSuzuki/hostmcp#running-multiple-instances) を参照。

### ホストツール（任意）

Dockerソケットが必要な操作（コンテナの起動・停止、イメージビルドなど）は、`.sandbox/host-tools/`にスクリプトを追加し、`hostmcp tools sync`で承認します。AIはHostMCPの`run_host_tool`経由でそれを実行でき、Dockerソケットに直接触れる必要がありません。この方式を採る理由は[Direct Docker Access](../CLAUDE.md#what-ai-can-and-cannot-do)を参照してください。

出発点として汎用サンプルが同梱されています。コピーしてプロジェクトに合わせて調整してください:

| スクリプト | 内容 |
|-----------|------|
| `docker-compose-up.sh` | `docker compose -f <compose-file> up -d`（`--`の後に追加オプションも渡せる） |
| `docker-compose-down.sh` | `docker compose -f <compose-file> down`（`--`の後に追加オプションも渡せる） |
| `docker-compose-build.sh` | `docker compose -f <compose-file> build`（`--`の後に追加オプションも渡せる） |

使い方や自作スクリプトの書き方は[.sandbox/host-tools/README.ja.md](../.sandbox/host-tools/README.ja.md)を参照してください。

### AI アシスタントの設定

AI アシスタントがプロジェクトの構成や秘匿ポリシーを正しく理解できるよう、以下のファイルを編集します。

**自動で反映されるもの（手順不要）:**

サブプロジェクトに `.claude/settings.json` が既にある場合、AI Sandbox 起動時に自動マージされます（`merge-claude-settings.py`）。新規に作成する必要はありません。

**必要に応じて編集するもの:**

| ファイル | 内容 | 対応 |
|----------|------|------|
| `CLAUDE.md` | Claude Code 向けのサンドボックス共通ルール | 基本はそのまま残し、自分用の内容は別ファイルに書く（下記参照） |
| `GEMINI.md` | Gemini 向けのサンドボックス共通ルール | 同上 |
| `.aiexclude` | Gemini Code Assist の秘匿パターン | 必要に応じて自分の秘匿パスを追加 |
| `.geminiignore` | Gemini CLI の秘匿パターン | 同上 |

**CLAUDE.md / GEMINI.md の編集方針:**

ルートの `CLAUDE.md` には、秘匿ファイルの扱いや HostMCP の使い方など、どのプロジェクトでも使う共通ルールが書かれています。全体を書き換えると、テンプレートの更新時にコンフリクトしやすくなります。自分用の内容は、次のように分けて書いてください。

| 書きたい内容 | 書く場所 |
|---|---|
| プロジェクト固有のルール（技術構成、テスト方法など） | 各プロジェクトの `CLAUDE.md`（例: `my-api/CLAUDE.md`） |
| ワークスペース全体の説明（プロジェクト同士の関係など） | ルートに `PROJECT.md` を作成（`CLAUDE.md` から自動で読み込まれる） |
| 自分だけのメモ（Git に入れない） | ルートに `CLAUDE.local.md` を作成（自動で読み込まれる） |
| 開発の進め方（TDD、コミット手順など）の変更 | ルートの `CLAUDE.md` を直接編集 |

開発の進め方だけは直接編集します。別ファイルに逆のルールを書くと、指示が矛盾するためです。

同じルールは `CLAUDE.md` の中の複数の箇所や、ほかの AI 向けのファイルにも書かれています。一部だけ直すと古いルールが残るので、次のように検索して、使っている AI のファイルをまとめて直してください。

```bash
grep -nE "commit-msg|github-release|TDD" CLAUDE.md GEMINI.md .cursorrules .github/copilot-instructions.md
```

**`PROJECT.md` が読み込まれる仕組み:**

ルートの `CLAUDE.md` の末尾に、あらかじめ `@PROJECT.md` と書いてあります。`@ファイル名` は、ほかのファイルを読み込む Claude Code の正式な機能です。`PROJECT.md` を作らなければ、この行は無視されます。読み込まれたかどうかは、Claude Code で `/context all` を実行し、「Memory files」の一覧で確認できます。

`GEMINI.md` には、この行が入っていません。Gemini CLI でも `PROJECT.md` を読み込みたい場合は、`GEMINI.md` の末尾に `@./PROJECT.md` と追加してください。

詳しくは公式ドキュメントを参照してください：
- Claude Code: [追加ファイルをインポートする](https://code.claude.com/docs/ja/memory#import-additional-files)
- Gemini CLI: [Memory Import Processor](https://github.com/google-gemini/gemini-cli/blob/main/docs/reference/memport.md)（英語）

### プラグインの活用（マルチリポ構成）

マルチリポ構成（各プロジェクトが独立したGitリポジトリ）でClaude Codeプラグインを使う場合は工夫が必要です。詳細は [プラグインガイド](plugins.ja.md) を参照。

> **注意**: このセクションは Claude Code 専用です。Gemini Code Assist では使えません。

### DevContainerをリビルド

```bash
# VS Code で Command Palette を開く (Cmd/Ctrl + Shift + P)
# "Dev Containers: Rebuild Container" を実行
```

### 動作確認

```bash
# AI Sandbox内で秘匿ファイルが隠されていることを確認
cat your-api/.env
# → 空または "No such file"

# HostMCPでコンテナにアクセスできることを確認
# Claude Code に "コンテナ一覧を見せて" と聞く
# Claude Code に "your-apiのログを見せて" と聞く
```

### チェックリスト

- [ ] `.devcontainer/docker-compose.yml` で秘匿ファイルを設定
- [ ] `cli_sandbox/docker-compose.yml` で同じ設定を適用
- [ ] `hostmcp.yaml` でコンテナ名を設定
- [ ] `hostmcp.yaml` で許可コマンドを設定
- [ ] 自分のプロジェクトのルールを、各プロジェクトの `CLAUDE.md` や `PROJECT.md` に記載（必要に応じて）
- [ ] `.aiexclude` / `.geminiignore` に秘匿パスを追加（必要に応じて）
- [ ] DevContainerをリビルド
- [ ] 秘匿ファイルが隠されていることを確認
- [ ] HostMCP経由でログ確認できることを確認
