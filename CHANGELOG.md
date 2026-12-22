# Changelog / 変更履歴

このファイルには、利用者から見える変更を書きます。形式は [Keep a Changelog](https://keepachangelog.com/ja/1.1.0/) に沿い、版の付け方は [Semantic Versioning](https://semver.org/lang/ja/) に従います（1.0.0 になるまでは、0.x の中でも動きが変わることがあります）。

This file lists user-visible changes. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/) (behavior may change between 0.x releases before 1.0.0).

## [Unreleased]

### 直したこと / Fixed
- `lanes/_common.sh`（`lanes_parse_review`）・`lanes/README.md`・`README.md`・`README.en.md`・`lanes/tests/test-codex-verdict.sh`: Codex のレビュー本文が `VERDICT: CLEAN` で P0〜P2 が 0 件なのに、Codex の CLI が判定行の後ろへ自分で付ける指摘一覧（見出しは指摘が 1 件だけなら `Review comment:`、2 件以上なら `Full review comments:`）のせいで `VERDICT: NONE`・`EXIT:3`（`reason=no-verdict-in-body`）になり、同じレビューを回し直すしかなかった不具合を直した。完了の証明と本文の SHA-256 が一致し、判定行が本文全体で `VERDICT: CLEAN` の 1 行だけで、その後ろが決まった形の `P3` だけの一覧（`- [P3] <題> — <パス>:<開始行>-<終了行>` と、空白 2 個の字下げの普通の文の説明）で終わり、見出しが項目の数と合うときに限り `CLEAN` と認める（一覧に P0〜P2 があれば `NEEDS_FIX`。未完了・証明の不一致・レビュー不能の文言・閉じていないコードの囲み・判定行の矛盾・一覧ではない文章・重さを読めない項目、説明の中の囲み・引用・表・箇条書き・番号・見出し、一覧の中の `VERDICT:`・`CHECKS:`・`RESOLVED_PREVIOUS_`・括弧つきの P0〜P2、項目の数と合わない見出しは従来どおり通さない。`VERDICT: NEEDS_FIX` の後ろの一覧と、Claude・Gemini のレビューの判定は変わらない）（Issue #108）。`_common.sh` が `chk-run.sh` の指紋とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), `lanes/README.md`, `README.md`, `README.en.md`, and `lanes/tests/test-codex-verdict.sh`, fixed Codex reviews that said `VERDICT: CLEAN` with zero P0-P2 findings ending as `VERDICT: NONE` / `EXIT:3` (`reason=no-verdict-in-body`) because the Codex CLI itself appends a findings list (headed `Review comment:` for a single finding, `Full review comments:` for two or more) after the verdict line, which left re-running the same review as the only option. Such a review is now accepted as `CLEAN` only when the completion proof matches the body's SHA-256, the body contains exactly one verdict line that is literally `VERDICT: CLEAN`, and everything after it is a fixed-format list of `P3` findings (`- [P3] <title> — <path>:<start>-<end>` followed by plain-text description lines indented by two spaces) whose heading matches the number of findings. A P0-P2 finding in the list still yields `NEEDS_FIX`; incomplete runs, proof mismatches, review-unavailable wording, unclosed code fences, conflicting verdict lines, other prose, items without a readable severity, descriptions containing fences, quotes, tables, bullets, numbered items, or headings, lists containing `VERDICT:`, `CHECKS:`, `RESOLVED_PREVIOUS_`, or bracketed P0-P2 tags, and headings that do not match the number of findings are still not accepted, and lists after `VERDICT: NEEDS_FIX` as well as Claude and Gemini review verdicts are unchanged (Issue #108). Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

## [0.1.23] - レビューの件数で、重さごとのまとめの見出しと「なし」の印を指摘 1 件に数えない / Stop counting severity-grouping headings and "none" markers as review findings

### 直したこと / Fixed
- `lanes/_common.sh`（`lanes_parse_review`）・`lanes/README.md`・`lanes/tests/test-codex-verdict.sh`: レビュー本文の重大度ごとのまとめの見出し（同じか浅い見出し・`VERDICT:`・`----`・本文末尾までの範囲に、同じ重大度として数える別の行が 1 件以上ある見出し）と、「なし」を示す印（重大度の後ろが `なし`・`無し`・`該当なし`・`指摘なし`・`None`・`none`・`0 件`・`0件` と、順不同の高々 1 個ずつの句点および丸括弧注記〔内部の対の丸括弧を許容し半角・全角をそれぞれ対で判定〕・対になる強調の囲み〔入れ子の強調を印や区切りの直後と語尾で別々に閉じる形を含む〕だけの行）を指摘件数に数えず、後回し票（`followups`）の新しい塊も始めないように直した（見出し単独で書いた指摘や、異なる重さの子・「なし」の子しか無い見出し、コード囲み・引用・表・4 桁字下げの中にだけ例がある見出し、`_none(value)` のように識別子に付いた単独の `_`・`*` や対にならない丸括弧・強調、「なし」の語の後ろに別の文が続く行は従来どおり数え、見出し行と「なし」の行はどちらも直前の後回し塊をその行の手前で終える）（Issue #143）。`_common.sh` が `chk-run.sh` の指紋とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), `lanes/README.md`, and `lanes/tests/test-codex-verdict.sh`, stopped counting severity-grouping headings (headings whose span up to the next heading of equal or shallower depth, `VERDICT:`, `----`, or end of body contains at least one other counted finding of the same severity) and explicit "none" markers (lines where the text after the severity marker consists only of `なし`, `無し`, `該当なし`, `指摘なし`, `None`, `none`, `0 件`, or `0件` with at most one period and one balanced non-empty parenthetical note in either order—matching ASCII and full-width parentheses separately and allowing balanced nested parentheses—plus paired emphasis, including nested emphasis closed separately after the marker or separator and at the end) as findings and stopped starting deferred `followups` blocks from them, while continuing to count standalone heading findings, headings whose span only contains findings of different severities, "none" markers, or examples inside code fences/quotes/tables/4-column indents, identifier prefixes such as `_none(value)`, unmatched parentheses or emphasis, and lines where prose continues after the word, and ending any preceding `followups` block before both headings and "none" marker lines (Issue #143). Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

## [0.1.22] - 1.x で変えない約束（設定の名前・入口の引数・記録の形）を 1 枚にし、名前が変わったら赤になる契約テストを置く / Document the 1.x compatibility contract in one place and add a contract test that fails when promised names change

### 足したこと / Added
- `docs/compatibility.md`・`lanes/tests/test-compat-contract.sh`・`lanes/tests/compat-baseline.txt`・`.lanes/accepted-limitations.md`・`README.md`・`README.en.md`・`docs/README.md`: 1.x の間で変えない互換性の約束を「守るテストがあるものだけ約束する」原則で 1 枚にまとめた `docs/compatibility.md`（機械可読の `contract` 囲み全 7 種別〔`entry`・`setting`・`env`・`option`・`exit`・`record`・`internal`〕付き。設定キー 40 個と既存テスト対応の優先順位・利用者のコマンドへ渡す環境変数 4 個・利用者が直接呼ぶ入口 16 本とオプションおよび受け手〔Gemini 実装で `--engine gemini` が必須であることの明記を含む〕・全入口の正常終了 `0`〔`--dry-run` と `after-develop-merge.sh --apply --skip-qa` の注意を含み、非 `0` は正常な問い合わせもあるため入口別の表で読む原則〕と既存テストで守られた条件の終了コード・`.done` / `.pid` / 証跡見出し / `lanes-status.sh` 状態行の先頭語 / `lanes-watch.sh --until-wake` / `lanes-roles.sh --env` / `prepare-screen-qa.sh`〔`SCREEN_VERDICT: CLEAN` と `SCREEN_VERDICT: NEEDS_FIX`〕の最小記録語、および約束しない内部境界と現行コードに合わせた終了コード〔`detach-run.sh` の起動ログ種別ごとの扱いや標準エラー閉鎖時の `1` を含む〕・証跡・標準出力の参考表）を追加し、既存の約束行の消失を検知する写し `lanes/tests/compat-baseline.txt` と、入口の実行権限・設定の上書き保持・配列代入単位での委譲オプションの綴りと受け手の解釈・Python `ast` による `add_argument` と引数比較（その式が参照したモジュール直下の定数を含む）の解析・記録の語が読む側の使う先頭の形で残っていることの照合（内部関数名非依存）・`selftest.sh` 対象の既存テストファイル対応・未分類オプションや設定キーの逆向き検出を行う契約テスト `lanes/tests/test-compat-contract.sh` を追加した（Issue #121）。契約テストの役目は約束した名前が読む側の使う形でソースに残っていることの検査に絞り、片方の枝だけの書き換え・ブロック内の出力先変更・再監視通知の枝ごとの削除や終了コードの条件といった枝ごとの振る舞いは `selftest.sh` の振る舞いテストと人のレビューで確かめる限界として `.lanes/accepted-limitations.md` に記録した。
  / Added `docs/compatibility.md` (with machine-readable `contract` blocks using 7 fixed line kinds: `entry`, `setting`, `env`, `option`, `exit`, `record`, and `internal`) defining the 1.x public compatibility contract in one place under the rule that only test-backed items are promised—40 configuration keys and test-backed precedence rules, 4 environment variables passed to user commands, 16 executable public CLI entrypoints with their options and delegated receivers (including documenting that Gemini implementation runs require `--engine gemini`), exit code `0` across all entrypoints (noting `--dry-run` and `after-develop-merge.sh --apply --skip-qa` cleanup-only semantics, while non-`0` values are interpreted per entrypoint table rather than assumed to be failures) plus specific exit codes for conditions backed by existing behavioral tests, minimal machine-readable record tokens across `.done`, `.pid`, `evidence.md` headings, `lanes-status.sh` status-line leading words, `lanes-watch.sh --until-wake`, `lanes-roles.sh --env`, and `prepare-screen-qa.sh` (`SCREEN_VERDICT: CLEAN` and `SCREEN_VERDICT: NEEDS_FIX`), and reference tables of unpromised internal details, exit codes (including `detach-run.sh` launch-log file-type handling where character devices such as `/dev/null` are permitted, and exit `1` when `stderr` is closed), evidence lines, and shared-stdout outputs aligned with current code—together with `lanes/tests/compat-baseline.txt` to catch accidental removal of promised contract lines, `lanes/tests/test-compat-contract.sh` verifying executable bits, override-preserving config loading, assignment-unit forwarded flag spellings and receiver acceptance, AST-based Python flag extraction from `add_argument` and argument comparisons (including module-level constants referenced by those comparisons), reader-form leading-token matching independent of internal function names, `selftest.sh` behavioral test file backing, and unclassified new flags/keys, and links from `README.md`, `README.en.md`, and `docs/README.md` (Issue #121). Scoped the contract test to verifying that promised names remain in source in the form expected by readers, and documented in `.lanes/accepted-limitations.md` that per-branch mutations (such as changing a token in only one branch, redirecting a single statement inside a block, deleting one re-arm notification branch, or altering exit-code conditions) are covered by behavioral tests in `selftest.sh` and human review rather than shell string parsing.

## [0.1.21] - 前回の重い指摘が解消済みなら round 3 以降の後回しで締められるようにし、確認をレーンと同じ環境で回し、並べたレーンでの誤検知と親の python3 の取り違えをなくす / Let reviews close with deferred followups once earlier blocking findings are resolved, run checks in the same environment as lanes, and stop false alarms across parallel lanes and wrong parent python3 picks

### 足したこと / Added
- `lanes/_common.sh`（`lanes_parse_review`）・`lanes/review-dedup.zsh`・`lanes/run-codex-review.sh`・`lanes/run-claude-review.sh`・`lanes/run-gemini-review.sh`・`.lanes/accepted-limitations.md`: 前回 `NEEDS_FIX` の指摘を次の回へ持ち越して `VERDICT: NEEDS_FIX` にした理由が証跡と `.done` からすぐ分かり、また過去の回で `P0`/`P1` が出た系列でも解消済みなら round 3 以降の `P2`/`P3` 後回しを妨げないようにした（Issue #116）。
  (1) 前回 `NEEDS_FIX` で全件解消の宣言（`RESOLVED_PREVIOUS_FINDINGS: YES`）が無く、後回しにもせず次の回へ持ち越して `VERDICT: NEEDS_FIX` になったとき（前回記録の読み取り失敗・後回し票の保存失敗で `VERDICT: NONE` になった回は従来どおり除外）、証跡（`<label>.evidence.md`）に `- 前回の指摘を次の回へ持ち越す: <語>（<説明>）` を 1 行、`.done` の `note` の末尾に `previous=<語>` を出すようにした（レビュー本文の自由文は写さず、round 3 以降で後回しの前提を満たさない回でも `RESOLVED_PREVIOUS_BLOCKING: YES` の有無を先に見たうえで、上から順に最初に当たった固定の 4 語 `not-resolved` / `current-not-clean` / `previous-blocking` / `previous-unmarked` と語ごとの固定の日本語説明だけを `review-dedup.zsh` の 1 か所で決める）。
  (2) 前回の `P0`/`P1` だけをすべて解消し残りが `P2`/`P3` だけであることを示す新しい宣言 `RESOLVED_PREVIOUS_BLOCKING: YES` を追加し、リリース済みの全件解消宣言 `RESOLVED_PREVIOUS_FINDINGS: YES` と同じ読み方にそろえた（コードの囲み〔```` ``` ```` / `~~~`・字下げ幅 4 以上〕・引用〔`>` で始まる行〕・表〔`|` で始まる行〕の外にある、行全体が `<宣言の名前>: YES` または `<宣言の名前>: NO` の独立行だけを数え、1 件以上あってすべて `YES` かつ閉じていないコードの囲みが無いときだけ解消扱いとし、`VERDICT:` の行の位置や生の本文での名前の出現回数には結び付けない。両方の宣言があるときはそれぞれを別々に確かめ、順序によらず全件の解消を優先する）。round 3 以降で後回しの前提（今回の判定が `CLEAN`〔今回の印付き `P2`/`P3` 保存による昇格を含む〕・今回の `P0`/`P1` が 0 件・必須検証が `COMPLETE`・終了コード 0）を満たすときに残りの `P2`/`P3` の塊だけを `logs/<series>.followups.md` へ写して `VERDICT: CLEAN`（`GATE: MERGE_WITH_FOLLOWUP`）とし、証跡に `- 前回の指摘: P0/P1 の解消の宣言（RESOLVED_PREVIOUS_BLOCKING: YES）あり → 残りの P2/P3 を後回し票へ保存` を 1 行出すようにした（`.done` には `previous=` を足さない）。再利用の記録（`.<series>.review-state`）の `last_blocking_previous` は `P0`/`P1` 起因を `p0p1`（宣言で解除可）、重大度の印が無い本文・今回の本文自体が印の無い `NEEDS_FIX` となって過去の本文と連結される回・旧版の記録を `1`（宣言があっても解除しない安全側。今回自体が `CLEAN` で持ち越しだけが理由の回には付けない）に分けて保存し、前回に後回しにする `P2`/`P3` が 0 件のときは宣言があっても `NEEDS_FIX`（`not-resolved`）のままにする。引き継ぎの指示（`rvd_unresolved_note`）では行頭からそのまま独立した 1 行に `<宣言の名前>: YES` とだけ書き、例や説明の中で宣言の名前を書かないよう頼み、囲みの外と読まれる形で書式の例を書いた場合に宣言と読まれうる点は受け入れ済みの限界（`.lanes/accepted-limitations.md`）に記録した。`_common.sh` が `chk-run.sh` とレビュー再利用の条件に、`review-dedup.zsh`・3 つのレビューランチャ・`.lanes/accepted-limitations.md` もレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), `lanes/review-dedup.zsh`, `lanes/run-codex-review.sh`, `lanes/run-claude-review.sh`, `lanes/run-gemini-review.sh`, and `.lanes/accepted-limitations.md`, surfaced the carry-over reason when unresolved previous findings keep a review at `VERDICT: NEEDS_FIX` and allowed already-resolved `P0`/`P1` findings from earlier rounds to stop blocking round-3+ `P2`/`P3` deferral (Issue #116).
  (1) When a previous `NEEDS_FIX` is neither cleared by `RESOLVED_PREVIOUS_FINDINGS: YES` nor deferred to followups and results in `VERDICT: NEEDS_FIX` (excluding `VERDICT: NONE` on unreadable previous records or followup write failures as before), all three review launchers now emit `- 前回の指摘を次の回へ持ち越す: <token>（<description>）` in `<label>.evidence.md` and append `previous=<token>` to `.done` `note`, reading `RESOLVED_PREVIOUS_BLOCKING: YES` in round 3+ even when deferral prerequisites do not hold so the first matching fixed token among `not-resolved`, `current-not-clean`, `previous-blocking`, and `previous-unmarked` is chosen in priority order in one shared helper in `review-dedup.zsh` with fixed Japanese descriptions without copying free-form review text.
  (2) Added a new declaration `RESOLVED_PREVIOUS_BLOCKING: YES` using the exact same line-based rule as the released `RESOLVED_PREVIOUS_FINDINGS: YES` (counting only standalone lines outside code fences/4-column indented code, `>` blockquote lines, and `|` table rows whose entire line is `<NAME>: YES` or `<NAME>: NO`, accepting as `YES` only when at least one exists, all are `YES`, and no code fence is left unclosed—without tying recognition to the `VERDICT:` line position or raw mention counts; when both declarations appear, each is checked independently and full resolution takes precedence regardless of order). In round 3 and later, when deferral prerequisites hold (current verdict `CLEAN` including promotion after saving current tagged `P2`/`P3`, zero current `P0`/`P1`, required checks `COMPLETE`, and exit code 0), `rvd_previous_followups` ignores carried-over `P0`/`P1` counts, copies only the remaining `P2`/`P3` blocks to `logs/<series>.followups.md`, promotes the review to `VERDICT: CLEAN` (`GATE: MERGE_WITH_FOLLOWUP`), and writes `- 前回の指摘: P0/P1 の解消の宣言（RESOLVED_PREVIOUS_BLOCKING: YES）あり → 残りの P2/P3 を後回し票へ保存` to `<label>.evidence.md` (without adding `previous=` to `.done`). `.review-state` `last_blocking_previous` now distinguishes `p0p1` (`P0`/`P1`-blocked, clearable by the declaration) from `1` (unmarked body, current round itself being an unmarked `NEEDS_FIX` before concatenating with previous reports, or legacy record, never cleared by the declaration for safety while keeping `p0p1` when the current round itself is `CLEAN` and fails only due to carry-over), keeps `NEEDS_FIX` (`not-resolved`) when no `P2`/`P3` findings remain to defer, instructs in `rvd_unresolved_note` to write `<NAME>: YES` unadorned on its own standalone line from column 0 without mentioning declaration names in examples or prose, and records in `.lanes/accepted-limitations.md` that format examples written in constructs parsed as outside fences/quotes/tables (such as continuation lines or table rows omitting a leading `|`) can be read as declarations. Because `_common.sh` is part of the `chk-run.sh` fingerprint and `_common.sh`, `review-dedup.zsh`, the three review launchers, and `.lanes/accepted-limitations.md` are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

### 変えたこと / Changed
- `skills/review-loop/SKILL.md`・`skills/lanes/SKILL.md`・`lanes/README.md`: レビュー周回で止まる合図（今回の P0+P1 が 1 件以上あり、その件数が 2 回続けて前の回より減らない、または `GATE: ESCALATE`）が出たあとの進め方として、修正レーンを起動せず人に「直して続けるか・締めるか」を聞く既定の流れは残したまま、前もって「止まったら締める」と決めておく選択肢（上限 `LANES_REVIEW_MAX_ROUNDS` を上げず、修正レーンを起動せず、残りの指摘を別の票に切り出さずに `.lanes/accepted-limitations.md` へ今の形〔何が起きるか・なぜ受け入れるか・避け方〕にそろえて書き、その変更をいつもの決まりどおり締めたうえで何を受け入れたかを決める人に一言伝える）を `skills/review-loop/SKILL.md` に追記し、`skills/lanes/SKILL.md` と `lanes/README.md` から参照するようにした（止まる合図の決め方は変わらない）（Issue #127）。
  / In `skills/review-loop/SKILL.md`, `skills/lanes/SKILL.md`, and `lanes/README.md`, documented the pre-agreed "close on stop signal" option in `skills/review-loop/SKILL.md` alongside the existing default of stopping without launching a fix lane and asking a human whether to fix and continue or close whenever a review stop signal fires (the current round has at least one P0/P1 finding and the P0+P1 count has failed to decrease from the previous round two rounds in a row, or `GATE: ESCALATE`): when pre-agreed, keep `LANES_REVIEW_MAX_ROUNDS` unchanged, launch no fix lane, do not split remaining findings into separate tickets, record remaining findings in `.lanes/accepted-limitations.md` following its existing format (what happens, why it is accepted, and how to avoid it), close the change under the project's usual PR and merge rules, and briefly report what was accepted to the decision-maker—with one-sentence cross-references from `skills/lanes/SKILL.md` and `lanes/README.md` (stop-signal conditions themselves are unchanged) (Issue #127).
- `lanes/chk-run.sh`・`lanes/_strip-env.zsh`・`lanes/_common.sh`・`lanes/run-review.sh`・`lanes/review-dedup.zsh`・`lanes/lanes.env`・`lanes.conf.example`・`.lanes/accepted-limitations.md`: **確認の実行環境の変更**: `chk-run.sh`（通常実行と `--query` の両方）の公開入口は毎回必ず共通部品 `lanes/_strip-env.zsh` を通してレーンと同じ名前の環境変数（固定の 15 個・`LANES_STRIP_ENV_PINNED`・`LANES_STRIP_ENV_FILE` の一覧の名前）を外し、実際に外した名前だけを `LANES_STRIP_ENV_PINNED` で内部入口へ引き継ぎ、その後に起動設定（`BASH_ENV`・`ENV`）も消してから内部入口（`--_lanes-chk-internal`）へ移り、内部入口も引数で部品の場所や集合を受け取らず自分の `BASH_SOURCE` から `_strip-env.zsh` を読んで外すべき名前の集合（公開入口からの引き継ぎ名を足した集合）を求め直し、求め直した各名前が子に渡る（export された）環境変数として残っていないか（`/bin/bash` が非 export で作り直す `HOSTNAME` 等は除く）および `BASH_ENV`・`ENV` が残っていないかを関数で置き換えられない形で名前ごとに確かめて 1 つでも残っていれば止めるようにしたため、確認コマンド（`.lanes/check.sh`・`LANES_CHECK_CMD`）にはそれらの環境変数の値および `BASH_ENV`・`ENV` は渡らない（確認の中で要るなら `chk-run.sh` の外で回す。`BASH_ENV`・`ENV` は内部の `bash` と確認コマンドに渡さないため、確認の結果に関わらず指紋にも入れず、値が変わっても使い回す。環境変数の印や内部引数による除外省略は持たず、呼び出し元の `LANES_DIR` や `_lanes_` で始まらない一般の環境変数は確認コマンドの環境に残す）（Issue #114）。
  外す前とキット内部の処理はシェル組み込みと `/bin/zsh -f`・`/bin/bash` に固定し（`/` を含まない起動も扱い、`PATH` から補助コマンドを起動しない）、利用者の確認コマンド（`.lanes/check.sh` と `LANES_CHECK_CMD` の両方）は従来どおり外した後の `PATH` で見つかる `bash` で実行する。`LANES_STRIP_ENV_FILE` の設定誤り（非文字列・相対パス）・読取失敗（不在・普通のファイルでない・64 KiB 超過・権限なし）・外す対象の変数が `readonly` で外せないとき・除外集合の計算失敗（`LC_ALL` が読み取り専用など）・内部入口での未除外検出時は、回すときは理由を出して（値は出さず）確認コマンドを実行せずに exit 2 で止まり、問い合わせ（`--query`）は `reuse=no reason=state-error`（exit 1）で答える。あわせて、内部入口が求め直した外す名前の集合（固定の名前と今の一覧に公開入口が実際に外した名前を足し、値ではなく名前だけを名前単位で並べ替えて重複を除いた形）を位置引数で指紋計算に渡して入力の指紋に入れたため（成功記録 `passed.tsv` は従来の 8 列のまま）、一覧を書き換えた後や引き継ぎの外す名前が変わった確認・問い合わせでは（もともと指紋から除いている `SSH_AUTH_SOCK` などを足したときを含め）古い成功記録を使い回さない（固定の名前を一覧に重ねて書いても同じ集合として扱う）。`chk-run.sh` も同じ名前を外して指紋を計算するため、レビュー入口（`run-review.sh`）と必須検証の照合（`rvd_checks_query`）で外した値を戻す処理（および `_strip-env.zsh` の控え `LANES_SAVED_AUTH_ENV` と復元関数 `lanes_restore_caller_auth_env` / `lanes_with_caller_auth_env`）をやめ、`rvd_checks_query` は `/bin/bash` を起動する前のサブシェルで `BASH_ENV`・`ENV` も外して起動設定を一度も読ませずに照合するようにした（`run-review.sh` が外した名前を `LANES_STRIP_ENV_PINNED` で引き継いで外したままにする動きは維持）。前提が無くなった `startup-env` の分かれ道（`chk-run.sh --query`・`rvd_checks_query`・`rvd_checks_block`・`rvd_checks_reason_hint`）と `.lanes/accepted-limitations.md` の値復元前提の 2 項目を外し、代わりに①直接 `bash` で `chk-run.sh` を起動した最初の `bash` がスクリプト実行前に呼び出し元の `BASH_ENV` を読む限界、②`chk-run.sh`・レーン・レビューが動いている間に一覧（`LANES_STRIP_ENV_FILE`）を書き換えたときのずれを照合が見分けない限界（どれも動いていないときに書き換え、書き換えたら `chk-run.sh` を回し直す）、③`_lanes_` で始まる名前はキットの内部用（`chk-run.sh` の `_lanes_chk_*` など）であり呼び出し元が export していても確認コマンドに元の値のまま届くとは限らない限界の 3 項目を `.lanes/accepted-limitations.md`（および `docs/config.md`）に記録した。`_strip-env.zsh`・`_common.sh`・`chk-run.sh` が確認の指紋に入り、`_strip-env.zsh`・`_common.sh`・`review-dedup.zsh`（および `.lanes/accepted-limitations.md`）がレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / `lanes/chk-run.sh`, `lanes/_strip-env.zsh`, `lanes/_common.sh`, `lanes/run-review.sh`, `lanes/review-dedup.zsh`, `lanes/lanes.env`, `lanes.conf.example`, and `.lanes/accepted-limitations.md`: **Check environment change**: the public entry point of `chk-run.sh` (both normal runs and `--query`) now always loads configuration through the shared `lanes/_strip-env.zsh` helper, strips the same environment variable names as lanes (the fixed 15 names, names forwarded via `LANES_STRIP_ENV_PINNED`, and names listed in `LANES_STRIP_ENV_FILE`), forwards only the names actually stripped via `LANES_STRIP_ENV_PINNED` to the internal entry point, unsets `BASH_ENV` and `ENV` afterward, and transitions to `--_lanes-chk-internal`, while the internal entry point independently resolves `_strip-env.zsh` from its own `BASH_SOURCE` without trusting helper-path or set arguments and checks per name (in a way that cannot be shadowed by exported shell functions) that none of the recomputed target variable names (including names forwarded from the public entry point) remain exported to child processes (ignoring non-exported variables recreated by `/bin/bash` itself such as `HOSTNAME`) and that neither `BASH_ENV` nor `ENV` remains set, stopping if any remain, so check commands (`.lanes/check.sh` and `LANES_CHECK_CMD`) never receive those variable values or `BASH_ENV` / `ENV` (if a check needs them, run it outside `chk-run.sh`; because `BASH_ENV` and `ENV` are not passed to internal `bash` or check commands, they are omitted from the input fingerprint as well so changing their values still reuses records; no environment marker or internal argument skips stripping, and caller-exported `LANES_DIR` and non-`_lanes_*` general variables are preserved in the check command environment) (Issue #114).
  Pre-strip and internal kit helpers use shell builtins and pinned `/bin/zsh -f` and `/bin/bash` (including slashless invocations, without spawning `PATH` helpers), while user check commands (both `.lanes/check.sh` and `LANES_CHECK_CMD`) continue to run under the `bash` resolved from `PATH` after stripping. When `LANES_STRIP_ENV_FILE` is misconfigured (non-scalar or relative path), unreadable (missing, non-regular, > 64 KiB, or no permission), a target variable is `readonly`, computing the normalized stripped-name set fails (such as a `readonly` `LC_ALL`), or unstripped variables reach the internal entry point, normal `chk-run.sh` runs print the reason (never printing values) and exit with 2 without running the check command, while `--query` answers `reuse=no reason=state-error` (exit 1). In addition, the normalized set of stripped variable names recomputed at the internal entry point (the fixed names and current list plus the names actually stripped at the public entry point, names only, sorted and deduplicated per name, passed as a positional argument to the fingerprint helper while keeping `passed.tsv` at its existing 8 columns) is included in the input fingerprint, invalidating reuse on subsequent `chk-run.sh` runs and queries when list entries or forwarded stripped names change (including `SSH_AUTH_SOCK`, while treating duplicate fixed names in the list as the same set). Because `chk-run.sh` strips the same names before computing fingerprints, `run-review.sh` and `rvd_checks_query` no longer restore stripped values (removing `LANES_SAVED_AUTH_ENV`, `lanes_restore_caller_auth_env`, and `lanes_with_caller_auth_env` from `_strip-env.zsh`), and `rvd_checks_query` clears `BASH_ENV` and `ENV` in its subshell before invoking `/bin/bash` so startup files are never evaluated during kit queries (while keeping `LANES_STRIP_ENV_PINNED` forwarding from `run-review.sh` so stripped names stay unset). The `startup-env` branch (in `chk-run.sh --query`, `rvd_checks_query`, `rvd_checks_block`, and `rvd_checks_reason_hint`) and the two restoration-dependent entries in `.lanes/accepted-limitations.md` have been removed, replaced by three accepted-limitation entries in `.lanes/accepted-limitations.md` (along with `docs/config.md`): (1) invoking `chk-run.sh` directly via `bash` with `BASH_ENV` set causes the initial `bash` to read `BASH_ENV` before line 1 of the script (avoid by unsetting `BASH_ENV` before calling `chk-run.sh`), (2) editing `LANES_STRIP_ENV_FILE` while `chk-run.sh`, a lane, or a review is running can cause the names stripped at entry to differ from those re-read later without check-record queries detecting the mid-run edit (edit the list only when none are running, then re-run `chk-run.sh`), and (3) variable names starting with `_lanes_` (such as `_lanes_chk_*` in `chk-run.sh`) are reserved for kit internals and may not reach check commands unchanged if exported by the caller. Because `_strip-env.zsh`, `_common.sh`, and `chk-run.sh` are part of the `chk-run.sh` fingerprint and `_strip-env.zsh`, `_common.sh`, and `review-dedup.zsh` (plus `.lanes/accepted-limitations.md`) are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

### 直したこと / Fixed
- `selftest.sh`・`lanes/README.md`・`README.md`・`README.en.md`・`tests/test-selftest-guard.sh`: 同じリポジトリの実在するほかの作業ツリーでの普通の操作（`git worktree add -b`・その作業ツリーでの commit・push や fetch によるリモート追跡 ref の更新・上流枝の無害な `[branch "<名前>"]` 節の更新）で `selftest.sh` の前後比較が「キットのリポが変わった」と赤になっていたのを直した（Issue #123）。
  作業ツリー一覧は `git worktree list --porcelain -z`（NUL 区切り）で読み、`refs` はリモート追跡の ref（`refs/remotes/`）と前か後のどちらかで実在して状態を確認できたほかの作業ツリー（ディレクトリが `stat` でき `prunable` の印が無く `branch` 行を持ち、Git の場所の環境変数を外した `rev-parse` でその場所自身が同じ共通の管理フォルダを使う作業ツリーと確認できたもの。確かめられない枝は比較に残し、`branch` も `detached` も無い状態不明の項目はテスト前なら exit 2、後なら赤）が checkout 中の枝だけを比べないようにし（親をたどった実体 `st_dev:st_ino` でテストの一時領域の下と判定した作業ツリーや片付け忘れの `prunable` 作業ツリーの枝は除かず、この作業ツリー自身の枝・どこでも checkout されていない枝・タグ・stash は従来どおり比較）、`worktrees` はほかの場所の作業ツリーの増減は比べずこの作業ツリーの消失・テストの一時領域の下への作業ツリー作成・開始時に確認した一時領域がテスト後に読めなくなった場面を赤にし、`config` は共通の `.git/config` から `lanes/_common.sh` の `LANES_GIT_COMMON_CONFIG_PY` と同じ決まりで無害な `[branch "<名前>"]` 節（`remote` と `merge` だけ。両方の一致を `tests/test-selftest-guard.sh` で検証）を除いてから比べるようにした（`config.worktree` とほかの見張りはそのまま、一覧を読めない・無害か決められない形は従来どおり赤に倒す）。また、ほかの作業ツリーの commit や fetch で走る git の自動の片付け（`git gc` / `git update-server-info`）が共通の管理フォルダに書く通常のファイルの `info/refs` は比べず、共通の `info/` が無い状態と中身が `info/refs` だけの状態も同じに扱うようにした（フォルダの読み取り検査と `info/exclude`・`info/attributes`・`objects/info/alternates`・`hooks/` などは従来どおり維持）。あわせて `README.md`・`README.en.md`・`lanes/README.md` の前後比較の説明を新しい動きにそろえ、一時領域の外にあるほかの作業ツリーでの操作は別レーンの操作と区別できないため見逃す境界（各テストの git の隔離はリポの自動探索による誤操作を防ぐが別の作業ツリーを名指しした書き込みは止められないこと）と、キット自身をレーンで直すときの回避手順（レーンごとに別の clone から作業ツリーを分け、確認が回っている clone では `fetch` しない）を明記した。
  / In `selftest.sh`, `lanes/README.md`, `README.md`, `README.en.md`, and `tests/test-selftest-guard.sh`, fixed false-positive repository-mutation failures in `selftest.sh` when routine operations ran concurrently in other existing worktrees of the same repository (`git worktree add -b`, commits in those worktrees, remote-tracking ref updates from push or fetch, and harmless upstream `[branch "<name>"]` config updates) (Issue #123).
  Worktree lists are now parsed via NUL-delimited `git worktree list --porcelain -z`: `refs` ignores remote-tracking refs (`refs/remotes/`) and branches checked out either before or after the run in another verified existing worktree (whose directory `stat`s cleanly without a `prunable` marker, has a valid `branch` state, and resolves via `git rev-parse` with git-location environment variables cleared to a worktree sharing the same common git directory—keeping unverified branches in the comparison and failing closed, exit 2 before tests and red after, on entries lacking both `branch` and `detached`—while keeping branches of worktrees located under the test temporary directories as determined by walking parent directory `st_dev:st_ino` identities, stale `prunable` worktrees, the kit worktree's own HEAD and branch, branches not checked out anywhere, tags, and stashes in the comparison); `worktrees` ignores additions or removals elsewhere while still failing if the kit worktree disappears from the list, a worktree is created under the test temporary directories, or a pre-verified temporary root becomes unreadable or disappears after the run; and `config` strips only harmless `[branch "<name>"]` sections (`remote` and `merge` only, matching `LANES_GIT_COMMON_CONFIG_PY` in `lanes/_common.sh` and verified for parity in `tests/test-selftest-guard.sh`) from the shared `.git/config` before comparing (keeping `config.worktree` and all other guards unchanged and failing closed on unreadable or ambiguous states), while aligning `README.md`, `README.en.md`, and `lanes/README.md` with the new behavior, noting that mutations inside other external worktrees cannot be distinguished from concurrent lanes (per-test git isolation prevents accidental repository auto-discovery but cannot block explicit writes targeting another worktree), and documenting to create a separate clone per lane when developing the kit itself and not to run `fetch` in a clone while verification is running. In addition, `hooks` no longer compares the regular `info/refs` file written in the shared git directory by automatic git housekeeping (`git gc` / `git update-server-info`) triggered by commits or fetches in other worktrees and treats an absent shared `info/` directory the same as one containing only `info/refs` (still checking directory readability and comparing `info/exclude`, `info/attributes`, `objects/info/alternates`, `hooks/`, and non-regular entries as before).
- `lanes/chk-run.sh`: 作業ツリーかどうかの判定（`git rev-parse --is-inside-work-tree`）を呼び出しと同じシェルの変数 `inside` に代入していたため、呼び出し元が環境変数 `inside`（例: `inside=false`）を渡していたときに値が `true` へ上書きされて確認コマンドと指紋計算に渡っていた不具合を、判定をサブシェルに閉じて呼び出し元の `inside` を上書きしないように直した（git の成功と答えが `true` の両方を見る条件・文言・終了コード 2 は変わらない）（Issue #117）。
  / In `lanes/chk-run.sh`, fixed a bug where the working-tree check (`git rev-parse --is-inside-work-tree`) assigned to `inside` in the main shell and overwrote any caller-exported `inside` environment variable (such as `inside=false`) with `true` before running the check command and computing fingerprints; the check now runs inside a subshell so caller `inside` values pass through unchanged (still requiring both git exit 0 and `true`, with the same message and exit code 2) (Issue #117).
- テスト: `lanes/tests/test-review-reuse-launch.sh` の環境変数の場面を `chk-run.sh` が固定の除外名を外してから記録・照合する動きに合わせ、固定で外す名前（`ANTHROPIC_API_KEY`）を起動のときだけ外しても親の記録を使い回すことと、外す名前に入らない環境変数（`EXTRA_FOR_REUSE_TEST`）を記録のときだけ置いて起動時に外すと `input-changed` と一言が証跡に出て指示書と食い違わないことの両方を確かめるようにし、`lanes/tests/test-strip-env.sh` に残っていた値復元前提の見出しコメントも今の動きに合わせた（Issue #114）。
  / Tests: updated the environment-variable checks in `lanes/tests/test-review-reuse-launch.sh` to match `chk-run.sh` stripping fixed excluded names before recording and querying—verifying both that unsetting a fixed stripped variable (`ANTHROPIC_API_KEY`) only at launch still reuses the parent record and that setting a non-stripped variable (`EXTRA_FOR_REUSE_TEST`) only during recording reports `input-changed` with its hint in the evidence without conflicting with the prompt—and aligned remaining value-restoration section comments in `lanes/tests/test-strip-env.sh` with the current behavior (Issue #114).
- テスト: `lanes/tests/test-prepare-screen-qa.sh` の実行権限変更で `skip=same-tree` を使い回さない確かめが、指紋を先に自前で計算して旧 6 列の記録を書き `LANES_CHK_ENV_LOADED=1` で設定の読み直しを止める古い前提に頼っていたのをやめ、1 回目は本物の `chk-run.sh` を通して記録を作り、2 回目で `skip=same-tree`、実行権限を外した 3 回目で `check=126` になることを確かめる形に合わせた（Issue #114）。
  / Tests: updated the executable-permission invalidation check in `lanes/tests/test-prepare-screen-qa.sh` so that instead of precomputing fingerprints into a 6-column cache row and relying on the removed `LANES_CHK_ENV_LOADED=1` skip marker, it creates the record via a real initial `chk-run.sh` run and then verifies `skip=same-tree` on the second run and `check=126` after removing execute permission (Issue #114).
- `lanes/_common.sh`・`lanes/run-claude.sh`・`lanes/run-codex.sh`・`lanes/run-qa.sh`・`lanes/after-develop-merge.sh`・`lanes/cleanup-after-merge.sh`・`lanes/prepare-screen-qa.sh`: `PATH` の先頭に作業ツリー内（およびマージ後処理での本体 checkout 内）の仮想環境（`<worktree>/.venv/bin` など）がある端末で回したとき、親の補助処理が作業ツリー内の `python3` や `PYTHONPATH`・作業場所直下の同名モジュールを読んだり、サブフォルダ指定時・`GIT_WORK_TREE` 等の Git 参照先環境変数残存時・別 feature 指定時・管理フォルダ別置き構成時に実体確認で一度起動したりしていたのを直した（Issue #109）。
  除外範囲の最上位決定を `lanes_python_require` の中にまとめ、渡された各パスが実在フォルダなら Python を使わず Git だけ（問い合わせの中だけ `GIT_DIR`・`GIT_WORK_TREE`・`GIT_COMMON_DIR`・`GIT_INDEX_FILE`・`GIT_OBJECT_DIRECTORY`・`GIT_ALTERNATE_OBJECT_DIRECTORIES`・`GIT_NAMESPACE` を外した `git rev-parse --path-format=absolute --show-toplevel`。呼び出し元の環境は変えない）で求めたパス自身の最上位へ広げてから除外するようにしたため、`lanes_early_target` を先に呼ぶ通常の入口（`run-impl.sh`・`run-review.sh` 等）でも各直接入口でもサブフォルダから最上位が除外される（実在フォルダなのに最上位を求められないときは候補の Python を 1 つも起動する前に停止、不在時はその絶対パス。`logs/` 等の保存先は従来どおり）。上記の Git 参照先環境変数が 1 つでも設定されているときは、`lanes_python_root` の中で環境変数を付けたままの最上位と Git 管理フォルダも求め、問い合わせに失敗したときや外して求めた場所と一致しないときは候補の Python を起動する前（後片付けの退避や削除より前）に案内を出して停止する（同じ作業ツリーを指す `GIT_DIR` 付きでは従来どおり進む）。あわせて `lanes_python_pin` と `lanes_python_require` が複数の最上位を同時に除外できるようにし、`after-develop-merge.sh` では feature が残っていて `--main-checkout` が無い経路の本体を上記の Git 環境変数を外した `git worktree list --porcelain` の最初の項目で決め（最初の項目が `bare`・不在・同じリポジトリの作業ツリーと確かめられない〔`--git-common-dir` が feature と一致しない等〕ときは Python を選ぶ前に止めて `--main-checkout` を案内し、後続処理で本体として使う場所と Python 選択時に除外する場所を同じ値に統一）、feature と本体の両方の最上位を除外して一度だけ外部の `python3` 実体を選び `LANES_PY_FIXED` で子（`cleanup-after-merge.sh`・通常の `run-qa.sh`・`LANES_DETACH_QA=1` で切り離す `run-qa.sh`）へ引き継ぐようにした。さらに `after-develop-merge.sh` で feature が残っていて `--main-checkout` が指定されたときは、本体を自動で決められる配置では自動決定した本体と同じフォルダであることを必須とし、自動で決められない配置では共通管理フォルダの一致に加えて feature 自身と同じフォルダでないことを必須とした。同じ入口の中で一度固定した `LANES_PY` があるときに `lanes_python_require` が再び呼ばれたときは候補を起動し直さず、新しい最上位の外にあることだけを確かめる（中にあれば停止）。また、6 つの入口の該当する親の補助処理すべてを UTF-8 固定の隔離モード（`"$LANES_PY" -I -X utf8`）で動かし、`after-develop-merge.sh` の PR 情報解析（予備検索を含む）での文字コード読み取り・書き出しの誤り（`UnicodeError`）を空結果にせず停止するようにしたため、UTF-8 でないロケールの端末でも日本語の PR 題名・URL・QA 変更一覧・出力が化けず黙って「未特定」にならない。正しく設定された環境での出力・終了コード・記録の形と、作業ツリー外に `python3` が無いときの停止条件は変わらない。`_common.sh` が `chk-run.sh` の指紋とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh`, `lanes/run-claude.sh`, `lanes/run-codex.sh`, `lanes/run-qa.sh`, `lanes/after-develop-merge.sh`, `lanes/cleanup-after-merge.sh`, and `lanes/prepare-screen-qa.sh`, fixed parent helper calls that could invoke a virtual-environment `python3` inside the target worktree (or the main checkout during post-merge handling), load `PYTHONPATH` or working-directory modules, or probe an in-tree `python3` when a subdirectory was passed, when Git location environment variables such as `GIT_WORK_TREE` remained set, when a separate feature worktree was passed, or when the Git directory lived outside the main checkout (Issue #109).
  `lanes_python_require` now resolves each supplied path through `lanes_python_root` itself—expanding any existing directory to its own Git top-level directory via Git alone (`git rev-parse --path-format=absolute --show-toplevel` with `GIT_DIR`, `GIT_WORK_TREE`, `GIT_COMMON_DIR`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`, and `GIT_NAMESPACE` stripped only for that inquiry without altering the caller's environment)—so entry points calling `lanes_early_target` first (`run-impl.sh`, `run-review.sh`, etc.) as well as direct launchers all exclude the worktree top level even when given a subdirectory (stopping before launching any candidate Python if an existing directory cannot be resolved to a Git top level, and using the normalized absolute path when the directory is already absent, while keeping `logs/` and other output locations unchanged). When any of those Git location environment variables is set, `lanes_python_root` also queries the top level and Git directories with the environment variables left intact and stops with guidance before launching any candidate Python (and before any cleanup archiving or removal) if the query fails or does not point to the same directory (continuing as before when `GIT_DIR` points to the same worktree). `lanes_python_pin` and `lanes_python_require` accept multiple exclusion roots at once, and when the feature worktree still exists and `--main-checkout` is omitted, `after-develop-merge.sh` now determines the main checkout from the first entry of `git worktree list --porcelain` (with those Git location variables stripped) instead of the parent of `--git-common-dir`—stopping before probing any Python candidate and advising `--main-checkout` if the first entry is `bare`, does not exist, or cannot be confirmed as a worktree of the same repository (`--git-common-dir` matching feature), using the exact same path both as the main checkout and as the Python exclusion root—before selecting an external `python3` interpreter once across both the feature and main checkout top levels and forwarding it via `LANES_PY_FIXED` to child `cleanup-after-merge.sh` and `run-qa.sh` invocations (including detached QA under `LANES_DETACH_QA=1`). In addition, when the feature worktree still exists and `--main-checkout` is supplied to `after-develop-merge.sh`, layouts where the main checkout can be resolved automatically now require `--main-checkout` to match that resolved directory, while layouts where it cannot be resolved automatically accept a matching shared Git directory only if `--main-checkout` is not the feature worktree itself. Subsequent `lanes_python_require` calls within the same entry point no longer re-probe candidates once `LANES_PY` is pinned, verifying only that the pinned interpreter lies outside any newly supplied top level (stopping if inside). In addition, all updated parent Python helpers across the six entry points run with `"$LANES_PY" -I -X utf8` and `after-develop-merge.sh` stops on `UnicodeError` (including fallback PR searches) instead of turning decoding/encoding errors into an empty PR match, preserving Japanese PR titles, URLs, QA changed-file listings, and messages under non-UTF-8 locales. Output, exit codes, and record formats in properly configured environments, as well as failure behavior when no external `python3` exists, remain unchanged. Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/run-gemini.sh`: Gemini の実装レーンの必須検証（`--verify`）が変更を index へ入れる前に回っていたため、レーンが削除したファイルが `git ls-files` に残って一覧を辿るテストが `ENOENT`（`EXIT:7`）になったり、追加した新規ファイルが一覧から漏れたりしていた不具合を直した（Issue #80）。
  Git の参照先を変える環境変数（`GIT_INDEX_FILE`・`GIT_OBJECT_DIRECTORY`・`GIT_ALTERNATE_OBJECT_DIRECTORIES`・`GIT_DIR`・`GIT_WORK_TREE` など）が起動時にあれば、範囲検査・検証・commit で別の index やオブジェクトを指さないよう理由（変数名のみ）を出して `EXIT:2` で停止し、ステージと書き込み監査の Python は作業ツリー外で固定した実体の隔離モード（`"$LANES_PY" -I -`）で動かす。通常終了・異常終了からの救済検証とも、検証の前に保存時と同じ範囲検査と入れ方（`-c add.ignoreErrors=false`・`--literal-pathspecs`・NUL 区切りの `git add` で、追跡済みサブモジュールを除く作業ツリーにフォルダ以外として無い削除と削除されたサブモジュールは追跡済みだけを扱う `git add -u`、それ以外の新規・変更は `git add -A`）で許可範囲の変更を index へ入れてから `--verify` を実行し（無視設定に当たるフォルダ内の追跡済みファイルを削除して空のフォルダが残っても止まらず、検証前の時点で index に既に変更があるときや許可範囲に未追跡の入れ子のリポジトリがあるときは入れずに `EXIT:4` で停止し、利用者の `add.ignoreErrors=true` 設定でも読めないファイルが混ざれば部分的に入れずに停止）、検証成功後は従来どおり範囲・`.git` 入口・`HEAD` の再確認と最終ステージを経て commit するため、検証コマンドが許可範囲内を書き換えた差分も引き続き保存される（作業ツリーに差の無い追跡済みサブモジュールのステージ済み更新は再追加の対象から外し、起動時の `HEAD` で追跡されていたファイル（フォルダを除くそのパス自身）をレーンが削除し検証が同じ場所に作り直した場合は、保存直前の最終ステージでそのパスだけを `--force` で入れ直し、他の無視対象は入れない。ステージの前後で実際に index の項目が変わったパスが確認済みの対象と完全一致しなければ `EXIT:4` で停止する）。事前ステージが `git add` を始める前に前提違反で止まったときは既存の index に触れず、事前ステージが index へ書き始めた後または検証コマンドを起動した後に検証失敗・救済検証失敗・複数回の `git add` の途中失敗・一致確認失敗・検証後の `.git` 入口や範囲や `HEAD` の検査停止・`COMMIT_MSG.txt` 不備・commit 失敗・捕捉可能な途中終了（シグナル・`logs/` 差し替え検出による終了）などで commit しないで終わるすべての経路では、同じ後始末（`git read-tree HEAD`）を 1 回だけ呼び、起動時に確定した Git 管理領域と作業場所に対して `ORIG_HEAD`・`MERGE_HEAD` 等の目印や作業ツリーの変更はそのまま残して index だけを現在の `HEAD` と同じに戻す（失敗した回では検証コマンドが自分でステージした分も戻る点は、専用 worktree 前提・未保存変更時の次回起動拒否という理由とあわせて `.lanes/accepted-limitations.md` に記録した。戻しに失敗したときは値や中身を出さずに `note` と標準エラーへ 1 行記録する）。
  / In `lanes/run-gemini.sh`, fixed a bug where mandatory verification (`--verify`) in Gemini implementation lanes ran before staging changes into the Git index, causing `git ls-files`-based tests to fail with `ENOENT` (`EXIT:7`) on deleted files and to miss newly added files (Issue #80).
  If environment variables that redirect Git storage or the index (such as `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_DIR`, or `GIT_WORK_TREE`) are set at startup, the launcher now stops with `EXIT:2` printing only the variable names so scope checks, verification, and commit cannot target different indexes or object stores, and staging and write-audit helpers run with the pinned external Python interpreter in isolated mode (`"$LANES_PY" -I -`). Both normal runs and rescue verification after abnormal exits now stage allowed changes into the index before running `--verify` using the same scope check and `-c add.ignoreErrors=false` `--literal-pathspecs` NUL-delimited `git add` as final staging—using tracked-only `git add -u` for deletions (paths in the index other than existing tracked submodules that no longer exist as non-directories in the working tree, plus removed submodules, so deleting tracked files inside an ignored directory no longer fails when the empty directory remains) and `git add -A` for additions and modifications (stopping with `EXIT:4` without staging if the index already has changes beforehand or if an untracked nested Git repository is present within the allowed scope, and preventing partial staging of unreadable files even when `add.ignoreErrors=true` is configured)—and after verification passes still re-check scope, the `.git` file, and `HEAD` and re-stage before committing so allowed edits made by the verification command continue to be included (already-staged updates to tracked submodules with no working-tree diff are excluded from re-staging; when a file—not a directory—tracked in the starting `HEAD` is deleted by the lane and recreated at the same path during verification, final staging re-adds only that path with `--force` while still excluding other ignored files; if the set of paths whose index entries changed before and after staging does not exactly match the confirmed target set, the launcher stops with `EXIT:4`). If pre-verification staging rejects changes before starting `git add`, any existing index entries are left untouched; once pre-staging starts writing to the index or the verification command launches, on every non-committing exit path—verification failure, rescue verification failure, mid-pass failure across multiple `git add` calls, post-stage mismatch, post-verification `.git`, scope, or `HEAD` failure, missing/invalid `COMMIT_MSG.txt`, commit failure, and catchable early exits (signals and `logs/` tamper checks)—a single shared cleanup (`git read-tree HEAD`) runs once against the Git directory and worktree pinned at startup to reset only the index back to the current `HEAD` while preserving markers such as `ORIG_HEAD` and `MERGE_HEAD` and leaving working-tree changes intact (that entries staged by the verification command itself are also reset on failed runs is recorded as an accepted limitation in `.lanes/accepted-limitations.md`, given dedicated per-lane worktrees and startup rejection of unsaved changes; if resetting fails, a single line is logged to `note` and stderr without printing values or file contents).
- `lanes/_common.sh`（`lanes_git_ctl_fingerprint`・`lanes_git_ctl_changed`・`LANES_GIT_COMMON_CONFIG_PY`）・`lanes/review-dedup.zsh`（`rvd_git_guard`）・`lanes/run-codex.sh`・`lanes/run-codex-review.sh`・`lanes/run-claude-review.sh`・`lanes/run-gemini-review.sh`: 同じリポジトリで複数の worktree を並べて動かしているとき、別の作業の `git worktree add -b`・`git push -u`・マージ後の枝削除で共通の `config` に上流枝の `[branch "<名前>"]` 節が追加・削除・変更されると、無関係なレビューや Codex 実装が制御ファイル変更として `EXIT:4` で止まっていた不具合を直した（Issue #86）。
  `lanes_git_ctl_fingerprint` と `rvd_git_guard` の両方で同じ 1 か所の Python 部品を使い、`git` を呼ばずに共通の `config` から無害な `[branch "<名前>"]` 節（見出しがその形だけの単一行で先頭 BOM 無し・節名にタブ等の制御文字を含まない・古い `[branch.<名前>]` やドットと引用の組み合わせでない・中のキーが大文字小文字を問わず `remote` と `merge` だけ・`remote` の値が同じ `config` に `[remote "<その名前>"]` の節がある `/` と `:` を含まない名前・`merge` の値が `refs/heads/` で始まる形）だけを除いた残りを比べるようにした（`rvd_git_guard` と `lanes_git_abs_dir` では `git rev-parse` の出力区切りの改行 1 個だけを除いてパス末尾の改行も比較に残し、`gitdir` と共通管理フォルダの参照先パスから求めた指紋も比較項目に残して参照先だけが変わったときも見逃さず固定名 `gitdir`・`commondir` だけで知らせる）。`branch.sort` などの名前なしの `[branch]` 節や、引用符付きの節名にタブ等を含む `branch` でない節（`[gui "…"]` など）はそのまま比べつつ他の名前付き節の除外判定には影響させず、除外できるかの判定と同名の節が存在し得るかの判定を分けて、先頭 BOM 付き（単独節でも除かない）・見出しと同じ行の継続行・ドットと引用を組み合わせた見出し（`[branch.foo "bar"]` など）・制御文字入り `[branch]` 見出し・1 行複数見出し・孤立 `\r`・継続行・引用符内の改行・行末コメント・余分なキーなど迷う形はその節を除かないうえに同名の候補節も除かない（`core.*`・`alias.*`・`include`・`[remote "…"]`・コメント・名前なしの `[branch]` 節・非 `branch` 節・除かなかった `branch` 節は今までどおり 1 バイトでも変われば止まる）。あわせて、`lanes_git_ctl_fingerprint` が現在の `.git`・`commondir`・シンボリックリンクを `git` なしでたどった参照先と起動前に確定した場所との一致も確かめるようにし、`run-claude-review.sh` でも子の終了直後・`git` を 1 回も呼ぶ前にこの比較を行うことで、シンボリックリンク経由の管理フォルダが `core.abbrev` の非数値など壊れた設定を持つ先へ切り替わったりリンク切れになったりしても、設定値を含む `git` のエラー文を出さずに `EXIT:4` で停止するようにした。`lanes_git_ctl_fingerprint` で止まる 4 つのランチャ（`run-codex.sh`・`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh`）と `rvd_git_guard` で管理フォルダの変更を検出するレビューランチャ（`run-claude-review.sh`・`run-codex-review.sh`・`run-gemini-review.sh`）のすべてで、`.done` の `note` と標準エラーに変わった項目の固定名（`.git`・`commondir`・`gitdir`・`gitdir の config`・`config.worktree`・`共通の config`・`hooks/…`・`info/attributes`・`refs/tags`・`stash` のどれか）だけを出して作業ツリーや管理フォルダの絶対パス・中身・値・キーや節名は出さない。指紋一覧には純 ASCII の英数字識別子と指紋だけを流して `lanes_git_ctl_changed`（標準入力渡しで `hooks/` 配下のファイルが多くても `ARG_MAX` を超えない）で UTF-8 の表示名に変換し、シェルの変数展開の波括弧化と Python 補助出力の UTF-8 バイト書き込みをそろえたため、`LC_ALL` が UTF-8 でない環境でも `full`・`delta` の両方が最後まで完走する。また、`run-claude-review.sh` と `run-gemini-review.sh` が見張りの制御ファイル検出で止まったときは、実行の記録（原本 `.json`）の最後の応答本文があれば閉じていないコード囲みがあってもログ末尾の判定を壊さないよう `git` を呼ばずに共通の `lanes_quote_last_response` で各行の頭へ `    > ` を付けて `.log` に残すようにした（終了コード `EXIT:4` と判定 `VERDICT: NEEDS_FIX` は変わらず、本文が取れないときは写さずに進む）。`_common.sh` が `chk-run.sh` の指紋とレビュー再利用の条件に、`review-dedup.zsh`・`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh` もレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_git_ctl_fingerprint`, `lanes_git_ctl_changed`, `lanes_quote_last_response`, and `LANES_GIT_COMMON_CONFIG_PY`), `lanes/review-dedup.zsh` (`rvd_git_guard`), `lanes/run-codex.sh`, `lanes/run-codex-review.sh`, `lanes/run-claude-review.sh`, and `lanes/run-gemini-review.sh`, fixed a bug where concurrent worktrees in the same repository running `git worktree add -b`, `git push -u`, or post-merge branch deletion updated upstream `[branch "<name>"]` sections in the shared `config` and caused unrelated reviews or Codex implementation runs to abort with `EXIT:4` (Issue #86).
  Both `lanes_git_ctl_fingerprint` and `rvd_git_guard` now share a single Python helper (without invoking `git`) that strips only harmless `[branch "<name>"]` sections from the shared `config` before comparing—specifically sections whose header is a standalone `[branch "<name>"]` line without a leading UTF-8 BOM or control characters such as tabs in the branch name (not the legacy `[branch.<name>]` syntax or combined dot-and-quote headers), whose only keys (case-insensitively) are `remote` and `merge`, where `remote` matches an existing `[remote "<name>"]` section in the same `config` containing neither `/` nor `:` and `merge` starts with `refs/heads/` (`rvd_git_guard` and `lanes_git_abs_dir` strip only the single output-delimiter LF from `git rev-parse` so trailing newlines in directory names remain distinct, and `rvd_git_guard` retains path digests for `gitdir` and the shared git directory so target-path swaps are still caught while reporting only the fixed names `gitdir` and `commondir`). Unsubsectioned `[branch]` sections (such as `branch.sort`) and non-`branch` sections with tabs or other control bytes in quoted subsection names (such as `[gui "…"]`) are compared verbatim without disabling exclusion of named branch sections, and droppable-section checks are separated from same-name collision checks so headers with a leading BOM (even when standalone), same-line value continuations, combined dot-and-quote headers (such as `[branch.foo "bar"]`), control bytes in `[branch]` subsection names, multiple headers on one line, bare `\r`, line continuations, newlines inside quotes, inline comments, or extra keys are never stripped and also prevent stripping any same-named candidate section (any single-byte change to `core.*`, `alias.*`, `include`, `[remote "…"]`, comments, unsubsectioned `[branch]` sections, non-`branch` sections, or non-excluded `branch` sections still stops the run). `lanes_git_ctl_fingerprint` now also traces current `.git`, `commondir`, and symlink targets without invoking `git` and verifies that they still resolve to the pre-launch directories, and `run-claude-review.sh` runs this check immediately after the child exits before calling `git` (stopping with `EXIT:4` without printing `git` error messages containing config values even when a symlinked git directory switches to an unreadable config such as non-numeric `core.abbrev` or breaks). Across all four launchers stopping on `lanes_git_ctl_fingerprint` (`run-codex.sh`, `run-codex-review.sh`, `run-claude-review.sh`, and `run-gemini-review.sh`) as well as review launchers detecting `rvd_git_guard` changes (`run-claude-review.sh`, `run-codex-review.sh`, and `run-gemini-review.sh`), `.done` (`note`) and stderr report only the fixed item name (`.git`, `commondir`, `gitdir`, `gitdir の config`, `config.worktree`, `共通の config`, `hooks/…`, `info/attributes`, `refs/tags`, or `stash`) without printing worktree or git directory absolute paths, contents, values, keys, or section names. Fingerprint lists carry only ASCII hexadecimal identifiers and digests over stdin to `lanes_git_ctl_changed` (avoiding `ARG_MAX` on large `hooks/` trees and emitting UTF-8 labels only when formatting names), and braced shell parameter expansions together with UTF-8 byte stdout writes in Python helpers allow both `full` and `delta` runs to complete end-to-end under non-UTF-8 `LC_ALL` locales; when `run-claude-review.sh` or `run-gemini-review.sh` stops on the control-file check, `lanes_quote_last_response` prefixes each line of the final response body from the protected `.json` record (if available) with `    > ` in `.log` without invoking `git` so even unclosed code fences cannot corrupt the trailing `VERDICT: NEEDS_FIX` line (keeping `EXIT:4` and `VERDICT: NEEDS_FIX`, and proceeding without copying if unavailable). Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, and `review-dedup.zsh`, `run-codex-review.sh`, `run-claude-review.sh`, and `run-gemini-review.sh` are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/cleanup-after-merge.sh`（`stop_scratch_pg`）: 一時 PostgreSQL の停止（`pg_ctl stop -m fast -w`）が `postmaster.pid` の消失時点で 0 で戻った直後、機械が混んでいるとプロセス自身の終了・回収が終わる前に単発の生存確認が走って「実体または停止を確認できない」（終了コード 7）で後片付けや確認の通しテストが偶然止まることがあったのを直した（Issue #85）。
  `pg_ctl stop -w` が成功したあと、同じプロセス番号が消え（`ProcessLookupError`）、かつ `postmaster.pid` が無いままであることを短い間隔で最大 10 秒待つようにした。上限まで待っても同じ番号が残っている場合（止まらないプロセス・別プロセスへの番号再利用を含む）、待機中または番号消失後に `postmaster.pid` が再出現した場合、権限・照会エラーや `pg_ctl` 自身の失敗時は、今までどおり追加の停止要求も削除もせずに終了コード 7 で止まり、実体照合の条件や文言も変わらない。
  / In `lanes/cleanup-after-merge.sh` (`stop_scratch_pg`), fixed a race where post-merge cleanup (and verification test runs on busy machines) could sporadically stop with exit code 7 ("cannot verify PostgreSQL identity or shutdown") right after `pg_ctl stop -m fast -w` returned 0 upon `postmaster.pid` removal before the server process itself had finished exiting and being reaped (Issue #85).
  After `pg_ctl stop -w` succeeds, cleanup now polls briefly for up to 10 seconds until the PID disappears (`ProcessLookupError`) while confirming `postmaster.pid` remains absent. If the PID still exists after the timeout (including an unstopped process or immediate PID reuse), if `postmaster.pid` reappears during the wait or after the PID disappears, or on permission/lookup errors or `pg_ctl` failure, cleanup still stops with exit code 7 without sending extra signals or deleting files, keeping all identity checks and messages unchanged.
- テスト: `lanes/tests/test-scratch-pg-stop.sh` で、遅延終了と待機中の `postmaster.pid` 再作成の場面を後片付けの初回の生存確認と同期させ、待機時間を 0 にした場面では待機処理を呼んでいないことも確かめるようにし、独立した検証ごとに偽プロセスを作り直し、偽プロセスの後始末を終了指示ファイルと `wait` のみに絞り、中断時にも別セッションの後片付けプロセスグループを停止・回収してから一時領域を消すようにした（Issue #85）。
  / Tests: in `lanes/tests/test-scratch-pg-stop.sh`, synchronized the delayed-exit and mid-wait `postmaster.pid`-recreation checks with cleanup's initial liveness check, verified that the zero-wait check invokes no sleep wait, recreated the fake server process per independent check, restricted fake-process cleanup to exit-file signaling plus `wait`, and ensured interrupted runs also terminate and reap the separate-session cleanup process group before removing temporary directories (Issue #85).

## [0.1.20] - 外す環境変数を一覧のファイルで足せるようにし、レーンの AI が秘密を画面へ出しにくくし、指示書の名前のぶつかりで記録を壊さない / Strip extra environment variables listed in a file, keep lane AIs from printing secrets, and stop prompt-name collisions from clobbering records

### 足したこと / Added
- `lanes/lanes.env`・`lanes/_strip-env.zsh`・`lanes/_common.sh`・`lanes/run-review.sh`・`lanes/lanes-doctor.sh`・`lanes/chk-run.sh`・`lanes/review-dedup.zsh`: 自分のシェルにある独自の鍵の名前を AI のレーンへ渡さずに済むよう、起動時に外す環境変数の一覧ファイル（絶対パスのみ）を指す設定 `LANES_STRIP_ENV_FILE` を足した（既定は未定義時のみ空文字列を入れ今までどおり固定の 15 個だけ。勝つ順番は環境変数 > 設定ファイル > 既定の空。正しい絶対パスなら `readonly` でもそのまま使え、`lanes.env` では export しない）（Issue #105）。
  固定の 15 個（とレビュー入口が `LANES_STRIP_ENV_PINNED` で引き継いだ名前）は共通部品 `lanes/_strip-env.zsh`（`_common.sh` の先頭、および `python3` が使えないときの `lanes-doctor.sh` も通る）で `lanes.env` を読む前に外し、`lanes.env`（`LANES_CONF`）は関数の外のトップレベルで読んで読み込み失敗を打ち消さずそのまま返し（`LANES_DIR` が空・未設定で `_common.sh` や `_strip-env.zsh` を読んだときは読み込まれたファイル自身の置き場所を使い、設定されていればその値を使って不在時などの失敗もそのまま返す）、一覧ファイルは `lanes.env` を読んだ直後に外部コマンド（`python3` など）を起動せず zsh 組み込み（`zsh/system` の `sysopen -r -o nonblock`・`zsh/stat` の `zstat -f`・`sysread`、上限 64 KiB）で 1 回だけ非閉塞に普通のファイルとして読む。1 行 1 名（`#` からコメント・前後の空白と空行は飛ばす）のうち `^[A-Z_][A-Z0-9_]*$` に合わない行・守る名前（`PATH`・`HOME`・`USER`・`LOGNAME`・`SHELL`・`TMPDIR`・`TERM`・`LANG`・`PWD`・`LC_*`・`LANES_*`）・`lanes.env` が既定値を持つ設定キー（`CLAUDE_MODEL`・`CODEX_MODEL`・`GEMINI_EFFORT` など）は無視し、有効な名前（`REPLY` なども内部変数と衝突しない）を `LANES_AUTH_ENV_NAMES` に足して（減らさず）控え（`LANES_SAVED_AUTH_ENV`）と戻し（`lanes_restore_caller_auth_env`）の道に乗せたうえで外す。レビュー入口（`run-review.sh`）は外した名前を `LANES_STRIP_ENV_PINNED` で振り分け先へ引き継ぎ、値を戻した直後に起動するシェルは確認コマンドの `PATH` や環境を変えずに shebang と同じ `/bin/zsh -f`（`run-review.sh`、および起動前点検 `lanes_entry_preflight`）と `/bin/bash`（`review-dedup.zsh` の `chk-run.sh --query`。無ければ `PATH` へ逃げずに止まる）に固定するため、途中で一覧が空になっても外したままになり、値を戻した直後に起動するシェルとして作業ツリー内の偽シェル・ラッパーが動くことはない（固定するのはこのシェルだけで、その後に PATH から探す道具は対象外。下の受け入れ済みの限界）（呼び出し元の環境か設定ファイルが `BASH_ENV`・`ENV`（bash が起動時に読む設定）を export しているときは、値を戻す前に（設定を読み直して足されたときは `chk-run.sh` が bash を起動し直す前に）照合をやめ、理由 `startup-env` で使い回さない。`LANES_REVIEW_REQUIRE_CHECKS=1` では止め、値は出さずに両方を外して親の `chk-run.sh` からやり直すか `--allow-missing-checks` を付けるよう案内する。`startup-env` は確認コマンドや記録を見る前に決まるので、確認コマンドが未設定の案件でも `no-check` より先に出る。`startup-env` で答えるときはフォルダを移らず（`cd` せず）、子のプロセス（`git` など）を 1 つも起動せず、作業ツリーのフォルダが無い（か入れない）ときは使い方の誤り（exit 2）で返し、git の作業ツリーかは確かめない。`chk-run.sh` を普通に回すときの環境は変えない。照合は親の `chk-run.sh` と同じ環境で PATH から道具（`dirname`・`zsh`・`git` など）を探して動かすので、PATH に作業ツリーの中の場所や相対の項目（`.`・空の項目）を入れない。親の `chk-run.sh` も同じ環境で確認コマンドを動かすため、これはこのリポの受け入れ済みの限界（`.lanes/accepted-limitations.md`）として記録した（Issue #114）。設定ファイル（`LANES_CONF`）は利用者自身の信頼済みのコードとして、照合でも親の `chk-run.sh` でも値を戻した環境で読み、設定ファイルが定義した関数・フック（`chpwd`・`zshexit`・`TRAPEXIT` など）や設定ファイルが動かすコマンドは守る対象の外として、同じく受け入れ済みの限界に記録した）。空配列を含む配列・連想配列などの非文字列や相対パス、ファイルが無い・普通のファイルでない（FIFO・フォルダなど）・64 KiB を超える・読めないとき、および外す対象の変数が `readonly` で外せないときは、`readonly` の変数も `typeset -g +x` で export だけを外して記録用の子プロセス（`python3`・`date` など）へ渡らない状態にしてから外せる変数を外したまま設定の誤りとし、ランチャは終了コード 126 で落ちずに CLI を起動する前の `EXIT:2` を `.done` に残して止まる（ランチャ以外の `_common.sh` 入口はその場で exit 2）。値や無視した行の中身は表示せず、`lanes-doctor.sh` だけが（`python3` が無い環境でも同じ共通処理を通して）1 回だけ読んで件数と無視した行の行番号を出し、設定ファイル自体を読み切れなかったときや一覧の設定誤り・読取失敗・`readonly` 対象変数のときは `NG` を出してログイン確認の CLI を 1 回も呼ばず静的な点検だけを続けて exit 2 で終わる。`chk-run.sh`（`--query` を含む）は一覧を扱わず、確認コマンドの環境・指紋は変わらない（あわせて `_common.sh` 経由の `lanes.env` 読み込み成功と `LANES_PROCESS_GUARD` 取得の非空を必須化した）。`_strip-env.zsh`・`_common.sh`・`chk-run.sh` が確認の指紋に入り、`_strip-env.zsh`・`_common.sh`・`review-dedup.zsh` がレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / `lanes/lanes.env`, `lanes/_strip-env.zsh`, `lanes/_common.sh`, `lanes/run-review.sh`, `lanes/lanes-doctor.sh`, `lanes/chk-run.sh`, and `lanes/review-dedup.zsh`: added `LANES_STRIP_ENV_FILE` (absolute path string only) to specify a newline-delimited list of additional environment variable names to strip before launching lanes so custom secrets in the caller's shell are not passed to AI CLIs (defaulting to an empty string only when unset, keeping the fixed 15 names; precedence: environment variable > config file > default empty; valid absolute paths work even when `readonly`; not exported by `lanes.env`) (Issue #105).
  The fixed 15 names (and names forwarded by the review entry point via `LANES_STRIP_ENV_PINNED`) are unset before sourcing `lanes.env` in the shared `lanes/_strip-env.zsh` helper (used at the start of `_common.sh` and by `lanes-doctor.sh` even when `python3` is unavailable), `lanes.env` (`LANES_CONF`) is sourced at top level outside functions and load failures are propagated without being masked (resolving `LANES_DIR` from the sourced file's own directory when unset or empty in `_common.sh` or `_strip-env.zsh` while keeping any set value and propagating missing-directory or load failures), and immediately after `lanes.env` the list file is read once non-blockingly as a regular file (up to 64 KiB) using zsh builtins (`zsh/system` `sysopen -r -o nonblock`, `zsh/stat` `zstat -f`, and `sysread`) without spawning `python3`, skipping comments (`#` to end of line), surrounding whitespace, and blank lines, ignoring lines not matching `^[A-Z_][A-Z0-9_]*$`, protected names (`PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `TERM`, `LANG`, `PWD`, `LC_*`, `LANES_*`), and kit config keys with defaults in `lanes.env` (such as `CLAUDE_MODEL`, `CODEX_MODEL`, and `GEMINI_EFFORT`), and appending valid names (including names like `REPLY` without colliding with internal locals) to `LANES_AUTH_ENV_NAMES` along the same save (`LANES_SAVED_AUTH_ENV`) and restore (`lanes_restore_caller_auth_env`) path before unsetting them. `run-review.sh` forwards stripped names via `LANES_STRIP_ENV_PINNED` so they stay unset in the target review launcher even if the list file becomes empty in between, the shells invoked immediately after restoring caller variables use the fixed shebang paths `/bin/zsh -f` (`run-review.sh` and `lanes_entry_preflight`) and `/bin/bash` (`chk-run.sh --query` in `review-dedup.zsh`, stopping without falling back to `PATH` if missing) without adding shell-search variables or altering `PATH` for check commands, so the shells started right after restoring caller variables are never worktree-local fake shells or wrappers (only these shells are pinned; tools later looked up via `PATH` are out of scope, see the accepted limitation below) (when the caller's environment or config file exports `BASH_ENV` or `ENV` (bash startup files), the check-record lookup stops before restoring values, or before `chk-run.sh` restarts bash when they are added by re-reading the config, and reports `startup-env` without reusing the record; with `LANES_REVIEW_REQUIRE_CHECKS=1` the review stops and suggests, without printing values, removing both and re-running the parent `chk-run.sh` or passing `--allow-missing-checks`; `startup-env` is decided before looking up check commands or records, so it takes precedence over `no-check` even for projects without a check command; when answering `startup-env`, the lookup does not change directories (no `cd`) and starts no child process (such as `git`): a missing or inaccessible worktree folder still exits with 2 as a usage error, and whether it is a git working tree is not checked; normal `chk-run.sh` runs keep their environment unchanged; the lookup runs tools such as `dirname`, `zsh`, and `git` found via `PATH` in the same environment as the parent `chk-run.sh`, so do not put locations inside the worktree or relative entries (`.` or empty entries) in `PATH`; because the parent `chk-run.sh` also runs check commands in that environment, this is recorded as an accepted limitation of this repository in `.lanes/accepted-limitations.md` (Issue #114); the config file (`LANES_CONF`) is treated as the user's own trusted code and is sourced with the restored values both in the lookup and in the parent `chk-run.sh`, so functions and hooks it defines (such as `chpwd`, `zshexit`, and `TRAPEXIT`) and commands it runs are out of scope, which is also recorded as an accepted limitation). Non-scalar values (including empty arrays and associative arrays), relative paths, missing, non-regular (such as a FIFO or directory), oversized (> 64 KiB), or unreadable files, and target variables that cannot be unset because they are `readonly` strip the `export` attribute (`typeset -g +x`) from `readonly` targets so child helpers (`python3`, `date`, etc.) do not receive their values, leave all other removable names unset, and stop launchers with `EXIT:2` in `.done` before starting any CLI instead of aborting early with exit 126 (non-launcher `_common.sh` entry points exit with 2 immediately). Values and ignored line contents are never printed; `lanes-doctor.sh` (including when `python3` is absent) reads the list once to print the count and ignored line numbers, and when the config file itself fails to load or the list setting is invalid, unreadable, or hits a `readonly` variable prints an `NG` line, skips invoking any CLI for login checks while finishing static checks, and exits with 2. `chk-run.sh` (including `--query`) does not process the list and keeps check environments and fingerprints unchanged (while requiring successful `lanes.env` loading and non-empty `LANES_PROCESS_GUARD` loading). Because `_strip-env.zsh`, `_common.sh`, and `chk-run.sh` are part of the `chk-run.sh` fingerprint and `_strip-env.zsh`, `_common.sh`, and `review-dedup.zsh` are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/_common.sh`・`lanes/run-claude.sh`・`lanes/run-gemini.sh`・`lanes/run-gemini-review.sh`・`lanes/templates/*.md`・`templates/AGENTS.md.example`・`templates/CLAUDE.md.example`・`docs/operating-rules.md`・`docs/config.md`・`lanes/README.md`・`README.md`・`README.en.md`: レーン内の AI がプロセスの引数や環境変数の一覧・秘密変数の値・鍵管理ツール・各 CLI の MCP 設定を画面へ出して秘密が会話記録やログに残る事故を減らすため、6 つの雛形と利用者が写す手本（`templates/AGENTS.md.example`・`templates/CLAUDE.md.example`）すべてに止める形と仕事で使う安全な形（`pgrep -f <名前>` → `ps -o pid,stat,etime,comm -p <番号>`・`printenv X | wc -c`・`curl -K -`）を揃えて載せ、`_common.sh` の 1 か所に道具ごとの拒否一覧を置いて Claude と Gemini の実装・レビュー（および QA）へ渡すようにした（Issue #106）。
  agy（`run-gemini.sh`・`run-gemini-review.sh` の `--settings` の `permissions.deny`）には語の先頭一致で安全に止められる 29 件（`pgrep` の `-l`/`-a` 系 8 形、`ps` の全件・引数表示 10 形、`declare -p`・`typeset -p`、`security find-*-password`・`op`、各 CLI の `mcp` 6 形）を足し、`printenv X | wc -c` や `set -e`・変数代入を巻き込む形（`printenv`・`set`・`typeset -x`・`declare -x`）と agy で効かない形（`env`・`export -p`）は入れない。Claude には `*` 無しの完全一致 9 件（引数なしの `env`・`printenv`・`set`・`export`・`export -p`・`typeset -x`・`typeset -p`・`declare -x`・`declare -p`）と先頭一致 25 件を定義し、実装（`run-claude.sh`）にはこの 34 件だけを `--disallowedTools=` で常時渡し（編集系の拒否は足さない）、レビュー・QA（`LANES_CLAUDE_REVIEW_DENY_BASE`）には既存の `Bash(claude *)` 等と重なる 5 件を 1 つにまとめたうえで足して `CLAUDE_REVIEW_DENY` を従来どおり重ねる。起動単位で規則を渡せない Codex はキットからは規則ファイルを置かず、`docs/operating-rules.md` に「形 × 道具」の対応表と `~/.codex/rules/` へ自分で置くときの `prefix_rule` 例・`codex execpolicy check` での確認手順を載せた（Codex の実装は案件の指示書の側で守る）。回帰テスト（`lanes/tests/test-secret-deny.sh`）では、守る文面は写し（`lanes/tests/fixtures/secret-output/`）と文字どおり比べる（文面を変えるときは写しも同じ commit で直す）。`_common.sh`・`run-gemini-review.sh`・レビュー用テンプレートがレビュー再利用の条件に、`_common.sh` が `chk-run.sh` の指紋にも入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh`, `lanes/run-claude.sh`, `lanes/run-gemini.sh`, `lanes/run-gemini-review.sh`, `lanes/templates/*.md`, `templates/AGENTS.md.example`, `templates/CLAUDE.md.example`, `docs/operating-rules.md`, `docs/config.md`, `lanes/README.md`, `README.md`, and `README.en.md`, added unified secret-output rules across all six prompt templates and the copyable instruction examples (`templates/AGENTS.md.example` and `templates/CLAUDE.md.example`)—covering both forbidden commands and safe operational alternatives (`pgrep -f <name>` followed by `ps -o pid,stat,etime,comm -p <pid>`, `printenv X | wc -c`, and `curl -K -`)—and centralized per-CLI deny lists in `_common.sh` wired into Claude and Gemini implementation and review (plus QA) launchers so AI lanes do not dump process arguments, environment listings or secret variable values, keychain/1Password entries, or CLI MCP configs into logs (Issue #106).
  For `agy` (`permissions.deny` in `--settings` for both `run-gemini.sh` and `run-gemini-review.sh`), added 29 word-prefix rules (`pgrep` `-l`/`-a` variants, full/argument `ps` forms, `declare -p` / `typeset -p`, `security find-*-password` / `op`, and six `<cli> mcp` forms), omitting forms that either block safe usage (`printenv`, `set`, `typeset -x`, `declare -x`) or have no effect in `agy` (`env`, `export -p`). For Claude, defined 9 exact-match rules (`Bash(env)`, `Bash(printenv)`, `Bash(set)`, `Bash(export)`, `Bash(export -p)`, `Bash(typeset -x)`, `Bash(typeset -p)`, `Bash(declare -x)`, `Bash(declare -p)`) and 25 prefix rules, passing only those 34 entries via `--disallowedTools=` in `run-claude.sh` (without adding write denials) and merging them into `LANES_CLAUDE_REVIEW_DENY_BASE` for review/QA (deduplicating the 5 entries already covered by `Bash(claude *)`, etc., while preserving `CLAUDE_REVIEW_DENY` additions). For Codex—which has no per-invocation flag or config key for execpolicy rules—the kit writes no rule files and instead documents the shape-by-tool matrix, `~/.codex/rules/` `prefix_rule` examples (noting user-wide scope), and `codex execpolicy check` verification in `docs/operating-rules.md` (with Codex implementation covered by task prompts). The regression test (`lanes/tests/test-secret-deny.sh`) compares the protected wording verbatim against the fixture copies (`lanes/tests/fixtures/secret-output/`); when changing the wording, update those copies in the same commit. Because `_common.sh`, `run-gemini-review.sh`, and review templates participate in the review reuse key (and `_common.sh` in the `chk-run.sh` fingerprint), re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

### 直したこと / Fixed
- `lanes/chk-run.sh`: 作業ツリーとして `<リポ>/.git` を渡したとき（`GIT_DIR` で作業ツリーの外を指したときも）、git が「作業ツリーの外」（`false`）と答えて正常終了するのを作業ツリーと取り違えて先へ進んでいた（`<リポ>/.git` では、問い合わせ（`--query`）が `reuse=no reason=no-record`、普通に回すと「作業ツリー状態の取得に失敗」。どちらも exit 1）のを、git が成功し、かつ答えが `true` のときだけ作業ツリーとして扱い（答えを出した後に git が失敗したときも先へ進まない）、それ以外は使い方の誤り（`git 作業ツリーではない: <path>`・exit 2）にした（普通の作業ツリーでの動きは変わらない。Issue #105 のレビューで見つけた）。
  / In `lanes/chk-run.sh`, when given `<repo>/.git` as the worktree (or when `GIT_DIR` points outside the working tree), git answers `false` (not inside the working tree) with a successful exit, which was mistaken for a working tree (for `<repo>/.git`, `--query` answered `reuse=no reason=no-record` and normal runs failed with "作業ツリー状態の取得に失敗", both with exit 1); the path is now treated as a working tree only when git succeeds and the answer is `true` (a git failure after printing an answer also stops), and otherwise exits with 2 as a usage error (`git 作業ツリーではない: <path>`) (behavior in normal working trees is unchanged; found in the review of Issue #105).
- `lanes/_common.sh`（`lanes_require_prompt_name`・`lanes_default_label`・`lanes_scratch_path` ほか）・`lanes/run-claude.sh`・`lanes/run-gemini.sh`・`lanes/run-qa.sh`・`lanes/run-claude-review.sh`・`lanes/run-codex-review.sh`・`lanes/run-gemini-review.sh`・`lanes/run-codex.sh`・`lanes/run-review.sh`・`lanes/run-impl.sh`: 渡した指示書（プロンプト）の名前がランチャの記録（`logs/<label>.prompt.md`・`logs/<label>.dry-run.prompt.md`・`logs/<label>.log`・`logs/<label>.last.md` など）とぶつかっていたとき、指示書を `.prev-<日時>` へ退避してから「プロンプトが無いか空」で止まったり、組み立てた指示書や失敗記録で上書きしたり、未作成の `logs/JOB.PID` などを渡したときにランチャ自身が作った記録を指示書として読んだりしていた不具合を直した（Issue #107）。
  `label` 省略時は振り分けの入口（`run-review.sh`・`run-impl.sh`）と 7 つのランチャすべてで同じ `lanes_default_label`（リンクをたどった先の拡張子なしファイル名）を使うようにそろえ、7 つのランチャすべてで、`label` の形と補助処理の `python3` を確かめた直後（失敗記録の有効化や `--round` などの引数値の検査・どの記録の回転・作成・上書きよりも前。`--dry-run` でも同じ）に、渡された指示書から親のリンクを先にたどった実際のパスを 1 回だけ決め、実在するファイルは識別番号（`st_dev`・`st_ino`）とリンク鎖、未作成のパスは親ディレクトリを `realpath` でたどってから末尾名を足したパスを、そのランチャが実際に書く・回転する記録と照合し、続けて指示書が実在する普通のファイルであることを確かめてから後段の読み込みにも同じパスを使うようにした（別名のリンク `brief.md → logs/job.log` を `label` なしで渡したときも `label=job` でぶつかりを検出する）。ぶつかったとき、および指示書が無い・普通のファイルでない（フォルダ・FIFO・行き先の無いリンクなど）ときは、`.done` を含め記録を 1 つも残さず・既存の記録も動かさずに標準エラーへ理由（ぶつかったときは記録名と別名の例 `logs/<label>-brief.md`）を出して `EXIT:2` で止まる（`lanes-status.sh` は前の状態のまま、記録が無ければ `NONE`。止まった理由は `detach-run.sh` の起動ログなどの起動の出力で見る）。頭が `<label>.` でもそのランチャが書かない名前（`logs/<label>.notes.md` や、プロンプトを標準入力から読むだけで写しを書かない `run-codex.sh` での `logs/<label>.prompt.md`・`logs/<label>.dry-run.prompt.md`）および親のリンクと `..` を経て別フォルダを指すパス（リンク経由・直接指定とも）は今までどおり使える。あわせて、空白や `\` を含むパスで崩れないよう、`run-codex.sh` の `--dry-run` 表示・ログ先頭の `prompt:` 行と `_common.sh` の `lanes_scratch_*` のパス出力をそのまま出す（`print -r`）ようにした。`_common.sh` が `chk-run.sh` とレビュー再利用の条件に、3 つのレビューランチャもレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_require_prompt_name`, `lanes_default_label`, `lanes_scratch_path`, etc.), all seven launchers (`run-claude.sh`, `run-gemini.sh`, `run-qa.sh`, `run-claude-review.sh`, `run-codex-review.sh`, `run-gemini-review.sh`, and `run-codex.sh`), and the dispatchers (`run-review.sh` and `run-impl.sh`), fixed bugs where passing a prompt file whose path collided with a launcher record (such as `logs/<label>.prompt.md`, `logs/<label>.dry-run.prompt.md`, `logs/<label>.log`, or `logs/<label>.last.md`) rotated the prompt to `.prev-<timestamp>` before failing with "prompt missing or empty" or overwrote it with the assembled prompt or early-failure record, and where passing a non-existent case-variant record path such as `logs/JOB.PID` could create the launcher's own record first and read it as the prompt (Issue #107).
  When `label` is omitted, both dispatchers (`run-review.sh` and `run-impl.sh`) and all seven launchers now share `lanes_default_label` (the extensionless basename of the symlink-resolved prompt path), and across all seven launchers, immediately after validating the `label` format and helper `python3` (before enabling early-failure `.done` recording, validating option values such as `--round`, or rotating, creating, or overwriting any record, including under `--dry-run`), each launcher resolves the prompt path once by following parent symlinks first, compares existing files by device/inode (`st_dev`, `st_ino`) and symlink chains—and non-existent paths by resolving the parent directory via `realpath` before joining the final basename—against only the records that launcher actually writes or rotates, verifies right after that the prompt is an existing regular file, and uses the same resolved path when reading the prompt (including detecting collisions as `label=job` when an alias symlink such as `brief.md -> logs/job.log` is passed without a `label`). On collision or when the prompt is missing or not a regular file (such as a directory, FIFO, or broken symlink), it stops with `EXIT:2` without writing `.done` or creating, moving, or overwriting any file, printing the reason (including the colliding record name and rename example `logs/<label>-brief.md` on collision) to stderr (`lanes-status.sh` keeps the previous state, or `NONE` when no record exists; inspect launch output such as the `detach-run.sh` launch log for the reason). Names starting with `<label>.` that the launcher does not write (such as `logs/<label>.notes.md`, or `logs/<label>.prompt.md` and `logs/<label>.dry-run.prompt.md` in `run-codex.sh`, which reads the prompt from stdin without writing prompt copies) and paths whose parent symlinks and `..` resolve outside `logs/` (whether passed directly or via a symlink) continue to work as before. In addition, `--dry-run` and `prompt:` header lines in `run-codex.sh` and scratch path helpers (`lanes_scratch_*`) in `_common.sh` now print paths verbatim (`print -r`) without interpreting backslashes. Because `_common.sh` is part of the `chk-run.sh` fingerprint and both `_common.sh` and the three review launchers are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

## [0.1.19] - Codex のレビューが警告の項目で判定なしにならないようにする / Stop Codex reviews from ending without a verdict on warning items

### 直したこと / Fixed
- `lanes/codex-review-output.py`・`lanes/run-codex-review.sh`・`lanes/_common.sh`・`lanes/review-dedup.zsh`: 大きな `AGENTS.md` のあるリポジトリなどで Codex のレビュー（`codex exec review --json`）が致命的でない警告項目（`item.completed` で `item.type == "error"`）を出したとき、それを失敗と数えて `<label>.completion.json` を `completed: false` にし、完走して本文の最後が `VERDICT: NEEDS_FIX` 等であっても毎回 `VERDICT: NONE`（`EXIT:3`）になっていた不具合を直した（Issue #103）。
  `item.completed` の `error` 項目は文字列のメッセージを持つ場合だけ警告として扱い `invalid` にせず、警告の本文は写さずに件数（`warnings`）と種類の固定語（`warning_kinds`: `project_doc_max_bytes` を含むものは `project-doc-over-limit`、それ以外は `other`。重複なし・出現順）だけを `<label>.completion.json` に残し、判定に関わらず証跡（`<label>.evidence.md`）に `Codex の警告 N 件（種類: ...）` を 1 行出すようにした（`message` が `null` 等で文字列でない警告や、`turn.failed`・最上位の `error`・形の崩れ・2 回目の `turn.started`・完了後の出来事・`turn.completed` 未到達・非 0 終了・空本文・文字コード異常は従来どおり `completed: false` のまま、完了証明が無い回の `VERDICT: NEEDS_FIX` も採用しない）。あわせて、判定なし（`VERDICT: NONE`）になったときは、生の JSONL イベント列が無くても理由が分かるよう、既知の一覧にある固定語の理由（`no-turn-completed`・`turn-failed`・`error-event`・`malformed`・`duplicate-turn`・`event-after-completed`・`rc-nonzero`・`empty-body`・`unicode`、および証明・本文・前回記録の読み取り失敗 `previous-record-unreadable`・後回し票保存失敗 `followups-write-failed` 等の固定語。イベント内の自由文や未知の語は出さない）だけを証跡と `.done` の補足（`reason=...`）に出すようにした。証跡・`.done` 用の警告と理由を取り出す読み取り（`lanes_codex_proof_meta`）は本文と `<label>.completion.json` のシンボリックリンクを辿らずに開き（判定を決める `lanes_parse_review` などの読み取りは従来どおり）、旧形式の `<label>.completion.json`（`completed` と `sha256` のみ）も今までどおり読める。`_common.sh` が `chk-run.sh` とレビュー再利用の条件に、`codex-review-output.py`・`run-codex-review.sh`・`review-dedup.zsh` もレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/codex-review-output.py`, `lanes/run-codex-review.sh`, `lanes/_common.sh`, and `lanes/review-dedup.zsh`, fixed a bug where non-fatal warning items emitted by `codex exec review --json` (`item.completed` with `item.type == "error"`, such as large `AGENTS.md` truncation notices) were counted as failures, setting `completed: false` in `<label>.completion.json` and turning completed reviews into `VERDICT: NONE` (`EXIT:3`) even when the review body ended with `VERDICT: NEEDS_FIX` (Issue #103).
  `item.completed` items with `type == "error"` and a string message are now treated as warnings without invalidating completion, recording only the count (`warnings`) and fixed kind tokens (`warning_kinds`: `project-doc-over-limit` when the text contains `project_doc_max_bytes`, otherwise `other`, deduplicated in order of appearance, without copying warning text) in `<label>.completion.json` and printing a single `Codex の警告 N 件（種類: ...）` line in `<label>.evidence.md` regardless of verdict (warnings with `null` or non-string `message`, `turn.failed`, top-level `error`, malformed events, duplicate `turn.started`, events after `turn.completed`, missing `turn.completed`, non-zero exit codes, empty bodies, and Unicode errors still set `completed: false` as before, and trailing `VERDICT: NEEDS_FIX` without completion proof is still not accepted). When a Codex review ends with `VERDICT: NONE`, only fixed-token reasons from the known list (`no-turn-completed`, `turn-failed`, `error-event`, `malformed`, `duplicate-turn`, `event-after-completed`, `rc-nonzero`, `empty-body`, `unicode`, and fixed proof/body/`previous-record-unreadable`/`followups-write-failed` tokens, without copying free-form event text or unknown tokens) are written to `<label>.evidence.md` and `.done` (`reason=...`). Reading the review body and `<label>.completion.json` to extract warnings and reasons for `<label>.evidence.md` and `.done` (`lanes_codex_proof_meta`) opens them without following symlinks (verdict reads such as `lanes_parse_review` are unchanged), and legacy `<label>.completion.json` files (containing only `completed` and `sha256`) remain readable as before. Because `_common.sh` is part of the `chk-run.sh` fingerprint and `_common.sh`, `codex-review-output.py`, `run-codex-review.sh`, and `review-dedup.zsh` are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

## [0.1.18] - 後回しの票に指摘の字下げ・コードの囲みをそのまま写し、片付けた後のレーンを見張りがもう一度知らせないようにする / Keep indentation and code fences when copying findings to followups, and stop the watcher from re-reporting archived lanes

### 直したこと / Fixed
- `lanes/_common.sh`（`lanes_parse_review`）: 3 回目（round 3）以降のレビュー結果を後回し票（`logs/<series>.followups.md`）へ写す `followups` の出力に残っていた 3 件の不具合を直した（Issue #95）。
  (1) 1〜3 桁字下げされた指摘を左へ寄せるとき、1 行目とコードの囲みの外の箇条書き行（`-`・`*`・`+`・`1.`・`1)`）で記号直後のタブが寄せた分を吸い込んだり伸びたりして項目の本文開始桁がずれ、配下のコード囲み内の行が項目外へ出て落ちることがあったため、記号直後の空白・タブを元の本文の桁で数えた幅の空白に直してから左へ寄せ、本文の桁が「元の桁 − 左寄せ幅」にそろうようにした（左寄せ幅が 0 の塊、囲みの中のコード自身、および箇条書き指摘の本文の桁より 4 桁以上深い字下げコードの行は変えない）。
  (2) 開きの行より 4 桁以上深く字下げされた閉じ記号の行（例: 行頭の ```` ```md ```` の中にある `    ``` `）だけで本物の閉じ行が無い囲みは、判定の数え方では閉じた扱いになり票へ写る一方、Markdown の表示では閉じないまま次の回の `## round` 見出しまで囲みに取り込まれていたため、判定側では塊の終わりで閉じているが票に書く行（切り詰め・左寄せ・末尾の空行除去の後）の上で開きより 4 桁以上深い閉じ記号を閉じに数えない数え方で開いたままの囲みには、その開き行と同じ字下げ・同じ記号と長さの閉じ行を 1 行補うようにした（本物の閉じ行もある塊、左寄せ後に開きとの差が 4 桁未満になって閉じる囲み、項目の中で開いた囲みが空行をはさまず続く項目の本文より浅い行（`CHECKS:` など）で項目ごと終わる形、普通に閉じた囲み、判定側でも閉じていない途切れ本文には何も足さない）。
  (3) 箇条書きの形の指摘が最後の指摘になったとき、空行の後に続く行頭の解消確認（`前回 P2「…」: 解消済み`・`RESOLVED_PREVIOUS_FINDINGS: YES`）・検証結果の表・後始末の行まで塊の末尾に入って票へ写っていたため、最後に限らずすべての箇条書きの指摘で、囲みの外で空行の後にその項目の本文の桁（元の本文の桁）より浅い空でない行が来たらその手前で写すのをやめ直前の空行も落とすようにした（項目の中に入るものだけを写すため、途中の指摘でも空行の後の項目本文より浅い段落やコードの囲みは写らない。項目内の字下げされた表・段落・囲み、囲みの中の空行や浅い行、空行をはさまずに続く `CHECKS:` などの行、見出し形や箇条書きでない形の指摘は今までどおり写す）。
  判定・重大度ごとの件数・塊の始まりと区切り（判定用の行で決める範囲）は変わらない。`_common.sh` が `chk-run.sh` とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), fixed three remaining issues in `followups` output written to `logs/<series>.followups.md` in round 3 and later (Issue #95):
  (1) When dedenting a finding indented by 1-3 columns, tabs immediately after a list marker (`-`, `*`, `+`, `1.`, `1)`) on the first line or on lines outside fenced blocks could absorb or expand across the dedent offset and shift the item's content column, pushing lines inside child fenced code blocks out of the list item; whitespace/tabs immediately after list markers are now converted to their original column-width spaces before dedenting so the item content column stays at `original column - dedent` (blocks with zero dedent, lines inside fenced code blocks, and indented code lines 4+ columns deeper than a list-item finding's content column are unchanged).
  (2) A fenced block containing only a closing fence indented 4+ columns deeper than its opener (such as `    ``` ` inside a column-0 ```` ```md ````) without a real closing line was counted as closed by verdict parsing and written to the followups file while remaining open in Markdown rendering, swallowing subsequent `## round` headings; when a block is closed at its end under verdict parsing but remains open on the lines written to the followups file (after truncation, dedenting, and trimming trailing blank lines) when ignoring closing fences indented 4+ columns deeper than their opener, a matching closing fence line with that opener's indentation, character, and length is now appended (nothing is added when a real closing fence is also present, when dedenting brings the closing fence within 4 columns of its opener, when a fence opened inside a list item ends together with the item at a non-blank line shallower than the item's content column such as `CHECKS:` continuing without a blank line, when fences close normally, or when verdict parsing itself leaves the fence unclosed).
  (3) When a list-item finding was the final finding in a review, top-level resolved-finding lines, verification tables, and cleanup notes after a blank line were included at the end of the block; across all list-item findings (not only the final one), copying now stops before a non-blank line outside fences that follows a blank line with indentation shallower than the item's original content column, dropping preceding blank lines as well so only content belonging to the list item is copied (paragraphs or fenced blocks shallower than the item's content column after a blank line are also omitted on non-final findings, while indented tables, paragraphs, and fences inside the item, blank or shallow lines inside fences, lines continuing without a blank line such as `CHECKS:`, and heading or non-list findings are preserved as before).
  Verdicts, per-severity counts, and block start/end boundaries remain unchanged. Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/lanes_monitor.py`（`discover_worktrees`）・`lanes/after-develop-merge.sh`（`_sweep_finished_qa`）: マージ後の後片付け（`cleanup-after-merge.sh`）が既定の退避先（`$LANES_ARCHIVE_ROOT/<repo>/<日付>-<枝>/`。既定は `$LANES_RUNS_ROOT` の下）へ写した `logs/*.pid` と `.done` を見張りが拾い、作業ツリーで既読にした終了済みレーンを別パスの「新規終了」としてもう一度通知したり、`lanes-watch.sh --check` の「直近 N 分 DONE」や合間の軽い確認（`lanes_watch.py` の `finished_lanes`）に数えたりしていた不具合を直した（Issue #92）。
  `discover_worktrees` が作業ツリー（`.git` がある場所: 本体 checkout・linked worktree・scratch 内の QA 専用 checkout）だけを返すようにし、完了レーンも稼働中レーンと同じ条件にそろえた（作業ツリー内のレーンの数え方・既読判定・探索範囲・`cleanup-after-merge.sh` の退避先は変わらない）。見張りが見る前に片付けた作業ツリーの終了は、見張りには出ない。QA の自動片付け（`after-develop-merge.sh`）は、片付ける QA の判定をその場で出す（`EXIT:0` かつ `VERDICT: CLEAN` 以外があれば `要対応:` の行も出す）。
  / In `lanes/lanes_monitor.py` (`discover_worktrees`) and `lanes/after-develop-merge.sh` (`_sweep_finished_qa`), fixed a bug where `logs/*.pid` and `.done` copied by post-merge cleanup (`cleanup-after-merge.sh`) to the default archive location (`$LANES_ARCHIVE_ROOT/<repo>/<date>-<branch>/`, under `$LANES_RUNS_ROOT` by default) were picked up by the monitor, re-reporting already-seen finished lanes as new completions under the archived path and counting them in `lanes-watch.sh --check` recent `DONE` summaries and `lanes_watch.py` (`finished_lanes`) quick checks (Issue #92).
  `discover_worktrees` now yields only Git working trees (locations with `.git`: main checkouts, linked worktrees, and QA checkouts under scratch), aligning finished-lane discovery with active-lane checks (counting, seen-state tracking, traversal rules, and `cleanup-after-merge.sh` archive paths are unchanged). Completions of working trees cleaned up before the monitor observes them are not reported by the monitor; automatic QA cleanup (`after-develop-merge.sh`) prints the finished QA's exit code and verdict inline (and adds an action-required line when any label is not `EXIT:0` with `VERDICT: CLEAN`).
- `lanes/_common.sh`（`lanes_parse_review`）・`lanes/run-codex-review.sh`: 3 回目（round 3）以降のレビュー結果を後回し票（`logs/<series>.followups.md`）へ写す `followups` の出力で、判定のために本文を絞った後の行（`lines`）から塊を作っていたため、指摘の下にある字下げ幅 4 以上の行・コードの囲み・引用・表・空行が落ち、残った行の字下げも外れていた不具合を直した（Issue #93）。
  塊の始まりと終わり（次の指摘・`VERDICT:`・見出し・`----` の手前まで）は今までどおり判定と同じ行番号で決め、票へ写す中身だけを元の行（`raw_lines`）から切り出すようにした。字下げ・入れ子・コードの囲み・引用・表・塊の中の空行（および 2 行目以降の行末の空白・タブ）を保ち、1 行目（指摘の行）が 1〜3 桁字下げされているときは、コードの囲みの中の行はその囲みの開き行の字下げ幅までを外側（途中でまたぐタブはまたいだ分を空白に直して分ける）・その先をコード自身として分け、外側だけを `max(0, 外側の幅 − 左寄せ幅)` の空白にそろえてコード自身のタブ等はそのまま残し、囲みの開き・閉じと囲みの外の行は先頭の字下げ幅が空白・タブ混在でも `max(0, 元の幅 − 左寄せ幅)` にそろうよう塊全体を左へ寄せる（1 行目の前後の空白類と塊の末尾の空行は落とす）。あわせて、閉じていないコードの囲みなどが共用の後回し票へ入らないよう、`run-codex-review.sh` でも `run-claude-review.sh`・`run-gemini-review.sh` と同じく判定が `VERDICT: NONE` の回は後回し票へ書き足さないようにした。判定・重大度ごとの件数・塊の区切り方、および各レビューランチャの終了コードとゲート（`VERDICT: NONE` の回で票への書き足しが失敗していた場面を除く）は変わらない（字下げしたコード例・コードの囲み・引用・表の中の `[P1]` や `VERDICT: NEEDS_FIX` は票の本文には写るが、今までどおり件数と判定には効かない）。`_common.sh` が `chk-run.sh` とレビュー再利用の条件に、`run-codex-review.sh` もレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`) and `lanes/run-codex-review.sh`, fixed a bug where `followups` output (written to `logs/<series>.followups.md` in round 3 and later) built blocks from the pre-filtered `lines` list used for verdict parsing, dropping lines indented by 4+ columns, fenced code blocks, blockquotes, tables, and blank lines under a finding and stripping leading indentation from the remaining lines (Issue #93).
  Block start and end positions (up to the next finding, `VERDICT:`, heading, or `----`) are still determined from the same accepted line indices as before, while the saved text is now sliced from `raw_lines`, preserving indentation, nesting, fenced code blocks, blockquotes, tables, and internal blank lines (as well as trailing spaces/tabs on subsequent lines), trimming leading/trailing whitespace on the first line, dropping trailing blank lines, and—when the finding line itself is indented by 1-3 columns—splitting lines inside fenced code blocks at the opening fence line's indentation width into outer indentation (converting the overflowing part of any straddling tab into spaces) and code content, adjusting only the outer width to `max(0, outer width - first-line indent)` in spaces while leaving code content (including tabs) untouched, and dedenting fence lines and lines outside fences so their leading indentation width becomes `max(0, original width - first-line indent)` even when spaces and tabs are mixed. In addition, `run-codex-review.sh` now skips appending to the shared followups file when the verdict is `VERDICT: NONE`, matching `run-claude-review.sh` and `run-gemini-review.sh` so unclosed fenced blocks are not written to the shared file. Verdicts, per-severity counts, block boundaries, and review launcher exit codes and gates (except where appending to the followups file itself had failed on a `VERDICT: NONE` run) are unchanged (`[P1]` or `VERDICT: NEEDS_FIX` inside indented code examples, fenced blocks, blockquotes, or tables are copied into the followup text without affecting counts or verdicts). Because `_common.sh` is part of the `chk-run.sh` fingerprint and both `_common.sh` and `run-codex-review.sh` are part of the review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.

## [0.1.17] - 見張りの見分けを印にし、レビューの判定の取りこぼしと、FIFO・リンクで止まる所を直す / Recognize the watcher by its session mark, close gaps in review verdicts, and stop hanging on FIFOs and links

### 足したこと / Added
- `lanes/_common.sh`・`chk-run.sh`・`cleanup-after-merge.sh`: モノレポでパッケージ配下のビルド出力や道具のキャッシュ（`packages/*/dist`・`apps/*/node_modules/.vite` など）も
  生成物として扱えるよう、設定ファイル（`LANES_CONF`）専用の `LANES_GENERATED_EXTRA_DIRS` を足した（既定は空で今までどおり作業ツリー直下だけ）。`*` は空でない 1 段の名前だけに
  使え、`**`・部分一致・絶対パス・`.` / `..`・`.git` / `logs`・`*` だけの指定・配列は、`chk-run.sh`（`--query` も）と `cleanup-after-merge.sh` が exit 2 で止まり、`lanes-doctor.sh` が
  理由を付けて NG にする（入口の起動前点検でも止まり、今回の `.done` に残る。直接呼んだランチャ・`lanes-status.sh` などは止まらない。正しければ `lanes-doctor.sh` が足す定義を `ok` の行に出す）。レーンの中から指紋の対象外を広げられないよう環境変数や作業ツリー内のファイルからは読まず（子にも渡さず）、足した定義も
  `chk-run.sh` の入力の指紋に入るので設定を変えたら前の記録を使い回さない（このため、更新した直後の 1 回だけは前の記録を使わずに確認を回し直す）。対象は従来どおり git が無視している
  ファイルだけで、`cleanup-after-merge.sh` でも直下の生成物と同じく退避（`node_modules/` などのキャッシュは削除）して進む（Issue #24）。
  / `lanes/_common.sh`, `chk-run.sh`, and `cleanup-after-merge.sh`: added `LANES_GENERATED_EXTRA_DIRS` (read only from `LANES_CONF`; empty by default, keeping
  top-level-only behavior) so monorepo package outputs and tool caches such as `packages/*/dist` and `apps/*/node_modules/.vite` can be treated as generated
  files. `*` matches only a single non-empty path segment; `**`, partial wildcards, absolute paths, `.` / `..`, `.git` / `logs`, wildcard-only entries, and
  arrays make `chk-run.sh` (including `--query`) and `cleanup-after-merge.sh` stop with exit 2, and `lanes-doctor.sh` reports them as NG (so the entry
  pre-launch check also stops, recorded in that run's `.done`), while launchers invoked directly and `lanes-status.sh` keep working. When valid, `lanes-doctor.sh`
  prints the added definitions as an `ok` line. Environment variables and files inside the worktree are ignored (and never exported to children) so a lane cannot widen fingerprint
  exclusions, and the effective definition is included in the `chk-run.sh` input fingerprint so config changes invalidate prior records (so the first run after
  upgrading re-runs the check once). Only Git-ignored files qualify, and `cleanup-after-merge.sh` archives or discards them just like top-level generated files (Issue #24).
- `cleanup-after-merge.sh`・`after-develop-merge.sh`: squash マージ・rebase マージした作業枝も片付け・QA できるよう `--merged-commit <40桁SHA>` を足した（付けないときの動きは変わらない）。
  渡された commit（rebase マージでは積み直された最後の commit。GitHub の PR の `mergeCommit`）が統合先の祖先であり、取り込み前の親に作業枝の先頭を取り込んだ木と一致することを
  `git merge-tree --write-tree` で確かめたとき（複数 commit の rebase マージでは各段の木も照合）だけ、退避・scratch・worktree・ローカル枝・リモート枝（先端が同じ条件を満たすとき）を
  片付ける。満たさなければ何も消さずに exit 5 で、止まった理由と片付け方を出す（照合には git 2.38 以上が要り、古い git では別の文言で止まる。作業枝に merge commit がある rebase マージ・
  作業枝の commit が 101 個以上の枝は照合できないことがあり、差分が打ち消し合って 0 になる枝は必ず照合できないので、止まったときは手で片付ける形として案内する）。40 桁の 16 進でない値や実在する commit でない値は、
  作業枝の先頭が統合先の祖先でも使い方の誤りとして exit 2。作業枝の先頭が統合先の祖先なら（通常のマージ）、実在する commit なら何を渡しても今までどおりマージ済み。`after-develop-merge.sh` は同じ判定（`_common.sh` の `lanes_merged_into`）で確かめてから、その commit で QA を回し、後片付けにも同じ値を渡す
  （`--skip-qa`・`--main-checkout` / `--feature-head` とも使える）（Issue #21）。
  / `cleanup-after-merge.sh` and `after-develop-merge.sh`: added `--merged-commit <40-hex SHA>` so squash-merged and rebase-merged feature branches can be
  cleaned up and QA'd, without changing the behavior when it is omitted. Cleanup proceeds (archiving residue and removing scratch, worktree, local branch, and
  remote branch when its tip also matches) only when the given commit (the final rebased commit for rebase merges; the PR's `mergeCommit` on GitHub) is an
  ancestor of the integration branch and merging the branch tip onto its pre-merge parent via `git merge-tree --write-tree` produces the exact same tree
  (verifying each rebased commit in multi-commit rebase merges). Mismatches stop with exit 5 without deleting anything and print why and how to clean up (the check needs Git 2.38 or later and older Git
  stops with a distinct message; rebase merges whose branch contains merge commits and branches with 101 or more commits may not be verifiable, and branches whose changes cancel out
  never are; when it stops, these are listed as shapes to clean up by hand). Non-40-hex or non-commit values stop with exit 2 even when the branch tip is an ancestor.
  A branch tip that is already an ancestor (a regular merge) counts as merged whatever existing commit is passed. `after-develop-merge.sh` uses the same check
  (`lanes_merged_into` in `_common.sh`), runs QA on that commit, and forwards the value to cleanup (also with `--skip-qa` and `--main-checkout` / `--feature-head`) (Issue #21).
- `lanes-doctor.sh`: `detach-run.sh` が切り離しに使う `python3` を、`detach-run.sh` と同じ 2 つの決まった場所（`/Library/Developer/CommandLineTools/usr/bin/python3`・`/usr/bin/python3`）を
  同じ順で見て、ある場所を `ok` の行に出すようにした（動かしはしない）。どちらにも無ければ「`detach-run.sh`（`--tmux` も）は exit 2 で起動しない」と注意だけ出す
  （ランチャを直に起動するなら要らないので、失敗にはしない。`--quiet` の起動前点検も止めない）（Issue #27）。
  / `lanes-doctor.sh` now checks the `python3` that `detach-run.sh` uses for detaching, looking at the same two fixed locations in the same order
  (without running it), and prints the one found as an `ok` line. If neither exists it prints only a note that `detach-run.sh` (including `--tmux`)
  will exit with 2 (not a failure, since launching a launcher directly does not need it; `--quiet` pre-launch checks are not blocked) (Issue #27).

### 直したこと / Fixed
- `lanes/run-codex-review.sh`・`lanes/run-claude-review.sh`・`lanes/run-gemini-review.sh`・`lanes/review-dedup.zsh`・`skills/review-loop/SKILL.md`・`skills/lanes/SKILL.md`: 3 回目（round 3）以降のレビューで、前回の未解決指摘が P2/P3 だけで後回しできる条件を満たすとき、今回の判定が明示の `VERDICT: NEEDS_FIX` で重大度の印が付いた指摘が 0 件であっても `VERDICT: CLEAN`（`GATE: MERGE_WITH_FOLLOWUP`）へ引き上げられ、今回の本文にある印の無い指摘が後回し票（`logs/<series>.followups.md`）にも残らずに通っていた不具合を直した（Issue #66）。
  前回の指摘を後回しにする条件（`defer_previous=1`）を 3 つのレビューランチャすべてで「今回の判定が元から `CLEAN`、または今回の印付きの P2/P3 を保存して `CLEAN` へ引き上げ済みであること」にそろえ、今回の `NEEDS_FIX` に重大度付きの指摘が 0 件のときは周回の上限（`LANES_REVIEW_MAX_ROUNDS`、既定 5）の内は `GATE: FIX`、上限を超えた回は `GATE: ESCALATE` で止めるようにした（今回の本文に印付きの P2/P3 があるときの後回しの動き・前回の分の扱い・round 1〜2 の判定・`CLEAN` 本文の扱いは変わらない）。あわせて、`lanes/review-dedup.zsh`（`rvd_unresolved_note` の round 3 以降の案内）と `skills/lanes/SKILL.md`・`skills/review-loop/SKILL.md` の記述および後回し票の手動確認手順（前回本文だけでなく今回の本文にも印の無い指摘が無いか確かめる旨）をこの条件にそろえた。`review-dedup.zsh`・`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh` がレビュー再利用の条件に入るため、更新後の最初のレビューは前回 `CLEAN` の系列で 1 回 full になる（前回 `NEEDS_FIX` の系列は条件が揃えば delta のまま）。
  / In `lanes/run-codex-review.sh`, `lanes/run-claude-review.sh`, `lanes/run-gemini-review.sh`, `lanes/review-dedup.zsh`, `skills/review-loop/SKILL.md`, and `skills/lanes/SKILL.md`, fixed a bug in round 3 and later where an explicit `VERDICT: NEEDS_FIX` with zero severity-tagged findings was still promoted to `VERDICT: CLEAN` (`GATE: MERGE_WITH_FOLLOWUP`) whenever previous unresolved findings consisted only of P2/P3 items and met the deferral conditions, letting untagged findings in the current review body pass without being saved to `logs/<series>.followups.md` (Issue #66).
  Aligned the `defer_previous=1` condition across all three review launchers to require that the current verdict is already `CLEAN` (either originally `CLEAN` or promoted after saving current tagged P2/P3 items), stopping with `GATE: FIX` within `LANES_REVIEW_MAX_ROUNDS` (default 5) and `GATE: ESCALATE` once exceeded when a `NEEDS_FIX` review has zero tagged findings (behavior when current tagged P2/P3 items exist, handling of previous findings, rounds 1-2, and `CLEAN` bodies are unchanged), and aligned `lanes/review-dedup.zsh` (`rvd_unresolved_note` round-3+ guidance), `skills/lanes/SKILL.md`, and `skills/review-loop/SKILL.md` (including inspecting the current review body as well as the previous one for untagged findings during manual followup checks). Because `review-dedup.zsh` and the three review launchers are part of the review reuse key, the first review after updating runs in full on a previously `CLEAN` series (a previously `NEEDS_FIX` series stays on delta when eligible).
- `lanes/_common.sh`（`lanes_parse_review`）: 角括弧なしの重大度を閉じた `__` の直後に `*` と別の `__` が続く書き方（`- __P1__*__Handle errors__*`・`- *__P1__*__Handle errors__` など）を識別子と誤認して数え落としていた不具合（Issue #71）と、
  角括弧の中が重大度と番号（`-` の後に半角数字）や区切り（`・`・`:`・`：`・空白・`（`）と説明が続く形（`[P3-1]`・`[P2-10]`・`［P1-2］`・`【P2-1】`・`**[P2・ブロックする]**`・`**[P3・ブロックしない]**`・`[P1: 認証]`・`【P2（性能）】`・`[P2-1・ブロックする]` など）を数えていなかった不具合（Issue #72）を直した。
  `__` で囲んだ角括弧なし重大度を識別子として外すのは、閉じの強調が `_` だけでできていて（`__`・`___`）直後に英数字が続くときだけにし（`- __P2__internal:`・`- ___P1___internal` は今までどおり外し、閉じ強調に `*` が混じる `- __*P1*__…` などは数える側に変わる）、
  括弧つき重大度（半角・全角・隅付き括弧、および行内コード囲み）は `P0`〜`P3` の直後に任意の `-数字`、さらに区切り（`・`・`:`・`：`・空白・`（`）と空白以外の説明（対応する閉じ括弧と `` ` `` を含まない 1 文字以上）が付いた形も同じ 1 か所の判定で件数と `followups` の塊の両方に反映するようにした（`[P10]`・`[P1-x]`・`[P1_TOKEN]`・区切りの後が空や空白のみの形 `[P1・]` / `[P1: ]` / `[P1 ]`・左右非対応の括弧・角括弧なしの番号付きは今までどおり数えない）。行頭の括弧つきのまとめ行や前回の指摘の解消確認の行（`- [P2-1] 解消済み`・`- [P0・P1] なし` など）も今回の指摘として数える側に変わるので、レビューの本文では、こうした行の行頭に重大度の印の形を書かない。
  これに伴い、round 3 以降は、`P0`・`P1` が 0 件で `NEEDS_FIX` の本文に新しく数える書き方の `P2`・`P3` があれば、必須検証の成功を条件に後回し票へ保存して `CLEAN`（`MERGE_WITH_FOLLOWUP`）になる（前回の本文の後回し `rvd_previous_followups` も同じ）。`_common.sh` が `chk-run.sh` とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), fixed two false negatives where unbracketed `__`-wrapped severity tags followed by `*` and another `__` (such as `- __P1__*__Handle errors__*` or `- *__P1__*__Handle errors__`) were misclassified as identifiers and skipped (Issue #71),
  and where bracketed severity tags with `-` plus ASCII digits or a separator (`・`, `:`, `：`, whitespace, or `（`) followed by a note (such as `[P3-1]`, `[P2-10]`, `［P1-2］`, `【P2-1】`, `**[P2・ブロックする]**`, `**[P3・ブロックしない]**`, `[P1: 認証]`, `【P2（性能）】`, or `[P2-1・ブロックする]`) were not counted (Issue #72).
  Identifier exclusion for `__`-wrapped unbracketed tags now applies only when the closing emphasis consists solely of `_` (`__`, `___`, etc.) directly followed by an alphanumeric character (`- __P2__internal:` and `- ___P1___internal` remain excluded, while forms mixing `*` in the closing emphasis such as `- __*P1*__…` are now counted),
  and bracketed tags (half-width, full-width, and lenticular brackets, including inline code spans) now accept an optional `-<digits>` suffix and an optional separator (`・`, `:`, `：`, whitespace, or `（`) plus a non-blank note (at least one non-whitespace character without the matching closing bracket or `` ` ``) in the same single check for both finding counts and `followups` blocks (`[P10]`, `[P1-x]`, `[P1_TOKEN]`, empty/blank-only notes after a separator such as `[P1・]`, `[P1: ]`, or `[P1 ]`, mismatched brackets, and unbracketed numbered forms remain uncounted). Summary lines and resolved-finding lines that start with such bracketed forms (such as `- [P2-1] resolved` or `- [P0・P1] none`) are now counted as current findings too, so review bodies should not start those lines with severity-tag forms.
  Consequently, in round 3 and later, a `NEEDS_FIX` review with zero `P0`/`P1` findings and newly counted `P2`/`P3` findings is now saved to `followups` and promoted to `CLEAN` (`MERGE_WITH_FOLLOWUP`) once required checks succeed (and likewise in `rvd_previous_followups`). Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/_common.sh`（`lanes_die`）・`lanes-doctor.sh`: `ERROR:` の表示で、渡された値やパスに含まれる `\` を特殊文字として読み、
  `a\b` などを崩して表示していた。値をそのまま出すようにした（止まり方・終了コードは変わらない）。
  / `lanes/_common.sh` (`lanes_die`) and `lanes-doctor.sh`: `ERROR:` messages interpreted backslashes in passed values and paths, garbling
  values such as `a\b`; they are now printed verbatim (how they stop and the exit codes are unchanged).
- `lanes/_common.sh`（`lanes_parse_review`）: 重大度の印を角括弧なしで書いた指摘（`- **P1**: …`・`- **P1** …`・`- P1: …`・`### P1: …`・`` - `P1`: … ``・`- __P1__ …` など）が件数 0 になり、
  最終行が `VERDICT: CLEAN`（または完了証明つき Codex レビューで成功文がある本文）なら `CLEAN`（合格）に化けていた不具合と、round 3 以降の後回し票（`followups`）から同じ書き方の `P2`・`P3` が落ちていた不具合を直した（Issue #47）。
  箇条書き・番号・見出し（`#`〜`######`）と先頭の強調の開き（`*`・`_`）の後に角括弧なしの `P0`〜`P3`（または重大度そのものだけを、開きと同じ数のバッククォートで閉じる行内コード `` `P1` ``・``` ``P1`` ``` など）が続き、その直後が（対応する閉じ強調を挟んで）コロン `:`・`：` または太字の閉じ `**`・`__`（閉じ強調が `_` だけでできていて直後に英数字が続く識別子は除く。Issue #71 で絞った）である行も指摘として数え、
  同じ 1 か所の判定で `followups` の塊も始めるようにした。今まで数えていた正しい指摘（角括弧つきの印。``` ``[P1]`` ``` のような二重のバッククォートで囲んだものも含む）は今までどおり数え、
  `P1 の件数は 0 件`・`P0〜P3 の決まり`・見出し直下の `P2の本文` のような散文の説明行や、`P10:`・`P256:`・`__P2__internal:`・`` `P1_TOKEN`: ``・`` `P2*`: ``・`` `_P1`: `` のような型名や識別子、非対応の混在括弧、行頭に印を付けない前回の指摘の解消確認行の扱いも変わらない。
  一方、行内コードの中に重大度以外の文字を含む型名（`` `[P2]*`: ``・``` `[P2]``field`: ``` など）や、閉じのバッククォートが無いもの（`` `[P1] … ``）は、前の版では角括弧つきの印として数えていたが、誤検出なので数えなくなる（件数が減る側の変化）。
  これに伴い、round 3 以降は、`P0`・`P1` が 0 件で `NEEDS_FIX` の本文に新しく数える書き方の `P2`・`P3` があれば、必須検証の成功を条件に後回し票へ保存して `CLEAN`（`MERGE_WITH_FOLLOWUP`）になる（前回の本文の後回し `rvd_previous_followups` も同じ）。
  `_common.sh` が `chk-run.sh` とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), findings written with unbracketed severity tags (such as `- **P1**: …`, `- **P1** …`, `- P1: …`, `### P1: …`, `` - `P1`: … ``, or `- __P1__ …`) were previously counted as 0—turning a trailing `VERDICT: CLEAN` (or a completion-proven Codex review with a success phrase) into a false `CLEAN` and dropping `P2`/`P3` items of those forms from round-3+ `followups` (Issue #47).
  Lines starting (after optional list, number, or `#`-`######` heading markers and `*` or `_` emphasis openers) with unbracketed `P0`-`P3` (or an inline code span wrapping only the severity tag itself, closed by a backtick run of the same length as the opener, such as `` `P1` `` or ``` ``P1`` ```) immediately followed (across matching closing emphasis) by a colon (`:` / `：`) or bold closing (`**` or `__`, except identifiers where the closing emphasis consists solely of `_` directly followed by an alphanumeric character, as narrowed in Issue #71) are now counted as findings, and the same single check starts a new `followups` block.
  Correct findings counted before (bracketed tags, including double-backtick spans such as ``` ``[P1]`` ```) are still counted, and prose explanations such as `P1 の件数は 0 件`, `P0〜P3 の決まり`, or `P2の本文` under a heading, type names or identifier prefixes such as `P10:`, `P256:`, `__P2__internal:`, `` `P1_TOKEN`: ``, `` `P2*`: ``, or `` `_P1`: ``, mismatched brackets, and resolved-finding lines without leading tags behave as before.
  On the other hand, inline code spans containing anything besides the severity tag (such as `` `[P2]*`: `` or ``` `[P2]``field`: ```) and unclosed spans (such as `` `[P1] … ``) were previously counted as bracketed tags; they are false positives and are no longer counted (a downward change).
  Consequently, in round 3 and later, a `NEEDS_FIX` review with zero `P0`/`P1` findings and newly counted unbracketed `P2`/`P3` findings is now saved to `followups` and promoted to `CLEAN` (`MERGE_WITH_FOLLOWUP`) once required checks succeed (and likewise in `rvd_previous_followups`).
  Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/hooks/claude-stop-watch-guard.sh`: やりとりの記録から `lanes-watch.sh --until-wake` の起動を見分ける処理が、引用符を解釈する前に文字列を `;`・`&`・`|`・改行で分割し、前置きのコマンドも名前だけを飛ばしていたため、`;` などを含む引用パス・サブシェル `(...)` や波括弧 `{ ...; }` のグループ・コマンド先頭や途中のリダイレクト（Issue #1）、および `env -i`・`env -u VAR`・`exec -a`・`nice -n`・`nocorrect`・`zsh -o pipefail`・`zsh -fc` などの前置きコマンドやシェルのオプション付きの起動（Issue #2）を見落としていた不具合を直した。引用（単一・二重・`$'…'`・`\` エスケープ・行継続・`${…}` パラメータ展開・入れ子のコマンド置換）・コメント・リダイレクト・ヒアドキュメント（コマンド置換内を含む）を解釈してから区切りと括弧で分け、前置きコマンドとシェルの既知オプションおよび `-c`・コマンド置換・`eval`・`--until-wake`（省略形を含む）をたどるようにした。「起動なし」と言い切るのは確かに実行されない形だけにした（`grep` での調査・`echo`・`--check` や `--help` 付き・`command -v`・最後の状態で実行が無効なシェル（`zsh -fn`・`-o no_exec`。後ろの `+n` などで戻せば起動と見る）・引用した終わりの印のヒアドキュメント本文。引用していないヒアドキュメント本文の置換と、シェルが標準入力から読むヒアドキュメント・ヒアストリングの本文は拾う）。迷う書き方は止める安全側に倒す（関数を定義しただけの本体の起動・前置きやシェルの未知のオプション〔0 引数と 1 引数の両方を試す〕・終わりの印の行が見つからない `<<`〔`$((…))` の中の `<<` はヒアドキュメントと読まない〕）。
  / In `lanes/hooks/claude-stop-watch-guard.sh`, fixed false negatives where `lanes-watch.sh --until-wake` launches were missed when the path contained quoted `;`/`&`/`|`, when wrapped in `(...)` or `{ ...; }` groups or accompanied by redirections (Issue #1), or when preceded by wrapper/shell options such as `env -i`, `env -u VAR`, `exec -a`, `nice -n`, `nocorrect`, `zsh -o pipefail`, or `zsh -fc` (Issue #2). The hook now tokenizes shell quoting (single, double, `$'…'`, backslash escapes, line continuations, `${…}` parameter expansions, and nested command substitutions), comments, redirections, and here-documents (including inside command substitutions) before splitting on operators and parentheses, and parses wrapper/shell options as well as `-c`, command substitutions, `eval`, and `--until-wake` (including unambiguous abbreviations). Only forms that certainly do not run are treated as non-launches (`grep`, `echo`, calls with `--check` or `--help`, `command -v`, shells whose final option state disables execution such as `zsh -fn` / `-o no_exec`—a later `+n` re-enables it—and bodies of here-documents with a quoted delimiter); command substitutions in unquoted here-document bodies and here-document/here-string bodies read by a shell from standard input are checked. Ambiguous forms err on the safe side (launches inside a function body even if the function is only defined, unknown wrapper/shell options tried with both 0 and 1 arguments, and `<<` with no terminator line, while `<<` inside `$((…))` is not read as a here-document).
- `lanes/lanes_watch.py`（`run_mark`・`finished_lanes`）: 合間の軽い確認で `.pid`（および `.done`）を読むとき、`os.path.islink` のあとに別の 1 回の `os.stat(..., follow_symlinks=False)` の結果だけで判定していたため、確認の途中で `.pid` や `.done` がシンボリックリンクなどへ置き換わるとリンク自身の更新時刻・ファイル番号を拾ったり、親の `logs/` がシンボリックリンクに差し替わった先を辿ったりしえた不具合（Issue #19）を直した。親フォルダを `O_DIRECTORY | O_NOFOLLOW` で開き、対象を `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` で開いた記述子の `fstat` と同じフォルダ上の `stat(..., follow_symlinks=False)`（および親フォルダ自身）が同じ通常のファイル（大きさ・更新時刻も同じ）であることを確かめ、リンク・特殊ファイル（FIFO など）・読み取り不可・差し替えの途中ではその回は数えないようにした。
  / In `lanes/lanes_watch.py` (`run_mark` and `finished_lanes`), fixed a race where intermediate quick checks called `os.path.islink` followed by a single `os.stat(..., follow_symlinks=False)` without verifying the opened file, which could pick up a symlink's own timestamp/inode if `.pid` or `.done` was replaced mid-check or follow a replaced `logs/` symlink (Issue #19). Both files are now opened with `O_RDONLY | O_NOFOLLOW | O_NONBLOCK` inside a parent directory opened with `O_DIRECTORY | O_NOFOLLOW`, and counted only when `fstat` on the descriptor matches `stat(..., follow_symlinks=False)` on the directory (and the parent directory itself is unchanged) as the same regular file with matching size and mtime.
- `lanes/run-codex-review.sh`: `--mode delta` を明示して判定が `delta` になったとき（前回も `--mode delta` で `CLEAN`・条件一致・HEAD が子孫へ進んだとき）、比較の起点を前回レビューした HEAD に切り替えず比較起点（`origin/<LANES_BASE_BRANCH>` や `--base`）のままにしていた不具合と、前回 `CLEAN` と同じ HEAD で `--mode delta --force` を付けたときに `full` に戻らず `delta` のまま動いていた不具合を直した（Issue #40）。モードと起点の決め方を `run-claude-review.sh`・`run-gemini-review.sh` と同じ分岐にそろえ、3 つのレビューランチャすべてで同じ場面のテストを足した。`run-codex-review.sh` がレビュー再利用の条件に入るため、更新後の最初のレビューは前回 `CLEAN` の系列で 1 回 full になる（前回 `NEEDS_FIX` の系列は条件が揃えば delta のまま）。
  / In `lanes/run-codex-review.sh`, fixed two bugs where an explicit `--mode delta` that resolved to `delta` (after a previous `CLEAN` run with `--mode delta` and an advanced descendant HEAD) kept the integration base instead of switching to the previously reviewed HEAD, and where `--mode delta --force` on the same HEAD stayed in `delta` instead of falling back to `full` (Issue #40). Unified the mode and base selection with `run-claude-review.sh` and `run-gemini-review.sh`, and added matching tests across all three review launchers. Because `run-codex-review.sh` is part of the review reuse key, the first review after updating runs in full on a previously `CLEAN` series (a previously `NEEDS_FIX` series stays on delta when eligible).
- `skills/review-loop/SKILL.md`・`skills/lanes/SKILL.md`: v0.1.9 で足した読み取り専用の Gemini レビュー（`run-gemini-review.sh`）と `run-review.sh` の振り分け規則（`--engine`・系列の引き継ぎ・`LANES_REVIEW_GEMINI_PCT`（1〜99% 振り分け時の `logs/.<系列>.review-pick` を含む）・Gemini 実装分の除外・きれいな作業ツリーの前提）を反映し、「Gemini はレビューに使わない」などの古い記述を今の実装に合わせた。あわせて、round の決まり方、delta の再利用条件、3 回目（round 3）以降の P2/P3 後回し票の保存と必須検証成功時の `CLEAN` への引き上げ、前回指摘の重大度読取の範囲、周回上限（`LANES_REVIEW_MAX_ROUNDS`）の言い回しを実装にそろえた（Issue #41）。
  / Updated `skills/review-loop/SKILL.md` and `skills/lanes/SKILL.md` to reflect read-only Gemini review (`run-gemini-review.sh`, added in v0.1.9) and `run-review.sh` routing rules (`--engine`, series continuation, `LANES_REVIEW_GEMINI_PCT` including `logs/.<series>.review-pick` on 1-99% splits, exclusion of Gemini-implemented changes, and clean-worktree prerequisite), replacing stale "Gemini is not used for review" wording, and aligned the round resolution, delta reuse conditions, round-3+ followup saving vs. `CLEAN` promotion, previous-finding severity detection scope, and round-cap (`LANES_REVIEW_MAX_ROUNDS`) descriptions with the implementation (Issue #41).
- `lanes/tests/test-review-dedup.sh`: 子が再利用の記録を偽造してから `logs/` を書き込み不可にする場面（`lock-logs`）で、偽造する記録を実際に省略（`skip-same-head`）や `delta` が効く有効な `CLEAN` 記録にし、権限を戻した後に `logs/` の外の「使い回し禁止」の印によって省略も `delta` も阻止されること（および印を消せば実際に省略される有効な記録であること）を確かめるようにした（Issue #3）。
  / In `lanes/tests/test-review-dedup.sh`, updated the `lock-logs` tamper scenario to plant a valid `CLEAN` state record that would otherwise trigger `skip-same-head` or `delta`, verifying that the external `reuse-blocked` marker prevents both same-HEAD skipping and `delta` fallback after directory permissions are restored (and confirming in a control check that removing the marker causes the record to be reused) (Issue #3).
- `detach-run.sh`: 起動ログの親が、書かれたままの表記ではパスの長さの上限を超える（`./` を重ねた）とき、表記を整えた別の場所（`/dev/./…/null` なら `/dev/null`）を開いて
  コマンドを起動していた（0.1.11 から）。起動ログのフォルダを作った後で、書かれたままの表記の親をフォルダとして参照できることを確かめ、できなければ
  「起動ログのフォルダを作れない」で exit 1 にした（0.1.10 までと同じ。台帳にも載せない）（Issue #27）。
  / `detach-run.sh`: when the parent of the launch log exceeded the path length limit as written (padded with `./`), it opened a different, normalized
  location (`/dev/null` for `/dev/./…/null`) and started the command (since 0.1.11). After creating the launch-log directory it now checks that the
  parent is reachable as a directory exactly as written, and otherwise exits with 1 ("cannot create the launch-log directory"), as up to 0.1.10,
  without touching the ledger (Issue #27).
- `detach-run.sh --tmux`: 起動ログが端末（位置を持たない文字デバイス）のとき、読み口の位置を進められずに exit 2 で起動しなかった（付けない起動はできた）。
  位置を進めるのを普通のファイルだけにし、付けないときと同じに起動するようにした（画面には流さず、最初の行で「今は、起動ログの続きをこの画面に流せない」と断る）。
  画面の中の親は、流さない起動ログ（端末など）の読み口をすぐに、普通のファイルの読み口は流し終えた所（`--linger` の待ちの前）で閉じるので、コマンドが終われば、
  端末の持ち主（SSH・`script`・疑似端末の親の側）は `--linger` を待たずに終端を受け取れる（付けないときと同じ）（Issue #31）。
  / `detach-run.sh --tmux`: a terminal (a character device without a file position) as the launch log made it exit with 2 because the read side
  could not be seeked (it worked without `--tmux`). It now seeks only regular files and starts the command as without `--tmux` (nothing is
  forwarded to the pane, and the first line says so). The pane closes its read side of the launch log right away when it does not forward it
  (a terminal, for example), and for a regular file as soon as it has finished forwarding (before waiting for `--linger`), so once the command
  ends, whoever owns the terminal (SSH, `script`, the master side of a pseudo-terminal) gets end-of-file without waiting for `--linger`, as
  without `--tmux` (Issue #31).
- テスト: `lanes/tests/test-detach-run-tmux.sh` で、検査対象を起動して待つ所すべてに上限を置き（返らない退行で止まり続けない）、門を開ける直前の期限の場面に
  着いた印を必須にし、大量追記の場面では、上限を使い切っても読み口がすでに終端かを待たずに確かめ、赤のときは画面の中の親をプロセスグループごと止めて
  書き口を持つ子を残さないようにした。一時領域が、置いたファイルを直接実行できない設定（noexec）のときは、赤ではなく tmux の要る項目を省いて `緑(一部)` にする。
  `lanes/tests/test-detach-run-helper.sh` は、作業ツリーの `logs/` の直下の行き先の無いリンクを断ったときに台帳が変わらないこと・長さの上限を超える親・起動前点検の
  点検を確かめ、項目 6 の合格の表示を確かめている範囲に合わせた（Issue #27・#31）。
  / Tests: `lanes/tests/test-detach-run-tmux.sh` now bounds every wait for the script under test (a hanging regression no longer stalls the test),
  requires a marker that the last-moment gate-deadline scene was actually reached, checks once without waiting whether the pane output already
  reached its end when the flood scene runs out of time, and kills the pane's whole process group when that scene fails so no child keeps the
  output open. On a temporary directory that cannot execute files (noexec) it now skips the tmux items with `LANES_PARTIAL` instead of failing.
  `lanes/tests/test-detach-run-helper.sh` now checks that refusing a launch log under a dangling link directly in a worktree's `logs/` leaves the
  ledger unchanged, the over-long parent case, and the new `lanes-doctor.sh` check, and its item 6 pass message now matches what it checks (Issues #27, #31).
- `selftest.sh`: テストの前後でキットのリポを比べていないのに、最後の行が「キットのリポ: 変化なし」と出る場面が 2 つ残っていた（Issue #51）。
  `.git` がどこにも無いキット（git の管理外）は、今までどおり止めずに回すが、最後の行を「git の管理外（…前後でキットの中身が変わったかは比べていない）」にした。
  リポ全体は読めても一部（索引 `.git/index`・`packed-refs`・キットの中の読めないファイル・`info` や `hooks` のフォルダなど）を読めないときは、その部分が前後とも同じ失敗の扱いになって比べずに
  「変化なし」になる（索引・`packed-refs` のときは理由を出さずに落ちる）ことがあったので、テストを始めずに、読めない種類・その答え・直し方を出して exit 2 で止まるようにした
  （git が警告だけ出して飛ばす読めないフォルダ・読めない枝の ref・stash の記録は見分けない。追跡していたフォルダを同じ名前のファイルに置き換えた作業ツリーは読めない扱いにせず、
  `python3` が無いときは権限の直し方ではなく前提不足の見出しを出して exit 2 で止まる）。
  テストの後に読めなくなったときは「読めなくなった」と出して赤にする。あわせて、止めるときの git の答えが 1 行だけだと 8 文字で切れていたのを直した。
  / `selftest.sh`: two cases remained where the last line said "キットのリポ: 変化なし" (no change in the kit's repository) even though nothing
  was compared (Issue #51). A kit with no `.git` anywhere (not under Git) still runs without stopping, but the last line now says it is not under Git
  and that its contents were not compared. When the repository as a whole is readable but part of it is not (the index `.git/index`, `packed-refs`, an unreadable
  file inside the kit, `info` or `hooks` directories, and so on), the unreadable part used to produce the same failure value before and after and was reported as unchanged (or,
  for the index or `packed-refs`, the run died without a reason); it now exits with 2 before running any test, naming what it could not read, Git's or Python's answer,
  and how to fix it (items that Git skips with only a warning—unreadable directories, unreadable branch refs, and stash records—are not distinguished; a tracked directory
  replaced with a same-named file in the working tree is not treated as unreadable, and a missing `python3` stops with exit 2 under its own prerequisite message rather than
  permission-fix guidance). Anything that becomes unreadable during the tests is reported as such and turns the run red. A one-line Git answer shown when
  stopping is no longer cut off after 8 characters.
- `lanes/tests/test-conf-isolate.sh`: 5 節（作り物の汚染環境・未ログインの偽 `HOME` の下で実テストを直接回す確かめ）で、`selftest.sh` が別に回す重い 4 本
  （`test-chk-run.sh`・`test-chk-regressions.sh`・`test-review-dedup.sh`・`test-gemini-launcher.sh`）までまるごと通しで回していたため、このテスト 1 本で約 20 分かかっていた（Issue #54）。
  その 4 本の直接実行時の隔離は 2 節のプローブと 4 節の全テスト冒頭検査（`check_isolate_header`）で確かめられ、テスト本体は `selftest.sh` の実行で回るため、
  5 節の直接実行は軽い 4 本（`test-stop-guard.sh`・`test-cleanup-pg-failures.sh`・`test-lanes-monitor.sh`・`test-prepare-screen-qa.sh`）だけに絞った
  （`test-conf-isolate.sh` 単体は約 1 分に短縮）。あわせて、`selftest.sh`・`README.md`・`README.en.md`・`CONTRIBUTING.md`・`lanes/README.md` の `selftest.sh` 所要時間の目安を更新した。
  / `lanes/tests/test-conf-isolate.sh`: section 5 (running real test scripts directly under a synthetic polluted environment and an unlogged-in fake
  `HOME`) previously ran four heavy tests (`test-chk-run.sh`, `test-chk-regressions.sh`, `test-review-dedup.sh`, and `test-gemini-launcher.sh`) in full
  even though `selftest.sh` runs them separately, making this single test take about 20 minutes (Issue #54). Because direct-run isolation for those
  scripts is already covered by the probes in section 2 and the startup-line check across all tests in section 4 (`check_isolate_header`), and the test
  bodies themselves run under `selftest.sh`, section 5 now runs only the four lightweight tests (`test-stop-guard.sh`, `test-cleanup-pg-failures.sh`,
  `test-lanes-monitor.sh`, and `test-prepare-screen-qa.sh`), cutting `test-conf-isolate.sh` alone to about a minute. Updated the `selftest.sh` runtime
  estimates in `selftest.sh`, `README.md`, `README.en.md`, `CONTRIBUTING.md`, and `lanes/README.md` accordingly.
- `lanes/run-gemini.sh`: 道具の許可で断られた（`result.denied_actions` が空でない）あと、最初の 1 行（「これから確認します」など）だけ出して終わると、
  応答が空でないため `EXIT:0`（成功・変更なし）になっていた不具合を直した（Issue #53）。道具を断られ、かつ作業ツリーに変更が無いとき（または従来どおり
  応答が空のとき）は、応答の有無に関わらず `EXIT:3`（メモに断られた操作の名前）にする。断られた後に別のやり方で許可範囲の変更とメッセージと応答を残して
  `SUCCESS` になったときは、今までどおり成功になる。
  / `lanes/run-gemini.sh`: when a tool call was denied (`result.denied_actions` non-empty) after printing only a short opening line, the non-empty
  response previously caused the run to finish with `EXIT:0` ("no changes") as a false success (Issue #53). Runs with denied actions and no working-tree
  changes (or an empty response, as before) now exit with 3 and record the denied action names regardless of whether response text is present; runs that
  leave allowed changes, a commit message, and a non-empty response with `SUCCESS` after a denial still succeed as before.
- `lanes/run-gemini.sh`: `--allow-path` に作業場所で既にあるフォルダを末尾の `/` 無し（例: `--allow-path src`）で渡すと、完全一致のファイル指定として
  起動し、レーンが最後まで働いた後の保存段階で範囲外（`EXIT:4`）になっていた不具合を直した（Issue #45）。起動前の検査（`--dry-run` を含む）で、末尾 `/` 無しの
  値が作業場所内の既存のフォルダ（シンボリックリンクを除く実ディレクトリ）を指していたら、`agy` を起動せずに案内（「フォルダなら git が記録する綴りに合わせて
  末尾に `/` を付ける」。入力をそのまま正解例として表示しない）を出して `EXIT:2` で止める。保存前・保存時の検査（`check`・`stage`）は変えず、まだ無いパスと
  フォルダへのシンボリックリンク自体は今までどおり完全一致（`/` 無し）として扱い、利用者向けの説明（`docs/roles.md`・`lanes/README.md`・`skills/lanes/SKILL.md`）にも
  フォルダへのリンク自体を変えるときは `/` を付けないことを明記した。
  / `lanes/run-gemini.sh`: passing an existing directory to `--allow-path` without a trailing `/` (for example, `--allow-path src`) previously started as
  an exact-file rule and failed with `EXIT:4` only at commit time after the lane finished working (Issue #45). Pre-launch validation (including
  `--dry-run`) now stops before starting `agy` with `EXIT:2` and a hint to add a trailing `/` matching the path spelling recorded by `git` (without echoing
  the raw input as a suggested path) when a value without `/` points to an existing non-symlink directory inside the worktree; post-run `check` / `stage`
  validation is unchanged, non-existent paths and directory symlinks continue to be treated as exact matches (without `/`), and the user-facing docs
  (`docs/roles.md`, `lanes/README.md`, `skills/lanes/SKILL.md`) now note not to add `/` when updating a directory symlink itself.
- `lanes/tests/test-gemini-launcher.sh`: `noout` の場面で `export GEMINI_NOOUTPUT_SEC=2` と置いた値が次の `scratch_links` の場面まで残り、並列実行などの負荷で
  無出力停止（`EXIT:8`）になっていた不具合と、`active_test` の場面で子の睡眠時間（4 秒）と idle 猶予（`GEMINI_IDLE_GRACE=5`）の差が 1 秒しかなく負荷で揺れていた
  不具合を直した（Issue #56）。短い `GEMINI_NOOUTPUT_SEC=2` は `noout`・`noout_links` の呼び出しにだけ付け（`export` しない）、`active_test` は見張りの時計と両ログの
  更新時刻を同じ固定基準にそろえて子が生きたまま `GEMINI_IDLE_GRACE=10` の猶予超過判定を 1 回通してから解放する形にし、スタブの `agy` が受け取った時間の見張り値を含む
  起動印を一時ファイル経由で一度に公開して場面ごとに固定の期待値と照合するようにした。
  / `lanes/tests/test-gemini-launcher.sh`: fixed two load-sensitive test flakes (Issue #56): `export GEMINI_NOOUTPUT_SEC=2` in `noout` leaked into the
  following `scratch_links` case and could trigger a false no-output stop (`EXIT:8`) under load, and `active_test` left only a 1-second margin between the
  child's 4-second sleep and `GEMINI_IDLE_GRACE=5`. Scoped `GEMINI_NOOUTPUT_SEC=2` to the `noout` and `noout_links` invocations without `export`, updated
  `active_test` to align the monitor clock and both log modification times on a fixed epoch and advance once past `GEMINI_IDLE_GRACE=10` while the child is
  still alive before releasing it, and atomically published the stub `agy` startup marker containing the received timer settings via `os.replace` to assert
  the expected values without racing against early stops.
- `chk-run.sh`（と問い合わせ `--query`）の入力の指紋づくりが、普通のファイルかを確かめた直後に FIFO（名前付きパイプ）へ差し替えられたファイルや、
  確認コマンドが名前で呼ぶ `PATH` の中の実行できる FIFO を開くところで、書き手が現れるまで止まりえた（Issue #7）。指紋のために中身を読む所
  （入力のファイル・追跡ファイル・リンクの行き先・生成物・確認コマンドの実行ファイルとその `#!`・`.lanes/check.sh`）は、1 つの関数で、待たずに開いて
  （`O_NONBLOCK`）、開いた後の記述子で普通のファイルかを確かめるようにした。普通のファイルでなければ中身を証明できないので記録しない
  （`record=no reason=unresolvable（…読めないファイル: <パス>）` など。問い合わせは `reuse=no reason=unresolvable`）。普通のファイルの指紋は変わらない。
  / Fingerprinting in `chk-run.sh` (and `--query`) could block until a writer appeared when a file was swapped for a FIFO (named pipe) right after
  being checked as a regular file, or when the check command named an executable FIFO on `PATH` (Issue #7). Every place that reads file contents for
  the fingerprint (inputs, tracked files, link targets, build outputs, the check command's executables and their `#!` line, `.lanes/check.sh`) now
  goes through one helper that opens without blocking (`O_NONBLOCK`) and checks the type on the opened descriptor. Anything that is not a regular file
  is not recorded (for example `record=no reason=unresolvable（…読めないファイル: <path>）`; `--query` answers `reuse=no reason=unresolvable`). Fingerprints of
  regular files are unchanged.
- テスト: `lanes/tests/test-chk-regressions.sh` の「開始時刻の一時取得失敗を取り直して停止する」は、模擬の確認コマンドが取り直しより先に終わると
  （監督役も先に終わり、`chk-run.sh` は正しく取り直しを打ち切る）、Issue で報告された形で赤になる（偽の `ps` を 1 回 2 秒に遅くすると毎回再現する。Issue #30）。模擬の確認コマンドを、取り直しが本物の `ps` に
  届くまで待たせ（待つ側だけに上限 20 秒）、赤のときは 3 つの条件（終了コード・停止の文言・失敗の残り回数）のどれが外れたかを出すようにした。
  `lanes/tests/test-common-process.sh` は、ほかの処理がプロセスを次々に作る負荷の下で、監督役の回収（TERM を無視する孫の停止を含む）に 15〜35 秒
  かかり、テストの待ち（20 秒）が先に切れて赤になっていたので、回収を待つ上限を 90 秒にし、終了コードが期待と違うときは実際の値と `.done` の
  note を出すようにした。模擬の子・孫の寿命は待ちの上限より長くし（待ちの途中で自然に消えて、止める合図を送れない不具合でも合格になる、を防ぐ）、
  テストの終わりには緑でも赤でも自分で終わらせて残さない。どちらも確かめている中身（期待値）は変えていない（重い負荷の下で、シグナルで止めたランチャの停止の待ち（12 秒）が
  先に切れて終了コード 3（回収未確認）になる形は残る。監督役の作りの話なので別に扱う）。
  / Tests: the "retry the start time after transient lookup failures, then stop" item in `lanes/tests/test-chk-regressions.sh` fails in the reported
  way when the mock check command finishes before the retries (the supervisor ends first and `chk-run.sh` correctly stops retrying); slowing the fake
  `ps` to 2 seconds per call reproduces it every time (Issue #30). The
  mock now waits until the retry reaches the real `ps` (only the waiting side has a 20-second limit), and a failure names which of the three
  conditions (exit code, stop message, remaining failures) broke. In `lanes/tests/test-common-process.sh`, under load from processes being created
  rapidly, the supervisor took 15–35 seconds to reap (including a grandchild that ignores TERM) and the test's 20-second wait expired first; the reap
  wait is now 90 seconds, and an unexpected exit code is reported with the actual value and the `.done` note. The mock children and grandchildren
  now live longer than that wait (so one that dies on its own mid-wait cannot hide a bug that never signals it), and they always end themselves when
  the test finishes, whether it passes or fails. Expected values are unchanged
  (under heavy load, a signalled launcher can still give up its 12-second stop wait and exit 3 (reaping unconfirmed); that is a supervisor design
  matter handled separately).
- 書く先・読む先が FIFO（名前付きパイプ）だと止まっていた所を直した。dry-run の指示書（`<label>.dry-run.prompt.md`）、`prepare-screen-qa.sh` のプロンプトと meta、
  `chk-run.sh` の `fetch.log`・`merge.log`・`check.log`・`check-state.json` は、シェルの `>` で開いていたので、名前で確かめた後（または確かめないまま）FIFO に
  差し替えられると、読み手が現れるまで止まっていた。`.pid`・scratch の `.lane`・監督役の状態ファイルを読む所（`sed`・`open`）も、書き手が現れるまで止まっていた。
  書く所は新しい部品 `_common.sh` の `lanes_write_file`（`LANES_REGULAR_IO`）を通し、待たずに開いた記述子で普通のファイル（リンク数 1）かを確かめてから書く
  （FIFO・symlink・ハードリンク・フォルダ・親のフォルダの symlink なら書かずに止まる。普通のファイルは今までどおり同じファイルを置き換える）。読む所は待たずに開いて
  確かめ、普通のファイルでなければ「読めない」として、今までの読めないときと同じ道を通る。`chk-run.sh` は、出力の名前に普通のファイルでない物かハードリンクが
  前からあれば、何も回さずに exit 2 で止め、確認済みの記録（`passed.tsv`）が普通のファイルでないときも同じにした。`check.log` の出力の順番・終了コード・
  確認コマンドの監督役の止め方は変えていない（Issue #6）。
  / Fixed hangs on FIFOs (named pipes) at places that write or read. The dry-run prompt (`<label>.dry-run.prompt.md`), the prompt and meta of
  `prepare-screen-qa.sh`, and `fetch.log`, `merge.log`, `check.log` and `check-state.json` of `chk-run.sh` were opened with the shell's `>`, so a
  FIFO put in place after the name check (or with no check) blocked until a reader appeared. Reads of `.pid` files, the scratch `.lane` file and
  the supervisor state file (`sed`, `open`) blocked until a writer appeared. Writes now go through a new part, `lanes_write_file` in `_common.sh`
  (`LANES_REGULAR_IO`), which checks on a descriptor opened without waiting that the target is a regular file with one link before writing (it
  refuses FIFOs, symlinks, hard links, directories and a symlinked parent directory; a regular file is still overwritten in place). Reads open
  without waiting and check the type; anything other than a regular file counts as unreadable and takes the existing unreadable path.
  `chk-run.sh` now exits with 2 before running anything when an output name already holds something other than a regular file, or a hard link,
  and does the same when the check record (`passed.tsv`) is not a regular file. The output order of `check.log`, the exit code and the way the
  check command's supervisor is stopped are unchanged (Issue #6).
- テスト: `lanes/tests/test-fifo-writes.sh` を足した。書く部品と読む部品、状態ファイルを確かめた直後の差し替え、`chk-run.sh` の出力と記録、
  `prepare-screen-qa.sh`、dry-run を持つ 6 つのランチャを、上限つきの待ち（時間切れなら子のプロセスグループごと止める）で確かめる。
  `lanes/tests/test-gemini-review.sh` の dry-run の項目は、下の「変えたこと」に合わせ、リンクの指示書を置き換えずに exit 2 で断ることを確かめるようにした（Issue #6）。
  / Tests: added `lanes/tests/test-fifo-writes.sh`. It checks the write and read parts, a swap right after a state file is checked, the outputs and
  record of `chk-run.sh`, `prepare-screen-qa.sh`, and the six launchers that have a dry-run, all with bounded waits (on timeout the child's whole
  process group is killed). The dry-run item in `lanes/tests/test-gemini-review.sh` now expects a linked prompt to be refused with exit 2 instead
  of replaced, matching the change below (Issue #6).
- テスト: `tests/test-selftest-guard.sh` を直接回したとき、わざと赤にした `selftest.sh` の作業フォルダ（`st.*`）が呼び出し元の `TMPDIR` に、偽テスト 3 本の引数なし `mktemp -d` のフォルダが一時領域（macOS では利用者の一時領域）に残っていたのを、どちらもこのテスト自身の一時フォルダの下に置き、通ったときは終わりに消え、赤のときはテストの一時フォルダごと残して FAIL の行に場所を出すようにし（子の `zsh` の `TMPPREFIX` も `export` して同じ一時フォルダの下に閉じ込める）、偽テスト 3 本の一時フォルダが差し替え先の下にあること・子の `zsh` に `TMPPREFIX` が届くこと・前後で呼び出し元の `TMPDIR` の数が増えないこと（と `TMPDIR` 差し替えを外した写しではその数比べで赤になる対照）の確かめを足した（Issue #58）。
  / Tests: running `tests/test-selftest-guard.sh` directly no longer leaves intentionally failed `selftest.sh` working directories (`st.*`) in the caller's `TMPDIR` or no-argument `mktemp -d` directories from the three fake tests in the system/user temporary directory; both now stay under the test's own temporary directory and are removed when the test passes (kept, with the path shown in the FAIL line, when it fails) (`TMPPREFIX` is also exported so child `zsh` processes keep their temporary files there), and the test now checks that the three fake tests' directories live under the redirected path, that child `zsh` processes receive `TMPPREFIX`, and that the caller's `TMPDIR` gains no entries (with a negative check on a copy without the `TMPDIR` redirection) (Issue #58).
- `_common.sh` の監督役（`lanes_start_child`。AI の CLI を起動するところ）: 子に、監督役の `python3` から見えた環境変数を渡していた。Mac の `python3` は
  本物の前に入口（pyenv の shims・Xcode の `/usr/bin/python3` など）を通ることが多く、入口が環境変数を書き換える（pyenv は `PATH` の先頭と `PYENV_DIR`、
  Xcode は `MANPATH` など）ので、子はランチャのシェルと少し違う環境で動いていた。0.1.3 の `detach-run.sh`（#8）と同じく、ランチャのシェルの環境変数を
  パイプで監督役へ渡し、子にはそれと合言葉（`LANES_PROCESS_TOKEN`）だけを渡すようにした（値はファイル・引数に書かない）。受け取れないときは子を起動せず、
  監督役は終了コード 3 で終わる。動きが変わる点: 入口や `python3` 自身が足していた環境変数（ロケール未設定時の `LC_CTYPE` など）は子に渡らず、子のコマンドを
  名前で探す `PATH` もランチャのシェルのものになる（直に起動したときと同じ）。`chk-run.sh` の確認コマンドは、今までどおり監督役の `python3` から見えた
  環境変数で動く（Issue #9）。
  / The supervisor in `_common.sh` (`lanes_start_child`, which starts the AI CLIs) passed children the environment as seen by its `python3`. On a Mac,
  `python3` often goes through an entry point first (pyenv shims, Xcode's `/usr/bin/python3`, …) that rewrites environment variables (pyenv: the front of
  `PATH` and `PYENV_DIR`; Xcode: `MANPATH`, …), so children ran in a slightly different environment from the launcher's shell. As with `detach-run.sh` in
  0.1.3 (#8), the launcher's shell now hands its environment to the supervisor over a pipe, and children get exactly that plus the token
  (`LANES_PROCESS_TOKEN`); values are not written to files or arguments. If it cannot be received, no child is started and the supervisor exits with 3.
  Behavior change: variables added by the entry point or by `python3` itself (such as `LC_CTYPE` when no locale is set) no longer reach children, and the
  `PATH` used to look up the child command by name is the launcher shell's (the same as a direct start). The check command of `chk-run.sh` still runs
  with the environment as seen by the supervisor's `python3` (Issue #9).
- `_common.sh` の監督役: 機械が混んでいる（`ps` 1 回が遅い）と、止めたランチャが、回収できているのに終了コード 3（回収未確認）で終わっていた。監督役は、
  新しく現れたプロセス 1 つごとに `ps` を呼んで所属を確かめ（外側の見張りが起動する `ps` も新しいプロセスとして数える）、外側は 12 秒で待つのをやめていた
  （偽の `ps` を 1 回 0.3 秒にすると 3 になった）。所属の確認を、見回り 1 回につき `ps` 1 回にまとめ（開始時刻も同じ行で照合する）、送る直前の照合も
  メンバーごとではなく 1 回取った一覧で行うようにした。外側の待ちの上限は、平常時は今までどおり 12 秒ほどで、`ps` が遅いときは、外側が測った `ps` 1 回の
  時間に合わせて延ばす（12 秒 + 40 × その最長。`ps` 1 回は 3 秒で打ち切るので最長 132 秒）。外側の見張りの `ps` が一時的に失敗しても、すぐには 3 にしない。
  回収を本当に確かめられないとき（監督役が再試行を続ける）は、今までどおり上限で 3 と `.done` の理由になる。`lanes/tests/test-common-process.sh` に、
  `ps` 1 回 1 秒の遅れで TERM を無視する孫 3 本を回収して 143 で終わる場面と、監督役から見た `ps` が失敗し続けると上限で 3 になる場面を足した
  （既存の「独立直後の孫への個別 `ps` 障害」の偽の `ps` は、まとめた形（番号の並び）に合わせた。確かめている中身は同じ）（Issue #57）。
  / The supervisor in `_common.sh`: on a busy machine (slow `ps`), a stopped launcher exited with 3 (reaping unconfirmed) even though reaping
  succeeded. The supervisor ran `ps` once per newly seen process to check membership (counting the `ps` started by the outer watcher as new processes
  too), and the outer side gave up after 12 seconds (a fake `ps` taking 0.3 seconds per call was enough to get 3). Membership is now checked with one
  `ps` per patrol (start times are matched on the same line), and the check just before sending a signal uses one listing instead of one per member.
  The outer wait is still about 12 seconds normally; when `ps` is slow it is extended by the slowest `ps` call the outer side measured
  (12 seconds + 40 × that, capped at 132 seconds since one `ps` call is cut off at 3 seconds). A transient failure of the outer watcher's `ps` no longer
  means 3 right away. When reaping truly cannot be confirmed (the supervisor keeps retrying), it still ends with 3 and a reason in `.done` at the cap.
  `lanes/tests/test-common-process.sh` gains a case that reaps three TERM-ignoring grandchildren and exits with 143 when each `ps` call takes 1 second,
  and a case that ends with 3 at the cap while the supervisor's `ps` keeps failing (the fake `ps` of the existing "per-process `ps` failure for a
  just-detached grandchild" case now matches the batched form (a list of process IDs); what it checks is unchanged) (Issue #57).
- テスト: `tests/test-selftest-guard.sh` の「キットの `.git` が無い場所を指している」場面が、git の答えを `fatal: not a git repository` と決め打ちで
  確かめていたため、この場面で別の文言を返す git（例: `fatal: gitfile does not point to a valid repository: …`）が `PATH` の先にあると、`selftest.sh` に
  問題が無くても赤になっていた。`selftest.sh` と同じ条件で同じ git を呼び、その答えの最初の行が `git の答え: ` のあとに途中で切れずに出ていることを
  確かめるようにした（答えが空なら赤）。あわせて、`kit_answer` を直す前の形（行を配列に入れずに切り出す）に戻した写しでは赤になることの対照を足した
  （その git がこの場面で 2 行以上答えるときは、1 行だけの答えの場面を作れないので、対照だけ `LANES_PARTIAL` で省く）（Issue #73）。
  / Tests: the "kit `.git` points to a missing location" case in `tests/test-selftest-guard.sh` expected the literal `fatal: not a git repository`,
  so it failed with a Git that words this case differently (for example `fatal: gitfile does not point to a valid repository: …`) first on `PATH`,
  even though `selftest.sh` was fine. It now calls the same Git under the same conditions as `selftest.sh` and checks that the first line of that
  answer appears in full after `git の答え: ` (an empty answer fails). A control case now checks that a copy whose `kit_answer` is reverted to the
  old form (slicing without putting the lines into an array) fails (if that Git answers this case with two or more lines, the one-line case cannot
  be built, so only the control is skipped with `LANES_PARTIAL`) (Issue #73).

### 変えたこと / Changed
- `lanes/hooks/claude-stop-watch-guard.sh`・`lanes/lanes_watch.py`: Stop フックが「このセッションが司令塔として見張りを使っている」を決めるのに、やりとりの記録のコマンドの文字をシェルの文法を真似て読むのをやめ、
  実際に動いた見張りが残す印で見分けるようにした。`lanes-watch.sh --until-wake` の見張りは、動き始めたときから、Claude Code が Bash ツールのコマンドに渡すセッションの番号
  （環境変数 `CLAUDE_CODE_SESSION_ID`。Stop フックに渡る `session_id` と同じ値）を心拍の記録（`.lanes-watch.heartbeat`）の `session` に書き、フックはそれがこのセッションと完全に一致したときだけ止める
  （`--check` が `WATCH OK` でない・動いているレーンか次工程待ちがある、の条件と、2 回目は止めない・失敗したら止めない、は今までどおり）。
  コマンドの書き方の端の形（`env -S`・`$((`・行継続の終わりの印・子のシェルへ渡るヒアドキュメントなど）で見落とす・見張りを使っていないセッションを止める、が無くなった（Issue #67）。
  登録のしかたは変わらない。`--until-wake` なしの常駐が動き始めると印は消える。`env -i` で環境を空にした起動・Claude Code の外からの起動は印を書けないので知らせない
  （`LANES_COMMANDER=claude` のときは、その見張りが標準エラーに注意を 1 行出す。標準出力には混ぜず、標準エラーが閉じていれば出さない）。tmux の中で起動した見張りは、tmux を立ち上げたときの別のセッションの番号を受け継ぐことがあるので、見張りは Bash ツールのバックグラウンド実行で起動する。
  **キットを更新したら、動いている見張りを一度かけ直す**（更新前のコードで動いている見張りは印を書かないので、かけ直すまでフックは知らせない）。
  / `lanes/hooks/claude-stop-watch-guard.sh` and `lanes/lanes_watch.py`: the Stop hook no longer decides whether the session is the commander by parsing the shell
  commands in the transcript. A `lanes-watch.sh --until-wake` watcher now writes the session ID that Claude Code passes to Bash tool commands
  (`CLAUDE_CODE_SESSION_ID`, the same value as the Stop hook's `session_id`) into the `session` field of its heartbeat (`.lanes-watch.heartbeat`) from the moment it starts,
  and the hook blocks only when that value exactly matches its own session (the `--check`-not-`WATCH OK` and running/waiting-lane conditions, never blocking the second time,
  and never blocking on failure are unchanged). Edge cases of command syntax (`env -S`, `$((`, line-continued delimiters, here-documents passed to child shells, and so on)
  no longer cause missed launches or blocks in sessions that do not use the watcher (Issue #67). Hook registration is unchanged. Starting a resident watcher (without `--until-wake`)
  clears the mark. Watchers started with an emptied environment (`env -i`) or from outside Claude Code cannot write the mark, so the hook does not report them
  (with `LANES_COMMANDER=claude` such a watcher prints a one-line note on stderr; it never goes to stdout and is skipped when stderr is closed). A watcher started inside tmux may inherit another session's ID from the environment
  tmux was first started with, so start the watcher with the Bash tool's background execution. **After updating the kit, re-arm the running watcher once** (a watcher running the old code
  writes no mark, so the hook stays silent until it is re-armed).
- dry-run（`run-claude.sh`・`run-gemini.sh`・`run-codex-review.sh`・`run-claude-review.sh`・`run-gemini-review.sh`・`run-qa.sh` の `--dry-run`）と
  `prepare-screen-qa.sh` は、書く前に本物の起動と同じ `logs/` の検査を通すようにした。`logs/` が symlink のとき・`logs/` の中に symlink・ハードリンク・
  FIFO などがあるときは、今までは書いていた場面でも、書かずに exit 2 で止まる（`<label>.dry-run.prompt.md` がリンクのときも、置き換えずに止まる。
  `run-gemini-review.sh` は今までリンクを新しいファイルに置き換えていた）。`logs` の名前そのものが FIFO・普通のファイル・行き先の無い symlink のときは、
  本物の起動と `prepare-screen-qa.sh` も、`logs` を作る `mkdir` の失敗（exit 1）ではなく、検査の理由を出して exit 2 で止まる。`prepare-screen-qa.sh` は
  `logs` のリンクを展開せずに扱うようにし、検査の後に作業ツリーの外を指すリンクへ差し替えられても、その先へ台帳・プロンプト・meta を書かない。
  止まったら、出た一覧の中身を確かめてから消す。`lanes/README.md` の 1 章・7 章・10 章・13 章・
  15 章（テストの表）・16 章（落とし穴のメモ）に書いた（Issue #6）。
  / The dry-run of `run-claude.sh`, `run-gemini.sh`, `run-codex-review.sh`, `run-claude-review.sh`, `run-gemini-review.sh` and `run-qa.sh`, and
  `prepare-screen-qa.sh`, now pass the same `logs/` check as a real launch before writing. When `logs/` is a symlink, or `logs/` contains a
  symlink, a hard link, a FIFO or similar, they now exit with 2 without writing, even in cases where they used to write (a linked
  `<label>.dry-run.prompt.md` is also refused rather than replaced; `run-gemini-review.sh` used to replace it with a new file). When the name
  `logs` itself is a FIFO, a regular file or a dangling symlink, a real launch and `prepare-screen-qa.sh` now also exit with 2 and give the
  check's reason, instead of failing in the `mkdir` that creates `logs` (exit 1). `prepare-screen-qa.sh` no longer resolves a `logs` symlink,
  so if `logs` is replaced with a link pointing outside the worktree after the check, it does not write the ledger, prompt or meta there.
  If this happens, check the listed entries before removing them. Documented in `lanes/README.md` (chapters 1, 7, 10 and 13, the test table
  in chapter 15 and the pitfall notes in chapter 16) (Issue #6).
- 説明: `lanes/README.md` の 12 章（`detach-run.sh`）の起動例を `zsh -f` にそろえ（スクリプトより先に利用者の `.zshenv` を動かさない）、`parameters` という名前の
  環境変数があると `detach-run.sh` が exit 2 で止まること（zsh の特別な表と同じ名前。キットのランチャもこの表を読む）と、端末を起動ログにできることを書いた（Issue #27・#31）。
  / Docs: the launch example in chapter 12 of `lanes/README.md` (`detach-run.sh`) now uses `zsh -f` (so the user's `.zshenv` does not run first),
  and the chapter now notes that an environment variable named `parameters` makes `detach-run.sh` exit with 2 (it shadows zsh's special table,
  which the kit's launchers also read) and that a terminal can be used as the launch log (Issues #27, #31).
- `_common.sh` の監督役: 止めたランチャが監督役の回収を待つ間、0.1 秒ごとに全プロセスの一覧（`ps -axo`）を取っていたのを、監督役 1 つだけを聞く形にした
  （監督役が終わった後は `ps` も呼ばない）。番号が空いたかは OS に直接聞き、`ps` の失敗を「終わった」と読まない（確かめられないまま上限に着けば、今までどおり 3）。
  1 つの番号だけを聞く `ps` は全プロセスの一覧の `ps` より 10 倍ほど軽く、その時間だけでは監督役（一覧を何度も取る）の遅さを測れないので、上限に着いても
  終わらないときだけ一覧を 1 回取って重さを測り、延ばせるなら待ち続ける（平常の停止では一覧を取らない）。開始時刻の照合・TERM を 1 回だけ送ること・
  待ちの上限の式（12 秒 + 40 × `ps` 1 回の最長。最長 132 秒）は変えていない。あわせて、監督役の停止の最後で同じ所属の確認が続けて 2 回あったのを 1 回に
  まとめ、停止 1 回あたりの `ps` を 1〜2 回減らした。`lanes/tests/test-common-process.sh` に、外側が平常の待ちの間に全プロセスの一覧を取らないこと・
  一覧だけが 1 回 2 秒かかっても止めたランチャが 143 で終わること・外側の `ps` が失敗し続けると上限で 3 になること・監督役の止め方でも開始時刻が
  合わなければ TERM を送らないこと・停止の最後にメンバーが残れば回収未確認になることを足した（Issue #64）。
  / The supervisor in `_common.sh`: while a stopped launcher waits for the supervisor to finish reaping, it no longer lists every process (`ps -axo`)
  every 0.1 seconds; it asks about the supervisor alone (and runs no `ps` once the supervisor is gone). Whether the process ID is gone is asked of the
  OS directly, so a failed `ps` is not read as "finished" (reaching the cap while unconfirmed still means 3). Because a single-process `ps` is about
  ten times lighter than the full listing the supervisor keeps taking, its time alone cannot gauge how slow the supervisor is; only when the cap is
  reached and the supervisor is still there does the outer side take one listing to measure its cost and keep waiting if the cap can be extended
  (a normal stop takes no listing). Start-time matching, sending TERM only once, and the cap formula (12 seconds + 40 × the slowest `ps` call, at most
  132 seconds) are unchanged. The membership check that ran twice in a row at the end of the supervisor's stop is now done once, saving one or two
  `ps` calls per stop. `lanes/tests/test-common-process.sh` gains cases checking that the outer side takes no full listing during the normal wait,
  that a stopped launcher still ends with 143 when only the full listing takes 2 seconds per call, that a persistently failing outer `ps` ends with 3
  at the cap, that the supervisor stop path also sends no TERM when the start time does not match, and that a member left at the end of a stop is
  reported as reaping unconfirmed (Issue #64).

## [0.1.16] - テストを手元の設定から切り離し、レビューの判定の数え落としと合格への化けを直す / Isolate tests from local settings and stop review verdicts from miscounting or turning into false passes

### 直したこと / Fixed
- `lanes/tests/test-*.sh` を `selftest.sh` を通さず直接回したとき（`zsh -f lanes/tests/test-chk-run.sh` など）、利用者の設定ファイル
  （`${XDG_CONFIG_HOME:-~/.config}/lanewright/lanes.conf`）や呼び出し元の環境変数・子のシェルの起動設定（`BASH_ENV`・`~/.zshenv`）・本物の
  `HOME` の設定（`.gitconfig`・`.gemini/antigravity-cli`）・git のシステム設定（`/etc/gitconfig` などの `trace2.*`・フック・署名）を読んで赤になり、
  「未設定」を試す場面で利用者の確認コマンド（`LANES_CHECK_CMD`）などが実際に動いていた（Issue #25）。`lanes/tests/_git-isolate.sh` に `selftest.sh` と共通の
  隔離実行処理（`lanes_test_exec_isolated` / `lanes_test_conf_isolate`）を置き、直接実行でも `selftest.sh` や親のテストからの起動でも毎回、
  空の環境（`env -i`）から決めた変数（`.config` と空の `.gemini/antigravity-cli` を持つ一時 `HOME`・一時 `TMPDIR` / `TMPPREFIX`・スタブ CLI と
  偽 `gh`・`PYTHONDONTWRITEBYTECODE=1`・`GIT_ALLOW_PROTOCOL=file`・`GIT_CONFIG_NOSYSTEM=1`・`LANES_PRIVATE_DENYLIST` / `LANES_TEST_SOCKET_ROOT` /
  `LANES_LINT_STRICT` と、親のテストが子へ渡す決まった一覧の制御値、試験専用の `LANES_TEST_TOOLS`）だけを渡して自分自身を起動し直すようにし、
  `lanes/tests/test-*.sh` の全本で `lanes_test_conf_isolate … "$0" "$@"; shift` と呼ぶようにした（起動し直した子は先頭の内部引数
  `--lanes-internal-reexec` だけで見分け、環境変数・`HOME` の中のファイル・プロセス番号では見分けないため、受け継いだ印・似せた証票・無関係な
  生存中のプロセス番号があっても隔離は省かれない。`LANES_CHECK_CMD`・`LANES_CONF`・`BASH_ENV`・`ZDOTDIR`・認証の変数・`GIT_CONFIG*` は子へ渡さない。
  使う CLI の組み合わせは `selftest.sh --every-profile` が構成ごとに置く `LANES_TEST_TOOLS` で決め、利用者の `LANES_TOOLS` は `--keep-tools` の
  テストでだけ使う。テスト内で明示した `GIT_CONFIG_GLOBAL`・`GIT_CONFIG` は保たれる。ソケット逃がし先未指定時は元の浅い一時領域を使い
  （`selftest.sh` はシンボリックリンクを展開しない短いパスのまま）、空の指定は空のまま、指定した絶対パスはリンクを展開せずに渡す。成功（終了コード 0）なら
  一時領域ごと消し、失敗（77 を含む）のときと、親のテストが成功した子の調査ログを後から読むために `LANES_TEST_KEEP_TMP=1` を付けたときは、一時 `HOME`
  などだけを消して子が残した調査ログは残す。一時ディレクトリを作れないときは未隔離のまま進めず非 0 で終了し、Git 変数の除去も一時ファイルに依存しない）。
  `selftest.sh` 自身も、git 変数を外した直後に `GIT_CONFIG_NOSYSTEM=1` を置き、キットの状態確認の `git` が git のシステム設定を読まないようにした。
  `tests/test-selftest-guard.sh` のソケット逃がし先の確認は、`/tmp/` で始まるかではなく、呼び出し元が許した一時領域の中にあるかで見るようにした
  （`TMPDIR=/tmp/<専用フォルダ>` を明示した実行を誤って赤にしない）。
  / Running a test under `lanes/tests/test-*.sh` directly without `selftest.sh` (such as `zsh -f lanes/tests/test-chk-run.sh`) read the user's
  config file (`${XDG_CONFIG_HOME:-~/.config}/lanewright/lanes.conf`), caller environment variables, child shell startup files (`BASH_ENV`,
  `~/.zshenv`), real `HOME` state (`.gitconfig`, `.gemini/antigravity-cli`), and system Git configuration (such as `trace2.*`, hooks, or signing in
  `/etc/gitconfig`), causing failures and running the user's real `LANES_CHECK_CMD` during unconfigured-case checks (Issue #25). Added shared
  clean-environment execution (`lanes_test_exec_isolated` / `lanes_test_conf_isolate`) in `lanes/tests/_git-isolate.sh` used by both `selftest.sh`
  and direct runs so every `lanes/tests/test-*.sh` (calling `lanes_test_conf_isolate … "$0" "$@"; shift`) re-executes itself every time — on direct
  runs, under `selftest.sh`, and when started by a parent test — under `env -i` with only explicit variables and a temporary `HOME` (with `.config`
  and an empty `.gemini/antigravity-cli`, temporary `TMPDIR` / `TMPPREFIX`, stub CLIs and fake `gh`, `PYTHONDONTWRITEBYTECODE=1`,
  `GIT_ALLOW_PROTOCOL=file`, `GIT_CONFIG_NOSYSTEM=1`, the three documented `selftest.sh` pass-through variables, a fixed list of parent-to-child test
  control variables, and the test-only `LANES_TEST_TOOLS`). The re-executed child is recognized only by the leading internal argument
  `--lanes-internal-reexec`, never by environment variables, files in `HOME`, or process IDs, so inherited markers, spoofed stamps, and unrelated live
  PIDs cannot skip isolation; `LANES_CHECK_CMD`, `LANES_CONF`, `BASH_ENV`, `ZDOTDIR`, credentials, and `GIT_CONFIG*` are never passed. Tool selection
  comes from `LANES_TEST_TOOLS` (set per profile by `selftest.sh --every-profile`), and the caller's `LANES_TOOLS` is used only by `--keep-tools`
  tests; explicit `GIT_CONFIG_GLOBAL` / `GIT_CONFIG` overrides inside tests stay intact; default socket fallback uses the original shallow temporary
  directory (kept as the short, unresolved symlink path in `selftest.sh`), an empty override stays empty, and an explicit absolute path is passed
  without resolving symlinks; a successful run (exit 0) removes its whole temporary area, while a failed run (including 77) or a child started with
  `LANES_TEST_KEEP_TMP=1` (used when a parent test reads a successful child's diagnostics) removes only the temporary `HOME` and keeps what the child
  left; uncreatable temporary directories fail immediately, and Git variable clearing uses no temporary files. `selftest.sh` itself now sets `GIT_CONFIG_NOSYSTEM=1` right after clearing Git variables so its kit-state `git` calls
  ignore system Git configuration, and `tests/test-selftest-guard.sh` checks that the socket fallback stays inside the caller-allowed temporary
  area instead of rejecting any `/tmp/` prefix (an explicit `TMPDIR=/tmp/<dedicated dir>` no longer fails).
- `selftest.sh`: キットのリポを git が読めないとき（所有者の違う共有の作業ツリーを、git のシステム設定の `safe.directory` で許していた環境など。
  上の直しで `selftest.sh` 自身もシステム設定を読まなくなったため、git に読み取りを拒まれる）、前後の比べが「git の管理外」どうしになり、比べずに
  「キットのリポ: 変化なし」と報告していた（Issue #49）。キットから上へ見て最初に `.git` がある場所を git が読めないとき、または git がそこではなく
  外側の別のリポを見ているときは、テストを始めずに理由（git の答え）と直し方（自分が持ち主の clone で回す・git の共通設定の `safe.directory` で許す）を出して
  exit 2 で止まるようにした（`.git` がどこにも無いキットと、読めるリポでは今までどおり）。あわせて、`selftest.sh` 自身の git が
  `GIT_CONFIG_NOSYSTEM=1` で動くことの確かめ（`lanes/tests/test-conf-isolate.sh`）が空の値を見逃していたのを、終了コードで判定して空の値・`0`・未設定の
  どれでも赤にするようにし（確かめの偽の `git` は `1` 以外の呼び出しで本物の git を起動しない）、`lanes/tests/test-gemini-review.sh` の途中で
  `GIT_CONFIG_NOSYSTEM` を外した後も `1` に戻して、後半も git のシステム設定を読まないようにした。
  / `selftest.sh`: when Git could not read the kit's repository (for example, a shared working tree owned by another user that was allowed only
  through `safe.directory` in system Git configuration, which `selftest.sh` no longer reads after the fix above), both kit-state snapshots became
  "not a Git repository" and it reported "kit repository unchanged" without comparing anything (Issue #49). If Git cannot read the nearest `.git`
  above the kit, or reads a different outer repository instead, `selftest.sh` now exits with 2 before running any test, printing Git's message and
  how to fix it (run from a clone you own, or allow it through `safe.directory` in your global Git configuration); kits with no `.git` anywhere and
  readable repositories behave as before. The check that `selftest.sh`'s own `git` runs with `GIT_CONFIG_NOSYSTEM=1`
  (`lanes/tests/test-conf-isolate.sh`) missed an empty value; it now judges by exit status and fails on empty, `0`, or unset values (its fake `git`
  no longer starts the real git for any value other than `1`), and `lanes/tests/test-gemini-review.sh` restores `GIT_CONFIG_NOSYSTEM=1` after
  unsetting it mid-test so its later part also ignores system Git configuration.
- `lanes/_common.sh`（`lanes_parse_review`）: 重大度の印（`[P0]`〜`[P3]`）の数え方が、箇条書き・番号の後の印（または太字の `**`）の直後が空白か行末である行だけを対象にしていたため、
  `- [P1]（ブロックする）…`・`- **[P1]**（…）`・`- [P1]：…`・`- [P1]: …`・`- [P1]—…`・`- [P1]入力…` のように直後に空白が無い書き方、
  斜体・行内コード・アンダースコアの太字（`*[P1]*`・`_[P1]_`・`` `[P1]` ``・`__[P1]__`）で囲んだ書き方、
  見出し（`### [P1] …` など、`#`〜`######` の後）や全角の角括弧・隅付き括弧（`［P1］`・`【P1】`）で書いた指摘が件数 0 になり、最終行が `VERDICT: CLEAN` なら `CLEAN`（合格）に化けていた不具合と、
  round 3 以降の後回し票（`followups`）にも同じ書き方の `P2`・`P3` が保存されなかった不具合を直した。
  箇条書き・番号・見出し（`#`〜`######`）を外した行頭が（`*`・`_`・`` ` `` の飾りの後に）対応する括弧の組（`[P0]`〜`[P3]`・`［P0］`〜`［P3］`・`【P0】`〜`【P3】`）で始まれば直後の文字を問わず数え、同じ 1 つの式で `followups` の塊も新しく始めるようにした
  （指摘でない見出しは今までどおり塊を終わらせる。件数は増える側にのみ動き、従来の半角空白・全角空白・行末の書き方や、行頭に印を付けない前回の指摘の解消確認行の扱いは変わらない。未使用だった `LANES_FINDING_RE` は削除した）。
  これに伴い、round 3 以降は、`P0`・`P1` が 0 件で `NEEDS_FIX` の本文に新しく数える書き方の `P2`・`P3` があれば、必須検証の成功を条件に後回し票へ保存して `CLEAN`（`MERGE_WITH_FOLLOWUP`）になる（前は件数 0 のため `FIX` のままだった。Codex のレビューで判定行の無い本文は、前は `NONE`（EXIT:3）だった。前回の本文の後回し `rvd_previous_followups` も同じ）。
  `_common.sh` が `chk-run.sh` とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), severity tags (`[P0]`-`[P3]`) were previously counted only after optional list/number markers when the tag (or `**`) was immediately followed by whitespace or end of line, so findings written without a space after the tag (such as `- [P1]（…）`, `- **[P1]**（…）`, `- [P1]：…`, `- [P1]: …`, `- [P1]—…`, `- [P1]text…`), wrapped in italics, inline code, or underscore bold (`*[P1]*`, `_[P1]_`, `` `[P1]` ``, `__[P1]__`), placed in headings (`### [P1] …`, `#`-`######`), or written with full-width/lenticular brackets (`［P1］`, `【P1】`) were counted as 0—turning a trailing `VERDICT: CLEAN` into a false `CLEAN` and dropping `P2`/`P3` items of those forms from round-3+ `followups`. Any line starting (after optional list, number, or `#`-`######` heading markers and `*`, `_`, or `` ` `` inline wrappers) with a matching bracketed tag (`[P0]`-`[P3]`, `［P0］`-`［P3］`, `【P0】`-`【P3】`) is now counted regardless of what follows, and the same single expression starts a new `followups` block instead of letting heading findings terminate the current block (non-finding headings still terminate blocks; counts move only upward, existing space/full-width-space/end-of-line forms and resolved-finding lines without leading tags behave as before, and the unused `LANES_FINDING_RE` variable was removed). Consequently, in round 3 and later, a `NEEDS_FIX` review with zero `P0`/`P1` findings and newly counted `P2`/`P3` findings is now saved to `followups` and promoted to `CLEAN` (`MERGE_WITH_FOLLOWUP`) once required checks succeed (previously it stayed `FIX` because the count was 0, and a Codex review body without a verdict line was previously `NONE` (EXIT:3); the same applies to `rvd_previous_followups` for carried-over findings). Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/review-dedup.zsh`・`lanes/review-history-inspect.py`・`lanes/run-{claude,codex,gemini}-review.sh`: 前回が `NEEDS_FIX` の修正回で対象リポジトリの有効な `core.ignoreCase` が変わっていたとき、今までは差分（`delta`）を選んでいたため、前の commit で追加されたパスの無視判定を見直せなかった。開始時に読んだ `core.ignoreCase`（`true` / `false`、および読取失敗）をモード選択（Gemini では履歴の混入点検への受け渡しも含む）に使い、有効値が終了時も変わっていなければ記録（`.review-state`）に残し、修正回でそれが今と違うとき（または読めない・記録に無い旧記録のとき）は 3 つのレビュー入口すべてで全体（`full`）に戻すようにした（旧記録の系列は更新後の最初の修正回だけ `full` になり、保存後は `delta` に戻る）。前回 `CLEAN` 側でも `core.ignoreCase` を有効値として取得できないときは省略・`delta` を選ばず `full` にし、`git config` が標準エラーに警告を出す場合も混入の点検とそろえて未設定（`false`）ではなく読めない扱いとした。あわせて、`rvd_context`（再利用の条件）も未設定を混入の点検と同じ `false` にそろえた（未設定のリポジトリに `false` を明示しただけでは同じ HEAD のレビューをやり直さない）。
  / In `lanes/review-dedup.zsh`, `lanes/review-history-inspect.py`, and `lanes/run-{claude,codex,gemini}-review.sh`, a fix round after `NEEDS_FIX` previously chose `delta` even when the target repo's effective `core.ignoreCase` changed, skipping re-inspection of paths added in earlier commits. Each review launcher now reads `core.ignoreCase` (`true` / `false`, or unreadable) once at startup for mode selection (and passes that same value to history inspection in Gemini review), records a valid value in `.review-state` only if unchanged at completion, and falls back to `full` across all three launchers when it differs, cannot be read, or is absent in a legacy record (a legacy series runs `full` once and resumes `delta` after saving). Previously `CLEAN` series also fall back to `full` when `core.ignoreCase` cannot be verified as `true` / `false`, `git config` warnings on stderr are treated as unreadable rather than unset in both mode selection and history inspection, and `rvd_context` normalizes an unset `core.ignoreCase` to `false` to avoid redundant re-reviews when `false` is set explicitly.
- `lanes/review-history-inspect.py`: `<commit>:<dir>.gitignore` の取得で、`.gitignore` 自体がフォルダ（木）・シンボリックリンク・サブモジュールのときも応答の本文を点検の終わりまで保持していたのをやめ、親フォルダの木が通常ファイルと示した `.gitignore` の本文だけを残すようにした（点検結果と git 呼び出し回数の上限は変わらない）。
  / In `lanes/review-history-inspect.py`, responses for `<commit>:<dir>.gitignore` are now retained in memory only when the parent tree entry is a regular file, dropping directory trees, symlinks, and gitlinks instead of keeping them until inspection ends (inspection output and the git-call cap are unchanged).
- `lanes/_common.sh`（`lanes_parse_review`）: 合格の判定行の候補（`VERDICT: CLEAN`・`PASS`）を行区切りの文字（`\v`・`\f`・`U+2028`・`U+2029` など）を理由に却下したとき、
  却下した事実まで捨てていたため、完了証明つきの Codex レビューで続く文に成功文の表現があると判定行が無かったものとして `CLEAN` を推定していた不具合と、
  末尾の判定の照合を整形後の文字列で比べていたため、本文途中の `VERDICT: CLEAN` と末尾の却下された候補を取り違えて `CLEAN` にしていた不具合を直した。
  あわせて、合格の候補は行区切りの文字だけでなく、元の行に空白とタブ以外の空白類（全角空白・ノーブレークスペースなど）がある場合も却下するようにし、`extract`・`codex` の合格行の扱いを `review` の経路とそろえた。
  却下した候補も元の行番号とともに残し、末尾の照合は行番号で行い、成功文からの推定は判定の候補（却下したものを含む）が 1 つも無いときだけにした
  （いずれも `VERDICT: NONE` になる。末尾が却下した候補なら、前に `NEEDS_FIX` の判定行があっても P0〜P2 の指摘が無ければ `NONE` になる。`NEEDS_FIX` を厳しい側で拾う動き自体は変えていない）。
  `_common.sh` が `chk-run.sh` とレビュー再利用の条件に入るため、更新後は `chk-run.sh` を 1 回通し直し、前回 `CLEAN` の系列の最初のレビューは 1 回 full になる。
  / In `lanes/_common.sh` (`lanes_parse_review`), fixed two false-`CLEAN` cases: (1) rejecting a `VERDICT: CLEAN` / `PASS` candidate due to embedded line-break characters (`\v`, `\f`, `U+2028`, `U+2029`, etc.) previously discarded the fact that a candidate existed, letting a completion-proven Codex review infer `CLEAN` from a later success phrase; and (2) matching the trailing verdict by stripped text instead of original line index mistook an earlier `VERDICT: CLEAN` for a rejected candidate at the end. In addition, `VERDICT: CLEAN` / `PASS` candidates whose original line contains any whitespace other than spaces and tabs (such as full-width spaces or non-breaking spaces) are now rejected as well, aligning `extract` and `codex` with the `review` path. Rejected candidates are recorded with their original line index, the trailing check compares line indices, and success-phrase inference runs only when no verdict candidates (accepted or rejected) exist at all (all such cases return `VERDICT: NONE`; if the trailing line is a rejected candidate, the result is `NONE` even when an earlier `NEEDS_FIX` verdict line is present without P0-P2 findings, while strict `NEEDS_FIX` detection itself is unchanged). Because `_common.sh` is part of the `chk-run.sh` fingerprint and review reuse key, re-run `chk-run.sh` once after updating and expect the first review on a previously `CLEAN` series to run in full.
- `lanes/review-dedup.zsh`（`rvd_delta_note`）: delta 再レビューで指示書に載せる commit の一覧を `print -r -- "$own" | head -40` で切っていたため、
  commit が多い長い作業枝では呼び出し元の `set -euo pipefail` の下で `print` が SIGPIPE（終了コード 141）で落ち、レビューが始まる前に止まりえた。
  `git log --max-count=40` で取得する時点で 40 件に絞るようにした。`review-dedup.zsh` が再利用の条件に入るため、更新後の最初のレビューは前回 `CLEAN` の系列で 1 回 full になる（前回 `NEEDS_FIX` の系列は条件が揃えば delta のまま）。
  / In `lanes/review-dedup.zsh` (`rvd_delta_note`), trimming the delta commit list with `print -r -- "$own" | head -40` could fail with SIGPIPE (exit 141) under the caller's `set -euo pipefail` on branches with many commits, stopping before the review started. It now limits the list at the source with `git log --max-count=40`. Because `review-dedup.zsh` is part of the reuse key, the first review after updating runs in full on a previously `CLEAN` series (a previously `NEEDS_FIX` series stays on delta when eligible).
- 説明の整理（`docs/roles.md`・`lanes/README.md`・`skills/review-loop/SKILL.md`・`skills/lanes/SKILL.md`）: レビューのモード（`full` / `delta` / `skip-same-head`）の選び方の正本を `docs/roles.md` の表 1 つにまとめ、
  合否の条件（`VERDICT`・前回の未解決指摘の解消確認・round 3 以降の P2/P3 の後回し）と分けて書いた。`skills/review-loop/SKILL.md` に残っていた古い記述（P2/P3 修正後の再レビューを「自動で `full`」としていた箇所など）を今の実装に合わせた。
  / Docs (`docs/roles.md`, `lanes/README.md`, `skills/review-loop/SKILL.md`, `skills/lanes/SKILL.md`): consolidated the review mode selection rules (`full` / `delta` / `skip-same-head`) into a single canonical table in `docs/roles.md`, separated them from verdict and round-3+ deferral rules, and updated stale wording in `skills/review-loop/SKILL.md` to match the current delta-after-`NEEDS_FIX` behavior.

## [0.1.15] - 前回の指摘の解消確認を、今回の指摘として数えないようにする / Keep resolved previous findings from counting as new ones

### 直したこと / Fixed
- 前回が `NEEDS_FIX` の再レビューで、レビュー役が前回の指摘の解消確認を `1. **[P2] …** — 解消済み` のように行頭に重大度の印を付けて書くと、
  判定がそれを今回の指摘として数え、本文が `VERDICT: CLEAN` でも `NEEDS_FIX` になっていた。前回の指摘を引き継ぐ指示に、
  解消を確かめた行の頭には印を書かないこと（未解決の指摘は今回の指摘として印を付けること）を足した。判定の数え方は変えていない（厳しい側のまま）。
  / In a re-review after `NEEDS_FIX`, a reviewer that listed resolved previous findings with a leading severity tag (`1. **[P2] …** — resolved`)
  had them counted as new findings, so the verdict became `NEEDS_FIX` even when the body ended with `VERDICT: CLEAN`.
  The carried-over instructions now ask reviewers not to put a severity tag at the start of resolved lines (unresolved findings keep their tags). The counting itself is unchanged (it stays strict).

## [0.1.14] - Gemini のレーンが、スキルを読もうとして応答なしで終わらないようにする / Keep Gemini lanes from ending empty when they read a skill

### 直したこと / Fixed
- 0.1.13 で端末の道具の許可を固定してから、Gemini のレーンが作業場所の外にあるスキル（agy のスキルのフォルダ）を読もうとすると、承認を聞けないので断られ、
  agy が応答なしで終わっていた。Gemini のランチャ（`run-gemini.sh`・`run-gemini-review.sh`）は、スキルのフォルダ（`SKILL.md` がある実体のフォルダ）だけを、読むだけ許す
  （`permissions.allow` の `read_file(<フォルダ>)`。そのフォルダの中だけに効く。ホーム・agy の設定のフォルダ・スキルのフォルダそのもの・作業ツリーを含むフォルダと、`~/.gemini` の中でスキルのフォルダの下ではないものは入れない。比べるのは実体の本当の名前で、大文字・小文字は区別しない。agy 1.5.20 で確かめた）。
  あわせて、実装のランチャは、道具の許可で断られて応答なしで終わったときを成功にせず `EXIT:3` にする（前は `EXIT:0`・変更なしになっていた。`error` に文字があっても応答なしと見る。断られた操作の記録の形がおかしいときは `EXIT:4`）。
  Gemini のレビューは、渡す設定が変わるので、更新後の最初の 1 回は full で回る（スキルを足した・消したときも同じ）。
  / Since 0.1.13 pinned the terminal tool permission, a Gemini lane that tried to read an agy skill outside the workspace was denied (no one can approve in headless mode) and agy ended with an empty response.
  The Gemini launchers now allow read-only access to the agy skill folders only (`read_file(<folder>)` in `permissions.allow`, using each skill's resolved real folder that contains `SKILL.md`; folders containing the home directory, the agy settings folder, the skills folder itself, or the worktree, and folders inside `~/.gemini` but outside the skills folder are left out; paths are compared by their canonical names, case-insensitively; verified with agy 1.5.20).
  The implementation launcher also no longer reports success (it exits with 3) when agy ends with an empty response after a denied tool call (text in `error` does not count as a response; a malformed denied-actions record exits with 4). The first Gemini review after updating runs in full because the passed settings change.

## [0.1.13] - Gemini のレーンの端末のコマンドを、サンドボックスの中だけで進める / Keep Gemini lane terminal commands inside the sandbox

### 変えたこと / Changed
- Gemini のランチャ（`run-gemini.sh`・`run-gemini-review.sh`）が `agy` に渡す設定に、端末の道具の許可の扱い（`toolPermission`）を足して固定した。
  利用者の agy の設定に左右されず、端末のコマンドはサンドボックスの中でだけ進む（agy 1.5.20 で確かめた）。Gemini のレビューは、渡す設定が再利用の条件に入っているので、更新後の最初の 1 回は full で回る。
  / The Gemini launchers (`run-gemini.sh`, `run-gemini-review.sh`) now pin the terminal tool permission setting (`toolPermission`) in the settings passed to `agy`,
  so terminal commands proceed only inside the sandbox regardless of the user's own agy settings (verified with agy 1.5.20). Because the settings are part of the Gemini review reuse key, the first review after updating runs in full.
- 説明: 閉じ込めたレーン（Gemini の実装・Gemini のレビュー・Codex のレビュー）の中からは、手元の DB（`127.0.0.1` の番号・Unix ソケット）にもつながらないことと、
  DB を使うテストの回し方（Gemini の実装は `--verify`、レビューは親の `chk-run.sh` の記録の使い回し、DB で赤を確かめたい票は Claude の実装レーン）を
  `lanes/README.md`・`docs/roles.md` に書いた（agy 1.5.20・codex-cli 0.172.0 で確かめた。どちらにも「手元の決まった番号だけを通す」指定は無い）。
  Gemini の実装の前置き（`lanes/templates/gemini-impl-preamble.md`）にも、DB につなごう・回避しようとせず、DB を使うテストは `--verify` に任せる 1 行を足した。手元の DB への通信について、閉じ込めはゆるめていない。
  / Docs: lanes confined by a sandbox (Gemini implementation, Gemini review, Codex review) cannot reach a local database (TCP ports on `127.0.0.1` or Unix sockets).
  Documented how to run database tests instead (`--verify` for Gemini implementation, the parent `chk-run.sh` record for reviews, and a Claude implementation lane for tickets that need a failing database test first),
  verified with agy 1.5.20 and codex-cli 0.172.0 (neither offers a way to allow a single local port). The Gemini implementation preamble now says not to try to reach or work around this. The sandbox was not loosened for local database access.

## [0.1.12] - レーンを tmux のセッションとして見えるようにする（`detach-run.sh --tmux`） / Show a lane as a tmux session (`detach-run.sh --tmux`)

### 足したこと / Added
- `detach-run.sh --tmux <セッション名> [--linger <秒>] <launch.log> <コマンド> [引数...]`: tmux のセッションを 1 つ作り、その画面の中に居続ける親から
  コマンドを起動する。起動したレーンが tmux のセッションとして見え、つなぐと、起動した pid・起動ログの続き・終わったときの終了コードがその画面に出る
  （起動したコマンドの親をたどると、tmux の画面のプロセスに着く）。起動するコマンドから見えるもの（環境変数・作業場所・umask・入出力・fd・新しいセッション・
  無視にしたシグナル）と、pid の出力・起動ログ・台帳・`chk-run.sh` の記録の使い回しは、付けないときと同じ。セッションを閉じても、画面で Ctrl-C を押しても、
  コマンドは止まらない。終わると `--linger` 秒（0〜86400 の整数。既定 600）のあとでセッションが閉じる。同じ名前のセッションがあれば `<名前>-2` … を使う。
  - tmux は、決まった 3 つの場所（`/opt/homebrew/bin/tmux`・`/usr/local/bin/tmux`・`/usr/bin/tmux`）だけから選ぶ（`PATH` からは探さない）。
    tmux へ渡す環境変数は、名前を挙げた 6 つだけ（呼び出し元からは `TMUX_TMPDIR` と `LANG`。`HOME`・`USER`・`LOGNAME` は OS のユーザー情報、`PATH` は決め打ち）。
    相対パスの `TMUX_TMPDIR` は、呼び出し元の作業場所につないで絶対パスにして渡す。
    tmux のサーバーがまだ無ければ、この起動が立ち上げる。そのとき、呼び出し元の環境変数を利用者のほかのウィンドウへ広げず、設定ファイルの場所・既定のシェル・
    `PATH` を、呼び出し元の値（起動する対象のリポジトリを指しうる）で決めさせない。
  - 門つきの起動: 画面の中の親が作った子は、コマンドを始める前の門で待ち、門を開けるのは呼び出し元だけ。失敗（決まった文言で exit 2）を返したときは、
    コマンドは始まっていない。起動ログと作業場所は、呼び出し元が開いた fd のまま渡す（画面の側はパスを開かない）。呼び出し元は tmux のセッションを作るだけで、
    閉じる・探す操作をしない。
  - 受け渡しのソケットがつながった直後に、呼び出し元と画面の中の親の両方が、相手が自分と同じ利用者であることを OS に確かめる（違う・確かめられないなら、
    環境変数・コマンド・開いたファイルを送る前／受け取る前に閉じる）。一時フォルダの名前を別の利用者に差し替えられても、その利用者のコマンドは始まらない。
  - 画面に流す起動ログの続きは、普通のファイルのときだけ（最初に普通のファイルと確かめられないときは、画面の最初の行でそう断る）。流す量を 1 回ごとに区切るので、起動ログが読むより速く増えても（`/dev/zero` のように
    読み終わらなくても）、コマンドが終われば終了コードが出て、`--linger` どおりに閉じる。画面が 1MiB より遅れたら、間を省いて末尾へ進む。
    起動ログを途中で読めなくなった・状態を取れなくなったときも、止まるのは続きを流すことだけ（終了コードは出る）。
  - 起動するコマンドは tmux のサーバーの子孫として動くので、資源の上限・優先度・macOS のログインの文脈・サンドボックスなどは、tmux のサーバーのものになる
    （`lanes/README.md` の 12 章の「守られないこと・残る場面」）。
  `--tmux` を付けない起動は変わらない（1 つ目の引数が `--tmux`・`--linger`・`--tmux-pane` そのもののときだけ、新しい動きになる）。
  / `detach-run.sh --tmux <session> [--linger <seconds>] <launch.log> <command> [args...]` creates one tmux session and starts the command from a parent
  that stays inside its pane. The lane shows up as a tmux session; attaching shows the pid, the rest of the launch log, and the exit code when it ends.
  What the command sees (environment, working directory, umask, I/O, file descriptors, new session, ignored signals) and what the caller sees
  (the pid line, launch log, ledger, reuse of `chk-run.sh` records) are the same as without `--tmux`. Closing the session or pressing Ctrl-C in the pane
  does not stop the command. The session closes `--linger` seconds (integer 0-86400, default 600) after the command exits.
  tmux is picked only from three fixed locations (never from `PATH`) and receives exactly six named variables (`TMUX_TMPDIR` and `LANG` from the caller;
  `HOME`, `USER`, `LOGNAME` from the OS user database; a fixed `PATH`), so that a tmux server started by this launch neither spreads the caller's
  environment to the user's other windows nor takes its config location, default shell, or `PATH` from caller-controlled values.
  The launch is gated: the child waits before starting the command and only the caller opens the gate, so a failed launch (exit 2) never leaves the
  command running. Right after the handover socket connects, both ends ask the OS for the peer's user ID and close without sending or
  receiving anything unless it is their own. Log forwarding to the pane is chunked and limited to regular files, so the exit code still appears
  (and the session still closes after `--linger`) when the launch log grows faster than it can be read, never ends (`/dev/zero`),
  or can no longer be read or inspected.
  A relative `TMUX_TMPDIR` is made absolute against the caller's working directory.
  The launch log and working directory are handed over as already-open file descriptors. The caller only creates its own session;
  it never closes or looks up other sessions. Because the command runs as a descendant of the tmux server, resource limits, priority, the macOS
  login context, and any sandbox come from the tmux server, not from the caller. Without `--tmux`, nothing changes.

## [0.1.11] - レーンが終わったらすぐ見回る・切り離しに使う python3 を決め打ちにする / Check right after a lane finishes; a fixed helper python3 for detaching

### 変えたこと / Changed
- `lanes-watch.sh` が、レーンが終わったとき（新しい `.done`）だけは次の 300 秒を待たずに見回るようにした（`--until-wake` も終わらない常駐も同じ）。
  今までは、レーンが終わってから司令塔が起きて次工程をつなぐまで最大 5 分あいていた。見回りの合間に `logs/` の `.pid` と `.done` の更新時刻だけを
  `--quick-interval` 秒ごと（既定 5 秒。`0` で無効＝今までどおり）に見て、見回りの直前より後に終わったレーンがあれば、すぐ次の見回りを回す。
  `WAKE:` / `QUIET` の判定と既読の記録は今までどおり `lanes-monitor.sh` がする（出る行は同じで、早くなるだけ）。止まった疑い・落ちたプロセス・PR の状態は
  今までどおり 300 秒ごとの見回りで拾う。ルーティンで `lanes-monitor.sh` を回す形は変わらない。
  / `lanes-watch.sh` now runs its check without waiting for the next 300-second interval when a lane finishes (a new `.done`), in both
  `--until-wake` and daemon mode. Between checks it only compares the modification times of `.pid` / `.done` under `logs/` every `--quick-interval` seconds
  (default 5; `0` disables it). The `WAKE:` / `QUIET` decision still belongs to `lanes-monitor.sh`; stalled or dead lanes and PR state are still picked up by the regular check.
- `detach-run.sh` が切り離しに使う `python3` を、スクリプトに書いた 2 つの場所だけから選ぶようにした（前から順に、最初にあるもの:
  `/Library/Developer/CommandLineTools/usr/bin/python3`（Mac の Command Line Tools）→ `/usr/bin/python3`）。`PATH` の `python3`
  （pyenv・Homebrew・仮想環境のもの）は使わない。動きが変わる点は次の 4 つ（`lanes/README.md` の 12 章）。
  - 2 つの場所のどちらにも `python3` が無い環境では起動しない（今までは `PATH` の `python3` で動いた）。Mac は `xcode-select --install` を 1 回。
  - `python3` が無いときの終了コードが 127 → 2（固定の文言を出す）。
  - 呼び出し元の環境変数を受け取れないときは、注意を出して続行するのをやめ、exit 2 で止まる（続行すると、起動するコマンドが空の環境で動くため）。
  - 起動ログのフォルダを作れないときは、固定の文言を出す（exit 1 は同じ。パスと例外の本文は出さない）。
  起動するコマンドへ渡る環境変数・作業場所・入出力・pid・ほかの終了コードは変わらない。
  / `detach-run.sh` now picks the `python3` it uses for detaching only from two fixed locations (the first that exists:
  `/Library/Developer/CommandLineTools/usr/bin/python3`, then `/usr/bin/python3`). A `python3` on `PATH` (pyenv, Homebrew, a virtual environment)
  is never used. Behavior changes: it does not start when neither location has `python3` (on a Mac, run `xcode-select --install` once);
  the exit code for a missing `python3` is 2 instead of 127; when the caller's environment cannot be received it stops with exit 2 instead of
  continuing with a note; when the launch-log directory cannot be created it prints a fixed message (still exit 1, without the path or the exception text).
  The environment, working directory, I/O, pid, and other exit codes of the launched command are unchanged.

### 直したこと / Fixed
- 起動する対象のリポジトリの仮想環境を有効にしたシェルから `detach-run.sh` を呼ぶと、対象の中の `python3`・`mkdir` や、作業場所・`PYTHONPATH` に
  ある同じ名前のファイルが、呼び出し元の環境変数を持ったままランチャの中で動いていた（どちらも `PATH` から選び、`python3` は作業場所と
  `PYTHON*` を見ていた）。切り離しに使う `python3` は決め打ちの場所のものを、環境変数を 1 つも渡さずに `-I -S` で動かす。それが動き出すまで、
  シェルは組み込みだけを使う（`mkdir` などの外部コマンドを呼ばない・一時ファイルを通さない）。どこから起動しても、起動ログをどこに置いても同じ。
  `TMPPREFIX` が書けない場所を指していても起動できるようになった。
  / When `detach-run.sh` was called from a shell with the target repository's virtual environment activated, that environment's `python3` and `mkdir`,
  and same-named files in the working directory or on `PYTHONPATH`, ran inside the launcher with the caller's environment variables.
  The detaching `python3` now comes from a fixed location and runs with an empty environment and `-I -S`; until it starts, the shell uses built-ins only
  (no external commands, no temporary files). This holds wherever it is launched from and wherever the launch log is placed.

## [0.1.10] - レビューの判定行の字下げの数え方と、Gemini レビューの混入の点検 / Indent-aware verdict lines and contamination checks in Gemini review

### 足したこと / Added
- Gemini のレビューの指示書に、レビュー範囲の各 commit の変更パスと、混入の点検の結果を親が埋め込むようにした（v0.1.9 で先送りしたもの。
  点検は `lanes/review-history-inspect.py`）。見るのは各 commit の変更パス・変更後の大きさ・親フォルダの一覧（木）・その commit の時点の `.gitignore`・
  HEAD の木だけで、内容と作者は見ない。途中で追加して消したファイルも載る（HEAD の木に無いものには、公開履歴に残ることを書く）。結果は次の 3 つに分けて、件数・理由別の件数・
  代表箇所（各 20 件まで。理由ごとに最低 1 件）を載せる（点検は全件で行う）:
  - 規則に反する混入: その commit の時点の `.gitignore` で無視されるパスを、新しく持ち込んだもの（指摘に書く）。
  - 要確認候補: 新しく持ち込んだもののうち、秘密らしい名前（`.env*`・`id_rsa` など・`.pem`・`.key`・`.p8`・`.p12`・`.pfx`・`.keystore`・
    `credentials.json` など。`.gitignore` に個別の規則が無くても選ぶ）・`run-*.sh`・`logs/` の下・1 MiB 以上で規則には反しないもの。
    それより前から追跡しているファイルの変更は、その時点の `.gitignore` で無視されるもの・秘密らしい名前のもの・変更後に 1 MiB 以上のものだけ
    （正規のファイル・意図した見本なら指摘にしない。`.env*` や鍵の候補は中身を開かずに判断する）。
  - 判定できなかったもの: `.gitignore` を読めない（部分 clone で中身を取得できない など）・大きさが分からないなど、照合に失敗したもの
    （「該当なし」にせず、指摘に書く。変更 1 件につき 1 回数える）。

### 変えたこと / Changed
- Claude・Gemini のレビューの判定は、本文の入口で字下げの幅を数えるようにした（空白は 1 桁、タブは次の 4 の倍数の桁まで）。
  幅 4 以上の行はコード例として解析しないので、「空白 2 個＋タブ」のように空白とタブを混ぜて字下げした `VERDICT: CLEAN` でも、
  必須検証の使い回しの有無によらず合格にしない（`VERDICT: NONE`）。前後に 1〜3 個の空白（とタブ）を付けただけの判定行は今までどおり採用する。
  最後の空でない行は、本文解析で採用した行そのもの（行番号で照合）であることも求める（前に同じ中身の判定行があっても、最後がコード例なら採用しない）。
  v0.1.9 の条件（最後の行が判定行そのもので、本文解析で採用できる判定行が末尾にあること）は弱めていない。
- 本文の行は `\n`・`\r\n`・`\r` だけで分けるようにした（`\v`・`\f`・U+2028 などで分けると、コード例の行の途中から判定行が始まったように見えるため）。
  判定行の前後に付けてよいのは空白とタブだけ（ノーブレークスペース・全角空白で囲んだ行は判定行として採用しない）。
  最後の行を探すときに空行として飛ばすのも、空白とタブだけの行に限る（判定行の後ろに全角空白・ノーブレークスペース・改ページだけの行があれば、
  それが最後の行になるので採用しない）。
- Gemini のレビューで、テンプレの「`git show --stat`」の項目は、埋め込みの変更パスと混入の点検の結果と `git diff --stat` を参照する文に差し替える。
- 再利用の条件（`rvd_context`）に `review-history-inspect.py` の中身と、対象リポジトリで有効な `core.ignoreCase` を足した（設定で無視の判定が変わるので、変えたら同じ HEAD でもレビューし直す）。上げた後の最初のレビューは、前回 `CLEAN` の系列でも 1 回 full になる。
- 合格の判定行（`VERDICT: CLEAN`・`VERDICT: PASS`）の候補は、元の行に行区切りの文字（`\v`・`\f`・U+2028・U+2029 など）があれば採用しない。
  本文の行分けを `\n`・`\r\n`・`\r` だけにしたので、これらの文字は行の中に残る。「VERDICT:」と「CLEAN」の間に挟まれた行や、行頭に置いて字下げの数え方を
  すり抜けたコード例の行を、合格の判定にしない（0.1.9 までは、ここで行が切れて判定にならなかった。同じ結果に保つ）。`VERDICT: NEEDS_FIX` は今までどおり拾う。

### 直したこと / Fixed（v0.1.9 の作業枝で先送りした点検の穴を、戻す前に塞いだもの）
- 点検は macOS 付属の `python3`（3.9）でも動く（文字列の埋め込み式の中で外側と同じ引用符を使わない。3.11 以前の `python3` で動くことをテストで確かめる）。
- 正規の `run-*.sh` の変更や、`.gitignore` の例外（`!.env.example` など）で許可した見本を、名前だけで混入と決めつけない
  （名前による要確認候補と、規則に反する混入を分ける。例外で許可した名前は候補にもしない）。
- マージ commit 自体で生じた変更（すべての親と違うパス）も点検し、指示書に載せる一覧と点検に同じ変更一覧を使う。
- パスは Git の表示用の名前ではなく、NUL 区切りで得た実名のまま照合する（引用符・タブ・前後の空白を含む名前もすり抜けない）。表示するときだけ引用する。
- 過去の commit も、今の作業ツリーではなく、その commit の時点の `.gitignore`（最上位とパスの親フォルダのもの）で照合する。
- 比較起点からあったファイルを消しただけの変更は、混入に数えない。照合の失敗を「見つからなかった」にしない。
- `.gitignore` の有無と種類は、その commit の親フォルダの木で確かめる（名前で引いた「missing」は、無い場合と部分 clone で中身を取得できない場合を
  区別できないため）。通常ファイルの中身を取得できないときだけ「判定できなかったもの」にする。リンクの `.gitignore` は Git と同じく規則にしない
  （リンク先の名前を規則として扱わない）。
- 無視の照合の大文字・小文字の扱いは、照合用の一時リポではなく対象リポジトリで有効な `core.ignoreCase` に合わせる。
- フォルダの `.gitignore` の規則に当たったとき、規則の出典のパスも表示用に引用する（タブ・復帰文字を含むフォルダでも証跡の行が崩れない）。
- 「HEAD には無い」は HEAD の木で確かめる（別の枝で同じ名前を足して消しても、HEAD に残っていれば書かない）。
- Gemini の成功した応答は、末尾を削らずにログへ残してから判定する（判定行の直後の全角空白・ノーブレークスペースが保存のときに消えて、
  共通の判定では採用しない最終行が `CLEAN` になっていた）。空白の許否は共通の判定（`lanes_parse_review`）の 1 か所だけが決める。
- 親フォルダの木は、フォルダの名前の末尾の `/` を付けたまま `git cat-file --batch` に問い合わせる（最上位は `<commit>:`）。過去にフォルダの下へ足したパスの名前が HEAD で通常ファイルに置き換わっていても、その本文を取得しない。末尾が復帰文字のフォルダも、Git が行末の復帰文字を落として別のフォルダの木を返すことがなくなる。
- 木の応答は届いた順に読み、`.gitignore` と、HEAD に残っているかを確かめるパスの次の名前だけを残す（コミットごとの木の本文と全項目を最後まで持たない）。
- 秘密らしい名前・`run-*.sh` の判定は、パスの最後の名前で行う（鍵の拡張子は大文字・小文字を区別しない末尾の一致）。名前の途中に改行があっても候補から漏れず、ルート直下の `.key` も `sub/.key` と同じく候補になる。
- git の呼び出しは、パスの数によらず 6 回まで（変更一覧・大きさ・木と `.gitignore` の中身・`core.ignoreCase`・照合用の一時リポの作成・無視の判定）。
  照合用の一時フォルダは scratch の直下（dry-run で無ければ `TMPDIR`）に作って、終わったら消す。点検のために外から取りに行かない（部分 clone でも）。

## [0.1.9] - 読み取り専用の Gemini レビューとレビュー役の振り分け / Read-only Gemini review and reviewer routing

### 足したこと / Added
- 読み取り専用の Gemini レビューランチャ `lanes/run-gemini-review.sh` を足した（構成に `gemini` がある ① `full` / ③ `claude-gemini` で使える）。
  Codex・Claude のレビューと同じ入口（`run-review.sh`）・同じ判定（`review-dedup.zsh` の full / delta / 同じ head の再利用・round 3 以降の後回し票・
  必須検証の使い回し）・同じ終了コードの決まりで動く。agy に `--sandbox`・`--settings`（MCP・書く道具・サブエージェント・ブラウザ・Web・予約・ワークフローを拒否）・
  `--mode plan` を必ず付け、実行の記録で禁止の道具・質問の道具（`ask_*`）が呼ばれていれば不合格（`EXIT:4`）にする。
  agy は時間切れや失敗でも終了コード 0 で `status: "ERROR"` を出すことがあるので、`SUCCESS` で本文があるときだけ判定する（それ以外は `VERDICT: NONE`）。
  `CLEAN` は必須検証の成功（成功行か親の `chk-run.sh` の記録の使い回し）を確かめたときだけ保存する。子が書けるのは作業ツリー（前後の比較で不合格）と
  scratch の `work/` だけで、実行の記録の原本と渡す指示書は子から書けない scratch の `record.<実行ごと>/`（実行ごとに新しく作り、前の実行の原本は消さない）に置き、
  監査・判定は原本で行って子の終了後に `logs/` へ写す。一時エラーのやり直しも同じ指示書を使い、残り時間は作業ツリーの比較の後に求める。
  Gemini で実装したものは、`run-gemini-review.sh` を直接呼んでも起動しない（`--impl-engine` も受け付ける）。
  Gemini のレビューは作業ツリーがきれいなときだけ起動する（`logs/` 以外に未 commit の変更・未追跡のファイルがある、またはサブモジュールがあるときは exit 2。
  commit してから起動する）。作業ツリーを scratch に写して試すときは `.git` ごと写さず（元の管理フォルダを指すため）、`git archive HEAD` を
  新しい空のフォルダ（`mktemp -d`）へ展開して `git init` し直すよう指示書に書く（写すのは commit 済みの中身だけ）。
- `run-review.sh` に `--engine codex|gemini|claude`（レビュー役の明示）と `--impl-engine claude|gemini|codex`（実装した道具のヒント）を足した。
- 設定 `LANES_REVIEW_GEMINI_PCT`（既定 `0`）: 新しい系列のレビューをこの割合で Gemini に回す（`50` なら既定の役と交互）。
  割合で決めた役は作業ツリーの `logs/.<系列>.review-pick` に残して引き継ぐ（起動前の点検で止まった系列を呼び直しても、数え方を二重に進めない。
  作業ツリーと同じ寿命なので、同じパスに作り直した作業ツリーには持ち越さない）。
  同じ系列の r2 以降は前回と同じレビュー役で続ける。**Gemini で実装したもの（`--impl-engine gemini` か `logs/` の `.pid` に `lane=gemini`）は Gemini でレビューしない。**
  実装の記録（`logs/` の `.pid`）を読めないときも、実装元が分からないので同じに扱う。
- 設定 `GEMINI_REVIEW_DENY`: Gemini レビューで拒否する道具を足す（固定の一覧は外せない）。

### 変えたこと / Changed
- 再利用の記録（`logs/.<系列>.review-state`）にレビュー役（`last_reviewer`）を残すようにした（Codex・Claude のレビューとも。旧記録は証跡の見出しで判別する）。
- 再利用の条件（`rvd_context`）に `run-gemini-review.sh` の中身を足した。上げた後の最初のレビューは、前回 `CLEAN` の系列でも 1 回 full になる。
- 前回 `NEEDS_FIX` の後の再レビューも、レビュー役を変えた回は差分ではなく全体を見る（Codex・Claude・Gemini とも。前回の指摘は引き継ぐ）。
- 読み取り専用の制限の設定（`CODEX_REVIEW_SANDBOX`・`CLAUDE_REVIEW_TOOLS`・`CLAUDE_REVIEW_DENY`・`GEMINI_REVIEW_DENY`）を再利用の条件に入れた。
- commit の作者の照合に使う有効な作者の設定（`user.name` / `user.email`）の指紋を再利用の条件に入れた（値は入れない）。設定を変えたら同じ HEAD でもレビューし直す。
  Gemini のレビューでは、作者の照合を親で行い、件数と一致しない commit の番号だけを指示書に入れる（名前・メールは渡さない）。
  レビュー範囲の commit の一覧（短い SHA と件名）と変更統計（`git diff --stat`）も親が作って指示書に埋め込み、子には `git log`・`git show`・`git blame`・
  `git shortlog` などの履歴・作者を表示し得るコマンドを使わないよう書く（中身は `git diff` と作業ツリーのファイルの読み取りで確かめる）。
  テンプレの履歴・作者の確認の項目は固定の文言のまま埋め込みを参照する文に差し替える（指示書の全文をコマンドの形で書き換えることはしない）。
- Claude・Gemini のレビューは、整形前の元の本文の最後の空でない行（前後の空白を除く）が `VERDICT: CLEAN` / `VERDICT: NEEDS_FIX` そのものであるときだけ
  それを最終判断とし、そうでなければ（判定行の後ろに表・引用・補足が続く、飾りが付いている、判定行が無い）指摘があっても重大度から推定せず
  `VERDICT: NONE`（`EXIT:3`）にする（round 3 以降の後回し・合格への昇格・前回の指摘の後回し・再利用の記録の保存をしない）。
  Claude レビューのテンプレにも、最後の行は飾りを付けずその後ろに何も書かないことを書いた。Codex のレビューは完了証明が最終判断の代わりなので今までどおり。
- レビューのランチャ・`review-dedup.zsh`・`_common.sh`・`chk-run.sh` が呼ぶ Python は、起動時に作業ツリーの外から選んで固定した `python3` を `-I` で動かすようにした
  （作業ツリーの中の仮想環境を有効にしたシェルから起動しても、その環境の起動時の処理や対象リポにある同じ名前のモジュールを読み込まない。
  作業ツリーの外に `python3` が無ければ exit 2）。入口（`run-review.sh`・`run-impl.sh`）で 1 回だけ決めた `python3` を、振り分け先・起動前点検（`lanes-doctor.sh`）・
  `chk-run.sh --query` へ渡し、渡された側は選び直さない（作業ツリーの外の実行ファイルであることだけ確かめ、作業ツリーの中なら止める）。
  固定するのは `PATH` の `python3` そのものではなく実体（作業ツリーの外のフォルダだけの `PATH`・`cd /`・`PYENV_VERSION` / `PYENV_DIR` なしで一度呼んで得た
  `sys.executable` の実パス）なので、pyenv の shim のように呼ばれるたびに元の `PATH` から作業ツリーの中の `python3` を選び直すことはない。
  実体を確かめる探索先からも、`python3` が作業ツリー内の実行ファイルへのリンクであるフォルダは外す（振り分けプログラムが、確かめる前にそのプログラムを動かさない）。
- 数値の設定キーは、`lanes.env` が先頭の 0 を外して整数に揃える（`LANES_REVIEW_GEMINI_PCT=0050` は `50`）。
- 既定（`LANES_REVIEW_GEMINI_PCT=0`）のまま `--engine` を使わなければ、新しい系列のレビュー役は今までと同じ（構成の既定の役）。
  同じ系列の途中で構成（`LANES_TOOLS`）を変えたときは、前回の役が今の構成にあればその役で続ける（変えるなら `--engine` か新しい系列の label で）。

- 空白とタブが混在する字下げ判定行の解析や行番号照合、各 commit の変更パスによる混入点検、パス照合の強化は v0.1.10 へ回した（r6 の指摘。枝 `feat/review-inspect-v0.1.10`）。
  v0.1.9 の VERDICT は、元の最終行が判定行そのものであることに加え、本文解析で採用できる判定行が末尾にあること（explicit）も求める。
  「書式例」のあとに 4 空白またはタブで字下げした `VERDICT: CLEAN` だけで終わる応答は合格にしない（v0.1.8 と同じ強さ）。

## [0.1.8] - レビューの重さに「起きる条件」を足し、P0/P1 が減らない周回を止める / Severity needs a trigger condition; stop loops where P0/P1 do not go down

### 変えたこと / Changed
- レビューの指示（`lanes/templates/codex-review-focus.md`・`claude-review-full.md`・`claude-review-delta.md`）に重さの決め方を足した。
  P0 / P1 は、普通の使い方・普通の入力で起きて、利用者に誤った結果が出る・データが壊れる・お金や本番に影響する・要件が退行するものに付け、
  指摘ごとに「起きる条件」と「影響」を書く。秘密の値・認証と認可・お金・本番のデータ・個人情報に関わるものは、起きにくい条件でも重さを下げない。
  それ以外で起きにくい場面（途中での強制終了や停止の合図・書き込み失敗・同じ作業場所での同時実行・操作する人が持ち込む環境・
  実際のデータ元が返さない形の入力）は P2、結果が安全な側に倒れるだけなら P3。
  前回の直しで足したコードに出た問題はそう書かせ、同じ原因で同じ直し方になる穴は全箇所を書いて「作りの問題」として 1 件にまとめさせる（別々の直しが要るものは分ける）。
  受け入れ済みの限界（`.lanes/accepted-limitations.md`）に当たるものはそちらが優先で、起きやすさの分類はその外にだけ使う。
  Claude のレビュー（`claude-only`・`claude-gemini` 構成）にも同じ決め方が渡る。
- 実装レーンの前置き（`claude-impl-preamble.md`・`gemini-impl-preamble.md`）に「レビューの指摘を直すとき」を足した。
  指摘ごとに守りを足すのではなく根の原因を減らし、直すほど複雑になるなら作りを単純にする案を報告に書く。
- `skills/review-loop`・`docs/operating-rules.md`・ひな形（`templates/AGENTS.md.example`・`templates/CLAUDE.md.example`）に「今回の P0+P1 が 1 件以上あり、その件数が 2 回続けて前の回より減らなければ、修正を続けずに人に返す」決まりを足した。
  系列（label）を変えて数え直さない。
- 前回 `NEEDS_FIX` の後の再レビューも、前回レビューした HEAD からの `delta`（差分だけ）にした（`review-dedup.zsh` の `rvd_fix_mode`。Codex・Claude のレビューとも）。
  今までは前回 `CLEAN` の後だけ delta で、`NEEDS_FIX` の後は毎回 full に戻っていたため、2 回目以降も全体を読み直して差分の外の指摘が足されていた。
  前回の未解決指摘は今までどおり全件引き継ぎ、解消の確認には差分の外も読む。新しい指摘は今回の差分の行と、その直しが直接影響する箇所に限る。
  比較起点が変わった・前回の HEAD が今の HEAD の祖先でない・同じ HEAD・未保存変更・旧形式の記録・再利用の記録を戻しきれなかった印・`--mode full` のときは full。
- 判定の仕組み（`VERDICT`・round 3 以降の後回し・周回の上限・必須検証の扱い）は変えていない。検証未実施は今までどおり P1。
- 上げた後の最初のレビューは、指示書が変わったので前回 `CLEAN` の系列では 1 回 full になる（前回 CLEAN からの delta や同じ HEAD の省略は効かない）。前回 `NEEDS_FIX` の系列は、上の条件が揃えば delta のまま。

## [0.1.7] - Cloudflare Workers + vinext の構成の生成物があっても確認の結果を記録する / Record checks with Cloudflare Workers + vinext generated output

### 直したこと / Fixed
- `chk-run.sh` が、Cloudflare Workers + vinext（Next.js 互換の Vite の枠組み）の構成で、確認コマンド（型の生成・lint・テスト・ビルド）が
  全部通っても記録を残さなかった（標準エラーに「検証中に入力が変化したため記録しない」と出て終了コード 1。レビューは親の記録を使い回せず
  `no-record`）。確認コマンドが回すたびに書き直す次のもの（どれも git が無視している）を、入力と数えていたため:
  `.cloudflare/`（Workers 向けのビルドの出力と型の生成）・`.vinext/`（枠組みのキャッシュ）・作業ツリー直下の `next-env.d.ts`・
  `node_modules/.vitest-cache/`（テストのキャッシュ。キャッシュを切っても書く）・`node_modules/.mf/`（Workers の実行環境のまねをする道具のキャッシュ）。
  これらと `node_modules/.vite/`・`node_modules/.cache/` を、生成物の定義（`lanes/_common.sh`。`chk-run.sh` と `cleanup-after-merge.sh` が使う 1 か所）に足した。
  `node_modules/` の中は道具のキャッシュのフォルダだけで、パッケージの中身・`package.json`・`.package-lock.json` などは今までどおり入力。
  `next-env.d.ts` は作業ツリー直下のその名前だけ（語尾の一致ではない。下の階層の `next-env.d.ts` やほかの `*.d.ts` は入力のまま。
  定義に作業ツリー直下のファイル名そのものの一覧 `LANES_GENERATED_FILES` を足した）。どれも作業ツリー直下だけで、パッケージ配下
  （`apps/web/node_modules/.vite/` など）とサブモジュールの中は入力のまま。
  使い回す条件は緩めていない: 生成物として外すのは git が無視しているものだけで（追跡しているもの・無視されていない未追跡のものは、
  この場所にあっても入力）、生成物の中身は今までどおり生成物の指紋に入り、使い回すとき（`skip=same-tree`・`--query` の `reuse=yes`）は
  記録のときと同じであることを求める。
  `cleanup-after-merge.sh` も同じ定義を使う。今までは `.cloudflare/`・`.vinext/`・`next-env.d.ts` を知らない物として後片付けを止めていた（exit 4）。
  `.cloudflare/` と作業ツリー直下の `next-env.d.ts` は、`dist/` と同じく linked worktree では退避して続け（ビルドの出力が千件を超えても止まらない）、
  本体 checkout では触らない。`.vinext/` は `.next/` と同じく退避せずに worktree ごと消す（パッケージ配下も）。`node_modules/` の中のキャッシュは
  今までどおり退避せずに消す。
  **上げた後は、`chk-run.sh` を 1 回通し直す。** `chk-run.sh` と `_common.sh` の中身が変わったので（どちらも入力の指紋に入る）、前の版で残した
  確認済みの記録は 1 回だけ使えなくなる（レビューの問い合わせは `input-changed`）。
  With a Cloudflare Workers + vinext (a Vite-based, Next.js-compatible framework) setup, `chk-run.sh` refused to record a passing check
  ("inputs changed during the check", exit 1) because the check command rewrites git-ignored files on every run: `.cloudflare/`
  (Workers build output and generated types), `.vinext/` (framework cache), `next-env.d.ts` at the worktree root,
  `node_modules/.vitest-cache/` (written even with `--no-cache`) and `node_modules/.mf/`. These, plus `node_modules/.vite/` and
  `node_modules/.cache/`, are now part of the shared generated-output definition in `lanes/_common.sh` (new list `LANES_GENERATED_FILES`
  for exact file names at the worktree root). Other `node_modules/` content, nested `next-env.d.ts` files, package-level directories
  (such as `apps/web/node_modules/.vite/`) and submodules are still inputs. Reuse is not relaxed: only git-ignored files are treated as
  generated (tracked and non-ignored untracked files stay inputs), and their content must still match the record.
  `cleanup-after-merge.sh` uses the same definition: `.cloudflare/` and the root `next-env.d.ts` are archived like `dist/` in linked
  worktrees (left untouched in the main checkout), and `.vinext/` is deleted with the worktree like `.next/`, instead of stopping the cleanup (exit 4).
  After upgrading, run `chk-run.sh` once again: records made by the previous version no longer match (`input-changed`) because
  `chk-run.sh` and `_common.sh` changed.

## [0.1.6] - 生成物の中のリンクがあっても確認の結果を記録する / Record checks when generated output contains symlinks

### 直したこと / Fixed
- `chk-run.sh` が、生成物（`dist/`・`.next/` などの中）にリンクが 1 本でもあると、行き先に関係なく「通ったが記録しない」
  （`record=no reason=unresolvable（生成物がリンクか、普通のファイルでない）`）にしていた。ビルドが出力の中に依存へのリンクを作る構成
  （例: `.next/node_modules/<名前>` → `../../node_modules/<名前>`）では、確認が毎回通っても記録が一度も残らず、レビューが親の記録を
  使い回せなかった（`no-record`）。生成物の中のリンクを、入力のリンクと同じ基準で扱うようにした: 作業ツリーの中を指すなら、
  向き先と行き先の中身を生成物の指紋に入れて記録する。作業ツリーの外（か `.git` の中）を指す・行き先が無い・行き先が普通のファイルでも
  フォルダでもないリンクは、今までどおり記録しない（理由にどのリンクかを出す）。使い回す条件は緩めていない。
  **この版に上げた後は、`chk-run.sh` を 1 回通し直す。** `chk-run.sh` の中身が変わったので（入力の指紋に入る）、前の版で残した
  確認済みの記録は 1 回だけ使えなくなる（レビューの問い合わせは `input-changed`）。
  `chk-run.sh` no longer refuses to record a passing check just because a generated directory (`dist/`, `.next/`, ...) contains a
  symlink. Symlinks inside generated output are now treated like symlinks in inputs: if the target is inside the worktree, the link
  target and its content go into the generated fingerprint and the result is recorded; links pointing outside the worktree (or into
  `.git`) and dangling links still prevent recording, and the reason names the link.
  After upgrading, run `chk-run.sh` once again: records made by the previous version no longer match (`input-changed`) because
  `chk-run.sh` itself changed.

## [0.1.5] - 確認の記録を使えないレビューを起動の前に止める / Stop reviews that cannot reuse the check record

### 足したこと / Added
- 設定キー `LANES_REVIEW_REQUIRE_CHECKS`（既定 `0` = 今までどおり）を足した。`1` にすると、レビューランチャ（`run-review.sh` /
  `run-codex-review.sh` / `run-claude-review.sh`）は、親の `chk-run.sh` の記録を使えないと分かったとき（`no-record` /
  `uncommitted` / `input-changed`）、レビューの子を起動せずに止める（`EXIT:2`。`.done` に `note=起動前の誤り` として理由と直し方が残る）。
  確認コマンドが未設定の案件・`LANES_REVIEW_REUSE_CHECKS=0` のときは止めない。`chk-run.sh` が通っても `record=no` になる構成は、
  記録が無いので `no-record` として止まる（`record=no` の理由を先に直す）。その起動だけ記録なしで回すなら
  `--allow-missing-checks`（証跡に残る）。この値は `chk-run.sh` の入力の指紋に入らない（起動のときだけ環境変数で渡しても記録は合う）。
  記録が無いまま起動したレビューは、読み取り専用の閉じ込めの中で必須検証を回せず、「必須検証が未完了」の指摘で終わることが多い。
  この指摘は直しのレーンでは直せないので、周回だけが増えていた。`chk-run.sh` を必ず通す運用なら `1` を勧める。
  **この版に上げた後は、`chk-run.sh` を 1 回通し直す。** `chk-run.sh` の中身が変わったので（入力の指紋に入る）、前の版で残した
  確認済みの記録は 1 回だけ使えなくなる（レビューの問い合わせは `input-changed`。`1` にしていれば、通し直すまで止まる）。
  New config key `LANES_REVIEW_REQUIRE_CHECKS` (default `0`, unchanged behavior). With `1`, review launchers stop before starting the
  reviewer (`EXIT:2`, reason and fix recorded in `.done`) when the parent `chk-run.sh` record cannot be reused (`no-record` /
  `uncommitted` / `input-changed`). Use `--allow-missing-checks` to run a single review without a record.
  After upgrading, run `chk-run.sh` once again: records made by the previous version no longer match (`input-changed`) because
  `chk-run.sh` itself changed.

## [0.1.4] - モデルと effort を記録に残す / Record the model and effort of each lane

### 足したこと / Added
- ランチャが、そのレーンで CLI に渡す設定のモデルと effort を記録に残すようにした。`logs/<label>.pid` に `model=` / `effort=` の行
  （空は、引数を付けずに CLI の既定に任せるという意味。起動の直後に書くので、CLI を起動する前に止まったレーンにも残る）、証跡 `logs/<label>.evidence.md` に「モデル: … / effort …」の行が入る
  （Gemini 実装の証跡には前からあり、Claude 実装・Codex 実装・Codex レビュー・Claude レビュー・QA を同じ形に揃えた）。
  起動ごとに effort やモデルを変えて試したとき、どの設定で回したレーンかを後から集計して比べられる。
  `.pid` を読む側（`lanes-status.sh`・監視）は行の名前で拾うので、動きは変わらない。
  起動ごとに effort を変える設定の書き方を `docs/config.md` に足した。
  Launchers now record the model and effort configured for the lane: `model=` / `effort=` lines in `logs/<label>.pid`
  (empty means the flag is omitted and the CLI default is used; written at launch, so it is also present for lanes that stopped before starting the CLI) and a "モデル: … / effort …" line in `logs/<label>.evidence.md`.
  This lets you compare lanes run with different settings afterwards. Readers of `.pid` look fields up by name, so behavior is unchanged.

## [0.1.3] - detach-run.sh 経由でも記録を使い回す直し / Reuse records through detach-run.sh

### 直したこと / Fixed
- `detach-run.sh` 経由で起動したレビューが、`python3` の入口が環境変数を書き換える Mac で、親の `chk-run.sh` の記録を使い回さなかった
  （証跡が毎回 `input-changed`。0.1.2 の直しが、こうした Mac の普段のシェルからの起動では効いていなかった）。
  Mac の `python3` は、本物の前に入口を通ることが多い（Xcode の `/usr/bin/python3`・pyenv の shims など）。入口は、本物を起動する前に
  環境変数を書き換える（Xcode: `MANPATH` の先頭へ通るたびに足す・`SDKROOT` などを足す / pyenv: `PYENV_DIR` に最初に通った場所を入れる・
  `PATH` の先頭に本物の場所を足す）。`detach-run.sh` は切り離しに `python3` を使い、そこから見えた環境変数をそのまま起動するコマンドへ
  渡していたので、起動したランチャだけが呼び出し元と違う環境で動き、入力の指紋（環境変数が入る）が `chk-run.sh` を回したときと合わなかった。
  `detach-run.sh` は、呼び出し元のシェルの環境変数をそのまま起動するコマンドへ渡すようにした（`python3` の入口や `python3` 自身が
  足した・書き換えた分は渡さない。挟まずに起動したときと同じ環境で動く。値はパイプで渡し、ファイルにも引数にも書かない）。
  使い回す条件（入力の指紋）は緩めていない。
  この不具合は、テストの結果も回す場所で変えていた: `lanes/tests/test-review-reuse-launch.sh` は、入口を一度通った後の環境
  （レーンの中・`chk-run.sh` の確認コマンドの中）から回すと緑、普段のシェルから回すと赤だった（pyenv は一度通ると `PATH` の先頭が
  本物になり、そこから先は入口を通らないので、赤が隠れた）。テストに、通るたびに環境変数を書き換える偽の `python3` の入口を
  PATH の先頭に置いた確認（どの Mac でも、直す前は赤・直した後は緑）と、同じ確認をそのまま回しても `chk-run.sh` の確認コマンドの
  中から回しても同じ結果になる確認を足した。
  Reviews launched through `detach-run.sh` never reused the parent's `chk-run.sh` record (`input-changed` every time) on Macs whose `python3`
  launcher rewrites environment variables, so the 0.1.2 fix did not take effect when launching from a plain shell on such Macs.
  On macOS, `python3` usually goes through a launcher before the real interpreter (Xcode's `/usr/bin/python3`, pyenv shims, and so on), and
  the launcher rewrites the environment first (Xcode prepends to `MANPATH` on every pass and adds `SDKROOT` and others; pyenv stores the
  directory of the first pass in `PYENV_DIR` and prepends the real interpreter's directory to `PATH`). `detach-run.sh` detaches with `python3`
  and passed the environment seen there to the launched command, so only the launched launcher ran in an environment different from its
  caller, and the input fingerprint (which includes environment variables) no longer matched the one recorded by `chk-run.sh`.
  `detach-run.sh` now passes the calling shell's environment to the launched command unchanged (nothing added or rewritten by the `python3`
  launcher or by `python3` itself is passed on; the command runs in the same environment as when launched without `detach-run.sh`; values travel
  through a pipe and are never written to a file or an argument). The reuse conditions (the input fingerprint) are unchanged.
  The bug also made a test result depend on where it ran: `lanes/tests/test-review-reuse-launch.sh` passed in an environment that had already
  gone through the launcher once (inside a lane, or inside the `chk-run.sh` check command) and failed from a plain shell (with pyenv, the first
  pass puts the real interpreter first in `PATH`, so later calls skip the launcher and hide the failure). The test now puts a fake `python3`
  launcher that rewrites the environment on every pass first in `PATH` (red before the fix and green after it on any Mac), and verifies that
  the same check gives the same result when run directly and when run inside the `chk-run.sh` check command.

## [0.1.2] - レビューで手元確認の記録を使い回す直し / Reuse check records in reviews

### 直したこと / Fixed
- `chk-run.sh` が成功を記録した直後に `detach-run.sh` 経由でレビューを起動すると、証跡が毎回「親の chk-run の記録は使わない: input-changed」になり、
  必須検証の使い回しが効かなかった。`detach-run.sh` が起動ログ（`<worktree>/logs/launch.log`）をランチャの問い合わせより先に書き、
  その無視対象のファイルが入力の指紋に入っていたため（dry-run や手での問い合わせでは再現しない）。
  ランチャの記録を入力の指紋に入れないようにした。名前が記録に似ているだけでは外さない: ランチャと `detach-run.sh` が、`logs/` に書く前に
  書く名前の持ち主を台帳（`logs/.lanes-records`。`label:<label>` か `file:<名前>` の行）へ載せ、`chk-run.sh` は台帳に載っている持ち主の
  決まった名前のファイル（`<label>.pid`・`.done`・`.log`・`.json`・`.prompt.md`・`.evidence.md`・起動ログなど。git が無視している普通のファイル）だけを外す。
  台帳に無い名前のファイル（確認コマンドが読む `logs/input.json` など）、`logs/` の中のフォルダ、リンク、追跡しているファイルは今までどおり入力として
  照合する（中身を変えれば、古い成功の記録を使い回さずに回し直す）。レビューの後に `chk-run.sh` を呼び直しても、同じ確認を省く（`skip=same-tree`）。
  この版より前のランチャが書いた記録は台帳に無いので入力として数える（同じ label を起動し直すと台帳に載る）。
  台帳が symlink・ハードリンク・FIFO（名前付きパイプ）など、普通のファイルでないときは、ランチャは書かず、`chk-run.sh` も使わない
  （どちらも待たずに開いてから種別を確かめるので、台帳が FIFO でも `chk-run.sh`・レビューの起動は止まらない）。
  Reviews launched through `detach-run.sh` right after a successful `chk-run.sh` never reused the parent's check record
  (`input-changed`), because `detach-run.sh` wrote the launch log (`<worktree>/logs/launch.log`) before the launcher queried the record,
  and that git-ignored file was part of the input fingerprint. Launcher records are no longer part of the fingerprint. A record-like name is not enough:
  launchers and `detach-run.sh` register the owner of what they write in a ledger (`logs/.lanes-records`, lines of `label:<label>` or `file:<name>`)
  before writing, and `chk-run.sh` only skips the well-known file names of registered owners (`<label>.pid`, `.done`, `.log`, `.json`, `.prompt.md`,
  `.evidence.md`, launch logs, and so on; git-ignored regular files). Unregistered names (for example a `logs/input.json` read by the check command),
  subdirectories, links, and tracked files under `logs/` are still fingerprinted, so changing them re-runs the check instead of reusing an old success.
  Records written by launchers older than this version are not in the ledger and count as input until the same label is launched again.
  If the ledger is a symlink, a hard link, or not a regular file (for example a FIFO), launchers do not write to it and `chk-run.sh` ignores it;
  both open it without blocking and check the file type afterwards, so a FIFO ledger cannot make `chk-run.sh` or a review launch hang.
- `detach-run.sh` が、起動ログのパスに FIFO（名前付きパイプ）があると、読み手が現れるまで待ち続けた（読み手がいれば、起動したコマンドの出力が
  その先へ流れた）。ハードリンクのときは、追記が別の名前のファイルにも届いた。起動ログは待たずに開いてから種別を確かめ、普通のファイル
  （ハードリンクでないもの）か `/dev/null` のような文字デバイスでなければ、書かずに exit 2 で止め、コマンドを起動しないようにした
  （symlink を辿らないのは今までどおり）。
  `detach-run.sh` waited forever when the launch log path was a FIFO with no reader (with a reader, the launched command's output went into it),
  and appended through a hard link into the file's other name. The launch log is now opened without blocking and its type is checked afterwards:
  unless it is a regular file with a single link or a character device such as `/dev/null`, nothing is written, the command is not started,
  and the script exits with status 2 (symlinks are still not followed).
- `chk-run.sh` が、確認コマンドは通ったのに結果を記録しないとき（未 commit の変更がある・確認コマンドや依存を確実に照合できない）、何も出さずに終わっていた。
  そのためレビューの証跡が `no-record` になる理由が分からなかった（`.lanes/check.sh` に `exec zsh -f …` と書いただけで起きる。`exec` は
  「引数のコマンドを起動する包み」なので、仕様どおり記録しない）。`record=no reason=<uncommitted|unresolvable>（理由）` の行を出すようにした。
  説明には原因になったファイルや書き方が出る（例: `確認コマンド（.lanes/check.sh）の「exec」`）。記録する・しないの条件は変えていない。
  `chk-run.sh` printed nothing when the check command passed but the result was not recorded (uncommitted changes, or a check command or dependency
  that cannot be fingerprinted reliably), so it was unclear why review evidence said `no-record` (writing `exec zsh -f …` in `.lanes/check.sh` is enough:
  `exec` is a wrapper that launches its argument, so by design the result is not recorded). It now prints
  `record=no reason=<uncommitted|unresolvable>` with an explanation naming the file or construct. The conditions for recording are unchanged.
- `cleanup-after-merge.sh` が、`chk-run.sh` のビルドが残した無視対象の `dist/` で止まった（`EXIT:4`）。git が無視している生成物
  （作業ツリー直下の `dist/` `build/` `out/` の中など）は、残骸と同じく退避してから後片付けを続けるようにした（本体 checkout の生成物は退避も削除もしない）。
  生成物の定義は `chk-run.sh` と共通の 1 か所（`lanes/_common.sh` の `LANES_GENERATED_DIRS` / `LANES_GENERATED_SUFFIXES`）にまとめた。
  git が無視していない未追跡ファイルや、知らない除外ファイルで止まる動きは変えていない。
  `cleanup-after-merge.sh` stopped (`EXIT:4`) on a git-ignored `dist/` left by the `chk-run.sh` build. Git-ignored build outputs
  (files under the worktree's top-level `dist/`, `build/`, `out/`, and so on) are now archived like other leftovers and the cleanup continues
  (in the main checkout they are left in place). The definition of build outputs is shared with `chk-run.sh` in one place
  (`LANES_GENERATED_DIRS` / `LANES_GENERATED_SUFFIXES` in `lanes/_common.sh`). Untracked files that are not ignored, and unknown ignored files, still stop the cleanup.
- 必須検証を使い回さなかったレビューの証跡が、回せていなくても「レビューの中で実施」と書いていた。「レビューの中で回すよう指示」に直し、
  使わなかった理由に一言の説明を足した（回せたかどうかは「必須検証の成功確認」の行が示す）。
  Review evidence no longer claims the required checks were "performed in the review" when they were only requested;
  it now says they were requested and adds a short explanation of why the parent's record was not reused.

### 変えたこと / Changed
- 起動元のシェルが `CLAUDE_EFFORT`・`CODEX_EFFORT`・`GEMINI_EFFORT` を環境変数として持っていて、設定ファイル（無ければ既定）と違う値で勝っているとき、
  ランチャが起動時に注意を 1 行出すようにした（`lanes-doctor.sh` でも出る）。勝つ順番（環境変数 > 設定ファイル > 既定）と、CLI に渡す値は変えていない。
  設定ファイルの値に固定する書き方（`CLAUDE_EFFORT="xhigh"` と値をそのまま書く）を `lanes.conf.example` と `docs/config.md` に書いた。
  When the launching shell has `CLAUDE_EFFORT`, `CODEX_EFFORT`, or `GEMINI_EFFORT` set as an environment variable and it overrides a different value
  from the config file (or the default), the launcher now prints a one-line notice at startup (`lanes-doctor.sh` shows it too).
  Precedence (environment variable > config file > default) and the value passed to the CLI are unchanged.
  `lanes.conf.example` and `docs/config.md` describe how to pin the config value (write the value literally, e.g. `CLAUDE_EFFORT="xhigh"`).
- Codex レビューの `--dry-run` の表示に、必須検証を使い回すかどうか（`必須検証の使い回し: yes / no / off`）を出すようにした（Claude レビューと同じ）。
  The Codex review `--dry-run` output now shows whether the parent's check record will be reused, like the Claude review.

## [0.1.1] - chk-run の記録の直し / chk-run record fix

### 直したこと / Fixed
- `chk-run.sh` が npm の作業ツリーで成功を一度も記録しなかった。`node_modules/.bin/*` のシンボリックリンクを見て、毎回「使い回し不可」と判断していたため。
  リンクの実体が作業ツリーの中にあれば、リンク先の中身をハッシュしたうえで記録・使い回しを続けるようにした。作業ツリーの外を指すリンクや行き先の無いリンクは、今までどおり記録しない。
  `chk-run.sh` never recorded a successful run in npm worktrees, because the symlinks in `node_modules/.bin/*` disabled reuse. Symlinks that resolve inside the worktree no longer disable reuse (their targets are still hashed). Symlinks pointing outside the worktree, and dangling ones, still disable it.

## [0.1.0] - 最初の公開 / Initial release

### 追加 / Added
- レーンのランチャ（`lanes/`）: Claude・Codex・Gemini（Antigravity CLI `agy`）の実装とレビューを、1 作業 = 1 worktree = 1 ランチャで並列に回す。
  入口は `run-impl.sh`（実装）と `run-review.sh`（レビュー）。構成（`LANES_TOOLS`）に合わせて振り分ける（4 構成: `full` / `claude-codex` / `claude-gemini` / `claude-only`）。
  Lane launchers for running Claude, Codex, and Gemini implementation and review in parallel (one task = one worktree = one launcher), routed by the tool profile.
- 生死の記録と見張り: `logs/<label>.{pid,done}`、`lanes-status.sh`（RUNNING / STALLED / DONE / FAILED / DEAD）、`lanes-watch.sh`（5 分ごとの見回りと `WAKE:` 通知）。
  Liveness records and monitoring.
- レビューの合否の厳格な判定（最終行の `VERDICT:`。途中で切れた出力や曖昧な文は CLEAN にしない）と、同じ確認を繰り返さない仕組み（`--mode auto` の差分レビュー、round 3 以降の P2/P3 の後回し）。
  Strict review verdicts and de-duplication of repeated reviews.
- 安全策: サブスクでのログインの点検（API キーでの起動を止める）、MCP の遮断、同じ label の排他、レビューと QA の読み取り専用（前後の比較・push の遮断）、
  git の制御ファイルの指紋比較、`logs/` や作業場所の symlink・ハードリンクを辿らない書き込み。
  Safety measures: subscription-login checks, MCP blocking, per-label locking, read-only reviews, git control-file fingerprinting, and writes that never follow symlinks or hard links.
- 同じ確認を繰り返さない仕組み: レビューは親の確認済みの記録（`chk-run.sh --query`）を使い回す（`LANES_REVIEW_REUSE_CHECKS`）。Claude レビューも差分の自動切り替え（`--mode auto`）。
  Reviews reuse the parent's recorded check results, and Claude reviews also switch to delta mode automatically.
- 司令塔の見張り: 定期の確認の間隔（`LANES_CHECK_INTERVAL_MIN`、既定 10 分）、見張りが終わるときの `RE-ARM:` 行、かけ直し忘れを止める Claude Code の Stop フック（`lanes/hooks/claude-stop-watch-guard.sh`）。
  Commander watch: configurable check interval (default 10 minutes), a `RE-ARM:` line when the watcher exits, and a Claude Code Stop hook that prevents finishing a reply without the watcher.
- 適度に締める仕組み: レビューの周回の上限（`LANES_REVIEW_MAX_ROUNDS`、既定 5。超えたら `GATE: ESCALATE` で人に返す）、受け入れ済みの限界（`.lanes/accepted-limitations.md` をレビューの指示書に必ず入れる）、締め切り前の機能の凍結（運用ルール）。
  Wrap-up controls: a review round limit (`GATE: ESCALATE`), accepted limitations fed into every review prompt, and a feature freeze rule before release.
- 起動前の点検（`lanes-doctor.sh`）、導入（`install.sh`。`--dry-run` / `--uninstall`）、自己テスト（`selftest.sh`。偽の CLI で 4 構成を回す）。
  Pre-flight checks, installer, and self-test.
- 汎用のスキル 6 本（`skills/`。開発の流れの `dev-loop` を含む）、運用ルールのひな形（`templates/`）、日本語と英語の手順書。
  Six generic skills (including the `dev-loop` development flow), operating-rule templates, and Japanese/English documentation.
