# 互換性の約束 / Compatibility Contract (1.x)

> **English summary**: This document defines the public 1.x compatibility contract of `lanewright`—which configuration keys, exported environment variables for user commands, CLI entrypoints, flags, exit codes, and machine-readable record tokens external wrappers, launch gates, and watchers may rely on. Non-`internal` items listed in the `contract` blocks below are backed by automated tests and will not be removed or changed incompatibly within 1.x (breaking changes wait for 2.0; additive extensions are allowed in 1.x). Lines starting with `internal` inside `contract` blocks are listed solely for exhaustive classification so new flags or keys cannot be added without an explicit decision—they are **not** promised and must not be relied on externally, nor is anything under Section 5 ("Not promised / Reference"). `lanes/tests/test-compat-contract.sh` and `lanes/tests/compat-baseline.txt` verify these `contract` blocks against the codebase.

自分の仕組み（ラッパー・起動の門・監視スクリプト・フック）がキットのどこに頼ってよいかを 1 枚にまとめた約束です。ここに約束として載っているものだけに頼っていれば、1.x の間でキットを更新しても壊れません。

---

## 1. 版の決まりと契約一覧の読み方

版の番号は [Semantic Versioning](https://semver.org/lang/ja/) に従います。

- **変えない・消さない（2.0 まで維持）**: この文書で約束した設定キー、利用者のコマンドへ渡す環境変数、入口のパスと受け付けるオプション、終了コード、および記録の決まった行頭・キー・固定語。これらを壊す変更や削除は `2.0.0` でのみ行います。
- **1.x の中で足してよいもの**: 新しい設定キー、新しい入口、既存の入口の新しい任意オプション、記録の新しいキーや行（既存のキーや固定語の意味を変えない追加）。足したときは、この文書と ```` ```contract ```` の一覧にも一緒に足します。
- **守るテストが無いものは約束しない**: 約束の 1 行ずつに、それを守るテストがあります。**名前**（設定キー・利用者へ渡す環境変数・実行できる入口・オプションと受け手および渡す綴り・記録の語）は `lanes/tests/test-compat-contract.sh` がコードに対して確かめ、**振る舞い**（設定の上書きの優先順位・終了コードを返す条件）は `tests/`・`lanes/tests/` にある既存の振る舞いテストが `selftest.sh` で緑になることで確かめます。`lanes/tests/test-compat-contract.sh` の役目は、約束した名前が**読む側の使う形で**ソースに残っていること（名前のうっかり変更の検出）だけに絞り、片方の枝だけの書き換え・ブロック内の 1 文だけの出力先変更・再監視通知の枝ごとの削除といった枝ごとの取りこぼしは名指しの振る舞いテストと人のレビューで確かめます（`.lanes/accepted-limitations.md` 参照）。既存のテストで守られていない振る舞いや、契約テストで守る手段が無い項目は約束に入れず、第 5 節「約束しないもの（参考）」に載せます。また、既存の約束が一覧からうっかり消えないよう、`lanes/tests/compat-baseline.txt`（約束する行の写し）の全行がこの文書の一覧にあることもテストで確かめます。

### ```` ```contract ```` 囲みの行の種類（全 7 種類の一覧）

文書の途中に置いた ```` ```contract ```` の囲みは、`lanes/tests/test-compat-contract.sh` が機械で読む契約一覧（1 行 1 項目、空行なし）です。行頭の種類の語は次の 7 種類だけです。

| 行の形 | 約束か | 意味と確かめること |
|---|---|---|
| `setting <KEY> [<TEST_FILE>]` | 約束する | 設定キーの名前と、既存の環境変数値を捨てない読み込み（例外キーは設定ファイル専用読込。優先順位の振る舞いを守る既存のテストがある行は末尾に `<TEST_FILE>` を添える） |
| `env <FILE> <NAME>` | 約束する | 利用者の確認コマンドやレーン内のコマンドへ `<FILE>` が渡す環境変数の名前 |
| `entry <FILE>` | 約束する | 利用者が直接呼ぶ入口のパス（通常のファイルで実行権限があること） |
| `option <ENTRY> <OPT> [<RECEIVER>...]` | 約束する | `<ENTRY>` が受け付けるオプション。中の台本へ渡すものは渡す側の綴りと実際に解釈する `<RECEIVER>` も並べて確かめる |
| `exit <ENTRY> <CODE> <TEST_FILE>` | 約束する | `<ENTRY>` の終了コード `<CODE>` と、その条件を守っている既存のテスト `<TEST_FILE>`（契約テストは `<ENTRY>` の登録と `<TEST_FILE>` が実在する `selftest.sh` 対象であることだけを確かめる） |
| `record <FILE> <TOKEN>` | 約束する | `<FILE>` が書き出す記録の行頭・キー・固定語（書き出す文字列が読む側の使う形で始まること、画面 QA の判定語は語全体が残っていることを確かめる） |
| `internal setting <KEY>` / `internal option <ENTRY> <OPT> [<RECEIVER>...]` | **約束しない** | 未分類の追加を赤にする逆向き検査で「内部用」と分けるためだけに載せる行（外からは使わない） |

---

## 2. 設定と利用者へ渡す環境変数

各設定キーの既定値・受け付ける値・詳しい動きは **[config.md](config.md)** にあります（ここには繰り返しません）。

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

### 利用者のコマンドへキットが渡す環境変数（`env`）

設定として外から与えるキーとは別に、キットが起動する利用者のコマンドやレーン内の作業環境へ次の 4 つの環境変数を渡すことを約束します。

- `LANES_CHECK_PORT`・`LANES_CHECK_OUTDIR`: `lanes/chk-run.sh <worktree> <port> <outdir>` が確認コマンド（`.lanes/check.sh` または `LANES_CHECK_CMD`）に渡すポート番号と出力先ディレクトリ。
- `LANES_SCRATCH`・`TMPDIR`: 各ランチャがレーン専用の一時領域として作成し、レーン内の作業および `run-gemini.sh --verify` の検証コマンドに渡すディレクトリ（マージ後の後片付けで削除されます）。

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
setting LANES_VERCEL_PROJECT lanes/tests/test-config-export.sh
setting LANES_VERCEL_SCOPE
setting LANES_GENERATED_EXTRA_DIRS lanes/tests/test-chk-run.sh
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
env lanes/chk-run.sh LANES_CHECK_PORT
env lanes/chk-run.sh LANES_CHECK_OUTDIR
env lanes/_common.sh LANES_SCRATCH
env lanes/_common.sh TMPDIR
env lanes/run-gemini-review.sh LANES_SCRATCH
env lanes/run-gemini-review.sh TMPDIR
```

---

## 3. 入口と引数・終了コード

利用者の仕組みが直接呼ぶ入口は次の 16 本です（いずれも通常の実行可能ファイル）。実装とレビューは必ず `lanes/run-impl.sh` と `lanes/run-review.sh` から呼びます（エンジンごとの個別ランチャは中で呼ばれる振り分け先のため、直接呼び出しは約束しません）。

### 終了コードの約束の原則

- **全入口共通**: どの入口も、`0` は「その入口の仕事が普通に終わった」ことを表します。**その逆（`0` 以外は失敗）は約束しません**。正常な問い合わせが `0` 以外を返す入口もあるため（例: `lanes/lanes-status.sh` の `10` = 動いている、`lanes/chk-run.sh --query` の `1` = 使い回せる記録が無い）、`0` 以外の意味は入口ごとの表で読んでください。
  - **注意（`--dry-run` などの試行実行）**: `--dry-run`（および `--apply` を付けない `cleanup-after-merge.sh` / `after-develop-merge.sh`）のように実際の仕事をしない呼び方の `0` は、「予定の表示や事前確認が終わった」ことだけを表し、**今回の判定や終了記録（`.done`・証跡）を書いたことを意味しません**。たとえば `run-review.sh --dry-run` は `0` で終わりますがレビューを実行せず `.done` も更新しないため、前回の `.done` が残っている作業ツリーで終了コード `0` だけを見て今回の判定が書かれたと扱わないでください。
- **入口ごとの非 0 の数値**: 手順書（`README.md`・`docs/*.md`・`lanes/README.md`）で利用者に「この数値で処理を分けてよい」と案内しており、かつ既存の振る舞いテストがその数値と条件を確かめているものだけを下の表で約束します。それ以外の細かい終了コード（子の CLI の終了コードをそのまま返す経路など）は第 5 節の参考表を見てください。

| 入口（キットからの相対パス） | 位置引数と約束するオプション | 約束する終了コード |
|---|---|---|
| `install.sh` | `[--dry-run] [--uninstall]` | `0` = 完了（`--dry-run` は予定表示のみ。非 `0` は第 5 節の参考表） |
| `selftest.sh` | `[--profile <名前>] [--test <相対パス> [--test <相対パス> ...]] [--every-profile]` | `0` = 全部緑または対象外 / `1` = 赤あり・キットのリポ変化 / `2` = 使い方・回せない環境 |
| `lanes/lanes-doctor.sh` | `[--quiet] [<worktree>]` | `0` = 点検通過 / `2` = 不足・設定の誤り・使い方の誤り |
| `lanes/lanes-roles.sh` | `[--print \| --env]` | `0` = 表示完了 / `2` = `LANES_TOOLS`・設定・引数の誤り |
| `lanes/run-impl.sh` | Claude 用: `<worktree> <prompt.md> [label] [--engine claude] [--dry-run]`<br>Gemini 用: `<worktree> <prompt.md> [label] --engine gemini --verify "<cmd>" --allow-path <相対パス> [--allow-path <相対パス> ...] [--no-push] [--dry-run]`<br>（Claude 側の `--engine claude` だけが任意で、Gemini では `--engine gemini`・`--verify`・最低 1 個の `--allow-path` が必須。複数パスは `--allow-path` を繰り返し、`--no-push` は任意。Claude は `--verify`・`--allow-path`・`--no-push` を受け付けない） | `0` = 完了（`--dry-run` は予定表示のみで記録を書かない。非 `0` の詳細は `.done` と第 5 節の参考表） |
| `lanes/run-review.sh` | `<worktree> <prompt.md> [label] [--mode auto\|full\|delta] [--base <sha\|branch>] [--round N] [--force] [--allow-missing-checks] [--engine codex\|gemini\|claude] [--impl-engine claude\|gemini\|codex] [--dry-run]` | `0` = 通常完走または同一 HEAD 再利用（合否は `.done` の `VERDICT:` で見る。ただし `--dry-run` の `0` は予定表示のみで今回の `.done`・判定を書かない。非 `0` は第 5 節の参考表） |
| `lanes/chk-run.sh` | `<worktree> <port> <outdir> [--merge <ref>] [--force]` または `<worktree> --query` | 通常: `0` = 成功・省略 / `1` = 確認失敗・fetch/merge 失敗・入力変化 / `2` = 使い方・確認コマンド未設定・設定や出力先の誤り<br>`--query`: `0` = 使い回せる記録あり / `1` = 使い回せる記録なし / `2` = 使い方・設定の誤り（標準出力の行は第 5 節の参考） |
| `lanes/lanes-status.sh` | `<worktree> [label] [--tail N]` | `0` = `DONE` / `2` = 使い方・設定の誤り / `10` = `RUNNING` / `13` = `FAILED` / `14` = `NONE`（全 6 状態の判定は出力行の先頭語を見る。`11`・`12` は第 5 節の参考表） |
| `lanes/detach-run.sh` | `[--tmux <セッション名> [--linger <秒>]] <launch.log> <コマンド> [引数...]` | `0` = 切り離し起動完了（標準出力に pid を 1 行出す）/ `2` = 起動ログの名前はあるがコマンドが無い（標準エラーが開いているとき）・決め打ちの `python3` 不在・コマンド不在で起動せず拒否（引数なし・起動ログ名が空・コマンド無しで標準エラーが閉じているときの `1` や、起動ログが普通のファイルでない場合の扱いなどは第 5 節の参考表） |
| `lanes/lanes-watch.sh` | `[--until-wake] [--interval <秒>] [--quick-interval <秒>] [--max-hours <時間>]` または `--check` | 見張り: `0` = 変化を検知して終了（`--until-wake` で `WAKE:` を出したとき）または監視時間上限（`--max-hours`）到達 / `2` = 二重起動・引数・巡回失敗<br>`--check`: `0` = 見張りが動いており心拍も有効期限内 / `1` = 見張りが止まっているか心拍が期限切れ（再起動が必要）/ `2` = 引数・設定エラー |
| `lanes/lanes-monitor.sh` | `[--no-append] [--reset] [--allow-redeploy]` | `0` = 巡回完了（変化があったときは 1 行目が `WAKE:` で始まる。変化なしの現在の表示や非 `0` は第 5 節の参考） |
| `lanes/hooks/claude-stop-watch-guard.sh` | オプションなし（Claude Code の `Stop` フックとして標準入力に JSON を受ける） | `0` = 常に 0（止めるときは標準出力に `{"decision": "block", ...}` の JSON を出す） |
| `lanes/cleanup-after-merge.sh` | `<worktree> [--apply] [--merged-commit <40桁SHA>]` | `0` = 完了（`--apply` 無しは予定表示のみ）/ `2` = 引数・設定・削除対象内 `cwd` / `4` = 未 commit・未追跡ファイル保全停止 / `5` = 未マージ・`--merged-commit` 照合不一致 / `7` = 実行中レーン・一時 PostgreSQL 停止失敗・枝先端変化 / `8` = 他は完了し停止未証明の scratch のみ保全 |
| `lanes/after-develop-merge.sh` | `<feature-worktree> [--apply] [--skip-qa] [--no-deps] [--qa-prompt <path>] [--label <label>] [--repo <owner/name>] [--main-checkout <path> --feature-head <sha>] [--merged-commit <40桁SHA>]` | `0` = `--apply` 無しの予定表示・`--apply --skip-qa` での後片付け完了（後片付けの成功だけで QA は始まっていない）・切り離し QA 起動・同期 QA 完走（非 `0` の内訳は第 5 節の参考表） |
| `lanes/run-qa.sh` | `<worktree> <prompt.md> [label] [--dry-run]` | `0` = QA 完走（合否は `.done` の `VERDICT:` で見る。`--dry-run` の `0` は予定表示のみで `.done` を書かない。非 `0` は第 5 節の参考表） |
| `lanes/prepare-screen-qa.sh` | `<checkout> [label] [--url <preview-url>] [--viewpoints <観点ファイル>]` | `0` = プロンプト生成完了 / `2` = URL 未決定・引数・`logs/` 検査の誤り |

内部引き継ぎ専用の引数（`--_lanes-chk-internal`・`--tmux-pane`）、誤用案内用の拒否分岐（`run-qa.sh` の `--mode`・`--base`）、および対話用のヘルプ表示（`-h`・`--help`）は仕組みから頼る対象ではないため、下の一覧では `internal option` として「約束しない」ことを明示しています。

```contract
entry install.sh
option install.sh --dry-run
option install.sh --uninstall
internal option install.sh -h
internal option install.sh --help
exit install.sh 0 tests/test-install.sh
entry selftest.sh
option selftest.sh --profile
option selftest.sh --test
option selftest.sh --every-profile
internal option selftest.sh -h
internal option selftest.sh --help
exit selftest.sh 0 tests/test-selftest-guard.sh
exit selftest.sh 1 tests/test-selftest-guard.sh
exit selftest.sh 2 tests/test-selftest-guard.sh
entry lanes/lanes-doctor.sh
option lanes/lanes-doctor.sh --quiet
internal option lanes/lanes-doctor.sh -h
internal option lanes/lanes-doctor.sh --help
exit lanes/lanes-doctor.sh 0 lanes/tests/test-doctor.sh
exit lanes/lanes-doctor.sh 2 lanes/tests/test-doctor.sh
entry lanes/lanes-roles.sh
option lanes/lanes-roles.sh --print
option lanes/lanes-roles.sh --env
internal option lanes/lanes-roles.sh -h
internal option lanes/lanes-roles.sh --help
exit lanes/lanes-roles.sh 0 lanes/tests/test-roles.sh
exit lanes/lanes-roles.sh 2 lanes/tests/test-roles.sh
entry lanes/run-impl.sh
option lanes/run-impl.sh --engine
option lanes/run-impl.sh --dry-run lanes/run-claude.sh lanes/run-gemini.sh
option lanes/run-impl.sh --verify lanes/run-gemini.sh
option lanes/run-impl.sh --allow-path lanes/run-gemini.sh
option lanes/run-impl.sh --no-push lanes/run-gemini.sh
exit lanes/run-impl.sh 0 lanes/tests/test-roles.sh
entry lanes/run-review.sh
option lanes/run-review.sh --mode lanes/run-codex-review.sh lanes/run-claude-review.sh lanes/run-gemini-review.sh
option lanes/run-review.sh --base lanes/run-codex-review.sh lanes/run-claude-review.sh lanes/run-gemini-review.sh
option lanes/run-review.sh --round lanes/run-codex-review.sh lanes/run-claude-review.sh lanes/run-gemini-review.sh
option lanes/run-review.sh --force lanes/run-codex-review.sh lanes/run-claude-review.sh lanes/run-gemini-review.sh
option lanes/run-review.sh --allow-missing-checks lanes/run-codex-review.sh lanes/run-claude-review.sh lanes/run-gemini-review.sh
option lanes/run-review.sh --engine
option lanes/run-review.sh --impl-engine
option lanes/run-review.sh --dry-run lanes/run-codex-review.sh lanes/run-claude-review.sh lanes/run-gemini-review.sh
exit lanes/run-review.sh 0 lanes/tests/test-roles.sh
entry lanes/chk-run.sh
option lanes/chk-run.sh --merge
option lanes/chk-run.sh --force
option lanes/chk-run.sh --query
internal option lanes/chk-run.sh --_lanes-chk-internal
exit lanes/chk-run.sh 0 lanes/tests/test-chk-run.sh
exit lanes/chk-run.sh 1 lanes/tests/test-chk-run.sh
exit lanes/chk-run.sh 2 lanes/tests/test-chk-run.sh
entry lanes/lanes-status.sh
option lanes/lanes-status.sh --tail
exit lanes/lanes-status.sh 0 lanes/tests/test-prompt-name.sh
exit lanes/lanes-status.sh 2 lanes/tests/test-strip-env.sh
exit lanes/lanes-status.sh 10 lanes/tests/test-common-process.sh
exit lanes/lanes-status.sh 13 lanes/tests/test-prompt-name.sh
exit lanes/lanes-status.sh 14 lanes/tests/test-prompt-name.sh
entry lanes/detach-run.sh
option lanes/detach-run.sh --tmux
option lanes/detach-run.sh --linger
internal option lanes/detach-run.sh --tmux-pane
exit lanes/detach-run.sh 0 lanes/tests/test-detach-run-helper.sh
exit lanes/detach-run.sh 2 lanes/tests/test-detach-run-helper.sh
entry lanes/lanes-watch.sh
option lanes/lanes-watch.sh --until-wake lanes/lanes_watch.py
option lanes/lanes-watch.sh --interval lanes/lanes_watch.py
option lanes/lanes-watch.sh --quick-interval lanes/lanes_watch.py
option lanes/lanes-watch.sh --max-hours lanes/lanes_watch.py
option lanes/lanes-watch.sh --check lanes/lanes_watch.py
internal option lanes/lanes-watch.sh -h lanes/lanes_watch.py
internal option lanes/lanes-watch.sh --help lanes/lanes_watch.py
exit lanes/lanes-watch.sh 0 lanes/tests/test-lanes-watch.sh
exit lanes/lanes-watch.sh 1 lanes/tests/test-lanes-watch.sh
exit lanes/lanes-watch.sh 2 lanes/tests/test-lanes-watch.sh
entry lanes/lanes-monitor.sh
option lanes/lanes-monitor.sh --no-append
option lanes/lanes-monitor.sh --reset
option lanes/lanes-monitor.sh --allow-redeploy
exit lanes/lanes-monitor.sh 0 lanes/tests/test-lanes-monitor.sh
entry lanes/hooks/claude-stop-watch-guard.sh
exit lanes/hooks/claude-stop-watch-guard.sh 0 lanes/tests/test-stop-guard.sh
entry lanes/cleanup-after-merge.sh
option lanes/cleanup-after-merge.sh --apply
option lanes/cleanup-after-merge.sh --merged-commit
exit lanes/cleanup-after-merge.sh 0 lanes/tests/test-cleanup-safety.sh
exit lanes/cleanup-after-merge.sh 2 lanes/tests/test-cleanup-safety.sh
exit lanes/cleanup-after-merge.sh 4 lanes/tests/test-cleanup-safety.sh
exit lanes/cleanup-after-merge.sh 5 lanes/tests/test-cleanup-safety.sh
exit lanes/cleanup-after-merge.sh 7 lanes/tests/test-cleanup-safety.sh
exit lanes/cleanup-after-merge.sh 8 lanes/tests/test-cleanup-safety.sh
entry lanes/after-develop-merge.sh
option lanes/after-develop-merge.sh --apply lanes/cleanup-after-merge.sh
option lanes/after-develop-merge.sh --skip-qa
option lanes/after-develop-merge.sh --no-deps
option lanes/after-develop-merge.sh --qa-prompt
option lanes/after-develop-merge.sh --label
option lanes/after-develop-merge.sh --repo
option lanes/after-develop-merge.sh --main-checkout
option lanes/after-develop-merge.sh --feature-head
option lanes/after-develop-merge.sh --merged-commit lanes/cleanup-after-merge.sh
internal option lanes/after-develop-merge.sh -h
internal option lanes/after-develop-merge.sh --help
exit lanes/after-develop-merge.sh 0 lanes/tests/test-cleanup-qa.sh
entry lanes/run-qa.sh
option lanes/run-qa.sh --dry-run
internal option lanes/run-qa.sh --mode
internal option lanes/run-qa.sh --base
exit lanes/run-qa.sh 0 lanes/tests/test-cleanup-qa.sh
entry lanes/prepare-screen-qa.sh
option lanes/prepare-screen-qa.sh --url
option lanes/prepare-screen-qa.sh --viewpoints
exit lanes/prepare-screen-qa.sh 0 lanes/tests/test-fifo-writes.sh
exit lanes/prepare-screen-qa.sh 2 lanes/tests/test-prepare-screen-qa.sh
```

---

## 4. 記録の形

利用者の仕組みが機械で読み取ると分かっている最小限の行頭・キー・固定語だけを約束します。行の順番ではなく**行頭のキーや語**で拾ってください（将来の 1.x で新しい行が加わることがあります）。

### 4.1 終了の記録（`<worktree>/logs/<label>.done`）

- `EXIT:<整数>`: ランチャの終了コード。
- `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` / `VERDICT: NONE`: レビュー・QA・Codex 実装、および起動前の誤りや途中終了での判定行（Claude・Gemini の実装レーンが通常の手順まで進んだときの 2 行目は `EXIT:<整数>` です。ランチャ別の出し分けは第 5 節の参考を参照してください）。
- `finished=<日時>`: 終了時刻の行。
- `note=<補足>`: 補足があるときに出る行。**`note=` の行頭があることだけを約束します**（中のキーや日本語文言は第 5 節の参考を参照してください）。

### 4.2 起動の記録（`<worktree>/logs/<label>.pid`）

`KEY=value` の行のうち、次の 4 つのキーを約束します（他のキーは第 5 節の参考）。

- `pid=`: ランチャ自身のプロセス番号
- `lane=`: レーンの種別
- `worktree=`: 対象の作業ツリー
- `child_pid=`: 子の CLI を起動したあとに記録される子プロセス番号

### 4.3 証跡（`<worktree>/logs/<label>.evidence.md`）

証跡は人が PR 本文などに貼って読む文書です。機械向けには **1 行目の見出しの形（`## … 証跡`）だけを約束**し、中の箇条書き行は第 5 節の参考とします。

- 実装: `## Claude 実装証跡（<label>）` / `## Gemini 実装証跡（<label>）` / `## Codex 実装証跡（<label>）`
- レビュー・QA: `## Codex レビュー証跡（<label>）` / `## Claude レビュー証跡（<label>）` / `## Gemini レビュー証跡（<label>）` / `## QA レビュー証跡（<label>）`

### 4.4 `lanes/lanes-status.sh` の状態の語

**各レーンの状態を表す行の、最初の語**（空白区切り）は次の 6 種類のどれかです:
`RUNNING`・`STALLED`・`DONE`・`FAILED`・`DEAD`・`NONE`

- **注意（`--tail N` の追加行）**: `--tail N` を付けて未完了・失敗のレーンを表示したとき、状態行のあとに続く字下げされた `  --- …`（見出し行）や `  | …`（ログ末尾の引用行）は**状態の行ではありません**。全出力行を状態行として読まず、先頭が上記 6 語で始まる行（または `--tail` 無しの出力）を状態行として扱ってください。

### 4.5 その他の機械可読出力

- `lanes/lanes-watch.sh --until-wake`: 変化検知時の先頭行 `WAKE:`（`lanes/lanes-monitor.sh` 単発実行の変化あり先頭行も同じ）と、終了直前の最終行 `RE-ARM:`
- `lanes/lanes-roles.sh --env`: `LANES_PROFILE=`・`LANES_ROLE_IMPL=`・`LANES_ROLE_REVIEW=`・`LANES_REVIEW_INDEPENDENT=` の 4 変数
- `lanes/prepare-screen-qa.sh`: 生成プロンプト（`<checkout>/logs/<label>.prompt.md`）内で最終判定行として求める `SCREEN_VERDICT: CLEAN` と `SCREEN_VERDICT: NEEDS_FIX` の 2 語

```contract
record lanes/_common.sh EXIT:
record lanes/_common.sh finished=
record lanes/_common.sh note=
record lanes/_common.sh VERDICT: CLEAN
record lanes/_common.sh VERDICT: NEEDS_FIX
record lanes/_common.sh VERDICT: NONE
record lanes/_common.sh pid=
record lanes/_common.sh lane=
record lanes/_common.sh worktree=
record lanes/_common.sh child_pid=
record lanes/run-claude.sh ## Claude 実装証跡
record lanes/run-gemini.sh ## Gemini 実装証跡
record lanes/run-codex.sh ## Codex 実装証跡
record lanes/run-codex-review.sh ## Codex レビュー証跡
record lanes/run-claude-review.sh ## Claude レビュー証跡
record lanes/run-gemini-review.sh ## Gemini レビュー証跡
record lanes/run-qa.sh ## QA レビュー証跡
record lanes/lanes-status.sh RUNNING
record lanes/lanes-status.sh STALLED
record lanes/lanes-status.sh DONE
record lanes/lanes-status.sh FAILED
record lanes/lanes-status.sh DEAD
record lanes/lanes-status.sh NONE
record lanes/lanes_monitor.py WAKE:
record lanes/lanes_watch.py WAKE:
record lanes/lanes_watch.py RE-ARM:
record lanes/lanes-roles.sh LANES_PROFILE=
record lanes/lanes-roles.sh LANES_ROLE_IMPL=
record lanes/lanes-roles.sh LANES_ROLE_REVIEW=
record lanes/lanes-roles.sh LANES_REVIEW_INDEPENDENT=
record lanes/prepare-screen-qa.sh SCREEN_VERDICT: CLEAN
record lanes/prepare-screen-qa.sh SCREEN_VERDICT: NEEDS_FIX
```

---

## 5. 約束しないもの（参考）

次に挙げるものは 1.x の互換性の約束には含まれず、マイナー・パッチ更新でも変わることがあります。トラブルシュート時の参考として現在のコードの動きを載せますが、外側の仕組みからは依存しないでください。

### 5.1 内部のスクリプト・部品・環境変数・ファイル

- **`contract` 囲み内の `internal` 行**: 逆向き検査で未分類のオプションやキーを検出するために載せているだけであり、互換性は保証しません。
- **エンジンごとの個別ランチャと補助・個別テストスクリプト**:
  - `lanes/run-claude.sh`・`lanes/run-gemini.sh`・`lanes/run-codex.sh`・`lanes/run-codex-review.sh`・`lanes/run-claude-review.sh`・`lanes/run-gemini-review.sh` の直接呼び出し（入口の `lanes/run-impl.sh` と `lanes/run-review.sh` を使ってください）。
  - `lanes/cleanup-merged-worktrees.sh`、および `tests/test-*.sh`・`lanes/tests/test-*.sh` の個別のテストファイル名（自己テストは `selftest.sh` から呼んでください）。
- **中の部品と関数**:
  - `lanes/_common.sh`・`lanes/_strip-env.zsh`・`lanes/lanes.env`・`lanes/review-dedup.zsh`・`lanes/codex-review-output.py`・`lanes/review-history-inspect.py`・`lanes/lanes_monitor.py`・`lanes/lanes_watch.py`・`lanes/vercel_autoredeploy.py`・`lanes/templates/*` のファイル構成・内部関数名・引数。
  - `lanes/lanes-roles.sh` を `source` して中の関数（`lanes_roles_resolve` など）を呼ぶ使い方（外部からは `lanes/lanes-roles.sh --env` を使ってください）。
- **第 2 節の `setting` と `env` 以外の環境変数**:
  - 内部引き継ぎ・テスト差し替え・待機調整用の変数すべて（例: `LANES_ENTRY_PREFLIGHT`・`LANES_PY_FIXED`・`LANES_STRIP_ENV_PINNED`・`LANES_DEFER_CONFIG_ERROR`・`LANES_PROCESS_TOKEN`・`CHK_CACHE`・`CLAUDE_NO_PREAMBLE`・`GEMINI_NO_PREAMBLE`・`GEMINI_PRINT_TIMEOUT` 等の待機秒数・`LANES_WATCH_MONITOR` / `LANES_WATCH_HEARTBEAT` / `LANES_WATCH_GUARD_WATCH`・`LM_NO_VERCEL`、および `selftest.sh` / `test-lint.sh` へ任意で渡す検査補助変数 `LANES_PRIVATE_DENYLIST`・`LANES_LINT_STRICT` など）。
- **自由文と内部状態ファイル**:
  - 標準エラーのエラー文・注意書き、`lanes-status.sh` や `lanes-monitor.sh` の詳細説明部分、証跡や `.done` の `note=` に付く日本語の説明文。
  - `logs/` 内の記録台帳（`.lanes-records`）、排他ロック（`<label>.lock`）、レビュー再利用・振り分け記録（`.<系列>.review-state`・`.<系列>.review-pick`・`.review-reuse-blocked`）、後回し票（`<系列>.followups.md`）、生の CLI 出力・退避ログ（`<名前>.prev-<日時>.*`）。
  - 一時領域（`$LANES_SCRATCH` 内の `.lane`・監査ファイル・`record.*`）、`chk-run.sh` のキャッシュ（`_chk-cache/passed.tsv`）、監視の状態・心拍ファイル（`.lanes-monitor-state.json`・`lanes-monitor-now.txt`・`.lanes-watch.heartbeat`）、導入記録（`installed-links.txt`・`installed-dirs.txt`）。

### 5.2 終了コードの参考表（約束しない・現在のコードの動き）

第 3 節で約束した数値以外の、現在の実装における終了コードの内訳です。子の CLI（Claude・Codex）の非 0 終了コードをそのまま引き継ぐ入口では、終了コードの数値だけでは「入口自身のエラー」と「子の CLI が同じ数値で失敗した場合」を区別できないため、`.done` や証跡をあわせて確認してください。

| 入口 | 現在のコードで返りうるその他の終了コード（参考） |
|---|---|
| `install.sh` | `2` = 不明な引数・`HOME` 不在・設定先が `HOME` の外または導入記録と同名 |
| `lanes/run-impl.sh` | 入口または振り分け先の起動前拒否は `2`、実行中の `logs/` 差し替え検出は `5`、シグナル終了は `129` / `130` / `143`（子の回収未確認時は `3`）。<br>Claude 実行時: Claude CLI が非 0 で終わったときは**その終了コードをそのまま返す**。<br>Gemini 実行時: `3` = `agy` 異常終了・idle 強制停止（救済 commit 時も `3`）/ `4` = 書き込み監査・保存範囲・`.git` 違反 / `5` = `COMMIT_MSG.txt` 無し・commit 失敗 / `6` = push 失敗 / `7` = `--verify` 失敗 / `8` = 無出力停止 |
| `lanes/run-review.sh` | 入口または振り分け先の起動前拒否（`LANES_REVIEW_REQUIRE_CHECKS=1` の記録不足を含む）は `2`、`VERDICT: NONE`（完走せず・`result` イベント欠落・`is_error`・最終行不正）または子の回収未確認は `3`、実行中の作業ツリー・git 制御ファイルや管理フォルダ変更・Gemini 監査違反は `4`、実行中の `logs/` 差し替えは `5`、Gemini 無出力停止は `8`、シグナルは `129` / `130` / `143`。なお Claude・Codex CLI 自身が非 0 で終わったときは原則として**その終了コードをそのまま返す**（作業ツリー等の変更検出で `4` に上書きされる場合などを除く） |
| `lanes/chk-run.sh` | 子孫プロセスの回収を確認できなかったとき、内部の監督役は標準出力に `check=3（…）` を表示しますが、**`chk-run.sh` 入口自身の終了コードは `fail=1` として `1` を返します**（外側から終了コード `3` を待っても検出できません）。シグナル終了は `129`（HUP）/ `143`（TERM） |
| `lanes/lanes-status.sh` | `11` = `STALLED` / `12` = `DEAD`（複数 label 指定時は `14 > 13 > 12 > 11 > 10 > 0` の最大値。既存の自動テストで終了コード数値を検証していないため参考扱い。状態そのものは第 4.4 節の先頭語で判定してください） |
| `lanes/detach-run.sh` | `1` = 引数なし・第 1 引数（起動ログ名）が空文字（`: "${1:?launch.log}"`）・起動ログの名前はあるがコマンドが無く標準エラーが閉じているとき・または起動ログの親ディレクトリを作れない・参照できないとき / `2` = 起動ログが普通のファイル（ハードリンクでないもの）でない場合の拒否（シンボリックリンク・ハードリンク・名前付きパイプ〔FIFO〕・ディレクトリなどは起動せず `2` で拒む。ただし `/dev/null` などの文字デバイスは許可され `0` で起動できる）・`--tmux` の引数誤りや決め打ちの `tmux` 不在・呼び出し元の環境変数を受け取れないとき / その他 = 切り離しに使う `python3` の入口自体が失敗したときの終了コード |
| `lanes/lanes-watch.sh` | シグナル終了時は `128 + シグナル番号`（例: `130`・`143`） |
| `lanes/lanes-monitor.sh` | `2` = 不明な引数・設定の誤り / その他 = `lanes_monitor.py` の異常終了 |
| `lanes/cleanup-after-merge.sh` | `1` = 退避先ディレクトリの作成失敗 / `6` = linked worktree の `.env*` が本体 checkout と不一致で保全停止 |
| `lanes/after-develop-merge.sh` | `1` = QA worktree の `.env*` 複製や依存導入の準備失敗、**または同期実行した `run-qa.sh`（Claude CLI）が `1` で失敗した場合**（数値 `1` だけでは両者を区別できません）/ `2` = 引数・前提の誤り / `5` = **後片付けや QA に進む前の自身の未マージ判定**、`cleanup-after-merge.sh` の未マージ、または `run-qa.sh` 中の `logs/` 差し替え / `4`・`6`・`7` = `cleanup-after-merge.sh` の保全停止（`--skip-qa` 無しでは `cleanup-after-merge.sh` の `8` は注意を出して QA へ進むため、**`cleanup-after-merge.sh` が返した `8` をそのまま返すのは `--skip-qa` のときだけ**です。なお同期実行した `run-qa.sh` では子の非 0 が引き継がれるため、子が `8` なら入口も `8` になりえます）/ その他 = 同期実行した `run-qa.sh` の終了コードをそのまま引き継ぐ |
| `lanes/run-qa.sh` | 起動前拒否は `2`。Claude CLI が `0` で終わったうえで `VERDICT: NONE`（`result` 欠落・`is_error` を含む）になったときは `3`、実行中の作業ツリー・git 管理フォルダ変更は `4`、実行中の `logs/` 差し替えは `5`、子の回収未確認は `3`、シグナルは `129` / `130` / `143`。**Claude CLI が非 0（例: `1`）で終わったときは、作業ツリー変更で上書きされない限りその終了コードをそのまま返します** |

### 5.3 記録・証跡の参考項目（約束しない・現在のコードの動き）

- **`.done` のその他の行・ランチャ別の 2 行目・`note=` の中身**:
  - ランチャ別の 2 行目（完了関数へ渡す値）: レビュー 3 種（`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh`）と QA（`run-qa.sh`）は `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` / `VERDICT: NONE`、Codex 実装（`run-codex.sh`）は `lanes_extract_verdict` の判定（制御ファイル変更検出時は `VERDICT: NEEDS_FIX`）、Claude・Gemini 実装（`run-claude.sh`・`run-gemini.sh`）は通常手順まで進んだときは `EXIT:<整数>`（起動前エラーや途中終了・シグナル時は `VERDICT: NONE`）。
  - `elapsed_min=<整数>`（経過分数）。
  - `note=` に入る主な補足語: レビュー通常実行の `rc=<整数>`・`gate=<CLEAN|FIX|MERGE_WITH_FOLLOWUP|STOP_P0P1|ESCALATE>`・`P0:<数> P1:<数> P2:<数> P3:<数>`、Codex レビュー `VERDICT: NONE` 時の `reason=<固定語>`、前回指摘持ち越し時の `previous=<not-resolved|current-not-clean|previous-blocking|previous-unmarked>`、同一 HEAD 再利用時の `skip-same-head round=<整数>`、QA 通常実行の `claude rc=<整数>`。
- **`.pid` のその他のキー**:
  - `lstart=`・`started=`・`started_epoch=`・`model=`・`effort=`・`scratch=`・`child_lstart=`。
- **証跡（`<label>.evidence.md`）本文の箇条書き行（通常実行と省略実行の違い）**:
  - 実装レーン: `- 結果: EXIT:<整数>…`・`- モデル:`・`- 対象:`・`- HEAD:`・`- 実行:`・`- ログ:`・`- 作業場所（scratch）:` など（ランチャごとに細部が異なります）。
  - レビューレーンの**通常実行**: `- VERDICT: …`・`- 対象:`・`- モード:`・`- モデル:`・`- 指摘: P0:… / GATE: …`・`- 必須検証の成功確認:`・`- 必須検証:`・`- 実行:`・`- HEAD:`・`- ログ:`・`- 作業場所（scratch）:`（および条件に応じた警告・持ち越し理由行）。
  - レビューレーンで**同じ内容のレビューを省略した実行（`skip-same-head`）**: 出るのは `- VERDICT: …`・`- 対象:`・`- モード: skip-same-head…`・`- 必須検証:`・`- 実行:`・`- HEAD:` のみであり、**`- モデル:`・`- 作業場所（scratch）:`・`- 必須検証の成功確認:` に加えて `- ログ:` と `- 指摘: … / GATE: …` も出力されません**。
  - QA レーン（`run-qa.sh`）: `- HEAD:` ではなく `- レビュー中の HEAD 変化:` が出力され、`- 指摘:` や `- 必須検証:` の行はありません。
- **その他の標準出力の参考項目**:
  - `chk-run.sh`: `--query` と通常実行が同じ標準出力を共有するため、再利用可否の機械分岐は第 3 節の終了コード（`0` / `1` / `2`）で行ってください。現在の標準出力行は、`--query` が `reuse=yes`（続けて `head=`・`recorded=`・`check=`・`fp=`）または `reuse=no reason=<no-check|no-record|cache-link|uncommitted|unresolvable|input-changed|state-error>`、通常実行が `head=`・`check=`・`skip=same-tree`・`recorded=`・`record=no reason=…` です。
  - `lanes-monitor.sh` / `lanes-watch.sh`: 変化なしの `QUIET`、`--check` の `WATCH OK`・`WATCH STALE`・`WATCH DEAD`・`LANES RUNNING`。
  - `prepare-screen-qa.sh`: 標準出力の `preview=`・`prompt=`・`meta=`・`viewpoints=`。
