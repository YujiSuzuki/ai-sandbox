# アーキテクチャ詳細

[English version here](architecture.md)

AI Sandbox + HostMCP の仕組みを図解で詳しく説明します。

[← README に戻る](../README.ja.md)

---

## 全体構成

```
┌───────────────────────────────────────────────────┐
│ Host OS                                           │
│                                                   │
│  ┌──────────────────────────────────────────────┐ │
│  │ HostMCP Server                               │ │
│  │  HTTP/SSE API for AI                         ←─────┐
│  │  Security policy enforcement                 │ │   │
│  │  Container access gateway                    │ │   │
│  │                                              │ │   │
│  └────────────────────↑─────────────────────────┘ │   │
│                       │ :18080                     │   │
│  ┌────────────────────│─────────────────────────┐ │   │
│  │ Docker Engine      │                         │ │   │
│  │                    │                         │ │   │
│  │   AI Sandbox  ←────┘                         │ │   │
│  │    ├─ Claude Code / Gemini                   │ │   │
│  │    ├─ SandboxMCP (stdio)                     │ │   │
│  │    └─ secrets/ → empty (hidden)              │ │   │
│  │                                              │ │   │
│  │   API Container    ←───────────────────────────────┘
│  │    └─ secrets/ → real files                  │ │   │
│  │                                              │ │   │
│  │   Web Container    ←───────────────────────────────┘
│  │                                              │ │
│  └──────────────────────────────────────────────┘ │
└───────────────────────────────────────────────────┘
```

<details>
<summary>ツリー形式で見る</summary>

**データフロー:** AI (AI Sandbox) → HostMCP (:18080) → 他のコンテナ

```
ホストOS
├── HostMCP Server (:18080)
│   ├── AI用 HTTP/SSE API
│   ├── セキュリティポリシー実施
│   └── コンテナアクセスゲートウェイ
│
└── Docker Engine
    ├── AI Sandbox (AI環境)
    │   ├── Claude Code / Gemini
    │   ├── SandboxMCP (stdio)
    │   └── secrets/ → 空（隠蔽）
    │
    ├── API Container
    │   └── secrets/ → 実ファイル
    │
    └── Web Container
```

</details>

---

## 秘匿ファイルの隠蔽の仕組み

AIがAI Sandbox内で動作するため、Dockerボリュームマウントで秘匿ファイルを隠せます。

```
ホストOS
├── your-api/.env  ← 実体あり
│
├── AI Sandbox (AI実行環境)
│   └── AI が .env を読もうとする
│       → /dev/null にマウントされているため空に見える
│
└── API Container (実行環境)
    └── Node.js アプリが .env を読む
        → 正常に読める
```

**結果:**
- AIは秘匿ファイルを読めない（セキュリティ確保）
- AI自身のプロセス環境には、ファイルとしても環境変数としても秘密情報が一切渡らないため、
  `env` や `/proc/self/environ` を見ても漏れるものがない（ホストOSがmacOSであっても、
  サンドボックスのコンテナ自体は常にLinuxで動いているため）
- アプリは秘匿ファイルを読める（機能は維持）
- HostMCP経由でAIがログ確認・テスト実行は可能

**本番のシークレット管理サービス（AWS Secrets Manager、Google Cloud Secret Manager、Azure Key Vaultなど）を使っていても、この隠蔽機能の必要性は変わりません。** これらは「本番でシークレットをどこに保管するか」を解決するものであり、「ローカル開発中にAIから隠すか」とは別の問題だからです。ローカル開発では、値そのもの（開発用の環境変数ファイルなど）か、その管理サービスにアクセスするための認証情報（サービスアカウントキー、CLIのログイントークンなど）のいずれかが、AIから見えるコンテナ内に置かれることになります。どちらにしても、AIから隠すべき機密がこのサンドボックス内に存在する点は変わりません。

---

## AI Sandboxによる隔離のメリット

AIがAI Sandbox内で動作することで、ホストOSのファイルへのアクセスも制限されます。

```
ホストOS
├── /etc/            ← AIからアクセス不可
├── ~/.ssh/          ← AIからアクセス不可
├── ~/Documents/     ← AIからアクセス不可
├── ~/other-project/ ← AIからアクセス不可
├── ~/secret-memo/   ← AIからアクセス不可
│
└── AI Sandbox
    └── /workspace/   ← ここだけ見える
        ├── hostmcp/
        ├── <your-project>/
        └── ...
```

**メリット:**
- ホストOSのシステムファイルに触れない
- 他のプロジェクトに触れない
- SSH鍵や認証情報（`~/.ssh/`）に触れない
- ホストOSを誤って変更するリスクがない

---

## セキュリティ機能の詳細

### 1. 秘匿情報の隠蔽

Dockerボリュームマウントを使ってAIから秘匿情報を隠蔽：

```yaml
# .devcontainer/docker-compose.yml
volumes:
  # 秘匿ファイルを隠す
  - /dev/null:/workspace/your-api/.env:ro

tmpfs:
  # 秘匿ディレクトリを隠す。末尾の "# @secret" タグは必須 — 付け忘れると
  # validate-secrets.py はサイレントに除外するが、check-secret-sync.py は
  # 逆に「欠落」として可視化されたエラーを報告する。
  - /workspace/your-api/secrets  # @secret
```

**結果:**
- AIには空のファイル/ディレクトリに見える
- 実際のコンテナは本物の秘匿情報にアクセス可能
- 開発は通常通り動作！

> **実際の動作を確認:** [ai-sandbox-demo](https://github.com/YujiSuzuki/ai-sandbox-demo) に SecureNote を使った完全なデモが含まれています。

### 2. 制御されたコンテナアクセス

HostMCPがセキュリティポリシーを実施：

```yaml
# hostmcp.yaml
security:
  mode: "moderate"  # strict | moderate | permissive

  allowed_containers:
    - "demo-*"
    - "project_*"

  exec_whitelist:
    "securenote-api":
      - "npm test"
      - "npm run lint"
```

コンテナ内の機密ファイルブロック（`blocked_paths`）、Claude Code / Gemini 設定からの自動インポートなど、詳細な設定は [hostmcp README「Configuration Reference」](https://github.com/YujiSuzuki/hostmcp#configuration-reference) を参照。

**実際の動作例 — クロスコンテナでのデバッグ:**

```bash
# バグをシミュレート: Webアプリでログインできない

# Claude Codeに聞く:
"ログインが失敗しています。APIのログを確認してもらえますか？"

# ClaudeはHostMCPを使ってログを取得:
hostmcp.get_logs("securenote-api", { tail: "50" })

# ログからエラーを発見:
"JWT verification failed - invalid secret"

# Claude Codeに聞く:
"APIのテストを実行して確認してください"

# Claude は HostMCP経由でテストを実行:
hostmcp.exec_command("securenote-api", "npm test")

# 問題が特定され、修正完了！
```

### 3. 基本的なサンドボックス保護

- **非rootユーザー**: `node` ユーザーとして実行
- **制限されたsudo**: パッケージマネージャーのみ（apt、npm、pip）
- **認証情報の永続化**: `.claude/`、`.config/gcloud/` 用の名前付きボリューム

> ⚠️ **セキュリティ注意: npm/pip3 sudoのリスク**
>
> npm/pip3にsudoを許可すると、悪意のあるパッケージを通じて悪用される可能性があります。悪意のあるpostinstallスクリプトは、昇格された権限で任意のコードを実行できます。
>
> **対策オプション:**
> 1. npm/pip3をsudoersから削除（`.sandbox/Dockerfile`を編集）
> 2. `npm install --ignore-scripts` フラグを使用
> 3. 必要なパッケージをDockerfileで事前インストール
> 4. `.npmrc`に`ignore-scripts=true`を設定

### 4. 出力マスキング（多層防御）

万が一シークレットがログやコマンド出力に含まれていても、HostMCPが自動的にマスクします：

```
# 生のログ出力
DATABASE_URL=postgres://user:secret123@db:5432/app

# AIが見る内容（マスク後）
DATABASE_URL=[MASKED]db:5432/app
```

パスワード、APIキー、Bearerトークン、認証情報付きデータベースURLなどをデフォルトで検出します。設定方法の詳細は [hostmcp README「Output Masking」](https://github.com/YujiSuzuki/hostmcp#output-masking) を参照。

### 5. Docker ソケットを渡さない理由

「AI Sandbox に Docker ソケット（`/var/run/docker.sock`）を渡せば、HostMCP なしで直接コンテナ操作できるのでは？」と思うかもしれません。しかし、これは**セキュリティ上やってはいけません**。

Docker ソケットへのアクセスは、ホスト OS の管理者権限を持つのとほぼ同じです。AI にソケットを渡すと：

- `docker exec` で他コンテナの **`.env` や `secrets/` を直接読める**（隠蔽が無意味に）
- `docker run -v /:/host` で**ホスト OS のファイルシステム全体**をマウントできる
- コンテナの停止・削除・イメージの操作が自由にできる

つまり、ボリュームマウントで秘匿ファイルを隠していても、ソケット経由で簡単に回避できてしまいます。

**HostMCP はこの問題を解決するために存在します：**

| | Docker ソケット直接 | HostMCP 経由 |
|---|---|---|
| 秘匿ファイル | 読める | **ブロック** |
| 実行できるコマンド | 制限なし | **ホワイトリストのみ** |
| ログの秘匿情報 | そのまま見える | **自動マスク** |
| コンテナの停止・削除 | できる | **できない** |

HostMCP は「AI に必要な操作（ログ確認、テスト実行など）だけ」を安全に提供するゲートウェイです。

---

## マルチプロジェクトワークスペース

これらのセキュリティ機能により、複数プロジェクトを1つのワークスペースで安全に扱えます。

例（[ai-sandbox-demo](https://github.com/YujiSuzuki/ai-sandbox-demo) を使った場合）：
- **バックエンドAPI** (demo-apps/securenote-api)
- **Webフロントエンド** (demo-apps/securenote-web)
- **iOSアプリ** (demo-apps-ios/)

AIができること：
- すべてのソースコードを読む（アプリとサーバー間の連携不具合の調査が可能）
- 任意のコンテナのログを確認（HostMCP経由）
- プロジェクト横断でテストを実行
- クロスコンテナの問題をデバッグ
- **秘匿情報には一切触れない**

---

## SandboxMCP - コンテナ内MCPサーバー

HostMCP（ホストOS側）とは別に、**SandboxMCP** がコンテナ内で動作します。

SandboxMCPは、プロジェクト固有のスクリプトやツールを自動検出し、起動時にワークスペースの状況 （git status や HostMCP 未接続かつ host-tools が使えない状態を先に警告するなどの動的に変わる環境情報）を AI にあらかじめ把握してもらえる仕組みがあります。
これはフルシェルアクセスを持つAIエージェントにとっても意味があります——AI自身が「探しに行く」判断をしなくても、情報が最初から手元にあるからです。
詳しい理由は [sandbox-mcp README](https://github.com/YujiSuzuki/sandbox-mcp#readme) を参照してください。

```
┌─────────────────────────────────────────────────────┐
│ AI Sandbox (コンテナ内)                               │
│                                                     │
│  ┌─────────────────┐      ┌─────────────────────┐  │
│  │ Claude Code     │ ←──→ │ SandboxMCP (stdio)  │  │
│  │ Gemini CLI      │      │                     │  │
│  └─────────────────┘      │ • list_scripts      │  │
│                           │ • get_script_info   │  │
│                           │ • run_script        │  │
│  ┌─────────────────────┐  │ • list_tools        │  │
│  │ .sandbox/scripts/   │  │ • get_tool_info     │  │
│  │ • validate-secrets  │←─│ • run_tool          │  │
│  │ • sync-secrets      │  └─────────────────────┘  │
│  │ • help              │                           │
│  │ • ...               │                           │
│  └─────────────────────┘                           │
└─────────────────────────────────────────────────────┘
```

### HostMCP と SandboxMCP の役割分担

| | SandboxMCP | HostMCP |
|---|---|---|
| 動作場所 | コンテナ内 | ホストOS |
| 通信方式 | stdio | SSE (HTTP) |
| 用途 | スクリプト/ツールの発見・実行 | 他コンテナへのアクセス |
| 起動方法 | AI CLIが自動起動 | 手動 (`hostmcp serve`) |

### 6つのMCPツール

| ツール | 説明 | 使用例 |
|--------|------|--------|
| `list_scripts` | スクリプト一覧を表示 | 「使えるスクリプトは？」 |
| `get_script_info` | スクリプトの詳細情報 | 「validate-secrets.py の使い方は？」 |
| `run_script` | コンテナ内スクリプトを実行 | 「validate-secrets.py を実行して」 |
| `list_tools` | ツール一覧を表示 | 「使えるツールは？」 |
| `get_tool_info` | ツールの詳細情報 | 「search-history の使い方は？」 |
| `run_tool` | ツールを実行 | 「会話履歴から 'MCP' を検索して」 |

### 自動登録

SandboxMCP はコンテナ起動時に自動でインストール・登録されます：

- **DevContainer**: `postStartCommand` で実行
- **CLI Sandbox**: 起動スクリプト内で実行
- **Claude Code / Gemini CLI 両対応**: CLIがインストールされていれば登録

手動登録が必要な場合（Gemini CLI では `claude` を `gemini` に読み替え）：

```bash
claude mcp add sandbox-mcp sandbox-mcp   # 登録
claude mcp remove sandbox-mcp            # 登録解除
```

### 自作ツールの追加

Go ファイルを `.sandbox/tools/` に置くだけで、SandboxMCP が自動的に認識します。`package` 宣言前のコメントからメタデータが抽出されます。`// ---` 区切り線があると、そこでパースが停止します（日本語説明等を区切り線の下に書けます）：

```go
// Short description (最初のコメント行が description になります)
//
// Usage:
//   go run .sandbox/tools/my-tool.go [options] <args>
//
// Examples:
//   go run .sandbox/tools/my-tool.go "hello"
//   go run .sandbox/tools/my-tool.go -verbose "world"
//
// --- 以下はパーサー対象外（任意） ---
//
// ツールの日本語説明
package main
```

```
┌───────────────────────────────────────────────────┐
│ .sandbox/tools/                                   │
│  ├── search-history.go   ← 組み込みツール         │
│  └── my-tool.go          ← ファイルを置くだけ     │
│                                                   │
│ SandboxMCP が *.go ファイルを自動検出             │
│ 登録や設定は不要                                  │
└───────────────────────────────────────────────────┘
```

AI アシスタントは `list_tools` でツールを発見し、`get_tool_info` で使い方を確認し、`run_tool` で実行できます。

### 自作スクリプトの追加

`.sandbox/scripts/` にシェルスクリプトを置いても同様に認識されます。シェルスクリプトから Python や Node.js など他の言語を呼び出すこともできるため、Go 以外の言語でもツールを作成できます。

**ヘッダー形式：**

```bash
#!/bin/bash
# my-script.sh
# English description (can be multi-line)
# Additional description continues here
# ---
# 日本語の説明（任意、パースされない）
```

- 1行目: シバン行
- 2行目: ファイル名
- 3行目以降: 英語の説明（複数行可、`list_scripts` で AI に表示される）
- N行目: `# ---` 区切り（パースはここで停止）
- N+1行目以降: 日本語説明など（AI には渡されない）

`# ---` 区切り以降はパーサーが無視しますが、人間が読むための情報として残せます。これは Go ツールの `// ---` パターンと同じ設計です。

**Usage セクション（任意）：**

`# ---` 区切りの前に `Usage:` または `使用法:` で始まるコメント行があると、`get_script_info` で使い方として表示されます。空のコメント行でセクションが終了します。これは Go ツールで Usage/Examples が `// ---` の前に来るパターンと同じです。

```bash
#!/bin/bash
# my-script.sh
# English description
#
# Usage:
#   my-script.sh [options] <args>
#   my-script.sh --verbose "hello"
#
# ---
# 日本語の説明
```

**スキップされるファイル：**

| パターン | 理由 |
|---|---|
| `_` で始まるファイル | ライブラリ扱い（例: `_startup_common.sh`） |
| `help.sh` | ヘルプスクリプト自体は一覧に含めない |
| `.sh` 以外のファイル | 対象外 |

**カテゴリの自動分類：**

| ファイル名 | カテゴリ |
|---|---|
| `test-` で始まる | `test` |
| それ以外 | `utility` |

**実行環境の分類：**

スクリプトは実行環境によって2種類に分類されます。

| 環境 | 対象スクリプト |
|---|---|
| `container`（コンテナ専用） | `sync-secrets.py`, `validate-secrets.py`, `sync-compose-secrets.py`, `check-secret-sync.py`, `compare-secret-config.py`, `check-undeclared-secrets.py`, `triage-undeclared-secrets.py` |
| `any`（どちらでも可） | 上記以外のすべて |

```
┌───────────────────────────────────────────────────┐
│ .sandbox/scripts/                                 │
│  ├── validate-secrets.py  ← 組み込み（container） │
│  ├── test-*.sh            ← テストカテゴリ        │
│  ├── _startup_common.sh   ← スキップ（ライブラリ）│
│  └── my-script.sh         ← ファイルを置くだけ    │
│                                                   │
│ SandboxMCP が *.sh ファイルを自動検出             │
│ 登録や設定は不要                                  │
└───────────────────────────────────────────────────┘
```

AI アシスタントは `list_scripts` でスクリプトを発見し、`get_script_info` で使い方を確認し、`run_script` で実行できます。

### 起動時コンテキスト注入

[`.sandbox/sandbox-mcp-setup/`](../.sandbox/sandbox-mcp-setup/) にシェルスクリプトを置くと、AIの起動時instructionsにカスタムコンテキストを注入できます。SandboxMCP起動時にアルファベット順（各5秒タイムアウト）で実行され、その標準出力がMCPの `instructions`（Claude Codeでは `<system-reminder>` として表示）に追記されます。

```
.sandbox/sandbox-mcp-setup/
├── 05-sandbox-mcp-purpose.sh       ← SandboxMCPの役割とHostMCPとの違いを自己説明
├── 10-sandbox-env.sh               ← $SANDBOX_ENV を報告
├── 15-host-os.sh                   ← .sandbox/.host-os からホストOS/アーキテクチャを報告
├── 20-git-uncommitted.sh           ← ネストしたgitリポジトリの未コミット変更を報告
├── 22-nested-repo-docs.sh          ← ネストしたリポジトリごとのドキュメントファイル（CLAUDE.md/README.md/README.ja.md）の有無を報告
├── 25-undeclared-secrets-diff.sh   ← 未申告シークレットらしきファイルの新規検出を報告
├── 30-language.sh                  ← $LANG から導出した応答言語を報告
├── 40-hostmcp-host-tools-hint.sh   ← HostMCP未接続時に.sandbox/host-tools/のスクリプトの存在をヒント表示
└── 50-mcp-tool-timeout.sh          ← Claude Code自身のMCPツール呼び出しに、MCP_TOOL_TIMEOUTによる上限があるかを報告
```

これにより、現在のサンドボックス環境の種類やネストしたリポジトリの状態などを、毎回説明しなくてもAIが把握できるようになります。

上記のスクリプトは実際にはすべて `# @output: file` ヘッダーを使い、標準出力を `instructions` に直接埋め込まずファイルへ書き出しています。`instructions` にはバイト数の上限があり、超過するとMCPクライアント側で無音のまま切り詰められるため（何が削られたか手がかりが残らない）、その回避策です。仕組みの詳細は [sandbox-mcp の README](https://github.com/YujiSuzuki/sandbox-mcp/blob/main/README.ja.md#セットアップスクリプトsandboxsandbox-mcp-setup)を参照してください。

ファイルへ書き出した後も `instructions` には1行のポインタが残りますが、他のsystem-reminderに埋もれて見落とされやすい問題が残ります。これを解消するため、ai-sandbox独自のUserPromptSubmitフック（[.sandbox/hooks/setup-output-reminder.sh](../.sandbox/hooks/setup-output-reminder.sh)、`startup.sh` が自動登録）が、接続開始時点のsetup-outputディレクトリごとに一度だけ、ファイルの中身そのものを`additionalContext`として次のプロンプト送信時に埋め込みます。パスの再掲ではなく内容そのものを載せるため、読み飛ばす余地がありません。

この「1回だけ」は単なるFYI情報には十分ですが、AIに実際の対応を求める内容（例: [25-undeclared-secrets-diff.sh](../.sandbox/sandbox-mcp-setup/25-undeclared-secrets-diff.sh) — 検出結果を最初の返信でユーザーに必ず伝える必要がある）には不十分です。8件の単純FYIファイルと一緒くたに1回しか出されないと、本来対応が必要な項目でもAIが丸ごと見落としてしまうことがあります。スクリプトのヘッダーコメントに `# @output: file` と並べて `# @notify: persistent` を追加すると、この一括ダンプの対象から外れ、代わりに独立した、より目立つブロックとして毎ターン繰り返し通知されるようになります。これはsandbox-mcp側には存在しない、`setup-output-reminder.sh` 自身が解釈するai-sandbox独自の規約です（sandbox-mcpはこのタグを一切認識しません）。通知はAIが対応済みマーカー（案内された`<name>.resolved`パスに対して`touch`を実行）を作成するか、上限回数（デフォルト5回、`PERSISTENT_NOTIFY_CAP`環境変数で変更可）に達するまで続きます。

繰り返し通知の内容がディスク上の未確定な状態と対応しているプロデューサー側スクリプトの場合、検知直後に無条件でその状態を書き込んでしまうと（配送が証明されるまで待たない場合）、プロンプトが一度も送られないままセッションが終わったときや、AIが通知を読んでも実際には人間へ伝えなかったときに、検知が黙って失われてしまいます（これはまさに[check-undeclared-secrets-diff.py](../.sandbox/scripts/check-undeclared-secrets-diff.py)がかつて抱えていた問題です）。このようなスクリプトは `# @notify: persistent` と並べて `# @confirm-target: <ワークスペース相対パス>` を追加できます。AIがその通知の `<name>.resolved` をtouchした時点（上の再掲を止めるのと同じマーカー、つまり通知がembedされた時点ではなく、AIが実際に人間へ伝えたことを確認した時点）で、`setup-output-reminder.sh` は spilled `.txt` と同じ場所にある（タグで宣言された絶対パスではなく、慣例で `<name>.pending.json` という名前の）pendingファイルを、丸ごと上書きするのではなく `undeclared` の内容を既存分とマージしたうえで `@confirm-target` パスへ昇格させます。解決するまでの間、プロデューサー側スクリプトは毎回の実行で最新のスキャンからpendingファイルを作り直し、まだ進んでいないtargetファイルと比較し続けることが期待されます。これにより、未確定の検知は黙って消えるのではなく、毎回「新規」として報告され続けます。pendingファイルを単一の共有パスではなくこの通知自身のPIDディレクトリに閉じ込めることで、あるセッションの昇格は常に自分自身の候補だけを読み、同時に生存している別セッションのものを読むことはありません。ただしそれだけでは不十分で、各セッションのpendingファイルは接続時点で固定されたスナップショットであるため、より新しいスナップショットを先に昇格させた速いセッションの後から遅いセッションが古いスナップショットで昇格すると、その新しい確定内容を巻き戻しかねません — 上書きではなくマージすることで、セッション間の解決順序に関わらず昇格を単調（確定済み集合を拡張するだけで、決して縮小させない）に保っています。
