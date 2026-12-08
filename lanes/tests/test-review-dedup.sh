#!/bin/zsh -f
# review-dedup.zsh の自己テスト。一時 git リポで round / 前回 head / モード / ゲート / 後回し票を確かめる。
# 実行: zsh -f lanes/tests/test-review-dedup.sh（キットのルートから）
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
# 普段のシェルの git 追跡・診断出力（GIT_TRACE* など）も外す（警告の場面だけテスト内で明示的に作る）
for _v in ${(k)parameters[(I)GIT_TRACE*]} ${(k)parameters[(I)GIT_DEBUG*]} GIT_CURL_VERBOSE; do unset "$_v" 2>/dev/null || true; done
unset _v
scratch_root="${LANES_SCRATCH:-${TMPDIR:?LANES_SCRATCH または TMPDIR が必要}}"
root="$(mktemp -d "${scratch_root%/}/test-review-dedup.XXXXXX")"
trap 'cd /; rm -rf -- "$root"' EXIT
mkdir -p "$root/home" "$root/xdg-config" "$root/state"
export HOME="$root/home" XDG_CONFIG_HOME="$root/xdg-config" XDG_STATE_HOME="$root/state" LANES_CONF="$root/no-such.conf" LANES_SCRATCH="$root"
LANES_DIR="${0:A:h:h}"; source "$LANES_DIR/_common.sh"; source "$LANES_DIR/review-dedup.zsh"
cd "$root"
git init -q r; lanes_test_assert_repo r; cd r; git config user.email you@example.com; git config user.name you
print a > a.txt; git add a.txt; git commit -qm c1; h1=$(git rev-parse HEAD)
mkdir -p logs
tree1="$(rvd_snapshot .)"
pass=0; fail=0
eq() { if [[ "$2" == "$3" ]]; then pass=$((pass+1)); print -- "ok   $1 = $2"; else fail=$((fail+1)); print -- "FAIL $1: '$2'（期待 '$3'）"; fi; }
eq series        "$(rvd_series rev-wap83-r5)" rev-wap83
eq series-nor    "$(rvd_series rev-foo)" rev-foo
eq round-label   "$(rvd_round logs rev-wap83 rev-wap83-r5 0)" 5
eq round-arg     "$(rvd_round logs rev-wap83 rev-wap83-r5 7)" 7
eq round-new     "$(rvd_round logs rev-foo rev-foo 0)" 1
eq mode-r1       "$(rvd_decide_mode . "$(rvd_prev_head logs rev-wap83 1)")" full
# round 1 の evidence（旧形式）を置く
print -- "- VERDICT: NEEDS_FIX\n- 実行: x / 約 1 分 / EXIT:0\n- HEAD: ${h1:0:12} → ${h1:0:12} / 作業ツリー差分行 0" > logs/rev-wap83-r1.evidence.md
eq prev-r2       "$(rvd_prev_head logs rev-wap83 2)" "${h1:0:12}"
eq mode-same     "$(rvd_decide_mode . "${h1:0:12}" "VERDICT: CLEAN" ctx ctx "$tree1" "$tree1")" same
eq prev-verdict  "$(rvd_prev_verdict logs rev-wap83 2)" "VERDICT: NEEDS_FIX"
print b >> a.txt; git commit -qam c2
eq mode-delta    "$(rvd_decide_mode . "${h1:0:12}" "VERDICT: CLEAN" ctx ctx "$(rvd_snapshot .)" "$tree1")" delta
git checkout -q --orphan other; git commit -qm o --allow-empty
eq mode-notanc   "$(rvd_decide_mode . "${h1:0:12}")" full
git checkout -q master 2>/dev/null || git checkout -q main
eq mode-badsha   "$(rvd_decide_mode . deadbeef)" full
# 失敗した round の evidence は飛ばして、その前を使う
print -- "- VERDICT: NONE\n- 実行: x / EXIT:1\n- HEAD: aaaa → bbbb" > logs/rev-wap83-r2.evidence.md
eq prev-skipfail "$(rvd_prev_head logs rev-wap83 3)" "${h1:0:12}"
# state（label に -r が無い系列）
rvd_save_state logs rev-foo 2 "$h1" "VERDICT: NEEDS_FIX" FIX rev-foo
eq state-round   "$(rvd_round logs rev-foo rev-foo 0)" 3
eq state-prev    "$(rvd_prev_head logs rev-foo 3)" "$h1"
# ゲート
eq gate-r2-p2    "$(rvd_gate 2 'VERDICT: NEEDS_FIX' 0 0)" FIX
eq gate-r3-p2    "$(rvd_gate 3 'VERDICT: NEEDS_FIX' 0 0)" MERGE_WITH_FOLLOWUP
eq gate-r3-p1    "$(rvd_gate 3 'VERDICT: NEEDS_FIX' 0 1)" STOP_P0P1
eq gate-r1-p0    "$(rvd_gate 1 'VERDICT: NEEDS_FIX' 1 0)" FIX
eq gate-clean    "$(rvd_gate 5 'VERDICT: CLEAN' 0 0)" CLEAN
# 後回し票
print -- "本文\n- [P2] **a** — x\n- [P3] b\n- [P1] c" > logs/r.log
rvd_write_followups logs/r.log logs/rev-wap83.followups.md 3 abc rev-wap83-r3
eq followups-n   "$(grep -c '^- \[P[23]\]' logs/rev-wap83.followups.md)" 2
eq followups-p1  "$(grep -c '\[P1\]' logs/rev-wap83.followups.md)" 0
cat <<'EOF_R93' > logs/r93.log
- [P2] **境界の値で取り違える**
  - **場所:**
    - `src/render.ts:77-92`
    - `src/render.ts:123-125`
  - **影響:**
    - 古い値が残る。
  - **直し方:**
    1. 数え方をそろえる。
    ```ts
    const n = count(html)
    ```

- [P3] **README の書き足し**
  - **場所:** `README.md:42`

VERDICT: NEEDS_FIX
EOF_R93
rvd_write_followups logs/r93.log logs/rev-93.followups.md 3 def rev-93-r3
want_r93="$(cat <<'EOF_R93_WANT'
- [P2] **境界の値で取り違える**
  - **場所:**
    - `src/render.ts:77-92`
    - `src/render.ts:123-125`
  - **影響:**
    - 古い値が残る。
  - **直し方:**
    1. 数え方をそろえる。
    ```ts
    const n = count(html)
    ```

- [P3] **README の書き足し**
  - **場所:** `README.md:42`
EOF_R93_WANT
)"
eq followups-raw-nesting "$(tail -n +4 logs/rev-93.followups.md)" "$want_r93"
# 閉じた囲み内の 4 空白フェンス例に余計な閉じ行を足さず、Makefile 例の先頭タブ保持と入れ子 Python 例の外側タブ分離を両立する
cat <<'EOF_R93_F1' > logs/r93-f1.log
  - [P2] **Makefile の例**
  ```makefile
  all:
  	@echo ok
  ```
EOF_R93_F1
printf '\n  - [P2] **Python の例**\n    ```python\n    x = 1\n  \tx += 1\n    ```\n\n' >> logs/r93-f1.log
cat <<'EOF_R93_F1B' >> logs/r93-f1.log
- [P3] **フェンス例を含む指摘**
```md
例:
    ```
```
EOF_R93_F1B
cat <<'EOF_R93_F2' > logs/r93-f2.log
- [P3] **次の回の指摘**
  - **場所:** `src/ok.ts:10`

VERDICT: CLEAN
EOF_R93_F2
rvd_write_followups logs/r93-f1.log logs/rev-93-fix2.followups.md 3 aaa rev-93-r3
rvd_write_followups logs/r93-f2.log logs/rev-93-fix2.followups.md 4 bbb rev-93-r4
fix2_state="$("$LANES_PY" -I - logs/rev-93-fix2.followups.md <<'PY_FIX2_CHK'
import pathlib, re, sys
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
has_tab = "\t@echo ok" in lines
fenced, r4_outside, in_py, py_lines = False, False, False, []
for ln in lines:
    m = re.match(r"^ {0,3}(`{3,})(.*)$", ln)
    if m:
        if not fenced and "`" not in m.group(2):
            fenced = True
            in_py = m.group(2).strip() == "python"
        elif fenced and not m.group(2).strip():
            fenced = in_py = False
        continue
    if in_py:
        py_lines.append(("  " + ln[1:]) if ln.startswith("\t") else (ln[2:] if ln.startswith("  ") else ln.lstrip(" ")))
    if ln.startswith("## round 4（") and not fenced:
        r4_outside = True
py_ok = False
if py_lines:
    try:
        ns = {}
        exec(compile("\n".join(py_lines) + "\n", "<followup>", "exec"), ns)
        py_ok = ns.get("x") == 2 and py_lines == ["x = 1", "x += 1"]
    except SyntaxError:
        py_ok = False
print(f"tab={has_tab} py_ok={py_ok} fenced={fenced} r4_outside={r4_outside}")
PY_FIX2_CHK
)"
eq followups-fix2-tab-and-fence "$fix2_state" "tab=True py_ok=True fenced=False r4_outside=True"
# Issue #95: (1) 記号直後タブの箇条書きから取り出したコード行の一致、(2) 4 空白閉じ記号のみの囲みの閉じ補完と次 round 見出しの囲み外維持、(3) 末尾の解消確認・検証表の除去
printf ' -\t[P2] 例\n     ```python\n     x = 1\n\tx += 1\n     ```\n   -\t子の項目\n        子の続き\n\n' > logs/r95-1.log
cat <<'EOF_R95_1B' >> logs/r95-1.log
- [P3] フェンス例のみの未閉鎖指摘
```md
例:
    ```

前回 P2「並び順」: 解消済み
RESOLVED_PREVIOUS_FINDINGS: YES
| 検証 | 結果 |
|---|---|
| unit | PASS |
後始末を確認した。
CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP
VERDICT: CLEAN
EOF_R95_1B
rvd_write_followups logs/r95-1.log logs/rev-95.followups.md 3 ccc rev-95-r3
rvd_write_followups logs/r93-f2.log logs/rev-95.followups.md 4 ddd rev-95-r4
r95_state="$("$LANES_PY" -I - logs/r95-1.log logs/rev-95.followups.md <<'PY_R95_CHK'
import pathlib, re, sys

def extract_first_item_py(lines):
    # CommonMark の箇条書き項目とコード囲みの桁規則で最初の項目の python コード行を取り出す
    def cols(s, c=0):
        for ch in s:
            if ch == " ": c += 1
            elif ch == "\t": c += 4 - c % 4
            else: break
        return c
    def strip_cols(s, target):
        c = pos = 0
        while pos < len(s) and c < target:
            if s[pos] == " ": c += 1; pos += 1
            elif s[pos] == "\t":
                step = 4 - c % 4
                if c + step <= target: c += step; pos += 1
                else: return " " * (c + step - target) + s[pos + 1:]
            else: return None
        return s[pos:] if c >= target else None
    for idx, ln in enumerate(lines):
        m = re.match(r"^([ \t]*)([-*+])([ \t]+)(.*)$", ln)
        if m and "[P2]" in m.group(4):
            w = cols(m.group(3), cols(m.group(1)) + len(m.group(2)))
            fenced, fi, out = False, 0, []
            for sub in lines[idx + 1:]:
                if not sub.strip(" \t"):
                    if fenced: out.append("")
                    continue
                inner = strip_cols(sub, w)
                if inner is None:
                    break
                fm = re.match(r"^( {0,3})(`{3,})(.*)$", inner)
                if fm:
                    if not fenced and "`" not in fm.group(3):
                        fenced, fi = True, len(fm.group(1))
                    elif fenced and not fm.group(3).strip():
                        return out
                    continue
                if fenced:
                    pad = min(fi, len(inner) - len(inner.lstrip(" ")))
                    out.append(inner[pad:])
            return out
    return []

orig_lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
saved_text = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
saved_lines = saved_text.splitlines()
orig_py = extract_first_item_py(orig_lines)
saved_py = extract_first_item_py(saved_lines)
code_same = orig_py == ["x = 1", "x += 1"] and saved_py == orig_py

fenced, fchar, flen, findent, r4_outside = False, "", 0, 0, False
for ln in saved_lines:
    ind = len(ln) - len(ln.lstrip(" "))
    m = re.match(r"^[ ]*(`{3,}|~{3,})(.*)$", ln)
    if m:
        tok, suf = m.groups()
        if not fenced and ind < 4:
            fenced, fchar, flen, findent = True, tok[0], len(tok), ind
            continue
        if fenced and tok[0] == fchar and len(tok) >= flen and not suf.strip() and ind < findent + 4:
            fenced = False
            continue
    if ln.startswith("## round 4（") and not fenced:
        r4_outside = True

trimmed = all(x not in saved_text for x in ("解消済み", "RESOLVED_PREVIOUS_FINDINGS", "| unit | PASS |", "後始末を確認した", "CHECKS:"))
child_kept = "  -    子の項目\n       子の続き" in saved_text
print(f"code_same={code_same} child_kept={child_kept} fenced={fenced} r4_outside={r4_outside} trimmed={trimmed}")
PY_R95_CHK
)"
eq followups-issue95 "$r95_state" "code_same=True child_kept=True fenced=False r4_outside=True trimmed=True"
eq delta-note    "$(rvd_delta_note . "${h1:0:12}" 3 | grep -c 'round 3 以降')" 1
eq unresolved-format "$(rvd_unresolved_note "$(rvd_prev_record logs rev-foo 3)" | grep -Fc '行頭からそのまま、独立した 1 行に RESOLVED_PREVIOUS_FINDINGS: YES とだけ書く（箇条書き・引用・表・コードブロック・行内コード・太字にしない）。例や説明の中で宣言の名前を書かない。')" 1
# 解消を確かめた行に重大度の印を付けると今回の指摘として数えられ、本文が CLEAN でも NEEDS_FIX になる。書き方を指示に入れる
eq unresolved-tags "$(rvd_unresolved_note "$(rvd_prev_record logs rev-foo 3)" | grep -c '解消を確かめた行の頭には、重大度の印（\[P0\]〜\[P3\]）を書かない')" 1
# round 3 以降の後回し案内には、今回が元から CLEAN または今回の印付きの P2/P3 を保存して CLEAN にした場合だけ通る条件と、印無し NEEDS_FIX は止まる旨を入れる（Issue #66）
eq unresolved-r3-defer-cond "$(rvd_unresolved_note "$(rvd_prev_record logs rev-foo 3)" 3 | grep -cE '今回の判定が元から CLEAN、または今回の印付きの P2/P3 を保存して CLEAN にした場合だけ.*今回の指摘に重大度の印を付けずに NEEDS_FIX にすると止まる')" 1
eq unresolved-tags-numbered "$(rvd_unresolved_note "$(rvd_prev_record logs rev-foo 3)" | grep -Fc '重大度の印（[P0]〜[P3]）を書かない（`[P2-1]`・`[P2・ブロックする]` のような番号や説明の付いた括弧の形も印として数える）')" 1
eq prev-failed-pair "$(rvd_prev_verdict logs rev-wap83 3)" "VERDICT: NEEDS_FIX"
eq gate-conflict-p1 "$(rvd_gate 3 'VERDICT: CLEAN' 0 1)" STOP_P0P1
# 周回の上限（既定 5）: 超えた周で CLEAN でなければ ESCALATE（人に返す）。上限以内・CLEAN はそのまま
eq escalate-r6     "$(rvd_escalate 6 'VERDICT: NEEDS_FIX' STOP_P0P1)" ESCALATE
eq escalate-r5     "$(rvd_escalate 5 'VERDICT: NEEDS_FIX' STOP_P0P1)" STOP_P0P1
eq escalate-clean  "$(rvd_escalate 9 'VERDICT: CLEAN' MERGE_WITH_FOLLOWUP)" MERGE_WITH_FOLLOWUP
eq escalate-raised "$(LANES_REVIEW_MAX_ROUNDS=8 rvd_escalate 6 'VERDICT: NEEDS_FIX' FIX)" FIX
eq gate-conflict-p0 "$(rvd_gate 1 'VERDICT: CLEAN' 1 0)" FIX
eq mode-legacy "$(rvd_decide_mode . "$h1")" full
eq mode-unresolved "$(rvd_decide_mode . "$h1" 'VERDICT: NEEDS_FIX' ctx ctx clean:a clean:a)" full
eq mode-conditions "$(rvd_decide_mode . "$h1" 'VERDICT: CLEAN' ctx changed clean:a clean:a)" full
eq mode-dirty "$(rvd_decide_mode . "$h1" 'VERDICT: CLEAN' ctx ctx dirty:a clean:a)" full
# core.ignoreCase の読み方（rvd_ignore_case）・再利用条件（rvd_context）・修正回の比較（rvd_fix_mode）:
# 未設定と明示した false は同じ false にそろえ、true とエラー（不正値・読めない場所）は区別する
ic_orig="$(git config --local --get core.ignorecase || true)"
no_global() { GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null "$@"; }
git config --unset core.ignorecase 2>/dev/null || true
eq ic-unset       "$(no_global rvd_ignore_case .)" false
ctx_p="$root/ctx-prompt.md"; print -r -- 'ctx' > "$ctx_p"
ctx_unset="$(no_global rvd_context "$LANES_DIR" "$ctx_p" "$h1" auto early '' '' . none codex '')"
git config core.ignoreCase false
eq ic-false       "$(no_global rvd_ignore_case .)" false
ctx_false="$(no_global rvd_context "$LANES_DIR" "$ctx_p" "$h1" auto early '' '' . none codex '')"
eq ctx-unset-eq-false "$ctx_unset" "$ctx_false"
git config core.ignoreCase true
eq ic-true        "$(no_global rvd_ignore_case .)" true
ctx_true="$(no_global rvd_context "$LANES_DIR" "$ctx_p" "$h1" auto early '' '' . none codex '')"
[[ "$ctx_true" != "$ctx_false" ]] && eq ctx-true-diff diff diff || eq ctx-true-diff same diff
git config core.ignoreCase notabool
eq ic-badbool     "$(no_global rvd_ignore_case .)" error
ctx_err="$(no_global rvd_context "$LANES_DIR" "$ctx_p" "$h1" auto early '' '' . none codex '')"
[[ "$ctx_err" != "$ctx_false" && "$ctx_err" != "$ctx_true" ]] && eq ctx-err-diff diff diff || eq ctx-err-diff same diff
eq ic-missing-dir "$(no_global rvd_ignore_case "$root/no-such-repo")" error
if [[ -n "$ic_orig" ]]; then git config core.ignorecase "$ic_orig"; else git config --unset core.ignorecase 2>/dev/null || true; fi
# 設定ファイルの指定先がフォルダ・壊れた設定ファイル・読めない設定ファイルのとき（標準エラーに警告やエラーが出る場合を含む）:
# 未設定（false）と誤認せず error にし、前回 CLEAN の側（rvd_decide_mode）でも同じ HEAD・子孫 HEAD ともに省略・delta を選ばず full にする
ic_dircfg="$root/ic-dircfg"; mkdir -p "$ic_dircfg"
ic_badcfg="$root/ic-badcfg"; print -r -- '[bad' > "$ic_badcfg"
ic_unrcfg="$root/ic-unrcfg"; print -r -- $'[core]\n\tignoreCase = true' > "$ic_unrcfg"; chmod 000 "$ic_unrcfg"
h2_cur="$(git rev-parse HEAD)"; tree2_cur="$(rvd_snapshot .)"
git config --unset core.ignorecase 2>/dev/null || true
for ic_case ic_file in dircfg "$ic_dircfg" badcfg "$ic_badcfg" unrcfg "$ic_unrcfg"; do
  eq "ic-$ic_case" "$(GIT_CONFIG="$ic_file" no_global rvd_ignore_case .)" error
  ctx_c="$(GIT_CONFIG="$ic_file" no_global rvd_context "$LANES_DIR" "$ctx_p" "$h1" auto early '' '' . none codex '')"
  eq "decide-same-$ic_case"  "$(GIT_CONFIG="$ic_file" no_global rvd_decide_mode . "$h2_cur" 'VERDICT: CLEAN' "$ctx_c" "$ctx_c" "$tree2_cur" "$tree2_cur")" full
  eq "decide-delta-$ic_case" "$(GIT_CONFIG="$ic_file" no_global rvd_decide_mode . "$h1" 'VERDICT: CLEAN' "$ctx_c" "$ctx_c" "$tree2_cur" "$tree1")" full
  eq "fixmode-err-$ic_case"  "$(GIT_CONFIG="$ic_file" no_global rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex false)" full
done
# ローカル設定が false で rc=0 でも、他の設定先（フォルダなど）や明示した追跡出力で標準エラーに出力が出たら error に倒す
git config core.ignoreCase false
eq ic-rc0-warn "$(GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$ic_dircfg" rvd_ignore_case .)" error
eq ic-trace-warn "$(GIT_TRACE=2 no_global rvd_ignore_case .)" error
# rvd_stable_ignore_case: 開始時の有効値と終了時の再読取が一致するときだけ値を返し、変化・error は空にする
eq stable-ic-same   "$(no_global rvd_stable_ignore_case . false)" false
eq stable-ic-chg    "$(no_global rvd_stable_ignore_case . true)" ''
eq stable-ic-err    "$(GIT_CONFIG="$ic_dircfg" no_global rvd_stable_ignore_case . false)" ''
eq stable-ic-badarg "$(no_global rvd_stable_ignore_case . error)" ''
chmod 600 "$ic_unrcfg"
if [[ -n "$ic_orig" ]]; then git config core.ignorecase "$ic_orig"; else git config --unset core.ignorecase 2>/dev/null || true; fi
ic_now="$(rvd_ignore_case .)"
# 前回 NEEDS_FIX の後: 前回の HEAD が祖先で、比較起点・レビュー役・有効な core.ignoreCase が一致し、前後とも未保存変更が無ければ delta。
# 起点違い・起点空・役の変更・役の不明・core.ignoreCase の変更や取得不能・旧記録・同じ HEAD・未保存変更・壊れた SHA は full
eq fixmode-delta    "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex "$ic_now")" delta
eq fixmode-basechg  "$(rvd_fix_mode . "$h1" clean:a clean:b "$(git rev-parse HEAD)" "$h1" codex codex "$ic_now")" full
eq fixmode-nobase   "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" '' codex codex "$ic_now")" full
eq fixmode-same     "$(rvd_fix_mode . "$(git rev-parse HEAD)" clean:a clean:a "$h1" "$h1" codex codex "$ic_now")" full
eq fixmode-dirty    "$(rvd_fix_mode . "$h1" dirty:a clean:b "$h1" "$h1" codex codex "$ic_now")" full
eq fixmode-legacy   "$(rvd_fix_mode . "$h1" clean:a '' "$h1" "$h1" codex codex "$ic_now")" full
eq fixmode-badsha   "$(rvd_fix_mode . deadbeef clean:a clean:a "$h1" "$h1" codex codex "$ic_now")" full
eq fixmode-rolechg  "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" gemini codex "$ic_now")" full
eq fixmode-roleless "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex '' "$ic_now")" full
[[ "$ic_now" == true ]] && ic_other=false || ic_other=true
eq fixmode-icchg    "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex "$ic_other")" full
eq fixmode-icless   "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex '')" full
eq fixmode-icprev-err "$(rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex error)" full
git config --unset core.ignorecase 2>/dev/null || true
eq fixmode-unset-false "$(no_global rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex false)" delta
eq fixmode-unset-true  "$(no_global rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex true)" full
git config core.ignoreCase notabool
eq fixmode-iccur-err   "$(no_global rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex error)" full
eq fixmode-iccur-err2  "$(no_global rvd_fix_mode . "$h1" clean:a clean:b "$h1" "$h1" codex codex false)" full
if [[ -n "$ic_orig" ]]; then git config core.ignorecase "$ic_orig"; else git config --unset core.ignorecase 2>/dev/null || true; fi
# 記録に残したレビュー役と core.ignoreCase: 再利用の記録の last_reviewer / last_ignore_case・旧記録は last_label の証跡の見出し
rvd_save_state logs role-a 1 "$h1" "VERDICT: NEEDS_FIX" FIX role-a-r1 ctx clean:a "$h1" "" "" 0 gemini true
eq record-reviewer-state "$(rvd_record_reviewer "$(rvd_state_file logs role-a)")" gemini
eq record-ic-true "$(rvd_record_get "$(rvd_state_file logs role-a)" ignore_case)" true
rvd_save_state logs role-ic-err 1 "$h1" "VERDICT: NEEDS_FIX" FIX role-ic-err-r1 ctx clean:a "$h1" "" "" 0 codex error
eq record-ic-err-omitted "$(rvd_record_get "$(rvd_state_file logs role-ic-err)" ignore_case)" ''
rvd_save_state logs role-b 1 "$h1" "VERDICT: NEEDS_FIX" FIX role-b-r1
eq record-ic-legacy "$(rvd_record_get "$(rvd_state_file logs role-b)" ignore_case)" ''
print -r -- '## Claude レビュー証跡（role-b-r1）' > logs/role-b-r1.evidence.md
eq record-reviewer-legacy "$(rvd_record_reviewer "$(rvd_state_file logs role-b)")" claude
eq record-reviewer-evidence "$(rvd_record_reviewer logs/role-b-r1.evidence.md)" claude
eq record-reviewer-none "$(rvd_record_reviewer '')" ''
# 実装した道具: --impl-engine gemini か、logs/ の .pid に lane=gemini の実装レーンがあれば Gemini 実装（レビューの .pid は数えない）
mkdir -p impl-logs; print -r -- $'pid=1\nlane=gemini-review' > impl-logs/r.pid
if rvd_impl_gemini impl-logs ''; then eq impl-review-pid gemini none; else eq impl-review-pid none none; fi
if rvd_impl_gemini impl-logs gemini; then eq impl-flag gemini gemini; else eq impl-flag none gemini; fi
print -r -- $'pid=1\nlane=gemini' > impl-logs/i.pid
if rvd_impl_gemini impl-logs claude; then eq impl-pid gemini gemini; else eq impl-pid none gemini; fi
eq delta-note-base  "$(rvd_delta_note . "${h1:0:12}" 2 "$h1" | grep -cE -- ' c2$')" 1
eq delta-note-fail  "$(rvd_delta_note . "${h1:0:12}" 2 refs/heads/no-such-branch | grep -c 'commit 一覧を取得できない')" 1
eq delta-note-scope "$(rvd_delta_note . "${h1:0:12}" 2 | grep -c '差分の外の既存のコードは掘り返さない')" 1
eq unresolved-noscope "$(rvd_unresolved_note "$(rvd_prev_record logs rev-foo 3)" 2 | grep -c '差分の外の既存のコードは掘り返さない')" 0
if rvd_save_state logs invalid 1 "$h1" 'VERDICT: NONE' FIX invalid; then eq state-none accepted rejected; else eq state-none rejected rejected; fi
# rvd_previous_followups: 戻り値を変えず、export しない大域変数 RVD_PREVIOUS_FAIL に read / write を残す（Issue #103）
print -r -- $'- [P2] 前回の軽微な指摘\nVERDICT: NEEDS_FIX' > logs/pf-ok.log
rvd_save_state logs pf-ok 2 "$h1" 'VERDICT: NEEDS_FIX' FIX pf-ok-r2 ctx clean:a "$h1" logs/pf-ok.log
pf_rc=0; export RVD_PREVIOUS_FAIL=stale; rvd_previous_followups "$(rvd_state_file logs pf-ok)" logs/pf-ok.followups.md 3 "${h1:0:12}" pf-ok-r3 1 || pf_rc=$?
eq prev-fail-ok   "$pf_rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}" "0::scalar"
mkdir -p logs/pf-wfail.followups.md
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-ok)" logs/pf-wfail.followups.md 3 "${h1:0:12}" pf-ok-r3 1 2>/dev/null || pf_rc=$?
eq prev-fail-write "$pf_rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}" "2:write:scalar"
# 空 report の state 記録は改行 1 バイトで重大度 0 件となり対象外（1）になる（読み取り失敗ではない）
rvd_save_state logs pf-empty 1 "$h1" 'VERDICT: NEEDS_FIX' FIX pf-empty-r1 ctx clean:a "$h1" ""
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-empty)" logs/pf-wfail.followups.md 2 "${h1:0:12}" pf-empty-r2 0 || pf_rc=$?
eq prev-empty-skip "$pf_rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}" "1::scalar"
# blocking_previous の読み取りが非 0 で失敗しても 1 でない限り先へ進む（他ランチャの従来の動きを変えない）
pf_blk_err="$(rvd_record_get() { [[ "$2" == blocking_previous ]] && return 1; print -r -- $'- [P2] 軽微\nVERDICT: NEEDS_FIX'; }; rc=0; rvd_previous_followups dummy logs/pf-unused.md 3 "${h1:0:12}" pf-r3 0 || rc=$?; print -r -- "$rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}")"
eq prev-blocking-err "$pf_blk_err" "0::scalar"
pf_blk_one="$(rvd_record_get() { [[ "$2" == blocking_previous ]] && { print -- 1; return 0; }; print -r -- $'- [P2] 軽微\nVERDICT: NEEDS_FIX'; }; rc=0; rvd_previous_followups dummy logs/pf-unused.md 3 "${h1:0:12}" pf-r3 0 || rc=$?; print -r -- "$rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}")"
eq prev-blocking-one "$pf_blk_one" "1::scalar"
# 実際の読み取り失敗経路（旧証跡の .log 欠落・壊れた UTF-8 の .review-state・一時ファイル作成失敗）はいずれも 2:read:scalar
print -r -- "- VERDICT: NEEDS_FIX\n- 実行: x / EXIT:0\n- HEAD: ${h1:0:12} → ${h1:0:12}" > logs/pf-nolog-r1.evidence.md
pf_rc=0; rvd_previous_followups logs/pf-nolog-r1.evidence.md logs/pf-unused.md 2 "${h1:0:12}" pf-nolog-r2 0 || pf_rc=$?
eq prev-fail-read-nolog "$pf_rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}" "2:read:scalar"
printf '\xff\xfe' > logs/.pf-badutf8.review-state
pf_rc=0; rvd_previous_followups logs/.pf-badutf8.review-state logs/pf-unused.md 2 "${h1:0:12}" pf-badutf8-r2 0 2>/dev/null || pf_rc=$?
eq prev-fail-read-utf8 "$pf_rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}" "2:read:scalar"
rm -f logs/.pf-badutf8.review-state
pf_mktemp="$(LANES_SCRATCH="$root/no-such-scratch"; rc=0; rvd_previous_followups "$(rvd_state_file logs pf-ok)" logs/pf-unused.md 3 "${h1:0:12}" pf-mk-r3 0 2>/dev/null || rc=$?; print -r -- "$rc:${RVD_PREVIOUS_FAIL:-}:${parameters[RVD_PREVIOUS_FAIL]-}")"
eq prev-fail-read-mktemp "$pf_mktemp" "2:read:scalar"
# Issue #116: RVD_PREVIOUS_BLOCK（blocking / unmarked / no-minor・非 export・毎回リセット）、p0p1 と 1 の区別、理由語と引き継ぎ指示
print -r -- $'- [P1] 前回の重い指摘\n  重い詳細\n- [P2] 前回の軽い指摘\n  軽い詳細\nVERDICT: NEEDS_FIX' > logs/pf-p1p2.log
rvd_save_state logs pf-p1p2 2 "$h1" 'VERDICT: NEEDS_FIX' FIX pf-p1p2-r2 ctx clean:a "$h1" logs/pf-p1p2.log "" p0p1
pf_rc=0; export RVD_PREVIOUS_BLOCK=stale; rvd_previous_followups "$(rvd_state_file logs pf-p1p2)" logs/pf-p1p2.followups.md 3 "${h1:0:12}" pf-p1p2-r3 1 0 || pf_rc=$?
eq prev-block-nodcl "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "1:blocking:scalar"
pf_rc=0; export RVD_PREVIOUS_BLOCK=stale; rvd_previous_followups "$(rvd_state_file logs pf-p1p2)" logs/pf-p1p2.followups.md 3 "${h1:0:12}" pf-p1p2-r3 1 1 || pf_rc=$?
eq prev-block-dcl-ok "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "0::scalar"
eq prev-block-dcl-p2 "$(grep -c '前回の軽い指摘' logs/pf-p1p2.followups.md)" 1
eq prev-block-dcl-nop1 "$(grep -c '前回の重い指摘' logs/pf-p1p2.followups.md)" 0
rvd_save_state logs pf-legacy1 2 "$h1" 'VERDICT: NEEDS_FIX' FIX pf-legacy1-r2 ctx clean:a "$h1" logs/pf-p1p2.log "" 1
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-legacy1)" logs/pf-legacy1.followups.md 3 "${h1:0:12}" pf-legacy1-r3 1 1 || pf_rc=$?
eq prev-block-legacy1 "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "1:unmarked:scalar"
print -r -- $'重大度タグのない指摘のみ\nVERDICT: NEEDS_FIX' > logs/pf-unmarked.log
rvd_save_state logs pf-unmarked 2 "$h1" 'VERDICT: NEEDS_FIX' FIX pf-unmarked-r2 ctx clean:a "$h1" logs/pf-unmarked.log "" 0
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-unmarked)" logs/pf-unmarked.followups.md 3 "${h1:0:12}" pf-unmarked-r3 1 1 || pf_rc=$?
eq prev-block-unmarked "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "1:unmarked:scalar"
print -r -- $'- [P1] 重い指摘のみ\nVERDICT: NEEDS_FIX' > logs/pf-p1only.log
rvd_save_state logs pf-p1only 2 "$h1" 'VERDICT: NEEDS_FIX' FIX pf-p1only-r2 ctx clean:a "$h1" logs/pf-p1only.log "" p0p1
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-p1only)" logs/pf-p1only.followups.md 3 "${h1:0:12}" pf-p1only-r3 1 1 || pf_rc=$?
eq prev-block-nominor "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "1:no-minor:scalar"
# 後回し保存を行わない回（write=0）でも宣言があれば P1 のみで no-minor を返し、P1+P2 では p0p1 を解除しないよう blocking を返す
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-p1only)" logs/pf-p1only-nw.followups.md 3 "${h1:0:12}" pf-p1only-r3 0 1 || pf_rc=$?
eq prev-block-nominor-nowrite "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "1:no-minor:scalar"
eq prev-reason-nomin-nowrite  "$(rvd_previous_reason 3 0 "$RVD_PREVIOUS_BLOCK")" not-resolved
pf_rc=0; rvd_previous_followups "$(rvd_state_file logs pf-p1p2)" logs/pf-p1p2-nw.followups.md 3 "${h1:0:12}" pf-p1p2-r3 0 1 || pf_rc=$?
eq prev-block-p1p2-nowrite    "$pf_rc:${RVD_PREVIOUS_BLOCK:-}:${parameters[RVD_PREVIOUS_BLOCK]-}" "1:blocking:scalar"
eq prev-reason-r2     "$(rvd_previous_reason 2 0 blocking)" not-resolved
eq prev-reason-nomin  "$(rvd_previous_reason 3 1 no-minor)" not-resolved
eq prev-reason-dirty  "$(rvd_previous_reason 3 0 blocking)" current-not-clean
eq prev-reason-blk    "$(rvd_previous_reason 3 1 blocking)" previous-blocking
eq prev-reason-unmk   "$(rvd_previous_reason 3 1 unmarked)" previous-unmarked
eq unresolved-r2-noblocking "$(rvd_unresolved_note "$(rvd_state_file logs pf-p1p2)" 2 | grep -c 'RESOLVED_PREVIOUS_BLOCKING: YES')" 0
eq unresolved-r3-blocking   "$(rvd_unresolved_note "$(rvd_state_file logs pf-p1p2)" 3 | grep -Fc '行頭からそのまま、独立した 1 行に RESOLVED_PREVIOUS_BLOCKING: YES とだけ書く')" 1
eq unresolved-standalone-no-example-r2 "$(rvd_unresolved_note "$(rvd_state_file logs pf-p1p2)" 2 | grep -Fc '例や説明の中で宣言の名前を書かない')" 1
eq unresolved-standalone-no-example-r3 "$(rvd_unresolved_note "$(rvd_state_file logs pf-p1p2)" 3 | grep -Fc '例や説明の中で宣言の名前を書かない')" 2
# 41 件以上の commit（パイプの緩衝を超える量・merge 混在）でも SIGPIPE（141）で止まらず、非 merge の最新 40 件だけを出す
"$LANES_PY" -I - "$h1" <<'PY_MANY' | git fast-import --quiet
import sys
base = sys.argv[1]
pad = 'x' * 80
sys.stdout.write(f'reset refs/heads/many\nfrom {base}\n')
for i in range(1, 2501):
    msg = f'many-{i} {pad}\n'.encode()
    sys.stdout.write(f'commit refs/heads/many\ncommitter you <you@example.com> {1700000000 + i} +0000\ndata {len(msg)}\n')
    sys.stdout.flush(); sys.stdout.buffer.write(msg)
    if i == 1: sys.stdout.write(f'from {base}\n')
    sys.stdout.write('\n')
    if i == 2480:
        mmsg = b'merge-in-many\n'
        sys.stdout.write(f'commit refs/heads/many\ncommitter you <you@example.com> {1700009999} +0000\ndata {len(mmsg)}\n')
        sys.stdout.flush(); sys.stdout.buffer.write(mmsg)
        sys.stdout.write(f'merge {base}\n\n')
PY_MANY
prev_branch="$(git symbolic-ref --short HEAD)"
git checkout -q many
many_rc=0
many_out="$(zsh -fc 'set -euo pipefail; source "$1"; rvd_delta_note "$2" "$3" 2 "$3"' _ "$LANES_DIR/review-dedup.zsh" . "$h1")" || many_rc=$?
git checkout -q "$prev_branch"
eq delta-note-many-rc    "$many_rc" 0
eq delta-note-many-count "$(print -r -- "$many_out" | grep -cE -- '^- [0-9a-f]+ many-[0-9]+ ')" 40
eq delta-note-many-first "$(print -r -- "$many_out" | grep -cE -- '^- [0-9a-f]+ many-2500 ')" 1
eq delta-note-many-last  "$(print -r -- "$many_out" | grep -cE -- '^- [0-9a-f]+ many-2461 ')" 1
eq delta-note-many-cut   "$(print -r -- "$many_out" | grep -cE -- 'many-2460 |merge-in-many')" 0
print -- "---- 単体 $pass passed, $fail failed"
(( fail == 0 ))

# 実ランチャは使い捨てコピーから模擬 CLI だけを呼ぶ。監視も外部コマンドを置換する。
python3 - "$LANES_DIR" "$root" <<'PY_INTEGRATION'
import contextlib, importlib.util, io, json, os, pathlib, runpy, shutil, subprocess, sys, types
from unittest import mock
src, root = map(pathlib.Path, sys.argv[1:])
lanes = root / 'lanes'
lanes.mkdir()
for name in ['_common.sh', '_strip-env.zsh', 'chk-run.sh', 'codex-review-output.py', 'lanes-roles.sh', 'review-dedup.zsh', 'run-codex-review.sh', 'run-claude-review.sh', 'lanes-monitor.sh']:
    shutil.copy(src / name, lanes / name)
shutil.copytree(src / 'templates', lanes / 'templates')
cli = root / 'mock-cli'
cli.write_text(r'''#!/usr/bin/env python3
import json, os, pathlib, subprocess, sys
args = sys.argv[1:]
if args[:2] == ['login', 'status']:
    if os.environ.get('RVD_PREP_MUTATION') == 'prompt': pathlib.Path(os.environ['RVD_PROMPT']).write_text('準備中に変更')
    if os.environ.get('RVD_PREP_MUTATION') == 'source': pathlib.Path(os.environ['RVD_WT'], 'a.txt').write_text('準備中に変更')
    print('Logged in using ChatGPT'); sys.exit()
if args[:2] == ['auth', 'status']:
    print(json.dumps({'loggedIn': True, 'authMethod': 'claude.ai'})); sys.exit()
pathlib.Path(os.environ['RVD_CAPTURE']).write_text(json.dumps(args))
mutation = os.environ.get('RVD_MUTATION', '')
if mutation in ('overwrite', 'commit'):
    pathlib.Path('a.txt').write_text('レビュー中の上書き')
if mutation == 'commit':
    subprocess.run(['git', 'add', 'a.txt'], check=True)
    subprocess.run(['git', 'commit', '-qm', 'test: 模擬変更'], check=True)
if mutation == 'empty-commit': subprocess.run(['git', 'commit', '--allow-empty', '-qm', 'test: 履歴だけ変更'], check=True)
if mutation == 'untracked': pathlib.Path('new.txt').write_text('追加')
if mutation == 'prompt': pathlib.Path(os.environ['RVD_PROMPT']).write_text('レビュー中に指示変更')
if mutation == 'submodule': pathlib.Path('module/new.txt').write_text('既存未追跡の上書き')
if mutation == 'chmod': pathlib.Path('a.txt').chmod(0o755)
if mutation == 'stage': subprocess.run(['git', 'add', 'a.txt'], check=True)
if mutation == 'delete': pathlib.Path('a.txt').unlink()
if mutation == 'git-config': subprocess.run(['git', '-C', '.', 'config', 'core.hooksPath', 'x'], check=True)
if mutation == 'git-tag': subprocess.run(['git', '-C', '.', 'tag', 't'], check=True)
if mutation == 'git-hook':
    hook = pathlib.Path(subprocess.check_output(['git', 'rev-parse', '--git-common-dir'], text=True).strip()) / 'hooks' / 'post-checkout'
    hook.parent.mkdir(parents=True, exist_ok=True); hook.write_text('#!/bin/sh\n')
if mutation == 'git-branch': subprocess.run(['git', '-C', '.', 'branch', 'side'], check=True)
if mutation == 'symlink':
    pathlib.Path('a.txt').unlink(); pathlib.Path('a.txt').symlink_to('missing')
if mutation == 'ignored': pathlib.Path('.env.local').write_text('書き換え')
if mutation == 'ignored-new': pathlib.Path('local-data/new.txt').write_text('追加')
if mutation == 'forge-state': pathlib.Path('logs/.review.review-state').write_text('{"last_round": "0", "last_head": "forged", "last_verdict": "VERDICT: CLEAN"}\n')
if mutation == 'forge-other-state': pathlib.Path('logs/.other.review-state').write_text('{"last_round": "1", "last_head": "forged", "last_verdict": "VERDICT: CLEAN"}\n')
if mutation == 'forge-hard':
    pathlib.Path('logs/.review.review-state').write_text('{"last_round": "1", "last_head": "forged", "last_verdict": "VERDICT: CLEAN"}\n')
    z = pathlib.Path('logs/.zzz.review-state'); z.write_text('読めない'); z.chmod(0)
    pathlib.Path('logs/.aaa.review-state/sub').mkdir(parents=True)
if mutation == 'del-marker':
    import glob
    for f in ['logs/.review-reuse-blocked'] + glob.glob(os.path.join(os.environ['XDG_STATE_HOME'], 'lanewright', 'reuse-blocked', '*')):
        try: os.unlink(f)
        except FileNotFoundError: pass
if mutation == 'lock-logs':
    seed = pathlib.Path('logs/.seed.review-state')
    forged = seed.read_text() if seed.is_file() else '{"last_round": "1", "last_head": "forged", "last_verdict": "VERDICT: CLEAN"}\n'
    pathlib.Path('logs/.review.review-state').write_text(forged)
    pathlib.Path('logs').chmod(0o500)
if mutation == 'undeletable':
    sub = pathlib.Path('logs/.aaa.review-state/sub'); sub.mkdir(parents=True); (sub / 'x').write_text('x'); sub.chmod(0o500)
if mutation == 'generated':
    for name in ('node_modules/pkg/index.js', 'apps/web/node_modules/x.js', 'apps/web/dist/out.js', 'src/__pycache__/m.pyc', 'logs/extra.log'):
        pathlib.Path(name).parent.mkdir(parents=True, exist_ok=True); pathlib.Path(name).write_text('生成')
body = os.environ.get('RVD_BODY', '問題なし\nVERDICT: CLEAN')
if args[:2] == ['exec', 'review']:
    print(json.dumps({'type': 'turn.started'}))
    print(json.dumps({'type': 'item.completed', 'item': {'type': 'agent_message', 'text': body}}))
    if os.environ.get('RVD_EVENTS') != 'truncated': print(json.dumps({'type': 'turn.completed', 'usage': {}}))
else: print(json.dumps({'type': 'result', 'result': body, 'is_error': False}))
sys.exit(int(os.environ.get('RVD_RC', '0')))
''')
cli.chmod(0o755)
# 実設定や認証情報を読まず、模擬値で構成する。
(lanes / 'lanes.env').write_text(f'''# Codex レビューを使う構成に固定する（呼び出し元の LANES_TOOLS に左右されない）
LANES_TOOLS='claude codex'
CODEX_BIN='{cli}'
CLAUDE_BIN='{cli}'
CODEX_MODEL=test
CODEX_EFFORT=test
CLAUDE_MODEL=test
CLAUDE_EFFORT=test
CLAUDE_REVIEW_TOOLS=Read
CLAUDE_REVIEW_DENY=Edit
LANES_PROMPT_MAX_BYTES=100000
LANES_SCRATCH_ROOT='{root}/scratch'
LANES_NOTIFY=0
''')
with (lanes / '_common.sh').open('a') as f:
    f.write('\nlanes_codex_no_mcp_args() { [[ $# == 1 && -d "$1" ]] || lanes_die "検証対象 worktree が必要"; typeset -ga LANES_CODEX_NO_MCP_ARGS=(-c "mcp_servers.test.enabled=false"); }\n')
passed = 0
def check(name, condition):
    global passed
    if not condition: raise AssertionError(name)
    passed += 1
    print('ok   ' + name)
def git(wt, *args):
    return subprocess.check_output(['git', '-C', str(wt), *args], stderr=subprocess.DEVNULL, text=True).strip()
def repo(name):
    wt = root / name; wt.mkdir()
    git(wt, 'init', '-q', '-b', 'main')
    assert os.path.realpath(subprocess.check_output(['git', '-C', str(wt), 'rev-parse', '--show-toplevel'], text=True).strip()) == os.path.realpath(str(wt)), '一時リポの外の git に届いている: ' + str(wt)   # 本物のリポを書き換えない
    git(wt, 'config', 'user.name', 'you'); git(wt, 'config', 'user.email', 'you@example.com')
    (wt / 'a.txt').write_text('初期')
    (wt / '.gitignore').write_text('logs/\n')
    git(wt, 'add', '.'); git(wt, 'commit', '-qm', 'test: 初期')
    base = git(wt, 'rev-parse', 'HEAD'); git(wt, 'update-ref', 'refs/remotes/origin/develop', base)
    return wt, base
prompt = root / 'case.md'; prompt.write_text('案件固有の検証指示')
def launch_env(wt, body, mutation, prep, rc, extra_env):
    env = dict(os.environ, RVD_CAPTURE=str(root / 'capture.json'), RVD_BODY=body, RVD_MUTATION=mutation, RVD_RC=str(rc), RVD_PREP_MUTATION=prep, RVD_PROMPT=str(prompt), RVD_WT=str(wt))
    # 確認済みの記録（chk-run.sh）は一時領域のものだけを見る（本物の記録を読まない）
    env.pop('LANES_CHECK_CMD', None); env['CHK_CACHE'] = str(root / 'chk-cache' / 'passed.tsv')
    # 「使い回し禁止」の外の印は一時領域に置く（本物の ~/.local/state を触らない）
    env['XDG_STATE_HOME'] = str(root / 'state'); env.update(extra_env or {})
    return env
# 親の最終確認（chk-run.sh）。レビューと同じ環境で回す（入力の指紋に環境変数が入る）
def chk(wt, *, body='問題なし\nVERDICT: CLEAN', mutation='', prep='', rc=0, extra_env=None):
    r = subprocess.run(['bash', str(lanes / 'chk-run.sh'), str(wt), '49998', str(root / 'chk-out')],
                       env=launch_env(wt, body, mutation, prep, rc, extra_env), capture_output=True, text=True, timeout=60)
    assert r.returncode == 0 and 'recorded=' in r.stdout, f'chk-run.sh が記録しない: {r.stdout} {r.stderr}'
def launch(wt, label, *, claude=False, body='問題なし\nVERDICT: CLEAN', mutation='', prep='', rc=0, args=(), extra_env=None):
    capture = root / 'capture.json'; capture.unlink(missing_ok=True)
    env = launch_env(wt, body, mutation, prep, rc, extra_env)
    result = subprocess.run(['zsh', '-f', str(lanes / ('run-claude-review.sh' if claude else 'run-codex-review.sh')), str(wt), str(prompt), label, *args], env=env, capture_output=True, text=True, timeout=30)
    if result.returncode not in (0, 2, 3, 4, 7):
        raise AssertionError(f'{label}: exit={result.returncode} {result.stdout} {result.stderr}')
    argv = json.loads(capture.read_text()) if capture.exists() else None
    done = (wt / 'logs' / (label + '.done')).read_text()
    return result, argv, done
wt, base = repo('delivery')
r, argv, done = launch(wt, 'review-r1')
check('full-成功', r.returncode == 0 and 'VERDICT: CLEAN' in done)
dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
check('full-実入力の制約と案件指示', all(t in dev for t in ['コード編集・commit', '本番 DB には接続しない', 'typecheck / lint / unit test を全件', 'build はレビューでは回さない', 'build=SKIP', '案件固有の検証指示']))
check('full-build必須の要求を渡さない', 'build=PASS と記す' not in dev and '（typecheck / lint / unit / build）に未実施' not in dev)
check('MCP-共通配列引数', 'mcp_servers.test.enabled=false' in argv)
r, argv, done = launch(wt, 'review-r2')
check('同一条件-省略', argv is None and 'VERDICT: CLEAN' in done)
(wt / 'a.txt').write_text('未保存変更')
r, argv, done = launch(wt, 'review-r2')
check('未保存変更-省略禁止', argv is not None and r.returncode == 0)
(wt / 'new.txt').write_text('未追跡')
r, argv, done = launch(wt, 'review-r2')
check('未追跡-省略禁止', argv is not None)
r, argv, done = launch(wt, 'explicit-delta-r1', args=('--mode', 'delta', '--base', base))
dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
check('dirtyの明示delta-fullへ昇格', 'full レビュー' in dev and '未追跡ソースも対象' in dev)
wt, base = repo('conditions')
launch(wt, 'review-r1')
prompt.write_text('変更した案件指示')
r, argv, done = launch(wt, 'review-r2')
check('指示変更-省略禁止', argv is not None)
(lanes / 'templates' / 'codex-review-focus.md').write_text('変更した重点')
r, argv, done = launch(wt, 'review-r2')
check('テンプレ変更-省略禁止', argv is not None)
with (lanes / '_strip-env.zsh').open('a') as f:
    f.write('\n# strip-env変更検査\n')
r, argv, done = launch(wt, 'review-r2')
check('_strip-env.zsh変更-省略禁止', argv is not None)
git(wt, 'commit', '--allow-empty', '-qm', 'test: 比較起点変更')
new_base = git(wt, 'rev-parse', 'HEAD')
r, argv, done = launch(wt, 'review-r2', args=('--base', new_base))
check('起点変更-full', argv[argv.index('--base') + 1] == new_base)
r, argv, done = launch(wt, 'review-r2', args=('--base', base))
check('同一HEADで起点変更-省略禁止', argv is not None and argv[argv.index('--base') + 1] == base)
wt, base = repo('default-base-change')
git(wt, 'commit', '--allow-empty', '-qm', 'test: 変更を追加')
launch(wt, 'review-r1')
git(wt, 'update-ref', 'refs/remotes/origin/develop', git(wt, 'rev-parse', 'HEAD'))
r, argv, done = launch(wt, 'review-r2')
check('既定の起点更新-省略禁止', argv is not None)

wt, base = repo('unresolved')
(wt / 'first.txt').write_text('初回変更'); git(wt, 'add', 'first.txt'); git(wt, 'commit', '-qm', 'test: 初回変更')
r, argv, done = launch(wt, 'review-r1', body='- [P1] a.txt:1 未解決の認証不具合\nVERDICT: CLEAN')
check('P1-CLEAN矛盾-不合格', 'VERDICT: NEEDS_FIX' in done)
reviewed = git(wt, 'rev-parse', 'HEAD')
check('初回レビュー位置が統合先と別', reviewed != base)
(wt / 'b.txt').write_text('別の変更'); git(wt, 'add', 'b.txt'); git(wt, 'commit', '-qm', 'test: 別の変更')
r, argv, done = launch(wt, 'review-r2', args=('--mode', 'delta'))
dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
# 2 回目からは差分だけ: 前回 NEEDS_FIX の後も、前回レビューした HEAD からの delta で未解決指摘を引き継ぐ
check('未解決本文引継ぎ-delta', '未解決の認証不具合' in dev and '行頭からそのまま、独立した 1 行に RESOLVED_PREVIOUS_FINDINGS: YES とだけ書く' in dev and '例や説明の中で宣言の名前を書かない' in dev and argv[argv.index('--base') + 1] == reviewed and 'test: 別の変更' in dev and '差分の外の既存のコードは掘り返さない' in dev and 'モード: delta' in (wt / 'logs' / 'review-r2.evidence.md').read_text())
check('解消確認なし-CLEAN禁止', 'VERDICT: NEEDS_FIX' in done)
# 比較起点がより古いコミットへ変わったら、HEAD が進んでいても未確認の範囲を落とさないよう full に戻す
wt2, older_base = repo('unresolved-base-change')
(wt2 / 'pre.txt').write_text('前の変更'); git(wt2, 'add', 'pre.txt'); git(wt2, 'commit', '-qm', 'test: 前の変更')
middle_base = git(wt2, 'rev-parse', 'HEAD')
(wt2 / 'first.txt').write_text('初回変更'); git(wt2, 'add', 'first.txt'); git(wt2, 'commit', '-qm', 'test: 初回変更')
launch(wt2, 'review-r1', args=('--base', middle_base), body='- [P1] a.txt:1 未解決の認証不具合\nVERDICT: CLEAN')
(wt2 / 'b.txt').write_text('修正'); git(wt2, 'add', 'b.txt'); git(wt2, 'commit', '-qm', 'test: 修正')
r2, argv2, done2 = launch(wt2, 'review-r2', args=('--base', older_base), body='- [P1] 未解決の認証不具合\nVERDICT: NEEDS_FIX')
check('起点変更時はNEEDS_FIX後もfull', argv2[argv2.index('--base') + 1] == older_base and 'モード: full' in (wt2 / 'logs' / 'review-r2.evidence.md').read_text() and 'VERDICT: NEEDS_FIX' in done2)
(wt / 'c.txt').write_text('さらに直す'); git(wt, 'add', 'c.txt'); git(wt, 'commit', '-qm', 'test: さらに直す')
r, argv, done = launch(wt, 'review-r3', args=('--mode', 'full'))
dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
check('未解決本文引継ぎ-明示fullは全体', '未解決の認証不具合' in dev and argv[argv.index('--base') + 1] == base and '差分の外の既存のコードは掘り返さない' not in dev and 'VERDICT: NEEDS_FIX' in done)
# コード例・引用行・表行・同じ行の箇条書き・行内コード・太字の中の書式例、および独立した NO との併記では未解決指摘を解除しない。
for index, body in enumerate((
    '解消宣言の書式:\n```\nRESOLVED_PREVIOUS_FINDINGS: YES\n```\nVERDICT: CLEAN',
    '> RESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN',
    '| RESOLVED_PREVIOUS_FINDINGS: YES |\nVERDICT: CLEAN',
    '- RESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN',
    '`RESOLVED_PREVIOUS_FINDINGS: YES`\nVERDICT: CLEAN',
    '**RESOLVED_PREVIOUS_FINDINGS: YES**\nVERDICT: CLEAN',
    'RESOLVED_PREVIOUS_FINDINGS: YES\nRESOLVED_PREVIOUS_FINDINGS: NO\nVERDICT: CLEAN',
    'RESOLVED_PREVIOUS_FINDINGS: YES\n> 引用例\nRESOLVED_PREVIOUS_FINDINGS: NO\nVERDICT: CLEAN',
)):
    r, argv, done = launch(wt, 'review-r3', body=body)
    dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
    check(f'書式例の解消宣言で解除しない-{index}', r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and '未解決の認証不具合' in dev)
# 明示の VERDICT 行を出さない Codex 応答（No issues found.）でも、独立行の宣言があれば解消扱いになり、説明文中で名前に触れただけでは拒否しない。
wt_cdx_nov, _ = repo('codex-no-explicit-verdict')
launch(wt_cdx_nov, 'review-r1', body='- [P1] a.txt:1 未解決の認証不具合\nVERDICT: NEEDS_FIX')
(wt_cdx_nov / 'a.txt').write_text('修正済み'); git(wt_cdx_nov, 'commit', '-qam', 'test: 修正済み')
r_nov, _, done_nov = launch(wt_cdx_nov, 'review-r2',
                            body='a.txt:1 の指摘は解消し RESOLVED_PREVIOUS_FINDINGS の条件を満たす\nRESOLVED_PREVIOUS_FINDINGS: YES\nNo issues found.')
check('Codex明示VERDICT無し応答-独立行宣言で合格', r_nov.returncode == 0 and 'VERDICT: CLEAN' in done_nov and 'previous=' not in done_nov)
r, argv, done = launch(wt, 'review-r3', body='a.txt:1 の全指摘について解消根拠を確認（RESOLVED_PREVIOUS_FINDINGS の条件充足）\nRESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN')
dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
check('未解決本文-次回も保持', '未解決の認証不具合' in dev)
check('全件解消確認-合格', 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'review-r3', body='- [P1] 再実行でも残る指摘\nVERDICT: NEEDS_FIX', args=('--force',))
r, argv, done = launch(wt, 'review-r3')
check('同じround-未解決を隠さない', argv is not None and 'VERDICT: NEEDS_FIX' in done)
r, argv, done = launch(wt, 'review-r3', body='- [P1] 未解決指摘\nVERDICT: NEEDS_FIX')
check('未解決P1-STOP判定維持', 'gate=STOP_P0P1' in done)

wt, base = repo('failure')
launch(wt, 'review-r1')
r, argv, done = launch(wt, 'review-r2', rc=7, args=('--force',))
check('失敗の終了記録', r.returncode == 7 and 'EXIT:7' in done)
r, argv, done = launch(wt, 'review-r2')
check('失敗回を混ぜない再利用', argv is None and 'VERDICT: CLEAN' in done and 'VERDICT: NONE' not in done)
r, argv, done = launch(wt, 'review-r3')
check('失敗後のr3-NONE禁止', r.returncode == 0 and 'VERDICT: CLEAN' in done and 'VERDICT: NONE' not in done)
r, argv, done = launch(wt, 'empty-r1', body='')
check('NONE-正常終了禁止', r.returncode == 3 and 'EXIT:3' in done)
r, argv, done = launch(wt, 'p3-r3', body='- [P3] 文言の残件')
check('判定なしP3のみ-後回し票を作らない', r.returncode == 3 and 'VERDICT: NONE' in done and not (wt / 'logs' / 'p3.followups.md').exists())
r, argv, done = launch(wt, 'p3-clean-r3', body='変更に問題は見つからなかった\n- [P3] 文言の残件')
check('P3のみ-後回し票保存', '文言の残件' in (wt / 'logs' / 'p3-clean.followups.md').read_text())
checks_line = 'CHECKS: typecheck=PASS lint=PASS unit=PASS build=PASS'
skip_line = 'CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP'
# 前回から残る軽微な指摘は、本文から省かれていても（今回が CLEAN か印付きの P2/P3 なら）後回し票へ移してから通す。
for level in ('P2', 'P3'):
    for repeated in (False, True):
        previous_wt, _ = repo(f'previous-{level}-{repeated}')
        previous = f'[{level}] 前回から残る指摘\n  再現条件を保持する'
        launch(previous_wt, 'review-r2', body=previous+'\n'+skip_line+'\nVERDICT: NEEDS_FIX')
        body = (previous+'\n' if repeated is True else '')+skip_line+'\nVERDICT: CLEAN'
        r, argv, done = launch(previous_wt, 'review-r3', body=body)
        followup = previous_wt/'logs/review.followups.md'
        saved = followup.read_text() if followup.exists() else ''
        state = json.loads((previous_wt/'logs/.review.review-state').read_text())
        check(f'前回の{level}を後回し票で通過-{repeated}', r.returncode == 0 and 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done)
        check(f'前回の{level}本文を保存-{repeated}', '前回から残る指摘' in saved and '再現条件を保持する' in saved and state['last_gate'] == 'MERGE_WITH_FOLLOWUP')
        dev = json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
        check(f'前回の{level}の引継ぎ指示-{repeated}', '前回から残る指摘' in dev and '後回し票' in dev)
        r, argv, done = launch(previous_wt, 'review-r4')
        check(f'後回し票へ保存後の再利用-{level}-{repeated}', argv is None and 'VERDICT: CLEAN' in done)
    # 今回の判定が明示の NEEDS_FIX なのに重大度の印が付いた指摘が 0 件のときは、後回しへ引き上げず FIX で止める（Issue #66）
    previous_wt, _ = repo(f'previous-{level}-omitted-needs-fix')
    launch(previous_wt, 'review-r2', body=f'[{level}] 前回から残る指摘\n  再現条件を保持する\n'+skip_line+'\nVERDICT: NEEDS_FIX')
    r, argv, done = launch(previous_wt, 'review-r3', body=skip_line+'\nVERDICT: NEEDS_FIX')
    state = json.loads((previous_wt/'logs/.review.review-state').read_text())
    check(f'前回の{level}があっても今回NEEDS_FIXで印付き0件なら止める',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done
          and not (previous_wt/'logs/review.followups.md').exists() and state['last_gate'] == 'FIX')
# Issue #66: 前回が P2/P3 のみ・round 3・必須検証成功でも、今回の本文に印の無い指摘があり VERDICT: NEEDS_FIX（印付き 0 件）なら
# 後回し票へ引き上げず GATE: FIX で止める（Codex・Claude とも）。対照として今回の本文に印付きの [P3] が 1 件あれば後回しで通す。
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    u_wt, _ = repo(f'untagged-current-{kind}')
    (u_wt / 'a.txt').write_text('r2変更'); git(u_wt, 'commit', '-qam', 'test: r2変更')
    launch(u_wt, 'review-r2', claude=claude, body='- [P2] 前回の軽微な指摘\n'+skip_line+'\nVERDICT: NEEDS_FIX')
    (u_wt / 'a.txt').write_text('r3変更'); git(u_wt, 'commit', '-qam', 'test: r3変更')
    r, argv, done = launch(u_wt, 'review-r3', claude=claude,
                           body='- 入力値の境界検査が抜けている\n'+skip_line+'\nVERDICT: NEEDS_FIX')
    ev = (u_wt / 'logs' / 'review-r3.evidence.md').read_text()
    st = json.loads((u_wt / 'logs' / '.review.review-state').read_text())
    check(f'今回の印無し指摘+NEEDS_FIXは後回しにせずGATE:FIXで止める-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done and 'GATE: FIX' in ev
          and not (u_wt / 'logs' / 'review.followups.md').exists() and st['last_gate'] == 'FIX')
    c_wt, _ = repo(f'tagged-p3-current-{kind}')
    (c_wt / 'a.txt').write_text('r2変更'); git(c_wt, 'commit', '-qam', 'test: r2変更')
    launch(c_wt, 'review-r2', claude=claude, body='- [P2] 前回の軽微な指摘\n'+skip_line+'\nVERDICT: NEEDS_FIX')
    (c_wt / 'a.txt').write_text('r3変更'); git(c_wt, 'commit', '-qam', 'test: r3変更')
    r, argv, done = launch(c_wt, 'review-r3', claude=claude,
                           body='- [P3] 今回の軽微な指摘\n'+skip_line+'\nVERDICT: NEEDS_FIX')
    saved_c = (c_wt / 'logs' / 'review.followups.md').read_text()
    check(f'対照-今回の印付きP3+NEEDS_FIXは後回し票へ保存してCLEAN-{kind}',
          r.returncode == 0 and 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done
          and '今回の軽微な指摘' in saved_c and '前回の軽微な指摘' in saved_c)
for prior in ('P0', 'P1', 'unknown'):
    previous_wt, _ = repo('previous-blocker-'+prior)
    previous = ('必須検証が未実施' if prior == 'unknown' else f'[{prior}] 前回の重大な指摘\n[P2] 前回の軽微な指摘')
    launch(previous_wt, 'review-r2', body=previous+'\nVERDICT: NEEDS_FIX')
    r, argv, done = launch(previous_wt, 'review-r3', body='[P2] 今回の軽微な指摘\n'+skip_line+'\nVERDICT: CLEAN')
    check('重大度不明／重大な前回指摘を無宣言で解除しない-'+prior, 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done)
    r, argv, done = launch(previous_wt, 'review-r4', body='[P3] 今回の別の指摘\n'+skip_line+'\nVERDICT: CLEAN')
    check('未解消の前回指摘を次回も保持-'+prior, 'VERDICT: NEEDS_FIX' in done)
for label, body, round_arg in (
    ('early', skip_line+'\nVERDICT: CLEAN', '2'),
    ('unchecked', 'VERDICT: CLEAN', '3'),
    ('incomplete', '[P2] 軽微\nレビューを完了できませんでした\nVERDICT: CLEAN', '3'),
    ('high', '[P1] 今回の重大な指摘\n'+skip_line+'\nVERDICT: CLEAN', '3'),
    ('failure', skip_line+'\nVERDICT: CLEAN', '3'),
    ('writefail', skip_line+'\nVERDICT: CLEAN', '3'),
):
    previous_wt, _ = repo('previous-guard-'+label)
    launch(previous_wt, 'review-r2', body='[P2] 前回の軽微な指摘\nVERDICT: NEEDS_FIX')
    if label == 'writefail': (previous_wt/'logs/review.followups.md').mkdir()
    r, argv, done = launch(previous_wt, 'review-r'+round_arg, body=body, rc=7 if label == 'failure' else 0)
    check('前回の軽微な指摘も安全条件を必須にする-'+label, 'VERDICT: CLEAN' not in done)
    if label == 'writefail': check('前回の後回し票保存失敗は異常終了', r.returncode == 3 and 'VERDICT: NONE' in done and 'gate=FIX' in done)

r, argv, done = launch(wt, 'p2-r3', body='- [P2] 条件付きの残件\n'+checks_line+'\nVERDICT: NEEDS_FIX')
check('P2-後回し票保存と合格', '条件付きの残件' in (wt / 'logs' / 'p2.followups.md').read_text() and 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'p2-explanation-r3', body='[P2] ビルド失敗時の処理を修正\nE2E 検証は省略（一時環境なし）\n'+checks_line+'\nVERDICT: NEEDS_FIX')
check('必須検証成功と説明中の失敗・任意検証の省略を区別', 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'notest-r3', body='検証未実施\nVERDICT: NEEDS_FIX')
check('指摘なしの検証不足-不合格', 'VERDICT: NEEDS_FIX' in done)
# 軽微な指摘と未実施が同居しても、round による昇格を許可しない。
for index, report in enumerate((
    '型検査・lint・unit・build が未実施',
    'typecheck / lint / unit test / build: not run',
    'Could not run typecheck',
    '単体テストを実行していない',
    'ビルドに失敗',
    '検証未完了\n'+checks_line,
    'CHECKS: typecheck=PASS lint=SKIP unit=PASS build=PASS',
    '| unit | FAIL |\n'+checks_line,
    'ビルド: 失敗\n'+skip_line,
    'typecheck / build: 未実施\n'+skip_line,
    'CHECKS: typecheck=PASS lint=PASS unit=PASS build=FAIL',
    'lint: BLOCKED\n'+checks_line,
    '```\n'+checks_line+'\n```',
    '> '+checks_line,
    '成功したかどうかの記載なし',
)):
    for level in ('P2', 'P3'):
        label=f'check{index}-{level}-r3'
        r, argv, done = launch(wt, label, body=f'[{level}] 残件\n{report}\nVERDICT: NEEDS_FIX')
        check('必須検証不足の昇格禁止-'+label, r.returncode==0 and 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done)
for index, report in enumerate(('', '| build | 未実施（最終検証で担保） |', '| lint | 未実施（環境なし） |\n'+skip_line)):
    r, argv, done = launch(wt, f'p3-explicit-incomplete{index}-r3', body='[P3] 文言\n'+report+'\nVERDICT: CLEAN')
    check('P3の明示CLEANでも成功確認必須-'+str(index), 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done)
# build はレビューで回さない。build だけの未実施を正直に書いた報告は、round 3 以降の昇格を妨げない。
for index, report in enumerate((
    skip_line,
    'build: 未実施（最終検証で担保）\n'+skip_line,
    '| build | 未実施（最終検証で担保） |\n'+skip_line,
    '- build: 未実施（実施条件に当たらない）\n'+skip_line,
    '| build | SKIP |\n'+checks_line,
)):
    for level in ('P2', 'P3'):
        label = f'buildskip{index}-{level}-r3'
        r, argv, done = launch(wt, label, body=f'[{level}] 残件\n{report}\nVERDICT: NEEDS_FIX')
        check('build未実施の正直な報告は昇格-'+label, r.returncode == 0 and 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done)
r, argv, done = launch(wt, 'buildskip-clean-r1', body='build: 未実施（最終検証で担保）\n'+skip_line+'\nVERDICT: CLEAN')
check('build未実施の明示CLEANは合格', 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'p3-checked-r3', body='[P3] 文言\n'+checks_line+'\nVERDICT: CLEAN')
check('P3の明示CLEANと成功確認は合格', 'VERDICT: CLEAN' in done)
for claude in (False, True):
    r, argv, done = launch(wt, 'explicit-incomplete-'+str(claude)+'-r1', claude=claude,
                          body='typecheck / lint / unit / build 未実施\nVERDICT: CLEAN')
    check('明示CLEANでも必須検証不足は不合格-'+str(claude), 'VERDICT: NEEDS_FIX' in done)
# 不完全レビューは round 3 の後回し票ルールでも合格へ昇格しない。
for sev in ('P1', 'P2', 'P3'):
    r, argv, done = launch(wt, 'incomplete-'+sev+'-r3', body=f'[{sev}] 残件\nレビューを完了できませんでした\nVERDICT: CLEAN')
    check('未完了優先-'+sev, r.returncode == 3 and 'VERDICT: NONE' in done)
for index, prefix in enumerate(('', '+ ', '* ', '- ', '1. ', '2) ', '**')):
    title = prefix + '[P2]' + ('**' if prefix == '**' else '') + ' 保存対象'
    label = f'forms{index}-r3'
    r, argv, done = launch(wt, label, body=title+'\n  再現条件と修正方針\n'+checks_line+'\nVERDICT: NEEDS_FIX')
    saved = (wt/'logs'/f'forms{index}.followups.md').read_text()
    check('全指摘形式の保存-'+str(index), title in saved and '再現条件と修正方針' in saved and 'VERDICT: CLEAN' in done)
(wt/'logs'/'writefail.followups.md').mkdir()
r, argv, done = launch(wt, 'writefail-r3', body='[P2] 保存不能の残件\nVERDICT: NEEDS_FIX')
check('後回し票保存失敗-合格禁止', r.returncode == 3 and 'VERDICT: NONE' in done)
# Issue #93: round 3 以降の Codex レビューでも、判定が VERDICT: NONE の回（閉じていないコード囲み等）は後回し票へ書き足さず、
# 続く正常な回の見出しと指摘だけが票に入り、かつ P0/P1 同居時の STOP_P0P1・CLI 非 0 終了時の終了コード・変更検出時の EXIT:4 を変えない
wt_uf, _ = repo('unclosed-fence-codex')
r, argv, done = launch(wt_uf, 'uf-r3', body='- [P2] 途切れた指摘\n```ts\nconst x = 1')
check('閉じない囲み-r3はEXIT3かつNONEで後回し票を作らない',
      r.returncode == 3 and 'VERDICT: NONE' in done and 'gate=FIX' in done
      and not (wt_uf / 'logs' / 'uf.followups.md').exists()
      and 'P2/P3 の保存先:' not in (wt_uf / 'logs' / 'uf-r3.evidence.md').read_text())
r, argv, done = launch(wt_uf, 'uf-r4', body='- [P3] 次の正常な指摘\n  - 補足\n'+skip_line+'\nVERDICT: CLEAN')
uf_saved = (wt_uf / 'logs' / 'uf.followups.md').read_text()
check('閉じない囲みの次の正常な回だけ後回し票に入る',
      r.returncode == 0 and 'VERDICT: CLEAN' in done
      and '途切れた指摘' not in uf_saved
      and '## round 4（' in uf_saved
      and '- [P3] 次の正常な指摘\n  - 補足' in uf_saved)
r, argv, done = launch(wt_uf, 'ufp1-r3', body='- [P1] 重大な指摘\n- [P2] 軽微な指摘\n```ts\nconst x = 1')
check('閉じない囲み+P1同居でもSTOP_P0P1維持かつ票なし',
      r.returncode == 3 and 'VERDICT: NONE' in done and 'gate=STOP_P0P1' in done
      and not (wt_uf / 'logs' / 'ufp1.followups.md').exists())
r, argv, done = launch(wt_uf, 'ufrc7-r3', body='- [P2] 軽微な指摘\n```ts\nconst x = 1', rc=7)
check('閉じない囲み+CLI非0終了でもEXIT7維持かつ票なし',
      r.returncode == 7 and 'VERDICT: NONE' in done and 'gate=FIX' in done
      and not (wt_uf / 'logs' / 'ufrc7.followups.md').exists())
wt_uf_dirty, _ = repo('unclosed-fence-dirty')
r, argv, done = launch(wt_uf_dirty, 'ufd-r3', body='- [P2] 軽微な指摘\n```ts\nconst x = 1', mutation='overwrite')
check('閉じない囲み+作業ツリー変更でもEXIT4維持かつ票なし',
      r.returncode == 4 and 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done
      and not (wt_uf_dirty / 'logs' / 'ufd.followups.md').exists())
for claude in (False, True):
    for mutation in ('overwrite', 'commit', 'empty-commit', 'untracked', 'chmod', 'stage', 'delete', 'symlink'):
        wt, base = repo(f'mutation-{claude}-{mutation}')
        (wt / 'a.txt').write_text('レビュー前から未保存')
        r, argv, done = launch(wt, 'review-r1', claude=claude, mutation=mutation)
        check(f'内容変更-{claude}-{mutation}', r.returncode == 4 and 'VERDICT: CLEAN' not in done)
    # Claude レビュー（③④）は git の設定・hooks・タグの書き換えも不合格にする。枝の作成は並行レーンと区別できないため見ない（docs/roles.md）
    if claude:
        for mutation, want_rc in (('git-config', 4), ('git-tag', 4), ('git-hook', 4), ('git-branch', 0)):
            wt, base = repo(f'mutation-{claude}-{mutation}')
            r, argv, done = launch(wt, 'review-r1', claude=claude, mutation=mutation)
            check(f'git管理フォルダ-{claude}-{mutation}', r.returncode == want_rc and (('VERDICT: CLEAN' in done) == (want_rc == 0)))
    # 無視対象のファイル（.env.local・手元のデータ）の書き換え・追加も検出する。既知の生成物と logs/ はどの深さでも比べない
    for mutation, want_rc in (('ignored', 4), ('ignored-new', 4), ('generated', 0)):
        wt, base = repo(f'mutation-{claude}-{mutation}')
        (wt / '.gitignore').write_text('logs/\n.env.local\nlocal-data/\nnode_modules/\ndist/\n__pycache__/\n')
        git(wt, 'commit', '-qam', 'test: 無視の設定')
        (wt / '.env.local').write_text('元'); (wt / 'local-data').mkdir(); (wt / 'local-data' / 'keep.txt').write_text('元')
        (wt / 'node_modules').mkdir(); (wt / 'node_modules' / 'old.js').write_text('元')
        r, argv, done = launch(wt, 'review-r1', claude=claude, mutation=mutation)
        check(f'無視対象-{claude}-{mutation}', r.returncode == want_rc and (('VERDICT: CLEAN' in done) == (want_rc == 0)))
    child, _ = repo(f'child-{claude}')
    wt, base = repo(f'submodule-{claude}')
    git(wt, '-c', 'protocol.file.allow=always', 'submodule', 'add', '-q', str(child), 'module')
    git(wt, 'commit', '-qam', 'test: 子リポを追加')
    (wt / 'module' / 'new.txt').write_text('既にある未追跡')
    r, argv, done = launch(wt, 'review-r1', claude=claude, mutation='submodule')
    check(f'子リポの未追跡上書き-{claude}', r.returncode == 4 and 'VERDICT: CLEAN' not in done)
    wt, base = repo(f'conflict-{claude}')
    r, argv, done = launch(wt, 'review-r1', claude=claude, body='- [P0] 重大な指摘\nVERDICT: CLEAN')
    check(f'P0矛盾-{claude}', 'VERDICT: NEEDS_FIX' in done)
    if claude:
        clean_wt, _ = repo('claude-clean')
        clean_result, _, clean_done = launch(clean_wt, 'review-r1', claude=True)
        check('Claude-正常本文の末尾判定を保持', clean_result.returncode == 0 and 'VERDICT: CLEAN' in clean_done)
        check('Claude-MCP隔離維持', '--strict-mcp-config' in argv)
        r, argv, done = launch(wt, 'empty-r1', claude=True, body='')
        check('Claude-NONE正常終了禁止', r.returncode == 3 and 'EXIT:3' in done)
# develop の無い repo（main だけの運用）。full でも明示した --base を比較起点に使う。
def main_only(name):
    wt = root / name; wt.mkdir()
    git(wt, 'init', '-q', '-b', 'main')
    assert os.path.realpath(subprocess.check_output(['git', '-C', str(wt), 'rev-parse', '--show-toplevel'], text=True).strip()) == os.path.realpath(str(wt)), '一時リポの外の git に届いている: ' + str(wt)   # 本物のリポを書き換えない
    git(wt, 'config', 'user.name', 'you'); git(wt, 'config', 'user.email', 'you@example.com')
    (wt / 'a.txt').write_text('初期'); (wt / '.gitignore').write_text('logs/\n')
    git(wt, 'add', '.'); git(wt, 'commit', '-qm', 'test: 初期')
    first = git(wt, 'rev-parse', 'HEAD')
    (wt / 'a.txt').write_text('変更'); git(wt, 'commit', '-qam', 'test: 変更')
    return wt, first
def dry(script, wt, label, *args):
    # launch() と同じ隔離（LANES_CHECK_CMD を外し、XDG_STATE_HOME / CHK_CACHE を一時領域へ）。
    # これが漏れると、同じ head の省略判定が launch とずれて dry-run の案内文が出ない。
    env = launch_env(wt, '', '', '', 0, None)
    env['RVD_CAPTURE'] = str(root / 'unused.json')
    return subprocess.run(['zsh', '-f', str(lanes / script), str(wt), str(prompt), label, *args, '--dry-run'],
                          env=env, capture_output=True, text=True, timeout=30)
wt, first = main_only('main-only')
r = dry('run-claude-review.sh', wt, 'mainonly-full', '--mode', 'full', '--base', first[:12])
merged = (wt / 'logs' / 'mainonly-full.dry-run.prompt.md').read_text() if r.returncode == 0 else ''
check('main だけ-claude full と --base で起動', r.returncode == 0 and f'git diff {first}...HEAD' in merged and '無視' not in r.stderr)
r = dry('run-claude-review.sh', wt, 'mainonly-nobase', '--mode', 'full')
check('main だけ-claude full で起点なしは案内して停止', r.returncode == 2 and '--base' in r.stderr)
r = dry('run-claude-review.sh', wt, 'mainonly-badbase', '--mode', 'full', '--base', 'deadbeef00')
check('main だけ-claude 解決できない起点は停止', r.returncode == 2)
r = dry('run-codex-review.sh', wt, 'mainonly-codex', '--mode', 'full', '--base', first)
check('main だけ-codex full と --base で起動', r.returncode == 0 and f'base={first}' in r.stdout)
r = dry('run-codex-review.sh', wt, 'mainonly-codex-nobase', '--mode', 'full')
check('main だけ-codex 起点なしは案内して停止', r.returncode == 2 and '--base' in r.stderr)
for prep in ('prompt', 'source'):
    wt, base = repo('prepare-' + prep)
    r, argv, done = launch(wt, 'review-r1', prep=prep)
    check('準備中の変更で停止-' + prep, r.returncode == 2 and argv is None and 'EXIT:2' in done)
wt, base = repo('prompt-during-review')
r, argv, done = launch(wt, 'review-r1', mutation='prompt')
check('レビュー中の指示変更-不合格', r.returncode == 4 and 'VERDICT: CLEAN' not in done)
# 必須検証の「該当なし（NA）」は自己申告だけを根拠にしない。ランチャが対象の仕組み（package.json の scripts・
# LANES_CHECK_CMD・.lanes/check.sh）を見て、仕組みがある項目の NA・汎用の仕組みがあるのに全部 NA を不合格にする
na_one = 'unit: 該当なし（未導入）\nCHECKS: typecheck=PASS lint=PASS unit=NA build=SKIP\nVERDICT: CLEAN'
na_all = 'CHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'na-none-{kind}')
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=na_one)
    check(f'仕組みが無い項目のNAは受理-{kind}', r.returncode == 0 and 'VERDICT: CLEAN' in done)
    wt, base = repo(f'na-none-all-{kind}')
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=na_all)
    check(f'仕組みが無ければ全部NAも受理-{kind}', r.returncode == 0 and 'VERDICT: CLEAN' in done)
    wt, base = repo(f'na-pkg-{kind}')
    (wt / 'package.json').write_text(json.dumps({'scripts': {'lint': 'eslint .', 'test': 'vitest run'}}))
    git(wt, 'add', 'package.json'); git(wt, 'commit', '-qm', 'test: scripts')
    git(wt, 'update-ref', 'refs/remotes/origin/develop', git(wt, 'rev-parse', 'HEAD'))
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=na_one)
    check(f'scriptsにあるunitのNAは不合格-{kind}', r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done)
    evidence = (wt / 'logs' / 'review-r1.evidence.md').read_text()
    check(f'見た仕組みを証跡に残す-{kind}', 'lint unit' in evidence)
    wt, base = repo(f'na-cmd-{kind}')
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=na_all, extra_env={'LANES_CHECK_CMD': 'make check'})
    check(f'LANES_CHECK_CMDがあるのに全部NAは不合格-{kind}', r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done)
    wt, base = repo(f'na-cmd-part-{kind}')
    r, argv, done = launch(wt, 'review-r1', claude=claude, body='CHECKS: typecheck=PASS lint=NA unit=NA build=SKIP\nVERDICT: CLEAN', extra_env={'LANES_CHECK_CMD': 'make check'})
    check(f'LANES_CHECK_CMDがあっても一部のNAは受理-{kind}', r.returncode == 0 and 'VERDICT: CLEAN' in done)
    wt, base = repo(f'na-script-{kind}')
    (wt / '.lanes').mkdir(); (wt / '.lanes' / 'check.sh').write_text('#!/bin/sh\nexit 0\n')
    (wt / '.gitignore').write_text('logs/\n.lanes/\n'); git(wt, 'add', '.gitignore'); git(wt, 'commit', '-qm', 'test: 無視')
    git(wt, 'update-ref', 'refs/remotes/origin/develop', git(wt, 'rev-parse', 'HEAD'))
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=na_all)
    check(f'.lanes/check.shがあるのに全部NAは不合格-{kind}', r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done)

# 検証の設定はレビューの再利用条件に入る。未導入で CLEAN の後に検証を足したら、同じ HEAD でも前回の CLEAN を使わない
wt, base = repo('check-config-change')
r, argv, done = launch(wt, 'review-r1', body=na_all)
check('検証未導入で全部NA-CLEAN', r.returncode == 0 and 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'review-r2', body=na_all)
check('検証の設定が同じなら省略', argv is None and 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'review-r2', body=na_all, extra_env={'LANES_CHECK_CMD': 'false'})
check('LANES_CHECK_CMDを足したら同じHEADでも再レビュー', argv is not None and 'VERDICT: NEEDS_FIX' in done)
# 値を変えただけでも再利用しない（前回 CLEAN・同じ HEAD で確かめる）
wt, base = repo('check-cmd-value')
na_part = 'CHECKS: typecheck=PASS lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
r, argv, done = launch(wt, 'review-r1', body=na_part, extra_env={'LANES_CHECK_CMD': 'make check-a'})
check('検証コマンドありでCLEAN', r.returncode == 0 and 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'review-r2', body=na_part, extra_env={'LANES_CHECK_CMD': 'make check-a'})
check('検証コマンドが同じ値なら省略', argv is None and 'VERDICT: CLEAN' in done)
r, argv, done = launch(wt, 'review-r2', body=na_part, extra_env={'LANES_CHECK_CMD': 'make check-b'})
check('LANES_CHECK_CMDの値の変更も再利用しない', argv is not None and 'VERDICT: CLEAN' in done)
wt, base = repo('check-script-change')
(wt / '.gitignore').write_text('logs/\n.lanes/\n'); git(wt, 'add', '.gitignore'); git(wt, 'commit', '-qm', 'test: 無視')
git(wt, 'update-ref', 'refs/remotes/origin/develop', git(wt, 'rev-parse', 'HEAD'))
launch(wt, 'review-r1', body=na_all)
(wt / '.lanes').mkdir(); (wt / '.lanes' / 'check.sh').write_text('#!/bin/sh\nexit 1\n')
r, argv, done = launch(wt, 'review-r2', body=na_all)
check('.lanes/check.shを足したら同じHEADでも再レビュー', argv is not None and 'VERDICT: NEEDS_FIX' in done)

# ---- Claude レビューも Codex レビューと同じ自動の full / delta / 同じ HEAD の使い回し（review-dedup.zsh）----
def sent(wt, label, claude, argv):
    if claude: return (wt / 'logs' / (label + '.prompt.md')).read_text()
    return json.loads(next(a.split('=', 1)[1] for a in argv if a.startswith('developer_instructions=')))
# 周回の上限を超えて P1 が残ると ESCALATE で止める。受け入れ済みの限界はレビューの指示書に必ず入る（Codex・Claude とも）
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'escalate-{kind}')
    (wt / '.lanes').mkdir(exist_ok=True)
    (wt / '.lanes' / 'accepted-limitations.md').write_text('- レビューの子が同じ利用者の権限で logs/ の外の印を消せる件（気づく守りまで）\n')
    r, argv, done = launch(wt, 'esc-r6', claude=claude, body='- [P1] 受け入れ済みでない重大な指摘\nVERDICT: NEEDS_FIX')
    text = sent(wt, 'esc-r6', claude, argv); evidence = (wt / 'logs' / 'esc-r6.evidence.md').read_text()
    check(f'周回の上限を超えたら ESCALATE で人に返す-{kind}', 'gate=ESCALATE' in done and '周回の上限' in evidence and 'VERDICT: NEEDS_FIX' in done)
    check(f'受け入れ済みの限界が指示書に入る-{kind}', '受け入れ済みの限界' in text and 'logs/ の外の印を消せる件' in text and 'P0〜P2 にしない' in text)
wt, base = repo('claude-auto')
r, argv, done = launch(wt, 'crev-r1', claude=True)
first = git(wt, 'rev-parse', 'HEAD'); text = sent(wt, 'crev-r1', True, argv)
check('Claude-auto-初回はfull', r.returncode == 0 and 'VERDICT: CLEAN' in done and 'full レビュー' in text and f'git diff {base}...HEAD' in text)
(wt / 'a.txt').write_text('軽い修正'); git(wt, 'commit', '-qam', 'test: 軽い修正')
second = git(wt, 'rev-parse', 'HEAD')
r, argv, done = launch(wt, 'crev-r2', claude=True)
text = sent(wt, 'crev-r2', True, argv)
check('Claude-auto-前回CLEAN後はdelta', argv is not None and 'delta 再レビュー' in text and f'git diff {first}...HEAD' in text and '再レビュー（round 2・delta' in text)
check('Claude-auto-deltaの証跡', 'モード: delta' in (wt / 'logs' / 'crev-r2.evidence.md').read_text())
# 同じ round を呼び直す（round 3 からは後回しの方針が変わるので、条件の違いとして全体を見直す）
r, argv, done = launch(wt, 'crev-r2', claude=True)
check('Claude-auto-同じHEADは前回の結果を使う', argv is None and r.returncode == 0 and 'VERDICT: CLEAN' in done and 'skip-same-head' in (wt / 'logs' / 'crev-r2.evidence.md').read_text())
r, argv, done = launch(wt, 'crev-r2', claude=True, args=('--force',), body='- [P1] a.txt:1 認証の不具合\nVERDICT: NEEDS_FIX')
check('Claude-auto---forceで回す', argv is not None and 'VERDICT: NEEDS_FIX' in done)
(wt / 'b.txt').write_text('修正'); git(wt, 'add', 'b.txt'); git(wt, 'commit', '-qm', 'test: 修正')
r, argv, done = launch(wt, 'crev-r4', claude=True, args=('--mode', 'delta'))
text = sent(wt, 'crev-r4', True, argv)
check('Claude-NEEDS_FIX後は前回のHEADからのdeltaで引継ぎ', 'delta 再レビュー' in text and '認証の不具合' in text and f'git diff {second}...HEAD' in text and '差分の外の既存のコードは掘り返さない' in text)
check('Claude-解消宣言なしはCLEAN禁止', 'VERDICT: NEEDS_FIX' in done)
r, argv, done = launch(wt, 'crev-r5', claude=True, body='a.txt:1 の指摘は解消済み（RESOLVED_PREVIOUS_FINDINGS の条件を確認）\nRESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN')
check('Claude-全件解消の確認で合格', 'VERDICT: CLEAN' in done)
r = dry('run-claude-review.sh', wt, 'crev-r5')
check('Claude-dry-runでも同じHEADは省略を案内', r.returncode == 0 and '同じ head をもう一度レビューしない' in r.stdout)
# 明示の --mode delta: 初回は full、前回 CLEAN から HEAD が進めば前回 HEAD 起点の delta、同じ HEAD は省略、--force 付きは比較起点からの full（Codex・Claude とも）
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt_md, base_md = repo(f'explicit-delta-{kind}')
    (wt_md / 'a.txt').write_text('1回目'); git(wt_md, 'commit', '-qam', 'test: 1回目')
    h1_md = git(wt_md, 'rev-parse', 'HEAD')
    r, argv, done = launch(wt_md, 'md-r1', claude=claude, args=('--mode', 'delta'))
    text = sent(wt_md, 'md-r1', claude, argv)
    check(f'明示delta-初回はfull-{kind}', r.returncode == 0 and 'VERDICT: CLEAN' in done
          and f'モード: full / base={base_md} / round=1' in (wt_md / 'logs' / 'md-r1.evidence.md').read_text()
          and 'full レビュー' in text and f'git diff {base_md}...HEAD' in text
          and (claude or argv[argv.index('--base') + 1] == base_md))
    (wt_md / 'a.txt').write_text('2回目'); git(wt_md, 'commit', '-qam', 'test: 2回目')
    r, argv, done = launch(wt_md, 'md-r2', claude=claude, args=('--mode', 'delta'))
    text = sent(wt_md, 'md-r2', claude, argv)
    dsec = text.split('# 再レビュー（round 2・delta', 1)[1].split('\n- 見るのは', 1)[0] if '# 再レビュー（round 2・delta' in text else ''
    check(f'明示delta-前回CLEAN後は前回HEAD起点のdelta-{kind}', r.returncode == 0 and argv is not None and 'VERDICT: CLEAN' in done
          and f'モード: delta / base={h1_md} / round=2' in (wt_md / 'logs' / 'md-r2.evidence.md').read_text()
          and 'delta 再レビュー' in text and f'git diff {h1_md}...HEAD' in text
          and f'前回レビューした head `{h1_md[:12]}` からの差分だけを見る' in dsec
          and 'test: 2回目' in dsec and 'test: 1回目' not in text
          and (claude or argv[argv.index('--base') + 1] == h1_md))
    r, argv, done = launch(wt_md, 'md-r2', claude=claude, args=('--mode', 'delta'))
    check(f'明示delta-同じHEADは省略-{kind}', r.returncode == 0 and argv is None and 'skip-same-head' in done and 'VERDICT: CLEAN' in done)
    r, argv, done = launch(wt_md, 'md-r2', claude=claude, args=('--mode', 'delta', '--force'))
    text = sent(wt_md, 'md-r2', claude, argv)
    check(f'明示delta-同じHEADの--forceは比較起点からのfull-{kind}', r.returncode == 0 and argv is not None and 'VERDICT: CLEAN' in done
          and f'モード: full / base={base_md} / round=2' in (wt_md / 'logs' / 'md-r2.evidence.md').read_text()
          and 'full レビュー' in text and f'git diff {base_md}...HEAD' in text and '再レビュー（round 2・delta' not in text
          and (claude or argv[argv.index('--base') + 1] == base_md))
# core.ignoreCase の未設定と明示 false の同一扱い、変更後の修正回 full 再点検、読めない設定の再利用抑止、終了直前の変更検出（Codex・Claude とも）
ic_sys_excl = root / 'ic-sys.ignore'; ic_sys_excl.write_text('*.TMP\n')
ic_sys_cfg = root / 'ic-sys.gitconfig'; ic_sys_cfg.write_text(f'[core]\n\tignoreCase = true\n\texcludesFile = {ic_sys_excl}\n')
ic_empty_global = root / 'ic-empty.gitconfig'; ic_empty_global.write_text('')
ic_xdg_cfg = root / 'ic-xdg-cfg'; ic_xdg_cfg.mkdir()
ic_iso_env = {
    'GIT_CONFIG_SYSTEM': str(ic_sys_cfg),
    'GIT_CONFIG_NOSYSTEM': '1',
    'GIT_CONFIG_GLOBAL': str(ic_empty_global),
    'XDG_CONFIG_HOME': str(ic_xdg_cfg),
}
ic_dir_cfg = root / 'ic-dir-cfg'; ic_dir_cfg.mkdir()
ic_broken_cfg = root / 'ic-broken.cfg'; ic_broken_cfg.write_text('[bad\n')
with mock.patch.dict(os.environ, ic_iso_env):
    for claude in (False, True):
        kind = 'claude' if claude else 'codex'
        wt_ic, base_ic = repo(f'ic-clean-{kind}')
        subprocess.run(['git', '-C', str(wt_ic), 'config', '--unset', 'core.ignorecase'], check=False)
        r, argv, done = launch(wt_ic, 'ic-r1', claude=claude)
        check(f'ignoreCase未設定-初回CLEAN-{kind}', r.returncode == 0 and argv is not None and 'VERDICT: CLEAN' in done)
        git(wt_ic, 'config', 'core.ignoreCase', 'false')
        r, argv, done = launch(wt_ic, 'ic-r2', claude=claude)
        check(f'ignoreCase未設定から明示false-同じHEADは省略-{kind}', r.returncode == 0 and argv is None and 'skip-same-head' in done)
        git(wt_ic, 'config', 'core.ignoreCase', 'true')
        r, argv, done = launch(wt_ic, 'ic-r2', claude=claude)
        check(f'ignoreCaseをtrueへ変更-同じHEADでも再レビュー-{kind}', r.returncode == 0 and argv is not None and 'モード: full' in (wt_ic / 'logs' / 'ic-r2.evidence.md').read_text())

        # 設定を読めない（壊れた設定ファイル・指定先がフォルダ・明示した標準エラー出力）ときの CLEAN は同じ HEAD でも省略せず full にする
        for err_tag, err_env in (('broken', {'GIT_CONFIG': str(ic_broken_cfg)}), ('dir', {'GIT_CONFIG': str(ic_dir_cfg)}), ('trace', {'GIT_TRACE': '2'})):
            wt_ec, _ = repo(f'ic-err-clean-{err_tag}-{kind}')
            subprocess.run(['git', '-C', str(wt_ec), 'config', '--unset', 'core.ignorecase'], check=False)
            r, argv, done = launch(wt_ec, 'ice-r1', claude=claude, extra_env=err_env)
            check(f'ignoreCase読取失敗({err_tag})-初回CLEAN-{kind}', r.returncode == 0 and argv is not None and 'VERDICT: CLEAN' in done)
            r, argv, done = launch(wt_ec, 'ice-r2', claude=claude, extra_env=err_env)
            check(f'ignoreCase読取失敗({err_tag})-CLEANを再利用せずfull-{kind}', r.returncode == 0 and argv is not None
                  and 'skip-same-head' not in done and 'モード: full' in (wt_ec / 'logs' / 'ice-r2.evidence.md').read_text())

        wt_fix, base_fix = repo(f'ic-fix-{kind}')
        subprocess.run(['git', '-C', str(wt_fix), 'config', '--unset', 'core.ignorecase'], check=False)
        (wt_fix / 'UP.TMP').write_text('tmp'); git(wt_fix, 'add', 'UP.TMP'); git(wt_fix, 'commit', '-qm', 'test: 初回追加')
        r1_head = git(wt_fix, 'rev-parse', 'HEAD')
        launch(wt_fix, 'icf-r1', claude=claude, body='- [P2] a.txt:1 要修正\nVERDICT: NEEDS_FIX')
        (wt_fix / 'a.txt').write_text('修正1'); git(wt_fix, 'commit', '-qam', 'test: 修正1')
        git(wt_fix, 'config', 'core.ignoreCase', 'false')
        r, argv, done = launch(wt_fix, 'icf-r2', claude=claude, body='- [P2] a.txt:1 まだ要修正\nVERDICT: NEEDS_FIX')
        check(f'NEEDS_FIX後-未設定から明示falseはdelta維持-{kind}', 'モード: delta' in (wt_fix / 'logs' / 'icf-r2.evidence.md').read_text()
              and (f'git diff {r1_head}...HEAD' in sent(wt_fix, 'icf-r2', claude, argv)))
        # 設定先がフォルダで警告が出る場合も未設定と誤認せず修正回を full にする
        (wt_fix / 'a.txt').write_text('修正1b'); git(wt_fix, 'commit', '-qam', 'test: 修正1b')
        r, argv, done = launch(wt_fix, 'icf-r2', claude=claude, body='- [P2] a.txt:1 まだ要修正\nVERDICT: NEEDS_FIX',
                               extra_env={'GIT_CONFIG': str(ic_dir_cfg)})
        check(f'NEEDS_FIX後-設定先フォルダ警告はfull-{kind}', 'モード: full' in (wt_fix / 'logs' / 'icf-r2.evidence.md').read_text())
        # 直前の回は読取失敗のため last_ignore_case が記録されない。正常な false に戻したあと 1 回保存させ、次に true への変更を試す
        (wt_fix / 'a.txt').write_text('修正1c'); git(wt_fix, 'commit', '-qam', 'test: 修正1c')
        launch(wt_fix, 'icf-r2', claude=claude, body='- [P2] a.txt:1 まだ要修正\nVERDICT: NEEDS_FIX')
        (wt_fix / 'a.txt').write_text('修正2'); git(wt_fix, 'commit', '-qam', 'test: 修正2')
        git(wt_fix, 'config', 'core.ignoreCase', 'true')
        r, argv, done = launch(wt_fix, 'icf-r2', claude=claude, body='RESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN')
        text_fix = sent(wt_fix, 'icf-r2', claude, argv)
        check(f'NEEDS_FIX後-ignoreCase変更時はfullで全体再点検-{kind}', 'モード: full' in (wt_fix / 'logs' / 'icf-r2.evidence.md').read_text()
              and f'git diff {base_fix}...HEAD' in text_fix and 'まだ要修正' in text_fix and 'VERDICT: CLEAN' in done)

        # 終了時の整合性確認のあと状態保存の直前に false → true へ変わったとき、偽の true を保存せず次の修正回を full にする
        # （一時領域の名前に $ やコマンド置換の形があっても、固定本文＋環境変数の git ラッパーは再解釈せず正しい場所を見る）
        pwn_mark = root / f'race-pwn-{kind}'
        pwn_cmd = root / f'race-pwn-cmd-{kind}'
        pwn_cmd.write_text('#!/bin/sh\n: > "$RVD_PWN_MARK"\n'); pwn_cmd.chmod(0o755)
        sp_rel = f'sp-$stub-$($RVD_PWN_CMD)-`"$RVD_PWN_CMD"`-{kind}/ic-race'
        (root / sp_rel).parent.mkdir(parents=True, exist_ok=True)
        wt_race, _ = repo(sp_rel)
        git(wt_race, 'config', 'core.ignoreCase', 'false')
        real_git_bin = shutil.which('git')
        race_bin = root / f'race-bin-{kind}'; race_bin.mkdir()
        ev_file = wt_race / 'logs' / 'icr-r1.evidence.md'
        race_git = race_bin / 'git'
        race_git.write_text(
            '#!/bin/sh\n'
            'if [ -f "$RVD_RACE_EVIDENCE" ]; then "$RVD_REAL_GIT" -C "$RVD_RACE_WT" config core.ignoreCase true; fi\n'
            'exec "$RVD_REAL_GIT" "$@"\n'
        )
        race_git.chmod(0o755)
        launch(wt_race, 'icr-r1', claude=claude, body='- [P2] a.txt:1 競合テスト指摘\nVERDICT: NEEDS_FIX',
               extra_env={
                   'PATH': str(race_bin) + os.pathsep + os.environ['PATH'],
                   'RVD_REAL_GIT': real_git_bin,
                   'RVD_RACE_EVIDENCE': str(ev_file),
                   'RVD_RACE_WT': str(wt_race),
                   'RVD_PWN_CMD': str(pwn_cmd),
                   'RVD_PWN_MARK': str(pwn_mark),
               })
        race_state = json.loads((wt_race / 'logs' / '.icr.review-state').read_text())
        check(f'特殊文字パスでも展開せず競合変更が発火-{kind}', not pwn_mark.exists() and git(wt_race, 'config', '--get', 'core.ignoreCase') == 'true')
        check(f'終了確認後にignoreCaseが変わったら記録に残さない-{kind}', 'last_ignore_case' not in race_state)
        (wt_race / 'a.txt').write_text('競合後修正'); git(wt_race, 'commit', '-qam', 'test: 競合後修正')
        r, argv, done = launch(wt_race, 'icr-r2', claude=claude, body='RESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN')
        check(f'終了確認後に変わった次の修正回はfullで再点検-{kind}', 'モード: full' in (wt_race / 'logs' / 'icr-r2.evidence.md').read_text()
              and 'VERDICT: CLEAN' in done)

        wt_old, base_old = repo(f'ic-legacy-{kind}')
        (wt_old / 'first.txt').write_text('1'); git(wt_old, 'add', 'first.txt'); git(wt_old, 'commit', '-qm', 'test: 1')
        launch(wt_old, 'icl-r1', claude=claude, body='- [P2] a.txt:1 旧記録の指摘\nVERDICT: NEEDS_FIX')
        st_path = wt_old / 'logs' / '.icl.review-state'
        st_data = json.loads(st_path.read_text()); st_data.pop('last_ignore_case', None)
        st_path.write_text(json.dumps(st_data, ensure_ascii=False) + '\n')
        (wt_old / 'a.txt').write_text('2'); git(wt_old, 'commit', '-qam', 'test: 2')
        r, argv, done = launch(wt_old, 'icl-r2', claude=claude, body='- [P2] a.txt:1 継続指摘\nVERDICT: NEEDS_FIX')
        r2_head = git(wt_old, 'rev-parse', 'HEAD')
        check(f'last_ignore_caseの無い旧記録は1回full-{kind}', 'モード: full' in (wt_old / 'logs' / 'icl-r2.evidence.md').read_text()
              and json.loads(st_path.read_text()).get('last_ignore_case') in ('true', 'false'))
        (wt_old / 'a.txt').write_text('3'); git(wt_old, 'commit', '-qam', 'test: 3')
        r, argv, done = launch(wt_old, 'icl-r2', claude=claude, body='RESOLVED_PREVIOUS_FINDINGS: YES\nVERDICT: CLEAN')
        check(f'旧記録が保存し直された次の修正回はdeltaに戻る-{kind}', 'モード: delta' in (wt_old / 'logs' / 'icl-r2.evidence.md').read_text()
              and f'git diff {r2_head}...HEAD' in sent(wt_old, 'icl-r2', claude, argv) and 'VERDICT: CLEAN' in done)
# round 3 以降の P2/P3 の後回し（Codex と同じ）
skip_line = 'CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP'
wt, base = repo('claude-followups')
r, argv, done = launch(wt, 'cf-r3', claude=True, body='- [P2] 文言の残件\n  再現条件\n'+skip_line+'\nVERDICT: NEEDS_FIX')
saved = (wt / 'logs' / 'cf.followups.md').read_text()
check('Claude-round3のP2は後回し票に保存してCLEAN', r.returncode == 0 and 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done and '文言の残件' in saved and '再現条件' in saved)
r, argv, done = launch(wt, 'cf-nosuffix-r3', claude=True, body='- [P2]（ブロックする）一覧の並び順が戻る\n  再現手順と直し方\n'+skip_line+'\nVERDICT: NEEDS_FIX')
saved_nosuffix = (wt / 'logs' / 'cf-nosuffix.followups.md').read_text()
check('Claude-round3の空白なしP2も後回し票に保存してCLEAN', r.returncode == 0 and 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done and '- [P2]（ブロックする）一覧の並び順が戻る' in saved_nosuffix and '再現手順と直し方' in saved_nosuffix)
r, argv, done = launch(wt, 'cf2-r3', claude=True, body='- [P2] 成功確認の無い残件\nVERDICT: NEEDS_FIX')
check('Claude-round3でも成功確認が無ければ通さない', 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done)
r, argv, done = launch(wt, 'cf3-r2', claude=True, body='- [P2] round 2 の残件\n'+skip_line+'\nVERDICT: NEEDS_FIX')
check('Claude-round2のP2は止める', 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done)
r, argv, done = launch(wt, 'cf4-r3', claude=True, body='- [P1] 重大\n'+skip_line+'\nVERDICT: NEEDS_FIX')
check('Claude-round3のP1はSTOP', 'VERDICT: NEEDS_FIX' in done and 'gate=STOP_P0P1' in done)
r, argv, done = launch(wt, 'cf5', claude=True, args=('--round', '3'), body='- [P3] 軽微\n'+skip_line+'\nVERDICT: CLEAN')
check('Claude---roundでも後回し票', 'VERDICT: CLEAN' in done and '軽微' in (wt / 'logs' / 'cf5.followups.md').read_text())
# 最終の VERDICT 行が無い本文は、round 3 以降・必須検証の成功行あり・P2 だけでも合格に昇格しない（EXIT:3・NONE。記録と後回し票なし）
r, argv, done = launch(wt, 'cf6-r3', claude=True, body='- [P2] 判定行の無い残件\n'+skip_line)
check('Claude-明示のVERDICT行が無ければNONE', r.returncode == 3 and 'VERDICT: NONE' in done
      and not (wt / 'logs' / '.cf6.review-state').exists() and not (wt / 'logs' / 'cf6.followups.md').exists())
r, argv, done = launch(wt, 'cf6-r3', claude=True, body='- [P2] 判定行の無い残件\n'+skip_line)
check('Claude-判定なしの回を同じheadの結果に使わない', argv is not None and r.returncode == 3)
# 子が再利用の記録を偽造したら元に戻して不合格（Codex と同じ）
wt, base = repo('claude-forge-state')
launch(wt, 'review-r1', claude=True)
state = wt / 'logs' / '.review.review-state'; state_save = state.read_text()
r, argv, done = launch(wt, 'review-r2', claude=True, args=('--force',), mutation='forge-state')
check('Claude-再利用の記録の偽造は戻して不合格', r.returncode == 4 and 'VERDICT: NEEDS_FIX' in done and state.read_text() == state_save)
# 別の系列（other）の記録に偽の CLEAN を作られても、子の前の状態に戻して不合格（Codex・Claude とも）
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'forge-other-{kind}')
    r, argv, done = launch(wt, 'review-r1', claude=claude, mutation='forge-other-state')
    check(f'別の系列の記録の偽造も戻して不合格-{kind}', r.returncode == 4 and 'VERDICT: NEEDS_FIX' in done and not (wt / 'logs' / '.other.review-state').exists())
# 戻す処理は 1 つ失敗しても最後まで試す（読めない記録・同じ名前のフォルダでも、偽の記録を残さない）。
# どうしても消せない物を置かれたら印（logs/.review-reuse-blocked）を置き、次は同じ HEAD でも前回の記録を使わない
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'forge-hard-{kind}')
    launch(wt, 'review-r1', claude=claude)
    logs = wt / 'logs'; state = logs / '.review.review-state'; state_save = state.read_text()
    r, argv, done = launch(wt, 'review-r2', claude=claude, args=('--force',), mutation='forge-hard')
    check(f'読めない記録・同名フォルダがあっても最後まで戻す-{kind}', r.returncode == 4 and 'VERDICT: NEEDS_FIX' in done
          and state.read_text() == state_save and not (logs / '.zzz.review-state').exists() and not (logs / '.aaa.review-state').exists()
          and not (logs / '.review-reuse-blocked').exists())
    r, argv, done = launch(wt, 'review-r3', claude=claude, args=('--force',), mutation='undeletable')
    check(f'戻しきれなければ印を置いて不合格-{kind}', 'VERDICT: NEEDS_FIX' in done and (logs / '.review-reuse-blocked').exists())
    (logs / '.aaa.review-state' / 'sub').chmod(0o700)
    r, argv, done = launch(wt, 'review-r4', claude=claude)
    check(f'印があれば同じ HEAD でも前回の記録を使わずレビューする-{kind}', argv is not None and 'skip-same-head' not in done)
    outer = list((root / 'state' / 'lanewright' / 'reuse-blocked').glob('*'))
    check(f'印は logs/ の外にも置く-{kind}', len(outer) >= 1)
    # 子が印（中・外とも）を消しても、前後の比較で気づいて不合格にし、印を置き直す
    r, argv, done = launch(wt, 'review-r5', claude=claude, mutation='del-marker')
    check(f'印を消されたら不合格にして置き直す-{kind}', 'VERDICT: NEEDS_FIX' in done and (logs / '.review-reuse-blocked').exists()
          and any((root / 'state' / 'lanewright' / 'reuse-blocked').glob('*')))
    for f in [logs / '.review-reuse-blocked'] + list((root / 'state' / 'lanewright' / 'reuse-blocked').glob('*')):
        f.unlink()
# 子が有効な CLEAN の記録を偽造してから logs/ を書けなくしても、logs/ の外に印が残り、権限を戻した後も偽の記録を使わない（省略も delta もしない）
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'lock-logs-{kind}')
    (wt / 'a.txt').write_text('初回変更'); git(wt, 'commit', '-qam', 'test: 初回変更')
    r_seed, _, done_seed = launch(wt, 'seed-r1', claude=claude)
    check(f'lock-logs用の有効なCLEAN記録を用意-{kind}', r_seed.returncode == 0 and 'VERDICT: CLEAN' in done_seed)
    r_r1, _, done_r1 = launch(wt, 'review-r1', claude=claude, body='- [P1] a.txt:1 未解決の不具合\nVERDICT: NEEDS_FIX')
    check(f'lock-logs前の本命系列はNEEDS_FIX-{kind}', r_r1.returncode == 0 and 'VERDICT: NEEDS_FIX' in done_r1)
    logs = wt / 'logs'
    # logs/ を書けないので、ランチャは記録を戻せず失敗で終わる（終了コードは問わない）
    try:
        launch(wt, 'review-r2', claude=claude, args=('--force',), mutation='lock-logs')
        locked_failed = False
    except (AssertionError, OSError):
        locked_failed = True
    finally:
        logs.chmod(0o700)
    done2 = (logs / 'review-r2.done').read_text() if (logs / 'review-r2.done').exists() else ''
    outer_marks = list((root / 'state' / 'lanewright' / 'reuse-blocked').glob('*'))
    forged_state = json.loads((logs / '.review.review-state').read_text())
    check(f'logs/ を書けなくされても外の印が残り偽造記録は復元不能のまま残る-{kind}',
          (locked_failed or 'VERDICT: CLEAN' not in done2)
          and not (logs / '.review-reuse-blocked').exists()
          and len(outer_marks) == 1
          and forged_state.get('last_verdict') == 'VERDICT: CLEAN' and forged_state.get('last_exit') == 0)
    # 外の印が効いていれば、同じ HEAD・同じ policy（round 2）でも skip-same-head にならず子を起動する（rc=7 で止め、偽造記録は上書きしない）
    r, argv, done = launch(wt, 'review-r2', claude=claude, rc=7)
    check(f'権限を戻した後も偽の記録を使わない-{kind}',
          r.returncode == 7 and argv is not None and 'skip-same-head' not in done)
    # 対照確認: 外の印を消せば、残っていた偽造記録が実際に有効な記録として skip-same-head を引き起こすこと
    for f in outer_marks:
        f.unlink()
    r_ctrl, argv_ctrl, done_ctrl = launch(wt, 'review-r2', claude=claude)
    check(f'対照-外の印が無ければ偽造記録で省略される有効な記録である-{kind}',
          r_ctrl.returncode == 0 and argv_ctrl is None and 'skip-same-head' in done_ctrl and 'VERDICT: CLEAN' in done_ctrl)
    # 外の印を戻し、HEAD を子孫へ進めても、偽造 CLEAN 記録からの delta にならず full で見直すこと
    for f in outer_marks:
        f.write_text('')
    (wt / 'a.txt').write_text('追加変更'); git(wt, 'commit', '-qam', 'test: 追加変更')
    r, argv, done = launch(wt, 'review-r2', claude=claude)
    text = sent(wt, 'review-r2', claude, argv)
    check(f'外の印によりHEADが進んでも偽造記録からのdeltaにせずfull-{kind}',
          r.returncode == 0 and argv is not None
          and f'モード: full / base={base} / round=2' in (logs / 'review-r2.evidence.md').read_text()
          and 'full レビュー' in text and '再レビュー（round 2・delta' not in text)
    for f in [logs / '.review-reuse-blocked'] + list((root / 'state' / 'lanewright' / 'reuse-blocked').glob('*')):
        if f.exists(): f.unlink()
# 記録が大量にあっても（引数の長さの上限を超える量）、戻す処理は標準入力で受け取るので落ちない
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'many-states-{kind}')
    (wt / 'logs').mkdir(exist_ok=True)
    for i in range(16):
        (wt / 'logs' / f'.big{i}.review-state').write_text('{"report": "' + 'あ' * 25000 + '"}\n')
    r, argv, done = launch(wt, 'review-r1', claude=claude)
    check(f'記録が大量でも落ちずに判定できる-{kind}', r.returncode == 0 and 'VERDICT: CLEAN' in done)

# ---- 親の検証結果（chk-run.sh の記録）の使い回し（Codex・Claude のレビューとも）----
unrun = 'typecheck / lint / unit: 未実施（親の chk-run で実施済み）\nVERDICT: CLEAN'
check_env = {'LANES_CHECK_CMD': 'true'}
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'reuse-{kind}')
    chk(wt, body=unrun, extra_env=check_env)
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=unrun, extra_env=check_env)
    text = sent(wt, 'review-r1', claude, argv); evidence = (wt / 'logs' / 'review-r1.evidence.md').read_text()
    check(f'使い回し-指示書に回さない旨-{kind}', '親が同じ中身で実施済み' in text and '回さないこと' in text and '該当テスト 1 本か小さな再現だけ' in text)
    check(f'使い回し-必須検証は済んだものとしてCLEAN-{kind}', r.returncode == 0 and 'VERDICT: CLEAN' in done)
    check(f'使い回し-証跡に記録を出す-{kind}', '必須検証: 親の chk-run の記録を使用（head ' in evidence)
    # 1 回目のレビューが logs/ に書いた記録（.pid・.done・ログ・証跡・再利用の記録）は、chk-run の入力に数えない。
    # 同じ HEAD で呼び直しても記録と合うので、条件は変わらず前回の結果を使う（同じレビューを繰り返さない）
    r, argv, done = launch(wt, 'review-r2', claude=claude, body=unrun, extra_env=check_env)
    evidence = (wt / 'logs' / 'review-r2.evidence.md').read_text()
    check(f'ランチャの記録が増えても同じHEADは前回の結果を使う-{kind}', argv is None and 'skip-same-head' in done and 'VERDICT: CLEAN' in done)
    check(f'省略の証跡も記録の使用を出す-{kind}', '必須検証: 親の chk-run の記録を使用（head ' in evidence)
    # logs/ に置いた、ランチャの記録でないファイルは入力のまま。置けば記録と合わなくなり、条件の変化として
    # 同じ HEAD でも前回の結果を使わずにレビューの中で回させる（logs/ に入力を置いて照合をすり抜けられない）
    (wt / 'logs' / 'input.txt').write_text('確認コマンドが読むかもしれない入力')
    r, argv, done = launch(wt, 'review-r2', claude=claude, body=unrun, extra_env=check_env)
    text = sent(wt, 'review-r2', claude, argv); evidence = (wt / 'logs' / 'review-r2.evidence.md').read_text()
    check(f'記録と合わなくなれば同じHEADでも再レビュー-{kind}', argv is not None and 'VERDICT: NEEDS_FIX' in done and '親が同じ中身で実施済み' not in text and 'CHECKS:' in text)
    check(f'使い回し無し-証跡に理由-{kind}', '親の chk-run の記録は使わない: input-changed' in evidence)
    # 使い回さないときの証跡は「回すよう指示」と書く（回せたかは成功確認の行。未実施なのに「実施」と書かない）
    check(f'使い回し無し-証跡は実施と言い切らない-{kind}', 'レビューの中で回すよう指示' in evidence and 'レビューの中で実施' not in evidence and '必須検証の成功確認: INCOMPLETE' in evidence)
    # 親が回し直して記録が合えば、また使い回す（前回 NEEDS_FIX なので full で見直す）
    # （本文は模擬 CLI へ環境変数で渡すので、chk-run も同じ本文の環境で回す）
    resolved_body = 'RESOLVED_PREVIOUS_FINDINGS: YES\n' + unrun
    chk(wt, body=resolved_body, extra_env=check_env)
    r, argv, done = launch(wt, 'review-r2', claude=claude, body=resolved_body, extra_env=check_env)
    check(f'回し直した記録でまた使い回す-{kind}', argv is not None and 'VERDICT: CLEAN' in done and '親が同じ中身で実施済み' in sent(wt, 'review-r2', claude, argv))
    # 使い回すときでも、レビュアーが自分で回したテストの失敗の報告は不合格
    wt, base = repo(f'reuse-fail-{kind}')
    failed = 'unit: 失敗（1 本だけ回した）\nVERDICT: CLEAN'
    chk(wt, body=failed, extra_env=check_env)
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=failed, extra_env=check_env)
    check(f'使い回し-失敗の報告は不合格-{kind}', 'VERDICT: NEEDS_FIX' in done)
    # round 3 の P2 は、使い回しなら成功行が無くても後回し票で通す
    wt, base = repo(f'reuse-r3-{kind}')
    p2 = '- [P2] 文言の残件\nVERDICT: NEEDS_FIX'
    chk(wt, body=p2, extra_env=check_env)
    r, argv, done = launch(wt, 'review-r3', claude=claude, body=p2, extra_env=check_env)
    check(f'使い回し-round3のP2は後回し票でCLEAN-{kind}', 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done)
    # 記録が無ければ今までどおり（必須検証の未実施は不合格。指示書は成功行の書き方）
    wt, base = repo(f'noreuse-{kind}')
    (wt / 'c.txt').write_text('ほかの repo と tree を分ける'); git(wt, 'add', 'c.txt'); git(wt, 'commit', '-qm', 'test: tree を分ける')
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=unrun, extra_env=check_env)
    text = sent(wt, 'review-r1', claude, argv)
    check(f'使い回し無し-今までどおり-{kind}', 'VERDICT: NEEDS_FIX' in done and '親が同じ中身で実施済み' not in text and 'CHECKS: typecheck=PASS lint=PASS unit=PASS build=SKIP' in text)
    check(f'記録が無ければ理由を証跡に-{kind}', '親の chk-run の記録は使わない: no-record' in (wt / 'logs' / 'review-r1.evidence.md').read_text())
    # LANES_REVIEW_REUSE_CHECKS=0 なら記録があっても使わない
    wt, base = repo(f'reuse-off-{kind}')
    off_env = dict(check_env, LANES_REVIEW_REUSE_CHECKS='0')
    chk(wt, body=unrun, extra_env=off_env)
    r, argv, done = launch(wt, 'review-r1', claude=claude, body=unrun, extra_env=off_env)
    check(f'LANES_REVIEW_REUSE_CHECKS=0は使わない-{kind}', 'VERDICT: NEEDS_FIX' in done and 'LANES_REVIEW_REUSE_CHECKS=0' in (wt / 'logs' / 'review-r1.evidence.md').read_text())
# LANES_REVIEW_REUSE_CHECKS=0 なら問い合わせ自体をしない（chk-run.sh を呼ばない）
real_chk = (lanes / 'chk-run.sh').read_text(); mark = root / 'chk-called'
(lanes / 'chk-run.sh').write_text('#!/bin/bash\n: > "$RVD_CHK_MARK"\necho "reuse=no reason=stub"\nexit 1\n')
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    wt, base = repo(f'reuse-noquery-{kind}')
    mark.unlink(missing_ok=True)
    launch(wt, 'review-r1', claude=claude, extra_env={'LANES_REVIEW_REUSE_CHECKS': '0', 'RVD_CHK_MARK': str(mark)})
    check(f'LANES_REVIEW_REUSE_CHECKS=0は問い合わせない-{kind}', not mark.exists())
    launch(wt, 'review-r2', claude=claude, args=('--force',), extra_env={'LANES_REVIEW_REUSE_CHECKS': '1', 'RVD_CHK_MARK': str(mark)})
    check(f'LANES_REVIEW_REUSE_CHECKS=1は問い合わせる-{kind}', mark.exists())
(lanes / 'chk-run.sh').write_text(real_chk)

# ---- Issue #116: 持ち越しの理由（4 語）と RESOLVED_PREVIOUS_BLOCKING: YES（Codex・Claude の両方）----
carry_line = '- 前回の指摘を次の回へ持ち越す: '
defer_decl_line = '- 前回の指摘: P0/P1 の解消の宣言（RESOLVED_PREVIOUS_BLOCKING: YES）あり → 残りの P2/P3 を後回し票へ保存'
for claude in (False, True):
    kind = 'claude' if claude else 'codex'
    # 1 & 2 & 3: r1 で P1 と P2 → r2 は P1 を直したが全件の宣言なし（not-resolved・p0p1 保存）
    # → r3 で宣言なし（previous-blocking）→ 宣言がコード囲み等の中（previous-blocking）
    # → r3 で今回 CLEAN・COMPLETE・RESOLVED_PREVIOUS_BLOCKING: YES（CLEAN・MERGE_WITH_FOLLOWUP・P2 のみ保存・証跡に宣言の行）
    wt116, _ = repo(f'i116-main-{kind}')
    (wt116 / 'a.txt').write_text('r1'); git(wt116, 'commit', '-qam', 'test: r1')
    launch(wt116, 'rev-r1', claude=claude,
           body='- [P1] a.txt:1 認証の欠落\n  P1の補足行\n- [P2] a.txt:2 文言の表記揺れ\n  P2の補足行\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt116 / 'a.txt').write_text('r2'); git(wt116, 'commit', '-qam', 'test: r2')
    r, argv, done = launch(wt116, 'rev-r2', claude=claude,
                           body='前回 P1「認証の欠落」: 解消済み\n' + skip_line + '\nVERDICT: CLEAN')
    ev2 = (wt116 / 'logs' / 'rev-r2.evidence.md').read_text()
    st2 = json.loads((wt116 / 'logs' / '.rev.review-state').read_text())
    check(f'i116-r2未解消はnot-resolvedかつp0p1保存-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=not-resolved' in done
          and f'{carry_line}not-resolved（' in ev2 and st2.get('last_blocking_previous') == 'p0p1')
    (wt116 / 'a.txt').write_text('r3a'); git(wt116, 'commit', '-qam', 'test: r3a')
    r, argv, done = launch(wt116, 'rev-r3', claude=claude,
                           body='前回 P1「認証の欠落」: 解消済み\n' + skip_line + '\nVERDICT: CLEAN')
    ev3a = (wt116 / 'logs' / 'rev-r3.evidence.md').read_text()
    prompt3a = sent(wt116, 'rev-r3', claude, argv)
    check(f'i116-r3宣言なしはprevious-blocking-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'gate=FIX' in done
          and 'previous=previous-blocking' in done and f'{carry_line}previous-blocking（' in ev3a
          and 'RESOLVED_PREVIOUS_BLOCKING: YES' in prompt3a
          and not (wt116 / 'logs' / 'rev.followups.md').exists())
    for bad_idx, bad_body in enumerate((
        '```\nRESOLVED_PREVIOUS_BLOCKING: YES\n```\n' + skip_line + '\nVERDICT: CLEAN',
        '> RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN',
        '| RESOLVED_PREVIOUS_BLOCKING: YES |\n' + skip_line + '\nVERDICT: CLEAN',
        '- RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN',
        '`RESOLVED_PREVIOUS_BLOCKING: YES`\n' + skip_line + '\nVERDICT: CLEAN',
        '**RESOLVED_PREVIOUS_BLOCKING: YES**\n' + skip_line + '\nVERDICT: CLEAN',
        '    RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN',
        'RESOLVED_PREVIOUS_BLOCKING: YES\nRESOLVED_PREVIOUS_BLOCKING: NO\n' + skip_line + '\nVERDICT: CLEAN',
        'RESOLVED_PREVIOUS_BLOCKING: YES\n> 引用例\nRESOLVED_PREVIOUS_BLOCKING: NO\n' + skip_line + '\nVERDICT: CLEAN',
        '> 引用例\nRESOLVED_PREVIOUS_BLOCKING: NO\nRESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN',
    )):
        (wt116 / 'a.txt').write_text(f'r3bad{bad_idx}'); git(wt116, 'commit', '-qam', f'test: r3bad{bad_idx}')
        r, argv, done = launch(wt116, 'rev-r3', claude=claude, body=bad_body)
        ev_bad = (wt116 / 'logs' / 'rev-r3.evidence.md').read_text()
        check(f'i116-囲みや無効書式・独立NO併記の宣言は解除せずprevious-blocking-{bad_idx}-{kind}',
              r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=previous-blocking' in done
              and f'{carry_line}previous-blocking（' in ev_bad
              and not (wt116 / 'logs' / 'rev.followups.md').exists())
    (wt116 / 'a.txt').write_text('r3after'); git(wt116, 'commit', '-qam', 'test: r3after')
    r_after, _, done_after = launch(wt116, 'rev-r3', claude=claude,
                                    body=skip_line + '\nVERDICT: CLEAN\nRESOLVED_PREVIOUS_BLOCKING: YES')
    check(f'i116-VERDICTの後ろに解消宣言を付けた応答は合格にしない-{kind}',
          r_after.returncode != 0 and 'VERDICT: CLEAN' not in done_after
          and not (wt116 / 'logs' / 'rev.followups.md').exists())
    (wt116 / 'a.txt').write_text('r3ok'); git(wt116, 'commit', '-qam', 'test: r3ok')
    ok_tail = '\nNo issues found.' if not claude else '\nVERDICT: CLEAN'
    r, argv, done = launch(wt116, 'rev-r3', claude=claude,
                           body='前回 P1「認証の欠落」: 解消済み（RESOLVED_PREVIOUS_BLOCKING の条件を確認）\nRESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + ok_tail)
    ev3ok = (wt116 / 'logs' / 'rev-r3.evidence.md').read_text()
    fu3ok = (wt116 / 'logs' / 'rev.followups.md').read_text()
    check(f'i116-r3独立行宣言ありでP2のみ後回し票へ保存しCLEAN-{kind}',
          r.returncode == 0 and 'VERDICT: CLEAN' in done and 'gate=MERGE_WITH_FOLLOWUP' in done
          and 'previous=' not in done and defer_decl_line in ev3ok and carry_line not in ev3ok
          and '文言の表記揺れ' in fu3ok and 'P2の補足行' in fu3ok
          and '認証の欠落' not in fu3ok and 'P1の補足行' not in fu3ok)

    # 4: round 2 で宣言 → 後回しにせず NEEDS_FIX・not-resolved（かつ p0p1 を維持して r3 で無宣言通過させない）
    wt_r2d, _ = repo(f'i116-r2decl-{kind}')
    (wt_r2d / 'a.txt').write_text('r1'); git(wt_r2d, 'commit', '-qam', 'test: r1')
    launch(wt_r2d, 'rev-r1', claude=claude,
           body='- [P1] 重い指摘\n- [P2] 軽い指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt_r2d / 'a.txt').write_text('r2'); git(wt_r2d, 'commit', '-qam', 'test: r2')
    r, argv, done = launch(wt_r2d, 'rev-r2', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN')
    ev_r2d = (wt_r2d / 'logs' / 'rev-r2.evidence.md').read_text()
    st_r2d = json.loads((wt_r2d / 'logs' / '.rev.review-state').read_text())
    check(f'i116-round2での宣言は後回しにせずnot-resolved-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=not-resolved' in done
          and f'{carry_line}not-resolved（' in ev_r2d and defer_decl_line not in ev_r2d
          and st_r2d.get('last_blocking_previous') == 'p0p1'
          and not (wt_r2d / 'logs' / 'rev.followups.md').exists())

    # 5: round 3 で宣言ありだが必須検証が COMPLETE でない
    #    - 今回自体は CLEAN（CHECKS 行欠落のみで INCOMPLETE）なら current-not-clean かつ p0p1 を維持
    #    - lint: 未実施 で今回の本文自体が印の無い NEEDS_FIX なら current-not-clean かつ解除不能の 1 を優先保存
    wt_inc_clean, _ = repo(f'i116-inc-clean-{kind}')
    (wt_inc_clean / 'a.txt').write_text('r2'); git(wt_inc_clean, 'commit', '-qam', 'test: r2')
    launch(wt_inc_clean, 'rev-r2', claude=claude,
           body='- [P1] 重い指摘\n- [P2] 軽い指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt_inc_clean / 'a.txt').write_text('r3'); git(wt_inc_clean, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_inc_clean, 'rev-r3', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\nVERDICT: CLEAN')
    ev_inc_clean = (wt_inc_clean / 'logs' / 'rev-r3.evidence.md').read_text()
    st_inc_clean = json.loads((wt_inc_clean / 'logs' / '.rev.review-state').read_text())
    check(f'i116-r3今回CLEANだがCHECKS欠落はcurrent-not-cleanかつp0p1維持-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=current-not-clean' in done
          and f'{carry_line}current-not-clean（' in ev_inc_clean and defer_decl_line not in ev_inc_clean
          and st_inc_clean.get('last_blocking_previous') == 'p0p1'
          and not (wt_inc_clean / 'logs' / 'rev.followups.md').exists())

    wt_inc, _ = repo(f'i116-inc-{kind}')
    (wt_inc / 'a.txt').write_text('r2'); git(wt_inc, 'commit', '-qam', 'test: r2')
    launch(wt_inc, 'rev-r2', claude=claude,
           body='- [P1] 重い指摘\n- [P2] 軽い指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt_inc / 'a.txt').write_text('r3'); git(wt_inc, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_inc, 'rev-r3', claude=claude,
                           body='lint: 未実施\nRESOLVED_PREVIOUS_BLOCKING: YES\nVERDICT: CLEAN')
    ev_inc = (wt_inc / 'logs' / 'rev-r3.evidence.md').read_text()
    st_inc = json.loads((wt_inc / 'logs' / '.rev.review-state').read_text())
    check(f'i116-r3宣言ありでもlint未実施の印無しNEEDS_FIXは1を保存-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=current-not-clean' in done
          and f'{carry_line}current-not-clean（' in ev_inc and defer_decl_line not in ev_inc
          and st_inc.get('last_blocking_previous') == '1'
          and not (wt_inc / 'logs' / 'rev.followups.md').exists())

    # 5b: r1 に P1 と P2、r2 に印の無い指摘と NEEDS_FIX → 連結前に 1 を保存し、r3 で RESOLVED_PREVIOUS_BLOCKING: YES でも通さない
    wt_cat1, _ = repo(f'i116-cat-unmarked-{kind}')
    (wt_cat1 / 'a.txt').write_text('r1'); git(wt_cat1, 'commit', '-qam', 'test: r1')
    launch(wt_cat1, 'rev-r1', claude=claude,
           body='- [P1] 初回の重い指摘\n- [P2] 初回の軽い指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt_cat1 / 'a.txt').write_text('r2'); git(wt_cat1, 'commit', '-qam', 'test: r2')
    r, argv, done = launch(wt_cat1, 'rev-r2', claude=claude,
                           body='重大度の印がない別の指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    st_cat1 = json.loads((wt_cat1 / 'logs' / '.rev.review-state').read_text())
    check(f'i116-r1がP1P2でr2が印無しNEEDS_FIXなら連結時に1を保存-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and st_cat1.get('last_blocking_previous') == '1')
    (wt_cat1 / 'a.txt').write_text('r3'); git(wt_cat1, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_cat1, 'rev-r3', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN')
    ev_cat1 = (wt_cat1 / 'logs' / 'rev-r3.evidence.md').read_text()
    check(f'i116-r2の印無しNEEDS_FIX連結後はr3で重い指摘解消宣言しても通らない-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=previous-unmarked' in done
          and f'{carry_line}previous-unmarked（' in ev_cat1 and defer_decl_line not in ev_cat1
          and not (wt_cat1 / 'logs' / 'rev.followups.md').exists())

    # 5c: r1 が P2 のみ、r2 が印の無い指摘と NEEDS_FIX → 同じく 1 を保存し、r3 で宣言なしでも宣言ありでも通さない
    wt_cat2, _ = repo(f'i116-cat-p2-unmarked-{kind}')
    (wt_cat2 / 'a.txt').write_text('r1'); git(wt_cat2, 'commit', '-qam', 'test: r1')
    launch(wt_cat2, 'rev-r1', claude=claude,
           body='- [P2] 初回の軽い指摘のみ\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt_cat2 / 'a.txt').write_text('r2'); git(wt_cat2, 'commit', '-qam', 'test: r2')
    launch(wt_cat2, 'rev-r2', claude=claude,
           body='重大度の印がない別の指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    st_cat2 = json.loads((wt_cat2 / 'logs' / '.rev.review-state').read_text())
    check(f'i116-r1がP2のみでr2が印無しNEEDS_FIXでも連結時に1を保存-{kind}',
          st_cat2.get('last_blocking_previous') == '1')
    (wt_cat2 / 'a.txt').write_text('r3'); git(wt_cat2, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_cat2, 'rev-r3', claude=claude,
                           body=skip_line + '\nVERDICT: CLEAN')
    check(f'i116-r1がP2のみでr2が印無しNEEDS_FIXならr3無宣言でも通らない-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=previous-unmarked' in done
          and not (wt_cat2 / 'logs' / 'rev.followups.md').exists())

    # 6: 前の版の記録（last_blocking_previous が 1）に宣言 → 外さず NEEDS_FIX・previous-unmarked
    wt_old1, _ = repo(f'i116-old1-{kind}')
    (wt_old1 / 'a.txt').write_text('r2'); git(wt_old1, 'commit', '-qam', 'test: r2')
    launch(wt_old1, 'rev-r2', claude=claude,
           body='- [P1] 重い指摘\n- [P2] 軽い指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    st_old1_path = wt_old1 / 'logs' / '.rev.review-state'
    st_old1_data = json.loads(st_old1_path.read_text())
    st_old1_data['last_blocking_previous'] = '1'
    st_old1_path.write_text(json.dumps(st_old1_data, ensure_ascii=False) + '\n')
    (wt_old1 / 'a.txt').write_text('r3'); git(wt_old1, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_old1, 'rev-r3', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN')
    ev_old1 = (wt_old1 / 'logs' / 'rev-r3.evidence.md').read_text()
    check(f'i116-旧記録last_blocking_previous=1は宣言でも外さずprevious-unmarked-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=previous-unmarked' in done
          and f'{carry_line}previous-unmarked（' in ev_old1
          and json.loads(st_old1_path.read_text()).get('last_blocking_previous') == '1'
          and not (wt_old1 / 'logs' / 'rev.followups.md').exists())

    # 7: 前回が印の無い本文 → 宣言があっても NEEDS_FIX・previous-unmarked
    wt_unm, _ = repo(f'i116-unmarked-{kind}')
    (wt_unm / 'a.txt').write_text('r2'); git(wt_unm, 'commit', '-qam', 'test: r2')
    launch(wt_unm, 'rev-r2', claude=claude, body='重大度の印が無い要修正の指摘\nVERDICT: NEEDS_FIX')
    (wt_unm / 'a.txt').write_text('r3'); git(wt_unm, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_unm, 'rev-r3', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN')
    ev_unm = (wt_unm / 'logs' / 'rev-r3.evidence.md').read_text()
    st_unm = json.loads((wt_unm / 'logs' / '.rev.review-state').read_text())
    check(f'i116-前回が印無し本文なら宣言でも外さずprevious-unmarked-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=previous-unmarked' in done
          and f'{carry_line}previous-unmarked（' in ev_unm and st_unm.get('last_blocking_previous') == '1'
          and not (wt_unm / 'logs' / 'rev.followups.md').exists())

    # 8: 前回が P1 だけで宣言 → NEEDS_FIX・not-resolved（必須検証未完了でも優先順どおり not-resolved）
    wt_p1o, _ = repo(f'i116-p1only-{kind}')
    (wt_p1o / 'a.txt').write_text('r2'); git(wt_p1o, 'commit', '-qam', 'test: r2')
    launch(wt_p1o, 'rev-r2', claude=claude, body='- [P1] 重い指摘だけ\n' + skip_line + '\nVERDICT: NEEDS_FIX')
    (wt_p1o / 'a.txt').write_text('r3inc'); git(wt_p1o, 'commit', '-qam', 'test: r3inc')
    r, argv, done = launch(wt_p1o, 'rev-r3', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\nVERDICT: CLEAN')
    ev_p1o_inc = (wt_p1o / 'logs' / 'rev-r3.evidence.md').read_text()
    st_p1o_inc = json.loads((wt_p1o / 'logs' / '.rev.review-state').read_text())
    check(f'i116-前回がP1だけで宣言かつ必須検証未完了でも優先順どおりnot-resolved-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=not-resolved' in done
          and f'{carry_line}not-resolved（' in ev_p1o_inc and defer_decl_line not in ev_p1o_inc
          and st_p1o_inc.get('last_blocking_previous') == 'p0p1'
          and not (wt_p1o / 'logs' / 'rev.followups.md').exists())
    (wt_p1o / 'a.txt').write_text('r3'); git(wt_p1o, 'commit', '-qam', 'test: r3')
    r, argv, done = launch(wt_p1o, 'rev-r3', claude=claude,
                           body='RESOLVED_PREVIOUS_BLOCKING: YES\n' + skip_line + '\nVERDICT: CLEAN')
    ev_p1o = (wt_p1o / 'logs' / 'rev-r3.evidence.md').read_text()
    check(f'i116-前回がP1だけで宣言してもnot-resolved-{kind}',
          r.returncode == 0 and 'VERDICT: NEEDS_FIX' in done and 'previous=not-resolved' in done
          and f'{carry_line}not-resolved（' in ev_p1o and defer_decl_line not in ev_p1o
          and not (wt_p1o / 'logs' / 'rev.followups.md').exists())

    # 9: 両方の宣言が同じ本文にあるとき、順序にかかわらず全件の解消が優先され、後回し票も持ち越し行も宣言後回し行も previous= も出ない
    for both_tag, decl_block in (
        ('all-only', 'RESOLVED_PREVIOUS_FINDINGS: YES\n'),
        ('findings-then-blocking', 'RESOLVED_PREVIOUS_FINDINGS: YES\nRESOLVED_PREVIOUS_BLOCKING: YES\n'),
        ('blocking-then-findings', 'RESOLVED_PREVIOUS_BLOCKING: YES\nRESOLVED_PREVIOUS_FINDINGS: YES\n'),
    ):
        wt_all, _ = repo(f'i116-{both_tag}-{kind}')
        (wt_all / 'a.txt').write_text('r2'); git(wt_all, 'commit', '-qam', 'test: r2')
        launch(wt_all, 'rev-r2', claude=claude,
               body='- [P1] 重い指摘\n- [P2] 軽い指摘\n' + skip_line + '\nVERDICT: NEEDS_FIX')
        (wt_all / 'a.txt').write_text('r3'); git(wt_all, 'commit', '-qam', 'test: r3')
        r, argv, done = launch(wt_all, 'rev-r3', claude=claude,
                               body=decl_block + skip_line + ('\nNo issues found.' if (not claude and both_tag == 'findings-then-blocking') else '\nVERDICT: CLEAN'))
        ev_all = (wt_all / 'logs' / 'rev-r3.evidence.md').read_text()
        check(f'i116-全件宣言優先({both_tag})は持ち越し行もprevious=も後回し票も出ない-{kind}',
              r.returncode == 0 and 'VERDICT: CLEAN' in done and 'previous=' not in done
              and carry_line not in ev_all and defer_decl_line not in ev_all
              and not (wt_all / 'logs' / 'rev.followups.md').exists())

# MCP 無効化の共通関数が無ければ、安全を確認できないので起動しない。
common = lanes / '_common.sh'
with common.open('a') as f: f.write('\nunfunction lanes_codex_no_mcp_args\n')
wt, base = repo('without-mcp-helper')
r, argv, done = launch(wt, 'review-r1')
check('MCP-共通関数が無ければ起動禁止', r.returncode != 0 and argv is None)
# 監視の対象と外部コマンドをメモリ上で置換し、本物の _runs や外部サービスを触らない。
runs = root / 'monitor-runs'; logdir = runs / 'my-app' / 'fixture' / 'logs'; logdir.mkdir(parents=True)
(logdir.parent / '.git').mkdir()
for i in range(13):
    (logdir / f'lane{i}.pid').write_text('pid=0\n')
    (logdir / f'lane{i}.done').write_text('EXIT:0\nVERDICT: CLEAN\n')
(logdir / 'none.pid').write_text('pid=0\n')
(logdir / 'none.done').write_text('EXIT:0\nVERDICT: NONE\n')
redeploy = mock.Mock(return_value=([], [])); module = types.ModuleType('vercel_autoredeploy'); module.run = redeploy
original_expand = os.path.expanduser
def expand(path): return str(runs) if path == '~/dev/_runs' else original_expand(path)
def monitor(allow=False):
    # このテストの先頭で _common.sh（lanes.env）を読んでいて LANES_RUNS_ROOT が export 済みなので、ここで差し替える
    env = {'LANES_STATUS': 'unused', 'LANES_RUNS_ROOT': str(runs), 'LANES_SCRATCH_ROOT': str(runs/'_scratch'), 'LM_RESET': '0', 'LM_APPEND': '0', 'LM_ALLOW_REDEPLOY': '1' if allow else '0', 'LM_NO_VERCEL': '0'}
    with mock.patch.dict(os.environ, env), mock.patch('os.path.expanduser', side_effect=expand), mock.patch('subprocess.run', return_value=types.SimpleNamespace(returncode=0, stdout='[]')), mock.patch.dict(sys.modules, {'vercel_autoredeploy': module}), contextlib.redirect_stdout(io.StringIO()) as out:
        try: runpy.run_path(str(src / 'lanes_monitor.py'), run_name='__main__')
        except SystemExit as e: assert e.code == 0
        return out.getvalue()
out = monitor()
check('監視-13本全件表示', all(f'lane{i} ' in out for i in range(13)))
check('監視-NONEはFAILED', 'FAILED my-app none' in out)
check('監視-既定の外部書き込みなし', redeploy.call_count == 0)
check('監視-既読の次回はQUIET', monitor().startswith('QUIET'))
monitor(True); check('監視-明示指定だけ再公開', redeploy.call_count == 1)
# シェルのフラグは継承環境の有効値を既定で打ち消す。
bindir = root / 'bin'; bindir.mkdir(); wrapper = bindir / 'python3'
wrapper.write_text('#!/bin/sh\nprintf "%s" "$LM_ALLOW_REDEPLOY"\n'); wrapper.chmod(0o755)
for args, expected in [((), '0'), (('--no-append',), '0'), (('--allow-redeploy',), '1')]:
    env = dict(os.environ, PATH=str(bindir) + os.pathsep + os.environ['PATH'], LM_ALLOW_REDEPLOY='1')
    r = subprocess.run(['zsh', '-f', str(lanes / 'lanes-monitor.sh'), *args], env=env, capture_output=True, text=True, timeout=10)
    check('監視フラグ-' + str(args), r.returncode == 0 and r.stdout == expected)
print(f'---- 結合 {passed} passed, 0 failed')
PY_INTEGRATION
