# HostMCP ホストアクセス

[English version here](host-access.md)

AI Sandbox の中や Claude Desktop のようなアプリの AI は、ホスト OS 側の操作ができません。HostMCP のホストアクセスを使うと、許可した範囲だけ AI に任せられます。

- **ホストツール** — 承認したスクリプトをホストで実行する（`docker compose up`、Xcode のビルドなど）
- **コンテナライフサイクル** — コンテナの起動・停止・再起動
- **ホストコマンド** — ホワイトリストに登録したコマンドだけ実行する（`git status`、`df -h` など）

[<- README に戻る](../README.ja.md)

---

## 目次

- [全体像](#全体像)
- [ホストツール](#ホストツール)
- [コンテナライフサイクル](#コンテナライフサイクル)
- [ホストコマンド](#ホストコマンド)
- [MCP ツールリファレンス](#mcp-ツールリファレンス)
- [CLI コマンドリファレンス](#cli-コマンドリファレンス)
- [セキュリティ上の注意点](#セキュリティ上の注意点)

---

## 全体像

```
AI Sandbox（コンテナ）
  │
  │  MCP / HTTP
  ▼
HostMCP サーバー（ホスト OS）
  ├── コンテナアクセス           ← 既存（ログ、exec、統計 等）
  ├── ホストツール               ← 新機能: 承認済みスクリプトをホストで実行
  ├── コンテナライフサイクル     ← 新機能: コンテナの起動/停止/再起動
  └── ホストコマンド             ← 新機能: ホワイトリスト登録された CLI コマンドをホストで実行
```

ホストツールはデフォルトで有効ですが、コンテナライフサイクルとホストコマンドはデフォルトで無効です。いずれも設定ファイルで有効にできます。

---

## ホストツール

### 概要

`.sandbox/host-tools/` に配置されたスクリプト（`.sh`、`.go`、`.py` 等）を、AI が HostMCP を通して実行できる機能です。
配置しただけでは実行されません。
ホスト OS 上で `hostmcp` コマンドにより承認すると、AI が動いているコンテナなどからアクセスできないホスト OS 側にコピーされ、HostMCP を通じてデモコンテナの起動などホスト側の操作ができるようになります。

これは、コンテナ内からホスト上で実行されるソースコードをAIが勝手に修正できないようにするための仕組みです。


### 承認ワークフロー

ツールは 2 段階のプロセスを経て実行可能になります。

```
1. .sandbox/host-tools/ にスクリプトを配置     （ステージング — ワークスペース内）
2. ホスト OS で実行: hostmcp tools sync          （レビュー＆承認）
3. 承認済みコピーが ~/.hostmcp/host-tools/<project-id>/ に保存
4. AI は承認済みバージョンのみをHostMCPを通して実行可能
```

実行されるのは承認済みのコピーだけです。ステージング側が変更されると `hostmcp tools sync` が差分を検出し、再承認を求めます。

> [!TIP]
> macOSの場合、`install-hostmcp.sh` がプロジェクトルートに `--workspace` を埋め込み済みのダブルクリック起動用ランチャー `hostmcp-sync.command` を作成します。AIから「新しくステージングされたホストツールの承認が必要です」と言われたら、ターミナルで上記コマンドを打ち直す代わりにこれをダブルクリックできます。

### ディレクトリ構成

```
~/.hostmcp/host-tools/
├── _common/                    # 全プロジェクト共通
│   └── shared-tool.sh
└── <project-id>/               # プロジェクト固有の承認済みツール
    ├── .project                # プロジェクトメタデータ（ワークスペースパス等）
    └── demo-build.sh           # 承認済みツール
```

- **`_common/`** — 全プロジェクトで共有されるツール（`common: true` で有効化）
- **`<project-id>/`** — ワークスペースパスから自動生成され、プロジェクトごとにツールを隔離

### `.project` メタデータファイル

`.project` は、各 `<project-id>/` ディレクトリに書き込まれる JSON ファイルです（内容は `{"workspace": "<ホストOS上の絶対パス>"}`）。承認済みツールはコンテナの `/workspace` マウントの外側にあたるホストOS上の `~/.hostmcp/host-tools/<project-id>/` から実行されるため、ツール自身には、自分がどのワークスペースのものか分かりません。特に同一ホスト上で複数の AI Sandbox プロジェクトを承認している場合、この区別が必要になります。

- **書き込まれるタイミング:** `hostmcp tools sync` を実行するたび（ツールの中身に変更がなくても）。承認済みディレクトリを準備した直後、ツールの差分比較より前に毎回上書きされます。
- **読み取るツール:** `.project` から `WORKSPACE_DIR` を解決するツール（`xcode-build.sh`、`xcode-test.sh`、`xcode-archive.sh`、`xcode-install-app.sh`、`xcode-simulator-screenshot.sh`、`run-host-setup-tests.sh`）。これらは自分と同じディレクトリの `.project` を探し、その `workspace` の値から `WORKSPACE_DIR` を自動解決します。
- **`docker-compose-up.sh` / `-down.sh` / `-build.sh` も読み取る:** これらは compose ファイルのパスを単純な引数として受け取ります。与えられたパスがそのまま見つからない場合（`mainte/app/docker-compose.yml` のような、コンテナ内からしか見えないワークスペース相対パスを渡した場合など）、`.project` の `workspace` の値と結合して再度探してから失敗を報告します。ホストOS上の絶対パスを渡した場合は `.project` の有無に関わらず常にそのまま使われます。
- このファイルはホストOS側（`~/.hostmcp/...`）にのみ存在します。`/workspace` ボリュームマウントの範囲外にあるため、コンテナ内からは見えません。

### 設定

```yaml
# hostmcp.yaml
host_access:
  host_tools:
    enabled: true
    approved_dir: "~/.hostmcp/host-tools"
    staging_dirs:
      - ".sandbox/host-tools"
    common: true
    allowed_extensions: [".sh", ".go", ".py"]
    timeout: 60  # 秒。独自のタイムアウトを宣言していないツールに使われる
    max_tool_timeout: 1800  # 秒。ツール自身が宣言するタイムアウトの上限
```

グローバルな `timeout` より長い時間を常に必要とするツール（例: 自身のヘッダーに `# @timeout: 600` を宣言している `xcode-test.sh`）は、全ツール共通のデフォルト値を引き上げる代わりに、個別にタイムアウトを宣言できます。正確な構文は [HostMCPのREADME](https://github.com/YujiSuzuki/hostmcp/blob/main/README.ja.md#ツール別タイムアウト宣言) の「ツール別タイムアウト宣言」節を参照してください。宣言した値は `hostmcp tools sync` で承認されて初めて有効になり、`max_tool_timeout` を超える場合は、その値に抑えられます。

### 付属のツール

| ツール | 説明 |
|--------|------|
| `mac-memory.sh` | macOS のメモリ使用状況レポート |
| `run-host-setup-tests.sh` | ホストOS上で `.sandbox/host-setup/test-*.sh` を実行 |
| `xcode-build.sh` / `xcode-test.sh` / `xcode-archive.sh` / `xcode-install-app.sh` | Xcode のビルド・テスト・アーカイブ・固定ディレクトリへのインストール（macOS専用） |
| `docker-compose-up.sh` / `docker-compose-down.sh` / `docker-compose-build.sh` | `docker compose up` / `down` / `build` の汎用ラッパー |
| `docker-compose-config.sh` | 1つ以上の docker-compose ファイルをマージした結果を検証・表示（読み取り専用） |
| `check-gvisor.sh` | gVisor(runsc)をDockerランタイムとして使える状態か確認（読み取り専用） |
| `check-xcode.sh` | Xcodeがインストールされ使用可能な状態か確認（読み取り専用） |
| `xcode-simulator-screenshot.sh` | iOSアプリをビルドしシミュレータにインストール・起動してスクリーンショットを撮影 |
| `xcode-simulator-app-run.sh` | iOSアプリをビルドしシミュレータにインストールして起動引数つきで起動し、処理の完了を待って、アプリが書いたファイルをワークスペースにコピー（macOSのみ） |
| `restart-simulator.sh` | 全シミュレータデバイスのシャットダウン、および/またはSimulator.appの完全終了・再起動（macOSのみ） |
| `simulator-boot.sh` | シミュレータのデバイス1台をヘッドレスで起動し、準備完了まで待つ（macOSのみ） |
| `simulator-app-reset.sh` | シミュレータから特定の1アプリをアンインストール、および/またはプライバシー許可をリセット。起動中のデバイスが必要（macOSのみ） |

> 各ツールの詳しい使い方は [.sandbox/host-tools/README.ja.md](../.sandbox/host-tools/README.ja.md) を参照してください。

### 自作ホストツールの書き方

`.sandbox/host-tools/` にスクリプトを配置し、先頭に説明ヘッダーを記述します。

```bash
#!/bin/bash
# my-tool.sh
# このツールの簡単な説明
#
# Usage:
#   my-tool.sh [options] <args>
#
# Examples:
#   my-tool.sh --verbose build
```

ヘッダーは HostMCP が読み取り、`list_host_tools` や `get_host_tool_info` で AI に提供されます。

グローバルな `timeout`（デフォルト60秒）を常に超える処理が必要な場合は、全ツール共通のデフォルト値を引き上げる代わりに、ヘッダーに `@timeout:` 行を追加して個別にタイムアウトを宣言できます（上記の[設定](#設定)や、実例の `xcode-test.sh` を参照）。

```bash
#!/bin/bash
# my-slow-tool.sh
# @timeout: 600
# このツールの簡単な説明
```

---

## コンテナライフサイクル

### 概要

Docker API を直接使って、コンテナの起動・停止・再起動を AI が行える機能です。クラッシュしたコンテナの復旧や、設定変更の反映に便利です。

### 仕組み

- **Docker API** を直接呼び出します（`docker` CLI ではありません）
- `lifecycle: true` を設定ファイルで有効化する必要があります
- `allowed_containers` ポリシーに従い、許可されたコンテナだけを操作可能
- タイムアウトパラメータで graceful shutdown を制御可能

### 設定

```yaml
# hostmcp.yaml
security:
  permissions:
    lifecycle: true  # デフォルト: false
```

### 使い方

AI は MCP ツール（`restart_container`、`stop_container`、`start_container`）または CLI フォールバックを使います。

```bash
# AI Sandbox から実行
hostmcp client restart securenote-api
hostmcp client stop securenote-api --timeout 30
hostmcp client start securenote-api
```

---

## ホストコマンド

### 概要

ホスト OS 上でホワイトリスト登録された CLI コマンドを AI が実行できる機能です。git の状態確認やディスク使用量のチェックなど、シェルを自由に使わせずに、必要な操作だけを許可します。

### 仕組み

コマンドは 3 層で制御されます。

1. **ホワイトリスト** — ベースコマンド＋引数パターンのマッチングが必要
2. **拒否リスト** — ホワイトリストを上書きして特定の危険な組み合わせをブロック
3. **危険モード** — `dangerously=true` を明示的に指定する必要がある別枠のコマンドセット

### 設定

```yaml
# hostmcp.yaml
host_access:
  host_commands:
    enabled: true

    # ホワイトリスト（ベースコマンド → 許可する引数パターン）
    whitelist:
      "git":
        - "status"            # 完全一致
        - "diff *"            # プレフィックスマッチ: diff HEAD, diff --stat 等
        - "log --oneline *"   # プレフィックスマッチ
      "df":
        - "-h"
      "free":
        - "-m"

    # 拒否リスト（ホワイトリストを上書き）
    # deny:
    #   "git":
    #     - "push --force *"

    # 危険モード（dangerously=true が必要）
    dangerously:
      enabled: false
      commands:
        "git":
          - "checkout"
          - "pull"
```

### 引数パターンのマッチング

| パターン | マッチする | マッチしない |
|----------|-----------|-------------|
| `"status"` | `git status` | `git status --short` |
| `"diff *"` | `git diff`、`git diff HEAD`、`git diff --stat` | — |
| `"-h"` | `df -h` | `df -h /tmp` |

### 組み込みの安全機構

ホワイトリストの設定にかかわらず、以下は**常にブロック**されます。

- **パイプ**（`|`）— コマンドの連結を防止
- **リダイレクト**（`>`、`<`）— ファイル操作を防止
- **パストラバーサル**（`..`）— ワークスペース外への脱出を防止
- **ブロックパス** — ファイル引数は、コンテナファイルアクセスと同じ `blocked_paths` ポリシーで検証

---

## MCP ツールリファレンス

| MCP ツール | 説明 | 機能 |
|------------|------|------|
| `list_host_tools` | ホストツール一覧と説明を表示 | ホストツール |
| `get_host_tool_info` | ツールの使い方・実行例を表示 | ホストツール |
| `run_host_tool` | 承認済みホストツールを実行 | ホストツール |
| `restart_container` | コンテナを再起動（Docker API） | ライフサイクル |
| `stop_container` | コンテナを停止（Docker API） | ライフサイクル |
| `start_container` | コンテナを起動（Docker API） | ライフサイクル |
| `exec_host_command` | ホワイトリスト登録されたホストコマンドを実行 | ホストコマンド |

---

## CLI コマンドリファレンス

### ホストツール管理（ホスト OS で実行）

```bash
# ステージングディレクトリからツールをレビュー・承認
hostmcp tools sync

# 承認済みツールのディレクトリとプロジェクト情報を表示
hostmcp tools list
```

### ホストツールクライアント（AI Sandbox から実行）

```bash
hostmcp client host-tools list
hostmcp client host-tools info <ツール名>
hostmcp client host-tools run <ツール名> [引数...]
```

### コンテナライフサイクル（AI Sandbox から実行）

```bash
hostmcp client restart <コンテナ名> [--timeout <秒>]
hostmcp client stop <コンテナ名> [--timeout <秒>]
hostmcp client start <コンテナ名>
```

### ホストコマンド（AI Sandbox から実行）

```bash
hostmcp client host-exec "git status"
hostmcp client host-exec --dangerously "git pull"
```

---

## セキュリティ上の注意点

### ホストツール

- **承認が必須** — 実行前にかならず承認が必要です。ステージングディレクトリ（ワークスペース内）は AI が書き込めますが、承認済みディレクトリ（`~/.hostmcp/host-tools/`）は書き込めません。
- **変更検出** — SHA256 ハッシュで変更を検出します。変更されたツールは再承認が必要です。
- **タイムアウト** — ツールの実行にはタイムアウトがあり（デフォルト: 60 秒）、暴走スクリプトを防止します。ツールはヘッダーで（`# @timeout: <秒数>`）より長いタイムアウトを自ら宣言できますが、有効になるのは `hostmcp tools sync` で承認された後だけです。承認プロンプトは `@timeout:` 宣言があれば確認を求める前に必ず表示するため、人間のレビュアーが気づかないまま承認することはできません。宣言値は `max_tool_timeout` が上限になり、これは管理者が `hostmcp.yaml` を編集して初めて引き上げられます（スクリプト側で大きな値を宣言するだけでは上限を回避できません）。
- **拡張子の制限** — `.sh`、`.go`、`.py` のみがツールとして登録可能です。

### コンテナライフサイクル

- **オプトイン** — デフォルトは無効（`lifecycle: false`）です。
- **コンテナスコープ** — `allowed_containers` ポリシーに従います。
- **Docker API のみ** — シェル実行ではなく Docker API を直接使います。

### ホストコマンド

- **ホワイトリスト限定** — 明示的にリストされたベースコマンド＋引数パターンのみ許可されます。
- **拒否リストが優先** — 拒否リストはホワイトリストより優先されます。
- **パイプ・リダイレクト禁止** — `|`、`>`、`<` は設定にかかわらず常にブロックされます。
- **パストラバーサル禁止** — `..` は常にブロックされます。
- **ブロックパス** — ファイルパスの引数は、コンテナファイルアクセスと同じ `blocked_paths` ポリシーで検証されます。
- **危険モード** — 慎重に扱うべきコマンド（例: `git pull`、`git checkout`）は `dangerously` セクションに分離でき、呼び出し側が明示的に `dangerously=true` を指定する必要があります。

### 共通

- **監査ログ** — 監査ログを有効にすると、すべてのホストアクセス操作が記録されます。
- **出力マスキング** — ツールやコマンドの出力に含まれる機密データは、AI に返す前にマスクされます。
- **ホストパスマスキング** — ホスト OS のパス（例: `/Users/username/`）はマスクされ、ホストのユーザー名が AI に伝わらないようにします。
