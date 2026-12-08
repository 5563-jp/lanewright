---
name: review-loop
description: >-
  実装コミットの後や指摘修正の後に、実装レーンとレビューレーンの周回を回すときに使う。
  round ごとの full / delta 切り替え、重大度（P0〜P3）ごとの再レビュー規則、
  round 3 以降の P2 / P3 後回し、検証とビルドの分担を定める。
---

# 実装・レビュー周回（review-loop）

実装 commit（変更の記録）の直後、および指摘修正 commit の直後に PR（変更を統合するためのレビュー依頼）やマージへ進む前に実行する。レーン全体の基本運用は [lanes](../lanes/SKILL.md) と `<kit>/lanes/README.md` に従う。

## 役割と起動

- **実装・修正（`<kit>/lanes/run-impl.sh`）**:
  - `LANES_TOOLS`（設定ファイル `${XDG_CONFIG_HOME:-$HOME/.config}/lanewright/lanes.conf` の道具指定）に Gemini が含まれる構成では、Claude と Gemini（専用の worktree（Git で同じリポジトリから別ブランチを別フォルダに展開する仕組み）のみ）に振り分ける（Claude が主、仕様が固まった軽い作業を Gemini。迷ったら Claude）。モデルと effort（AI の思考の深さ設定）は設定ファイルと `<kit>/lanes/lanes.env` で管理する。
  - **Claude 固定（`--engine claude`）**: 決済・課金、認証・RLS（データベースの行単位のアクセス制限）、DB（データベース）・migration（構造の変更手順）、秘密値、公開判定、`.github/`、端末作業中心、重い設計判断、レビューで P0/P1（重大・高優先度の不具合）が出た修正、Gemini で 2 回続けて `NEEDS_FIX`（要修正）になった票。
  - **Gemini 優先（`--engine gemini --verify "<検証>" --allow-path <相対パス>`）**: 仕様が確定していて設計判断が要らない、目安 6 ファイル・400 行程度までの作業。開発サーバー・スクリーンショット・ブラウザ・ネイティブビルドが要る票は送らない。commit と push（リモートへの送信）はランチャ（レーンを起動・管理するスクリプト）が行う。
- **レビュー（`<kit>/lanes/run-review.sh`）**:
  - 構成の既定のレビュー役（`LANES_ROLE_REVIEW`）は、`LANES_TOOLS` に Codex が含まれる構成（`full` / `claude-codex`）では Codex（`run-codex-review.sh`）、含まれない構成（`claude-gemini` / `claude-only`）では Claude（`run-claude-review.sh`・別セッション・読み取り専用）。さらに `gemini` が含まれる構成（`full` / `claude-gemini`）では、設定 `LANES_REVIEW_GEMINI_PCT`（`0`〜`100`、既定 `0`）の割合または `--engine gemini` で読み取り専用の Gemini レビュー（`run-gemini-review.sh`）にも振り分けられる（詳細は `<kit>/docs/roles.md`）。
  - `run-review.sh` は ① `--engine codex|gemini|claude` の明示 → ② 同じ系列（label の末尾 `-r<N>` を外した名前）の前回のレビュー役を継続 → ③ `LANES_REVIEW_GEMINI_PCT` の割合で Gemini（`100` は毎回直接 Gemini を選ぶ。`1`〜`99` で実際に振り分けた起動だけ選んだ役を `logs/.<系列>.review-pick` に残し、割合が `1`〜`99` の呼び直しで引き継ぐ。`--dry-run` は保存しない） → ④ 構成の既定のレビュー役 の順で決める。**Gemini で実装したもの**（`--impl-engine gemini` または `logs/` の `.pid` に `lane=gemini`、実装の記録を読めず実装元が分からないものを含む）は Gemini でレビューせず、系列の前回が Gemini でも構成の既定の役へ切り替わる（`--engine gemini` は `EXIT:2`）。Gemini レビューは専用 worktree で `logs/` 以外の未 commit 変更・未追跡ファイルやサブモジュールが無いときだけ起動する。
  - label は全構成で `rev-<票>-r<N>` の形で同じ系列の頭を保ったまま round 番号を入れる。頭（系列名）を変えると別系列になり前回の記録（`.review-state`・証跡・前回のレビュー役・`.review-pick`）は引き継がれなくなるが、明示した番号（`--round N` や末尾 `-r<N>`）はリセットされずそのまま採用される（番号が `1` になるのは `--round`・label 末尾の番号・同じ系列の過去の記録（`.review-state`）の 3 つがすべて無いときだけ）。比較の起点は統合先ブランチ（`LANES_BASE_BRANCH`、既定 `develop`）か `--base`。
  - **レビューのモード（どの構成でも共通。仕組みは `<kit>/lanes/review-dedup.zsh`）**: 既定は `--mode auto`。初回は `full`（全体差分レビュー）、2 回目以降は、前回 `NEEDS_FIX`（要修正）の後は原則として前回レビューした HEAD（現在のブランチ先端のコミット）からの `delta`（増分レビュー。前回の未解決指摘は全件引き継ぐ）、前回 `CLEAN`（合格）の後は親の `chk-run.sh` の記録まで含めて再利用の条件が一致するときだけ `delta`（HEAD を進めて `chk-run.sh` を通し直すと検証の記録が変わるので `full`）、前回 `CLEAN` で同一 HEAD・条件一致なら省略（`skip-same-head`）を自動で選ぶ。`full` に戻る条件などの正本は `<kit>/docs/roles.md` の「モードの選び方」の表を参照。`--round N`・`--force` も使える。
  - **必須検証の使い回し**: 最終 HEAD で `<kit>/lanes/chk-run.sh` を通した後にレビューを回すと、ランチャが記録を問い合わせ（`chk-run.sh <worktree> --query`）、同じ中身で通っていればレビュアーに typecheck / lint / unit を回させない（`LANES_REVIEW_REUSE_CHECKS`。既定 1）。`chk-run.sh` とレビューは同じシェルから呼び、間に作業ツリーを変えない。確かめたことになるのは確認コマンドに入れた項目だけ。
  - **記録が残ったことを確かめてからレビューを起動する**: `chk-run.sh` の出力に `recorded=` が出ていること（`record=no` なら理由を先に解決する）。記録が無いレビューは、読み取り専用の中で検証を回せず「必須検証が未完了」の指摘で終わり、直しのレーンでは直せない。`LANES_REVIEW_REQUIRE_CHECKS=1` の構成では、記録を使えないレビューは起動の前に止まる（`EXIT:2`。理由を解決して `chk-run.sh` からやり直す。回せない事情がある起動だけ `--allow-missing-checks`）
- **共通ルール**:
  - 全レーンで MCP（AI ツールから外部サービスへ接続する仕組み）は使わない（ランチャが遮断する。プロンプトでも呼ばせない）。
  - 起動は `<kit>/lanes/detach-run.sh` 経由で行う（短いシェル＋`nohup` は使わない）。
  - 起動後 60 秒以内に `<kit>/lanes/lanes-status.sh <worktree> <label> --tail 20` を確認する。確認前に「起動した」と報告しない（`RUNNING` / `DONE` のときだけ「起動確認 OK」）。以後は `<kit>/lanes/lanes-watch.sh`（5 分ウォッチ）と `<kit>/lanes/lanes-watch.sh --check`（15 分チェック）で監視する。
  - 停止は `kill <ランチャPID>`（PID：プロセス識別番号）で行う。`FAILED` / `DEAD` で子プロセスが生存しているときだけ子を停止し、`RUNNING` / `STALLED`（停滞中）の子は直接 kill しない。

## VERDICT（合否判定）の規則

- 明示判定は独立行の `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` のときだけ採用される（コードフェンス・引用・表・番号付き・見出しの中は無効）。Claude・Gemini レビューは元の本文の最後の空でない行が飾りなしの `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` そのものでなければ `VERDICT: NONE`（`EXIT:3`）になり、Codex レビューは完了証明と本文から判定する。
- 出力の未完了・途切れ・「実施できませんでした」等の未実施文言は、指摘数より優先して `VERDICT: NONE`（`EXIT:3`、失敗）になる。
- Codex・Claude・Gemini のどのレビューも同じ共通の判定を使う。P0/P1/P2（P2 は中程度の指摘）が 1 件でもあれば、round 2 までは明示 `CLEAN` 行があっても `NEEDS_FIX` が優先される。3 回目（round 3）以降（`--round N`、label 末尾 `-r<N>`、または同じ系列の `.review-state` の前回 round + 1 で決まる）では、今回の本文に P2/P3 があれば先に `logs/<series>.followups.md` へ追記・保存し（Claude・Gemini は判定が `NONE` でないとき。`followups.md` があってもその回を通った証拠にはならない）、P0/P1 が 0 件・判定が `NONE` でなく必須検証の成功確認があるときに限り `VERDICT: CLEAN` で通す（`NEEDS_FIX` からの引き上げ時は `GATE: MERGE_WITH_FOLLOWUP`。下の「重大度ごとのルール」）。
- 前回 `NEEDS_FIX` の未解決指摘がある再レビューでは、モード（`delta` / `full`）によらず、コードフェンス・引用・表の外の独立行で全件解消を示す `RESOLVED_PREVIOUS_FINDINGS: YES`（同じ宣言の独立した `NO` 行や未閉鎖フェンスが無いこと）が出るまで原則 `CLEAN` にならない。例外は 3 回目（round 3）以降で今回も P0/P1 が 0 件・判定が `CLEAN`（今回の P2/P3 からの引き上げを含む）で必須検証の成功確認があり、かつ前回本文から数えた指摘が「P0/P1 が 0 件で P2/P3 が 1 件以上」（または前回に P0/P1 があっても独立行の `RESOLVED_PREVIOUS_BLOCKING: YES` で前回の P0/P1 全件解消が宣言され残りの P2/P3 が 1 件以上。読む規則は `RESOLVED_PREVIOUS_FINDINGS` と同じで、両方の宣言があるときは順序によらず全件解消を優先。重大度の印が 1 件も無い前回本文や止めの印 `last_blocking_previous=1` の記録〔途中の回で今回の本文自体が印無しの `NEEDS_FIX` だった記録や旧記録〕は宣言があっても解除しない）のときで、前回本文のうち認識できた P2/P3 の塊だけを `logs/<series>.followups.md` に保存して `CLEAN`（`GATE: MERGE_WITH_FOLLOWUP`、宣言で後回しにした回は証跡にも 1 行出力）で通す（前回の指摘が全件とも重大度不明のとき・今回の判定が `NEEDS_FIX` で重大度付きの指摘が 0 件のとき・P0/P1 を含み宣言が無いまたは残りの P2/P3 が 0 件のときは止まり、持ち越して `NEEDS_FIX` にした回は証跡に `- 前回の指摘を次の回へ持ち越す: <語>（<説明>）` と `.done` の `note` 末尾に `previous=<語>`〔`not-resolved` / `current-not-clean` / `previous-blocking` / `previous-unmarked`〕が出る。今回の本文や前回本文で重大度の無い指摘と `[P2]`/`[P3]` が混在して一部だけ読めたときは P2/P3 の塊だけが残って通るため、今回の本文と前回本文に重大度タグ無しの指摘が無いかも確認する）。
- レビュアーが作業ツリー・git 管理フォルダ・再利用の記録を書き換えた場合（Gemini レビューで禁止ツールや質問ツールが呼ばれた場合も含む）は `VERDICT: NEEDS_FIX`（`EXIT:4`）になる。

## 重大度（Severity）ごとのルール

1. **P0 / P1（重大 / 高）**:
   - Claude で修正し（Gemini には回さない）、**必ず**再レビューを回す。
   - P0/P1 が 0 件になるまで繰り返し、残っている間は PR やマージへ進まない。
   - 修正プロンプトには「指摘箇所だけでなく、同じ種類の問題を差分全体から探して横展開でまとめて直す」を必ず入れる。
   - 修正プロンプトには「指摘ごとに守りを足すのではなく、根の原因を減らす（範囲を絞る・既存の仕組みに乗せる・安全な側に倒す 1 か所の判定にまとめる）」も入れる。
   - **P0/P1 が減らないときは止める**: 今回の P0+P1 が 1 件以上あり、その件数が 2 回続けて前の回より減らない（例: 5 → 5 → 8）なら、次の修正レーンを起動しない。指摘の多くが前回の直しで足したコードに出ているか・起きにくい場面に偏っていないかを本文で確かめ、作りを単純にする案（範囲を絞る・既存の仕組みに乗せる・迷ったら安全な側に倒す）を付けて人に返す。系列（label）を変えて数え直さない。
2. **P2 / P3（中 / 軽微）**:
   - **1・2 回目（round 1・2）**: 指摘を横展開してまとめて修正し（Claude、または基準を満たせば Gemini の修正レーン `<label>-fix1`）、再レビューを回す。前回の記録が `<kit>/docs/roles.md` の「モードの選び方」の再利用条件を満たせば前回レビューした HEAD からの `delta` になり、満たさなければ `full` になる（例: 前回 P3 だけで `CLEAN` の後に親が `chk-run.sh` を通し直して検証の記録が変わったとき、比較起点や有効な `core.ignoreCase` が変わったとき、前回 Gemini レビューだった系列を Gemini で修正して構成の既定のレビュー役へ切り替わったときなど）。前回が `NEEDS_FIX`（P2 があった）なら未解決指摘も引き継ぐ（独立行で全件解消を示す `RESOLVED_PREVIOUS_FINDINGS: YES` が出るまで `CLEAN` にならない。Codex・Claude・Gemini のどのレビューでも共通）。
   - **3 回目（round 3）以降（どの構成でも）**: P0/P1 が 0 件で P2/P3 だけなら、修正周回を続けない。ランチャは今回の P2/P3 を先に `logs/<series>.followups.md` へ保存し（`followups.md` の存在だけでは通過の証拠にならない）、必須検証の成功確認があり前回の未解決指摘も解消済みか後回し対象（上の「VERDICT の規則」）であるときに限り `VERDICT: CLEAN`（`NEEDS_FIX` からの引き上げ時は証跡に `GATE: MERGE_WITH_FOLLOWUP`）で通すので、残件を課題管理ツールの後回し票として起票し、PR・マージへ進む（必須検証不足や、今回の判定が `NEEDS_FIX` で重大度付きの指摘が 0 件のとき、前回に P0/P1 があり `RESOLVED_PREVIOUS_BLOCKING: YES` が無いまたは残りの P2/P3 が無いとき・前回の指摘の重大度が全件読めないときは、周回の上限（下の 3.）の内は `GATE: FIX`、上限を超えた回は `GATE: ESCALATE` で止まり通らない。今回の本文や前回本文で重大度の無い指摘と `[P2]`/`[P3]` が混在して一部だけ読めたときは P2/P3 の塊だけが保存されて通るため、後回し票を起こす際に今回の本文と前回本文の取りこぼしも確認する。3 回目以降でも P0/P1 が残る場合は証跡が上限の内は `GATE: STOP_P0P1`、上限を超えた回は `GATE: ESCALATE` になり、上の 1. と下の 3. に従う）。
3. **周回の上限（どの構成でも）**: round が `LANES_REVIEW_MAX_ROUNDS`（既定 5）を超えて `CLEAN` にならなければ `GATE: ESCALATE`。修正レーンを起動せず、指摘の一覧を付けて人に「直して続けるか・締めるか」を聞く。締めるなら残りを `.lanes/accepted-limitations.md`（受け入れ済みの限界。次のレビューの指示書に必ず入り、当てはまる指摘は P0〜P2 にならない）か後回し票へ。周回の途中で新しい機能を足さない。
4. **仕様確認（S-*）**:
   - コードの欠陥ではないため、要件定義や仕様の判断へ回す。

**止まる合図のあとの締め方**: 止まる合図（上の 1. で P0+P1 が 2 回続けて減らないとき、または 3. の `GATE: ESCALATE`）が出たら、どの構成でも既定では修正レーンを起動せず、人に返して「直して続けるか・締めるか」を聞く。前もって「止まったら締める」と決めておいた場合は、止まる合図が出たら上限（`LANES_REVIEW_MAX_ROUNDS`）を上げず、修正レーンを起動せず、残りの指摘を別の票に切り出さない。残りの指摘を `.lanes/accepted-limitations.md` に、そのファイルの今の形（何が起きるか・なぜ受け入れるか・避け方）にそろえて書き、その変更を締める（PR とマージは、その案件のいつもの決まりどおり）。締めたら、何を受け入れたかを、決める人に一言伝える。

## 同じ確認を繰り返さない（full / delta とビルドの分担）

- **レビューのモード（何を読むか・全構成共通）**: `--mode full` を毎回指定しない（`--mode auto` が既定）。初回は `full` で比較起点からの全体を見、2 回目からは、前回 `NEEDS_FIX` の後は原則として前回レビューした HEAD からの `delta`、前回 `CLEAN` の後は親の `chk-run.sh` の記録まで含めて再利用の条件が一致するときだけ `delta` になる（新しい指摘は今回の差分の行と直接影響する箇所に限り、前回の指摘の解消確認には差分の外も読む）。前回 `CLEAN` で同一 HEAD・条件一致のときは再レビューしない（`skip-same-head`。やり直すときだけ `--force` を付け、理由を 1 行残す）。前回 `NEEDS_FIX` の後に同じ HEAD のまま再実行したときや、前回 `CLEAN` の後に親が `chk-run.sh` を通し直して検証の記録が変わったとき、比較起点・レビュー役・有効な `core.ignoreCase`（ファイル名の大文字・小文字を区別しない Git 設定）が変わったときなどは `full` に戻る（条件の正本は `<kit>/docs/roles.md` の「モードの選び方」の表を参照）。
- **親の確認の使い回し**: 親が同じ中身で `chk-run.sh` を通していれば、レビュアーは typecheck / lint / unit を回さない（ランチャが判断する。証跡に `必須検証: 親の chk-run の記録を使用` が出る）。記録が無ければ今までどおりレビューの中で回す。
- **ビルドと検証の分担**:
  - build（配布・実行用ファイルの生成）は、レビュー・修正レーン・マージ後 QA（品質確認）では回さない。レビューで省略してよいのは build だけ。
  - `LANES_BASE_BRANCH` へ入れる直前の最終 HEAD で `<kit>/lanes/chk-run.sh` を 1 回（同一 git tree（ファイル構成と中身の識別子）・同一 `input_fp`（環境や依存の指紋データ）なら自動省略、差分があれば部分省略せず全検証）と CI（自動テスト・ビルド）で担保する。
  - レビューでの検証は、full では typecheck（型の整合性確認）・lint（コード規約の確認）・unit（単体テスト）全件と、プロジェクトにあれば E2E（画面から裏側まで通して動かす全体テスト。`CI=1` で自前のサーバーを立てて完走）。delta では typecheck・lint 全体と差分に関係する unit、差分が画面・API に触れたときだけ該当の E2E（認証・決済・DB・CI 設定・環境変数に触れた差分は full と同じ全件へ格上げ）。E2E を完走できなかったときは事実の理由と未実施の範囲を書く（レビュー用テンプレート `<kit>/lanes/templates/claude-review-{full,delta}.md` と同じ）。
  - レビューの表は「build: 未実施（最終検証で担保）」が正当であり、成功行は `CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP` とする（親の chk-run の記録を使い回すレビューでは成功行は要らない）。typecheck・lint・unit の未実施や build の失敗は `CLEAN` 不可。変更がドキュメントやテストだけなら、修正レーンの検証は typecheck・lint・関係するテストだけでよい。
  - リリース用の枝も中身（git tree）が確認済みの `LANES_BASE_BRANCH` と同じなら確認をやり直さない。本番反映後の確認は HTTP 200（正常応答）と主要 1 画面だけでよい。

## 周回の流れ（Loop）

1. `<kit>/lanes/run-review.sh`（label `rev-<票>-r1`）→ `CLEAN` または `NEEDS_FIX`（＋重大度）
2. **P0 / P1 あり** → Claude で横展開修正 → commit → `rev-<票>-r2` で再レビュー（Gemini には回さない）
3. **P2 / P3 のみ** → round 1・2 なら Claude 修正（または基準を満たせば Gemini 修正）→ 再レビュー（前回の記録が `<kit>/docs/roles.md` の「モードの選び方」の再利用条件を満たせば前回 HEAD からの `delta`、満たさなければ `full`。前回が `NEEDS_FIX`（P2 があった）なら未解決指摘も引き継ぐ）。3 回目（round 3）以降のレビューで P0/P1 が 0 件かつ必須検証の成功確認等により `CLEAN`（`NEEDS_FIX` からの引き上げ時は `GATE: MERGE_WITH_FOLLOWUP`）になった場合は、修正周回を続けず `logs/<series>.followups.md`（および今回の本文・前回本文に重大度タグ無しの指摘が無いか）を確認して後回し票を起票し PR へ進む（Codex・Claude・Gemini のどのレビューでも共通）
4. **`CLEAN`** → 最終 HEAD で `<kit>/lanes/chk-run.sh` を 1 回 → push → PR 作成（`logs/<label>.evidence.md` を貼付、タイトルは `[ISSUE-123] ...`）→ CI 確認・マージ（必須チェックがあれば `gh pr merge <PR> --auto --merge --delete-branch`、無ければ `gh pr checks --watch --fail-fast` 後にマージ）。`main` へのリリース PR はユーザーの GO（実行許可）を待つ

## マージ後の次工程

- `LANES_BASE_BRANCH` へのマージが完了したら、[post-merge-qa](../post-merge-qa/SKILL.md)（`<kit>/lanes/after-develop-merge.sh <worktree> --apply`）へ進む。
