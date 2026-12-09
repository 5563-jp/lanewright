# 互換性の約束 / Compatibility Contract (1.x)

> **English summary**: This document defines the public 1.x compatibility contract of `lanewright`—which configuration keys, CLI entrypoints, flags, exit codes, and machine-readable record tokens external wrappers, launch gates, and watchers may rely on. Anything listed in the `contract` blocks below will not be removed or changed incompatibly within 1.x (breaking changes wait for 2.0; additive extensions are allowed in 1.x). Anything listed under Section 5 ("Not promised") is internal and may change between minor or patch releases. `lanes/tests/test-compat-contract.sh` verifies these `contract` blocks against the codebase.

自分の仕組み（ラッパー・起動の門・監視スクリプト・フック）がキットのどこに頼ってよいかを 1 枚にまとめた約束です。ここに約束として載っているものだけに頼っていれば、1.x の間でキットを更新しても壊れません。

文書の途中に置いた ```` ```contract ```` の囲みは、`lanes/tests/test-compat-contract.sh` が機械で読んでコードと照合する契約一覧（1 行 1 項目）です。

---

## 1. 版の決まり

版の番号は [Semantic Versioning](https://semver.org/lang/ja/) に従います。

- **変えない・消さない（2.0 まで維持）**: この文書で約束した設定キー、入口のパスと受け付けるオプション、終了コードの意味、および記録（`.done`・`.pid`・証跡・`chk-run.sh`・`lanes-status.sh`・`lanes-watch.sh` など）の決まった行頭・キー・固定語。これらを壊す変更や削除は `2.0.0` でのみ行います。
- **1.x の中で足してよいもの**: 新しい設定キー、新しい入口、既存の入口の新しい任意オプション、記録の新しいキーや行（既存のキーや固定語の意味を変えない追加）。足したときは、この文書と ```` ```contract ```` の一覧にも一緒に足します。
- **機械での担保**: `lanes/tests/test-compat-contract.sh` が ```` ```contract ```` の全行をコードに対して前向きに確かめ、あわせて `docs/config.md` の表の設定キーと約束した入口のオプションをコードから逆向きに確かめます。約束した所が変わるか、約束するか内部用（`internal`）にするかを決めないまま設定キーや入口のオプションが増えると、テストが赤になります。

---

## 2. 設定

各キーの既定値・受け付ける値・詳しい動きは **[config.md](config.md)** にあります（ここには繰り返しません）。

- **設定ファイルの場所**: 環境変数 `LANES_CONF` があればそのパス。無ければ `${XDG_CONFIG_HOME:-$HOME/.config}/lanewright/lanes.conf`（通常は `~/.config/lanewright/lanes.conf`）。zsh のコードとして読み込まれる（`source` される）ため、他人が書き込める場所には置かないでください。
- **勝つ順番**: **環境変数 > 設定ファイル > 既定値**（設定ファイルが見本どおり `KEY="${KEY:-値}"` または `KEY="${KEY-値}"` で書かれているとき。設定ファイルで `KEY="値"` と固定代入したキーは設定ファイルが勝ちます）。
  - **例外**: `LANES_GENERATED_EXTRA_DIRS` だけは、レーンの中から確認対象外を広げられないよう**設定ファイルからしか読みません**（環境変数は無視されます）。

### 約束する設定キーの要点（40 キー → 詳細は [config.md](config.md)）

- **道具と司令塔**: `LANES_TOOLS`（使う CLI の組み合わせ）・`LANES_COMMANDER`（司令塔の運用印）
- **枝と置き場所**: `LANES_BASE_BRANCH`（統合先の枝）・`LANES_RUNS_ROOT`（worktree 置き場）・`LANES_ARCHIVE_ROOT`（後片付けの退避先）・`LANES_SCRATCH_ROOT`（レーン専用の一時領域）
- **CLI の場所・モデル・effort**: `CLAUDE_BIN` / `CODEX_BIN` / `GEMINI_BIN`、`CLAUDE_MODEL` / `CODEX_MODEL` / `GEMINI_MODEL`、`CLAUDE_EFFORT` / `CODEX_EFFORT` / `GEMINI_EFFORT`
- **実装・レビューの許可**: `CLAUDE_IMPL_PERMISSION_MODE`・`CLAUDE_IMPL_ALLOWED_TOOLS`・`CODEX_IMPL_SANDBOX`・`CODEX_REVIEW_SANDBOX`・`CLAUDE_REVIEW_TOOLS`・`CLAUDE_REVIEW_DENY`・`GEMINI_REVIEW_DENY`
- **レビューの振り分けと必須検証の使い回し**: `LANES_REVIEW_GEMINI_PCT`・`LANES_REVIEW_REUSE_CHECKS`・`LANES_REVIEW_REQUIRE_CHECKS`
- **確認・QA・デプロイ連携**: `LANES_CHECK_CMD`・`LANES_SCREEN_QA_MAP`・`LANES_VERCEL_PROJECT`・`LANES_VERCEL_SCOPE`・`LANES_GENERATED_EXTRA_DIRS`
- **監視・通知・その他**: `LANES_STRIP_ENV_FILE`・`LANES_REVIEW_MAX_ROUNDS`・`LANES_CHECK_INTERVAL_MIN`・`LANES_STALL_MINUTES`・`LANES_NOTIFY`・`LANES_PROMPT_MAX_BYTES`・`LANES_DOWNLOADS_SCAN`・`LANES_DETACH_QA`
- **設定の場所そのもの**: `LANES_CONF`・`XDG_CONFIG_HOME`

```contract
setting LANES_TOOLS
setting LANES_COMMANDER
setting LANES_BASE_BRANCH
setting LANES_RUNS_ROOT
setting LANES_ARCHIVE_ROOT
setting LANES_SCRATCH_ROOT
setting CLAUDE_BIN
setting CODEX_BIN
setting GEMINI_BIN
setting CLAUDE_MODEL
setting CODEX_MODEL
setting GEMINI_MODEL
setting CLAUDE_EFFORT
setting CODEX_EFFORT
setting GEMINI_EFFORT
setting CLAUDE_IMPL_PERMISSION_MODE
setting CLAUDE_IMPL_ALLOWED_TOOLS
setting CODEX_IMPL_SANDBOX
setting CODEX_REVIEW_SANDBOX
setting CLAUDE_REVIEW_TOOLS
setting CLAUDE_REVIEW_DENY
setting GEMINI_REVIEW_DENY
setting LANES_REVIEW_GEMINI_PCT
setting LANES_REVIEW_REUSE_CHECKS
setting LANES_REVIEW_REQUIRE_CHECKS
setting LANES_CHECK_CMD
setting LANES_SCREEN_QA_MAP
setting LANES_VERCEL_PROJECT
setting LANES_VERCEL_SCOPE
setting LANES_GENERATED_EXTRA_DIRS
setting LANES_STRIP_ENV_FILE
setting LANES_REVIEW_MAX_ROUNDS
setting LANES_CHECK_INTERVAL_MIN
setting LANES_STALL_MINUTES
setting LANES_NOTIFY
setting LANES_PROMPT_MAX_BYTES
setting LANES_DOWNLOADS_SCAN
setting LANES_DETACH_QA
setting LANES_CONF
setting XDG_CONFIG_HOME
```

---

## 3. 入口と引数

利用者の仕組みが直接呼ぶ入口は次の 16 本です。実装とレビューは必ず `lanes/run-impl.sh` と `lanes/run-review.sh` から呼びます（エンジンごとの個別ランチャは中で呼ばれる振り分け先のため、直接呼び出しは約束しません）。

| 入口（キットからの相対パス） | 位置引数と約束するオプション | 終了コードの意味 |
|---|---|---|
| `install.sh` | `[--dry-run] [--uninstall]` | `0` = 完了（警告ありを含む）/ `2` = 使い方・前提の誤り |
| `selftest.sh` | `[--profile <名前>] [--test <相対パス> ...] [--every-profile]` | `0` = 全部緑または対象外 / `1` = 赤あり・キットのリポ変化 / `2` = 使い方・回せない環境 |
| `lanes/lanes-doctor.sh` | `[--quiet] [<worktree>]` | `0` = 点検通過 / `2` = 不足・設定の誤り・使い方の誤り |
| `lanes/lanes-roles.sh` | `[--print \| --env]` | `0` = 表示完了 / `2` = `LANES_TOOLS`・引数の誤り |
| `lanes/run-impl.sh` | `<worktree> <prompt.md> [label] [--engine claude\|gemini] [--dry-run] [--verify "<cmd>" --allow-path <相対パス> ... --no-push]` | `0` = 完了 / `2` = 引数・構成・前提エラー / `3` = Gemini 異常終了・子の回収未確認 / `4` = Gemini 監査・保存範囲・`.git` 違反 / `5` = Gemini `COMMIT_MSG.txt` 無し・commit 失敗、または実行中の `logs/` 差し替え / `6` = Gemini push 失敗 / `7` = Gemini `--verify` 失敗 / `8` = Gemini 無出力停止（Claude CLI が非 0 で終わったときはその終了コード、シグナル時は `129` / `130` / `143`） |
| `lanes/run-review.sh` | `<worktree> <prompt.md> [label] [--mode auto\|full\|delta] [--base <sha\|branch>] [--round N] [--force] [--allow-missing-checks] [--engine codex\|gemini\|claude] [--impl-engine claude\|gemini\|codex] [--dry-run]` | `0` = 完走（`VERDICT: CLEAN` または `VERDICT: NEEDS_FIX`、同一 HEAD 省略を含む。合否は `VERDICT:` で見る）/ `2` = 引数・構成・前提・`LANES_REVIEW_REQUIRE_CHECKS=1` の記録不足 / `3` = `VERDICT: NONE`（完走せず・`result` 欠落・`is_error`・解釈不能）または子の回収未確認 / `4` = 実行中の作業ツリー・git 管理フォルダ変更・監査違反 / `5` = 実行中の `logs/` 差し替え / `8` = Gemini レビューの無出力停止（CLI 自身の非 0 やシグナル `129` / `130` / `143` あり） |
| `lanes/chk-run.sh` | `<worktree> <port> <outdir> [--merge <ref>] [--force]` または `<worktree> --query` | 通常: `0` = 成功・省略 / `1` = 確認失敗・fetch/merge 失敗・入力変化 / `2` = 使い方・確認コマンド未設定・設定や出力先の誤り（孫の回収未確認時は `3`、シグナル時は `129` / `130` / `143`）。`--query`: `0` = `reuse=yes` / `1` = `reuse=no` / `2` = 使い方・`LANES_GENERATED_EXTRA_DIRS` 等の設定誤り |
| `lanes/lanes-status.sh` | `<worktree> [label] [--tail N]` | `0` = `DONE` / `2` = 使い方・設定の誤り / `10` = `RUNNING` / `11` = `STALLED` / `12` = `DEAD` / `13` = `FAILED` / `14` = `NONE`（複数 label は最も重い値） |
| `lanes/detach-run.sh` | `[--tmux <セッション名> [--linger <秒>]] <launch.log> <コマンド> [引数...]` | `0` = 切り離し起動完了（標準出力に pid を 1 行出す）/ `1` = 起動ログの親フォルダを作れない・参照できない / `2` = 引数・起動ログ種別・python3 や tmux 不在・受け渡し失敗 |
| `lanes/lanes-watch.sh` | `[--until-wake] [--interval <秒>] [--quick-interval <秒>] [--max-hours <時間>]` または `--check` | 見張り: `0` = `WAKE:` 検知（`--until-wake`）または `--max-hours` 到達 / `2` = 二重起動・引数・巡回失敗（シグナル時は `128 + シグナル番号`）。`--check`: `0` = `WATCH OK` / `1` = `WATCH STALE` または `WATCH DEAD` / `2` = 引数・設定エラー |
| `lanes/lanes-monitor.sh` | `[--no-append] [--reset] [--allow-redeploy]` | `0` = 巡回完了（変化の有無は 1 行目の `WAKE:` / `QUIET` で返す）/ `2` = 使い方・設定の誤り |
| `lanes/hooks/claude-stop-watch-guard.sh` | オプションなし（Claude Code の `Stop` フックとして標準入力に JSON を受ける） | `0` = 常に 0（止めるときは標準出力に `{"decision": "block", ...}` の JSON を出す） |
| `lanes/cleanup-after-merge.sh` | `<worktree> [--apply] [--merged-commit <40桁SHA>]` | `0` = 完了・dry-run / `1` = 退避先作成失敗 / `2` = 引数・前提・cwd が削除対象内・設定の誤り / `4` = 未 commit・退避対象外の未追跡ファイルあり / `5` = 未マージ・`--merged-commit` 照合不一致 / `6` = `.env*` が本体と不一致 / `7` = 実行中レーン・一時 PostgreSQL 停止失敗・枝先端の変化 / `8` = worktree 消失済みで停止未証明の scratch のみ保全 |
| `lanes/after-develop-merge.sh` | `<feature-worktree> [--apply] [--skip-qa] [--no-deps] [--qa-prompt <path>] [--label <label>] [--repo <owner/name>] [--main-checkout <path> --feature-head <sha>] [--merged-commit <40桁SHA>]` | `0` = dry-run・切り離し QA 起動・QA 完走 / `1` = QA worktree 準備失敗 / `2` = 引数・前提の誤り / `3`・`4`・`5` = `run-qa.sh` または `cleanup-after-merge.sh` からの終了コード / `6`・`7` = `cleanup-after-merge.sh` の停止コード / `8` = `--skip-qa` 時の scratch 保全 |
| `lanes/run-qa.sh` | `<worktree> <prompt.md> [label] [--dry-run]` | `0` = 完走（`VERDICT: CLEAN` または `VERDICT: NEEDS_FIX`）・dry-run / `2` = 引数・構成・前提エラー / `3` = `VERDICT: NONE`・子の回収未確認 / `4` = 実行中の作業ツリー・git 管理フォルダ変更 / `5` = 実行中の `logs/` 差し替え |
| `lanes/prepare-screen-qa.sh` | `<checkout> [label] [--url <preview-url>] [--viewpoints <観点ファイル>]` | `0` = プロンプト生成完了 / `2` = URL 未決定・引数・`logs/` 検査の誤り |

内部引き継ぎ専用の引数（`--_lanes-chk-internal`・`--tmux-pane`）、誤用案内用の拒否分岐（`run-qa.sh` の `--mode`・`--base`）、および対話用のヘルプ表示（`-h`・`--help`）は仕組みから頼る対象ではないため、下の一覧では `internal option` として「約束しない」ことを明示しています。

```contract
entry install.sh
option install.sh --dry-run
option install.sh --uninstall
internal option install.sh -h
internal option install.sh --help
exit install.sh 0
exit install.sh 2
entry selftest.sh
option selftest.sh --profile
option selftest.sh --test
option selftest.sh --every-profile
internal option selftest.sh -h
internal option selftest.sh --help
exit selftest.sh 0
exit selftest.sh 1
exit selftest.sh 2
entry lanes/lanes-doctor.sh
option lanes/lanes-doctor.sh --quiet
internal option lanes/lanes-doctor.sh -h
internal option lanes/lanes-doctor.sh --help
exit lanes/lanes-doctor.sh 0
exit lanes/lanes-doctor.sh 2
entry lanes/lanes-roles.sh
option lanes/lanes-roles.sh --print
option lanes/lanes-roles.sh --env
internal option lanes/lanes-roles.sh -h
internal option lanes/lanes-roles.sh --help
exit lanes/lanes-roles.sh 0
exit lanes/lanes-roles.sh 2
entry lanes/run-impl.sh
option lanes/run-impl.sh --engine
option lanes/run-impl.sh --dry-run
option lanes/run-impl.sh --verify
option lanes/run-impl.sh --allow-path
option lanes/run-impl.sh --no-push
exit lanes/run-impl.sh 0
exit lanes/run-impl.sh 2
exit lanes/run-impl.sh 3
exit lanes/run-impl.sh 4
exit lanes/run-impl.sh 5
exit lanes/run-impl.sh 6
exit lanes/run-impl.sh 7
exit lanes/run-impl.sh 8
entry lanes/run-review.sh
option lanes/run-review.sh --mode
option lanes/run-review.sh --base
option lanes/run-review.sh --round
option lanes/run-review.sh --force
option lanes/run-review.sh --allow-missing-checks
option lanes/run-review.sh --engine
option lanes/run-review.sh --impl-engine
option lanes/run-review.sh --dry-run
exit lanes/run-review.sh 0
exit lanes/run-review.sh 2
exit lanes/run-review.sh 3
exit lanes/run-review.sh 4
exit lanes/run-review.sh 5
exit lanes/run-review.sh 8
entry lanes/chk-run.sh
option lanes/chk-run.sh --merge
option lanes/chk-run.sh --force
option lanes/chk-run.sh --query
internal option lanes/chk-run.sh --_lanes-chk-internal
exit lanes/chk-run.sh 0
exit lanes/chk-run.sh 1
exit lanes/chk-run.sh 2
entry lanes/lanes-status.sh
option lanes/lanes-status.sh --tail
exit lanes/lanes-status.sh 0
exit lanes/lanes-status.sh 2
exit lanes/lanes-status.sh 10
exit lanes/lanes-status.sh 11
exit lanes/lanes-status.sh 12
exit lanes/lanes-status.sh 13
exit lanes/lanes-status.sh 14
entry lanes/detach-run.sh
option lanes/detach-run.sh --tmux
option lanes/detach-run.sh --linger
internal option lanes/detach-run.sh --tmux-pane
exit lanes/detach-run.sh 0
exit lanes/detach-run.sh 1
exit lanes/detach-run.sh 2
entry lanes/lanes-watch.sh
option lanes/lanes-watch.sh --until-wake
option lanes/lanes-watch.sh --interval
option lanes/lanes-watch.sh --quick-interval
option lanes/lanes-watch.sh --max-hours
option lanes/lanes-watch.sh --check
internal option lanes/lanes-watch.sh -h
internal option lanes/lanes-watch.sh --help
exit lanes/lanes-watch.sh 0
exit lanes/lanes-watch.sh 1
exit lanes/lanes-watch.sh 2
entry lanes/lanes-monitor.sh
option lanes/lanes-monitor.sh --no-append
option lanes/lanes-monitor.sh --reset
option lanes/lanes-monitor.sh --allow-redeploy
exit lanes/lanes-monitor.sh 0
exit lanes/lanes-monitor.sh 2
entry lanes/hooks/claude-stop-watch-guard.sh
exit lanes/hooks/claude-stop-watch-guard.sh 0
entry lanes/cleanup-after-merge.sh
option lanes/cleanup-after-merge.sh --apply
option lanes/cleanup-after-merge.sh --merged-commit
exit lanes/cleanup-after-merge.sh 0
exit lanes/cleanup-after-merge.sh 1
exit lanes/cleanup-after-merge.sh 2
exit lanes/cleanup-after-merge.sh 4
exit lanes/cleanup-after-merge.sh 5
exit lanes/cleanup-after-merge.sh 6
exit lanes/cleanup-after-merge.sh 7
exit lanes/cleanup-after-merge.sh 8
entry lanes/after-develop-merge.sh
option lanes/after-develop-merge.sh --apply
option lanes/after-develop-merge.sh --skip-qa
option lanes/after-develop-merge.sh --no-deps
option lanes/after-develop-merge.sh --qa-prompt
option lanes/after-develop-merge.sh --label
option lanes/after-develop-merge.sh --repo
option lanes/after-develop-merge.sh --main-checkout
option lanes/after-develop-merge.sh --feature-head
option lanes/after-develop-merge.sh --merged-commit
internal option lanes/after-develop-merge.sh -h
internal option lanes/after-develop-merge.sh --help
exit lanes/after-develop-merge.sh 0
exit lanes/after-develop-merge.sh 1
exit lanes/after-develop-merge.sh 2
exit lanes/after-develop-merge.sh 3
exit lanes/after-develop-merge.sh 4
exit lanes/after-develop-merge.sh 5
exit lanes/after-develop-merge.sh 6
exit lanes/after-develop-merge.sh 7
exit lanes/after-develop-merge.sh 8
entry lanes/run-qa.sh
option lanes/run-qa.sh --dry-run
internal option lanes/run-qa.sh --mode
internal option lanes/run-qa.sh --base
exit lanes/run-qa.sh 0
exit lanes/run-qa.sh 2
exit lanes/run-qa.sh 3
exit lanes/run-qa.sh 4
exit lanes/run-qa.sh 5
entry lanes/prepare-screen-qa.sh
option lanes/prepare-screen-qa.sh --url
option lanes/prepare-screen-qa.sh --viewpoints
exit lanes/prepare-screen-qa.sh 0
exit lanes/prepare-screen-qa.sh 2
```

---

## 4. 記録の形

利用者の仕組みが読み取る記録ファイルと標準出力の行頭・キー・固定語です。行の順番ではなく**行頭のキーや見出し**で拾ってください（将来の 1.x で新しい行が加わることがあります）。日本語の補足説明文は対象外です。

### 4.1 終了の記録（`<worktree>/logs/<label>.done`）

- `EXIT:<整数>`: ランチャの終了コード（1 行目）。
- `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` / `VERDICT: NONE`: レビュー・QA・Codex 実装、および起動前の誤り・途中終了の 2 行目（Claude・Gemini の実装レーンが通常の手順まで進んだときの 2 行目は `EXIT:<整数>`）。
- `finished=<日時>`・`elapsed_min=<整数>`: 終了時刻と経過分数。
- `note=<補足>`: 補足があるときだけ出る行。レビューと QA の通常終了では次の機械可読キーが入ります。
  - レビュー通常実行: `rc=<整数>`・`gate=<GATE>`・`P0:<数> P1:<数> P2:<数> P3:<数>`
  - Codex レビューで `VERDICT: NONE` のとき: `reason=<固定語>`
  - レビューで前回の指摘を持ち越して `VERDICT: NEEDS_FIX` になったとき: `previous=<not-resolved|current-not-clean|previous-blocking|previous-unmarked>`
  - レビューで同一 HEAD の前回結果を再利用したとき: `skip-same-head round=<整数>`
  - QA 通常実行: `rc=<整数>`

### 4.2 起動の記録（`<worktree>/logs/<label>.pid`）

`KEY=value` の行で記録されます（読む側は必要なキー名で拾います）。

- 起動直後に書かれる項目: `pid=`・`lstart=`・`started=`・`started_epoch=`・`lane=`・`worktree=`・`model=`・`effort=`
- 一時領域の作成後に足される項目: `scratch=`
- 子の CLI 起動後に足される項目: `child_pid=`・`child_lstart=`

### 4.3 証跡（`<worktree>/logs/<label>.evidence.md`）

- **1 行目の見出し**:
  - 実装: `## Claude 実装証跡（<label>）` / `## Gemini 実装証跡（<label>）` / `## Codex 実装証跡（<label>）`
  - レビュー・QA: `## Codex レビュー証跡（<label>）` / `## Claude レビュー証跡（<label>）` / `## Gemini レビュー証跡（<label>）` / `## QA レビュー証跡（<label>）`
- **決まった箇条書き行**:
  - 実装の結果行: `- 結果: EXIT:<整数>`
  - レビュー・QA の判定行: `- VERDICT: CLEAN` / `- VERDICT: NEEDS_FIX` / `- VERDICT: NONE`
  - 共通の項目行頭: `- モデル:`（同一 HEAD 省略時を除く）・`- 対象:`・`- 実行:`・`- HEAD:`（QA は `- レビュー中の HEAD 変化:`）・`- ログ:`・`- 作業場所（scratch）:`（省略時を除く）
  - レビュー・QA のモード行頭: `- モード:`（同一 HEAD 省略時は `skip-same-head` を含む）
  - レビューの指摘・門の行: `- 指摘: P0:<数> P1:<数> P2:<数> P3:<数> / GATE: <CLEAN|FIX|MERGE_WITH_FOLLOWUP|STOP_P0P1|ESCALATE>`
  - レビューの必須検証行頭: `- 必須検証の成功確認:`（省略時を除く）・`- 必須検証:`

### 4.4 `lanes/chk-run.sh` と `--query` の出力

- `chk-run.sh <worktree> --query`:
  - 使い回せるとき（exit 0）: 1 行目 `reuse=yes`、続けて `head=`・`recorded=`・`check=`（値は `.lanes/check.sh` または `LANES_CHECK_CMD`）・`fp=`
  - 使えないとき（exit 1）: `reuse=no reason=<no-check|no-record|cache-link|uncommitted|unresolvable|input-changed|state-error>`
- 通常実行 `chk-run.sh <worktree> <port> <outdir>`:
  - `head=`・`check=`・（同一入力で省略したとき）`skip=same-tree`・（記録したとき）`recorded=`・（通ったが記録しないとき）`record=no reason=<uncommitted|unresolvable>…`

### 4.5 `lanes/lanes-status.sh` の状態の語

各出力行の 1 語目（空白区切り）は次の 6 種類のどれかです:
`RUNNING`・`STALLED`・`DONE`・`FAILED`・`DEAD`・`NONE`

### 4.6 `lanes/lanes-watch.sh`・`lanes/lanes-monitor.sh`・その他の機械可読出力

- `lanes-watch.sh --until-wake`: 変化検知時の 1 行目は `WAKE:` で始まり、終了直前の最終行は `RE-ARM:` で始まります。
- `lanes-watch.sh`（常駐）・`lanes-monitor.sh`: 見回りごとの 1 行目は `WAKE:` または `QUIET` です。
- `lanes-watch.sh --check`: 1 行目は `WATCH OK`（exit 0）・`WATCH STALE`（exit 1）・`WATCH DEAD`（exit 1）のどれかで始まり、続けて `LANES RUNNING` の集計行を出します。
- `lanes-roles.sh --env`: `LANES_PROFILE=`・`LANES_ROLE_IMPL=`・`LANES_ROLE_REVIEW=`・`LANES_REVIEW_INDEPENDENT=` の 4 行を出します。
- `prepare-screen-qa.sh`: 標準出力に `preview=`・`prompt=`・`meta=`・`viewpoints=` を出し、生成プロンプトで最終判定行 `SCREEN_VERDICT: CLEAN` または `SCREEN_VERDICT: NEEDS_FIX` を求めます。

```contract
record lanes/_common.sh EXIT:
record lanes/_common.sh VERDICT: NONE
record lanes/_common.sh finished=
record lanes/_common.sh elapsed_min=
record lanes/_common.sh note=
record lanes/run-codex-review.sh VERDICT:
record lanes/run-codex-review.sh VERDICT: CLEAN
record lanes/run-codex-review.sh VERDICT: NEEDS_FIX
record lanes/run-codex-review.sh VERDICT: NONE
record lanes/run-codex-review.sh rc=
record lanes/run-codex-review.sh gate=
record lanes/run-codex-review.sh P0:
record lanes/run-codex-review.sh P1:
record lanes/run-codex-review.sh P2:
record lanes/run-codex-review.sh P3:
record lanes/run-codex-review.sh reason=
record lanes/run-codex-review.sh previous=
record lanes/run-codex-review.sh skip-same-head
record lanes/run-codex-review.sh round=
record lanes/review-dedup.zsh not-resolved
record lanes/review-dedup.zsh current-not-clean
record lanes/review-dedup.zsh previous-blocking
record lanes/review-dedup.zsh previous-unmarked
record lanes/_common.sh pid=
record lanes/_common.sh lstart=
record lanes/_common.sh started=
record lanes/_common.sh started_epoch=
record lanes/_common.sh lane=
record lanes/_common.sh worktree=
record lanes/_common.sh model=
record lanes/_common.sh effort=
record lanes/_common.sh scratch=
record lanes/_common.sh child_pid=
record lanes/_common.sh child_lstart=
record lanes/run-claude.sh ## Claude 実装証跡
record lanes/run-gemini.sh ## Gemini 実装証跡
record lanes/run-codex.sh ## Codex 実装証跡
record lanes/run-codex-review.sh ## Codex レビュー証跡
record lanes/run-claude-review.sh ## Claude レビュー証跡
record lanes/run-gemini-review.sh ## Gemini レビュー証跡
record lanes/run-qa.sh ## QA レビュー証跡
record lanes/run-claude.sh - 結果: EXIT:
record lanes/_common.sh - モデル:
record lanes/run-codex-review.sh - 対象:
record lanes/run-codex-review.sh - モード:
record lanes/run-codex-review.sh - 指摘:
record lanes/run-codex-review.sh GATE:
record lanes/run-codex-review.sh - 必須検証の成功確認:
record lanes/review-dedup.zsh - 必須検証:
record lanes/review-dedup.zsh CLEAN
record lanes/review-dedup.zsh FIX
record lanes/review-dedup.zsh MERGE_WITH_FOLLOWUP
record lanes/review-dedup.zsh STOP_P0P1
record lanes/review-dedup.zsh ESCALATE
record lanes/run-codex-review.sh - 実行:
record lanes/run-codex-review.sh - HEAD:
record lanes/run-codex-review.sh - ログ:
record lanes/run-codex-review.sh - 作業場所（scratch）:
record lanes/chk-run.sh reuse=yes
record lanes/chk-run.sh reuse=no
record lanes/chk-run.sh reason=
record lanes/chk-run.sh head=
record lanes/chk-run.sh recorded=
record lanes/chk-run.sh check=
record lanes/chk-run.sh fp=
record lanes/chk-run.sh skip=same-tree
record lanes/chk-run.sh record=no
record lanes/chk-run.sh reason=no-check
record lanes/chk-run.sh reason=no-record
record lanes/chk-run.sh reason=cache-link
record lanes/chk-run.sh reason=uncommitted
record lanes/chk-run.sh reason=unresolvable
record lanes/chk-run.sh reason=input-changed
record lanes/chk-run.sh reason=state-error
record lanes/lanes-status.sh RUNNING
record lanes/lanes-status.sh STALLED
record lanes/lanes-status.sh DONE
record lanes/lanes-status.sh FAILED
record lanes/lanes-status.sh DEAD
record lanes/lanes-status.sh NONE
record lanes/lanes_watch.py WAKE:
record lanes/lanes_watch.py RE-ARM:
record lanes/lanes_watch.py WATCH OK
record lanes/lanes_watch.py WATCH STALE
record lanes/lanes_watch.py WATCH DEAD
record lanes/lanes_monitor.py WAKE:
record lanes/lanes_monitor.py QUIET
record lanes/lanes_monitor.py LANES RUNNING
record lanes/lanes-roles.sh LANES_PROFILE=
record lanes/lanes-roles.sh LANES_ROLE_IMPL=
record lanes/lanes-roles.sh LANES_ROLE_REVIEW=
record lanes/lanes-roles.sh LANES_REVIEW_INDEPENDENT=
record lanes/prepare-screen-qa.sh preview=
record lanes/prepare-screen-qa.sh prompt=
record lanes/prepare-screen-qa.sh meta=
record lanes/prepare-screen-qa.sh viewpoints=
record lanes/prepare-screen-qa.sh SCREEN_VERDICT:
```

---

## 5. 約束しないもの

次に挙げるものはキットの内部実装であり、1.x のマイナー・パッチ更新でも予告なく変わることがあります。外側の仕組みからは依存しないでください。

- **エンジンごとの個別ランチャと補助・個別テストスクリプト**:
  - `lanes/run-claude.sh`・`lanes/run-gemini.sh`・`lanes/run-codex.sh`・`lanes/run-codex-review.sh`・`lanes/run-claude-review.sh`・`lanes/run-gemini-review.sh` の直接呼び出し（入口の `lanes/run-impl.sh` と `lanes/run-review.sh` を使ってください）。
  - `lanes/cleanup-merged-worktrees.sh`、および `tests/test-*.sh`・`lanes/tests/test-*.sh` の個別のテストファイル名（自己テストは `selftest.sh` から呼んでください）。
- **中の部品と関数**:
  - `lanes/_common.sh`・`lanes/_strip-env.zsh`・`lanes/lanes.env`・`lanes/review-dedup.zsh`・`lanes/codex-review-output.py`・`lanes/review-history-inspect.py`・`lanes/lanes_monitor.py`・`lanes/lanes_watch.py`・`lanes/vercel_autoredeploy.py`・`lanes/templates/*` のファイル構成・関数名・引数。
  - `lanes/lanes-roles.sh` を `source` して中の関数（`lanes_roles_resolve` など）を呼ぶ使い方（外部スクリプトからは `lanes/lanes-roles.sh --env` を使ってください）。
- **中で使う環境変数・テスト差し替え用の環境変数**:
  - [config.md](config.md) の表に載っていない変数すべて（例: `LANES_ENTRY_PREFLIGHT`・`LANES_PY_FIXED`・`LANES_STRIP_ENV_PINNED`・`LANES_DEFER_CONFIG_ERROR`・`LANES_PROCESS_TOKEN`・`CHK_CACHE`・`CLAUDE_NO_PREAMBLE`・`GEMINI_NO_PREAMBLE`・`GEMINI_PRINT_TIMEOUT` 等の待機秒数・`LANES_WATCH_MONITOR` / `LANES_WATCH_HEARTBEAT` / `LANES_WATCH_GUARD_WATCH`・`LM_NO_VERCEL` など）。
- **ログや画面の日本語の説明文・案内文**:
  - 標準エラーのエラー文・注意書き、`lanes-status.sh` や `lanes-monitor.sh` の詳細説明部分、証跡の補足文、`.done` の `note=` に付く日本語の説明文。
- **`logs/` の中の上記記録以外のファイル**:
  - 記録の台帳（`logs/.lanes-records`）、排他ロック（`<label>.lock`）、レビュー再利用・振り分けの内部記録（`.<系列>.review-state`・`.<系列>.review-pick`・`.review-reuse-blocked`）、生の CLI 出力（`<label>.json`・`<label>.try1.*`・`<label>.completion.json`・`<label>.last.md`）、退避した過去ログ（`<名前>.prev-<日時>.*`）の形と有無。
- **一時領域と内部状態ファイルの構造**:
  - レーンの一時領域（`$LANES_SCRATCH` の中の `.lane`・監査ファイル・`record.*` など）、`chk-run.sh` のキャッシュ（`_chk-cache/passed.tsv`）、監視の状態・心拍ファイル（`.lanes-monitor-state.json`・`lanes-monitor-now.txt`・`.lanes-watch.heartbeat`）、割合振り分けや導入記録（`review-split.state`・`installed-links.txt`・`installed-dirs.txt`）の置き場所と中身。
