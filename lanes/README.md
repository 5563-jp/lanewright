# lanes — レーンのランチャ一式リファレンス

Mac で Claude / Codex / Gemini（Antigravity CLI `agy`）の CLI（コマンドラインで動く道具）を「レーン」として並列に回すための、
ランチャ（起動用スクリプト）・監視・後片付けの一式です。設定のしかたはキットのルートの手順書と `lanes.conf.example` を見てください。
ここでは各スクリプトの使い方・動き・終了コードをまとめます。

## 1. 全体像

### レーンとは
- **1 作業 = 1 worktree（git の作業ツリーを枝ごとに分けたもの）= 1 ランチャ**。触るファイルが重ならないように作業を分け、依存のないものは同時に起動します。
- worktree は `LANES_RUNS_ROOT`（既定 `$HOME/dev/_runs`）の下に置きます。監視はここを自動で探します。
- ランチャは `--dry-run` を付けると実際には起動せず、組み立てたコマンドだけを表示します（`.pid` / `.done` / ログは触らず、結合済みのプロンプトを `<label>.dry-run.prompt.md` に書くだけ）。書く前に本物の起動と同じ `logs/` の検査を通すので、`logs/` が symlink など本物のフォルダでないとき・`logs/` の中に symlink・ハードリンク・FIFO（名前付きパイプ）などがあるときは、書かずに exit 2 で止まります（`<label>.dry-run.prompt.md` がリンクのときも、置き換えずに止まります）。書くところも待たずに開いて普通のファイルかを確かめるので、検査の後に FIFO へ差し替えられても止まらず、書かずに exit 2 です。ただし `run-gemini-review.sh` の dry-run は、新しいファイルに書いてから名前を置き換えるので、検査の後に差し替えられた FIFO・リンクは開かずに置き換えて 0 で終わります（その先には書きません）。`run-codex.sh` の dry-run はファイルを書きません。

### label（レーンの名前）
- 省略するとプロンプトのファイル名（リンクの場合はたどった先の名前、拡張子なし）になります。
- 使える文字は英数と `. _ -`、先頭は英数だけ（`.hidden` や `-lead` は不可）。日本語名のプロンプトは第 3 引数で label を渡します。二重指定は exit 2。

### 出力ファイル（`<worktree>/logs/`）
| ファイル | 中身 |
|---|---|
| `<label>.log` | 本文 |
| `<label>.json` | 生の出力。Claude は stream-json（1 行 1 イベント）で、実行中も増えるので「最後に出力した時刻」の判定に使う |
| `<label>.stderr.log` | 標準エラー |
| `<label>.prompt.md` | 実際に渡したプロンプトの全文（前置きテンプレを含む） |
| `<label>.last.md` / `<label>.completion.json` | Codex レビューの最終本文と、完了イベント・受信時刻・本文の SHA-256（内容から作る指紋）・未完了時の理由（固定語）・警告の件数と種類（固定語）の照合記録 |
| `<label>.evidence.md` | PR 本文に貼る証跡（実行条件・検証結果・判定） |
| `<label>.pid` | 起動時に書く。pid・`lstart`（プロセス開始時刻）・開始時刻・レーン種別・worktree・CLI に渡す設定のモデルと effort（`model=` / `effort=`。空は CLI の既定。CLI を起動する前に止まったレーンにも残る）・子の pid と開始時刻・scratch のパス |
| `<label>.done` | 終了時に書く。`EXIT:n`・`VERDICT:`・終了時刻・経過分・補足 |
| `<label>.lock` | 同じ label の二重起動を防ぐ排他ロック（消さない・回転しない） |
| `.lanes-records` | ランチャの記録の台帳。ランチャと `detach-run.sh` が、`logs/` に何かを書く前に、書く名前の持ち主を 1 行ずつ載せる（`label:<label>` か `file:<名前>`）。`chk-run.sh` は、ここに載っている持ち主の記録だけを入力の指紋から外す（7 章）。手で書き換えない |

既存のログは上書きせず `<name>.prev-<日時>.<ext>` に退避します。渡すプロンプト（指示書）を `logs/` に置くときは、そのランチャが書く・回転する記録と同じ名前（`logs/<label>.prompt.md`・`logs/<label>.dry-run.prompt.md`・`logs/<label>.log`・`logs/<label>.last.md` など。リンク経由や大文字・小文字違いで同じファイルを指す場合も同じ）にしないでください（`logs/<label>-brief.md` のように別の名前にします。同じだと、または渡した指示書が無い・普通のファイルでないときは、`.done` を含め記録を 1 つも残さず・既存の記録も動かさずに exit 2 で止まります。`lanes-status.sh` は前の状態のまま、記録が無ければ `NONE` になります。止まった理由は `detach-run.sh` の起動ログなどの起動の出力で見ます。`logs/<label>.notes.md` のようなランチャが書かない名前や、プロンプトの写しを書かない `run-codex.sh` での `logs/<label>.prompt.md` などはそのまま使えます）。

### scratch（レーン専用の一時領域）
- 各ランチャは起動時に `$LANES_SCRATCH_ROOT/<repo>/<label>/`（既定 `$LANES_RUNS_ROOT/_scratch/…`）を作り、`TMPDIR` と `LANES_SCRATCH` をそこへ向けます。中の `.lane` に worktree・枝・label を記録します。同じ名前のものが既にあり、それが自分の worktree の `.lane` を持つフォルダでなければ（別 worktree の scratch・`.lane` の無いフォルダやファイル）使わずに `<label>-2`・`-3` … へずらします。
- 一時 DB・ビルド出力・ログ・diff・CSV はすべてここへ置くよう、各 CLI にも指示を渡します（Codex には `developer_instructions`、Claude・Gemini・QA にはプロンプトの先頭）。
  **なぜ**: プロンプトに「ここに置け」と書くだけでは、レビュー用の CLI に届かず `~/Downloads` などへ一時物を作られたことがあるため、CLI 自体への指示として渡します。
- マージ後の `cleanup-after-merge.sh --apply` が、`.lane` の worktree が一致し、フォルダ名が `.lane` の label（ずらしたときは `<label>-<数>`）と合う scratch だけを消します。

### 証跡 `evidence.md`
PR を作るときは `logs/<label>.evidence.md` を本文に貼ります。実装レーンでは typecheck（型の検査）・lint（書き方の検査）・unit（単体テスト）を省略したら「完了」にしません（build は後述の分担に従い、ここでは「未実施（最終検証で担保）」と書きます）。

## 2. 役割の割り振り

`LANES_TOOLS`（使える道具。`claude` は必須）から `lanes-roles.sh` が構成を 1 つに決めます。

| 構成 `LANES_PROFILE` | 道具 | 実装 | レビュー |
|---|---|---|---|
| `full` | claude codex gemini | Claude が主、軽い作業を Gemini | Codex（`run-codex-review.sh`） |
| `claude-codex` | claude codex | Claude | Codex（`run-codex-review.sh`） |
| `claude-gemini` | claude gemini | Claude と Gemini | Claude（`run-claude-review.sh`・別セッション・読み取り専用） |
| `claude-only` | claude | Claude | Claude（同上） |

```zsh
zsh lanes/lanes-roles.sh --print      # 構成と LANES_ROLE_* を表示
zsh lanes/lanes-roles.sh --env        # KEY=value の形で表示
```

自分の zsh スクリプトで変数として使うときは、設定を読み込んでから判定の関数を呼びます（`source lanes-roles.sh` だけでは関数が定義されるだけで、変数は入りません）:
```zsh
source <kit>/lanes/lanes.env          # 設定ファイル（LANES_CONF）を読み、LANES_TOOLS などの既定を埋める
source <kit>/lanes/lanes-roles.sh     # 関数 lanes_roles_resolve を定義する
lanes_roles_resolve || { print -u2 -- "ERROR: $LANES_ROLES_ERROR"; exit 2; }   # ここで LANES_PROFILE などが入る
print -r -- "構成 $LANES_PROFILE / 実装 $LANES_ROLE_IMPL / レビュー $LANES_ROLE_REVIEW"
```

出す変数: `LANES_PROFILE`、`LANES_ROLE_IMPL`（`claude` か `claude gemini`）、`LANES_ROLE_REVIEW`（`codex` か `claude`）、`LANES_REVIEW_INDEPENDENT`（実装とは別の道具でレビューするなら `1`、同じ Claude の別セッションなら `0`）。

### 入口（ふだんはこの 2 つだけ使えばよい）
```zsh
# 実装。--engine を省くと構成どおり。gemini を選んだときは --verify / --allow-path も渡す
zsh lanes/run-impl.sh <worktree> <prompt.md> [label] [--engine claude|gemini] [--dry-run] [--verify "<cmd>" --allow-path <相対パス> ... --no-push]
# レビュー。構成に合うレビュー用ランチャへ振り分ける
zsh lanes/run-review.sh <worktree> <prompt.md> [label] [--mode auto|full|delta] [--base <sha|branch>] [--round N] [--force] [--dry-run]
```
どちらも役割に合うランチャ（下の表の `run-*.sh`）へ振り分けます。個別のランチャを直接呼んでもかまいません（構成に無い道具のランチャは exit 2 で止まります）。
`run-review.sh` は①②（Codex レビュー）でも③④（Claude レビュー）でも、引数をそのまま振り分け先へ渡します。どちらのレビューも同じ `review-dedup.zsh` の仕組み（`--mode auto` の自動の full / delta / 同じ head の結果の再利用、`--round N` と round 3 以降の P2/P3 の後回し、`--force`、`--base` は commit に解決できるもの）と、親の `chk-run.sh` の記録による必須検証の使い回し（6 章）を持ちます。

Gemini と Claude の分け方の目安: 課金・認証・本番 DB・重い端末作業・重い設計判断は Claude。仕様が固まった小さめの作業（目安 6 ファイル・400 行まで）は Gemini に回せます。

### 起動前点検 `lanes-doctor.sh`
```zsh
zsh lanes/lanes-doctor.sh [--quiet] [<worktree>]
```
`LANES_TOOLS` の各道具が入っているか、**サブスク（定額プラン）のアカウントでログインしているか**（API キーでの起動になっていないか）を確かめ、足りないものを全部並べて exit 2 で止まります（揃っていれば 0）。
ログインの見方: Claude は `claude auth status`、Codex は `codex login status`、Gemini（`agy`）はログイン確認のコマンドが無いので、ログイン情報の置き場所 `~/.gemini/antigravity-cli` の有無です。
Gemini を含む構成では、`run-gemini.sh` が必須にしている macOS の端末サンドボックス（`/usr/bin/sandbox-exec`）があって実際に有効にできるかも見ます。ほかに python3 / git / zsh（必須）と gh（任意。無ければ注意だけ）も見ます。
`detach-run.sh`（12 章）が切り離しに使う `python3` も、`detach-run.sh` と同じ 2 つの決まった場所を同じ順で見て、ある場所を出します（動かしはしません）。どちらにも無ければ「`detach-run.sh` は起動できない」と注意だけ出します（ランチャを直に起動するなら要らないので、失敗にはしない）。
設定ファイルに `LANES_GENERATED_EXTRA_DIRS`（7 章）があれば、`chk-run.sh` と同じ確かめで読み、足す定義を `ok` の行に出します。書き方が誤っていれば理由を付けて NG です（`chk-run.sh` と `cleanup-after-merge.sh` が止まる前に気づける）。設定が無ければ何も出しません。
作業ツリーを渡すと、ランチャが記録を書く `logs/` が git に無視されているか（`.gitignore` か `.git/info/exclude`）も見ます。無視されていなければ注意だけ出します（失敗にはしない）。git の作業ツリーでない場所を渡すと NG です。
各ランチャも冒頭で、自分が使う道具だけ同じ点検を通します。テスト用に点検を飛ばす抜け道は用意していません（テストはスタブの CLI で確かめます）。

## 3. スクリプト一覧

### 実装・レビュー・QA のランチャ
| スクリプト | 使い方 | 何をするか |
|---|---|---|
| `run-impl.sh` | `<worktree> <prompt.md> [label] [--engine claude\|gemini] [--dry-run] [gemini 用の --verify/--allow-path/--no-push]` | 構成に合う実装ランチャ（`run-claude.sh` / `run-gemini.sh`）へ振り分ける |
| `run-review.sh` | `<worktree> <prompt.md> [label] [--mode auto\|full\|delta] [--base <sha\|branch>] [--round N] [--force] [--dry-run]` | 構成に合うレビュー用ランチャ（`run-codex-review.sh` / `run-claude-review.sh`）へ振り分ける |
| `run-claude.sh` | `<worktree> <prompt.md> [label] [--dry-run]` | Claude の実装レーン。許可モード `CLAUDE_IMPL_PERMISSION_MODE`（既定 `acceptEdits`）と確認なしで使うツール `CLAUDE_IMPL_ALLOWED_TOOLS` を明示して渡し、秘密を画面に出す形の拒否一覧（`_common.sh` の `LANES_CLAUDE_IMPL_DENY`）を `--disallowedTools=` で常に付ける。前置き `templates/claude-impl-preamble.md`（自己レビューは最大 2 回・指示範囲外のファイルを触らない）を自動で付ける（`CLAUDE_NO_PREAMBLE=1` で無効） |
| `run-gemini.sh` | `<worktree> <prompt.md> [label] --verify "<cmd>" --allow-path <相対パス> [--allow-path ...] [--no-push] [--dry-run]` | Gemini の実装レーン（レビューには使わない）。詳細は下 |
| `run-codex-review.sh` | `<worktree> <prompt.md> [label] [--mode auto\|full\|delta] [--base <sha\|branch>] [--round N] [--force] [--dry-run]` | Codex の `exec review --json` によるレビュー（`-c sandbox_mode="read-only"` で読み取り専用を強制・子の push は止める）。既定 `--mode auto` |
| `run-claude-review.sh` | `<worktree> <prompt.md> [label] [--mode auto\|full\|delta] [--base <sha\|branch>] [--round N] [--force] [--dry-run]` | Claude によるレビュー（別セッション・読み取り専用）。テンプレ `templates/claude-review-{full,delta}.md` を自動で前置き。既定 `--mode auto`（Codex レビューと同じ仕組み） |
| `run-codex.sh` | `<worktree> <prompt.md> [label] [--dry-run]` | Codex に実装させる場合のランチャ（明示して使うときだけ）。sandbox は `CODEX_IMPL_SANDBOX`（既定 `workspace-write`）を明示する |
| `run-qa.sh` | `<worktree> <prompt.md> [label] [--dry-run]` | マージ後の bot QA（観点の洗い出し → bot でできる確認）。テンプレ `templates/qa-bot.md` を前置き。読み取り主体で、作業ツリーか git の管理フォルダ（`gitdir`・共通管理フォルダの参照先、共通の config・`config.worktree`・hooks・`info/attributes`・タグ・stash。Claude レビューと同じ `rvd_git_guard`）を変えたら `NEEDS_FIX`・`EXIT:4`。`CLEAN` は「人の QA 待ち」として報告するだけで、課題管理ツール（チケットの状態など）とは連携しない |

#### 排他を取る前の誤りの記録
引数の誤り・`--base` の形の誤り・設定の値の誤りなどで、label の排他（`.lock`）を取る前に止まったときも、同じ label の前回の `.done` を残したままにはしません。
- 排他を取れたら、前回の `.pid` / `.done` を `.prev-<日時>` に回転し、今回の `.done`（`EXIT:2`・`VERDICT: NONE`・`note=起動前の誤り: ...`）を書きます。`lanes-status.sh` は `FAILED` を返します。
- 排他を取れない（同じ label が実行中）・前回のプロセスが生きているときは「前回の記録には触らない」と出して、記録はそのままにします。
- `logs/` が無いとき（worktree が無い・一度も起動していない）と `--dry-run` のときは何も書きません。label が 2 回指定された・label の形が不正なときも、どの label か決められないので書きません。指示書の名前がランチャの記録とぶつかったとき、および渡した指示書が無い・普通のファイルでない（フォルダ・FIFO・行き先の無いリンクなど）ときも、失敗記録の有効化や引数の値検査より前に止め、`.done` を含め記録を残しません（前回の `.pid` / `.done` があれば回転も上書きもせずそのまま残し、記録が無ければ `lanes-status.sh` は `NONE` のままになります。理由は `detach-run.sh` の起動ログなどの起動の出力で見ます）。
- 不明なオプションも同じく止めて記録します。label は指示書の直後に置いてください。不明なオプションの次の語が `-` で始まらなければ、そのオプションの値として読み捨てます（`--mode full` の `full` を label と取り違えない。`--name=value` の形は次の語を読み捨てません）。全ランチャ共通（`_common.sh` の `lanes_unknown_opt_width`）です。
- 入口（`run-impl.sh` / `run-review.sh`）自身の誤り（不明なオプション・`--engine` の誤り・構成に無い道具・`--round` や `--base` の扱いの誤りなど）も同じです。

#### `run-gemini.sh` の補足
- `--verify`（必須）: 全体テストと build はランチャが**サンドボックス（隔離された実行環境）の外**で実行します。正常終了なら差分がなくても検証します。Gemini 本体はサンドボックス内で typecheck・lint・関係するテストだけを回します。
- `--allow-path`（必須・複数可）: 保存してよい相対パス。ファイルは完全一致、末尾 `/` は配下全体（作業場所に既にあるリンクを除く実際のフォルダを末尾 `/` 無しで渡すと、起動前に `EXIT:2` で止めます。フォルダへのリンク自体を変えるときは `/` を付けません。まだ無いパスはファイルとして扱います）。範囲外の変更は `EXIT:4`。
- 開始時に未保存の変更があれば拒否します。Git の参照先を変える環境変数（`GIT_INDEX_FILE`・`GIT_OBJECT_DIRECTORY`・`GIT_ALTERNATE_OBJECT_DIRECTORIES`・`GIT_DIR`・`GIT_WORK_TREE` など）が起動時に設定されているときも、範囲検査・検証・commit で別の index やオブジェクトを指さないよう理由を出して `EXIT:2` で止めます。commit はランチャが担当し、検証の前に許可範囲の差分を index へ入れてから `--verify` を回し（`git ls-files` などを使うテストが追加・削除後の状態で動くようにするため。異常終了からの救済検証も同じ）、検証が通った後に範囲を再確認・再ステージして今回の `$LANES_SCRATCH/COMMIT_MSG.txt` とともに保存します（ステージ時は作業ツリー外の固定した Python を隔離モード `-I` で動かし、`add.ignoreErrors=false` を強制し、削除は追跡済みだけを扱う `git add -u` で入れ、保存直前の再ステージでは起動時の `HEAD` で追跡されていたファイルそのものだけを `--force` で入れ直し、作業ツリーに差の無い追跡済みサブモジュールのステージ済み更新は再追加の対象から外したうえで、書き換え前後で index の項目が変わったパスが確認済みの対象と完全一致しなければ `EXIT:4` で止めます。許可範囲に未追跡の入れ子のリポジトリがあるときも検証前に `EXIT:4` で止めます。検証の失敗や検証後の検査・メッセージ不備・commit 失敗・複数回の `git add` の途中失敗・一致確認失敗・捕捉可能な途中終了などで commit しないときは、事前ステージが `git add` を始める前に前提違反で止まった場合（利用者の index に触れない）を除き、起動時に確定した Git 管理領域と作業場所に対して `git read-tree HEAD` の後始末を 1 回だけ呼んで `ORIG_HEAD` 等の目印や作業ツリーの変更はそのまま残しつつ index だけを現在の `HEAD` と同じに戻します。失敗した回では検証コマンドが自分でステージした分も戻る点は `.lanes/accepted-limitations.md` の受け入れ済みの限界として記録しています。戻しに失敗したときは値や中身を出さずに `.done` の `note` と標準エラーに記録します。古いメッセージは開始・再試行の前に退避）。
- `agy` には `--sandbox`・`--settings`（`mcp(*)` の呼び出し拒否、秘密を画面に出す形の拒否 `lanes/_common.sh` の `LANES_GEMINI_SECRET_DENY`、端末の道具の許可の扱い `toolPermission` の固定など。利用者の agy の設定に左右されません）・`ANTIGRAVITY_HEADLESS=true` を強制します。書けるのは worktree と scratch だけで、Git の管理領域（`.git` 本体・フック・設定）は渡しません。
  **なぜ**: `.git/hooks` に書かれると、ランチャの `git commit` のときにそのコードが走ってしまうため。そのため本体 checkout（`.git` がディレクトリ）では起動せず、専用の linked worktree が前提です。`agy` の終了後、git を実行する前に worktree の `.git` ファイルが変わっていないことも確かめます（変わっていれば `EXIT:4`）。
- 作業場所の外は、利用者が入れた agy のスキル（`~/.gemini/antigravity-cli/skills` の直下で、`SKILL.md` があるフォルダ）だけを、読むだけ許します（`--settings` の `permissions.allow` に、symlink をたどった実体のフォルダを `read_file(<フォルダ>)` で入れます）。ホーム・agy の設定のフォルダ・スキルのフォルダそのもの・作業ツリーを中に含むフォルダと、`~/.gemini` の中でスキルのフォルダの下ではないフォルダは入れません（比べるのは実体の本当の名前で、大文字・小文字は区別しません）。
  **なぜ**: 端末の道具の許可を固定したので、作業場所の外を読むには承認が要り、ヘッドレスでは承認を聞けないので、agy はそこで止まるためです（agy 1.5.20 で確かめました）。それでも断られて応答なし、または変更なし（宣言の 1 行だけで終わったときを含む）に終わったときは、成功にせず `EXIT:3`（理由は `.done` と記録。断られた後に別のやり方で変更を残して `SUCCESS` なら今までどおり成功）にします。
- 閉じ込めの中からは、手元の DB にもつながりません（`127.0.0.1` の番号・Unix ソケット・外向きのどれも `Operation not permitted`。agy 1.5.20 で確かめました）。agy の設定・引数には「手元の決まった番号だけを通す」指定が無いので、ランチャは通信を開けません。
  DB を使うテストは `--verify` に入れてください（閉じ込めの外で回ります）。直す前に DB で赤を確かめたい票（DB のふるまいが中心の票）は、手元の DB に届く Claude の実装レーン（`run-impl.sh --engine claude`）に回します。
- `main` / `master` / 統合先 / detached HEAD（枝に乗っていない状態）では push しません。`--no-push` は通常終了時もローカル保存まで。
- 時間の上限: 子プロセスが無く出力が `GEMINI_IDLE_GRACE`（既定 60 秒、再開後は `GEMINI_IDLE_RESUME_GRACE` 既定 300 秒）止まれば強制停止（`EXIT:3`）。子が実行中なら idle でも待ちます。出力が `GEMINI_NOOUTPUT_SEC`（既定 600 秒）止まれば停止して作業中の差分を `$LANES_SCRATCH/wip.patch` に保存（`EXIT:8`）。全体の上限は `GEMINI_PRINT_TIMEOUT`（既定 `75m`）。
- 異常終了でも、許可範囲の差分・今回のメッセージ・書き込み監査・`--verify` の成功が揃えば救済 commit しますが、終了コードは `3` のままで push しません。
- 依存の自動用意: worktree の直下と `apps/*/`・`packages/*/` のロックファイル（依存の版を固定するファイル）を見て、`node_modules/.bin` が無い所だけ入れます（`npm ci` / `pnpm install --frozen-lockfile`。`yarn.lock` は案内のみ）。入れるのはサンドボックスの外で、ログは `$LANES_SCRATCH` の下です。
- 変更なしの一時エラーだけ 1 回再試行します。前置きは `templates/gemini-impl-preamble.md`（`GEMINI_NO_PREAMBLE=1` で無効）。

### 監視
| スクリプト | 使い方 | 何をするか |
|---|---|---|
| `lanes-status.sh` | `<worktree> [label] [--tail N]` | レーンの生死を 1 行で返す（4 章）。label 省略で全 label |
| `lanes-monitor.sh` | `[--no-append] [--reset] [--allow-redeploy]` | 1 回分の巡回。`LANES_RUNS_ROOT` の下で `logs/*.pid` を持つ作業ツリー（`.git` がある場所）を探し（`_`・`.` 始まり、退避済み、シンボリックリンクは除外）、`origin` が分かる GitHub リポジトリだけ open PR を照会。前回状態と比べて 1 行目に `WAKE: <理由>` か `QUIET` を出し、新しく終わったものと要対応は省略せず全件出す。`gh`（GitHub の CLI）が無い・未ログインなら PR の照会は黙って飛ばし、直前の PR 状態をそのまま保持する。見張りが見る前に片付けた作業ツリーの終了は、見張りには出ない。QA の自動片付け（`after-develop-merge.sh`）は、片付ける QA の判定をその場で出す |
| `lanes-watch.sh` | `[--until-wake] [--interval 秒] [--quick-interval 秒] [--max-hours 時間]` / `--check` | 5 分ごとのウォッチ（レーンが終わったときは、次の 5 分を待たずに見回る）と定期の生存確認（既定 10 分ごと。`LANES_CHECK_INTERVAL_MIN`。5 章） |
| `hooks/claude-stop-watch-guard.sh` | （Claude Code の Stop フックとして登録） | 司令塔のセッションが 5 分の見張りをかけ直さないまま返事を終えるのを止める（司令塔かどうかは、コマンドの書き方ではなく、`--until-wake` の見張りが動き始めたときに心拍の記録へ残す「起動したセッションの番号」の印で見分ける。印がこのセッションと完全に一致したときだけ止め、見張りを起動していない・別のセッションが起動したセッションには何もしない。止めた後の 2 回目は止めない。[docs/commander-claude.md](../docs/commander-claude.md)） |

`lanes-monitor.sh` の状態は `$LANES_RUNS_ROOT/.lanes-monitor-state.json`（`.lock` で排他）、履歴は `$LANES_RUNS_ROOT/lanes-monitor-now.txt` に 1 行追記します（`--no-append` で止める）。`--reset` は既読状態を捨てて読み直します。

### 確認・後片付け・QA の準備
| スクリプト | 使い方 | 何をするか |
|---|---|---|
| `chk-run.sh` | `<worktree> <port> <outdir> [--merge <ref>] [--force]` / `<worktree> --query` | 統合直前の最終確認（7 章）。対象リポの `.lanes/check.sh`（優先）か `LANES_CHECK_CMD` を 1 本回し、`check=<rc>（出どころ）` を出す。`--query` は回さずに記録を使い回せるかだけ答える（レビューランチャが使う） |
| `cleanup-after-merge.sh` | `<worktree> [--apply] [--merged-commit <40桁SHA>]` | マージ後の後片付けと残骸の退避（9 章）。既定は dry-run（表示だけ）。squash / rebase マージの枝は `--merged-commit` でマージ結果の commit を渡す |
| `cleanup-merged-worktrees.sh` | `<本体 checkout> [--apply]` | リポ全体の worktree に `cleanup-after-merge.sh` を回し、worktree の無いマージ済みローカル枝（`origin/$LANES_BASE_BRANCH` 基準。`main` / `master` / 統合先は除く）も消す。既定 dry-run。個別の停止があれば非 0 |
| `after-develop-merge.sh` | `<feature-worktree> [--apply] [--skip-qa] [--no-deps] [--qa-prompt <path>] [--label <label>] [--repo owner/name] [--main-checkout <path> --feature-head <sha>] [--merged-commit <40桁SHA>]` | 統合後の入口。取り込み固定 → QA 用 worktree → 後片付け → QA 起動（9 章）。既定 dry-run。統合先は `LANES_BASE_BRANCH`（ファイル名は互換のため `develop` のまま）。`--merged-commit` は後片付けにもそのまま渡す |
| `prepare-screen-qa.sh` | `<checkout> [label] [--url <preview-url>] [--viewpoints <観点ファイル>]` | 画面 QA のプロンプト雛形を `logs/` に書く（10 章）。URL が決まらなければ exit 2 |
| `detach-run.sh` | `[--tmux <セッション名> [--linger <秒>]] <launch.log> <コマンド> [引数...]` | 呼び出し元のプロセスグループ（まとめて止められるプロセスの束）から切り離して起動する。`--tmux` を付けると、tmux の画面の中に居続ける親から起動する（12 章） |

### 中で使う部品（直接は呼ばない）
| ファイル | 役割 |
|---|---|
| `_common.sh` | ランチャ共通の処理（設定読み込み・点検・API キー無害化・MCP 遮断・排他・ログ回転・子プロセスの監督・VERDICT 判定）。`LANES_DIR` が空・未設定なら自身の置き場所を使う。zsh 専用で、bash から読むと exit 2 |
| `_strip-env.zsh` | API キー（固定 15 個）・引き継ぎ名（`LANES_STRIP_ENV_PINNED`）・追加一覧（`LANES_STRIP_ENV_FILE`）の無害化と `lanes.env` の読み込み（`_common.sh`・`lanes-doctor.sh`・`chk-run.sh` が共有。`LANES_DIR` が空・未設定なら自身の置き場所を使う）。zsh 組み込みだけで動く |
| `lanes.env` | 最初に `LANES_CONF` の設定ファイルを読み、空のキーを既定値で埋めて、`LANES_*` を export する（Python の部品と `chk-run.sh` に届けるため） |
| `lanes-roles.sh` / `lanes-doctor.sh` | 役割の割り振り / 起動前点検（2 章） |
| `review-dedup.zsh` | 同じレビューを繰り返さない仕組み（6 章） |
| `codex-review-output.py` | Codex レビューの JSON から最終本文と完了記録を作る |
| `lanes_monitor.py` / `lanes_watch.py` | 監視の本体 |
| `vercel_autoredeploy.py` | Vercel の自動再デプロイ（11 章・任意。`LANES_VERCEL_PROJECT` が空なら無効） |
| `templates/` | 実装の前置き・レビューのテンプレ・QA のテンプレ |

### ランチャ共通の流れ
1. worktree を確かめた直後に `.pid` を書く（以後どこで落ちても `.done` が残る）
2. 起動前点検（サブスクのログイン確認。認証状態の本文はログに出さない）→ API キーの環境変数を外す
3. MCP（外部サービスへつなぐ拡張機能）の遮断（8 章）
4. `logs/<label>.lock` の排他ロック
5. プロンプトは stdin（標準入力）で渡す（コマンドライン長の上限と、`-` 始まりのプロンプトがオプション扱いされる事故を避けるため）。上限は `LANES_PROMPT_MAX_BYTES`
6. ログ回転 → 実行 → `EXIT:n` と証跡を書く。終了時に macOS 通知（`LANES_NOTIFY=0` で無効）

## 4. 生死監視（`lanes-status.sh`）

```zsh
zsh lanes/lanes-status.sh <worktree>                    # 全 label を 1 行ずつ
zsh lanes/lanes-status.sh <worktree> <label> --tail 20  # DONE 以外は最終出力ファイルの末尾も出す
```

| 状態 | 意味 | 終了コード | 次にやること |
|---|---|---|---|
| `RUNNING` | pid が生きていて、最終出力から `LANES_STALL_MINUTES`（既定 10）分以内 | 10 | 待つ |
| `STALLED` | pid は生きているが、最終出力から閾値を超えた | 11 | 末尾を見る。許可待ち・利用枠待ちの疑い。子の CPU 時間が増えていれば「動いているが無出力」（build やテスト中など） |
| `DONE` | `.done` が `EXIT:0` | 0 | 待たずに次工程 |
| `FAILED` | `.done` が `EXIT≠0`（前提チェック失敗・VERDICT 無し・CLI エラー・シグナル）、または `.done` が無く pid の同一性が確かめられない | 13 | 末尾と推定原因を添えて報告。同一性不明なら持ち主と終了を確かめるまで止めない・消さない |
| `DEAD` | pid が消えたのに `.done` が無い（`kill -9`・再起動などで後始末も走れなかった） | 12 | 同上 |
| `NONE` | `.pid` も `.done` も無い | 14 | label の間違い。ランチャの標準エラーを見る |

- 複数 label のときは最も重いもの（NONE 14 > FAILED 13 > DEAD 12 > STALLED 11 > RUNNING 10 > DONE 0）。使い方の誤りは 2。
- 引数の誤り（`--base` の値が無い・形式違い、不明なオプション、設定の値の誤り）で排他を取る前に止まったときも、その label の排他を取れれば前回の `.pid` / `.done` を回転して今回の `.done`（`EXIT:2`・`VERDICT: NONE`・`note=起動前の誤り: ...`）を残すので、status は `FAILED` を返します（前回の `DONE` と取り違えない）。同じ label が実行中・前回の子が生きているときは、その旨を出して前回の記録に触りません。label そのものが不正なとき・指示書の名前がランチャの記録とぶつかったとき・指示書が無いまたは普通のファイルでないとき・`logs/` の無い worktree（一度も起動していない）・`--dry-run` のときは何も記録しません（理由は `detach-run.sh` の起動ログなどの起動の出力で見ます）。
- **起動したと言う前に状態を見る**: 起動から 60 秒以内に status を見て、`RUNNING` か `DONE` でなければ起動失敗として末尾を添えて扱います。報告は毎回「状態 / 経過時間 / 最終出力の時刻 / 次にやること」の 4 点。
  **なぜ**: 起動したつもりで実は止まっていて、誰も気づかないまま時間だけ過ぎる事故を防ぐため。

### 同じ label の排他と止め方
- 同じ label は「ランチャが実行中」でも「前回の子（claude / codex / agy）が生きている」でも起動を拒否します（exit 2）。生死は `lstart`（`LC_ALL=C TZ=UTC` 固定の開始時刻）で照合し、pid の使い回しを見分けます。開始時刻が取れないなど同一性が確かめられないものは、終わったとみなさず再起動もログ回転も保留します。
- 止めるときは **`kill <ランチャの pid>`**（`.pid` の `pid=` 行）。ランチャは監督役が子孫の回収を終えるのを待ってから `.done` を書きます。待つのは、平常時は 12 秒ほどまで（待つ間は監督役 1 つの生死だけを聞き、全プロセスの一覧は取りません）。それでも終わらないときは、監督役が使う全プロセスの一覧の `ps`（プロセスの状態を見るコマンド）の重さをその場で測り、遅い（機械が混んでいる）ならその遅さに合わせて延ばし、最長 132 秒ほど（`ps` 1 回が 3 秒で打ち切られるほど遅いとき）で待つのをやめます（そのときは下の `EXIT:3`）。`kill -9` は後始末が走らないので使いません。
- `FAILED` / `DEAD` の行に「子 pid=N 生存」と出たときだけ、その子を `kill N` してから再起動します。`RUNNING` / `STALLED` の子は健全なので kill しません。
- 子孫プロセスは監督役が pid・親 pid・プロセスグループ・開始時刻と起動ごとの合言葉で追い、別グループへ移った孫（テスト用サーバーなど）まで `TERM` → 最大 5 秒 → `KILL` で回収を確かめてから `.done` を書きます（回収を確かめられなければ `EXIT:3`）。プロセス一覧の取得が一時的に失敗しても健全な子は止めず、60 秒続いたときだけ打ち切ります。新しく現れたプロセスの所属（合言葉を持つか）は、見回り 1 回につき `ps` 1 回でまとめて確かめます（開始時刻も照合する）。
- 子（CLI）には、ランチャのシェルの環境変数をそのまま渡します（監督役の `python3` が通る入口（pyenv の shims・Xcode の `/usr/bin/python3` など）が足した・書き換えた環境変数は渡しません。足すのは合言葉の `LANES_PROCESS_TOKEN` だけ）。環境の写しはパイプで監督役へ渡し、ファイル・引数には書きません。受け取れないときは子を起動せず、監督役は終了コード 3 で終わります。`chk-run.sh` の確認コマンドは、今は監督役の `python3` から見えた環境変数で動きます。

### 起動のしかた（親を残す）
短命のシェルから `nohup ... &` で起動すると、シェルの終了と一緒に子が止められることがあります。ランチャ自体を長く生きるシェルからバックグラウンドで起動し、親を残してください（Bot のシェルから呼ぶ場合は 12 章）。

## 5. ウォッチ（`lanes-watch.sh`）

### 5 分ごとのウォッチ
```zsh
zsh lanes/lanes-watch.sh --until-wake          # WAKE: を見つけたら exit 0 で起こす
zsh lanes/lanes-watch.sh --interval 300 --max-hours 12
```
- 既定 300 秒ごと・上限 12 時間で `lanes-monitor.sh --no-append` を回し、`$LANES_RUNS_ROOT/.lanes-watch.heartbeat`（生きている印）を更新します。
- 見回りの合間も、レーンが終わったか（新しい `.done` ができたか）だけは `--quick-interval` 秒ごと（既定 5 秒）に見て、あれば 300 秒を待たずにすぐ見回ります。
  **なぜ**: 見回りが 300 秒ごとだけだと、レーンが終わってから司令塔が次工程をつなぐまで最大 5 分あきます。
  合間に見るのは `logs/` の `.pid` と `.done` の更新時刻だけで（読むだけ。何も書かない。`logs/` と対象のファイルをシンボリックリンクを辿らず待たずに開き、開いた記述子と現在の名前が同じ通常のファイルのままであることを確かめるので、差し替えの途中や読めないものはその回は数えません）、`WAKE:` / `QUIET` の判定と既読の記録は今までどおり `lanes-monitor.sh` がします。
  早めるのは「見回りを始める時刻」です。知らせるまでの時間は、合間の確認の間隔に、見回りそのものの時間（PR の照会など）が足されます。
  見回りを早めるのは、前の見回りの直前には終わっていなかったレーンが終わったときと、同じ label を回し直した実行が終わったときです（同じ実行の `.done` が書き換わっただけでは早めません）。
  止まった疑い（STALLED）・落ちたプロセス（DEAD）・PR の状態は、今までどおり 300 秒ごとの見回りで拾います。`--quick-interval 0` で合間の確認をやめます。
- 二重起動は `.lanes-watch.heartbeat.lock` で排他し、exit 2（ロックファイルは消さない）。
- 司令塔が Claude（`LANES_COMMANDER=claude`）なら `--until-wake` をバックグラウンドで動かし、終了通知で起きて次工程を判断し、また監視を始めます。
- 外の Bot が司令塔なら、`lanes-watch.sh` を親から切り離して常駐させる（12 章の `detach-run.sh`）か、Bot の 5 分ごとの定期実行で `lanes-monitor.sh`（1 回分の巡回）を回します。
  `--until-wake` を付けない `lanes-watch.sh` は終わらずに回り続けるので、定期実行のたびに起動するものではありません（2 本目は exit 2）。

### 定期のウォッチのウォッチ（既定 10 分ごと）
```zsh
zsh lanes/lanes-watch.sh --check
```
- heartbeat の pid・`lstart`・経過秒を照合し、15 分以内（5 分の見回りの 3 回分）なら `WATCH OK`（exit 0）、それより古い `WATCH STALE` か、ウォッチが死んだ `WATCH DEAD` なら exit 1。1 なら司令塔がウォッチを再起動します。
- あわせて稼働中のレーン数（`LANES RUNNING`）と直近 N 分（`LANES_CHECK_INTERVAL_MIN`、既定 10）の `DONE`（次工程待ち）を出します。次工程待ちと、担当ファイルが重ならない並列作業があれば司令塔が起動を足します。**スクリプト自身は作業レーンを起動しません。**
- 差し替え用の環境変数（テスト用）: `LANES_RUNS_ROOT`、`LANES_WATCH_MONITOR`、`LANES_WATCH_HEARTBEAT`。

**なぜ全自動でつながないか**: DONE → レビュー → PR → マージ → 次レーンの判断は司令塔が status を見てすぐつなぎます。スクリプトで全自動に連鎖させると、止めるべき失敗を素通りさせやすいためです。

## 6. レビュー

### full と delta
| モード | 使う場面 | 比較起点 |
|---|---|---|
| `full` | 初回（と、delta にできないとき） | `--base`。無ければ `origin/$LANES_BASE_BRANCH` |
| `delta` | 2 回目以降（前回 `NEEDS_FIX` の後は原則。前回 `CLEAN` の後は、親の `chk-run.sh` の記録まで含めて再利用の条件が一致するときだけ） | 前回の記録の HEAD（前回の記録が使えなければ `delta` を指定しても `full` に戻す） |
| `auto`（既定。Codex・Claude とも） | いつでも | 下の条件で `full` / `delta` / 省略を自動で選ぶ |

- 差分が認証・DB・決済・メールなどに触れると、テンプレの指示で delta でも full 相当へ格上げします。
- `--base` の形: `run-codex-review.sh`・`run-claude-review.sh` とも commit に解決できるもの（枝名も可）。起動前に commit へ固定し、再利用の条件にも入れます。統合先の枝が無いリポでは `--base` が必須で、無ければ案内を出して `EXIT:2`。

### 同じレビューを繰り返さない（`--mode auto`・`review-dedup.zsh`）
- 状態は `logs/.<series>.review-state`（series = label の末尾 `-r<N>` を外したもの）に、HEAD・判定・条件の指紋・作業ツリーの写し・比較起点・レビュー役・有効な `core.ignoreCase`・本文をまとめて保存します（`NONE` は保存しない）。
- 条件の正本は [docs/roles.md](../docs/roles.md) の「モードの選び方」の表です。
- 前回が `CLEAN`（`EXIT:0`）で、前後とも未保存の変更が無く、再利用の条件（`rvd_context` が比べる項目すべて。有効な `core.ignoreCase` が `true` / `false` と取得できることを含む）が一致するときだけ、同じ HEAD（かつ同じ作業ツリーの指紋）なら省略（`--force` で強制実行）、HEAD が子孫へ進んでいれば前回 HEAD からの delta にします。どれかが変わるか `core.ignoreCase` を取得できなければ full です（キットの更新後や、検証が未導入で `CLEAN` になった後に `LANES_CHECK_CMD` 等の検証を足したときも、同じ HEAD のまま前回の結果を使わずにレビューし直します）。
- 前回が `NEEDS_FIX` でも、2 回目からは前回レビューした HEAD からの delta で見て、前回の未解決の指摘を自動で引き継ぎます（1 回目は全体・2 回目からは差分）。前回の HEAD が今の HEAD の祖先でない・同じ HEAD・比較起点やレビュー役や有効な `core.ignoreCase` の変更（または役・`core.ignoreCase` が不明）・前後どちらかに未保存の変更がある・旧形式の記録・`--mode full` 指定のときは full に戻します。全件の解消を確かめて、コードの囲み・引用・表の外に独立した 1 行の `RESOLVED_PREVIOUS_FINDINGS: YES` を出さない限り原則 `NEEDS_FIX` のままです（コードの囲み・`>` で始まる引用行・`|` で始まる表の行・同じ行の箇条書きや太字や行内コードなどの飾り・閉じていないコードの囲み・同じ宣言の独立した `RESOLVED_PREVIOUS_FINDINGS: NO` の行があるときは解除しない。引き継ぎの指示では行頭からそのまま独立した 1 行に `<宣言の名前>: YES` とだけ書き、例や説明の中で宣言の名前を書かないよう頼んでいます。囲みの外と読まれる形で書式の例を書いた場合の扱いは `.lanes/accepted-limitations.md`）。
  3 回目（round 3）以降で後回しの前提（今回の判定が `CLEAN`〔今回の印付き P2/P3 保存による引き上げを含む〕・今回の P0/P1 が 0 件・必須検証が `COMPLETE`・終了コード 0）を満たすときは、前回の指摘が元から P2/P3 だけの場合に加え、前回に P0/P1 があっても「前回の P0/P1 はすべて解消し、残りは P2/P3 だけ」と独立した 1 行の `RESOLVED_PREVIOUS_BLOCKING: YES`（読む規則は `RESOLVED_PREVIOUS_FINDINGS` と同じ。両方の宣言があるときはそれぞれ別々に確かめ、順序によらず全件の解消を優先します）で宣言すれば、残りの P2/P3 の塊だけを後回し票へ保存して `CLEAN`（`GATE: MERGE_WITH_FOLLOWUP`。証跡に宣言による後回し保存の 1 行を記載）で通します（前回の本文に重大度の印が 1 つも無い場合や止めの印が `1` の記録〔途中の回で今回の本文自体が印の無い `NEEDS_FIX` になって過去の本文と連結された記録や旧記録〕は宣言があっても外さず、後回しにする P2/P3 が 0 件のときも通しません）。
  前回の指摘を次の回へ持ち越して `NEEDS_FIX` にした回は、証跡に `- 前回の指摘を次の回へ持ち越す: <語>（<説明>）`、`.done` の `note` の末尾に `previous=<語>` を出します（語は上から順に最初に当たった固定の 4 語: `not-resolved`＝round 1・2 または宣言はあるが前回に後回しにする P2/P3 が無い / `current-not-clean`＝後回しの前提を満たさない / `previous-blocking`＝前回に P0/P1 があり `RESOLVED_PREVIOUS_BLOCKING: YES` が無い / `previous-unmarked`＝前回に重大度の印が無い、または止めの印が `1` の記録）。
  解消を確かめた行の頭には重大度の印（`[P0]`〜`[P3]`。`[P2-1]`・`[P2・ブロックする]` のような番号や説明の付いた括弧の形も印として数えます）を書かないよう、引き継ぎの指示で頼みます。判定は本文の行頭の印を今回の指摘として数え、P0〜P2 が 1 件でもあれば `NEEDS_FIX` にする（厳しい側に倒す）ためです。
- Codex・Claude・Gemini のレビューランチャ（`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh`）は同じ仕組みです。レビュー役（codex / claude / gemini）も条件に入るので、構成やレビュー役を変えたら前回の結果は使いません。どのランチャも、子の実行中に再利用の記録が書き換えられたら元の中身に戻して不合格（`NEEDS_FIX`・`EXIT:4`）にします。

### 必須検証の使い回し（親の `chk-run.sh` の記録）
レビューのたびに、親が同じ HEAD で回した確認（型検査・lint・単体テスト）をレビュアーがもう一度回さないための仕組みです（`LANES_REVIEW_REUSE_CHECKS`。既定 `1`、`0` で問い合わせない）。
- 出どころは `chk-run.sh` の確認済みの記録（`passed.tsv`）だけです。ランチャが計算した記録で、AI の自己申告は使いません。
- レビューランチャは子を起動する前に `chk-run.sh <worktree> --query` で問い合わせます。一致条件は `skip=same-tree` と同じ（tree・入力の指紋・確認コマンドの指紋）で、緩めません。
  入力の指紋には作業ツリー（無視対象のファイルも含む）、環境変数（外した名前を除く。内部の `bash` と確認コマンドに渡さない `BASH_ENV`・`ENV` は確認の結果に関わらず指紋にも入れないため、値が変わっても使い回す）、および外す名前の集合（値ではなく名前だけ）が入るので、ランチャは scratch や git の通信止めを export する前に、外した後の環境のまま（値を戻さず、`/bin/bash` を起動する前のサブシェルで `BASH_ENV`・`ENV` も外して）問い合わせます（`chk-run.sh` も `_strip-env.zsh` で同じ名前を外し `BASH_ENV`・`ENV` を消すため指紋が合います）。**親は `chk-run.sh` とレビューを同じ環境（同じシェル・同じ除外一覧）から呼び、その間に作業ツリーや除外一覧を変えないでください**（一覧の書き換えはどれも動いていないときに行い、書き換えたら `chk-run.sh` を回し直します。動いている途中の一覧書き換えや `_lanes_` 始まりの内部変数名の限界は `.lanes/accepted-limitations.md`）。変えると使い回さず、今までどおりレビューの中で回させます（`BASH_ENV`・`ENV` がある環境でもそのまま使い回せます。直接 `bash` で `chk-run.sh` を起動した最初の `bash` が外す前に呼び出し元の `BASH_ENV` を読む限界は `.lanes/accepted-limitations.md`）。
  ランチャの記録（`logs/` の直下の `.pid`・`.done`・ログ・証跡・起動ログなどのうち、ランチャが台帳 `logs/.lanes-records` に載せた持ち主のもの。7 章の `chk-run.sh`）は指紋に入りません。`detach-run.sh` が起動ログ（`logs/launch.log`）を先に書いても、前のレーンの記録が残っていても、記録と合います。台帳に無い名前のファイル（確認コマンドが読む `logs/input.json` など）は、記録に似た名前でも入力のままです。
  `detach-run.sh` は呼び出し元の環境変数をそのまま起動するコマンドへ渡すので、`detach-run.sh` を挟んで起動しても「同じ環境」として合います（12 章）。
- 使い回せるとき: 指示書に「必須検証（typecheck / lint / unit）は親が同じ中身で実施済み（chk-run の記録: head・日時・確認コマンドの種類）。回さないこと。確かめたい点は該当テスト 1 本か小さな再現だけ」と入れ、必須検証は済んだものとして判定します（Codex: 成功確認 `COMPLETE` と同じ扱い。Claude: テンプレの「検証 1 に未実施があれば CLEAN を出さない」を適用しない）。レビュアーが自分で回したテストの「失敗」の報告だけは不合格にします。証跡には `- 必須検証: 親の chk-run の記録を使用（head・日時・確認コマンド）` を出します。
- 使い回せないとき（記録が無い・tree が違う・確認コマンドや環境が変わった・未 commit の変更がある・確認コマンドを確実に解決できない書き方など）: 今までとまったく同じ動きです。証跡には `- 必須検証: レビューの中で回すよう指示（親の chk-run の記録は使わない: <理由>）` を出します（指示した事実だけです。回せたかどうかは、証跡の「必須検証の成功確認」の行が示します）。
- 使い回しの有無と使った記録（head・日時・確認コマンドの種類）は再利用の条件に入ります。記録が変わったら（使い回しが無くなった・親が回し直した）同じ HEAD でも前回の結果を使いません。
  ランチャの記録は指紋に入らないので、レビュー自身が `logs/` に書いた後に同じ HEAD で呼び直しても、記録と合います（条件が同じなら前回の結果を使い、レビューし直しません）。
- **何を確かめたことになるかは確認コマンドの中身次第です。** 確認コマンドに単体テストを入れていなければ、単体テストを確かめたことにはなりません。型検査・lint・単体テストをすべて確認コマンド（`.lanes/check.sh` か `LANES_CHECK_CMD`）に入れてください。
- 記録（`passed.tsv`）は作業ツリーの外にあります。Bash を持つレーン（Claude の実装・レビュー）は作業ツリーの外にも書けるので、記録を書き換えることはできてしまいます（`chk-run.sh` 自身の省略と同じ前提です）。最終の担保は CI です。

### round と GATE
`--round N`（または label 末尾の `-r<N>`）を付けると、証跡と `.done` に `GATE:` と指摘数（P0〜P3）を書きます（Codex・Claude のレビューとも）。
| GATE | 条件 |
|---|---|
| `CLEAN` | 指摘なし |
| `FIX` | 修正して再レビュー（検証未実施などの、指摘を伴わない `NEEDS_FIX` もここ） |
| `MERGE_WITH_FOLLOWUP` | 3 回目以降で P0 / P1 が 0 件、P2 / P3 だけ。修正周回をせず PR → CI → マージへ進み、残りは `logs/<series>.followups.md`（後回し票の下書き）から課題として起票して別レーンで直す |
| `STOP_P0P1` | 3 回目以降も P0 / P1 が残る。止めて報告 |
| `ESCALATE` | 周回が `LANES_REVIEW_MAX_ROUNDS`（既定 5）を超えても `CLEAN` にならない（P0 / P1 が残っていても）。修正を続けず、人に「直して続けるか・締めるか」を返す。続けるなら上限を上げる。締めるなら残りを `.lanes/accepted-limitations.md`（受け入れ済みの限界）か後回し票へ。前もって「止まったら締める」と決めておく場合の進め方は [skills/review-loop/SKILL.md](../skills/review-loop/SKILL.md) の「止まる合図のあとの締め方」を参照 |

受け入れ済みの限界: 対象リポに `.lanes/accepted-limitations.md`（symlink は読まない）を置くと、Codex・Claude のどちらのレビューの指示書にも「ここに当てはまる指摘は P0〜P2 にしない（気づいたら P3 で一言）」として必ず入ります。中身はレビューの再利用の条件にも入るので、書き換えたら同じ HEAD でもレビューし直します。仕組み上防げないもの（例: Claude のレビューの子は同じ利用者の権限で Bash を使える）や、想定する脅威の外のものを書きます。

後回し票の保存に失敗したら合格にせず `VERDICT: NONE`・`EXIT:3`・`GATE: FIX` です。修正レーンの指示書には「指摘箇所だけでなく、同じ種類の問題を差分全体から探してまとめて直す」と入れてください。

### VERDICT のきまり
最終行は必ず `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` / `VERDICT: NONE` のどれかです。判定は `_common.sh` の `lanes_parse_review` と `codex-review-output.py` が行います。
- **明示の判定行は「行全体が」`VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` のときだけ採用**します（箇条書きの `- * +`、太字、バッククォートは可。番号付き・見出し・文中の引用・表のセルは不可）。
  **なぜ**: 本文中で「VERDICT: CLEAN と書くべき」などと触れただけで合格扱いになる、偽の CLEAN を通さないため。
- コードフェンス（` ``` ` / `~~~`）・字下げのコード・引用（`>`）・表（`|`）の中は解析しません。
- **未完了を最優先で失敗にする**: 途切れた出力、閉じていないコードフェンス、「レビューを実施できませんでした」などの未実施・中断の文言、Codex の完了イベント（開始 → 本文 → 完了、`turn.failed`・最上位 `error`・構造崩れ・重複開始・完了後イベントなし、終了コード 0）と最終本文の SHA-256 の不一致は、指摘数より優先して `NONE`（完了証明が無い回は末尾が `VERDICT: NEEDS_FIX` でも採用しません）。一方、Codex の `item.completed` で `item.type == "error"` の項目は致命的でない警告（大きな `AGENTS.md` の切り詰め通知など）として扱い、`turn.completed` まで届けば失敗に数えず、警告文そのものは転記せずに証跡へ `Codex の警告 N 件（種類: project-doc-over-limit）` のように件数と種類（`project-doc-over-limit` / `other`）だけを 1 行出します。Codex レビューが `VERDICT: NONE` になったときは、既知の一覧にある固定語の理由（`no-turn-completed`・`turn-failed`・`error-event`・`malformed`・`duplicate-turn`・`event-after-completed`・`rc-nonzero`・`empty-body`・`unicode`・`no-verdict-in-body`・`previous-record-unreadable`・`followups-write-failed` など。イベントの自由文は転記しない）だけを証跡と `.done` の補足（`reason=...`）に出します。
  `project-doc-over-limit` が出たときは、Codex の設定（`project_doc_max_bytes`）で読み込みの上限を上げるか、`AGENTS.md` などの指示のファイルを短くしてください（レビューの判定には影響しません）。
- **Claude・Gemini のレビューは、整形前の元の本文の最後の空でない行が最終判断**です。その判定行（前後の空白を除く）が `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` そのもの（太字・バッククォート・箇条書きの飾りも付けない）でなければ、P0〜P2 の指摘があっても重大度から推定せず `NONE`（3 回目以降の後回し・`MERGE_WITH_FOLLOWUP`・再利用の記録の保存へ進めない）。判定行の後ろに表・引用・補足が続く応答も `NONE` です（表などを除いた後の行では見ない）。
  **なぜ**: 判定を書き忘れた応答が、推定した `NEEDS_FIX` → 3 回目以降の後回しで `CLEAN` に化けないようにするため。Codex のレビューは判定行が必ず最後に来るとは限らない作りなので、完了の証明が最終判断の代わりです（完了していれば指摘から判定を決める）。
- **判定行の後ろには何も書かない約束の、Codex だけの例外**: Codex の CLI は指摘があると、判定行で終わる本文の後ろへ自分で見出しと指摘一覧を付けます。見出しは指摘が 1 件だけなら `Review comment:`、2 件以上なら `Full review comments:` です。次の条件が全部そろうときに限り、判定行が最後の行にあるのと同じに扱って `CLEAN` と認めます（`_common.sh` の `listed`）。
  - 完了の証明があり、本文の SHA-256 が一致している
  - 判定行が本文全体で 1 行だけで、その行がちょうど `VERDICT: CLEAN`（太字などの飾り・`PASS` は不可）
  - その後ろが本文の終わりまで、空行 → 見出し → 「空行 → `- [P3] <題> — <パス>:<開始行>-<終了行>` → 空白ちょうど 2 個の字下げの説明（1 行以上）」の繰り返しだけ
  - 見出しが項目の数と合っている（1 件だけなら `Review comment:`、2 件以上なら `Full review comments:`。合わなければ、一覧が欠けたか別の文章が混ざった疑いとして認めない）
  - 説明の行が普通の文だけ（コードの囲み・引用・表・箇条書き・番号・見出しで始まる行、もっと深い字下げ、空白だけの行は不可）
  - 一覧の中に `VERDICT:`・`CHECKS:`・`RESOLVED_PREVIOUS_`・括弧つきの P0〜P2 が（文の途中にも）無い

  一覧に P0〜P2 の指摘があれば `NEEDS_FIX`、重さを読めない項目や一覧ではない文章など、形が少しでも違えば `NONE` です。`VERDICT: NEEDS_FIX` の後ろに一覧が付く場合、完了の証明を渡さない判定、Claude・Gemini のレビューの扱いは変わりません。
  **なぜ**: 一覧はレビュー役ではなく CLI が付けるもので、そのままでは合格の本文が判定なしになり、同じレビューを回し直すしかないため。解析しない行に重い指摘や別の判定が隠れたまま合格にならないよう、認める形を実物に合わせて狭く決めています。
- P0 / P1 / P2 の指摘が 1 件でもあれば、明示の `CLEAN` 行があっても `NEEDS_FIX`（3 回目以降の `MERGE_WITH_FOLLOWUP` を除く）。
- 重さごとのまとめの見出し（範囲の中に同じ重さの指摘がほかにある見出し）と、「なし」を示す印（`### P1：なし`・`- P1：なし。（前回の 2 件は解消）`・`- [P1] None (fixed in parse())` など、重大度の後ろが `なし`・`該当なし`・`指摘なし`・`None`・`0 件` と高々 1 個の句点・丸括弧注記・対の強調閉じだけの行）は指摘の件数に数えず、後回し票の新しい塊も始めません（直前の後回し票の塊はその行の手前で閉じます）。**なぜ**: 件数が周回を止める判定と `NEEDS_FIX` への上書きを動かすため、これらを数えると重い指摘が減っていないように見えたり、合格の本文が直しの回に倒れたりするためです。
- 明示の判定行も P0〜P2 も無いときは、Codex で完了の証明と「問題が見つからなかった」旨の文が揃うときだけ `CLEAN`。それ以外（P3 だけで判定行なし、`is_error`、result イベント欠落を含む）は `NONE`。
- **`NONE` は必ず非 0**（`EXIT:3`）。`NONE` かつ `EXIT:0` はありません。CLI が非 0 で終わったときは `NONE` にしてその終了コードを返します。
- 検証の報告: typecheck・lint・unit の未実施は不足として `CLEAN` にしません。build だけは「未実施（最終検証で担保）」を正当な報告として受け付けます。両レビューランチャが指示書に足す成功行は `CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP`（`build=PASS` も可。必須検証を使い回すときは求めません）。対象リポジトリにその仕組み自体が無い項目（`package.json` の scripts・設定ファイル・`LANES_CHECK_CMD`・`.lanes/check.sh` のどれにも無い、または指示書に「未導入」）は「該当なし（未導入）」として未実施に数えず、成功行では `NA`（例: `lint=NA`）と書きます。仕組みがあるのに回していないときは従来どおり不足です（「未導入」「仕組みが無い」などの言い換えや、`**lint**` のような太字・行内コードの項目名も同じく突き合わせます）。Claude レビューのテンプレート（`templates/claude-review-full.md`・`claude-review-delta.md`）も同じ扱いです。
  `NA`・「該当なし」はレビュー役の自己申告だけでは通しません。ランチャ（`run-codex-review.sh`・`run-claude-review.sh`）が対象の `package.json` の scripts・`LANES_CHECK_CMD`・`.lanes/check.sh` を見て（`_common.sh` の `lanes_checks_present`）、scripts にある項目の `NA`、または `LANES_CHECK_CMD` か `.lanes/check.sh` があるのに 3 項目すべて `NA` なら `NEEDS_FIX` にします。見た項目は証跡に残ります。

### レビューは読み取り専用
- Claude のレビュー・QA: `--tools` で内蔵ツールを `CLAUDE_REVIEW_TOOLS`（既定 Bash / Read / Glob / Grep。編集系・サブエージェントを入れると起動しない）に絞り、`--disallowedTools` の固定の一覧（`_common.sh` の `LANES_CLAUDE_REVIEW_DENY_BASE`。設定では外せず、`CLAUDE_REVIEW_DENY` は足すだけ）で編集系ツール・サブエージェント・Bash 経由の履歴操作・別 CLI の起動・作業ツリーの外に副作用を出すコマンド（`gh pr merge/close/create/edit`、`gh api`、`vercel`、`supabase db push/reset`、`git tag/config/remote/update-ref`、`publish` など）を明示的に拒否します（拒否は許可より優先）。読み取りのコマンドは通ります。ただし、この禁止一覧（`gh` / `vercel` / `supabase` などの副作用）は「コマンド先頭一致」なので、`command gh ...` や絶対パス（`/opt/homebrew/bin/gh ...` など）の書き方では抜けられます。
- Bash の先頭一致では防げない操作のうち、作業ツリーの変更（commit・ファイルの書き換えなど）は前後の内容・権限・履歴・索引の写しを比べて検出し、変わっていれば `VERDICT: NEEDS_FIX`・`EXIT:4` にします。Claude のレビューも子の終了直後・git を 1 回も呼ぶ前に、現在の `.git`・`commondir`・シンボリックリンクを git なしでたどった参照先と起動前に確定した場所を照合したうえで git の制御ファイル（`_common.sh` の `lanes_git_ctl_fingerprint`）を比べ、シンボリックリンク先の切り替えや共通の `config` が `core.abbrev` の非数値など git の読めない値に変えられていても git のエラー文（設定値を含む）やパスを出さずに `EXIT:4` で止めて固定名だけを出し、原本 `.json` の最後の応答本文があれば各行の頭へ `    > ` を付けて `.log` に残します（Gemini レビューと共通の `lanes_quote_last_response`）。さらに Claude のレビューと QA は、git の管理フォルダ側（`gitdir` と共通管理フォルダの参照先パス〔出力区切りの改行 1 個だけを除き、パス末尾の改行も比較に残す〕・共通の `config`・`config.worktree`・hooks・`info/attributes`・タグ・stash）も前後で比べます（`review-dedup.zsh` の `rvd_git_guard`）。Claude（および Codex・Gemini）のレビューでこの `rvd_git_guard` が変化を検出したときも、`.done` の `note` と標準エラーに変わった項目の固定名（`gitdir`・`commondir`・`共通の config`・`config.worktree`・`hooks/…`・`info/attributes`・`refs/tags`・`stash` のどれか。パス・値・キー・節名・タグ名は出さない。比較には純 ASCII の識別子だけを流して表示時に UTF-8 名へ変え、後段の証跡出力や delta の引き継ぎも UTF-8 バイト列で扱うため、非 UTF-8 の `LC_ALL` 環境でも `full`・`delta` とも完走する）を出します。共通の `config` だけは、並行する別 worktree の `git worktree add -b`・`git push -u`・枝削除で誤停止しないよう、無害な `[branch "<名前>"]` 節（見出しがその形だけの単一行で先頭 BOM 無し・節名にタブ等の制御文字を含まない・古い `[branch.<名前>]` やドットと引用の組み合わせでない・中のキーが `remote` と `merge` だけ・`remote` の値が同じ `config` に `[remote "<その名前>"]` がある `/` と `:` を含まない名前・`merge` の値が `refs/heads/` で始まる形。名前なしの `[branch]` 節や引用符内タブ等を含む非 `branch` 節はそのまま比べつつ他の名前付き節の判定には影響させず、継続行・行末コメント・変則見出しを含む同名節の重複など迷う形は両方とも除かない）を git を呼ばずに Python の共通処理（`_common.sh` の `LANES_GIT_COMMON_CONFIG_PY`）で除いた残りを比べ、ほかの節・コメント・名前なしの `[branch]` 節・除かなかった branch 節は 1 文字でも変われば止めます。無視対象のファイル（`.env.local` など）も中身まで比べます。依存・ビルド・テストの出力（`node_modules` `dist` `build` `out` `__pycache__` など）と `logs/` は比べません。この比較はリモートを見ないので、push は検出ではなく**止めて**防ぎます: レビュー・QA の子プロセスには `GIT_ALLOW_PROTOCOL`（git が使ってよい通信方式の一覧）に実在しない名前だけを渡し、`git -C . push`・パスを直接書いた push・`-c protocol.allow=always` 付きの push も含めて git の通信（push・fetch）をすべて失敗させます。レビューは fetch をしない約束なので困りません。ただし、子が環境変数そのものを外す操作までは防げず、`gh` や `vercel` などの外部 CLI にも `GIT_ALLOW_PROTOCOL` は効きません。本番の鍵・本番 DB・本番デプロイがある環境では使わないでください。
- Codex のレビュー: `-c sandbox_mode="read-only"` で読み取り専用を強制します（`CODEX_REVIEW_SANDBOX`。`read-only` か `workspace-write` だけ。利用者の `~/.codex/config.toml` が `danger-full-access` でも上書きします）。作業ツリーの変更と git の管理フォルダ側（`rvd_git_guard`）は Claude と同じ前後の比較で不合格にします。加えて、`workspace-write` の子は worktree の `.git` ファイルを書けるため、`run-codex.sh`・`run-gemini-review.sh` と同じく git の制御ファイルと参照先（`.git`・`commondir`・`gitdir`・`config`・`config.worktree`・hooks、シンボリックリンク先を含む）の指紋（`_common.sh` の `lanes_git_ctl_fingerprint`。共通の `config` は `rvd_git_guard` と同じ部品で上の無害な `[branch "<名前>"]` 節だけを除いて比較）を子の直後・git を呼ぶ前に比べ、違えば git を 1 回も呼ばずに `EXIT:4` で止め、`.done` の `note` と標準エラーに変わったものの名前（`.git`・`commondir`・`gitdir`・`gitdir の config`・`config.worktree`・`共通の config`・`hooks/…` のどれか。パス・中身・値・キーや節の名前は出さない。指紋一覧は標準入力で渡すため hooks のファイルが多くても名前を出せる）を出します（sandbox の種類によらず比べます。`run-claude-review.sh`・`run-gemini-review.sh` がこの見張りで止まったときは、原本 `.json` の最後の応答本文があれば閉じていないコード囲みや判定行と紛れないよう各行の頭に `    > ` を付けて `.log` にも残します）。再利用の記録（`logs/.<系列>.review-state`。今の系列だけでなく全部の系列）が子の実行中に増えた・変わった・消えたら、子の前の状態に戻して不合格にします。戻しきれなかったとき（消せない物を置かれた・`logs/` を書けなくされた）と、「使い回し禁止」の印が子の実行中に消されたときは、印を `logs/.review-reuse-blocked` と、`logs/` の外の `${XDG_STATE_HOME:-~/.local/state}/lanewright/reuse-blocked/<logs/ の実パスの指紋>` の両方に置きます。どちらか一方でもあれば、どの系列のレビューも前回の記録を使わず毎回 full で回します。印は `logs/.*.review-state` の中身を確かめてから、両方とも手で消してください（ランチャが場所を表示します）。限界: Claude のレビューの子は同じ利用者の権限で Bash を使えるので、`logs/` の外の印も消せます。ランチャは前後の比較で気づいて不合格にしますが、完全な閉じ込めではありません（Codex のレビューは読み取り専用で外へ書けません）。
- `logs/` の差し替え: 起動時に `logs/` が symlink なら起動しません。子（エージェント・確認コマンド）が実行中に `logs/` を symlink や別のフォルダに差し替えたら、ランチャはそこへ `.done`・証跡を書かずに exit 5 で止めます（起動時に覚えたフォルダの識別子と比べます）。`logs/` の中のファイル 1 つずつを外向きの symlink・ハードリンク・特殊ファイルにされた場合も同じく止めます（起動時に残っていれば起動しません。中身を確かめてから消してください）。Codex レビューの本文と完了の証明は、子の起動前に開いたフォルダの中で一時ファイルに書いてから名前を置き換えます。Codex 実装の最終メッセージ（`-o`）は、子の書ける場所の外（`${XDG_STATE_HOME:-~/.local/state}/lanewright/out/`）に書かせ、子の後に `logs/` へ写します（強制終了したときはそこに小さなフォルダが残ることがあります。中身は最終メッセージだけで、消して構いません）。
- 読み取り専用の閉じ込めの中（Codex の `read-only`・Gemini の端末サンドボックス）からは、手元の DB にもつながりません（codex-cli 0.172.0・agy 1.5.20 で確かめました）。
  どちらにも「手元の決まった番号だけを通す」指定が無く、Codex で通信を開ける設定（`network`）は番号を 1 つに絞れず、手元の全部の番号が開くので、ランチャは使いません。
  DB を使うテストは、親の `chk-run.sh`（閉じ込めの外で回ります）の確認コマンドに入れ、レビューはその記録を使い回します（上の「必須検証の使い回し」）。Claude のレビューには、ランチャは OS の閉じ込めを付けないので、手元の DB に届きます。
- Codex のレビューには、テンプレ（`templates/claude-review-{full,delta}.md` の役名を置き換えたもの）と `templates/codex-review-focus.md`（重い順に全件列挙・同じ種類は全箇所）を `developer_instructions` として渡します。

## 7. ビルドの分担

- **build は、統合先へ入れる直前の最終 head で `chk-run.sh` と CI に 1 回だけ任せます。** レビューの途中の head や修正レーン（Gemini 本体を含む）では build を回さず、typecheck・lint・関係するテストだけにします。Gemini レーンでは必須の `--verify` が全体テストと build を担います。
  **なぜ**: 同じ確認を何度も回すと時間ばかりかかり、結果も変わらないため。

### `chk-run.sh <worktree> <port> <outdir> [--merge <ref>] [--force]`
- 回す確認コマンドは **1 本だけ**で、次の順に決めます。どちらも無ければ何も回さず、用意のしかたを出して exit 2 です。
  1. 対象リポの `.lanes/check.sh`（優先。シンボリックリンクなら使わない。worktree を作業場所にして `bash` で実行）
  2. 設定キー `LANES_CHECK_CMD`（例 `pnpm lint && pnpm typecheck && pnpm build`。`bash -c` で実行）
- `origin` があれば最初に `git fetch origin` します（失敗すると `fetch=FAIL` で exit 1）。`--merge <ref>` を付けると `<ref>` を取り込んでから確かめます（失敗すると `merge=FAIL` で exit 1）。取り込みで `.lanes/check.sh` が増減したら選び直します。
- 確認コマンドには環境変数 `LANES_CHECK_PORT`（`<port>`）と `LANES_CHECK_OUTDIR`（`<outdir>`）を渡します。標準出力・標準エラーは `<outdir>/check.log` に残ります。`chk-run.sh` の確認コマンドには、レーンと同じ名前（固定の 15 個と `LANES_STRIP_ENV_FILE` の一覧の名前）の値、および `BASH_ENV`・`ENV` は渡りません（確認の中で要るなら、確認の外で回してください）。確認コマンド自体は外した後の `PATH` で見つかる `bash` で実行し、呼び出し元の `LANES_DIR` は確認コマンドの環境にそのまま残ります。
- 出力（`<outdir>` の `fetch.log`・`merge.log`・`check.log`・`check-state.json`）に、普通のファイルでない物（FIFO（名前付きパイプ）・フォルダなど）かハードリンクが前からあれば、何も回さずに exit 2 で止まり、名前を出します。確認済みの記録（`passed.tsv`）が普通のファイルでないときも同じです。出力は待たずに開いて普通のファイルかを確かめてから書くので、確かめた後に FIFO へ差し替えられても止まらず、書かずに失敗で終わります（`fetch=FAIL`・`merge=FAIL`・`check=2` などで exit 1）。
- **Preview サーバー（画面確認用のサーバー）の起動とポートの確認は `chk-run.sh` ではしません。** 画面の確認が要るなら `.lanes/check.sh` の中で `LANES_CHECK_PORT` を使って立ててください。確認コマンドは共通の監督役（`_common.sh` の `LANES_PROCESS_GUARD`）の下で起動するので、裏で立てたサーバーなどの孫プロセスも、開始時刻を照合して終了時に回収します（回収を確かめられないと非 0）。
- 出力の行:
  | 行 | 意味 |
  |---|---|
  | `head=<短い SHA>` | 確かめた HEAD |
  | `check=<rc>（.lanes/check.sh）` / `check=<rc>（LANES_CHECK_CMD）` | 確認コマンドの終了コードと出どころ。非 0 なら次の行に `ログ: <outdir>/check.log` |
  | `skip=same-tree ...` と `check=0 SKIP(same-tree)` | 前に同じ入力で通っていたので何も回さなかった |
  | `recorded=tree <短い tree>（full）` | 通ったので記録した |
  | `record=no reason=<理由>（説明）` | 通ったが記録しなかった（次に同じ中身で呼んでも省かず、レビューの問い合わせは `no-record` になる）。理由は `uncommitted`（未 commit の変更・未追跡のファイル・変更検知を省く設定）か `unresolvable`（確認コマンドや依存を確実に照合できない）。説明に、原因になったファイルや書き方（例: `確認コマンド（.lanes/check.sh）の「exec」`）が出る。確認コマンドが失敗したときは出さない |
- 同じ git tree かつ同じ入力の指紋（`input_fp`。スクリプト自身・実行環境・確認コマンドの出どころ・確認コマンドの文字列（`.lanes/check.sh` なら中身）と、各コマンドの先頭の実行ファイル（PATH で解決した先とその `#!` の解釈系）の中身・ポート・使うバイナリ・`node_modules` などの追跡外の入力・追跡ファイルの中身から作る）で通っていれば何も回しません（`--force` で強制）。差分があれば部分的に省かず全部回します。
- 未保存の変更があるとき、変更検知を省く設定（`assume-unchanged` / `skip-worktree`）があるとき、作業ツリーの外を指すシンボリックリンク（共有依存など）か行き先の無いリンクがあるとき（作業ツリーの中を指すリンク（npm の `node_modules/.bin/*` など）はリンク先の中身を指紋に入れて続けます）、または確認コマンドの実体の同一性を確かめられないときは、結果を再利用も記録もしません。確認コマンドに**確実に解決できない書き方が 1 つでもあれば、回すが記録しません**（再利用しない）。対象は、変数・`~`・ワイルドカードで組み立てた名前、見つからない名前、`PATH` の付け替え（`PATH=/別:$PATH tool` の前置・`export PATH=…`）、`cd` などの作業場所の移動、引数のコマンドを起動する包み（`exec`・`env`・`command`・`xargs`・`nohup` など）、関数・alias の定義、`source` / `.`、`eval`、サブシェル `( )`、パイプ `|`、コマンド置換 `$( )` / `` ` ` ``、ヒアドキュメント `<<`、`bash -c` などです。指紋に入れるのは、先頭が素のコマンド名か相対・絶対パスで、前置の代入が `PATH` 以外の単純な形だけです。`.lanes/check.sh` の `#!` やコメントの行は行単位で読み飛ばし、後ろの行のコマンドも見ます。
- **ランチャの記録は入力に数えません。** レーンを起動・終了するたびに増えるので、数えると「`chk-run.sh` の直後にレビューを起動する」だけで記録が使えなくなります（`detach-run.sh` が起動ログを先に書くため）。
  **名前が記録に似ているだけでは外しません。** 外すのは、ランチャが書く前に台帳（`logs/.lanes-records`）へ載せた持ち主の、決まった名前のファイルだけです。対象は、作業ツリー直下の `logs/` の直下にある、git が無視している普通のファイル（シンボリックリンク・ハードリンクでないもの）のうち、次のものです。
  - 台帳に `label:<label>` がある label の `<label>.pid` / `.done` / `.lock` / `.log` / `.stderr.log` / `.json` / `.prompt.md` / `.dry-run.prompt.md` / `.evidence.md` / `.last.md` / `.completion.json` / `.try1.json` / `.try1.stderr.log` / `.verify.log` / `.meta.txt`（名前の組は `chk-run.sh` の `LANE_LABEL_SUFFIXES`）
  - 台帳に `file:<名前>` がある名前そのもの（`detach-run.sh` の起動ログ、`.<系列>.review-state`、`<系列>.followups.md`、`.review-reuse-blocked`、`qa-case.md`、`qa-deps-<名前>.log`）
  - 上の名前の回転した前回分（`<名前>.prev-<日時>.<拡張子>`）と、置き換え用の一時ファイル
  - 台帳そのもの
- 台帳（`logs/.lanes-records`）に載せるのは、各ランチャ（`_common.sh` の `lanes_records_claim`。起動時・dry-run・起動前の誤りの記録）、`prepare-screen-qa.sh`、`after-develop-merge.sh`、`detach-run.sh`（起動ログが worktree の `logs/` の直下にあるときだけ）です。行は足すだけで、同じ行は足しません。台帳が symlink・ハードリンク・FIFO（名前付きパイプ）など、普通のファイルでないときは、ランチャは書かず、`chk-run.sh` も使いません（何も外さない）。どちらも待たずに開いてから種別を確かめるので、台帳が FIFO でも止まりません。
- 台帳に無い名前のファイル（例 `logs/input.json`・`logs/input.txt`）、`logs/` の中のフォルダ、リンク、追跡しているファイル、下の階層の `logs/`（例 `src/logs/`）は入力です。確認コマンドが `logs/input.json` を読む構成で中身を変えれば、記録と合わなくなり回し直します。**確認コマンドが読む設定やデータを、起動した label の記録と同じ名前（`logs/<起動した label>.json` など）で置かないでください**（変えても気づけません）。
- 台帳の仕組みより前の版のランチャが書いた記録は台帳に無いので、入力として数えます（同じ label を起動し直すと台帳に載ります）。
- 限界: 台帳は `logs/` の中にあるので、worktree に書ける者（レーンの子・確認コマンド）が行を足せば、外す範囲を広げられます。入力の指紋は「うっかり古い成功を使い回す」のを防ぐ仕組みで、worktree に書ける者の意図的な細工までは防ぎません（確認コマンド自体を書き換えられるのと同じ前提です）。気になるときは `logs/.lanes-records` に起動した覚えの無い label・名前が無いかを見るか、`chk-run.sh --force` で回し直してください。
- 生成物は確認コマンド自身が作り直すので、検証の前後の照合からは外し、使い回すときは今の出力が記録のときと同じであることを求めます。生成物として扱うのは、git が無視している次のものです。定義は `_common.sh` の `LANES_GENERATED_DIRS` / `LANES_GENERATED_SUFFIXES` / `LANES_GENERATED_FILES` の 1 か所で、`cleanup-after-merge.sh` も同じものを使います。
  - 作業ツリー直下の `dist/` `build/` `out/` `.next/` `.turbo/` `coverage/` `test-results/` `playwright-report/` `.cloudflare/` `.vinext/` の中
  - 作業ツリー直下の `node_modules/` の中の、道具が自分のキャッシュを書くフォルダ `node_modules/.vitest-cache/` `node_modules/.mf/` `node_modules/.vite/` `node_modules/.cache/` の中（`node_modules/` のほかの中身、たとえばパッケージの中身・`package.json`・`.package-lock.json` は入力のまま）
  - キットの設定ファイル（`LANES_CONF`）の `LANES_GENERATED_EXTRA_DIRS` で足したパッケージ配下のフォルダ（例 `packages/*/dist`・`apps/*/node_modules/.vite`）の中。作業ツリー直下からの相対パスをスペースか改行で区切って並べ、`*` は空でない 1 段の名前だけに使える（`**`・`pkg-*` などの部分一致・絶対パス・`.` / `..`・`.git` / `logs`・`*` だけの指定・配列は設定の誤りとして、`chk-run.sh`（`--query` も）と `cleanup-after-merge.sh` が exit 2 で止まる。`lanes-doctor.sh` も NG として理由を出すので、入口（`run-impl.sh` / `run-review.sh`）の起動前点検でも止まる（今回の `.done` に残る）。直接呼んだランチャ・`lanes-status.sh` などは止まらない）
  - 作業ツリー直下の `next-env.d.ts`（名前そのものの一致。下の階層の `apps/web/next-env.d.ts` などは入力のまま）
  - どの深さでも `*.tsbuildinfo`
- `LANES_GENERATED_EXTRA_DIRS` はレーンの外で人が決める設定ファイル（`LANES_CONF`）からだけ読みます。作業ツリーの中のファイルや同じ名前の環境変数からは読まず、子プロセスにも渡しません（レーンの中から指紋の対象外を広げさせないため）。足した値は `chk-run.sh` の入力の指紋に入るので、設定を変えたら前の記録は使い回しません。
- 上の場所にあっても、git が追跡しているファイルと、git が無視していない未追跡のファイルは入力です（変われば記録せず、未追跡は未 commit の変更として扱います）。`LANES_GENERATED_EXTRA_DIRS` に足していないパッケージ配下（既定では `apps/web/node_modules/.vite/`・`apps/web/.cloudflare/` なども外）とサブモジュールの中も入力のままです。
  たとえば Cloudflare Workers + vinext の構成で、確認コマンドが型の生成（`.cloudflare/types/`・`next-env.d.ts`・`node_modules/.mf/`）・テスト（`node_modules/.vitest-cache/`）・ビルド（`.cloudflare/output/`・`.vinext/`）でこれらを書き直しても、git が無視していれば記録します。
- 生成物の中のリンク（ビルドが出力の中に依存へのリンクを作る構成。例: `.next/node_modules/<名前>` → `../../node_modules/<名前>`）は、入力のリンクと同じ基準で扱います。作業ツリーの中を指すなら、向き先と行き先の中身を生成物の指紋に入れて記録します（向き先か行き先の中身が変われば使い回しません）。作業ツリーの外（か `.git` の中）を指すリンク・行き先の無いリンク・行き先が普通のファイルでもフォルダでもないリンク（名前付きパイプなど）があるときは、中身を追い切れないので記録しません（`record=no reason=unresolvable（…リンク: <パス>）` にどのリンクかが出ます）。
- 指紋のためにファイルの中身を読むとき（入力のファイル・追跡ファイル・リンクの行き先・生成物・確認コマンドの実行ファイルとその `#!`・`.lanes/check.sh`）は、待たずに開いてから、開いたものが普通のファイルかを確かめます。普通のファイルかを確かめた直後に FIFO（名前付きパイプ）へ差し替えられても、確認コマンドが名前で呼ぶ実行ファイルが FIFO でも、書き手を待って止まりません。普通のファイルでなければ中身を証明できないので記録しません（`record=no reason=unresolvable（…）` の説明に `読めないファイル: <パス>`・`生成物を読めない`・`.lanes/check.sh を読めない` のどれかが出ます。問い合わせは `reuse=no reason=unresolvable`）。
- 検証の前後で HEAD・tree・作業ツリー・`input_fp` を照合し、変化が無く通ったときだけ記録します。記録先は `CHK_CACHE`（既定 `$LANES_RUNS_ROOT/_chk-cache/passed.tsv`）。1 行は `tree・head・full・日時・worktree・input_fp・port・outdir` のタブ区切りです（port と outdir は同じ条件で照合し直すために残します）。
- 終了コード: 0 = 通った・省略した / 1 = 確認コマンドの失敗・fetch / merge の失敗・検証中の入力の変化・確かめた後に出力が普通のファイルでなくなった / 2 = 使い方の誤り・確認コマンドが未設定・`LANES_STRIP_ENV_FILE` の設定誤りや読取失敗や外す対象の `readonly` 変数・除外集合の計算失敗・内部入口での未除外検出・出力先か記録に普通のファイルでない物がある。

### `chk-run.sh <worktree> --query`（回さずに、使い回せるかだけ答える）
- 確認コマンドを一切実行せず、記録・出力先・記録のフォルダを作らず、fetch もしません。`--merge` / `--force` とは組み合わせられません（exit 2）。
- 一致条件は `skip=same-tree` と同じです（tree・入力の指紋・確認コマンドの指紋）。同じ tree の記録ごとに、その記録の port と outdir で指紋を計算し直して照合します（port・outdir の無い旧形式の記録は使いません）。
- 使い回せる: 1 行目 `reuse=yes`、続けて `head=<記録の head 12 桁>` / `recorded=<記録の日時>` / `check=<.lanes/check.sh か LANES_CHECK_CMD>` を出して exit 0。
- 使えない: `reuse=no reason=<理由>` を出して exit 1。理由は `no-check`（確認コマンドが未設定）/ `no-record`（同じ tree の記録が無い。`chk-run.sh` をまだ通していないか、通ったが記録できなかった。後者は `chk-run.sh` が `record=no reason=…` の行に理由を出している）/ `cache-link`（記録がリンク）/ `uncommitted`（未 commit の変更・変更検知を省く設定）/ `unresolvable`（確認コマンドや依存を確実に解決できない）/ `input-changed`（確認コマンド・環境変数・外す名前の集合・依存・ランチャの記録でない無視対象のファイルなどが記録と違う）/ `state-error`（作業ツリーの状態を読めない・`LANES_STRIP_ENV_FILE` の設定誤りや読取失敗・外す対象の `readonly` 変数・除外集合の計算失敗・内部入口での未除外検出）。
- 使い方の誤り（worktree が無い・git の作業ツリーでない・余計な引数）は exit 2。
- 入力の指紋には環境変数（外した名前を除く。内部の `bash` と確認コマンドに渡さない `BASH_ENV`・`ENV` は確認の結果に関わらず指紋にも入れないため、値が変わっても使い回す）と外す名前の集合（値ではなく名前だけ）が入るので、`chk-run.sh` を回したのと同じ環境・同じ除外一覧から呼びます。レビューの入口・ランチャだけが持つ制御の値（`LANES_ENTRY_PREFLIGHT`・`LANES_REVIEW_REUSE_CHECKS`・`LANES_REVIEW_REQUIRE_CHECKS`）は指紋に入れません。
- 回すときも照合も毎回公開入口の `_strip-env.zsh` でレーンと同じ名前を外した後に `BASH_ENV`・`ENV` を消して内部の入口へ移り、内部の入口でも自分の置き場所の `_strip-env.zsh` を読んで除外済みかを確かめます（外す前とキット内部の処理はシェル組み込みと固定の `/bin/zsh -f`・`/bin/bash` を使い、利用者の確認コマンド自体は外した後の `PATH` で見つかる `bash` で実行します）。

## 8. 全レーンで MCP を使わない

レーンから本番の決済・DB などへ届く経路を断つため、すべてのランチャで MCP を遮断します。
- **Claude**（`run-claude.sh` / `run-claude-review.sh` / `run-qa.sh`）: `--strict-mcp-config` でユーザー設定の MCP を読み込まない。
- **Codex**（`run-codex-review.sh` / `run-codex.sh`）: `_common.sh` の `lanes_codex_no_mcp_args "$wt"` が実行場所の設定も含めてサーバーを列挙し、`-c features.apps=false` と全サーバーの `enabled=false` を `LANES_CODEX_NO_MCP_ARGS` 配列に入れ、`codex mcp list --json` で有効 0 件を確かめます。確かめられなければ起動しません。
- **Gemini**（`run-gemini.sh` / `run-gemini-review.sh`）: macOS の `sandbox-exec` と `agy` の `--sandbox` / `--settings` を起動前に確かめ、`mcp(*)` の呼び出し拒否（および秘密を画面に出す形の拒否 `lanes/_common.sh` の `LANES_GEMINI_SECRET_DENY`）を強制します（設定の読み込みそのものを隔離するのではなく、呼び出しを拒否する仕組みです）。

## 9. マージ後の後片付け

統合先の枝は `LANES_BASE_BRANCH`（既定 `develop`）です。マージ済みかどうかは `origin/$LANES_BASE_BRANCH` を基準に判定します。

### PR とマージの進め方（CI 待ちのレーンは作らない）
- 必須チェックで保護された統合先なら `gh pr merge <PR> --auto --merge --delete-branch` で CI 緑のときに GitHub にマージさせ、Mac で待ちません。次の status のついでに `gh pr view <PR> --json state,mergedAt` を見て、マージ済みなら後片付けへ。
- **必須チェックが無いリポで `--auto` は使わない**でください。CI を待たずに即マージされます。その場合は `gh pr checks <PR> --watch --fail-fast` を 1 回待ち、緑なら `gh pr merge <PR> --merge --delete-branch`、赤なら止めます。
- `.github/` を触った PR だけ、初回の run を `gh run watch <run-id> --exit-status` で 1 回確認します。
- 本番へのリリースは人の判断で行い、auto-merge しません。

### `cleanup-after-merge.sh <worktree> [--apply] [--merged-commit <40桁SHA>]`
1. HEAD が `origin/$LANES_BASE_BRANCH` に含まれる（マージ済み）ことを確かめる。含まれなければ何もしない（`EXIT:5`）。**引数なしでは squash / rebase でマージした枝は祖先にならないので「未マージ」扱い**（安全側）。squash / rebase マージの後片付けでは `--merged-commit <40桁SHA>` でマージ結果の commit（GitHub の PR なら `gh pr view <PR> --json mergeCommit --jq .mergeCommit.oid`。rebase マージでは積み直された最後の commit）を渡します。渡された commit が `origin/$LANES_BASE_BRANCH` の祖先であり、取り込み前の親に作業枝の先頭を取り込んだ木と一致する（`git merge-tree --write-tree` で照合。複数 commit の rebase マージでは積み直し前の親から各段の木も照合）ときだけ先へ進み、満たさなければ何も消さず退避もせず `EXIT:5` で止まり、止まった理由と片付け方を出します（下の「`--merged-commit` で照合できないとき」）。40 桁の 16 進でない値や実在する commit でない値（存在しない SHA・注釈付きタグ・tree・blob）は、HEAD が祖先でも使い方の誤りとして `EXIT:2` です。HEAD が祖先なら（通常のマージ・fast-forward）、実在する commit なら何を渡しても今までどおりマージ済みです（競合を手で解いたマージ commit を渡しても止まりません）。判定は `_common.sh` の `lanes_merged_into` の 1 か所で、`after-develop-merge.sh` も同じものを使います
2. 追跡ファイルの未 commit 変更（staged を含む）があれば `uncommitted.patch` を退避先に保存して停止（`EXIT:4`）
3. 残骸（`run-*.sh` / `prompts/` / `logs/` / `*.log` / レビュー出力など。ignore 済みも含む）を `$LANES_ARCHIVE_ROOT/<repo>/<日付>-<枝>/` へ退避（消さない・GitHub にも上げない）。
   ignore 済みの生成物（確認コマンドのビルドが残した、作業ツリー直下の `dist/` `build/` `out/` `.cloudflare/` の中、`next-env.d.ts`、`LANES_CONF` の `LANES_GENERATED_EXTRA_DIRS` で足した `packages/*/dist` など）も、残骸と同じく退避してから続けます（ビルドの出力が千件を超えても止まりません）。生成物の定義は `chk-run.sh` と同じ（`_common.sh` の `LANES_GENERATED_DIRS` / `LANES_GENERATED_SUFFIXES` / `LANES_GENERATED_FILES`。7 章）。依存とキャッシュ（下の表の「削除してよいもの」。`.vinext/` と、直下およびパッケージ配下の `node_modules/.vite/` などの `node_modules/` の中の道具のキャッシュもここ）は退避せず worktree ごと消します
4. worktree を削除 → ローカル枝を削除 → リモート枝は先端も統合済み（統合先の祖先か、`--merged-commit` 指定時はその commit での木の照合を満たす。ローカルと同じ判定）のときだけ削除。`main` / `master` / 統合先の枝は永久枝として、ローカルもリモートも絶対に消さない
5. そのレーンの scratch を削除（中の一時 PostgreSQL は実体を照合して `pg_ctl stop`）
6. `LANES_DOWNLOADS_SCAN=1` のときだけ、`~/Downloads` に直近 3 日で置き忘れたレビュー出力らしいもの（`*review*` / `*.diff` / `*.patch` / `*.prompt.md` / `*.log` など）を報告だけする（消さない。既定 `0` では見ない）

本体 checkout を渡した場合は退避と残骸削除だけ行い、worktree と枝は消しません（本体 checkout の生成物は退避も削除もせず、そのまま残します）。

止まる条件（安全側）:
| 終了コード | 条件 |
|---|---|
| 4 | 追跡ファイルの未 commit 変更、または退避対象（残骸と、ignore 済みの生成物 `dist/` `build/` `out/` `.cloudflare/` `next-env.d.ts` および `LANES_GENERATED_EXTRA_DIRS` の追加分など）・削除してよいもの（依存とキャッシュ: `node_modules/` `.next/` `.vinext/` `.turbo/` `.cache/` `coverage/` `test-results/` `playwright-report/` `*.tsbuildinfo`）・`.env*` 以外の未追跡・除外ファイル（手書きのメモなど）がある。git が無視していない `dist/` `.cloudflare/` などの未追跡ファイル、`LANES_GENERATED_EXTRA_DIRS` に足していないパッケージ配下の `dist/` `.cloudflare/`、下の階層の `next-env.d.ts`（例 `apps/web/dist/`・`apps/web/next-env.d.ts`）もここで止まる |
| 5 | 未マージ（`--merged-commit` を渡したときは、その commit が `origin/$LANES_BASE_BRANCH` の祖先でないか、作業枝を取り込んだ木と一致しないとき、git が 2.38 より古いとき、照合できない形のときもここ。上の「`--merged-commit` で照合できないとき」） |
| 6 | linked worktree の `.env*` が本体 checkout と一致しない（worktree を消すと一緒に消えるため。一致していれば worktree ごと消えてよい） |
| 7 | 実行中・同一性不明のレーンがある（生存情報は `$LANES_SCRATCH_ROOT/.cleanup-guards/` に保全）、一時 PostgreSQL を照合・停止できない、枝の先端が確認後に変わった |
| 8 | worktree が既に無く（`gh pr merge --delete-branch` が消した等）、残った scratch の現世代が止まっていると証明できないので消さずに保全した。ほかの後片付けは完了。手で消す手順（RUNNING / STALLED でないことの確認 → `postmaster.pid` があれば `pg_ctl -D <フォルダ> stop -m fast` → `rm -rf`）を出す |

`--merged-commit` で照合できないとき（`EXIT:5`。何も消さない）:
- squash / rebase マージの照合（`git merge-tree --write-tree`）には **git 2.38 以上**が要ります。それより古い git では「git 2.38 以上が要る」と出して止まります（`git --version` で確かめ、git を上げてから実行し直す）。通常のマージ・fast-forward（HEAD が祖先）は照合を使わないので、古い git でも今までどおり片付きます。
- 次の形は、渡した commit が正しくても、この照合で確かめられずに止まることがあります（間違った commit を渡したときと見分けが付かないので、止まったときに形を並べて案内します。止まったら、この形かどうかを見ます）:
  - rebase マージで、作業枝に merge commit が入っている（統合先を作業枝へマージして取り込んだ枝など）
  - rebase マージで、作業枝の commit が 101 個以上
  - 作業枝の差分が打ち消し合って 0 になる（足して消したなど。マージ結果の commit が中身を変えない）。この形は必ず止まります
- これらは手で片付けます: 1. 作業枝の変更が統合先に入っていることを PR の画面や `git log` / `git diff` で確かめる 2. 残したい記録（`logs/` など）を手で退避する 3. `git worktree remove <worktree>` → `git branch -D <枝>` → `git push origin --delete <枝>` 4. その作業ツリーの scratch（`$LANES_SCRATCH_ROOT/<repo>/` の下の、`.lane` の `worktree=` がその作業ツリーを指すもの。実装・レビューの回ごとに 1 つずつあり、名前に `-2` などが付くこともある）を、レーンが止まっていることを確かめてから消す。一時 PostgreSQL のデータ領域（`postmaster.pid` があるフォルダ）があれば、消す前に `pg_ctl -D <フォルダ> stop -m fast` で止める。

- 一時 PostgreSQL はデータ領域・開始時刻・UID・実行主体・`cwd` がすべて一致したときだけ `pg_ctl stop` で止めます（直接 `kill` はしない）。
- 枝の削除は確認した先端 SHA と一致するときだけ（ローカルは `git update-ref -d`、リモートは `git push --force-with-lease` による削除）。
- `.cleanup-guards/` の控えは、記録したプロセスがすべて終わって 1 分以上たてば `--apply` の終わりに消します。
- `--apply` の直前に、呼び出し元の cwd（今いるフォルダ）が削除対象の worktree の中なら exit 2 で止めます（dry-run は警告だけ）。本体 checkout か `~` に移ってから呼んでください。
  **なぜ**: 今いるフォルダが消されると、以後そのシェルからのコマンド起動がすべて `ENOENT`（ファイルが無い）で失敗するため。そうなったら、別のターミナルで消えたパスを `mkdir -p` で作り直し、元のシェルで `cd ~` してから `rmdir` します。

### `after-develop-merge.sh`（統合後の入口）
```zsh
zsh lanes/after-develop-merge.sh <feature-worktree> --apply [--qa-prompt <path>] [--label <label>] [--repo owner/name] [--merged-commit <40桁SHA>]
```
既定は dry-run（計画の表示だけ）。`--apply` で次を順に行います。
1. `origin/$LANES_BASE_BRANCH` を取得した直後に、feature が最初に取り込まれた merge SHA と対応 PR を固定する
2. 同じリポの終わった QA worktree（`$LANES_SCRATCH_ROOT/<repo>/*-checkout` で、全 `.pid` に新しい `.done` があり、ランチャも子も生きていない）を `cleanup-after-merge.sh --apply` で片付ける（止まったものは警告して残す）。片付ける QA の判定（label ごとの `EXIT` と `VERDICT`）を片付けの行に出す。`要対応:` の行が出たら、その QA の結果が未対応なら、退避先のログを見て次のように進める。`VERDICT: NEEDS_FIX` は `NEEDS_FIX` のときの流れ（直し→レビュー→再 QA）へ。`EXIT` が 0 以外・`VERDICT: NONE`・判定が `?` のものは QA が完走していないので、ログで原因を見て QA をやり直す。label が `?` だけの項目は label の形でない記録なので、その QA の `logs/` のファイル名を確かめる
3. 固定した履歴で QA 専用の worktree（`$LANES_SCRATCH_ROOT/<repo>/<label>-checkout`）を作る。本体の未保存変更や先の履歴を混ぜないため
4. 依存を QA worktree の中で入れ直す（本体の `node_modules` は共有しない）。`package-lock.json` → `npm ci` / `pnpm-lock.yaml` → `pnpm install --frozen-lockfile` / `yarn.lock` → `yarn install --frozen-lockfile`。対象はルートと `apps/*`・`packages/*`。ログは `logs/qa-deps-*.log`。`--no-deps` で省略
5. 本体 checkout の未追跡の `.env*` を同じ相対パスへ複製し、`cmp` で同一を確かめる（中身は表示せず件数だけ）。ソースマップ送信用の鍵ファイルなど、ビルド時だけの鍵は複製しない
6. feature の worktree を後片付けする
7. `run-qa.sh` を起動する（監視は `lanes-status.sh <QA_WORKTREE> <label>`）

- 準備（3〜5）に失敗したら feature は消さずに `EXIT:1` で止め、QA worktree を残して撤去コマンド（`git -C <本体> worktree remove --force <QA_WORKTREE>`）を出します。
- `--qa-prompt` は最初に絶対パスへ直し、QA worktree の `logs/qa-case.md` に複製します。
- `--skip-qa` は後片付けだけ（`cleanup-after-merge.sh` の終了コードをそのまま返す）。
- `--repo` を省くと `origin` から推定します。推定できない（GitHub 以外の接続先など）、または `gh` が無い・未ログインのときは PR を照会せず「未特定」のまま、取り込み履歴だけで QA へ進みます（PR を照会したいときだけ `--repo owner/name`）。
- 課題管理ツール（チケットの状態など）とは連携しません。bot QA が `CLEAN` なら「人の QA 待ち」として報告し、状態の更新が要るなら手順書に沿って自分で足します。
- feature の worktree が既に消えているときは `--main-checkout <本体 checkout> --feature-head <40 桁の SHA>` を付けます。後片付けが 8（scratch だけ保全）でも、手順を出して QA へ進みます。
- squash / rebase でマージした feature は、先頭が統合先の祖先にならないので、そのままでは未マージ（`EXIT:5`）です。マージ結果の commit を `--merged-commit <40桁SHA>` で渡すと、`cleanup-after-merge.sh` と同じ判定（`_common.sh` の `lanes_merged_into`）で feature の中身がその commit に取り込まれたことを確かめ、QA はその commit で回し、後片付けにも同じ値を渡します。`--skip-qa`（後片付けだけ）・`--main-checkout` / `--feature-head`（worktree が消えた後）とも一緒に使えます。feature の先頭が祖先なら（通常のマージ）、取り込み履歴の探し方は今までどおりです。
- QA 指示書の変更ファイル一覧は取り込み全体から作ります（merge commit なら第 1 親との差分、fast-forward なら PR の基点などから取り込み前の位置を求める。`--merged-commit` で確かめた squash / rebase なら feature の変更全体。特定できなければ対象 commit 分だけにして注記）。
- **マージ後の bot QA では build を回しません**（7 章で担保済み）。typecheck・lint・unit と観点の確認だけです。`VERDICT: NEEDS_FIX` なら実装レーンで直し → レビュー → PR → 統合 → QA をやり直します。

## 10. 画面 QA の準備（`prepare-screen-qa.sh`）

bot QA のあと、司令塔がブラウザで Preview（公開前の確認用環境）を実際に触る場合の準備です。レーンの CLI にはやらせません。

```zsh
zsh lanes/prepare-screen-qa.sh <checkout> [label] [--url <preview-url>] [--viewpoints <観点ファイル>]
# → logs/<label>.prompt.md を画面操作を担う道具へ渡す
```

- URL と観点ファイルは **引数（`--url` / `--viewpoints`）＞ 設定キー `LANES_SCREEN_QA_MAP` の対応表** の順で決めます。
- 対応表は改行区切りで、1 行 = `origin に含まれる文字列|Preview URL|観点ファイルのパス`。最初に一致した行を使います（空行と `#` 始まりの行は飛ばす）。
  ```zsh
  LANES_SCREEN_QA_MAP="owner/my-app|https://preview.example.com|qa/screen.md"
  ```
- 観点ファイルの相対パスは `<checkout>` からの相対として読みます（`~/` も可）。観点ファイルは無くてもよく、無いときは「変更点に関わる画面と主要な導線を確認する」指示になります（指定したのに見つからなければ警告）。
- 表に無い `origin` は警告します。**URL が決まらない（表に無く `--url` も無い）ときは exit 2** で理由を出します。表示する URL・接続先からは認証情報とクエリを取り除きます。
- label は共通の命名規則で検証し、書き込み先が実ディレクトリの `logs/` 直下（シンボリックリンク不可）であることを確かめます。書く前に本物の起動と同じ `logs/` の検査を通すので、`logs/` の中に symlink・ハードリンク・FIFO（名前付きパイプ）などがあれば、書かずに exit 2 で止まります。`logs` の名前そのものが symlink・FIFO・普通のファイルのときも、作らずに理由を出して exit 2 です。`logs` はリンクを展開せずに扱うので、検査の後に作業ツリーの外を指すリンクへ差し替えられても、その先へは書きません（書かずに exit 2）。書くところも待たずに開いて普通のファイルかを確かめるので、検査の後に FIFO へ差し替えられても止まりません（書かずに exit 2）。
- 判定は `SCREEN_VERDICT: CLEAN|NEEDS_FIX`。これが出なければ画面 QA を完了にしません。

## 11. Vercel の自動再デプロイ（任意・既定は無効）

`LANES_VERCEL_PROJECT`（プロジェクト名）を設定し、`lanes-monitor.sh --allow-redeploy` を付けたときだけ動きます。`LANES_VERCEL_PROJECT` が空なら何もせず「無効」と 1 行出します（`LM_NO_VERCEL=1` でも止まる）。`LANES_VERCEL_SCOPE`（チームのスコープ）は任意で、空なら `vercel` に `--scope` を付けません。
- Preview のデプロイが「Git information retrieval failed」で落ちたものを **1 回だけ** 再デプロイします。Production は対象外です。
- 記録 `$LANES_RUNS_ROOT/.vercel-autoredeploy.json`（`.lock` で排他）に「再デプロイ待ち」と再デプロイ先を保存し、同じものを何度も再デプロイしません。

## 12. Bot のシェルから呼ぶとき（`detach-run.sh`）

外の Bot のシェルの中には、ツールの実行が終わるとプロセスグループごと `TERM` / `KILL` するものがあります。`nohup` や `&!` だけでは同じグループに残った子が巻き込まれます。
`detach-run.sh <launch.log> <コマンド> [引数...]` は新しいセッション（`setsid` 相当）でコマンドを起動し、呼び出し元から切り離します。出力は `<launch.log>` へ追記し、引数や例外の本文はログに書きません。
起動するコマンドには、呼び出し元のシェルの環境変数をそのまま渡します（挟まずに起動したときと同じ環境で動きます）。切り離しに使う `python3` と、その入口（Mac の `/usr/bin/python3` は、本物の前に通る入口です）は、動くときに環境変数を足します（`MANPATH`・`SDKROOT`・`LC_CTYPE` など）。足した分を子に渡すと、起動したランチャだけが違う環境で動き、`chk-run.sh` の入力の指紋（環境変数が入る）が親と合わなくなるので、渡しません。環境変数の値は、ファイルにも引数にも書きません（パイプで渡します）。

切り離しに使う `python3` は、次の 2 つの場所だけから選びます（前から順に、最初にあるもの）: `/Library/Developer/CommandLineTools/usr/bin/python3`（Mac の Command Line Tools）、`/usr/bin/python3`。`PATH` の `python3`（pyenv・Homebrew・仮想環境のもの）は使いません。環境変数を 1 つも渡さず、`-I`（作業場所と `PYTHON*` を見ない）と `-S`（site（Python が起動時に自動で読む仕組み）を読まない）で動かします。

**守られること**
- 起動する対象のリポジトリの仮想環境を有効にしたシェルから起動しても、その `python3`・`mkdir` や、作業場所・`PYTHONPATH` にある同じ名前のファイルは、ランチャの中では動きません。どこから起動しても、起動ログをどこに置いても同じです。
- 起動するコマンドへ渡す環境変数・作業場所は、今までどおりです。

**守られないこと**
- `zsh <kit>/lanes/detach-run.sh …` と呼ぶと、スクリプトより先に利用者の `.zshenv` が動きます（`zsh -f` か、直に実行すれば動きません）。
- Command Line Tools が無く Xcode だけの Mac では、`/usr/bin/python3`（入口）を使います。入口は行き先を利用者ごとの一時フォルダの控えから引き、Xcode の状態（使用許諾・更新）で失敗することがあります。そのときの終了コードは入口のものです。`xcode-select --install` で Command Line Tools を入れると、入口を通りません。
- 2 つの場所のどちらにも `python3` が無いと、exit 2 で止まります（`lanes-doctor.sh` が前もって注意します）。
- `parameters` という名前の環境変数があると、呼び出し元の環境変数を受け取れず、exit 2 で止まります（起動はしません）。zsh が持つ特別な表と同じ名前なので、zsh で書いたキットのランチャもこの表を読めなくなります。この名前の環境変数は外してから起動してください。
- 起動するコマンド自身（名前だけで書いたもの）は、今までどおり呼び出し元の `PATH` から探します。
- ランチャ（`run-*.sh`・`chk-run.sh`）の中の `python3` の選び方は、この章の対象外です。

起動ログに使えるのは、普通のファイル（無ければ作ります）と `/dev/null` や端末のような文字デバイスだけです。symlink・ハードリンク・FIFO（名前付きパイプ）のときは、その先へ書かず・待たずに exit 2 で止め、コマンドを起動しません。
起動ログのフォルダは、書かれたままのパスの親として作り、作った後でも書かれたままの表記でフォルダとして参照できることを確かめます。作れない・参照できないとき（`./` を重ねて長さの上限を超えたパスなど）は exit 1 で止め、表記を整えた別の場所（`/dev/./…/null` なら `/dev/null`）へは書きません。
起動ログを worktree の `logs/` の直下（`<worktree>/logs/<名前>`）に置くと、書く前にその名前をランチャの記録の台帳（`logs/.lanes-records`）へ載せるので、`chk-run.sh` の入力には数えません（7 章）。それ以外の場所（ほかのフォルダ・`logs/` の下のフォルダ・worktree の下の階層の `logs/`）に置いたときは、台帳を作りません。
`after-develop-merge.sh` は設定キー `LANES_DETACH_QA=1` のとき、QA をこれで起動します（既定 `0` は QA へそのまま exec）。Bot のシェルから呼ぶときは、設定ファイルか環境変数で `LANES_DETACH_QA=1` にします。

### tmux の画面の中から起動する（`--tmux`）
```zsh
zsh -f lanes/detach-run.sh --tmux lane-<label> <worktree>/logs/<label>-launch.log \
  zsh -f lanes/run-impl.sh <worktree> <prompt.md> <label>
```
（`zsh -f` は、スクリプトより先に利用者の `.zshenv` を動かさない呼び方です。各スクリプトの 1 行目（`#!/bin/zsh -f`）と同じです）
tmux（端末を裏で保持して、あとからつなぎ直せる道具）のセッションを 1 つ作り、その画面の中に居続ける親からコマンドを起動します。

**何が良くなるか**
- 起動したレーンが、tmux のセッションとして見えます。`tmux attach -t lane-<label>` でつなぐと、起動した pid・起動ログの続き・終わったときの終了コードが、その画面に出ます。起動したコマンド（とその子）の親をたどると tmux の画面のプロセスに着くので、tmux の画面の中のプロセスを一覧にする道具からも、そのセッションのものとして見えます。
- **起動のしかたは、付けないときと同じです。** 起動するコマンドから見えるもの（環境変数・作業場所・umask（新しいファイルから外す権限）・標準入力は `/dev/null`・出力は起動ログ・ほかの fd は無い・新しいセッション・無視にしていたシグナル）も、呼び出し元から見えるもの（標準出力は pid の 1 行・起動ログの見出し・台帳・終了コード）も変わりません。tmux が画面に足す環境変数（`TMUX`・`TERM` など）は、起動するコマンドへ渡りません。`.pid`・`.done`・`lanes-status.sh`・`chk-run.sh` の記録の使い回しも、今までどおりです。
- **セッションを閉じても、画面で Ctrl-C を押しても、起動したコマンドは止まりません**（別のセッションで動いています）。止めるのは今までどおり、標準出力に出した pid への `kill` です。

**使い方の決まり**
- セッション名に使えるのは英数と `_` `-`（先頭は英数・100 字まで）。label に `.` があるときは `-` に置き換えて渡します。同じ名前のセッションがあるときは `<名前>-2` … `<名前>-9` を順に試し、使ったときは標準エラーに 1 行出します（元からあるセッションには触りません）。
- コマンドが終わると、画面に終了コードを出し、`--linger <秒>`（`0`〜`86400` の整数。既定 600。`0` ですぐ）待ってからセッションが閉じます。利用者の tmux の設定が「終わった画面を残す」でも閉じます。
- 画面に流す「起動ログの続き」は、起動ログが普通のファイルのときだけです（`/dev/null` や端末のような文字デバイスのときは流さず、画面の最初の行で「今は、起動ログの続きをこの画面に流せない」と断ります。起動ログの状態を取れないときも、同じ文言です）。端末のような文字デバイスでも、付けないときと同じに起動できます。画面の中の親は、流さない起動ログ（端末など）の読み口をすぐに閉じ、普通のファイルの読み口も流し終えた所（`--linger` の待ちの前）で閉じます。そのため、コマンドが終われば、端末の終端待ち（SSH や `script` を抜けるなど）や起動ログの解放が、`--linger` の間止まりません。追記が速くて画面が 1MiB より遅れたときは、間を省いて末尾の手前へ進みます（省いたことを 1 行出します。全部は起動ログにあります）。**起動ログがどんな速さで増えても、コマンドが終われば、画面に終了コードが出て、`--linger` どおりに閉じます**（終わったレーンが、動いているように見え続けません）。起動ログを途中で読めなくなった・状態を取れなくなったとき（置き場が使えなくなった など）も、止まるのは続きを流すことだけで、終了コードは出ます。
- 失敗は、決まった文言で exit 2 です（tmux が無い・名前や `--linger` が不正・受け渡しの一時フォルダを作れない・セッションを作れない・受け渡しの相手が同じ利用者だと確かめられない・起動ログを読めない・コマンドを起動できない など。起動ログのフォルダを作れないときは、付けないときと同じ exit 1）。**失敗を返したときは、コマンドは始まっていません。** 作ったセッションは自分で閉じます。
- 1 つ目の引数が `--tmux`・`--linger`・`--tmux-pane`（画面の中の親としての起動。スクリプトが自分で呼びます）そのもののときだけ、この動きになります。その名前の起動ログを使いたいときは `./--tmux` と書きます。

**tmux の選び方と、tmux へ渡すもの**
- tmux は、次の 3 つの場所だけから選びます（前から順に、最初にあるもの）: `/opt/homebrew/bin/tmux`、`/usr/local/bin/tmux`、`/usr/bin/tmux`。`PATH` の `tmux` は使いません。どこにも無ければ exit 2 です。
- 利用者のふだんのサーバー（既定の場所。`TMUX_TMPDIR` があればその下）にセッションを作ります。呼び出し元が tmux の中に居ても外に居ても同じです。**サーバーがまだ動いていなければ、この起動が立ち上げます。**
  `TMUX_TMPDIR` が相対パスのときは、呼び出し元の作業場所につないで絶対パスにしてから渡します（tmux は `/` で動かすので、相対のまま渡すと別の場所を指し、その場所が無ければ tmux は黙って既定の場所へ倒れるため）。
- tmux へ渡す環境変数は、名前を挙げた 6 つだけです: 呼び出し元から `TMUX_TMPDIR`（サーバーの場所）と `LANG`（文字コード）、OS のユーザー情報から `HOME`・`USER`・`LOGNAME`、決め打ちの `PATH`（選んだ tmux のフォルダと、OS の既定）。
  **なぜ**: tmux は、サーバーがまだ無いと、最初に呼んだ側の環境変数をサーバーの既定にして、利用者が後で開くウィンドウすべてへ渡します。呼び出し元の環境変数（鍵や、エージェントから起動した印が入りえます）を、関係のないウィンドウへ広げないためです。また、サーバーを立ち上げるときに読む設定ファイルの場所（`HOME`・`XDG_CONFIG_HOME`）・既定のシェル（`SHELL`）・設定の中のコマンドを探す場所（`PATH`）を、呼び出し元の値で決めさせません（起動する対象のリポジトリを指していると、対象のファイルが tmux のサーバーの中で動くため）。
- 画面の中の親は、同じ `detach-run.sh` を `/bin/zsh -f` で呼び直したものです（tmux の既定のシェルは通りません）。tmux のサーバーの環境変数は、12 章の最初に書いたのと同じ仕組みで捨てます。

**受け渡しのしかた（門つきの起動）**
- 呼び出し元は、自分だけが読める一時フォルダ（`TMPDIR` があればその下。無ければ `/tmp`。ほかの場所へは逃がしません）にソケット（プロセスどうしをつなぐ口）を作り、つながった画面の中の親へ、環境変数・コマンドと、**呼び出し元が開いた起動ログ・作業場所の fd（開いたファイルの番号）**を渡します。値は、ファイルにも、引数にも、tmux の環境にも書きません。画面の側は、起動ログも作業場所もパスでは開きません（開き直すまでの間に別のものへ置き換わる、が起きません）。一時フォルダは、つながったらすぐ消します。
- つながった直後に、**呼び出し元と画面の中の親の両方が、相手が自分と同じ利用者であることを OS に確かめます**（macOS は `LOCAL_PEERCRED`。つないだ時点の相手の利用者番号を、OS が返します）。違う・確かめられないときは、環境変数・コマンド・開いたファイルを送る前（受け取る前）に閉じます。呼び出し元は exit 2 で、コマンドは始まりません。
  **なぜ**: 一時フォルダは自分だけが読める権限で作りますが、その**名前**を親のフォルダの側で差し替えることは、権限では防げません（`TMPDIR` が、ほかの利用者も書けて、他人のものを動かせるフォルダのとき）。この確かめが無いと、差し替えられたときに、画面の中の親は別の利用者のソケットへつながり、そこから受け取ったコマンドを、こちらの権限で始めてしまいます（確かめがあるので、つながった時点で閉じ、コマンドは始まりません）。
- 画面の中の親が作った子は、付けないときと同じ形に整えてから、コマンドを始める前の「門」で待ちます。**門を開けるのは呼び出し元だけ**です（子の pid を受け取ったら、合図を書きます）。合図の前に、呼び出し元が止められた（`HUP`・`INT`・`TERM` は、片付けてから exit 2）・失敗した・期限（20 秒）が来たときは、コマンドは一度も始まりません。始まったコマンドを後から止める処理はありません。
- 呼び出し元は、tmux のセッションを作るだけで、閉じる・探す操作をしません（失敗したときは、画面の中の親が自分で終わります）。

**守られないこと・残る場面**
- 起動するコマンドは、**tmux のサーバーの子孫**として動きます。環境変数・作業場所・umask・シグナルの扱いは呼び出し元のものを渡しますが、OS がプロセスごとに持つほかのもの（資源の上限・優先度・止めているシグナルの集合・macOS のログインの文脈・呼び出し元に付いていたサンドボックス（プロセスに付く制限））は、呼び出し元のものではなく、tmux のサーバーのものになります。付けない起動と結果が違うときは、まず `--tmux` を外して比べてください。
- この起動がサーバーを立ち上げたとき、そのサーバーは、上の 6 つの環境変数と、呼び出し元の umask・資源の上限・ログインの文脈を持ちます。設定ファイルは、ホームフォルダの既定の場所のものが読まれます（`XDG_CONFIG_HOME` を変えている人の設定は読まれません。その場合は、先に自分で tmux を起動しておきます）。
- 門を開けた直後（pid を出す前）に呼び出し元が強制終了（`KILL`）されると、pid が出ないままコマンドは動きます。受け渡しの一時フォルダを作ってから画面の中の親がつながるまで（0.1 秒ほど）に強制終了されると、空のフォルダとソケットが 1 つ残ります。門を開けた後、10 秒たっても結果が分からないときは、起動したものとして pid を出します（門はもう開いているため）。
- 読めないフォルダ（入れるが、開けない）が作業場所のときと、起動ログを読めない（書き込みだけ許したファイル）ときは、exit 2 です（付けない起動はできます）。
- 同じ利用者の別のプロセスが、受け渡しの一時フォルダへ先回りしてつなぐ場合は防ぎません（その利用者は、もともと全部を読めます）。
- 相手の利用者の確かめは、macOS で確かめています。Linux では `SO_PEERCRED` を使う作りですが、動かして確かめていません。相手の利用者番号を取れない OS では、`--tmux` は exit 2 です（付けない起動はできます）。

## 13. 終了コードのまとめ

| code | 意味 |
|---|---|
| 0 | 正常（cleanup は dry-run でも 0。`lanes-watch.sh` は WAKE 検知・時間上限・`WATCH OK`） |
| 1 | `chk-run.sh`: 確認コマンドの失敗・fetch / merge の失敗・検証中の入力の変化 / `lanes-watch.sh --check`: `WATCH STALE`・`WATCH DEAD` / `after-develop-merge.sh`: QA worktree の準備失敗 |
| 2 | 使い方・前提の誤り（引数不足、プロンプト（指示書）がランチャの記録と同じ実体、未ログイン・API キー起動、MCP 遮断の失敗、排他ロック取得不可、fetch 失敗、python3 なし、`detach-run.sh --tmux` の tmux なし・セッションを作れない、同じ label の二重起動、cwd が削除対象の中、`LANES_BASE_BRANCH` が枝名として不正、`chk-run.sh` の確認コマンドが未設定、`chk-run.sh`・cleanup の `LANES_GENERATED_EXTRA_DIRS` の誤り、cleanup・`after-develop-merge.sh` の `--merged-commit` が 40 桁の 16 進でない・実在する commit でない、`prepare-screen-qa.sh` の URL が決まらない、`logs/` が symlink・FIFO・普通のファイルなど本物のフォルダでないか、中に symlink・ハードリンク・FIFO などがある（本物の起動・dry-run・`prepare-screen-qa.sh`）、`chk-run.sh` の出力先か記録に普通のファイルでない物がある） |
| 3 | レビュー・QA・`run-codex.sh`: `VERDICT: NONE`（完走せず・解釈不能）または子の回収未確認 / `run-gemini.sh`: `agy` の異常終了・idle 強制停止（救済 commit でも 3・push なし） |
| 4 | `run-gemini.sh`: 書き込み監査失敗・`--allow-path` 外の変更・`.git` ファイルの変更 / レビュー・QA: 実行中に作業ツリーや条件・git の管理フォルダが変わった（レビューの `rvd_git_guard` 不一致では `.done` の `note` と標準エラーに `gitdir`・`commondir`・`共通の config`・`config.worktree`・`hooks/…`・`info/attributes`・`refs/tags`・`stash` の固定名だけを出す。または result イベント無し） / `run-codex.sh`・`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh`: 実行中に git の制御ファイルや管理フォルダの参照先（シンボリックリンク先を含む）が変わった（共通の `config` は無害な `[branch "<名前>"]` 節を除いて比較。git を呼ばずに停止し、`.done` の `note` と標準エラーにパスを含めず `.git`・`commondir`・`gitdir`・`gitdir の config`・`config.worktree`・`共通の config`・`hooks/…` の固定名だけを出す。`run-codex.sh` は自己申告 `VERDICT: NEEDS_FIX` も 4） / cleanup: 未 commit・未追跡ファイルで停止 |
| 5 | `run-gemini.sh`: 今回の `COMMIT_MSG.txt` 無し・commit 失敗 / レビュー・QA: Claude の `is_error` / cleanup・`after-develop-merge.sh`: 未マージ / 全ランチャ: 実行中に子が `logs/` を差し替えた（記録を書かずに止めるので `.done` は無く、`lanes-status.sh` は DEAD と出す） |
| 6 | `run-gemini.sh`: push 失敗 / cleanup: `.env*` が本体と不一致 |
| 7 | `run-gemini.sh`: `--verify` の失敗 / cleanup: 実行中レーン・一時 PostgreSQL の照合や停止の失敗・枝の先端の変化 |
| 8 | `run-gemini.sh`: 無出力で停止（差分は `wip.patch`） / cleanup: scratch だけ保全（`after-develop-merge.sh` は QA へ進む） |
| 10〜14 | `lanes-status.sh`: RUNNING 10 / STALLED 11 / DEAD 12 / FAILED 13 / NONE 14（DONE は 0） |
| 129 / 130 / 143 | ランチャ・ウォッチが HUP / INT / TERM で終了（`.done` の補足に理由） |
| その他 | CLI（claude / codex）の終了コードをそのまま返す（非 0 なら VERDICT は NONE） / `detach-run.sh`: 切り離しに使う `python3` の入口そのものが失敗したとき（12 章）は、入口の終了コード |

`run-impl.sh` / `run-review.sh` は振り分け先のランチャの終了コードに従います。`lanes-doctor.sh` は揃っていれば 0、足りなければ 2 です。

## 14. 設定のうち、このランチャが読むもの

設定ファイルは `LANES_CONF`（既定 `${XDG_CONFIG_HOME:-$HOME/.config}/lanewright/lanes.conf`）の 1 つだけで、`lanes.env` が最初に zsh のコードとして `source`（読み込み）します（書いた行はすべて実行されるため、他人が書き込める場所に置かない・`LANES_CONF` で他人のファイルを指さないでください）。勝つ順は **環境変数 > 設定ファイル > 既定** です。

| キー | 既定 | 使う場所 |
|---|---|---|
| `LANES_TOOLS` | `claude` | 役割の割り振り・起動前点検 |
| `LANES_COMMANDER` | `grok` | 司令塔が外の Bot（`grok`）か Claude（`claude`）か。運用の印（`lanes-doctor.sh` が監視の回し方を案内し、`claude` で `lanes-watch.sh` を `--until-wake` なしで起動したときと、`--until-wake` の見張りがセッションの印〔Stop フック用〕を書けなかったときに、標準エラーへ注意を 1 行出す。ランチャや判定は変わらない） |
| `LANES_BASE_BRANCH` | `develop` | 統合先。レビューの比較起点・マージ済み判定・QA |
| `LANES_RUNS_ROOT` / `LANES_ARCHIVE_ROOT` / `LANES_SCRATCH_ROOT` | `$HOME/dev/_runs` / 同じ / `$LANES_RUNS_ROOT/_scratch` | worktree・退避先・scratch |
| `CLAUDE_BIN` `CODEX_BIN` `GEMINI_BIN` | `command -v claude` / `codex` / `agy` | 各 CLI のパス |
| `CLAUDE_MODEL` `CODEX_MODEL` `GEMINI_MODEL` | 空 | 空なら `--model` を付けず CLI の既定モデル |
| `CLAUDE_EFFORT` `CODEX_EFFORT` `GEMINI_EFFORT` | `xhigh` / `xhigh` / `high` | effort（考える深さ。空なら付けない。上限はモデルごとに違う）。そのレーンで渡す設定のモデルと effort は `logs/<label>.pid`（`model=` / `effort=`）と証跡に残る。起動ごとに変える書き方は `docs/config.md` |
| `LANES_CHECK_CMD` | 空 | `chk-run.sh` の確認コマンド（`.lanes/check.sh` が優先。どちらも無ければ `chk-run.sh` は exit 2） |
| `LANES_GENERATED_EXTRA_DIRS` | 空 | `chk-run.sh`・cleanup が生成物として扱うパッケージ配下のフォルダ（例 `packages/*/dist`。7 章）。**このキーだけは設定ファイルからしか読まない**（環境変数は勝たず、子にも渡さない）。誤りがあれば `chk-run.sh`・cleanup が exit 2 で止まり、`lanes-doctor.sh`（入口の起動前点検も）が NG にする（`docs/config.md`） |
| `LANES_SCREEN_QA_MAP` | 空 | 画面 QA の対応表（`--url` / `--viewpoints` が優先） |
| `LANES_VERCEL_PROJECT` `LANES_VERCEL_SCOPE` | 空 | 自動再デプロイ（`LANES_VERCEL_PROJECT` が空なら無効。`LANES_VERCEL_SCOPE` が空なら `--scope` を付けない） |
| `LANES_DOWNLOADS_SCAN` | `0` | 1 のときだけ cleanup が `~/Downloads` の置き忘れを警告（消さない） |
| `LANES_DETACH_QA` | `0` | 1 のとき `after-develop-merge.sh` が QA を `detach-run.sh` で切り離して起動（12 章） |
| `LANES_NOTIFY` | `1` | 終了時の macOS 通知 |
| `LANES_STALL_MINUTES` | `10` | STALLED とみなす無出力の分数 |
| `LANES_PROMPT_MAX_BYTES` | `200000` | プロンプトの上限（巨大な diff を埋め込む事故の検出） |
| `LANES_REVIEW_REUSE_CHECKS` | `1` | 1 ならレビューランチャが `chk-run.sh --query` で問い合わせ、親の確認済みの記録があれば必須検証を回させない（6 章「必須検証の使い回し」）。0 なら問い合わせない |
| `LANES_REVIEW_REQUIRE_CHECKS` | `0` | 1 なら、親の確認済みの記録を使えない（`no-record` / `uncommitted` / `input-changed`）とき、レビューの子を起動せずに止める（`EXIT:2`・`note=起動前の誤り`）。その起動だけ記録なしで回すなら `--allow-missing-checks`。0 なら今までどおり起動する（`docs/config.md`） |
| `LANES_STRIP_ENV_FILE` | 空 | レーン起動時および `chk-run.sh` 実行時に追加で外す環境変数名の一覧ファイルの絶対パス。空なら固定の 15 個だけ。誤りや読取失敗・対象が `readonly` のときはランチャ・`chk-run.sh` 本実行・`lanes-doctor.sh` が exit 2 で止まり、`chk-run.sh --query` は `state-error`（exit 1）になる（`docs/config.md`） |

数値のキー（`LANES_STALL_MINUTES` `LANES_NOTIFY` `LANES_PROMPT_MAX_BYTES` `LANES_DOWNLOADS_SCAN` `LANES_DETACH_QA` `LANES_REVIEW_REUSE_CHECKS` `LANES_REVIEW_REQUIRE_CHECKS`）は `lanes.env` が整数か確かめ、数字以外なら計算に使わずに exit 2 で止まります（0 / 1 のキーと 1 以上のキーの別は `docs/config.md`）。ランチャ（`run-*.sh`）では、その label の排他を取れれば今回の失敗（`EXIT:2`・`note=起動前の誤り: 設定の誤り: ...`）を `.done` に残すので、前回成功した label でも `lanes-status.sh` は `FAILED` を返します。

Python の部品（`lanes_monitor.py`・`vercel_autoredeploy.py` など）は設定ファイルを直接読まず、環境変数を読みます。`lanes.env` が `LANES_*` を export し、
`lanes-monitor.sh`（`_common.sh` 経由）と `lanes-watch.sh` が `lanes.env` を読んでから Python を起動するので、設定ファイルの値も届きます。bash の `chk-run.sh` は最初の 1 回だけ zsh で `_strip-env.zsh`（`lanes.env` を読む）を通してレーンと同じ名前を外してから自分を起動し直します。
CLI のパス・モデル・effort（`CLAUDE_*` / `CODEX_*` / `GEMINI_*`）は export しません（ランチャが引数で渡す）。effort を空にする書き方は `docs/config.md` を見てください（`CLAUDE_EFFORT=""` など）。アプリから起動したシェルが `CLAUDE_EFFORT` などを環境変数として持っていると、設定ファイルの値より環境変数が勝ちます。そのときランチャは起動時に「注意: CLAUDE_EFFORT は環境変数の値「…」で動く …」を標準エラーに 1 行出します（`lanes-doctor.sh` でも出ます）。設定ファイルの値に固定する書き方は `docs/config.md` の「環境変数に effort を上書きされないようにする」を見てください。

## 15. テストの回し方

```zsh
zsh selftest.sh                         # キットのルートで。既定は 4 構成すべて（--profile all と同じ）。構成に左右されないテストは 1 回だけ
zsh selftest.sh --every-profile         # 全部のテストを構成ごとに回す（時間がかかる）
zsh selftest.sh --profile claude-codex  # 1 構成だけ（full / claude-codex / claude-gemini / claude-only）
zsh selftest.sh --profile claude-only --test lanes/tests/test-roles.sh   # 1 構成で 1 本だけ（--test は複数指定可）
zsh lanes/tests/test-codex-verdict.sh   # 1 本だけ回す例
zsh tests/test-no-private.sh lanes      # 固有名・個人のパス・ID・鍵の形が残っていないか（0 件で緑）
LANES_PRIVATE_DENYLIST=/path/to/denylist.txt zsh selftest.sh --profile claude-only --test tests/test-no-private.sh   # 禁止語ファイル（キット外・1 行 1 パターン）もあわせて検査
LANES_TEST_SOCKET_ROOT=/Users/you/tmp/s zsh selftest.sh   # TMPDIR が深いとき: PostgreSQL のソケットの逃がし先（浅い既存フォルダ。キットの外）を渡す
LANES_LINT_STRICT=1 zsh selftest.sh --test tests/test-lint.sh   # shellcheck が未導入なら赤にする（公開前の確認など）
```
`selftest.sh` はスタブ（本物の代わりに決まった応答を返す偽物）の CLI を入れた一時 HOME で、指定した構成ごとに `lanes/tests/test-*.sh` と `tests/test-*.sh` を回し、最後に「構成 × テスト」の表を出します（`LANES_PRIVATE_DENYLIST` を渡せば `selftest.sh` の中の `test-no-private.sh` にも届きます）。
- 構成ごとに回すのは、先頭の 15 行に `# selftest: 構成ごと` の行があるテスト（呼び出し元の `LANES_TOOLS` で結果が変わるもの。今は `test-common-security.sh` と `test-gemini-launcher.sh`）だけです。
  それ以外（`LANES_TOOLS` を見ない、または `test-roles.sh` / `test-doctor.sh` のように中で変数を外して 4 構成を自分で試すもの）は最初の構成で 1 回だけ回し、2 つ目以降の構成の列には同じ結果を `＝緑` のように「＝」付きで流用します（合計の行の「流用」の数）。
  `--every-profile` を付けると、前と同じく全部のテストを構成ごとに回します。新しいテストが呼び出し元の `LANES_TOOLS` を読むなら、先頭のコメントに `# selftest: 構成ごと` の行を足してください。
- 表の `緑(一部)` は、その構成では一部を停止の確認だけにしたもの・道具が無くて一部の検査を省いたもの（テストの出力の `LANES_PARTIAL: <理由>` の行。理由は表の下に並べます。例: shellcheck が未導入のときの `tests/test-lint.sh`）。
- 一時領域（`TMPDIR`）が深い場所（レーンの scratch の中など）にあると、テストの一時 PostgreSQL のソケット（接続口のファイル）のパスが上限の 103 バイトを超えます。`selftest.sh` は既定で自分の一時領域の浅い場所を逃がし先にします（`TMPDIR` がシンボリックリンクなら、実体の長いパスへ展開せずリンク側の短いパスのまま渡します）が、それでも超えるときは `LANES_TEST_SOCKET_ROOT=<浅い既存フォルダ>`（キットの外。`/tmp` などを勝手には使いません）を付けて回してください。付けずに超えた PG の試験は、黙って緑にせず対象外（77）か `緑(一部)` と理由を出します。
- `selftest.sh` はテストに `LANES_*` を持ち込みませんが、`LANES_PRIVATE_DENYLIST`・`LANES_TEST_SOCKET_ROOT`・`LANES_LINT_STRICT` の 3 つだけは渡します。
- 公開前は `LANES_PRIVATE_DENYLIST=<禁止語ファイル> zsh selftest.sh`（または `zsh tests/test-no-private.sh`）で禁止語も調べます。禁止語ファイルはキットの外に置き、中身をキットに書き写しません。
- テストの終了コード: 0 = 緑 / **77 = 対象外**（その構成では意味が無いテスト。例: Gemini の無い構成の `test-gemini-launcher.sh` は、`run-gemini.sh` が exit 2 で止まり `agy` を起動しないことだけ確かめて 77）/ それ以外 = 赤。
- `selftest.sh` の終了コード: 0 = 全部緑か対象外 / 1 = 赤がある（ログの場所を出して残す）/ 2 = 使い方の誤りか、回せない環境（キットのリポを git が読めない・リポの一部を読めないなど。テストは始めない）。
- 所要時間の目安: 4 構成（既定）で約 45〜55 分（構成ごとに回すテストは 2 本だけなので、1 構成でもほぼ同じ。いちばん長いのは `test-review-dedup.sh` で約 10〜20 分。機械の負荷で変わる）、`--every-profile` の 4 構成で 2 時間以上。
- 本物のリポを書き換えない保証: `selftest.sh` は git の場所を差し替える環境変数（`GIT_DIR` / `GIT_WORK_TREE` / `GIT_INDEX_FILE` / `GIT_COMMON_DIR` / `GIT_CONFIG*` など）を外してからテストを回し、
  実行前後でキットの HEAD・いまの枝・ref（この作業ツリーの枝・どの作業ツリーでも checkout されていない枝・タグなど。リモート追跡の `refs/remotes/` と、前か後のどちらかで実在するほかの作業ツリー〔`prunable` でなく同じ共通の管理フォルダを使う作業ツリーと状態を確認できたもの〕が checkout 中の枝は除く）・stash・worktree（この作業ツリーの消失と、親をたどった実体で判定したテストの一時領域の下にできた作業ツリー〔開始時に確認した一時領域が後から読めないときも赤〕。ほかの場所の作業ツリーの増減は除く）・`git status --ignored`・ファイルの中身と索引の指紋（無視対象の `logs/` の中身は除く）・git の設定ファイル（共通の `.git/config`〔`_common.sh` の `LANES_GIT_COMMON_CONFIG_PY` と同じ決まりで無害な `[branch "<名前>"]` 節を除いた残り〕と `config.worktree`）・`info/` の下（`exclude`・`attributes` など）・`objects/info/alternates`・hooks（下のフォルダも）を比べ（値は出さず指紋だけ比べる）、変わっていたら赤にします。git の自動の片付け（`git gc` / `git update-server-info`）が共通の管理フォルダに書く通常のファイルの `info/refs` は比べません（共通の `info/` が無い状態と中身が `info/refs` だけの状態も同じに扱い、フォルダの読み取りは確かめます）。
  テストが一時領域の外にあるほかの作業ツリーで commit した、一時領域の外に作業ツリーを足した、リモート追跡の ref を動かした、などは、ほかのレーンの操作と区別できないので見逃します（各テストの git の隔離はリポの自動の探し方による誤操作を防ぎますが、別の作業ツリーを名指しした書き込みは止められません）。
  テストの PATH には偽の `gh` を置き、GitHub の認証関連の環境変数を外し、git の通信を `GIT_ALLOW_PROTOCOL=file`（ローカルのパスどうしだけ）にし、`GIT_CONFIG_NOSYSTEM=1` で git のシステム設定（`/etc/gitconfig` など）も切り離して渡します。キット自身をレーンで直すときは、レーンごとに別の clone を作り、その clone から作業ツリーを分けると、ほかのレーンの操作が届きません。確認が回っている clone では `fetch` しないでください。
  一時領域（`TMPDIR`）がキットの中にあると作業フォルダがキットの中にできてしまうので、`selftest.sh` は使い方の誤り（exit 2）として止まります。キットの外の一時フォルダを `TMPDIR` に渡してください。
  キットのリポ（キットか上のフォルダの `.git`）を git が読めないとき（所有者の違う共有の作業ツリーで、git に読み取りを拒まれるなど）も、前後を比べられないので、「変化なし」と言わずにテストを始めず、理由と直し方を出して exit 2 で止まります。`selftest.sh` 自身の git も git のシステム設定を読まないので、システム設定（`/etc/gitconfig` など）の `safe.directory` の許可は効きません。自分が持ち主の場所へ clone して回すか、キットの `.git` を今の利用者が読めるようにしてから回してください（所有者が違うだけなら、git の共通設定で許す: `git config --global --add safe.directory <git の答えにある場所>`）。リポ全体は読めても一部（索引 `.git/index`・`packed-refs`・キットの中のファイル・`info` や `hooks` のフォルダなど）を読めないときも、その部分を比べられないので、テストを始めずに読めない種類と理由と直し方を出して exit 2 で止まります（テストの後に読めなくなったら、「読めなくなった」と出して赤。git が警告だけ出して飛ばすもの（読めないフォルダ・読めない枝の ref・stash の記録）は見分けません）。`.git` がどこにも無いキット（git の管理外）は止めませんが、前後の中身は比べていないので、最後の行は「変化なし」ではなく「git の管理外（…比べていない）」と出ます。
  各テストも冒頭で `lanes/tests/_git-isolate.sh` を読み、`lanes_test_conf_isolate`（構成ごとのテストは `--keep-tools` 付き）で、直接実行でも `selftest.sh` や親のテストからの起動でも毎回、`selftest.sh` と共通の `lanes_test_exec_isolated`（空の環境 `env -i` から決めた変数と、`.config`・空の `.gemini/antigravity-cli` を持つ一時 `HOME`・一時 `TMPDIR` / `TMPPREFIX`・偽 `gh`・`PYTHONDONTWRITEBYTECODE=1`・`GIT_CONFIG_NOSYSTEM=1` だけを渡す）で自分自身を起動し直します。起動し直した子だけが先頭に内部引数 `--lanes-internal-reexec` を受け取り、冒頭の `; shift` で外します（環境変数・`HOME` の中のファイル・プロセス番号では見分けないので、手元の残留変数や似せたファイルで隔離が抜けません）。この内部引数は、直接実行では指定しないでください（手で付けると隔離せずにそのまま本体へ進み、利用者の設定（呼び出し元の環境変数・本物の `HOME` など）を引き継ぎます）。呼び出し元から子へ渡す値は `_git-isolate.sh` の決まった一覧（`LANES_PRIVATE_DENYLIST`・`LANES_TEST_SOCKET_ROOT`（空の指定も空のまま）・`LANES_LINT_STRICT` と、親のテストが子へ渡す試験用の制御値）だけで、`LANES_CHECK_CMD`・`LANES_CONF`・`BASH_ENV`・`ZDOTDIR`・認証の変数・`GIT_CONFIG*` は渡しません。制御値はどれも試験専用の名前（`LANES_TEST_*`・`TEST_*`・`PG_TEST_*`・`FAKE_PY_*`）で、直接実行では呼び出し元の値が届くので、端末に置いたままにしないでください（たとえば `LANES_TEST_PG_FAILURE_EXPECTED=1` が残っていると、直接実行で PG の起動失敗が FAIL になりません）。使う CLI の組み合わせは試験専用の `LANES_TEST_TOOLS`（`selftest.sh` が構成ごとに置く）で決め、利用者の `LANES_TOOLS` は `--keep-tools` のテストでだけ使います。テストが成功（終了コード 0）したら一時領域ごと消して何も残しません。失敗（0 以外。77 を含む）のときは一時 `HOME` などだけを消し、テストが `TMPDIR` に残した調査ログは残します。親のテストが、成功した子のテストの調査ログを後から読むときは、子を `LANES_TEST_KEEP_TMP=1` 付きで起動して残させます（後片付けにだけ効き、起動し直しは省かず、子へも引き継ぎません）。続けて `lanes_test_git_isolate` で git 変数を一時ファイル無しで外した上で `GIT_CONFIG_NOSYSTEM=1` を置き直し、`GIT_CEILING_DIRECTORIES`（git がリポを探して上へ上がらない境目）を一時領域に置き、
  一時リポを作った直後に `git rev-parse --show-toplevel` がその一時ディレクトリであることを確かめます（違えば即失敗）。テストを 1 本だけ直接回しても、利用者の `lanes.conf`・環境変数・`BASH_ENV`・`~/.zshenv`・`.gitconfig`・git のシステム設定・Gemini のログイン状態で結果が変わりません。
  経緯: 外から入った `GIT_DIR` / `GIT_WORK_TREE` で、テストの一時リポ作成がキットの `.git/config` に `core.worktree` を書き、作業枝にテスト用の空 commit を作った事故がありました。

| テスト | 見ているもの |
|---|---|
| `test-codex-verdict.sh` | VERDICT の判定（偽 CLEAN・未完了・コードフェンスなど） |
| `test-review-dedup.sh` | レビューの省略・delta・未解決指摘の引き継ぎ・後回し票（Codex・Claude のレビューとも）・親の確認結果の使い回し |
| `test-common-process.sh` / `test-common-security.sh` | 子プロセスの監督と回収、排他、秘密の扱い |
| `test-gemini-launcher.sh` | Gemini レーンのサンドボックス・監査・検証前のステージと未保存時の戻し・救済 commit |
| `test-chk-run.sh` / `test-chk-regressions.sh` | 最終確認の省略条件と入力照合・問い合わせ（`--query`）・通ったのに記録しないときの理由の表示（`record=no reason=…`）・依存と生成物の中のリンクの扱い（作業ツリーの中を指すなら記録し、外・行き先なしなら記録しない）・指紋のために読むファイルが FIFO（確認コマンドが呼ぶ実行ファイル・確かめた直後に差し替わった追跡ファイルと `.lanes/check.sh`）でも止まらず記録しないこと |
| `test-review-reuse-launch.sh` | `chk-run.sh` の直後に `detach-run.sh` 経由で本物の起動（dry-run でない）をしたレビューが、親の記録を使い回すこと（`node_modules`・`dist` のある worktree。Codex・Claude のレビューとも）。台帳（`logs/.lanes-records`）に載っている持ち主の記録は入力に数えず、台帳に無い名前（記録に似た名前の `logs/input.json` など）・`logs/` に置いたほかの入力・リンク・依存・生成物の変化では使い回さないこと。確認コマンドが `logs/input.json` を読む構成で中身を変えたら回し直すこと。台帳の書き方（リンクの台帳を辿らない）。台帳が FIFO（名前付きパイプ）でも、`chk-run.sh`・問い合わせ・レビューの起動・台帳へ載せる側が待たずに返ること。起動ログが FIFO・ハードリンク・symlink なら、`detach-run.sh` がその先へ書かずに起動を断ること。`python3` の入口が通るたびに環境変数を書き換える Mac（Xcode・pyenv の形を、偽の入口を PATH の先頭に置いて再現する）でも使い回すこと。`detach-run.sh` が呼び出し元の環境変数をそのまま子へ渡すこと。同じ確認（`--core`）を、そのまま回しても、入口を一度通った後の環境で `chk-run.sh` の確認コマンドの中から回しても同じ結果になること（回す場所で緑と赤が変わらない。このテストが意図して回す 2 回の子は隔離し直さず、後者に入口が足した環境変数が届いたことも確かめる） |
| `test-detach-run-helper.sh` | `detach-run.sh` が切り離しに使う `python3` の選び方と動かし方。起動する対象のリポジトリの仮想環境を有効にした形（`PATH` は印を書く偽物だけ・Python と zsh が見る環境変数は対象の中・作業場所と `PYTHONPATH` に同じ名前の偽モジュール）でも、対象のものがランチャの中で動かないこと（作業場所 4 通り × 起動ログ 2 通り・`-f` なし）。`python3` に環境変数が渡らず、旗が `-I -S` であること。呼び出し元の環境変数を受け取れなければ起動しないこと。決め打ちの 2 つの場所だけから前から順に選び、どちらも無ければ exit 2 で `PATH` へ倒さないこと。起動したコマンドの環境変数・作業場所・umask・標準入力・fd・セッション・無視にしたシグナル・引数が今までどおりであること。終了コードと固定の文言（無いコマンド・フォルダを作れない・起動ログがフォルダ・環境を受け取れないときは、標準エラーを閉じていても同じ終了コード。末尾が `/.` の起動ログは、手前のファイルを起動ログにせずに止まる。作業ツリーの `logs/` の直下の行き先の無いリンクの下の起動ログは、台帳を変えずに止まる。親が書かれたままの表記では長さの上限を超える起動ログは、整えた先を開かずに exit 1）。起動前点検（`lanes-doctor.sh`）が、同じ 2 つの場所を同じ順で見て、無ければ注意だけにすること。端の入力（消した作業場所・`-` 始まりや空白を含む起動ログ・末尾が `/` や途中に `//` のある起動ログ・`PATH` や `TMPPREFIX` が無い場所）。書き方の決まり（静的。`python3` が動き出すまでのシェルの部分を、許した命令の並びそのものと照らす）。`detach-run.sh` は空の環境と作り物の変数だけで回す。結果は一時フォルダの名前（改行・空白・`=`・`[`）に依らない |
| `test-detach-run-tmux.sh` | `detach-run.sh --tmux`。tmux が要らない項目: tmux の候補が決まった 3 つの絶対パスであること。付けない起動が変わらないこと。使い方の誤りと、tmux が決まった場所に無いときに exit 2 で、`PATH` の tmux が動かないこと。門（合図を書かずに口を閉じたら、コマンドが始まらない。合図を書けば始まり、画面に pid・起動ログの続き・終了コードが出る。起動できないコマンドは失敗の印が返る。pid の後で画面の中の親が居なくなっても、合図を書けば最後まで動く）。tmux が要る項目: tmux へ渡す引数と環境変数（操作は `new-session` と `has-session` だけ・接続先の指定なし・作業場所は `/`・名前を挙げた 6 つだけ・`HOME` は OS のユーザー情報のもの）と、立ち上がったサーバーの既定に呼び出し元の変数が入らないこと。対象の仮想環境を有効にした形（`PATH` は偽物だけ・`HOME` と設定の場所とシェルは対象の中・偽モジュール）でも、対象のものが動かないこと。起動したコマンドから見えるもの（環境変数の名前と指紋・作業場所・umask・入出力・fd・セッション・無視にしたシグナル・引数）・pid の出力・起動ログ・台帳が、付けないときと同じであること。画面と `--linger`（その間は残り、正の秒数が過ぎたら自分で閉じる。「終わった画面を残す」設定でも閉じる）。Ctrl-C・セッションを閉じてもコマンドが止まらないこと。同じ名前があれば `-2`。失敗でセッションも一時フォルダも残さないこと。起動ログの置き換えを断ること。止める合図で片付けること。`chk-run.sh` の直後に `--tmux` で起動したレビューが記録を使い回すこと。受け渡しの両端で、相手が同じ利用者だと OS が言わない（別の利用者の番号が返る・取れない）ときに、何も送らず・受け取らずに閉じること（「相手の利用者番号を返す行」だけを置き換えた写しで。画面の側は、受け取りの操作を見張る写しで、断る前に 1 度も受け取りを呼ばないことを見る）。起動ログが `/dev/zero` や端末（疑似端末）でも、画面が読むより速く増え続けても、状態を取れなくなっても、コマンドが終われば終了コードを出して閉じること（端末でも、付けないときと同じに起動できること）。画面の中の親が、普通のファイルの起動ログを流し終えたら読み口を閉じ、`--linger` の間は画面（0〜2）のほかを開いていないこと。端末の起動ログでは、コマンドが自分の出力を閉じて動いている間も、終わった後の `--linger` の間も、疑似端末の親の側が終端になること（画面の中の親が端末を握らない）。相対パスの `TMUX_TMPDIR` を絶対パスにして渡すこと。相手や tmux が返事をしないとき、外から止めなくても期限で exit 2 になって片付けること（試したい待ちの手前で期限を短くした写しで。期限切れになったのが、その待ちであることも見る）。pid を受け取った後でも、門を開ける直前に期限を過ぎていたら、門を開けないこと（その場面に着いた印も必須）。本物の tmux を呼ぶ入口は 1 つだけで、先頭の引数が許したサブコマンドであることを確かめてから、専用のソケット（`-S`）・設定なしを前に付けて呼ぶ（検査対象が接続先を指す引数を付けたら、本物を呼ばずに赤にする）。利用者の tmux には触らない（確かめるスクリプトは読むだけで、動かすのは、tmux の候補をテスト用の包みか、どこにも無い場所に置き換えた写しだけ）。tmux へ渡る環境変数の名前は、包みの最初の一歩（環境を書き換えない `/usr/bin/perl`）で控えて、決めた 6 つとそのまま比べる。`detach-run.sh` は空の環境と作り物の変数だけで回す。受け渡しの順番は、テストが相手役になって決め、動いている間の確かめは、秒数でなく合図のファイルで進める。検査対象を起動して待つ所には、どれも上限がある（返らない退行で止まり続けない）。tmux が決まった場所に無い・ソケットを置けない・`/usr/bin/perl` が無い・一時領域に置いたファイルを直接実行できない（noexec）ときは、tmux の要らない項目だけを回して `緑(一部)` |
| `test-review-require-checks.sh` | `LANES_REVIEW_REQUIRE_CHECKS=1` のとき、親の記録を使えない（`no-record` / `uncommitted` / `input-changed`）レビューを子の起動の前に止め、`.done` に理由と直し方を残すこと。既定（0）・記録を使えるとき（外す対象の名前や `BASH_ENV` がある環境を含む）・確認コマンドが未設定の案件・`LANES_REVIEW_REUSE_CHECKS=0`・`--allow-missing-checks` では起動すること（既定では証跡の文言も変わらない）。値が入力の指紋に入らないこと（起動のときだけ環境変数で渡しても記録が合う）。止まった後に `chk-run.sh` を通せば同じ label でやり直せること。前回 CLEAN の後で記録が合わなくなったら、同じ head でも前回の結果を使わずに止まること。止める・止めないの振り分け（関数単体）。入口経由・Claude のレビューでも同じこと |
| `test-cleanup-safety.sh` / `test-cleanup-qa.sh` / `test-scratch-cleanup.sh` / `test-cleanup-pg-failures.sh` | 後片付けの停止条件・QA worktree・scratch・一時 PostgreSQL |
| `test-lanes-monitor.sh` / `test-lanes-watch.sh` | 巡回とウォッチ |
| `test-prepare-screen-qa.sh` | 画面 QA の準備 |
| `test-fifo-writes.sh` | 書く・読むところが FIFO（名前付きパイプ）で止まらないこと。書く部品（`_common.sh` の `LANES_REGULAR_IO`）が FIFO（読み手の有無とも）・symlink・ハードリンク・フォルダ・親のフォルダの symlink へ書かず、普通のファイルは同じ inode のまま置き換えること。包んで起動する形で終了コード・出力の順番・SIGPIPE を保つこと。状態ファイル（`.pid`・scratch の `.lane`・監督役の状態）を確かめた直後に FIFO へ差し替えても止まらないこと。`chk-run.sh` の出力と記録、`prepare-screen-qa.sh`、dry-run を持つ 6 つのランチャが、前からある FIFO・リンクを exit 2 で断り、確かめた後の差し替えでも止まらないこと。`logs` の名前そのものが FIFO・普通のファイル・行き先の無い symlink のとき、`prepare-screen-qa.sh` と本物の起動（`lanes_mark_start`）が exit 2 で理由を出し、`prepare-screen-qa.sh` は `logs` を作る時に外を指すリンクへ差し替えられても外へ書かないこと |
| `test-roles.sh` / `test-doctor.sh` | 4 構成の割り振り・入口の振り分け・構成に無い道具での停止・排他前の誤りの記録 / 起動前点検（未導入・未ログイン・API キーでのログイン・Gemini の端末サンドボックス） |
| `test-config-export.sh` | 設定ファイルの値が Python の部品と `chk-run.sh` まで届くこと・数値のキーの確かめ・Claude レビューのツール集合と固定の拒否の一覧 |
| `test-conf-isolate.sh` | テストを直接回しても `selftest.sh` や親のテストから回しても毎回、`selftest.sh` と共通の `env -i`＋一時 `HOME` で起動し直し、利用者の設定ファイル（`lanes.conf`）・環境変数・`BASH_ENV`・`~/.zshenv`・`.gitconfig`・git のシステム設定（`GIT_CONFIG_NOSYSTEM=1`、明示した `GIT_CONFIG_GLOBAL`・`GIT_CONFIG` は維持）・Gemini 未ログイン状態・Python バイトコード出力を持ち込まず、一時領域を作れないときは非 0 で止まり、`selftest.sh`（`--every-profile` を含む）が渡す構成値（`LANES_TEST_TOOLS`）と親のテストが渡す決まった制御値だけを保つこと。受け継いだ印や `HOME` の中の古い証票・無関係な生存中のプロセス番号・範囲外の番号があっても起動し直しを省かないこと。成功したら一時領域を残さず、77 か、親が `LANES_TEST_KEEP_TMP=1` を付けて起動した子の成功では、子が残した調査ログを消さないこと。指定したソケットの逃がし先は、リンクの絶対パスならそのまま、相対パスなら作業場所からの絶対パスで届くこと。ソケットの上限をバイト数で測り（日本語の場所でも）、`selftest.sh` が短いリンクの `TMPDIR` をソケット用に保ち、書込不可の `TMPPREFIX` からでも構成ごとのテストを全構成で回すこと。`selftest.sh` 自身の git が `GIT_CONFIG_NOSYSTEM=1` で動くことの確かめは、空の値・`0`・未設定の呼び出しが 1 回でもあれば赤にし（出力ではなく終了コードで判定）、その確かめの偽の `git` は `1` 以外の呼び出しで本物の git を起動しないこと。汚染環境・未ログイン偽 `HOME` の下で軽い実テスト 4 本を直接回して緑になり既存の `lanes/__pycache__/` を誤検出しないこと（重い実テストは冒頭検査と `selftest.sh` の実行に任せる） |
| `test-effort-override-note.sh` | 環境変数の effort が設定ファイル（無ければ既定）と違う値で勝っているときだけ、ランチャと `lanes-doctor.sh` が注意を出すこと。渡す値・子の環境は変えないこと |
| `test-record-model-effort.sh` | 6 種類のレーンの `.pid` にモデルと effort が残り、子の CLI に実際に渡した引数と同じこと（Gemini 実装は `.pid` だけ）。証跡に「モデル / effort」の行が 1 行あること。起動ごとに変えた値（環境変数・自分用の名前の変数）・空にした設定の書き方。行の増えた `.pid` を `lanes-status.sh` が読めること |
| `test-prompt-name.sh` | 7 つのランチャすべてで、指示書がそのランチャの書く・回転する記録（6 本の `logs/<label>.prompt.md`・`logs/<label>.dry-run.prompt.md`、`run-codex.sh` の `logs/<label>.last.md`、各ランチャ固有の `logs/<label>.*`、レビュー系列の記録など）と同じ実体のとき（リンク・循環リンク・`./` や `..`・大文字小文字違いの同一ファイル・引数の書き間違い併用・`--dry-run` を含む）、および渡した指示書が無い・普通のファイルでない（未作成の `logs/JOB.PID`・`logs/.LANES-RECORDS`・フォルダ・FIFO・壊れたリンクなど）とき、`.done` を含めファイルを 1 つも作らず・既存の記録も動かさずに理由を出して `EXIT:2` で止まり、`lanes-status.sh` は前の状態のまま（初回は `NONE`）であること。ぶつからない名前（`logs/<label>-brief.md`・`logs/<label>.notes.md`、`run-codex.sh` が書かない `logs/<label>.prompt.md`、親のリンクを先にたどる `brief.md → link/../logs/<label>.log` と `link/../logs/<label>.log` 直接指定）では実際の指示書を読んで今までどおり動くこと。守りを 1 つずつ外すと赤になること |
| `test-secret-deny.sh` | Claude・Gemini（実装・レビュー・QA）に渡す秘密出力の拒否一覧（Claude 実装 34 件・レビュー統合、Gemini 実装 `mcp(*)` + 29 件・レビュー 47 件、安全な形を巻き込まないこと、環境変数で上書きされず子へ export されないこと）と、6 つの雛形・結合プロンプト（full / delta・dry-run）の秘密規則、守りを外すと赤になること |
| `test-git-ctl-config.sh` | 共通 `config` の無害な `[branch "<名前>"]` 節の除外（`lanes_git_ctl_fingerprint`・`rvd_git_guard` 共通、名前なし `[branch]` 節や引用符内タブ入り非 `branch` 節の保持と他節への非干渉、先頭 BOM 単独節および同行継続行・ドットと引用の組み合わせ等の変則見出しでの同名重複検出）、シンボリックリンク経由の `gitdir`・`commondir` 参照先切り替え・リンク切れを `lanes_git_ctl_fingerprint` が `git` 実行前に検出すること（Claude レビューでリンク先が非数値 `core.abbrev` 等を含む管理フォルダへ切り替わっても `git` エラーや値を漏らさず固定名だけで止まることを含む）、パス末尾に改行を持つ管理フォルダ参照先の指紋区別と設定変更検出、`rvd_git_guard` での `gitdir`・`commondir` 参照先変更検出とパス非漏洩、4 ランチャ（Codex 実装・Codex/Claude/Gemini レビュー）すべてでの `.done` の `note` と標準エラーへの変更名出力・絶対パスと値の非漏洩（Claude の非数値 `core.abbrev` や 3 レビューランチャの `info/attributes` を含む）、`LANES_PY_FIXED` で固定した Python と非 UTF-8 の `LC_ALL` 環境での `full`・`delta` 両モードの指紋取得と完走、引数上限（`ARG_MAX`）を超える多数の hooks ファイルでの変更名算出、Claude・Gemini レビュー見張り停止時の `    > ` 応答転記（閉じていないコード囲みを含んでも `VERDICT: NEEDS_FIX` を維持） |
| `tests/test-install.sh` / `tests/test-no-private.sh` | 導入・アンインストール / 固有名・個人のパス・ID・鍵の形の機械検査（`LANES_PRIVATE_DENYLIST` で禁止語ファイルも指定可） |
| `tests/test-selftest-guard.sh` | テストの子の外から起こす同じリポの実在するほかの作業ツリー（改行入りパスを含む）の普通の操作（個人の git 設定を読まない環境での `git worktree add -b`・その作業ツリーでの commit・リモート追跡の ref の更新・共通の `info/` が無いリポでの初回を含む `git gc` などの片付け）では `selftest.sh` が緑のままで、キットのリポを書き換える偽テスト（commit・`GIT_DIR` 付きの `git init`・共通 config への無害でない節や余分なキーの追加・未保存の変更・中身だけの上書き・索引・枝の切り替え・checkout されていない枝や片付け忘れ `prunable` 作業ツリーおよび登録先が空フォルダに差し替わった作業ツリーの枝の移動や作成・タグ・stash・テストの一時領域の下〔大文字小文字違いの表記や `LANES_TEST_SOCKET_ROOT` 下に枝なしで足して親ごと消した場面を含む〕への worktree 追加・Git 読取成功のまま一覧からこの作業ツリーが欠けた場面〔消失判定を外すと見逃す対照つき〕および管理フォルダ消失・状態不明の作業ツリー項目・info/exclude・info/attributes・`info/refs` へのリンクや linked worktree 個別の既存の `gitdir/info/` 下での `info/refs` 追加と上書き・alternates・hooks（下のフォルダも）・`logs/`）で赤になること（テスト前の状態不明は exit 2）、`selftest.sh` と `lanes/_common.sh` の共通 config 判定が一致し片方だけ変えた写しでは正常終了のうえ狙った入力だけで不一致になり赤になること、`TMPDIR` がキットの中なら exit 2 になること、キットのリポを git が読めない（所有者の違う作業ツリー・その worktree・所有者の違う外側のリポの下に置いたキット・キットの `.git` が読めず外側の別のリポを見ている）なら「変化なし」と言わずテストを始めずに exit 2 になり、git の共通設定の `safe.directory` で許せば本当に比べて進むこと、リポの一部（キットの中のファイル・索引・hooks や共通 info のフォルダ・packed-refs）を読めないならテストを始めずに exit 2、テストの後に読めなくなったら赤になること、`.git` がどこにも無いキットでは最後の行が「変化なし」ではなく比べていないと出ること、追跡していたフォルダを同じ名前のファイルに置き換えた作業ツリーでも止まらずに比べること、python3 が無い PATH では「python3 が無い（キットの前提）」と出してテストを始めずに exit 2 になること、テストに見える `gh` が偽物であること |
| `tests/test-lint.sh` | 全シェルの構文・bash の shellcheck・Python の pyflakes。shellcheck が未導入なら省略して緑、`LANES_LINT_STRICT=1` で赤 |

テストはすべて `$LANES_SCRATCH` / `$TMPDIR` の中の使い捨て領域で完結します。PostgreSQL の試験は、入っているのに初期化・起動に失敗したら原因ログを残して FAIL にします（失敗を模擬する `test-cleanup-pg-failures.sh` だけ `LANES_TEST_PG_FAILURE_EXPECTED=1` で許可）。ソケット（PostgreSQL への接続口のファイル）も一時領域の中にだけ置き、`/tmp` などの外へは逃がしません。パスが 103 バイトを超えるときは、`LANES_TEST_SOCKET_ROOT`（許可された一時領域の中の浅いフォルダ）の下の専用フォルダに置きます（`selftest.sh` も直接実行も、指定があればそれを、無ければ元の一時領域の浅い場所を渡します）。それでも収まらなければ PG は起動せず、後片付け試験を最後まで走らせてから対象外（exit 77）と理由を出します（黙って緑にしません）。

## 16. 実装で踏んだ落とし穴（再発防止のメモ）
- `claude -p` の `--allowedTools` / `--tools` / `--disallowedTools` は値を何個でも取るので、直後に置いたプロンプトが食われる → `=` 形式にし、`-p` を最後に置き、プロンプトは stdin で渡す
- `codex exec` に位置引数でプロンプトを渡すと `-` / `---` 始まりの文書がオプション扱いされる → `-`（stdin）で渡す
- `git worktree remove --force` は ignore 済みの `.env*` も消す → 本体と `cmp` で一致しなければ止める
- `git diff` は staged を含まない → 退避 patch は `git diff --binary HEAD`
- `git ls-files` / `status --porcelain` は非 ASCII のパスをエスケープして出す → `-c core.quotePath=false`
- `git rev-parse --git-common-dir` は本体 checkout だと相対パス → `--path-format=absolute`
- `git ls-remote --heads origin <name>` は末尾一致 → `refs/heads/<name>` で完全一致
- `chk-run.sh` の入力の指紋にランチャの記録（`logs/` の直下）を入れると、`detach-run.sh` が起動ログ（`logs/launch.log`）をランチャより先に書くだけで記録と合わなくなり、本物の起動でだけ「使い回さない」になる（dry-run や手での問い合わせでは再現しない）→ ランチャの記録を指紋から外す。起動の経路を変えたら `test-review-reuse-launch.sh` のように本物の起動で確かめる
- ランチャの記録を**名前だけ**で指紋から外すと、ランチャが作っていない `logs/input.json` のような「記録に似た名前の入力」まで外れ、確認コマンドがそれを読む構成では、中身を失敗する内容に変えても古い成功の記録を使い回す → ランチャが書く前に台帳（`logs/.lanes-records`）へ持ち主を載せ、台帳に載っている持ち主の決まった名前だけを外す。ランチャが `logs/` に書く名前を足したら、`chk-run.sh` の `LANE_LABEL_SUFFIXES` に足すか、書く前に `lanes_records_claim` で載せる
- 子が書ける場所（`logs/` など）のファイルを、種別を確かめる前に普通に開くと、FIFO（名前付きパイプ）に置き換えられていたとき相手（読むなら書き手、書くなら読み手）が現れるまで `open` が返らず、後ろの種別の検査に届かない（台帳を読む `chk-run.sh` と、問い合わせを同期で呼ぶレビューの起動が止まった。`detach-run.sh` の起動ログも同じ形だった）→ `O_NOFOLLOW` に加えて `O_NONBLOCK` で開き、開いた後に `fstat` で普通のファイル（リンク数 1）かを確かめる。子へ渡す出力先は、確かめた後で `O_NONBLOCK` を外す。git は FIFO を未追跡・無視対象の一覧に出さないが、一覧を取った後・名前で「普通のファイル」と確かめた後に差し替えられうるし、`shutil.which` は実行できる FIFO も返す（`chk-run.sh` の指紋づくりが止まりえた）→ 指紋のために中身を読む所は、名前で確かめていても、全部同じ開き方（待たずに開き、開いた後の記述子で普通のファイルかを確かめる）の 1 つの関数を通す。書き手のいる FIFO を待たずに読むと中身が来ず（Python の `read` は `None` を返す）、デバイスは読み終わらないので、種別の確かめは省けない
- シェルの `>` と `sed` は、開く前に種別を確かめられないので、名前で「普通のファイル」「symlink でない」と確かめた後に FIFO へ差し替えられると、開くところで止まる（dry-run の指示書・画面 QA の準備・`chk-run.sh` の出力・`.pid` などの状態ファイルがそうだった）→ 書くところは `_common.sh` の `lanes_write_file`（`LANES_REGULAR_IO`。親のフォルダも `O_NOFOLLOW` で開き、待たずに開いた記述子で普通のファイル（リンク数 1）かを確かめてから、`O_TRUNC` でなく確かめた後に中身を空にする）、状態ファイルを読むところは `lanes_state_read` を通す。名前での検査は、理由をはっきり出すために残す。コマンドの出力を書くときは、部品がファイルを標準出力・標準エラーにしてコマンドを起動し直す形にする（`$!`・終了コードがそのコマンドのまま）。ただしシェルの関数を `&` で呼ぶと `$!` が関数を回すサブシェルになるので、裏で起動する所は部品を直に呼ぶ。Python は SIGPIPE を無視にして起動し、無視は起動し直した先へ引き継がれるので、起動し直す前に既定へ戻す。`{ … } > <path>` を `{ … } | lanes_write_file <path>` に替えるときは `||` で受けない（zsh は `||` の左のパイプの中で `set -e` を効かせないので、`{ … }` の途中の失敗（前置きを読めないなど）で止まらず、前置きを落とした指示書を書き切る）。そのままの形なら、今までどおり `set -e` で止まる
- 本体の「取り直し」（相手が生きている間だけ、少し待って何度か試す）をテストするとき、模擬の相手（確認コマンド）が先に終わると、本体は（正しく）取り直しを打ち切るので、試したい経路を通らずに赤になる。負荷のある時だけ・たまにしか起きない（`test-chk-regressions.sh` の開始時刻の取り直し）→ 模擬の相手を、本体が試したい所まで進んだ印（ファイル）が来るまで待たせる。待つ側だけに上限を置き、上限を超えたら分かる終了コードで終える。赤のときは、どの条件が外れたかを項目名に出す
- Mac の `python3` は、本物の前に入口を通ることが多い（Xcode の `/usr/bin/python3`・pyenv の shims など）。入口は本物を起動する前に環境変数を書き換える（Xcode: `MANPATH` の先頭へ通るたびに足す・`SDKROOT` などを足す / pyenv: `PYENV_DIR` に最初に通った場所を入れる・`PATH` の先頭に本物の場所を足す）。`python3` から見えた環境変数（`os.environ`）をそのまま子へ渡すと、子だけが呼び出し元と違う環境で動く。`detach-run.sh` がそうだったので、起動したランチャの問い合わせの指紋（環境変数が入る）が、親が `chk-run.sh` を回したときと合わず、本物の起動のたびに「使い回さない」になった → 呼び出し元の環境変数をパイプで受け取り、子にはそれを渡す。この不具合は、入口を一度通った後の環境（レーンの中など）から回すと隠れる（pyenv は一度通ると `PATH` の先頭が本物になり、そこから先は入口を通らない）。そのため、テストがレーンの中では緑、普段のシェルでは赤になった → 環境変数を照合する経路のテストは、通るたびに環境変数を書き換える偽の入口を PATH の先頭に置いて回す（`test-review-reuse-launch.sh` の 9）。`selftest.sh` は、レーンの中だけでなく普段のシェルからも回す
- `detach-run.sh` が切り離しに使う `python3` を `PATH` から選ぶと、起動する対象のリポジトリの仮想環境を有効にしたシェルから呼んだとき、対象の中の `python3`・`mkdir` や、作業場所・`PYTHONPATH` にある同じ名前のファイルが、呼び出し元の環境変数を持ったままランチャの中で動く。`PATH` から選んで「対象の中のものを除く」やり方は、場所の推量（起動ログ・作業場所・`.git` から対象を当てる）・パスの比較（リンク・`..`・末尾の `/`）・確かめる起動（候補を一度動かして実体を見る）が要り、場合分けが尽きなかった（直すたびに、足したコードに次の穴が出た）→ 決め打ちの絶対パス 2 つと空の環境（zsh の組み込み `exec -c`）・`-I -S` にした。名前で探さず、対象の場所を知らないので、場合分けが無い（12 章）。Apple の `python3` は、旗なしだとホームの下（利用者が書ける場所）にあるバイトコード（解釈済みのコード）の控えを読む（`-I` を付けると読まない）
- tmux は、サーバーがまだ無いと、最初に呼んだクライアントの環境変数をサーバーの既定にし、作業場所もそのまま持ち続け、`HOME`・`XDG_CONFIG_HOME` の場所の設定ファイル（コマンドを実行できる）を読み、`SHELL` を既定のシェルにする。ランチャから `tmux new-session` を呼ぶとき、呼び出し元の環境をそのまま渡すと、鍵が利用者のほかのウィンドウへ広がり、対象のリポジトリを指す値があれば、対象のファイルがサーバーの中で動く → 渡す環境変数は名前を挙げて作り（`HOME` は OS のユーザー情報から・`PATH` は決め打ち）、作業場所は `/` にする。コマンドは複数の引数で渡す（1 つの引数だと、既定のシェルを通る）。`TMUX_TMPDIR` のフォルダが無いと、tmux は既定の場所（利用者のサーバー）へ倒れるので、テストの tmux は `-S` で専用のソケットに固定する（12 章）
- 自分だけが読める権限（0700）で作った一時フォルダでも、その**名前**は、親のフォルダに書ける別の利用者が差し替えられる（親が、他人のものを動かせるフォルダのとき）。そこに置いたソケットでつなぐと、相手が別の利用者でありうる → つながった直後に、相手の利用者番号を OS に聞く（macOS・BSD は `getsockopt(0, LOCAL_PEERCRED)`、Linux は `SO_PEERCRED`。python3 は標準ライブラリの `socket` だけで取れる）。自分と違う・取れないときは、何も送らず・受け取らずに閉じる（12 章）
- 「読めなくなるまで読む」輪の中で子の終了を見ると、読み終わらない入力（`/dev/zero`・読むより速く増えるファイル）で、終了に気づけなくなる → 1 回に読む量を区切って、毎回、終了を確かめる。終わった後に流すのは、終わった時点の大きさまで。遅れすぎた分は省く（`detach-run.sh --tmux` の画面）
- テストで環境変数の名前を記録する包みの最初の一歩を `/bin/sh` や `python3` にすると、それ自身が足す名前（`/bin/sh`: `PWD`・`SHLVL`・`_` / Mac の python3: `LC_CTYPE`・`__CF_USER_TEXT_ENCODING`）が混ざり、「基準を引く」やり方では、検査対象が同じ名前を渡しても見分けられない → 環境を書き換えない入口（`/usr/bin/perl`）で、名前だけを先に控える。空の環境から呼んで、控えが空であることを用意の確認にする
- tmux は、接続先の指定（`-S`・`-L`）が 2 つあると後ろが勝つ。テストの包みが「専用の `-S` の後ろに、検査対象の引数をそのまま足す」形だと、検査対象が `-S` を付ける退行で、利用者のサーバーへ届く → 先頭の引数がサブコマンドであることを確かめてから呼ぶ（先頭がサブコマンドなら、後ろは全体の指定として読まれない）。テスト自身の呼び出しも同じ入口を通し、`-f /dev/null` を付ける（サーバーを立ち上げ直すと、利用者の設定を読むため）
- zsh のプロセス置換（`<( … )`）の子は、`exec` で乗り換えた先のプロセスの子として残る。乗り換えた先がすぐ終わるなら見えないが、居続ける（`detach-run.sh --tmux` の画面の中の親）と、終わったままの子が残り、読まない口の書き手は待ち続ける → 居続ける側で、使わない口を閉じ、終わった子を回収する
- Unix ドメインソケットのパスには長さの上限（macOS で約 100 バイト）がある。一時フォルダが深いと `bind` できない → 開いたフォルダへ移ってから、相対の名前で作る・つなぐ。ソケットで受け取った fd（開いたファイルの番号）は、何もしないと子へ受け継がれる
- `chk-run.sh` が「通ったのに記録しない」ときに何も出さないと、レビューの問い合わせが `no-record` になる理由が分からない（`.lanes/check.sh` に `exec zsh -f …` と書いただけで起きる。`exec` は引数のコマンドを起動する包みなので、仕様どおり記録しない）→ `record=no reason=…（理由）` を出す。確認コマンドの最後の行は `exec` を付けずに書く
- zsh: スクリプトの実行中に、閉じた stderr（`2>&-` で起動されたとき）へ `print -u2` すると、`|| true` を付けていてもそのシェルごと終了コード 1 で止まる（`zsh -c` では止まらない）→ 失敗の経路ではない案内（effort の上書きの注意など）は子シェル `( print -u2 … ) || true` の中で出す
- zsh: 関数内の `trap ... EXIT` は関数の終わりで発火する / 関数形式の `TRAPEXIT` は `$(...)` の子シェルの終了でも走る（`ZSH_SUBSHELL` で弾く）/ 関数内で `set -e` が発火すると `TRAPEXIT` は走らない（`TRAPZERR` も定義する）。ランチャは `TRAPZERR` と `TRAPEXIT` の 2 段で `.done` を書く
