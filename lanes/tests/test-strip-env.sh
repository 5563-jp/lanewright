#!/bin/zsh -f
# LANES_STRIP_ENV_FILE（起動時に外す環境変数名の一覧ファイル）のテスト（Issue #105）。
# env -i の隔離環境の下で、ダミーの名前と作り物の値だけを使って確かめる（本物の CLI・ネットワークには触らない）。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-strip-env.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
STUBS="$LANES_DIR/tests/stubs"

H="$T/home"
mkdir -p "$H/.gemini/antigravity-cli" "$H/.config"
base_bin="$T/base-bin"; mkdir -p "$base_bin"
for t in python3 git zsh; do
  if [[ -f "/Library/Developer/CommandLineTools/usr/bin/$t" && -x "/Library/Developer/CommandLineTools/usr/bin/$t" ]]; then
    ln -s "/Library/Developer/CommandLineTools/usr/bin/$t" "$base_bin/$t"
  else
    ln -s "$(command -v "$t")" "$base_bin/$t"
  fi
done
stub_bin="$T/stub-bin"; mkdir -p "$stub_bin"
for t in claude codex agy; do ln -s "$STUBS/$t" "$stub_bin/$t"; done
clean_path="$stub_bin:$base_bin:/usr/bin:/bin"

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# env -i で最小の作り物の環境からコマンドを時間上限付きで回す
run_clean() {   # <秒> <env KEY=VAL ...> -- <cmd...>
  local sec="$1"; shift
  local -a envs=()
  while (( $# )) && [[ "$1" != "--" ]]; do envs+=("$1"); shift; done
  [[ "${1:-}" == "--" ]] && shift
  perl -e 'alarm shift; exec @ARGV' "$sec" /usr/bin/env -i \
    HOME="$H" \
    PATH="$clean_path" \
    USER="testuser" \
    LOGNAME="testuser" \
    SHELL="/bin/zsh" \
    TMPDIR="$T/" \
    LANES_SCRATCH="$T" \
    LANES_SCRATCH_ROOT="$T/scratch" \
    LANES_CONF="$T/no-such.conf" \
    LANES_NOTIFY=0 \
    LANES_TOOLS="claude codex" \
    CLAUDE_BIN="$stub_bin/claude" \
    CODEX_BIN="$stub_bin/codex" \
    GEMINI_BIN="$stub_bin/agy" \
    GIT_ALLOW_PROTOCOL=file \
    GIT_CONFIG_NOSYSTEM=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    "${envs[@]}" \
    "$@"
}

# テスト用の一時 git リポと worktree を作る
mkrepo() {   # <名前> → REPLY に worktree のパス
  local base="$T/$1-base" wt="$T/$1"
  git init -q -b main "$base"; lanes_test_assert_repo "$base"
  print -r -- 'logs/' > "$base/.gitignore"
  print -r -- 'hello' > "$base/README.txt"
  git -C "$base" add -A
  git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
  git -C "$base" worktree add -q -b "feat/$1" "$wt"
  git -C "$wt" update-ref refs/remotes/origin/develop HEAD
  print -r -- 'change' > "$wt/README.txt"; git -C "$wt" add -A
  git -C "$wt" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'feat: 変更'
  REPLY="$wt"
}
print -r -- 'テスト用の指示書。' > "$T/prompt.md"

# ---- 1. 一覧の名前・固定の名前・一覧に無い名前・コメント・空白・不正行・守る名前 ----
list1="$T/strip1.list"
mark_inj="$T/injected"
python3 -I - "$list1" "$mark_inj" <<'PY'
import sys
path, mark = sys.argv[1], sys.argv[2]
# CRLF・インラインコメント・前後タブ・空行・不正行・NUL バイト・守る名前・重複・末尾改行なしを含める
data = (
    "# 1: comment\n"
    "\n"
    "  \t  \r\n"
    "  DUMMY_STRIP_A   # 4: inline comment and CRLF\r\n"
    "\t_DUMMY_STRIP_2\t\n"
    "dummy_lower_case\n"
    "DUMMY_WITH_EQ=dummy-secret-in-file\n"
    "1DUMMY_DIGIT_START\n"
    "DUMMY-HYPHEN\n"
    f"DUMMY_ARR[$(touch {mark})]\n"
).encode("utf-8") + (
    b"DUMMY\x00NUL\n"
    b"PATH\n"
    b"HOME\n"
    b"USER\n"
    b"LOGNAME\n"
    b"SHELL\n"
    b"TMPDIR\n"
    b"TERM\n"
    b"LANG\n"
    b"PWD\n"
    b"LC_ALL\n"
    b"LC_CTYPE\n"
    b"LANES_TEST_DUMMY_A\n"
    b"LANES_TOOLS\n"
    b"DUMMY_STRIP_A\n"
    b"DUMMY_STRIP_LAST"
)
open(path, "wb").write(data)
PY

out="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$list1" \
  DUMMY_STRIP_A="val-a-should-not-leak" \
  _DUMMY_STRIP_2="val-2-should-not-leak" \
  DUMMY_STRIP_LAST="val-last-should-not-leak" \
  DUMMY_UNLISTED="keep-me" \
  dummy_lower_case="keep-lower" \
  DUMMY_WITH_EQ="keep-eq-name" \
  OPENAI_API_KEY="dummy-fixed-key" \
  ANTHROPIC_BASE_URL="http://127.0.0.1:9" \
  TERM="xterm-256color" \
  LANG="en_US.UTF-8" \
  LC_ALL="C" \
  LC_CTYPE="UTF-8" \
  LANES_TEST_DUMMY_A="keep-lanes-prefix" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"
    DUMMY_LOCAL_ONLY="local-also-unset"
    source "$LANES_DIR/_common.sh"
    for gone in DUMMY_STRIP_A _DUMMY_STRIP_2 DUMMY_STRIP_LAST OPENAI_API_KEY ANTHROPIC_BASE_URL; do
      [[ -z "${parameters[$gone]-}" ]] || { print -r -- "STILL_SET:$gone"; exit 1; }
    done
    for stay in DUMMY_UNLISTED dummy_lower_case DUMMY_WITH_EQ PATH HOME USER LOGNAME SHELL TMPDIR TERM LANG PWD LC_ALL LC_CTYPE LANES_TEST_DUMMY_A LANES_TOOLS; do
      [[ -n "${(P)stay:-}" ]] || { print -r -- "LOST:$stay"; exit 1; }
    done
    print -r -- "OK"
  ' _ "$LANES_DIR")"
[[ "$out" == "OK" ]] || fail "_common.sh 読み込み後の変数状態が期待と違う: $out"
[[ ! -e "$mark_inj" ]] || fail "一覧ファイルの不正行のコマンド置換が実行された"
pass "_common.sh 読み込み後: 一覧の名前と固定 15 個は消え、一覧に無い名前・不正行・守る名前（PATH/HOME/LC_*/LANES_* 等）は残る"

# ---- 2. 設定ファイル（lanes.conf）からの指定と勝つ順番（環境変数 > 設定ファイル > 既定）、子への非 export ----
conf_strip="$T/conf-strip.list"
env_strip="$T/env-strip.list"
print -r -- 'DUMMY_FROM_CONF' > "$conf_strip"
print -r -- 'DUMMY_FROM_ENV' > "$env_strip"
print -r -- "LANES_STRIP_ENV_FILE=\"\${LANES_STRIP_ENV_FILE:-$conf_strip}\"" > "$T/strip.conf"

# 設定ファイル指定: DUMMY_FROM_CONF が消え、LANES_STRIP_ENV_FILE 自体は子へ export されない
out="$(run_clean 15 \
  LANES_CONF="$T/strip.conf" \
  DUMMY_FROM_CONF="conf-val" \
  DUMMY_FROM_ENV="env-val" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    [[ -z "${parameters[DUMMY_FROM_CONF]-}" && "${DUMMY_FROM_ENV:-}" == "env-val" ]] || exit 1
    python3 -I -c "import os, sys; sys.exit(1 if \"LANES_STRIP_ENV_FILE\" in os.environ else 0)"
    print -r -- "OK"
  ' _ "$LANES_DIR")"
[[ "$out" == "OK" ]] || fail "設定ファイルの LANES_STRIP_ENV_FILE が効かない、または export されている: $out"

# 環境変数が設定ファイルに勝つ
out="$(run_clean 15 \
  LANES_CONF="$T/strip.conf" \
  LANES_STRIP_ENV_FILE="$env_strip" \
  DUMMY_FROM_CONF="conf-val" \
  DUMMY_FROM_ENV="env-val" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    [[ "${DUMMY_FROM_CONF:-}" == "conf-val" && -z "${parameters[DUMMY_FROM_ENV]-}" ]] || exit 1
    print -r -- "OK"
  ' _ "$LANES_DIR")"
[[ "$out" == "OK" ]] || fail "環境変数の LANES_STRIP_ENV_FILE が設定ファイルに勝たない: $out"
pass "優先順位（環境変数 > 設定ファイル > 既定の空）が効き、設定ファイル指定時は LANES_STRIP_ENV_FILE を export しない"

# ---- 3. ランチャ（run-impl.sh → run-claude.sh）経由でスタブの CLI へ届かないこと・起動時に名前や数を出さないこと ----
mkrepo wt-launch; wt="$REPLY"
child_env_report="$T/child-env.txt"
stub_cmd='python3 -I -c '\''import json, os; keys=("DUMMY_STRIP_A","_DUMMY_STRIP_2","OPENAI_API_KEY","DUMMY_UNLISTED","LANES_TEST_DUMMY_A"); open(os.environ["STUB_ENV_OUT"],"w",encoding="utf-8").write(json.dumps({k:(k in os.environ) for k in keys}))'\'''
launch_out="$(run_clean 30 \
  LANES_CONF="$T/strip.conf" \
  LANES_STRIP_ENV_FILE="$list1" \
  DUMMY_STRIP_A="secret-val-a" \
  _DUMMY_STRIP_2="secret-val-2" \
  OPENAI_API_KEY="secret-val-openai" \
  DUMMY_UNLISTED="visible-val" \
  LANES_TEST_DUMMY_A="visible-lanes" \
  STUB_ENV_OUT="$child_env_report" \
  STUB_RUN="$stub_cmd" \
  -- zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" impl-1 2>&1)"
[[ -f "$child_env_report" ]] || fail "スタブの CLI が STUB_RUN を実行していない: $launch_out"
python3 -I - "$child_env_report" <<'PY' || fail "CLI の子プロセスの環境変数の有無が期待と違う: $(< "$child_env_report")"
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d == {
    "DUMMY_STRIP_A": False,
    "_DUMMY_STRIP_2": False,
    "OPENAI_API_KEY": False,
    "DUMMY_UNLISTED": True,
    "LANES_TEST_DUMMY_A": True,
}, d
PY
for leak in "secret-val-a" "secret-val-2" "secret-val-openai" "DUMMY_STRIP_A" "_DUMMY_STRIP_2" "外す名前の一覧"; do
  [[ "$launch_out" != *"$leak"* ]] || fail "ランチャの出力に値・名前・一覧件数が出ている: $leak"
done
pass "ランチャ（run-impl.sh）経由で一覧の名前と固定名は CLI の子へ届かず、一覧外と LANES_* は残り、起動出力に名前や値を出さない"

# ---- 4. ファイルが無い・フォルダ・FIFO・読めないとき: CLI を起動せず EXIT:2 を .done に残し、固定 15 個は外れる ----
mkfifo "$T/strip.fifo"
mkdir -p "$T/strip.dir"
unreadable="$T/strip.noperm"
print -r -- 'DUMMY_STRIP_A' > "$unreadable"
chmod 000 "$unreadable"

typeset -a bad_cases
bad_cases=("missing:$T/no-such-strip.list" "dir:$T/strip.dir" "fifo:$T/strip.fifo")
# root 以外なら chmod 000 で読み取り不可も確かめる
if [[ ! -r "$unreadable" ]]; then bad_cases+=("noperm:$unreadable"); fi

idx=0
for spec in "${bad_cases[@]}"; do
  idx=$(( idx + 1 ))
  kind="${spec%%:*}"
  bad_path="${spec#*:}"
  stub_log="$T/stub-$kind.jsonl"
  rm -f "$stub_log"
  lbl="bad-$kind"
  rc=0
  err_out="$(run_clean 15 \
    LANES_STRIP_ENV_FILE="$bad_path" \
    OPENAI_API_KEY="fixed-should-not-print" \
    DUMMY_STRIP_A="custom-should-not-print" \
    STUB_LOG="$stub_log" \
    -- zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" "$lbl" 2>&1)" || rc=$?
  (( rc == 2 )) || fail "[$kind] 終了コードが 2 ではない（rc=$rc）: $err_out"
  [[ ! -e "$stub_log" ]] || fail "[$kind] CLI のスタブが起動された: $(< "$stub_log")"
  [[ -f "$wt/logs/$lbl.done" ]] || fail "[$kind] .done が残っていない"
  grep -qx 'EXIT:2' "$wt/logs/$lbl.done" || fail "[$kind] .done が EXIT:2 ではない: $(< "$wt/logs/$lbl.done")"
  [[ "$err_out" != *"fixed-should-not-print"* && "$err_out" != *"custom-should-not-print"* ]] || fail "[$kind] エラー出力に環境変数の値が出た"

  # 保留して _common.sh を読んだ時点でも、固定の 15 個は消えていること
  fixed_chk="$(run_clean 15 \
    LANES_STRIP_ENV_FILE="$bad_path" \
    OPENAI_API_KEY="fixed-val" \
    ANTHROPIC_API_KEY="fixed-val2" \
    -- zsh -fc '
      typeset +x LANES_DEFER_CONFIG_ERROR=1
      LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
      [[ -z "${parameters[OPENAI_API_KEY]-}" && -z "${parameters[ANTHROPIC_API_KEY]-}" && -n "${LANES_CONFIG_ERROR:-}" ]] && print OK
    ' _ "$LANES_DIR")"
  [[ "$fixed_chk" == "OK" ]] || fail "[$kind] 読めないときに固定の 15 個が外れていない、または LANES_CONFIG_ERROR が入らない"

  # ランチャ以外の入口（lanes-status.sh）はその場で exit 2 で止まること（FIFO でも止まらない）
  rc2=0
  run_clean 15 LANES_STRIP_ENV_FILE="$bad_path" -- zsh -f "$LANES_DIR/lanes-status.sh" "$wt" >/dev/null 2>&1 || rc2=$?
  (( rc2 == 2 )) || fail "[$kind] lanes-status.sh が exit 2 で止まらない（rc=$rc2）"
done
chmod 600 "$unreadable" 2>/dev/null || true
pass "読めない設定（不在・フォルダ・FIFO・権限なし）は FIFO で止まらず CLI 未起動で EXIT:2 を .done に残し、固定 15 個は外す"

# ---- 5. lanes_restore_caller_auth_env での復元と、レビューにおける親の chk-run 記録の使い回し ----
restore_out="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$list1" \
  DUMMY_STRIP_A="restore-val-a" \
  _DUMMY_STRIP_2="" \
  OPENAI_API_KEY="restore-openai" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"
    DUMMY_STRIP_LAST="not-exported"
    source "$LANES_DIR/_common.sh"
    [[ -z "${parameters[DUMMY_STRIP_A]-}" && -z "${parameters[_DUMMY_STRIP_2]-}" && -z "${parameters[DUMMY_STRIP_LAST]-}" ]] || exit 1
    out="$(lanes_with_caller_auth_env python3 -I -c "import json, os; print(json.dumps({k: os.environ.get(k) for k in (\"DUMMY_STRIP_A\",\"_DUMMY_STRIP_2\",\"OPENAI_API_KEY\",\"DUMMY_STRIP_LAST\")}))")"
    # 今のシェル自身では消えたまま
    [[ -z "${parameters[DUMMY_STRIP_A]-}" ]] || exit 1
    print -r -- "$out"
  ' _ "$LANES_DIR")"
python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); assert d == {"DUMMY_STRIP_A": "restore-val-a", "_DUMMY_STRIP_2": "", "OPENAI_API_KEY": "restore-openai", "DUMMY_STRIP_LAST": None}, d' "$restore_out" \
  || fail "lanes_restore_caller_auth_env の復元結果が期待と違う: $restore_out"
pass "足した名前（空文字の export を含む）も LANES_SAVED_AUTH_ENV に控えられ、lanes_restore_caller_auth_env で戻る（非 export は戻さない）"

# test-review-reuse-launch.sh と同じ形で、足した名前がある環境で chk-run.sh → detach-run.sh → run-review.sh が記録を使い回す
# （chk-run.sh の指紋には環境変数が入るので、スタブ検証用の STUB_* も記録時とレビュー時で同じ値を渡す）
mkrepo wt-reuse; wt_r="$REPLY"
print -r -- "LANES_STRIP_ENV_FILE=\"\${LANES_STRIP_ENV_FILE:-$list1}\"" > "$T/reuse.conf"
chk_cache="$T/chk-cache/passed.tsv"
rev_child_env="$T/rev-child-env.txt"
rev_stub_cmd='python3 -I -c '\''import os; open(os.environ["STUB_ENV_OUT"],"w",encoding="utf-8").write("present" if "DUMMY_STRIP_A" in os.environ else "absent")'\'''
chk_out="$(run_clean 30 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_STRIP_A="caller-custom-secret" \
  STUB_ENV_OUT="$rev_child_env" \
  STUB_RUN="$rev_stub_cmd" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_r" 49997 "$T/chk-out" 2>&1)"
[[ "$chk_out" == *'recorded=tree '* ]] || fail "chk-run.sh が記録しない: $chk_out"

run_clean 60 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_STRIP_A="caller-custom-secret" \
  STUB_ENV_OUT="$rev_child_env" \
  STUB_RUN="$rev_stub_cmd" \
  -- zsh -fc '
    set -euo pipefail
    wt="$1"; lanes="$2"; prompt="$3"
    pid="$(zsh -f "$lanes/detach-run.sh" "$wt/logs/launch.log" zsh -f "$lanes/run-review.sh" "$wt" "$prompt" rev-strip-r1 --base origin/develop --round 1)"
    n=0
    while kill -0 "$pid" 2>/dev/null; do
      n=$(( n + 1 )); (( n <= 300 )) || exit 1
      sleep 0.1
    done
  ' _ "$wt_r" "$LANES_DIR" "$T/prompt.md"

grep -qx 'EXIT:0' "$wt_r/logs/rev-strip-r1.done" || fail "run-review.sh が EXIT:0 で終わっていない: $(< "$wt_r/logs/rev-strip-r1.done")"
grep -q '^- 必須検証: 親の chk-run の記録を使用（head ' "$wt_r/logs/rev-strip-r1.evidence.md" \
  || fail "足した環境変数があるときに親の chk-run の記録を使い回せない: $(grep '必須検証' "$wt_r/logs/rev-strip-r1.evidence.md" || true)"
[[ "$(< "$rev_child_env")" == "absent" ]] || fail "レビューの CLI スタブに DUMMY_STRIP_A が漏れている"

# 対照: レビュー起動時だけ DUMMY_STRIP_A を外すと input-changed で使い回さない
run_clean 60 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  STUB_ENV_OUT="$rev_child_env" \
  STUB_RUN="$rev_stub_cmd" \
  -- zsh -f "$LANES_DIR/run-review.sh" "$wt_r" "$T/prompt.md" rev-strip-r2 --base origin/develop --round 2 --force >/dev/null 2>&1
grep -q '親の chk-run の記録は使わない: input-changed' "$wt_r/logs/rev-strip-r2.evidence.md" \
  || fail "起動時だけ足した変数を外したのに input-changed にならない"
pass "足した名前がある環境でも、CLI の子からは消しつつ run-review.sh は親の chk-run.sh の記録を使い回す"

# ---- 6. lanes-doctor.sh の表示（件数・無視行番号・値や無視行の中身を出さない・誤設定は NG）----
# 未設定なら出さない
doc0="$(run_clean 15 -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
[[ "$doc0" != *"外す名前の一覧"* ]] || fail "LANES_STRIP_ENV_FILE 未設定なのに一覧の行を出した"

# 無視行なしの一覧ファイル
clean_list="$T/clean.list"
print -r -- $'# comment\nDUMMY_CLEAN_1\nDUMMY_CLEAN_2\n' > "$clean_list"
doc_clean="$(run_clean 15 LANES_STRIP_ENV_FILE="$clean_list" DUMMY_CLEAN_1="never-show-1" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
[[ "$doc_clean" == *"ok   外す名前の一覧: $clean_list（2 件）"* ]] || fail "無視行なしの一覧表示が期待と違う: $doc_clean"
[[ "$doc_clean" != *"無視した行"* && "$doc_clean" != *"never-show-1"* && "$doc_clean" != *"DUMMY_CLEAN_1"* ]] \
  || fail "無視行なしの一覧表示に余計な文言・値・変数名が出た: $doc_clean"
doc_quiet="$(run_clean 15 LANES_STRIP_ENV_FILE="$clean_list" -- zsh -f "$LANES_DIR/lanes-doctor.sh" --quiet 2>&1)"
[[ -z "$doc_quiet" ]] || fail "--quiet なのに成功時に出力した: $doc_quiet"

# 無視行ありの一覧ファイル（list1: 有効 3 件 = DUMMY_STRIP_A / _DUMMY_STRIP_2 / DUMMY_STRIP_LAST、無視 19 件 = 行 6〜24）
doc_ign="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$list1" \
  DUMMY_STRIP_A="never-show-secret-value" \
  -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
want_ign="ok   外す名前の一覧: $list1（3 件。無視した行 19 件: 行番号 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24）"
[[ "$doc_ign" == *"$want_ign"* ]] || fail "doctor の件数・無視行番号が期待と違う: $doc_ign"
for secret_piece in "never-show-secret-value" "DUMMY_STRIP_A" "_DUMMY_STRIP_2" "dummy_lower_case" "DUMMY_WITH_EQ" "dummy-secret-in-file" "1DUMMY_DIGIT_START" "DUMMY-HYPHEN" "DUMMY_ARR" "LANES_TEST_DUMMY_A"; do
  [[ "$doc_ign" != *"$secret_piece"* ]] || fail "doctor が値または無視した行の中身・変数名を出した: $secret_piece"
done

# 読めない設定（不在・FIFO）は doctor の LANES_CONFIG_ERROR（NG   設定の誤り: ...）で exit 2
for bad_p in "$T/no-such-strip.list" "$T/strip.fifo"; do
  drc=0
  doc_bad="$(run_clean 15 LANES_STRIP_ENV_FILE="$bad_p" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)" || drc=$?
  (( drc == 2 )) || fail "doctor が誤った LANES_STRIP_ENV_FILE で exit 2 にならない（rc=$drc）: $bad_p"
  [[ "$doc_bad" == *"NG   設定の誤り: "*"LANES_STRIP_ENV_FILE"*"$bad_p"* ]] || fail "doctor が設定の誤りの NG を出さない: $doc_bad"
done

# 作業ツリー内の python3 が LANES_PY_FIXED で渡されたとき、LANES_STRIP_ENV_FILE があっても中の python3 を動かさない
mkdir -p "$wt/.venv/bin"
venv_mark="$T/venv-ran"
print -r -- $'#!/bin/sh\n: > "'"$venv_mark"$'"\nexit 0' > "$wt/.venv/bin/python3"
chmod +x "$wt/.venv/bin/python3"
vrc=0
doc_venv="$(run_clean 15 LANES_STRIP_ENV_FILE="$clean_list" LANES_PY_FIXED="$wt/.venv/bin/python3" -- zsh -f "$LANES_DIR/lanes-doctor.sh" --quiet "$wt" 2>&1)" || vrc=$?
(( vrc == 2 )) || fail "doctor が作業ツリー内の python3 で exit 2 にならない（rc=$vrc）"
[[ ! -e "$venv_mark" ]] || fail "doctor が LANES_STRIP_ENV_FILE 読取で作業ツリー内の python3 を実行した"
rm -rf "$wt/.venv"
pass "lanes-doctor.sh は件数と無視行番号だけを表示して値・中身を出さず、読めない設定と作業ツリー内 python3 は exit 2 にする"

# ---- 7. 固定 15 個＋引き継ぎ名の先行除外（lanes.env より前）と、一覧読み取り子プロセスの空環境（/usr/bin/env -i）----
order_out="$T/order-before-lanes-env.txt"
cat > "$T/order.conf" <<EOF
print -r -- "\${parameters[OPENAI_API_KEY]-unset}:\${parameters[ANTHROPIC_BASE_URL]-unset}:\${parameters[DUMMY_PIN_EARLY]-unset}" > "$order_out"
EOF
early_chk="$(run_clean 15 \
  LANES_CONF="$T/order.conf" \
  LANES_STRIP_ENV_PINNED="DUMMY_PIN_EARLY" \
  OPENAI_API_KEY="dummy-early-oa" \
  ANTHROPIC_BASE_URL="http://127.0.0.1:9" \
  DUMMY_PIN_EARLY="dummy-early-pin" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    restored="$(lanes_with_caller_auth_env python3 -I -c "import json, os; print(json.dumps([os.environ.get(\"OPENAI_API_KEY\"), os.environ.get(\"DUMMY_PIN_EARLY\")]))")"
    print -r -- "$restored"
  ' _ "$LANES_DIR")"
[[ "$(< "$order_out")" == "unset:unset:unset" ]] \
  || fail "lanes.env（lanes.conf）を読む時点で固定 15 個または LANES_STRIP_ENV_PINNED が外れていない: $(< "$order_out")"
[[ "$early_chk" == '["dummy-early-oa", "dummy-early-pin"]' ]] \
  || fail "先行除外した変数が lanes_with_caller_auth_env で戻らない: $early_chk"

# 偽の python3（環境変数を足さない /usr/bin/perl 製）で、一覧読み取りの子プロセスに環境変数が 1 つも渡らないことを確かめる
real_py_exe="$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.executable))')"
fake_py_bin="$T/fake-py-bin"; mkdir -p "$fake_py_bin"
reader_env_dump="$T/reader-env-keys.txt"
reader_list="$T/reader-target.list"
print -r -- $'DUMMY_READER_LISTED\n' > "$reader_list"
cat > "$fake_py_bin/python3" <<EOF
#!/usr/bin/perl
use strict;
use warnings;
if (@ARGV >= 2 && \$ARGV[-2] eq 'read') {
  open(my \$eh, '>', '$reader_env_dump') or exit 1;
  for my \$k (sort keys %ENV) { print \$eh "\$k\\n"; }
  close(\$eh);
  open(my \$fh, '<', \$ARGV[-1]) or exit 1;
  local \$/;
  print <\$fh>;
  exit 0;
}
exec '$real_py_exe', @ARGV;
EOF
chmod +x "$fake_py_bin/python3"

reader_chk="$(run_clean 15 \
  PATH="$fake_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$reader_list" \
  OPENAI_API_KEY="fixed-secret-for-reader" \
  DUMMY_READER_LISTED="listed-secret-for-reader" \
  DUMMY_READER_OTHER="other-env-for-reader" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    [[ -z "${parameters[OPENAI_API_KEY]-}" && -z "${parameters[DUMMY_READER_LISTED]-}" && "${DUMMY_READER_OTHER:-}" == "other-env-for-reader" ]] && print OK
  ' _ "$LANES_DIR")"
[[ "$reader_chk" == "OK" ]] || fail "一覧読み取り後の変数状態が期待と違う: $reader_chk"
[[ -f "$reader_env_dump" ]] || fail "偽の python3 が一覧読み取りで呼ばれていない"
[[ ! -s "$reader_env_dump" ]] || fail "一覧読み取りの子プロセスに環境変数が渡っている: $(< "$reader_env_dump")"
pass "固定 15 個と引き継ぎ名は lanes.env 読込前に外れ、一覧読み取りの子プロセスには環境変数が 1 つも渡らない"

# ---- 8. LANES_STRIP_ENV_FILE は絶対パスだけを受け付ける（相対パスは実在しても設定の誤り、lanes.conf の ~/… は展開され通る）----
rel_dir="$T/rel-cwd"; mkdir -p "$rel_dir"
print -r -- 'DUMMY_REL_VAR' > "$rel_dir/rel-strip.list"
print -r -- 'DUMMY_TILDE_VAR' > "$H/tilde-strip.list"
print -r -- 'LANES_STRIP_ENV_FILE=~/tilde-strip.list' > "$T/tilde.conf"

for rel_p in "rel-strip.list" "./rel-strip.list" "../rel-cwd/rel-strip.list" "~/tilde-strip.list"; do
  # 非ランチャ入口はその場で exit 2
  rrc=0
  rel_err="$(run_clean 15 LANES_STRIP_ENV_FILE="$rel_p" -- zsh -fc '
    set -euo pipefail
    cd "$1"; LANES_DIR="$2"; source "$LANES_DIR/_common.sh"
  ' _ "$rel_dir" "$LANES_DIR" 2>&1)" || rrc=$?
  (( rrc == 2 )) || fail "相対パス ($rel_p) で _common.sh が exit 2 にならない（rc=$rrc）: $rel_err"
  [[ "$rel_err" == *"絶対パス"* ]] || fail "相対パス ($rel_p) のエラー文言に絶対パスの案内が無い: $rel_err"

  # ランチャは CLI 未起動で EXIT:2 を .done に残し、固定 15 個は外れる
  rel_stub_log="$T/rel-stub.jsonl"; rm -f "$rel_stub_log"
  rel_lbl="bad-rel-${#rel_p}"
  rm -f "$wt/logs/$rel_lbl.done"
  lrc=0
  run_clean 15 \
    LANES_STRIP_ENV_FILE="$rel_p" \
    OPENAI_API_KEY="fixed-on-rel" \
    STUB_LOG="$rel_stub_log" \
    -- zsh -fc 'cd "$1" && exec zsh -f "$2/run-impl.sh" "$3" "$4" "$5"' _ "$rel_dir" "$LANES_DIR" "$wt" "$T/prompt.md" "$rel_lbl" >/dev/null 2>&1 || lrc=$?
  (( lrc == 2 )) || fail "相対パス ($rel_p) で run-impl.sh が exit 2 にならない（rc=$lrc）"
  [[ ! -e "$rel_stub_log" ]] || fail "相対パス ($rel_p) なのに CLI スタブが起動された"
  grep -qx 'EXIT:2' "$wt/logs/$rel_lbl.done" || fail "相対パス ($rel_p) で .done に EXIT:2 が残らない"
done

# lanes.conf で引用符なしの ~/… は zsh が絶対パスへ広げるので通る
tilde_ok="$(run_clean 15 LANES_CONF="$T/tilde.conf" DUMMY_TILDE_VAR="tilde-secret" -- zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  [[ -z "${parameters[DUMMY_TILDE_VAR]-}" ]] && print OK
' _ "$LANES_DIR")"
[[ "$tilde_ok" == "OK" ]] || fail "lanes.conf の ~/… が絶対パスに展開されて有効にならない: $tilde_ok"
pass "LANES_STRIP_ENV_FILE は相対パスを実在ファイルでも設定の誤り（exit 2）とし、lanes.conf の ~/… 展開は通す"

# ---- 9. レビュー入口（run-review.sh）から振り分け先へ外した名前を引き継ぐ（途中で一覧が空になっても漏れない）----
# LANES_STRIP_ENV_PINNED の単体検査: 有効名は外し、不正名・守る名前・設定キーは無視し、LANES_STRIP_ENV_PINNED 自身も消す
pin_unit="$(run_clean 15 \
  LANES_STRIP_ENV_PINNED="DUMMY_PIN_VALID bad-name lower_pin PATH HOME LANES_TOOLS CODEX_MODEL GEMINI_EFFORT" \
  DUMMY_PIN_VALID="secret-pin" \
  CODEX_MODEL="my-codex-model" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    [[ -z "${parameters[DUMMY_PIN_VALID]-}" && -z "${parameters[LANES_STRIP_ENV_PINNED]-}" ]] || exit 1
    [[ "${CODEX_MODEL:-}" == "my-codex-model" && "${GEMINI_EFFORT:-}" == "high" && -n "$PATH" && -n "$HOME" && -n "$LANES_TOOLS" ]] || exit 1
    print OK
  ' _ "$LANES_DIR")"
[[ "$pin_unit" == "OK" ]] || fail "LANES_STRIP_ENV_PINNED の単体検査が期待と違う: $pin_unit"

# 1 回目（run-review.sh の読み込み）の直後に一覧ファイルを空にする python3 ラッパで、振り分け先のレビュー CLI に漏れないことを確かめる
mkrepo wt-pin; wt_pin="$REPLY"
pin_list="$T/pin-once.list"
print -r -- 'DUMMY_PIN_ONCE' > "$pin_list"
pin_py_bin="$T/pin-py-bin"; mkdir -p "$pin_py_bin"
cat > "$pin_py_bin/python3" <<EOF
#!/usr/bin/perl
use strict;
use warnings;
if (@ARGV >= 2 && \$ARGV[-2] eq 'read' && \$ARGV[-1] eq '$pin_list') {
  open(my \$fh, '<', '$pin_list') or exit 1;
  local \$/;
  my \$content = <\$fh>;
  close(\$fh);
  if (length(\$content) > 0) {
    open(my \$wh, '>', '$pin_list') or exit 1;
    close(\$wh);
  }
  print \$content;
  exit 0;
}
exec '$real_py_exe', @ARGV;
EOF
chmod +x "$pin_py_bin/python3"

pin_chk_cache="$T/pin-chk-cache/passed.tsv"
pin_child_env="$T/pin-child-env.json"
pin_stub_cmd='python3 -I -c '\''import json, os; open(os.environ["STUB_ENV_OUT"],"w",encoding="utf-8").write(json.dumps({"secret": ("DUMMY_PIN_ONCE" in os.environ), "pinned_var": ("LANES_STRIP_ENV_PINNED" in os.environ)}))'\'''

pin_chk_out="$(run_clean 30 \
  PATH="$pin_py_bin:$clean_path" \
  CHK_CACHE="$pin_chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_PIN_ONCE="secret-value-across-exec" \
  STUB_ENV_OUT="$pin_child_env" \
  STUB_RUN="$pin_stub_cmd" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_pin" 49997 "$T/pin-chk-out" 2>&1)"
[[ "$pin_chk_out" == *'recorded=tree '* ]] || fail "引き継ぎ検証用の chk-run.sh が記録しない: $pin_chk_out"

run_clean 60 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$pin_list" \
  CHK_CACHE="$pin_chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_PIN_ONCE="secret-value-across-exec" \
  STUB_ENV_OUT="$pin_child_env" \
  STUB_RUN="$pin_stub_cmd" \
  -- zsh -f "$LANES_DIR/run-review.sh" "$wt_pin" "$T/prompt.md" rev-pin-r1 --base origin/develop --round 1 >/dev/null 2>&1

[[ ! -s "$pin_list" ]] || fail "検証用意の誤り: 一覧ファイルが入口読取後に空になっていない"
grep -qx 'EXIT:0' "$wt_pin/logs/rev-pin-r1.done" || fail "引き継ぎ検証の run-review.sh が EXIT:0 でない: $(< "$wt_pin/logs/rev-pin-r1.done")"
grep -q '^- 必須検証: 親の chk-run の記録を使用（head ' "$wt_pin/logs/rev-pin-r1.evidence.md" \
  || fail "LANES_STRIP_ENV_PINNED 引き継ぎ時に親の chk-run 記録を使い回せない: $(grep '必須検証' "$wt_pin/logs/rev-pin-r1.evidence.md" || true)"
python3 -I -c 'import json, sys; d = json.loads(open(sys.argv[1], encoding="utf-8").read()); assert d == {"secret": False, "pinned_var": False}, d' "$pin_child_env" \
  || fail "一覧が空になった後に振り分け先のレビュー CLI へ秘密または LANES_STRIP_ENV_PINNED が漏れた: $(< "$pin_child_env")"
pass "レビュー入口（run-review.sh）の後で一覧ファイルが空になっても、外した名前は振り分け先の CLI へ渡らず chk-run 記録も使い回せる"

# ---- 10. lanes-doctor.sh は一覧を 1 回だけ読み、読めないときはログイン確認 CLI を 1 回も呼ばない ----
doc_cli_log="$T/doc-bad-cli.jsonl"
no_agy_stub="$T/no-agy-stub"; mkdir -p "$no_agy_stub"
for t in claude codex; do ln -s "$STUBS/$t" "$no_agy_stub/$t"; done
for bad_doc_p in "$T/no-such-strip.list" "$T/strip.fifo" "rel-strip.list"; do
  rm -f "$doc_cli_log"
  drc=0
  doc_no_cli="$(run_clean 15 \
    PATH="$no_agy_stub:$base_bin:/usr/bin:/bin" \
    LANES_TOOLS="claude codex gemini" \
    GEMINI_BIN="$T/no-such-agy" \
    LANES_STRIP_ENV_FILE="$bad_doc_p" \
    DUMMY_STRIP_A="must-not-pass-to-auth-cli" \
    STUB_LOG="$doc_cli_log" \
    -- zsh -fc 'cd "$1" && exec zsh -f "$2/lanes-doctor.sh"' _ "$rel_dir" "$LANES_DIR" 2>&1)" || drc=$?
  (( drc == 2 )) || fail "doctor が $bad_doc_p で exit 2 にならない（rc=$drc）"
  [[ ! -e "$doc_cli_log" ]] || fail "一覧を読めない（$bad_doc_p）のに doctor が CLI を呼んだ: $(< "$doc_cli_log")"
  [[ "$doc_no_cli" == *"NG   設定の誤り: "*"LANES_STRIP_ENV_FILE"* ]] || fail "doctor が設定の誤りを表に出さない（$bad_doc_p）: $doc_no_cli"
  [[ "$doc_no_cli" == *"NG   gemini: agy が見つからない"* ]] || fail "一覧読取失敗時に静的なファイル有無点検を続けていない: $doc_no_cli"
done

# 正常時は source 時の 1 回だけ読むこと（2 回読み直さない）
doc_count_file="$T/doc-read-count.txt"
count_py_bin="$T/count-py-bin"; mkdir -p "$count_py_bin"
cat > "$count_py_bin/python3" <<EOF
#!/usr/bin/perl
use strict;
use warnings;
if (@ARGV >= 2 && \$ARGV[-2] eq 'read' && \$ARGV[-1] eq '$clean_list') {
  open(my \$ch, '>>', '$doc_count_file') or exit 1;
  print \$ch "1\\n";
  close(\$ch);
}
exec '$real_py_exe', @ARGV;
EOF
chmod +x "$count_py_bin/python3"
rm -f "$doc_count_file"
doc_once="$(run_clean 15 \
  PATH="$count_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$clean_list" \
  -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
[[ "$doc_once" == *"ok   外す名前の一覧: $clean_list（2 件）"* ]] || fail "doctor の 1 回読取時の ok 表示が期待と違う: $doc_once"
[[ "$(wc -l < "$doc_count_file" | tr -d ' ')" == "1" ]] || fail "doctor が一覧ファイルを 1 回でなく複数回読んだ: $(wc -l < "$doc_count_file")"
pass "lanes-doctor.sh は一覧を source 時に 1 回だけ読み、読めないときは CLI を 1 回も呼ばず静的点検だけ続けて exit 2 で終わる"

# ---- 11. chk-run.sh は一覧を扱わず（--query が一覧の有無・相対パス・不在に左右されない）、975 行の監督役読込失敗で止まる ----
mkrepo wt-chk-skip; wt_cs="$REPLY"
cs_cache="$T/cs-cache/passed.tsv"
cs_env_check="$T/cs-check-env.txt"
cs_out="$(run_clean 30 \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_STRIP_A="present-in-chk" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-out" 2>&1)"
[[ "$cs_out" == *'recorded=tree '* ]] || fail "chk-run.sh 基準記録に失敗: $cs_out"

print -r -- 'LANES_STRIP_ENV_FILE="rel-in-conf.list"' > "$T/cs-rel.conf"
print -r -- "LANES_STRIP_ENV_FILE=\"$T/no-such-in-conf.list\"" > "$T/cs-missing.conf"
print -r -- "LANES_STRIP_ENV_FILE=\"$T/strip.fifo\"" > "$T/cs-fifo.conf"

for q_env in \
  "LANES_STRIP_ENV_FILE=$clean_list" \
  "LANES_STRIP_ENV_FILE=relative-strip.list" \
  "LANES_STRIP_ENV_FILE=$T/no-such-strip.list"; do
  q_out="$(run_clean 15 \
    "$q_env" \
    CHK_CACHE="$cs_cache" \
    LANES_CHECK_CMD="/usr/bin/true" \
    DUMMY_STRIP_A="present-in-chk" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" || fail "chk-run.sh --query が $q_env で失敗: $q_out"
  [[ "$q_out" == reuse=yes* ]] || fail "chk-run.sh --query が $q_env で reuse=yes にならない: $q_out"
done

# LANES_CONF は確認の指紋に入るので、同じ LANES_CONF で先に記録を取ってから --query で reuse=yes を確かめる
for cs_conf in "$T/cs-rel.conf" "$T/cs-missing.conf" "$T/cs-fifo.conf"; do
  cs_conf_out="$(run_clean 30 \
    LANES_CONF="$cs_conf" \
    CHK_CACHE="$cs_cache" \
    LANES_CHECK_CMD="/usr/bin/true" \
    DUMMY_STRIP_A="present-in-chk" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-out" 2>&1)" \
    || fail "chk-run.sh 記録が LANES_CONF=$cs_conf で失敗: $cs_conf_out"
  [[ "$cs_conf_out" == *'recorded=tree '* ]] || fail "chk-run.sh が LANES_CONF=$cs_conf で記録しない: $cs_conf_out"
  q_out="$(run_clean 15 \
    LANES_CONF="$cs_conf" \
    CHK_CACHE="$cs_cache" \
    LANES_CHECK_CMD="/usr/bin/true" \
    DUMMY_STRIP_A="present-in-chk" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" \
    || fail "chk-run.sh --query が LANES_CONF=$cs_conf で失敗: $q_out"
  [[ "$q_out" == reuse=yes* ]] || fail "chk-run.sh --query が LANES_CONF=$cs_conf で reuse=yes にならない: $q_out"
done

# 本実行でも相対パス設定で止まらず、確認コマンドに DUMMY_STRIP_A は残り LANES_STRIP_ENV_FILE は渡らない
run_clean 30 \
  LANES_CONF="$T/cs-rel.conf" \
  LANES_STRIP_ENV_FILE="relative-strip.list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="python3 -I -c 'import json, os; open(\"$cs_env_check\",\"w\").write(json.dumps([\"DUMMY_STRIP_A\" in os.environ, \"LANES_STRIP_ENV_FILE\" in os.environ]))'" \
  DUMMY_STRIP_A="present-in-chk" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-out2" --force >/dev/null 2>&1 \
  || fail "chk-run.sh 本実行が相対パス LANES_STRIP_ENV_FILE で失敗した"
[[ "$(< "$cs_env_check")" == "[true, false]" ]] || fail "chk-run.sh 確認コマンドの環境変数が期待と違う: $(< "$cs_env_check")"

# 外部から export された LANES_STRIP_ENV_SKIP=1 は _common.sh で効かないこと
skip_spoof_rc=0
run_clean 15 \
  LANES_STRIP_ENV_SKIP=1 \
  LANES_STRIP_ENV_FILE="relative-strip.list" \
  -- zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"' _ "$LANES_DIR" >/dev/null 2>&1 || skip_spoof_rc=$?
(( skip_spoof_rc == 2 )) || fail "外部から export した LANES_STRIP_ENV_SKIP=1 で一覧検査が飛ばされた（rc=$skip_spoof_rc）"

# chk-run.sh の 975 行付近（LANES_PROCESS_GUARD 読込）で空または失敗のときに確認コマンドを素通りせず止まること
broken_lanes="$T/broken-lanes"; mkdir -p "$broken_lanes"
cp "$LANES_DIR/chk-run.sh" "$LANES_DIR/lanes.env" "$broken_lanes/"
cat "$LANES_DIR/_common.sh" > "$broken_lanes/_common.sh"
print -r -- '[[ -z "${BREAK_GUARD:-}" ]] || LANES_PROCESS_GUARD=""' >> "$broken_lanes/_common.sh"
guard_ran="$T/guard-check-ran"
grc=0
guard_err="$(run_clean 20 \
  BREAK_GUARD=1 \
  CHK_CACHE="$T/guard-cache/passed.tsv" \
  LANES_CHECK_CMD="touch $guard_ran" \
  -- bash "$broken_lanes/chk-run.sh" "$wt_cs" 49997 "$T/guard-out" --force 2>&1)" || grc=$?
(( grc != 0 )) || fail "LANES_PROCESS_GUARD が空なのに chk-run.sh が成功終了した: $guard_err"
[[ ! -e "$guard_ran" ]] || fail "LANES_PROCESS_GUARD が空なのに確認コマンドが実行された"
pass "chk-run.sh は一覧の有無・相対パス・不在に左右されず、外部 export の SKIP 印は無効で、監督役読込失敗時は停止する"

# ---- 12. キットの設定キー（lanes.env の既定値キー）は一覧に書いても外さず、doctor に行番号を出す ----
cfg_list="$T/cfg-keys.list"
cat > "$cfg_list" <<'EOF'
CLAUDE_MODEL
CODEX_MODEL
GEMINI_EFFORT
CODEX_IMPL_SANDBOX
CLAUDE_REVIEW_TOOLS
GEMINI_REVIEW_DENY
OPENAI_API_KEY
DUMMY_CFG_CUSTOM
EOF

cfg_chk="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$cfg_list" \
  CLAUDE_MODEL="custom-claude-m" \
  OPENAI_API_KEY="fixed-still-unset" \
  DUMMY_CFG_CUSTOM="custom-still-unset" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    # set -u の下で CODEX_MODEL（既定の空）を含む設定キーが未定義エラーにならないこと
    [[ "$CLAUDE_MODEL" == "custom-claude-m" && "${parameters[CODEX_MODEL]-}" == scalar* && "$CODEX_MODEL" == "" ]] || exit 1
    [[ "$GEMINI_EFFORT" == "high" && "$CODEX_IMPL_SANDBOX" == "workspace-write" && -n "$CLAUDE_REVIEW_TOOLS" ]] || exit 1
    [[ -z "${parameters[OPENAI_API_KEY]-}" && -z "${parameters[DUMMY_CFG_CUSTOM]-}" ]] || exit 1
    print OK
  ' _ "$LANES_DIR")"
[[ "$cfg_chk" == "OK" ]] || fail "設定キーを一覧に書いたときの変数状態が期待と違う: $cfg_chk"

# run-codex.sh --dry-run が一覧に CODEX_MODEL / CODEX_EFFORT 等があっても未定義変数で落ちないこと
run_clean 15 \
  LANES_STRIP_ENV_FILE="$cfg_list" \
  -- zsh -f "$LANES_DIR/run-codex.sh" "$wt" "$T/prompt.md" cfg-codex-dry --dry-run >/dev/null 2>&1 \
  || fail "一覧に CODEX_MODEL があるとき run-codex.sh --dry-run が失敗した"

doc_cfg="$(run_clean 15 LANES_STRIP_ENV_FILE="$cfg_list" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
[[ "$doc_cfg" == *"ok   外す名前の一覧: $cfg_list（2 件。無視した行 6 件: 行番号 1, 2, 3, 4, 5, 6）"* ]] \
  || fail "doctor が設定キーを無視した行として行番号表示しない: $doc_cfg"
pass "lanes.env の設定キーは一覧に書いても外さず無視行番号を出し、固定 15 個は従来どおり外す"

print -r -- "PASS: $count 件 / EXIT:0"
