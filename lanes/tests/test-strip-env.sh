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

print -r -- "PASS: $count 件 / EXIT:0"
