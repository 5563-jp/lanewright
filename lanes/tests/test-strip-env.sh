#!/bin/zsh -f
# LANES_STRIP_ENV_FILE（起動時に外す環境変数名の一覧ファイル）と chk-run.sh 共通除外・非復元のテスト（Issue #105・#114）。
# env -i の隔離環境の下で、ダミーの名前と作り物の値だけを使って確かめる（本物の CLI・ネットワークには触らない）。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T_ROOT="$(mktemp -d "${scratch_base%/}/test-strip-env.XXXXXX")"; T_ROOT="${T_ROOT:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T_ROOT"' EXIT
# 一時フォルダ名にシングルクォートと空白を含め、生成コードやコマンドへのパス直埋め込みが無いことも全節を通して確かめる
T="$T_ROOT/dir with 'quote'"
mkdir -p "$T"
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
PY_BIN="$base_bin/python3"
GIT_BIN="$base_bin/git"
stub_bin="$T/stub-bin"; mkdir -p "$stub_bin"
for t in claude codex agy; do ln -s "$STUBS/$t" "$stub_bin/$t"; done
clean_path="$stub_bin:$base_bin:/usr/bin:/bin"

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# 設定ファイルに LANES_STRIP_ENV_FILE の既定値（環境変数未指定時）を安全にクォートして書く
write_strip_default_conf() {   # <conf_path> <list_path>
  print -r -- "[[ -n \"\${LANES_STRIP_ENV_FILE:-}\" ]] || LANES_STRIP_ENV_FILE=${(qq)2}" > "$1"
}
# 設定ファイルに LANES_STRIP_ENV_FILE の固定値を安全にクォートして書く
write_strip_fixed_conf() {   # <conf_path> <list_path>
  print -r -- "LANES_STRIP_ENV_FILE=${(qq)2}" > "$1"
}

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
  "$GIT_BIN" init -q -b main "$base"; lanes_test_assert_repo "$base"
  print -r -- 'logs/' > "$base/.gitignore"
  print -r -- 'hello' > "$base/README.txt"
  "$GIT_BIN" -C "$base" add -A
  "$GIT_BIN" -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
  "$GIT_BIN" -C "$base" worktree add -q -b "feat/$1" "$wt"
  "$GIT_BIN" -C "$wt" update-ref refs/remotes/origin/develop HEAD
  print -r -- 'change' > "$wt/README.txt"; "$GIT_BIN" -C "$wt" add -A
  "$GIT_BIN" -C "$wt" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'feat: 変更'
  REPLY="$wt"
}
print -r -- 'テスト用の指示書。' > "$T/prompt.md"

# ---- 1. 一覧の名前・固定の名前・一覧に無い名前・コメント・空白・不正行・守る名前 ----
list1="$T/strip1.list"
mark_inj="$T/injected"
"$PY_BIN" -I - "$list1" <<'PY'
import sys
path = sys.argv[1]
# CRLF・インラインコメント・前後タブ・空行・不正行・NUL バイト・守る名前・重複・末尾改行なしを含める（パスは埋め込まず環境変数参照）
data = (
    b"# 1: comment\n"
    b"\n"
    b"  \t  \r\n"
    b"  DUMMY_STRIP_A   # 4: inline comment and CRLF\r\n"
    b"\t_DUMMY_STRIP_2\t\n"
    b"dummy_lower_case\n"
    b"DUMMY_WITH_EQ=dummy-secret-in-file\n"
    b"1DUMMY_DIGIT_START\n"
    b"DUMMY-HYPHEN\n"
    b'DUMMY_ARR[$(: > "$TEST_INJ_MARK")]\n'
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
  TEST_INJ_MARK="$mark_inj" \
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
write_strip_default_conf "$T/strip.conf" "$conf_strip"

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
"$PY_BIN" -I - "$child_env_report" <<'PY' || fail "CLI の子プロセスの環境変数の有無が期待と違う: $(< "$child_env_report")"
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

# ---- 4. 不在・フォルダ・FIFO・大きすぎるファイル（> 64 KiB）・読めないとき: CLI 未起動で EXIT:2 を .done に残し、固定 15 個は外れる ----
mkfifo "$T/strip.fifo"
mkdir -p "$T/strip.dir"
unreadable="$T/strip.noperm"
print -r -- 'DUMMY_STRIP_A' > "$unreadable"
chmod 000 "$unreadable"
exact_64k="$T/strip-64k.list"
over_64k="$T/strip-64k-plus1.list"
over_64k_utf8="$T/strip-64k-utf8.list"
"$PY_BIN" -I - "$exact_64k" "$over_64k" "$over_64k_utf8" <<'PY'
import sys
p_exact, p_over, p_utf8 = sys.argv[1:4]
head = b"DUMMY_64K_EXACT\n#"
open(p_exact, "wb").write(head + b"x" * (65536 - len(head) - 1) + b"\n")
open(p_over, "wb").write(head + b"x" * (65537 - len(head) - 1) + b"\n")
# 文字数は 23000 未満だがバイト数が 65536 を超える UTF-8 ファイル
open(p_utf8, "wb").write(b"DUMMY_64K_UTF8\n#" + ("\u3042" * 22000).encode("utf-8") + b"\n")
PY
ln -s "$exact_64k" "$T/strip-64k-sym.list"

# 64 KiB ちょうど（および通常ファイルへの symlink）は読めて外れること
exact_chk="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$T/strip-64k-sym.list" \
  DUMMY_64K_EXACT="val-64k" \
  -- zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; [[ -z "${parameters[DUMMY_64K_EXACT]-}" ]] && print OK' _ "$LANES_DIR")"
[[ "$exact_chk" == "OK" ]] || fail "64 KiB ちょうど（symlink 経由）の一覧ファイルが読めない: $exact_chk"

typeset -a bad_cases
bad_cases=(
  "missing:$T/no-such-strip.list"
  "dir:$T/strip.dir"
  "fifo:$T/strip.fifo"
  "over64k:$over_64k"
  "over64kutf8:$over_64k_utf8"
)
# root 以外なら chmod 000 で読み取り不可も確かめる
if [[ ! -r "$unreadable" ]]; then bad_cases+=("noperm:$unreadable"); fi

for spec in "${bad_cases[@]}"; do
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
pass "64 KiB 以下（リンク含む）は読め、不在・フォルダ・FIFO・64 KiB 超過・権限なしは待たずに CLI 未起動で EXIT:2 を残し固定 15 個は外す"

# ---- 5. 復元関数・控えを持たず（値を戻さない）、レビューにおける親の chk-run 記録の使い回し ----
no_restore_out="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$list1" \
  DUMMY_STRIP_A="restore-val-a" \
  _DUMMY_STRIP_2="" \
  OPENAI_API_KEY="restore-openai" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"
    DUMMY_STRIP_LAST="not-exported"
    source "$LANES_DIR/_common.sh"
    [[ -z "${parameters[DUMMY_STRIP_A]-}" && -z "${parameters[_DUMMY_STRIP_2]-}" && -z "${parameters[DUMMY_STRIP_LAST]-}" && -z "${parameters[OPENAI_API_KEY]-}" ]] || exit 1
    (( ! ${+functions[lanes_restore_caller_auth_env]} && ! ${+functions[lanes_with_caller_auth_env]} )) || exit 1
    [[ -z "${parameters[LANES_SAVED_AUTH_ENV]-}" ]] || exit 1
    print -r -- "OK"
  ' _ "$LANES_DIR")"
[[ "$no_restore_out" == "OK" ]] || fail "外した値の控えまたは復元関数が残っている: $no_restore_out"
pass "外した名前は LANES_SAVED_AUTH_ENV に控えられず、復元関数（lanes_restore_caller_auth_env / lanes_with_caller_auth_env）も無い"

# test-review-reuse-launch.sh と同じ形で、足した名前がある環境で chk-run.sh → detach-run.sh → run-review.sh が値を戻さずに記録を使い回す
mkrepo wt-reuse; wt_r="$REPLY"
write_strip_default_conf "$T/reuse.conf" "$list1"
chk_cache="$T/chk-cache/passed.tsv"
rev_child_env="$T/rev-child-env.txt"
rev_stub_cmd='python3 -I -c '\''import os; open(os.environ["STUB_ENV_OUT"],"w",encoding="utf-8").write("present" if ("DUMMY_STRIP_A" in os.environ or "OPENAI_API_KEY" in os.environ) else "absent")'\'''
chk_out="$(run_clean 30 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  OPENAI_API_KEY="caller-fixed-secret" \
  DUMMY_STRIP_A="caller-custom-secret" \
  DUMMY_UNLISTED="caller-unlisted-1" \
  STUB_ENV_OUT="$rev_child_env" \
  STUB_RUN="$rev_stub_cmd" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_r" 49997 "$T/chk-out" 2>&1)"
[[ "$chk_out" == *'recorded=tree '* ]] || fail "chk-run.sh が記録しない: $chk_out"

run_clean 60 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  OPENAI_API_KEY="caller-fixed-secret" \
  DUMMY_STRIP_A="caller-custom-secret" \
  DUMMY_UNLISTED="caller-unlisted-1" \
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
[[ "$(< "$rev_child_env")" == "absent" ]] || fail "レビューの CLI スタブに DUMMY_STRIP_A または OPENAI_API_KEY が漏れている"

# レビュー起動時に外す対象の変数（OPENAI_API_KEY・DUMMY_STRIP_A）を外して呼んでも、chk-run.sh 側も外して記録しているため reuse=yes のまま合う
run_clean 60 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_UNLISTED="caller-unlisted-1" \
  STUB_ENV_OUT="$rev_child_env" \
  STUB_RUN="$rev_stub_cmd" \
  -- zsh -f "$LANES_DIR/run-review.sh" "$wt_r" "$T/prompt.md" rev-strip-r2 --base origin/develop --round 2 --force >/dev/null 2>&1
grep -q '^- 必須検証: 親の chk-run の記録を使用（head ' "$wt_r/logs/rev-strip-r2.evidence.md" \
  || fail "外す対象の変数を外した環境から run-review.sh を呼んだのに親の記録を使い回せない: $(grep '必須検証' "$wt_r/logs/rev-strip-r2.evidence.md" || true)"

# 対照: 外す対象でない環境変数（DUMMY_UNLISTED）の値を変えると input-changed で使い回さない
run_clean 60 \
  LANES_CONF="$T/reuse.conf" \
  CHK_CACHE="$chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_UNLISTED="caller-unlisted-changed" \
  STUB_ENV_OUT="$rev_child_env" \
  STUB_RUN="$rev_stub_cmd" \
  -- zsh -f "$LANES_DIR/run-review.sh" "$wt_r" "$T/prompt.md" rev-strip-r3 --base origin/develop --round 3 --force >/dev/null 2>&1
grep -q '親の chk-run の記録は使わない: input-changed' "$wt_r/logs/rev-strip-r3.evidence.md" \
  || fail "外す対象でない変数を変えたのに input-changed にならない"
pass "chk-run.sh と run-review.sh の双方が同じ名前を外し、値を戻さずに親の chk-run.sh の記録を使い回す"

# ---- 6. lanes-doctor.sh の表示（件数・無視行番号・値や無視行の中身を出さない・誤設定は NG）----
doc0="$(run_clean 15 -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
[[ "$doc0" != *"外す名前の一覧"* ]] || fail "LANES_STRIP_ENV_FILE 未設定なのに一覧の行を出した"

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

# 読めない設定（不在・FIFO・64 KiB 超過）は doctor の LANES_CONFIG_ERROR（NG   設定の誤り: ...）で exit 2
for bad_p in "$T/no-such-strip.list" "$T/strip.fifo" "$over_64k"; do
  drc=0
  doc_bad="$(run_clean 15 LANES_STRIP_ENV_FILE="$bad_p" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)" || drc=$?
  (( drc == 2 )) || fail "doctor が誤った LANES_STRIP_ENV_FILE で exit 2 にならない（rc=$drc）: $bad_p"
  [[ "$doc_bad" == *"NG   設定の誤り: "*"LANES_STRIP_ENV_FILE"*"$bad_p"* ]] || fail "doctor が設定の誤りの NG を出さない: $doc_bad"
done

# 作業ツリー内の python3 が LANES_PY_FIXED で渡されたとき、中の python3 を動かさない（コード固定・スクリプト自身の場所へ印を書く）
mkdir -p "$wt/.venv/bin"
cat > "$wt/.venv/bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
if (open(my $fh, '>', dirname($0) . "/venv-ran")) { close($fh); }
exit 0;
EOF
chmod +x "$wt/.venv/bin/python3"
vrc=0
doc_venv="$(run_clean 15 LANES_STRIP_ENV_FILE="$clean_list" LANES_PY_FIXED="$wt/.venv/bin/python3" -- zsh -f "$LANES_DIR/lanes-doctor.sh" --quiet "$wt" 2>&1)" || vrc=$?
(( vrc == 2 )) || fail "doctor が作業ツリー内の python3 で exit 2 にならない（rc=$vrc）"
[[ ! -e "$wt/.venv/bin/venv-ran" ]] || fail "doctor が作業ツリー内の python3 を実行した"
rm -rf "$wt/.venv"
pass "lanes-doctor.sh は件数と無視行番号だけを表示して値・中身を出さず、読めない設定と作業ツリー内 python3 は exit 2 にする"

# ---- 7. 先行除外（lanes.env より前）・一覧読み取りが python3 を起動しないこと・doctor の python3 不在経路での除外 ----
order_out="$T/order-before-lanes-env.txt"
cat > "$T/order.conf" <<'EOF'
print -r -- "${parameters[OPENAI_API_KEY]-unset}:${parameters[ANTHROPIC_BASE_URL]-unset}:${parameters[DUMMY_PIN_EARLY]-unset}" > "$ORDER_OUT"
EOF
early_chk="$(run_clean 15 \
  ORDER_OUT="$order_out" \
  LANES_CONF="$T/order.conf" \
  LANES_STRIP_ENV_PINNED="DUMMY_PIN_EARLY" \
  OPENAI_API_KEY="dummy-early-oa" \
  ANTHROPIC_BASE_URL="http://127.0.0.1:9" \
  DUMMY_PIN_EARLY="dummy-early-pin" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    [[ -z "${parameters[OPENAI_API_KEY]-}" && -z "${parameters[ANTHROPIC_BASE_URL]-}" && -z "${parameters[DUMMY_PIN_EARLY]-}" ]] && print -r -- "OK"
  ' _ "$LANES_DIR")"
[[ "$(< "$order_out")" == "unset:unset:unset" ]] \
  || fail "lanes.env（lanes.conf）を読む時点で固定 15 個または LANES_STRIP_ENV_PINNED が外れていない: $(< "$order_out")"
[[ "$early_chk" == "OK" ]] \
  || fail "先行除外した変数が _common.sh 読み込み後に残っている: $early_chk"

# 一覧の読み取りが python3 を起動しないこと（env -i でも印を残せるよう、スクリプト自身の場所へ書く固定コードで確かめる）
# あわせて、sys.executable に自身を返し read に対して空出力で exit 0 する偽 python3 が PATH 先頭にあっても、同じ名前が確実に外れることを確かめる
real_py_exe="$("$PY_BIN" -I -c 'import os, sys; print(os.path.realpath(sys.executable))')"
fake_py_bin="$T/fake-py-bin"; mkdir -p "$fake_py_bin"
ln -s "$real_py_exe" "$fake_py_bin/real-python3"
reader_list="$T/reader-target.list"
print -r -- $'DUMMY_READER_LISTED\n' > "$reader_list"
ln -s "$reader_list" "$fake_py_bin/target-list"
cat > "$fake_py_bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
my $dir = dirname($0);
if (open(my $mh, '>>', "$dir/called.log")) {
  print $mh join(" ", @ARGV), "\n";
  close($mh);
}
my $target = readlink("$dir/target-list");
if ((@ARGV >= 2 && $ARGV[-2] eq 'read')
    || (defined($target) && grep { $_ eq $target } @ARGV)) {
  # もし python3 で一覧を読んでいたら印を残したうえで空出力を返して除外漏れを起こさせる罠
  if (open(my $sh, '>>', "$dir/strip-read.log")) {
    print $sh join(" ", @ARGV), "\n";
    close($sh);
  }
  exit 0;
}
if (@ARGV == 3 && $ARGV[0] eq '-I' && $ARGV[1] eq '-c' && $ARGV[2] eq 'import sys; print(sys.executable)') {
  print((abs_path($0) // $0), "\n");
  exit 0;
}
exec "$dir/real-python3", @ARGV;
die "exec failed: $!";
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
[[ "$reader_chk" == "OK" ]] || fail "一覧読み取り後の変数状態が期待と違う（空出力ラッパに騙された可能性）: $reader_chk"
[[ ! -e "$fake_py_bin/called.log" ]] || fail "_common.sh の読み込み・一覧読み取りで python3 が起動された: $(< "$fake_py_bin/called.log")"

# ランチャ本実行でも、read に空出力を返す偽 python3 ラッパや作業ツリー内 .venv/bin/python3 に左右されず同じ名前が外れること
# （stubs/claude 自身の #!/usr/bin/env python3 が .venv/bin/python3 を拾わないよう、python3 を使わない固定 Perl スタブを CLAUDE_BIN に渡す）
nopy_claude_stub="$T/nopy-claude-stub"
cat > "$nopy_claude_stub" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
if (@ARGV >= 2 && $ARGV[0] eq 'auth' && $ARGV[1] eq 'status') {
  print qq({"loggedIn":true,"authMethod":"claude.ai"}\n);
  exit 0;
}
if (grep { $_ eq '-p' || $_ eq '--print' } @ARGV) {
  local $/; my $_in = <STDIN>;
  if (defined $ENV{STUB_ENV_OUT}) {
    if (open(my $oh, '>', $ENV{STUB_ENV_OUT})) {
      my $a = exists($ENV{DUMMY_READER_LISTED}) ? 'true' : 'false';
      my $b = exists($ENV{OPENAI_API_KEY}) ? 'true' : 'false';
      print $oh "[$a, $b]";
      close($oh);
    }
  }
  print qq({"type":"system","subtype":"init"}\n);
  print qq({"type":"result","result":"完了。\\n\\nVERDICT: CLEAN","is_error":false,"num_turns":1}\n);
  exit 0;
}
exit 0;
EOF
chmod +x "$nopy_claude_stub"

mkdir -p "$wt/.venv/bin"
ln -s "$reader_list" "$wt/.venv/bin/target-list"
cat > "$wt/.venv/bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
my $dir = dirname($0);
my $target = readlink("$dir/target-list");
if ((@ARGV >= 2 && $ARGV[-2] eq 'read')
    || (defined($target) && grep { $_ eq $target } @ARGV)) {
  if (open(my $fh, '>>', "$dir/venv-strip-read.log")) {
    print $fh join(" ", @ARGV), "\n";
    close($fh);
  }
  exit 0;
}
exit 0;
EOF
chmod +x "$wt/.venv/bin/python3"
rm -f "$fake_py_bin/strip-read.log"
wrap_child_env="$T/wrap-child-env.txt"
run_clean 30 \
  PATH="$wt/.venv/bin:$fake_py_bin:$clean_path" \
  LANES_TOOLS="claude" \
  CLAUDE_BIN="$nopy_claude_stub" \
  LANES_STRIP_ENV_FILE="$reader_list" \
  DUMMY_READER_LISTED="must-be-stripped" \
  OPENAI_API_KEY="must-be-stripped-fixed" \
  STUB_ENV_OUT="$wrap_child_env" \
  -- zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" impl-wrap-1 >/dev/null 2>&1
[[ ! -e "$wt/.venv/bin/venv-strip-read.log" ]] || fail "run-impl.sh の一覧読み取りが作業ツリー内の .venv/bin/python3 を起動した"
[[ ! -e "$fake_py_bin/strip-read.log" ]] || fail "run-impl.sh の一覧読み取りが外の python3 を起動した"
[[ "$(< "$wrap_child_env")" == "[false, false]" ]] || fail "空出力ラッパや作業ツリー内 python3 があるときに CLI へ変数が残った: $(< "$wrap_child_env")"
rm -rf "$wt/.venv"

# python3 が PATH に一切無い環境でも、lanes-doctor.sh（および実行不可 LANES_PY_FIXED 指定時）が設定を読む前に固定名・引き継ぎ名を外し、
# 設定読込直後に一覧の追加名も外して後段の git 等へ渡さないこと
nopy_bin="$T/nopy-bin"; mkdir -p "$nopy_bin"
ln -s "$base_bin/zsh" "$nopy_bin/zsh"
ln -s "$GIT_BIN" "$nopy_bin/real-git"
ln -s "$nopy_claude_stub" "$nopy_bin/claude"
cat > "$nopy_bin/git" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
my $dir = dirname($0);
if (open(my $gh, '>>', "$dir/git-env.txt")) {
  my @leaked = grep { exists $ENV{$_} } qw(OPENAI_API_KEY ANTHROPIC_BASE_URL DUMMY_DOC_PIN DUMMY_READER_LISTED);
  print $gh (@leaked ? join(",", @leaked) : "clean"), "\n";
  close($gh);
}
exec "$dir/real-git", @ARGV;
die "exec failed: $!";
EOF
chmod +x "$nopy_bin/git"

nopy_conf_out="$T/nopy-conf-state.txt"
cat > "$T/nopy.conf" <<'EOF'
print -r -- "${parameters[OPENAI_API_KEY]-unset}:${parameters[ANTHROPIC_BASE_URL]-unset}:${parameters[DUMMY_DOC_PIN]-unset}" > "$NOPY_CONF_OUT"
EOF

for nopy_mode in "no-path-py" "bad-py-fixed"; do
  rm -f "$nopy_bin/git-env.txt" "$nopy_conf_out"
  typeset -a extra_nopy_env=()
  if [[ "$nopy_mode" == "no-path-py" ]]; then
    extra_nopy_env=(PATH="$nopy_bin")
  else
    extra_nopy_env=(PATH="$nopy_bin:$base_bin:/usr/bin:/bin" LANES_PY_FIXED="$T/no-such-python3")
  fi
  nopy_rc=0
  nopy_out="$(run_clean 15 \
    "${extra_nopy_env[@]}" \
    NOPY_CONF_OUT="$nopy_conf_out" \
    LANES_CONF="$T/nopy.conf" \
    LANES_TOOLS="claude" \
    LANES_STRIP_ENV_PINNED="DUMMY_DOC_PIN" \
    LANES_STRIP_ENV_FILE="$reader_list" \
    OPENAI_API_KEY="nopy-fixed-oa" \
    ANTHROPIC_BASE_URL="http://127.0.0.1:9" \
    DUMMY_DOC_PIN="nopy-pinned" \
    DUMMY_READER_LISTED="nopy-listed" \
    -- zsh -f "$LANES_DIR/lanes-doctor.sh" "$wt" 2>&1)" || nopy_rc=$?
  (( nopy_rc == 2 )) || fail "[$nopy_mode] python3 無しの doctor が exit 2 にならない（rc=$nopy_rc）: $nopy_out"
  [[ "$(< "$nopy_conf_out")" == "unset:unset:unset" ]] \
    || fail "[$nopy_mode] doctor の python3 不在経路で設定（lanes.conf）読込前に固定名・引き継ぎ名が外れていない: $(< "$nopy_conf_out")"
  [[ -f "$nopy_bin/git-env.txt" ]] || fail "[$nopy_mode] 一覧が正常なのに後段の git 点検が走っていない: $nopy_out"
  ! grep -qv '^clean$' "$nopy_bin/git-env.txt" \
    || fail "[$nopy_mode] doctor の後段の git に固定名・引き継ぎ名・一覧追加名が漏れた: $(< "$nopy_bin/git-env.txt")"
  [[ "$nopy_out" == *"ok   外す名前の一覧: $reader_list（1 件）"* ]] \
    || fail "[$nopy_mode] python3 不在時の doctor が一覧件数の ok 行を出さない: $nopy_out"
done

# python3 不在かつ一覧読取失敗のときは、固定名を外したうえで後段の git も呼ばないこと
rm -f "$nopy_bin/git-env.txt" "$nopy_conf_out"
nopy_bad_rc=0
run_clean 15 \
  PATH="$nopy_bin" \
  NOPY_CONF_OUT="$nopy_conf_out" \
  LANES_CONF="$T/nopy.conf" \
  LANES_TOOLS="claude" \
  LANES_STRIP_ENV_FILE="$T/no-such-strip.list" \
  OPENAI_API_KEY="nopy-bad-oa" \
  -- zsh -f "$LANES_DIR/lanes-doctor.sh" "$wt" >/dev/null 2>&1 || nopy_bad_rc=$?
(( nopy_bad_rc == 2 )) || fail "python3 不在・一覧不在で doctor が exit 2 にならない（rc=$nopy_bad_rc）"
[[ "$(< "$nopy_conf_out")" == "unset:unset:unset" ]] || fail "python3 不在・一覧不在時に設定読込前の固定名除外が効いていない"
[[ ! -e "$nopy_bin/git-env.txt" ]] || fail "一覧読取失敗なのに doctor が後段の git を呼んだ"
pass "先行除外は設定読込前に効き、一覧読取は python3 を起動せず、python3 が使えない doctor でも固定名・引き継ぎ名・一覧名がすべて外れる"

# ---- 8. LANES_STRIP_ENV_FILE は絶対パスだけを受け付ける（相対パスは実在しても設定の誤り、lanes.conf の ~/… は展開され通る）----
rel_dir="$T/rel-cwd"; mkdir -p "$rel_dir"
print -r -- 'DUMMY_REL_VAR' > "$rel_dir/rel-strip.list"
print -r -- 'DUMMY_TILDE_VAR' > "$H/tilde-strip.list"
print -r -- 'LANES_STRIP_ENV_FILE=~/tilde-strip.list' > "$T/tilde.conf"

for rel_p in "rel-strip.list" "./rel-strip.list" "../rel-cwd/rel-strip.list" "~/tilde-strip.list"; do
  rrc=0
  rel_err="$(run_clean 15 LANES_STRIP_ENV_FILE="$rel_p" -- zsh -fc '
    set -euo pipefail
    cd "$1"; LANES_DIR="$2"; source "$LANES_DIR/_common.sh"
  ' _ "$rel_dir" "$LANES_DIR" 2>&1)" || rrc=$?
  (( rrc == 2 )) || fail "相対パス ($rel_p) で _common.sh が exit 2 にならない（rc=$rrc）: $rel_err"
  [[ "$rel_err" == *"絶対パス"* ]] || fail "相対パス ($rel_p) のエラー文言に絶対パスの案内が無い: $rel_err"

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

tilde_ok="$(run_clean 15 LANES_CONF="$T/tilde.conf" DUMMY_TILDE_VAR="tilde-secret" -- zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  [[ -z "${parameters[DUMMY_TILDE_VAR]-}" ]] && print OK
' _ "$LANES_DIR")"
[[ "$tilde_ok" == "OK" ]] || fail "lanes.conf の ~/… が絶対パスに展開されて有効にならない: $tilde_ok"
pass "LANES_STRIP_ENV_FILE は相対パスを実在ファイルでも設定の誤り（exit 2）とし、lanes.conf の ~/… 展開は通す"

# ---- 9. レビュー入口（run-review.sh）から振り分け先へ外した名前を引き継ぐ（途中で一覧が空になっても漏れない）----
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

# run-review.sh が先頭で一覧を読んだ後、lanes_python_pin で python3 を呼んだ時点で一覧を空にする固定ラッパ（パス埋め込みなし）
mkrepo wt-pin; wt_pin="$REPLY"
pin_list="$T/pin-once.list"
pin_py_bin="$T/pin-py-bin"; mkdir -p "$pin_py_bin"
ln -s "$real_py_exe" "$pin_py_bin/real-python3"
cat > "$pin_py_bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
my $dir = dirname($0);
my $target = readlink("$dir/target-list");
if (defined($target) && -f $target && -s $target) {
  if (open(my $wh, '>', $target)) { close($wh); }
}
exec "$dir/real-python3", @ARGV;
die "exec failed: $!";
EOF
chmod +x "$pin_py_bin/python3"

pin_chk_cache="$T/pin-chk-cache/passed.tsv"
pin_child_env="$T/pin-child-env.json"
pin_stub_cmd='python3 -I -c '\''import json, os; open(os.environ["STUB_ENV_OUT"],"w",encoding="utf-8").write(json.dumps({"secret": ("DUMMY_PIN_ONCE" in os.environ), "pinned_var": ("LANES_STRIP_ENV_PINNED" in os.environ)}))'\'''

print -r -- 'DUMMY_PIN_ONCE' > "$pin_list"
pin_chk_out="$(run_clean 30 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$pin_list" \
  CHK_CACHE="$pin_chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_PIN_ONCE="secret-value-across-exec" \
  STUB_ENV_OUT="$pin_child_env" \
  STUB_RUN="$pin_stub_cmd" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_pin" 49997 "$T/pin-chk-out" 2>&1)"
[[ "$pin_chk_out" == *'recorded=tree '* ]] || fail "引き継ぎ検証用の chk-run.sh が記録しない: $pin_chk_out"
[[ "$(awk -F'\t' 'END{print NF}' "$pin_chk_cache")" == "8" ]] || fail "passed.tsv の列数が 8 でない: $(awk -F'\t' 'END{print NF}' "$pin_chk_cache")"

# 対照: 一覧が変わらなければ、まったく同じ環境から呼んだ run-review.sh は親の chk-run の記録を使用（reuse=yes）する
run_clean 60 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$pin_list" \
  CHK_CACHE="$pin_chk_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_PIN_ONCE="secret-value-across-exec" \
  STUB_ENV_OUT="$pin_child_env" \
  STUB_RUN="$pin_stub_cmd" \
  -- zsh -f "$LANES_DIR/run-review.sh" "$wt_pin" "$T/prompt.md" rev-pin-ctl-r1 --base origin/develop --round 1 >/dev/null 2>&1
grep -qx 'EXIT:0' "$wt_pin/logs/rev-pin-ctl-r1.done" || fail "引き継ぎ対照の run-review.sh が EXIT:0 でない"
grep -q '^- 必須検証: 親の chk-run の記録を使用（head ' "$wt_pin/logs/rev-pin-ctl-r1.evidence.md" \
  || fail "一覧が変わらない対照で親の chk-run 記録を使い回せない: $(grep '必須検証' "$wt_pin/logs/rev-pin-ctl-r1.evidence.md" || true)"

ln -s "$pin_list" "$pin_py_bin/target-list"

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
"$PY_BIN" -I -c 'import json, sys; d = json.loads(open(sys.argv[1], encoding="utf-8").read()); assert d == {"secret": False, "pinned_var": False}, d' "$pin_child_env" \
  || fail "一覧が空になった後に振り分け先のレビュー CLI へ秘密または LANES_STRIP_ENV_PINNED が漏れた: $(< "$pin_child_env")"

# 動いていない間に一覧を書き換えた後に呼ぶ照合では（指紋から除いている SSH_AUTH_SOCK でも）違いが分かり、
# 固定の名前を一覧に重ねて書いても同じ集合として reuse=yes になること
rm -f "$pin_py_bin/target-list"
pin_restore_cache="$T/pin-restore-cache/passed.tsv"
print -r -- 'SSH_AUTH_SOCK' > "$pin_list"
pin_restore_rec="$(run_clean 30 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$pin_list" \
  CHK_CACHE="$pin_restore_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/fake-ssh-agent.sock" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_pin" 49997 "$T/pin-restore-out" 2>&1)"
[[ "$pin_restore_rec" == *'recorded=tree '* ]] || fail "SSH_AUTH_SOCK 付き基準記録に失敗: $pin_restore_rec"
: > "$pin_list"
pin_after_edit_q="$(run_clean 15 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$pin_list" \
  CHK_CACHE="$pin_restore_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/fake-ssh-agent.sock" \
  -- /bin/zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
    rvd_checks_query "$1" "$2"
    print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
  ' _ "$LANES_DIR" "$wt_pin")"
[[ "$pin_after_edit_q" == "no:input-changed" ]] \
  || fail "一覧を書き換えた後の問い合わせで input-changed にならない: $pin_after_edit_q"
print -r -- $'SSH_AUTH_SOCK\nOPENAI_API_KEY\nOPENAI_BASE_URL' > "$pin_list"
pin_dup_q="$(run_clean 15 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$pin_list" \
  CHK_CACHE="$pin_restore_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/fake-ssh-agent.sock" \
  -- /bin/zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
    rvd_checks_query "$1" "$2"
    print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
  ' _ "$LANES_DIR" "$wt_pin")"
[[ "$pin_dup_q" == "yes:" ]] \
  || fail "固定の名前を一覧に重ねて書いたら同じ集合として使い回せない: $pin_dup_q"

# 一覧ファイルを一度も書き換えなくても、接続先（SSH_AUTH_SOCK）の条件で一覧を選ぶ lanes.conf において、
# 接続先を外さずに作った記録を、接続先を外して LANES_STRIP_ENV_PINNED で引き継いだレビューが使い回さないこと（Issue #114）
ssh_cond_list="$T/ssh-cond.list"
ssh_cond_conf="$T/ssh-cond.conf"
ssh_cond_cache="$T/ssh-cond-cache/passed.tsv"
print -r -- 'SSH_AUTH_SOCK' > "$ssh_cond_list"
print -r -- "[[ \"\${SSH_AUTH_SOCK:-}\" != */strip-* ]] || LANES_STRIP_ENV_FILE=${(qq)ssh_cond_list}" > "$ssh_cond_conf"
ssh_keep_rec="$(run_clean 30 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_CONF="$ssh_cond_conf" \
  CHK_CACHE="$ssh_cond_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/keep-ssh-agent.sock" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_pin" 49997 "$T/ssh-cond-out" 2>&1)"
[[ "$ssh_keep_rec" == *'recorded=tree '* ]] || fail "条件付き lanes.conf（SSH_AUTH_SOCK 保持側）の記録に失敗: $ssh_keep_rec"
ssh_strip_q="$(run_clean 15 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_CONF="$ssh_cond_conf" \
  CHK_CACHE="$ssh_cond_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/strip-ssh-agent.sock" \
  -- /bin/zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
    rvd_checks_query "$1" "$2"
    print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
  ' _ "$LANES_DIR" "$wt_pin")"
[[ "$ssh_strip_q" == "no:input-changed" ]] \
  || fail "一覧未編集の条件付き lanes.conf で SSH_AUTH_SOCK を外したレビュー照合が保持側の記録を使い回した: $ssh_strip_q"
# 同じ条件付き lanes.conf で公開入口が SSH_AUTH_SOCK を外して記録した場合は、同じ条件のレビュー照合で reuse=yes になり、条件が違う側は input-changed になること
ssh_stripped_cache="$T/ssh-stripped-cache/passed.tsv"
ssh_stripped_rec="$(run_clean 30 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_CONF="$ssh_cond_conf" \
  CHK_CACHE="$ssh_stripped_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/strip-ssh-agent.sock" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_pin" 49997 "$T/ssh-stripped-out" 2>&1)"
[[ "$ssh_stripped_rec" == *'recorded=tree '* ]] || fail "条件付き lanes.conf（SSH_AUTH_SOCK 除外側）の記録に失敗: $ssh_stripped_rec"
ssh_stripped_same_q="$(run_clean 15 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_CONF="$ssh_cond_conf" \
  CHK_CACHE="$ssh_stripped_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/strip-ssh-agent.sock" \
  -- /bin/zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
    rvd_checks_query "$1" "$2"
    print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
  ' _ "$LANES_DIR" "$wt_pin")"
[[ "$ssh_stripped_same_q" == "yes:" ]] \
  || fail "条件付き lanes.conf で同じく SSH_AUTH_SOCK を外したレビュー照合が reuse=yes にならない: $ssh_stripped_same_q"
ssh_stripped_keep_q="$(run_clean 15 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_CONF="$ssh_cond_conf" \
  CHK_CACHE="$ssh_stripped_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  SSH_AUTH_SOCK="/tmp/keep-ssh-agent.sock" \
  -- /bin/zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
    rvd_checks_query "$1" "$2"
    print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
  ' _ "$LANES_DIR" "$wt_pin")"
[[ "$ssh_stripped_keep_q" == "no:input-changed" ]] \
  || fail "SSH_AUTH_SOCK 除外側の記録を保持側の照合が使い回した: $ssh_stripped_keep_q"

# /bin/bash が非 export で作り直す HOSTNAME を一覧に書いても chk-run.sh と rvd_checks_query が exit 0 / reuse=yes で動くこと
host_list="$T/host-strip.list"
host_cache="$T/host-strip-cache/passed.tsv"
print -r -- 'HOSTNAME' > "$host_list"
host_rc=0
host_rec="$(run_clean 30 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$host_list" \
  CHK_CACHE="$host_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  HOSTNAME="caller-host-should-not-leak" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_pin" 49997 "$T/host-strip-out" 2>&1)" || host_rc=$?
(( host_rc == 0 )) && [[ "$host_rec" == *'recorded=tree '* ]] || fail "HOSTNAME を一覧に書いた chk-run.sh が記録できない (rc=${host_rc}): ${host_rec}"
host_q="$(run_clean 15 \
  PATH="$pin_py_bin:$clean_path" \
  LANES_STRIP_ENV_FILE="$host_list" \
  CHK_CACHE="$host_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  HOSTNAME="caller-host-should-not-leak" \
  -- /bin/zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
    rvd_checks_query "$1" "$2"
    print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
  ' _ "$LANES_DIR" "$wt_pin")"
[[ "$host_q" == "yes:" ]] || fail "HOSTNAME を一覧に書いた記録への rvd_checks_query が reuse=yes にならない: $host_q"

# run-review.sh から振り分け先へ exec された直後の環境（振り分け先の _common.sh が走る前）にも、外した名前の値が一切戻っていないこと（Issue #114）
entry_kit="$T/entry-env-kit"; mkdir -p "$entry_kit"
cp "$LANES_DIR"/{_common.sh,_strip-env.zsh,lanes.env,lanes-roles.sh,review-dedup.zsh,run-review.sh} "$entry_kit/"
cat > "$entry_kit/run-codex-review.sh" <<'EOF'
#!/bin/zsh -f
python3 -I -c 'import json, os; keys=("OPENAI_API_KEY","DUMMY_ENTRY_SECRET","DUMMY_ENTRY_KEEP","LANES_STRIP_ENV_PINNED"); open(os.environ["TEST_ENTRY_ENV_OUT"],"w",encoding="utf-8").write(json.dumps({k: os.environ.get(k) for k in keys}))'
EOF
chmod +x "$entry_kit/run-codex-review.sh"
entry_list="$T/entry-strip.list"
print -r -- 'DUMMY_ENTRY_SECRET' > "$entry_list"
entry_env_out="$T/entry-env-out.json"
run_clean 20 \
  TEST_ENTRY_ENV_OUT="$entry_env_out" \
  LANES_STRIP_ENV_FILE="$entry_list" \
  OPENAI_API_KEY="entry-fixed-secret" \
  DUMMY_ENTRY_SECRET="entry-listed-secret" \
  DUMMY_ENTRY_KEEP="entry-keep-val" \
  -- zsh -f "$entry_kit/run-review.sh" "$wt_pin" "$T/prompt.md" rev-entry-spy --base origin/develop --round 1 >/dev/null 2>&1
"$PY_BIN" -I - "$entry_env_out" <<'PY' || fail "run-review.sh から振り分け先へ外した名前の値が戻っている: $(< "$entry_env_out")"
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d["OPENAI_API_KEY"] is None, d
assert d["DUMMY_ENTRY_SECRET"] is None, d
assert d["DUMMY_ENTRY_KEEP"] == "entry-keep-val", d
assert "DUMMY_ENTRY_SECRET" in (d["LANES_STRIP_ENV_PINNED"] or "").split(), d
PY
pass "レビュー入口（run-review.sh）から振り分け先へ外した名前の値は戻らず、途中で一覧ファイルが空になっても CLI へ渡らない"

# ---- 10. lanes-doctor.sh は作業ツリー指定時も一覧を 1 回だけ読み（python3 の read や作業ツリー内 python3 を呼ばない）、読めないときは CLI 未起動 ----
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

# 作業ツリー指定（lanes-doctor.sh "$wt"）で PATH 先頭に作業ツリー内 .venv/bin/python3 があっても:
# 1) 作業ツリー内 python3 を 1 回も起動しない
# 2) 外の python3 に read を 1 回も呼ばず、そのタイミングで一覧ファイルが書き換わっても再読込せず 1 回目の件数と除外結果を保つ
doc_once_list="$T/doc-once.list"
print -r -- $'DUMMY_DOC_ONCE_1\nDUMMY_DOC_ONCE_2\n' > "$doc_once_list"
mkdir -p "$wt/.venv/bin"
cat > "$wt/.venv/bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
if (open(my $fh, '>', dirname($0) . "/venv-doc-called")) { close($fh); }
exit 0;
EOF
chmod +x "$wt/.venv/bin/python3"

count_py_bin="$T/count-py-bin"; mkdir -p "$count_py_bin"
ln -s "$real_py_exe" "$count_py_bin/real-python3"
ln -s "$doc_once_list" "$count_py_bin/mutate-list"
cat > "$count_py_bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
my $dir = dirname($0);
if (@ARGV >= 2 && $ARGV[-2] eq 'read') {
  if (open(my $rh, '>', "$dir/py-read-called")) { close($rh); }
}
# lanes_python_pin "$wt" が外の python3 を呼んだ時点で一覧を 0 件に書き換える（もし再読込していたら 0 件にずれる）
my $m = readlink("$dir/mutate-list");
if (defined($m) && -f $m) {
  if (open(my $wh, '>', $m)) { close($wh); }
}
exec "$dir/real-python3", @ARGV;
die "exec failed: $!";
EOF
chmod +x "$count_py_bin/python3"

doc_once="$(run_clean 15 \
  PATH="$wt/.venv/bin:$count_py_bin:$clean_path" \
  LANES_TOOLS="claude" \
  CLAUDE_BIN="$nopy_claude_stub" \
  LANES_STRIP_ENV_FILE="$doc_once_list" \
  DUMMY_DOC_ONCE_1="secret-doc-1" \
  -- zsh -f "$LANES_DIR/lanes-doctor.sh" "$wt" 2>&1)"
[[ ! -e "$wt/.venv/bin/venv-doc-called" ]] || fail "doctor が作業ツリー内の .venv/bin/python3 を起動した"
[[ ! -e "$count_py_bin/py-read-called" ]] || fail "doctor が一覧読み取りで python3 の read を呼んだ"
[[ ! -s "$doc_once_list" ]] || fail "検証用意の誤り: lanes_python_pin 通過後に一覧が書き換わっていない"
[[ "$doc_once" == *"ok   外す名前の一覧: $doc_once_list（2 件）"* ]] \
  || fail "doctor が作業ツリー指定時に一覧を再読込して件数がずれた、または表示が期待と違う: $doc_once"
rm -rf "$wt/.venv"
pass "lanes-doctor.sh は作業ツリー指定時も zsh で 1 回だけ読み（再読込も python3 読取もしない）、読めないときは CLI を呼ばず exit 2 で終わる"

# ---- 11. chk-run.sh も _strip-env.zsh で同じ名前を外し、一覧の誤りは本実行 exit 2・問い合わせ state-error で止まり、lanes.env 失敗・監督役空でも止まる（Issue #114）----
mkrepo wt-chk-skip; wt_cs="$REPLY"
cs_cache="$T/cs-cache/passed.tsv"
cs_env_check="$T/cs-check-env.txt"
cs_check_cmd='python3 -I -c '\''import json, os; keys=("OPENAI_API_KEY","DUMMY_CLEAN_1","DUMMY_CS_KEEP","LANES_STRIP_ENV_FILE","LANES_DIR"); open(os.environ["TEST_CS_ENV_OUT"],"w",encoding="utf-8").write(json.dumps({k: os.environ.get(k) for k in keys}))'\'''
cs_out="$(run_clean 30 \
  LANES_CHK_ENV_LOADED=1 \
  LANES_DIR="$T/caller-cs-lanes-dir" \
  TEST_CS_ENV_OUT="$cs_env_check" \
  LANES_STRIP_ENV_FILE="$clean_list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="$cs_check_cmd" \
  OPENAI_API_KEY="fixed-in-chk" \
  DUMMY_CLEAN_1="listed-in-chk" \
  DUMMY_CS_KEEP="keep-in-chk" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-out" 2>&1)"
[[ "$cs_out" == *'check=0（LANES_CHECK_CMD）'* ]] || fail "chk-run.sh LANES_CHECK_CMD 実行に失敗: $cs_out"
"$PY_BIN" -I - "$cs_env_check" "$T/caller-cs-lanes-dir" <<'PY' || fail "chk-run.sh 確認コマンドの環境変数が期待と違う: $(< "$cs_env_check")"
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d == {"OPENAI_API_KEY": None, "DUMMY_CLEAN_1": None, "DUMMY_CS_KEEP": "keep-in-chk", "LANES_STRIP_ENV_FILE": None, "LANES_DIR": sys.argv[2]}, d
PY

# 記録と外した環境からの --query（同じ除外一覧なら reuse=yes、一覧を外したり SSH_AUTH_SOCK を足したり LANES_DIR を変えると input-changed）
cs_mut_list="$T/cs-mut.list"
cp "$clean_list" "$cs_mut_list"
cs_rec="$(run_clean 30 \
  LANES_DIR="$T/caller-cs-lanes-dir" \
  LANES_STRIP_ENV_FILE="$cs_mut_list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  OPENAI_API_KEY="fixed-in-chk" \
  DUMMY_CLEAN_1="listed-in-chk" \
  DUMMY_CS_KEEP="keep-in-chk" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-out2" 2>&1)"
[[ "$cs_rec" == *'recorded=tree '* ]] || fail "chk-run.sh 基準記録に失敗: $cs_rec"
for q_mode in "with-secrets" "stripped"; do
  typeset -a q_extra=(LANES_STRIP_ENV_FILE="$cs_mut_list" LANES_DIR="$T/caller-cs-lanes-dir")
  if [[ "$q_mode" == "with-secrets" ]]; then
    q_extra+=(OPENAI_API_KEY="other-fixed" DUMMY_CLEAN_1="other-listed")
  fi
  q_out="$(run_clean 15 \
    "${q_extra[@]}" \
    CHK_CACHE="$cs_cache" \
    LANES_CHECK_CMD="/usr/bin/true" \
    DUMMY_CS_KEEP="keep-in-chk" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" || fail "chk-run.sh --query ($q_mode) が失敗: $q_out"
  [[ "$q_out" == reuse=yes* ]] || fail "chk-run.sh --query ($q_mode) が reuse=yes にならない: $q_out"
done
# 呼び出し元の LANES_DIR を変えると input-changed
q_ld_rc=0
q_ld_out="$(run_clean 15 \
  LANES_DIR="$T/caller-cs-lanes-dir-other" \
  LANES_STRIP_ENV_FILE="$cs_mut_list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_CS_KEEP="keep-in-chk" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" || q_ld_rc=$?
(( q_ld_rc == 1 )) && [[ "$q_ld_out" == "reuse=no reason=input-changed" ]] \
  || fail "LANES_DIR を変えたのに chk-run.sh --query が input-changed にならない（rc=$q_ld_rc）: $q_ld_out"
# 一覧へ SSH_AUTH_SOCK を足すと --query は reuse=no、本実行は skip=same-tree にならない
print -r -- 'SSH_AUTH_SOCK' >> "$cs_mut_list"
q_ssh_rc=0
q_ssh_out="$(run_clean 15 \
  LANES_DIR="$T/caller-cs-lanes-dir" \
  LANES_STRIP_ENV_FILE="$cs_mut_list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_CS_KEEP="keep-in-chk" \
  SSH_AUTH_SOCK="/tmp/cs-ssh.sock" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" || q_ssh_rc=$?
(( q_ssh_rc == 1 )) && [[ "$q_ssh_out" == "reuse=no reason=input-changed" ]] \
  || fail "一覧へ SSH_AUTH_SOCK を足したのに --query が input-changed にならない（rc=$q_ssh_rc）: $q_ssh_out"
cs_rerun="$(run_clean 30 \
  LANES_DIR="$T/caller-cs-lanes-dir" \
  LANES_STRIP_ENV_FILE="$cs_mut_list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_CS_KEEP="keep-in-chk" \
  SSH_AUTH_SOCK="/tmp/cs-ssh.sock" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-out2" 2>&1)"
[[ "$cs_rerun" != *'skip=same-tree'* && "$cs_rerun" == *'recorded=tree '* ]] \
  || fail "一覧へ SSH_AUTH_SOCK を足したのに chk-run.sh 本実行が古い記録を使い回した: $cs_rerun"

# 一覧の設定誤り（相対パス・不在・FIFO・非スカラー）・readonly 対象変数・readonly LC_ALL（集合計算失敗）・内部引数直呼び出し:
# 本実行は exit 2（理由あり・値非表示・確認コマンド未実行）、--query は state-error（exit 1）
write_strip_fixed_conf "$T/cs-rel.conf" "rel-in-conf.list"
write_strip_fixed_conf "$T/cs-missing.conf" "$T/no-such-in-conf.list"
write_strip_fixed_conf "$T/cs-fifo.conf" "$T/strip.fifo"
cat > "$T/cs-ro-target.conf" <<EOF
readonly DUMMY_CLEAN_1="cs-ro-secret-never-print"
LANES_STRIP_ENV_FILE=${(qq)clean_list}
EOF
print -r -- 'readonly LC_ALL=C' > "$T/cs-ro-lcall.conf"
cs_bad_ran="$T/cs-bad-check-ran"
for cs_bad in \
  "LANES_STRIP_ENV_FILE=relative-strip.list" \
  "LANES_STRIP_ENV_FILE=$T/no-such-strip.list" \
  "LANES_CONF=$T/cs-rel.conf" \
  "LANES_CONF=$T/cs-missing.conf" \
  "LANES_CONF=$T/cs-fifo.conf" \
  "LANES_CONF=$T/type-empty-arr.conf" \
  "LANES_CONF=$T/cs-ro-target.conf" \
  "LANES_CONF=$T/cs-ro-lcall.conf"; do
  # type-empty-arr.conf は後の節で作る前にここでも用意する
  [[ -f "$T/type-empty-arr.conf" ]] || print -r -- 'LANES_STRIP_ENV_FILE=()' > "$T/type-empty-arr.conf"
  rm -f "$cs_bad_ran"
  b_rc=0
  b_err="$(run_clean 15 \
    "$cs_bad" \
    OPENAI_API_KEY="cs-fixed-never-print" \
    DUMMY_CLEAN_1="cs-listed-never-print" \
    CHK_CACHE="$cs_cache" \
    LANES_CHECK_CMD="/usr/bin/touch ${(qq)cs_bad_ran}" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-bad-out" --force 2>&1)" || b_rc=$?
  (( b_rc == 2 )) || fail "chk-run.sh 本実行が $cs_bad で exit 2 にならない（rc=$b_rc）: $b_err"
  [[ ! -e "$cs_bad_ran" ]] || fail "chk-run.sh 本実行が $cs_bad なのに確認コマンドを実行した"
  [[ -n "$b_err" && "$b_err" != *"cs-ro-secret-never-print"* && "$b_err" != *"cs-fixed-never-print"* && "$b_err" != *"cs-listed-never-print"* ]] \
    || fail "chk-run.sh 本実行のエラー出力が空か秘密値を含んでいる ($cs_bad): $b_err"

  q_rc=0
  q_err="$(run_clean 15 \
    "$cs_bad" \
    OPENAI_API_KEY="cs-fixed-never-print" \
    DUMMY_CLEAN_1="cs-listed-never-print" \
    CHK_CACHE="$cs_cache" \
    LANES_CHECK_CMD="/usr/bin/true" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" || q_rc=$?
  (( q_rc == 1 )) && [[ "$q_err" == "reuse=no reason=state-error" ]] \
    || fail "chk-run.sh --query が $cs_bad で reuse=no reason=state-error (exit 1) にならない（rc=$q_rc）: $q_err"
done

# 内部の入口（--_lanes-chk-internal）を直接呼んでも除外を飛ばせないこと
rm -f "$cs_bad_ran"
int_rc=0
int_err="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$clean_list" \
  OPENAI_API_KEY="cs-int-fixed-never-print" \
  DUMMY_CLEAN_1="cs-int-listed-never-print" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/touch ${(qq)cs_bad_ran}" \
  -- bash "$LANES_DIR/chk-run.sh" --_lanes-chk-internal "$wt_cs" 49997 "$T/cs-int-out" 2>&1)" || int_rc=$?
(( int_rc == 2 )) && [[ ! -e "$cs_bad_ran" && -n "$int_err" && "$int_err" != *"never-print"* ]] \
  || fail "chk-run.sh --_lanes-chk-internal 本実行が未除外で exit 2 にならない（rc=$int_rc）: $int_err"
int_qrc=0
int_qout="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$clean_list" \
  DUMMY_CLEAN_1="cs-int-listed-never-print" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  -- bash "$LANES_DIR/chk-run.sh" --_lanes-chk-internal "$wt_cs" --query 2>&1)" || int_qrc=$?
(( int_qrc == 1 )) && [[ "$int_qout" == "reuse=no reason=state-error" ]] \
  || fail "chk-run.sh --_lanes-chk-internal --query が未除外で state-error (exit 1) にならない（rc=$int_qrc）: $int_qout"

# 環境変数 LANES_STRIP_ENV_FILE が有効なら、設定ファイル内の不在既定パス（${LANES_STRIP_ENV_FILE:-/missing}）を上書きして後段の _common.sh 読込でも失敗しないこと
write_strip_default_conf "$T/cs-fallback-missing.conf" "$T/no-such-default.list"
fb_out="$(run_clean 30 \
  LANES_CONF="$T/cs-fallback-missing.conf" \
  LANES_STRIP_ENV_FILE="$clean_list" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  DUMMY_CLEAN_1="fb-listed-secret" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/cs-fb-out" --force 2>&1)" \
  || fail "環境変数 LANES_STRIP_ENV_FILE 上書き時に chk-run.sh 後段の補助シェルが失敗した: $fb_out"
[[ "$fb_out" == *'check=0（LANES_CHECK_CMD）'* ]] || fail "環境変数上書き時の chk-run.sh 出力が期待外: $fb_out"

# 外部から export された LANES_STRIP_ENV_SKIP=1 は _common.sh で効かないこと
skip_spoof_rc=0
run_clean 15 \
  LANES_STRIP_ENV_SKIP=1 \
  LANES_STRIP_ENV_FILE="relative-strip.list" \
  -- zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"' _ "$LANES_DIR" >/dev/null 2>&1 || skip_spoof_rc=$?
(( skip_spoof_rc == 2 )) || fail "外部から export した LANES_STRIP_ENV_SKIP=1 で一覧検査が飛ばされた（rc=$skip_spoof_rc）"

# lanes.env（LANES_CONF）が関数の外（トップレベル）で読まれ、readonly 行がある設定での LANES_GENERATED_EXTRA_DIRS 読み直し失敗が打ち消されないこと
ro_strip_conf="$T/ro-strip.conf"
print -r -- 'readonly LANES_TEST_STRIP_RO=1' > "$ro_strip_conf"
print -r -- 'LANES_GENERATED_EXTRA_DIRS="packages/*/dist/"' >> "$ro_strip_conf"
ro_load_rc=0
ro_load_err="$(run_clean 15 \
  LANES_CONF="$ro_strip_conf" \
  LANES_STRIP_ENV_FILE="$clean_list" \
  LANES_GENERATED_EXTRA_DIRS="apps/*/dist" \
  -- zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; lanes_generated_load' _ "$LANES_DIR" 2>&1)" || ro_load_rc=$?
(( ro_load_rc == 2 )) && [[ "$ro_load_err" == *"環境変数 LANES_GENERATED_EXTRA_DIRS を外すと直る"* ]] \
  || fail "_common.sh が LANES_CONF の readonly を保持せず読み直し失敗を見逃した（rc=$ro_load_rc）: $ro_load_err"
ro_exp_conf="$T/ro-exp-strip.conf"
print -r -- 'readonly LANES_TEST_STRIP_RO=1' > "$ro_exp_conf"
print -r -- 'export LANES_GENERATED_EXTRA_DIRS="packages/*/dist/"' >> "$ro_exp_conf"
ro_chk_rc=0
ro_chk_err="$(run_clean 15 \
  LANES_CONF="$ro_exp_conf" \
  CHK_CACHE="$cs_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" --query 2>&1)" || ro_chk_rc=$?
(( ro_chk_rc == 2 )) && [[ "$ro_chk_err" == *"環境変数 LANES_GENERATED_EXTRA_DIRS を外すと直る"* ]] \
  || fail "chk-run.sh --query が設定内 export + readonly の読み直し失敗で exit 2 にならない（rc=$ro_chk_rc）: $ro_chk_err"

# lanes.env の読み込み失敗が _common.sh で打ち消されず返ること（chk-run.sh と同じ補助シェル形式・LANES_PROCESS_GUARD が事前に非空でも失敗）
env_fail_rc=0
env_fail_out="$(run_clean 15 \
  LANES_NOTIFY="invalid-int" \
  LANES_PROCESS_GUARD="preexisting-non-empty-guard" \
  -- zsh -fc 'typeset +x LANES_STRIP_ENV_SKIP=1; LANES_DIR="$1"; source "$LANES_DIR/_common.sh" && print -r -- "$LANES_PROCESS_GUARD"' _ "$LANES_DIR" 2>/dev/null)" || env_fail_rc=$?
(( env_fail_rc == 2 )) || fail "lanes.env の失敗時に _common.sh が exit 2 を返さない（rc=$env_fail_rc, out=$env_fail_out）"
[[ -z "$env_fail_out" ]] || fail "lanes.env が失敗したのに LANES_PROCESS_GUARD が出力された"

# chk-run.sh が内部入口と _common.sh を読む 5 か所（lanes.env の 2〜6 回目の読み込み）のどれで lanes.env が失敗しても、
# LANES_PROCESS_GUARD 自体が非空であっても素通りせず確認コマンド実行前に exit 2 で止まること
nth_fail_conf="$T/nth-fail.conf"
nth_count_file="$T/nth-count.txt"
cat > "$nth_fail_conf" <<'EOF'
_c=0
if [[ -f "$CONF_LOAD_COUNT_FILE" ]]; then _c="$(< "$CONF_LOAD_COUNT_FILE")"; fi
_c=$(( _c + 1 ))
print -r -- "$_c" > "$CONF_LOAD_COUNT_FILE"
if (( _c >= CONF_FAIL_AT )); then
  LANES_NOTIFY="bad-on-nth"
fi
unset _c
EOF
guard_touch_cmd='python3 -I -c '\''import os; open(os.environ["TEST_GUARD_RAN"],"w",encoding="utf-8").close()'\'''
guard_ran_envfail="$T/guard-ran-envfail"
for fail_at in 2 3 4 5 6; do
  rm -f "$nth_count_file" "$guard_ran_envfail"
  ef_rc=0
  ef_err="$(run_clean 20 \
    CONF_LOAD_COUNT_FILE="$nth_count_file" \
    CONF_FAIL_AT="$fail_at" \
    TEST_GUARD_RAN="$guard_ran_envfail" \
    LANES_CONF="$nth_fail_conf" \
    LANES_PROCESS_GUARD="preexisting-non-empty" \
    CHK_CACHE="$T/ef-cache/passed.tsv" \
    LANES_CHECK_CMD="$guard_touch_cmd" \
    -- bash "$LANES_DIR/chk-run.sh" "$wt_cs" 49997 "$T/ef-out-$fail_at" --force 2>&1)" || ef_rc=$?
  (( ef_rc == 2 )) || fail "chk-run.sh の $fail_at 回目の lanes.env 読込失敗（監督役は非空）で exit 2 にならない（rc=$ef_rc）: $ef_err"
  [[ "$(< "$nth_count_file")" == "$fail_at" ]] \
    || fail "chk-run.sh の停止位置が $fail_at 回目ではない: count=$(< "$nth_count_file") err=$ef_err"
  [[ ! -e "$guard_ran_envfail" ]] || fail "$fail_at 回目の lanes.env 読込が失敗したのに確認コマンドが実行された"
done

# chk-run.sh の 977 行付近で LANES_PROCESS_GUARD が空のときも確認コマンドを素通りせず止まること
broken_lanes="$T/broken-lanes"; mkdir -p "$broken_lanes"
cp "$LANES_DIR/chk-run.sh" "$LANES_DIR/lanes.env" "$LANES_DIR/_strip-env.zsh" "$broken_lanes/"
cat "$LANES_DIR/_common.sh" > "$broken_lanes/_common.sh"
print -r -- '[[ -z "${BREAK_GUARD:-}" ]] || LANES_PROCESS_GUARD=""' >> "$broken_lanes/_common.sh"
guard_ran="$T/guard-check-ran"
grc=0
guard_err="$(run_clean 20 \
  BREAK_GUARD=1 \
  TEST_GUARD_RAN="$guard_ran" \
  CHK_CACHE="$T/guard-cache/passed.tsv" \
  LANES_CHECK_CMD="$guard_touch_cmd" \
  -- bash "$broken_lanes/chk-run.sh" "$wt_cs" 49997 "$T/guard-out" --force 2>&1)" || grc=$?
(( grc != 0 )) || fail "LANES_PROCESS_GUARD が空なのに chk-run.sh が成功終了した: $guard_err"
[[ ! -e "$guard_ran" ]] || fail "LANES_PROCESS_GUARD が空なのに確認コマンドが実行された"

# _strip-env.zsh の中身を変えたら、chk-run.sh（--query と本実行の省略）および review-dedup.zsh（rvd_context）が前の記録を使い回さないこと
fp_lanes="$T/fp-lanes"; mkdir -p "$fp_lanes/templates"
cp "$LANES_DIR"/{_common.sh,_strip-env.zsh,lanes.env,chk-run.sh,review-dedup.zsh,run-codex-review.sh,run-claude-review.sh,run-gemini-review.sh,codex-review-output.py,review-history-inspect.py} "$fp_lanes/"
cp "$LANES_DIR"/templates/*.md "$fp_lanes/templates/"
fp_cache="$T/fp-cache/passed.tsv"
fp_out1="$(run_clean 30 \
  CHK_CACHE="$fp_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  -- bash "$fp_lanes/chk-run.sh" "$wt_cs" 49997 "$T/fp-out" 2>&1)" \
  || fail "_strip-env.zsh 指紋検証の初回 chk-run.sh が失敗: $fp_out1"
[[ "$fp_out1" == *'recorded=tree '* ]] || fail "_strip-env.zsh 指紋検証の初回 chk-run.sh が記録しない: $fp_out1"
fp_q1="$(run_clean 15 \
  CHK_CACHE="$fp_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  -- bash "$fp_lanes/chk-run.sh" "$wt_cs" --query 2>&1)" \
  || fail "_strip-env.zsh 変更前の --query が失敗: $fp_q1"
[[ "$fp_q1" == reuse=yes* ]] || fail "_strip-env.zsh 変更前の --query が reuse=yes でない: $fp_q1"
wt_cs_head="$("$GIT_BIN" -C "$wt_cs" rev-parse HEAD)"
rvd_ctx_before="$(run_clean 15 -- zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$1/_common.sh"; source "$1/review-dedup.zsh"; rvd_context "$1" "$2" "$3" auto early "" "" "$4" none codex ""' _ "$fp_lanes" "$T/prompt.md" "$wt_cs_head" "$wt_cs")"

print -r -- '# strip-env fingerprint change check' >> "$fp_lanes/_strip-env.zsh"

fp_qrc=0
fp_q2="$(run_clean 15 \
  CHK_CACHE="$fp_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  -- bash "$fp_lanes/chk-run.sh" "$wt_cs" --query 2>&1)" || fp_qrc=$?
(( fp_qrc == 1 )) && [[ "$fp_q2" == *"reuse=no reason=input-changed"* ]] \
  || fail "_strip-env.zsh を変えたのに chk-run.sh --query が input-changed にならない（rc=$fp_qrc）: $fp_q2"
fp_out2="$(run_clean 30 \
  CHK_CACHE="$fp_cache" \
  LANES_CHECK_CMD="/usr/bin/true" \
  -- bash "$fp_lanes/chk-run.sh" "$wt_cs" 49997 "$T/fp-out" 2>&1)" \
  || fail "_strip-env.zsh 変更後の chk-run.sh 再実行が失敗: $fp_out2"
[[ "$fp_out2" != *'skip=same-tree'* && "$fp_out2" == *'recorded=tree '* ]] \
  || fail "_strip-env.zsh を変えたのに chk-run.sh 本実行が古い記録を使い回した: $fp_out2"
rvd_ctx_after="$(run_clean 15 -- zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$1/_common.sh"; source "$1/review-dedup.zsh"; rvd_context "$1" "$2" "$3" auto early "" "" "$4" none codex ""' _ "$fp_lanes" "$T/prompt.md" "$wt_cs_head" "$wt_cs")"
[[ -n "$rvd_ctx_before" && "$rvd_ctx_before" != "$rvd_ctx_after" ]] \
  || fail "_strip-env.zsh を変えたのに review-dedup.zsh の rvd_context が変わらない: $rvd_ctx_before == $rvd_ctx_after"
pass "chk-run.sh も同じ名前を外し、一覧誤り・readonly で本実行 exit 2・問い合わせ state-error になり、外部 export の SKIP 印は無効で、_strip-env.zsh 変更時は記録を使い回さない"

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

# ---- 13. LANES_DIR 未設定・空での _common.sh / _strip-env.zsh 読み込みと、存在しない LANES_DIR 指定時の停止 ----
nolanes_kit="$T/nolanes-kit/lanes"; mkdir -p "$nolanes_kit"
cp "$LANES_DIR"/{_common.sh,_strip-env.zsh,lanes.env} "$nolanes_kit/"
print -r -- 'typeset -g LANES_TEST_KIT_MARK="loaded-from-kit-lanes-env"' >> "$nolanes_kit/lanes.env"
nolanes_list="$T/nolanes.list"
print -r -- 'DUMMY_NOLANES_STRIP' > "$nolanes_list"
ln -s "$nolanes_kit/_common.sh" "$T/nolanes-common-link.sh"

# LANES_DIR 未設定（set -e 無しの呼び出しを含む）で関数が定義され、キットの lanes.env と追加一覧が読まれ、LANES_DIR は非 export になること
nolanes_unset="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$nolanes_list" \
  OPENAI_API_KEY="nolanes-fixed-secret" \
  DUMMY_NOLANES_STRIP="nolanes-listed-secret" \
  DUMMY_NOLANES_KEEP="nolanes-keep-val" \
  -- zsh -fc '
    source "$1/_common.sh" || exit 10
    (( ${+functions[lanes_gemini_read_allow]} && ${+functions[lanes_record_child]} )) || exit 11
    [[ "${LANES_TEST_KIT_MARK:-}" == "loaded-from-kit-lanes-env" ]] || exit 12
    [[ "$LANES_DIR" == "${1:A}" && "${(t)LANES_DIR}" == "scalar" ]] || exit 13
    [[ -z "${parameters[OPENAI_API_KEY]-}" && -z "${parameters[DUMMY_NOLANES_STRIP]-}" && "${DUMMY_NOLANES_KEEP:-}" == "nolanes-keep-val" ]] || exit 14
    python3 -I -c "import os, sys; sys.exit(1 if \"LANES_DIR\" in os.environ else 0)" || exit 15
    print OK
  ' _ "$nolanes_kit")" || fail "LANES_DIR 未設定での _common.sh 読み込みが失敗した: $nolanes_unset"
[[ "$nolanes_unset" == "OK" ]] || fail "LANES_DIR 未設定での _common.sh 読み込み結果が期待と違う: $nolanes_unset"

# LANES_DIR=""（export された空文字を含む）・相対パス source 後の cd・symlink 経由でも同じく置き場所の絶対パス（非 export）になること
nolanes_empty="$(run_clean 15 \
  LANES_DIR="" \
  LANES_STRIP_ENV_FILE="$nolanes_list" \
  DUMMY_NOLANES_STRIP="nolanes-empty-secret" \
  -- zsh -fc '
    set -euo pipefail
    cd "$1"
    source "./lanes/_common.sh"
    cd /
    (( ${+functions[lanes_gemini_read_allow]} )) || exit 21
    [[ "${LANES_TEST_KIT_MARK:-}" == "loaded-from-kit-lanes-env" && "$LANES_DIR" == "${2:A}" && "${(t)LANES_DIR}" == "scalar" ]] || exit 22
    [[ -z "${parameters[DUMMY_NOLANES_STRIP]-}" ]] || exit 23
    python3 -I -c "import os, sys; sys.exit(1 if \"LANES_DIR\" in os.environ else 0)" || exit 24
    print OK
  ' _ "${nolanes_kit:h}" "$nolanes_kit")" || fail "空の LANES_DIR + 相対パスでの _common.sh 読み込みが失敗した: $nolanes_empty"
[[ "$nolanes_empty" == "OK" ]] || fail "空の LANES_DIR + 相対パスでの _common.sh 読み込み結果が期待と違う: $nolanes_empty"

nolanes_sym="$(run_clean 15 -- zsh -fc '
  source "$1" || exit 31
  (( ${+functions[lanes_gemini_read_allow]} )) && [[ "${LANES_TEST_KIT_MARK:-}" == "loaded-from-kit-lanes-env" && "$LANES_DIR" == "${2:A}" ]] && print OK
' _ "$T/nolanes-common-link.sh" "$nolanes_kit")" || fail "symlink 経由の LANES_DIR 未設定 _common.sh 読み込みが失敗した: $nolanes_sym"
[[ "$nolanes_sym" == "OK" ]] || fail "symlink 経由の _common.sh 読み込み結果が期待と違う: $nolanes_sym"

# _strip-env.zsh 単体でも LANES_DIR 未設定・空なら自身の置き場所から lanes.env と追加一覧を読むこと
nolanes_strip_only="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$nolanes_list" \
  OPENAI_API_KEY="strip-only-fixed" \
  DUMMY_NOLANES_STRIP="strip-only-listed" \
  -- zsh -fc '
    source "$1/_strip-env.zsh" || exit 41
    [[ "${LANES_TEST_KIT_MARK:-}" == "loaded-from-kit-lanes-env" && "$LANES_DIR" == "${1:A}" && "${(t)LANES_DIR}" == "scalar" ]] || exit 42
    [[ -z "${parameters[OPENAI_API_KEY]-}" && -z "${parameters[DUMMY_NOLANES_STRIP]-}" ]] || exit 43
    print OK
  ' _ "$nolanes_kit")" || fail "LANES_DIR 未設定での _strip-env.zsh 単体読み込みが失敗した: $nolanes_strip_only"
[[ "$nolanes_strip_only" == "OK" ]] || fail "LANES_DIR 未設定での _strip-env.zsh 単体読み込み結果が期待と違う: $nolanes_strip_only"

# LANES_DIR に存在しない場所、または lanes.env の無い場所を設定したときは、フォールバックせず今までどおり非 0 で止まること
half_kit="$T/half-lanes-kit"; mkdir -p "$half_kit"
cp "$nolanes_kit/_strip-env.zsh" "$half_kit/"
for bad_ldir in "$T/no-such-lanes-dir" "$half_kit"; do
  bad_lstate="$(run_clean 15 LANES_DIR="$bad_ldir" -- zsh -fc '
    rc=0
    source "$1/_common.sh" 2>/dev/null || rc=$?
    print -r -- "rc=$rc:fn=${+functions[lanes_gemini_read_allow]}:mark=${LANES_TEST_KIT_MARK:-none}"
  ' _ "$nolanes_kit")"
  [[ "$bad_lstate" != "rc=0:"* && "$bad_lstate" == *":fn=0:mark=none" ]] \
    || fail "不正な LANES_DIR ($bad_ldir) で _common.sh が失敗せず進んだ、またはフォールバックした: $bad_lstate"

  bad_lrc=0
  bad_lout="$(run_clean 15 LANES_DIR="$bad_ldir" -- zsh -fc 'set -e; source "$1/_common.sh"; print REACHED' _ "$nolanes_kit" 2>/dev/null)" || bad_lrc=$?
  (( bad_lrc != 0 )) && [[ "$bad_lout" != *"REACHED"* ]] \
    || fail "不正な LANES_DIR ($bad_ldir) + set -e で _common.sh が止まらない（rc=$bad_lrc, out=$bad_lout）"
done
bad_strip_rc=0
run_clean 15 LANES_DIR="$T/no-such-lanes-dir" -- zsh -fc 'set -e; source "$1/_strip-env.zsh"' _ "$nolanes_kit" 2>/dev/null || bad_strip_rc=$?
(( bad_strip_rc != 0 )) || fail "存在しない LANES_DIR で _strip-env.zsh が止まらない"
pass "LANES_DIR 未設定・空では _common.sh / _strip-env.zsh 自身の置き場所から設定と一覧を読み、不正な LANES_DIR 指定時は非 0 で止まる"

# ---- 14. r3b 指摘 5 件の回帰確認（設定読込失敗時の doctor・REPLY 除外・起動と照合のシェル固定・空配列等の型検査・readonly 変数）----
# 14-1. 設定ファイル自体を読み切れなかったとき（環境変数に有効な一覧がある場合を含む）、doctor は CLI・python3(pin)・git を起動しない
cf_cli_log="$T/cf-doc-cli.jsonl"
cf_py_bin="$T/cf-py-bin"; mkdir -p "$cf_py_bin"
ln -s "$real_py_exe" "$cf_py_bin/real-python3"
cat > "$cf_py_bin/python3" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
my $dir = dirname($0);
if (open(my $fh, '>>', "$dir/py-called")) { print $fh join(" ", @ARGV), "\n"; close($fh); }
exec "$dir/real-python3", @ARGV;
die "exec failed: $!";
EOF
chmod +x "$cf_py_bin/python3"
ln -s "$base_bin/zsh" "$cf_py_bin/zsh"
ln -s "$GIT_BIN" "$cf_py_bin/real-git"
cat > "$cf_py_bin/git" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(dirname);
my $dir = dirname($0);
if (open(my $fh, '>>', "$dir/git-called")) { print $fh join(" ", @ARGV), "\n"; close($fh); }
exec "$dir/real-git", @ARGV;
die "exec failed: $!";
EOF
chmod +x "$cf_py_bin/git"

cf_early="$T/cf-early.conf"
print -r -- $'return 1\nLANES_STRIP_ENV_FILE="/never/reached"' > "$cf_early"
cf_noperm="$T/cf-noperm.conf"
print -r -- 'LANES_STRIP_ENV_FILE="/never/read"' > "$cf_noperm"
chmod 000 "$cf_noperm"
typeset -a cf_bad_confs=("$cf_early")
[[ ! -r "$cf_noperm" ]] && cf_bad_confs+=("$cf_noperm")

for bad_cf in "${cf_bad_confs[@]}"; do
  rm -f "$cf_cli_log" "$cf_py_bin/py-called" "$cf_py_bin/git-called"
  cfrc=0
  cf_out="$(run_clean 15 \
    PATH="$no_agy_stub:$cf_py_bin:/usr/bin:/bin" \
    LANES_CONF="$bad_cf" \
    LANES_STRIP_ENV_FILE="$clean_list" \
    LANES_TOOLS="claude codex gemini" \
    GEMINI_BIN="$T/no-such-agy" \
    DUMMY_UNSTRIPPED_IN_CONF="secret-when-conf-unreadable" \
    STUB_LOG="$cf_cli_log" \
    -- zsh -f "$LANES_DIR/lanes-doctor.sh" "$wt" 2>&1)" || cfrc=$?
  (( cfrc == 2 )) || fail "設定読込失敗 ($bad_cf) で doctor が exit 2 にならない（rc=$cfrc）: $cf_out"
  [[ ! -e "$cf_cli_log" ]] || fail "設定読込失敗 ($bad_cf) なのに doctor がログイン確認 CLI を呼んだ: $(< "$cf_cli_log")"
  [[ ! -e "$cf_py_bin/py-called" ]] || fail "設定読込失敗 ($bad_cf) なのに doctor が lanes_python_pin で python3 を呼んだ"
  [[ ! -e "$cf_py_bin/git-called" ]] || fail "設定読込失敗 ($bad_cf) なのに doctor が後段の git を呼んだ"
  [[ "$cf_out" == *"NG   設定の誤り: 設定ファイルを読めない: $bad_cf"* ]] || fail "設定読込失敗 ($bad_cf) の NG が出ない: $cf_out"
  [[ "$cf_out" != *"ok   設定ファイル:"* && "$cf_out" != *"ok   外す名前の一覧:"* ]] \
    || fail "設定読込失敗 ($bad_cf) なのに設定ファイルや一覧の ok 行が出た: $cf_out"
  [[ "$cf_out" == *"NG   gemini: agy が見つからない"* ]] || fail "設定読込失敗 ($bad_cf) で静的な点検が続いていない: $cf_out"
  [[ "$cf_out" != *"secret-when-conf-unreadable"* ]] || fail "設定読込失敗 ($bad_cf) で環境変数の値が出た"
done
chmod 600 "$cf_noperm" 2>/dev/null || true
pass "設定ファイルを読み切れなかった doctor は CLI・python3・git を起動せず静的な点検だけを続けて exit 2 になる"

# 14-2. REPLY などの名前を一覧に書いて親が export したとき、内部 local に隠されず本当に消える
reply_list="$T/reply-names.list"
printf '%s\n' REPLY RAW LINE DEFER LINES > "$reply_list"
reply_chk="$(run_clean 15 \
  LANES_STRIP_ENV_FILE="$reply_list" \
  REPLY="secret-reply-value" \
  RAW="secret-raw-value" \
  LINE="secret-line-value" \
  DEFER="secret-defer-value" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    for v in REPLY RAW LINE DEFER; do
      [[ -z "${parameters[$v]-}" ]] || { print -r -- "STILL_IN_SHELL:$v=${parameters[$v]}"; exit 1; }
    done
    child_env="$(python3 -I -c "import json, os; print(json.dumps({k: (k in os.environ) for k in (\"REPLY\",\"RAW\",\"LINE\",\"DEFER\")}))")"
    print -r -- "$child_env"
  ' _ "$LANES_DIR")"
"$PY_BIN" -I -c '
import json, sys
assert json.loads(sys.argv[1]) == {"REPLY": False, "RAW": False, "LINE": False, "DEFER": False}, sys.argv[1]
' "$reply_chk" || fail "一覧の REPLY 等が消えていない: $reply_chk"

doc_reply="$(run_clean 15 LANES_TOOLS="claude codex" LANES_STRIP_ENV_FILE="$reply_list" REPLY="secret-reply-value" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)"
[[ "$doc_reply" == *"ok   外す名前の一覧: $reply_list（5 件）"* && "$doc_reply" != *"secret-reply-value"* ]] \
  || fail "REPLY を含む一覧に対する doctor の出力が期待と違う: $doc_reply"
pass "一覧の REPLY 等は内部変数と衝突せず子のシェル・環境から消える"

# 14-3. レビューの振り分け・点検・照合で起動するシェルは、値を戻さず、PATH やラッパーを探し直さず固定の /bin/zsh -f・/bin/bash を使う
rel_sh_root="$T/rel-sh-cwd"; mkdir -p "$rel_sh_root/rel-bin" "$wt/.venv/bin"
sym_sh_bin="$T/sym-to-wt-bin"; mkdir -p "$sym_sh_bin"
outside_wrap_bin="$T/outside-wrap-bin"; mkdir -p "$outside_wrap_bin"
for d in "$rel_sh_root/rel-bin" "$wt/.venv/bin"; do
  for sh_name in zsh bash; do
    cat > "$d/$sh_name" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(basename dirname);
my $me = basename($0);
if (open(my $fh, '>>', dirname($0) . "/fake-$me-called")) {
  print $fh ($ENV{DUMMY_S3_SECRET} // "UNSET"), "\n";
  close($fh);
}
exit 99;
EOF
    chmod +x "$d/$sh_name"
  done
done
ln -s "$wt/.venv/bin/zsh" "$sym_sh_bin/zsh"
ln -s "$wt/.venv/bin/bash" "$sym_sh_bin/bash"
# 作業ツリー外の絶対パスに置いた、PATH を再検索するラッパー（lanes_pin_shell 方式だと選ばれてしまう罠）
for sh_name in zsh bash; do
  cat > "$outside_wrap_bin/$sh_name" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(basename dirname);
my $me = basename($0);
my $dir = dirname($0);
if (open(my $fh, '>>', "$dir/wrap-$me-called")) {
  print $fh ($ENV{DUMMY_S3_SECRET} // "UNSET"), "\n";
  close($fh);
}
my @rest = grep { $_ ne $dir } split(/:/, $ENV{PATH} // "", -1);
local $ENV{PATH} = join(":", @rest);
exec "/usr/bin/env", $me, @ARGV;
exit 98;
EOF
  chmod +x "$outside_wrap_bin/$sh_name"
done
s3_list="$T/s3.list"
print -r -- 'DUMMY_S3_SECRET' > "$s3_list"

# run-review.sh（--dry-run と実起動の lanes_entry_preflight の両方）で偽 zsh・外ラッパーを起動せず /bin/zsh -f で届くこと
# また PATH に外の zsh が一切無い場合（--dry-run）でも /bin/zsh -f でそのまま動くこと
nozsh_ext_bin="$T/nozsh-ext-bin"; mkdir -p "$nozsh_ext_bin"
ln -s "$PY_BIN" "$nozsh_ext_bin/python3"
ln -s "$GIT_BIN" "$nozsh_ext_bin/git"
for sys_t in date shasum cut uname dirname basename sed grep head cat tr wc mkdir rm mv cp chmod stat ps kill sleep; do
  if [[ -x "/usr/bin/$sys_t" ]]; then ln -s "/usr/bin/$sys_t" "$nozsh_ext_bin/$sys_t"
  elif [[ -x "/bin/$sys_t" ]]; then ln -s "/bin/$sys_t" "$nozsh_ext_bin/$sys_t"
  fi
done

for s3_path_mode in "with-wrap" "no-outside-zsh"; do
  rm -f "$rel_sh_root/rel-bin/fake-zsh-called" "$wt/.venv/bin/fake-zsh-called" "$outside_wrap_bin/wrap-zsh-called"
  if [[ "$s3_path_mode" == "with-wrap" ]]; then
    s3_test_path=":rel-bin:$wt/.venv/bin:$sym_sh_bin:$outside_wrap_bin:$clean_path"
  else
    s3_test_path=":rel-bin:$wt/.venv/bin:$sym_sh_bin:$nozsh_ext_bin"
  fi
  s3_dry_out="$(run_clean 20 \
    LANES_STRIP_ENV_FILE="$s3_list" \
    LANES_REVIEW_REUSE_CHECKS=0 \
    DUMMY_S3_SECRET="s3-never-to-fake-zsh" \
    -- /bin/zsh -fc '
      set -euo pipefail
      cd "$1"
      export PATH="$6"
      exec /bin/zsh -f "$4/run-review.sh" "$2" "$5" "rev-s3-dry-$7" --base origin/develop --round 1 --dry-run
    ' _ "$rel_sh_root" "$wt" "$sym_sh_bin" "$LANES_DIR" "$T/prompt.md" "$s3_test_path" "$s3_path_mode" 2>&1)" \
    || fail "[$s3_path_mode] 偽 zsh・ラッパーがあるとき run-review.sh --dry-run が失敗した: $s3_dry_out"
  for trap_f in "$rel_sh_root/rel-bin/fake-zsh-called" "$wt/.venv/bin/fake-zsh-called" "$outside_wrap_bin/wrap-zsh-called"; do
    [[ ! -e "$trap_f" ]] || fail "[$s3_path_mode] run-review.sh が偽 zsh またはラッパーを起動して秘密を渡した: $trap_f"
  done
done

# 実起動（lanes_entry_preflight → lanes-doctor.sh --quiet を含む）でも外ラッパーや作業ツリー内 zsh を起動しないこと
rm -f "$rel_sh_root/rel-bin/fake-zsh-called" "$wt/.venv/bin/fake-zsh-called" "$outside_wrap_bin/wrap-zsh-called"
run_clean 30 \
  LANES_STRIP_ENV_FILE="$s3_list" \
  LANES_REVIEW_REUSE_CHECKS=0 \
  DUMMY_S3_SECRET="s3-never-to-wrapper-real" \
  -- /bin/zsh -fc '
    set -euo pipefail
    cd "$1"
    export PATH=":rel-bin:$2/.venv/bin:$3:$6:$7"
    exec /bin/zsh -f "$4/run-review.sh" "$2" "$5" rev-s3-real-r1 --base origin/develop --round 1
  ' _ "$rel_sh_root" "$wt" "$sym_sh_bin" "$LANES_DIR" "$T/prompt.md" "$outside_wrap_bin" "$clean_path" >/dev/null 2>&1 \
  || fail "外ラッパーが PATH 先頭にあるとき run-review.sh 実起動が失敗した"
grep -qx 'EXIT:0' "$wt/logs/rev-s3-real-r1.done" || fail "run-review.sh 実起動が EXIT:0 でない: $(< "$wt/logs/rev-s3-real-r1.done")"
for trap_f in "$rel_sh_root/rel-bin/fake-zsh-called" "$wt/.venv/bin/fake-zsh-called" "$outside_wrap_bin/wrap-zsh-called"; do
  [[ ! -e "$trap_f" ]] || fail "run-review.sh または lanes_entry_preflight が偽 zsh・外ラッパーを起動した: $trap_f"
done

# review-dedup.zsh（rvd_checks_query）で偽 bash・外ラッパーを起動せず（PATH に外の bash が無くても）固定の /bin/bash で chk-run.sh に到達し、PATH 自体は変えず外した後の環境のまま（値を戻さず）渡すこと
s3_kit="$T/s3-kit"; mkdir -p "$s3_kit"
cp "$LANES_DIR"/{_common.sh,_strip-env.zsh,lanes.env,review-dedup.zsh} "$s3_kit/"
wt_head_short="$("$GIT_BIN" -C "$wt" rev-parse --short=12 HEAD)"
cat > "$s3_kit/chk-run.sh" <<'EOF'
#!/bin/bash
printf '%s\n%s\n%s\n' "${BASH:-}" "${DUMMY_S3_SECRET:-UNSET}" "${PATH:-}" > "$TEST_S3_CHK_SEEN"
printf 'reuse=yes\nhead=%s\nrecorded=2026-12-07 00:00 JST\ncheck=LANES_CHECK_CMD\nfp=abcd1234\n' "$TEST_S3_HEAD"
EOF
chmod +x "$s3_kit/chk-run.sh"
s3_seen="$T/s3-chk-seen.txt"

for mode_s3 in "with-common" "dedup-only" "no-outside-bash"; do
  rm -f "$s3_seen" "$rel_sh_root/rel-bin/fake-bash-called" "$wt/.venv/bin/fake-bash-called" "$outside_wrap_bin/wrap-bash-called"
  want_s3="UNSET"
  [[ "$mode_s3" == "dedup-only" ]] && want_s3="s3-restored-for-chk"
  q_res="$(run_clean 15 \
    TEST_S3_CHK_SEEN="$s3_seen" \
    TEST_S3_HEAD="$wt_head_short" \
    LANES_STRIP_ENV_FILE="$s3_list" \
    DUMMY_S3_SECRET="s3-restored-for-chk" \
    -- /bin/zsh -fc '
      set -euo pipefail
      cd "$1"
      if [[ "$5" == "no-outside-bash" ]]; then
        orig_path=":rel-bin:$2/.venv/bin:$3:$7"
      else
        orig_path=":rel-bin:$2/.venv/bin:$3:$6:$PATH"
      fi
      export PATH="$orig_path"
      if [[ "$5" != "dedup-only" ]]; then
        LANES_DIR="$4"; source "$4/_common.sh"
        lanes_python_pin "$2"
      fi
      source "$4/review-dedup.zsh"
      rvd_checks_query "$4" "$2"
      [[ "$PATH" == "$orig_path" ]] || { print "PATH_MUTATED"; exit 1; }
      print -r -- "$RVD_CHECKS_REUSE"
    ' _ "$rel_sh_root" "$wt" "$sym_sh_bin" "$s3_kit" "$mode_s3" "$outside_wrap_bin" "$nozsh_ext_bin")"
  [[ "$q_res" == "yes" ]] || fail "[$mode_s3] rvd_checks_query が reuse=yes にならない: $q_res"
  for trap_b in "$rel_sh_root/rel-bin/fake-bash-called" "$wt/.venv/bin/fake-bash-called" "$outside_wrap_bin/wrap-bash-called"; do
    [[ ! -e "$trap_b" ]] || fail "[$mode_s3] rvd_checks_query が偽 bash または外ラッパーを起動した: $trap_b"
  done
  "$PY_BIN" -I - "$s3_seen" "$want_s3" <<'PY' || fail "[$mode_s3] chk-run.sh が受け取った bash パスまたは環境が期待と違う: $(< "$s3_seen")"
import sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
bash_used, secret_val, path_val = lines[0], lines[1], lines[2]
assert bash_used == "/bin/bash", bash_used
assert secret_val == sys.argv[2], (secret_val, sys.argv[2])
assert path_val.startswith(":rel-bin:"), path_val
PY
done
rm -rf "$wt/.venv"
pass "run-review.sh・lanes_entry_preflight・review-dedup.zsh は値を戻さず PATH も変えずに固定の /bin/zsh -f・/bin/bash だけを起動し、偽シェルやラッパーを起動しない"

# 14-4. LANES_STRIP_ENV_FILE の型検査（空配列・非空配列・未代入配列・連想配列・整数型はすべて設定の誤り、未定義・空文字列は正常）
cat > "$T/type-empty-arr.conf" <<'EOF'
LANES_STRIP_ENV_FILE=()
EOF
cat > "$T/type-nonempty-arr.conf" <<'EOF'
LANES_STRIP_ENV_FILE=("/abs/one" "/abs/two")
EOF
cat > "$T/type-decl-arr.conf" <<'EOF'
typeset -a LANES_STRIP_ENV_FILE
EOF
cat > "$T/type-assoc.conf" <<'EOF'
typeset -A LANES_STRIP_ENV_FILE=()
EOF
cat > "$T/type-int.conf" <<'EOF'
typeset -i LANES_STRIP_ENV_FILE=0
EOF

for t_conf in "$T/type-empty-arr.conf" "$T/type-nonempty-arr.conf" "$T/type-decl-arr.conf" "$T/type-assoc.conf" "$T/type-int.conf"; do
  trc=0
  t_err="$(run_clean 15 LANES_CONF="$t_conf" OPENAI_API_KEY="fixed-on-bad-type" -- zsh -fc '
    set -euo pipefail; LANES_DIR="$1"; source "$1/_common.sh"
  ' _ "$LANES_DIR" 2>&1)" || trc=$?
  (( trc == 2 )) && [[ "$t_err" == *"LANES_STRIP_ENV_FILE"*"配列は不可"* ]] \
    || fail "非スカラー設定 ($t_conf) で _common.sh が exit 2（配列は不可）にならない（rc=$trc）: $t_err"

  tdrc=0
  td_out="$(run_clean 15 LANES_CONF="$t_conf" LANES_TOOLS="claude" STUB_LOG="$T/type-doc-cli.jsonl" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)" || tdrc=$?
  (( tdrc == 2 )) && [[ ! -e "$T/type-doc-cli.jsonl" ]] \
    || fail "非スカラー設定 ($t_conf) で doctor が CLI 未起動の exit 2 にならない（rc=$tdrc）: $td_out"

  tlbl="bad-type-${${t_conf:t}%.conf}"
  print -r -- $'EXIT:0\nVERDICT: CLEAN' > "$wt/logs/$tlbl.done"
  tlrc=0
  run_clean 15 LANES_CONF="$t_conf" STUB_LOG="$T/type-cli.jsonl" -- zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" "$tlbl" >/dev/null 2>&1 || tlrc=$?
  (( tlrc == 2 )) && [[ ! -e "$T/type-cli.jsonl" ]] && grep -qx 'EXIT:2' "$wt/logs/$tlbl.done" \
    || fail "非スカラー設定 ($t_conf) で run-impl.sh が EXIT:2 を .done に記録して止まらない（rc=$tlrc）"
done
pass "LANES_STRIP_ENV_FILE の空配列・非空配列・未代入配列・連想配列・整数型はすべて設定の誤り（EXIT:2）として止まる"

# 14-5. 読み取り専用（readonly）の変数: 正しい一覧パスはそのまま使え、誤ったパスや外せない一覧変数は 126 で落ちず EXIT:2 を記録する
ro_ok_conf="$T/ro-valid-path.conf"
print -r -- "readonly LANES_STRIP_ENV_FILE=${(qq)clean_list}" > "$ro_ok_conf"
ro_ok_out="$(run_clean 15 \
  LANES_CONF="$ro_ok_conf" \
  DUMMY_CLEAN_1="ro-valid-secret" \
  -- zsh -fc '
    set -euo pipefail
    LANES_DIR="$1"; source "$1/_common.sh"
    [[ -z "${parameters[DUMMY_CLEAN_1]-}" && "$LANES_STRIP_ENV_FILE" == "$2" ]] && print OK
  ' _ "$LANES_DIR" "$clean_list")" || fail "readonly の正しい LANES_STRIP_ENV_FILE で _common.sh が失敗した: $ro_ok_out"
[[ "$ro_ok_out" == "OK" ]] || fail "readonly の正しい LANES_STRIP_ENV_FILE の結果が期待と違う: $ro_ok_out"
ro_ok_doc="$(run_clean 15 LANES_CONF="$ro_ok_conf" LANES_TOOLS="claude codex" -- zsh -f "$LANES_DIR/lanes-doctor.sh" 2>&1)" \
  || fail "readonly の正しい LANES_STRIP_ENV_FILE で doctor が失敗した: $ro_ok_doc"
[[ "$ro_ok_doc" == *"ok   外す名前の一覧: $clean_list（2 件）"* ]] || fail "readonly の正しい LANES_STRIP_ENV_FILE で doctor の一覧 ok 行が出ない: $ro_ok_doc"

# 誤ったパス・空配列が readonly のときも 126 で落ちず EXIT:2 を .done に残すこと
print -r -- 'readonly LANES_STRIP_ENV_FILE="rel-ro.list"' > "$T/ro-bad-rel.conf"
print -r -- "readonly LANES_STRIP_ENV_FILE=${(qq):-$T/no-such-ro.list}" > "$T/ro-bad-missing.conf"
print -r -- 'readonly -a LANES_STRIP_ENV_FILE=()' > "$T/ro-bad-arr.conf"
for ro_bad_c in "$T/ro-bad-rel.conf" "$T/ro-bad-missing.conf" "$T/ro-bad-arr.conf"; do
  rlbl="ro-bad-${${ro_bad_c:t}%.conf}"
  print -r -- $'EXIT:0\nVERDICT: CLEAN' > "$wt/logs/$rlbl.done"
  rb_rc=0
  run_clean 15 LANES_CONF="$ro_bad_c" STUB_LOG="$T/ro-bad-cli.jsonl" -- zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" "$rlbl" >/dev/null 2>&1 || rb_rc=$?
  (( rb_rc == 2 )) || fail "[$ro_bad_c] 終了コードが 2 ではない（rc=$rb_rc）"
  [[ ! -e "$T/ro-bad-cli.jsonl" ]] || fail "[$ro_bad_c] CLI が起動された"
  grep -qx 'EXIT:2' "$wt/logs/$rlbl.done" || fail "[$ro_bad_c] 前回の DONE が残り EXIT:2 が .done に記録されなかった: $(< "$wt/logs/$rlbl.done")"
done

# 外す対象の変数（一覧の独自変数・固定 15 個・zsh 組み込み PPID・引き継ぎ名）が readonly のときも 126 や素通りにならず EXIT:2 を記録し、値は出さず他の変数は外すこと
ro_var_list="$T/ro-var.list"
printf '%s\n' DUMMY_RO_TARGET DUMMY_NORMAL_TARGET > "$ro_var_list"
cat > "$T/ro-listed-var.conf" <<EOF
readonly DUMMY_RO_TARGET="ro-secret-never-print"
LANES_STRIP_ENV_FILE=${(qq)ro_var_list}
EOF
cat > "$T/ro-fixed-var.conf" <<'EOF'
readonly OPENAI_API_KEY="ro-openai-never-print"
EOF
ppid_list="$T/ppid.list"
print -r -- 'PPID' > "$ppid_list"
print -r -- "LANES_STRIP_ENV_FILE=${(qq)ppid_list}" > "$T/ro-ppid.conf"

for ro_v_spec in "listed:$T/ro-listed-var.conf:" "fixed:$T/ro-fixed-var.conf:" "ppid:$T/ro-ppid.conf:" "pinned:$T/no-such.conf:PPID"; do
  v_kind="${ro_v_spec%%:*}"; v_rest="${ro_v_spec#*:}"
  v_conf="${v_rest%%:*}"; v_pin="${v_rest#*:}"
  vlbl="ro-var-$v_kind"
  print -r -- $'EXIT:0\nVERDICT: CLEAN' > "$wt/logs/$vlbl.done"
  typeset -a v_envs=(LANES_CONF="$v_conf" ANTHROPIC_API_KEY="other-fixed-must-unset" DUMMY_NORMAL_TARGET="other-custom-must-unset" STUB_LOG="$T/ro-v-cli.jsonl")
  [[ -n "$v_pin" ]] && v_envs+=(LANES_STRIP_ENV_PINNED="$v_pin")
  rm -f "$T/ro-v-cli.jsonl"
  rv_rc=0
  rv_err="$(run_clean 15 "${v_envs[@]}" -- zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" "$vlbl" 2>&1)" || rv_rc=$?
  (( rv_rc == 2 )) || fail "[$v_kind] readonly 対象変数で run-impl.sh の終了コードが 2 ではない（rc=$rv_rc）: $rv_err"
  [[ ! -e "$T/ro-v-cli.jsonl" ]] || fail "[$v_kind] readonly 対象変数があるのに CLI が起動された"
  grep -qx 'EXIT:2' "$wt/logs/$vlbl.done" || fail "[$v_kind] .done に EXIT:2 が記録されなかった: $(< "$wt/logs/$vlbl.done")"
  for secret_ro in "ro-secret-never-print" "ro-openai-never-print"; do
    [[ "$rv_err" != *"$secret_ro"* && "$(< "$wt/logs/$vlbl.done")" != *"$secret_ro"* ]] \
      || fail "[$v_kind] エラー出力または .done に readonly 変数の秘密値が出た"
  done

  # set +e の source でも素通りせず rc=2 で止まり、他の外せる変数は外れていること
  se_state="$(run_clean 15 "${v_envs[@]}" -- zsh -fc '
    rc=0
    LANES_DIR="$1"; source "$1/_common.sh" 2>/dev/null || rc=$?
    print -r -- "rc=${rc}:anth=${parameters[ANTHROPIC_API_KEY]-UNSET}"
  ' _ "$LANES_DIR")"
  [[ "$se_state" == "rc=2:anth=UNSET" ]] || fail "[$v_kind] set +e での source 結果が期待と違う: $se_state"

  # doctor でも CLI 未起動で exit 2 になること
  rm -f "$T/ro-v-cli.jsonl"
  rdoc_rc=0
  run_clean 15 "${v_envs[@]}" LANES_TOOLS="claude" -- zsh -f "$LANES_DIR/lanes-doctor.sh" >/dev/null 2>&1 || rdoc_rc=$?
  (( rdoc_rc == 2 )) && [[ ! -e "$T/ro-v-cli.jsonl" ]] \
    || fail "[$v_kind] doctor が readonly 対象変数で CLI 未起動の exit 2 にならない（rc=$rdoc_rc）"
done
pass "readonly の正しい一覧パスはそのまま動き、誤ったパスや外せない readonly 変数は 126 で落ちず CLI 未起動で EXIT:2 を記録する"

# ---- 15. r4 指摘 4 件の回帰確認（readonly 秘密の export 除去・BASH_ENV/ENV 環境での照合再利用と起動し直しシェル固定・探索変数による環境汚染解消）----
# 15-1. 先に外す道と一覧で外す道の両方で、readonly 変数の export 属性が記録前に外れ、python3 や date 等の子プロセスへ値が渡らない
ro_early_conf_seen="$T/ro-early-conf-seen.json"
cat > "$T/ro-early-check.conf" <<'EOF'
python3 -I -c 'import json, os; open(os.environ["RO_EARLY_CONF_SEEN"],"w",encoding="utf-8").write(json.dumps({k: (k in os.environ) for k in ("OPENAI_API_KEY","DUMMY_EARLY_RO","PPID")}))'
EOF
ro_early_out="$(run_clean 15 \
  RO_EARLY_CONF_SEEN="$ro_early_conf_seen" \
  LANES_CONF="$T/ro-early-check.conf" \
  PPID="99999" \
  -- /bin/zsh -fc '
    set -euo pipefail
    export OPENAI_API_KEY="ro-early-fixed-secret"
    readonly OPENAI_API_KEY
    export DUMMY_EARLY_RO="ro-early-pinned-secret"
    readonly DUMMY_EARLY_RO
    LANES_STRIP_ENV_PINNED="DUMMY_EARLY_RO PPID"
    typeset +x LANES_DEFER_CONFIG_ERROR=1
    LANES_DIR="$1"; source "$1/_common.sh"
    [[ "${parameters[OPENAI_API_KEY]-}" != *export* && "${parameters[DUMMY_EARLY_RO]-}" != *export* && -n "${LANES_CONFIG_ERROR:-}" ]] || exit 1
    after="$(python3 -I -c "import json, os; print(json.dumps({k: (k in os.environ) for k in (\"OPENAI_API_KEY\",\"DUMMY_EARLY_RO\",\"PPID\")}))")"
    print -r -- "$after"
  ' _ "$LANES_DIR")"
"$PY_BIN" -I - "$ro_early_conf_seen" "$ro_early_out" <<'PY' || fail "先行除外で readonly 変数の export が外れておらず子へ渡った: conf=$(< "$ro_early_conf_seen") after=$ro_early_out"
import json, sys
want = {"OPENAI_API_KEY": False, "DUMMY_EARLY_RO": False, "PPID": False}
assert json.loads(open(sys.argv[1], encoding="utf-8").read()) == want
assert json.loads(sys.argv[2]) == want
PY

# 一覧で外す道（lanes.conf 内で export + readonly された変数）で、失敗記録を書く lanes_early_target の python3 や .done の date に値が渡らない
ro_spy_bin="$T/ro-spy-bin"; mkdir -p "$ro_spy_bin"
ln -s "$real_py_exe" "$ro_spy_bin/real-python3"
ln -s /bin/date "$ro_spy_bin/real-date"
for spy_tool in python3 date; do
  cat > "$ro_spy_bin/$spy_tool" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(basename dirname);
my $me = basename($0);
my $dir = dirname($0);
if (open(my $fh, '>>', "$dir/spy.log")) {
  my @leaked = grep { exists $ENV{$_} } qw(DUMMY_RO_TARGET OPENAI_API_KEY);
  print $fh "$me:", (@leaked ? "LEAK=" . join(",", @leaked) : "CLEAN"), "\n";
  close($fh);
}
if ($me eq 'python3' && @ARGV == 3 && $ARGV[0] eq '-I' && $ARGV[1] eq '-c' && $ARGV[2] eq 'import sys; print(sys.executable)') {
  print((abs_path($0) // $0), "\n");
  exit 0;
}
exec "$dir/real-$me", @ARGV;
die "exec failed: $!";
EOF
  chmod +x "$ro_spy_bin/$spy_tool"
done

cat > "$T/ro-exp-listed.conf" <<EOF
export DUMMY_RO_TARGET="ro-listed-export-secret"
readonly DUMMY_RO_TARGET
export OPENAI_API_KEY="ro-fixed-export-secret"
readonly OPENAI_API_KEY
LANES_STRIP_ENV_FILE=${(qq)ro_var_list}
EOF
rm -f "$ro_spy_bin/spy.log" "$T/ro-spy-cli.jsonl"
print -r -- $'EXIT:0\nVERDICT: CLEAN' > "$wt/logs/ro-exp-spy.done"
ro_spy_rc=0
run_clean 15 \
  PATH="$ro_spy_bin:$clean_path" \
  LANES_CONF="$T/ro-exp-listed.conf" \
  STUB_LOG="$T/ro-spy-cli.jsonl" \
  -- /bin/zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$T/prompt.md" ro-exp-spy >/dev/null 2>&1 || ro_spy_rc=$?
(( ro_spy_rc == 2 )) || fail "export + readonly 対象変数で run-impl.sh が exit 2 にならない（rc=$ro_spy_rc）"
[[ ! -e "$T/ro-spy-cli.jsonl" ]] || fail "export + readonly 対象変数で CLI が起動された"
grep -qx 'EXIT:2' "$wt/logs/ro-exp-spy.done" || fail "export + readonly 対象変数で .done に EXIT:2 が残らない"
[[ -f "$ro_spy_bin/spy.log" ]] || fail "記録処理の python3 / date スパイが呼ばれていない（検証用意の誤り）"
grep -q '^python3:CLEAN$' "$ro_spy_bin/spy.log" || fail "lanes_early_target 等の python3 に readonly 秘密が漏れたか呼ばれていない: $(< "$ro_spy_bin/spy.log")"
grep -q '^date:CLEAN$' "$ro_spy_bin/spy.log" || fail ".done 記録の date に readonly 秘密が漏れたか呼ばれていない: $(< "$ro_spy_bin/spy.log")"
if grep -q 'LEAK=' "$ro_spy_bin/spy.log"; then fail "失敗記録の子プロセスへ readonly の秘密値が漏れた: $(< "$ro_spy_bin/spy.log")"; fi
pass "先行除外と一覧除外の両方で readonly 変数は typeset -g +x で export が外れ、python3 や date 等の子へ値が渡らない"

# 15-2. 除外の後に BASH_ENV・ENV を消すため、直接呼んだ形では内部の bash と確認コマンドが BASH_ENV を読まず秘密も BASH_ENV・ENV も届かない。
#       キットの呼び出し（rvd_checks_query・run-review.sh）では /bin/bash 起動前に BASH_ENV・ENV を外すため起動設定ファイルが一度も読まれず、
#       かつ reuse=yes で親の記録を使い回せる（Issue #114）。
#       また外す前と内部処理はシェル組み込みと固定の /bin/zsh -f・/bin/bash を使い、確認コマンド自体は外した後の PATH の bash で回る
mkrepo wt-bashenv; wt_be="$REPLY"
be_mark="$T/bashenv-executed.log"
be_post_mark="$T/bashenv-post-strip.log"
safe_be_file="$T/safe-bashenv.sh"
cat > "$safe_be_file" <<'EOF'
[[ -z "${TEST_BE_MARK:-}" ]] || printf 'called\n' >> "$TEST_BE_MARK"
if [[ -z "${OPENAI_API_KEY+x}" && -n "${TEST_BE_POST_MARK:-}" ]]; then
  printf 'post-strip-called\n' >> "$TEST_BE_POST_MARK"
fi
export OPENAI_API_KEY="revived-fixed-from-bashenv"
export DUMMY_BE_SECRET="revived-listed-from-bashenv"
EOF
be_list="$T/be-strip.list"
printf '%s\n' DUMMY_BE_SECRET > "$be_list"
be_conf="$T/be.conf"
print -r -- "LANES_STRIP_ENV_FILE=${(qq)be_list}" > "$be_conf"
be_cache="$T/be-cache/passed.tsv"
be_normal_seen="$T/be-normal-seen.txt"
be_normal_cmd='python3 -I -c '\''import json, os; open(os.environ["TEST_BE_NORMAL_SEEN"],"w",encoding="utf-8").write(json.dumps([os.environ.get("BASH_ENV"), os.environ.get("ENV"), "OPENAI_API_KEY" in os.environ, "DUMMY_BE_SECRET" in os.environ]))'\'''
typeset -a be_envs=(
  TEST_BE_MARK="$be_mark"
  TEST_BE_POST_MARK="$be_post_mark"
  TEST_BE_NORMAL_SEEN="$be_normal_seen"
  CHK_CACHE="$be_cache"
  LANES_CHECK_CMD="$be_normal_cmd"
  LANES_CONF="$be_conf"
  BASH_ENV="$safe_be_file"
  ENV="$safe_be_file"
  OPENAI_API_KEY="be-fixed-secret"
  DUMMY_BE_SECRET="be-listed-secret"
)
rm -f "$be_mark" "$be_post_mark" "$be_normal_seen"
be_chk0="$(run_clean 30 "${be_envs[@]}" -- /bin/bash "$LANES_DIR/chk-run.sh" "$wt_be" 49997 "$T/be-out0" 2>&1)"
[[ "$be_chk0" == *'recorded=tree '* ]] || fail "BASH_ENV 付き chk-run.sh が記録しない: $be_chk0"
# 除外後の内部 bash と確認コマンドは BASH_ENV を一度も読まないこと（初回の除外前読込を成功条件にはしない）
[[ ! -e "$be_post_mark" ]] \
  || fail "通常実行で除外後の内部 bash または確認コマンドが BASH_ENV を読んだ: $(< "$be_post_mark")"
"$PY_BIN" -I - "$be_normal_seen" <<'PY' || fail "BASH_ENV 付き chk-run.sh の確認コマンド環境が期待外: $(< "$be_normal_seen")"
import json, sys
assert json.loads(open(sys.argv[1], encoding="utf-8").read()) == [None, None, False, False]
PY

# 同じ BASH_ENV / ENV 付き環境から rvd_checks_query と run-review.sh（LANES_REVIEW_REQUIRE_CHECKS=1 付き）を呼ぶと、
# /bin/bash を起動する前のサブシェルで BASH_ENV・ENV を外すため起動設定ファイルが一度も読まれず（印が作られず）、かつ reuse=yes で使い回せる
rm -f "$be_mark" "$be_post_mark"
be_q_res="$(run_clean 15 "${be_envs[@]}" -- /bin/zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
  rvd_checks_query "$1" "$2"
  print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
' _ "$LANES_DIR" "$wt_be")" || fail "BASH_ENV 付き rvd_checks_query が失敗した"
[[ "$be_q_res" == "yes:" ]] || fail "BASH_ENV 付き rvd_checks_query が reuse=yes にならない: $be_q_res"
[[ ! -e "$be_mark" && ! -e "$be_post_mark" ]] \
  || fail "rvd_checks_query の照合で BASH_ENV が読まれた: $(cat "$be_mark" "$be_post_mark" 2>/dev/null || true)"

rm -f "$be_mark" "$be_post_mark"
run_clean 60 "${be_envs[@]}" LANES_REVIEW_REQUIRE_CHECKS=1 \
  -- /bin/zsh -f "$LANES_DIR/run-review.sh" "$wt_be" "$T/prompt.md" rev-be-r1 --base origin/develop --round 1 >/dev/null 2>&1
[[ ! -e "$be_mark" && ! -e "$be_post_mark" ]] \
  || fail "run-review.sh の照合で BASH_ENV が読まれた: $(cat "$be_mark" "$be_post_mark" 2>/dev/null || true)"
grep -qx 'EXIT:0' "$wt_be/logs/rev-be-r1.done" || fail "BASH_ENV + LANES_REVIEW_REQUIRE_CHECKS=1 の run-review.sh が EXIT:0 で終わらない: $(< "$wt_be/logs/rev-be-r1.done")"
grep -q '^- 必須検証: 親の chk-run の記録を使用（head ' "$wt_be/logs/rev-be-r1.evidence.md" \
  || fail "BASH_ENV 付き run-review.sh が親の chk-run 記録を使い回せない: $(grep '必須検証' "$wt_be/logs/rev-be-r1.evidence.md" || true)"

# chk-run.sh は通常実行でも問い合わせでも、場所解決をシェル組み込みで行い、起動し直しも補助シェルも固定の /bin/zsh -f・/bin/bash を使う。
# 作業ツリーの中の偽の dirname・zsh・bash を PATH の先頭に置いて（/ を含まない起動も含め）、どれも一切起動されない（印が残らない）こと
be_shbin="$wt_be/.venv/bin"; mkdir -p "$be_shbin"
be_exclude="$("$GIT_BIN" -C "$wt_be" rev-parse --git-path info/exclude)"
mkdir -p "${be_exclude:h}"
print -r -- '.venv/' >> "$be_exclude"
be_spy_marks="$T/be-spy-marks"; mkdir -p "$be_spy_marks"
for tool_name in dirname zsh bash; do
  cat > "$be_shbin/$tool_name" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
use File::Basename qw(basename);
my $d = $ENV{TEST_BE_SPY_MARKS};
if (defined $d && open(my $fh, '>>', "$d/" . basename($0) . "-called.log")) {
  print $fh "called\n";
  close($fh);
}
exit 99;
EOF
  chmod +x "$be_shbin/$tool_name"
  TEST_BE_SPY_MARKS="$be_spy_marks" "$be_shbin/$tool_name" >/dev/null 2>&1 || true
  [[ -f "$be_spy_marks/$tool_name-called.log" ]] || fail "偽 $tool_name の事前動作確認で印が付かない（シングルクォート入りパス耐性の欠陥）"
done
rm -f "$be_spy_marks"/*.log(N)
# 問い合わせ（--query）では偽 dirname・zsh・bash のどれも一度も起動されないこと
be_q_fake_rc=0
be_q_fake="$(run_clean 15 \
  TEST_BE_SPY_MARKS="$be_spy_marks" \
  CHK_CACHE="$T/be-cache3/passed.tsv" \
  LANES_CHECK_CMD="/usr/bin/true" \
  LANES_CONF="$be_conf" \
  DUMMY_BE_SECRET="be-spy-secret" \
  PATH="$be_shbin:$clean_path" \
  -- /bin/zsh -fc 'cd "$1" && exec /bin/bash chk-run.sh "$2" --query' _ "$LANES_DIR" "$wt_be" 2>&1)" || be_q_fake_rc=$?
(( be_q_fake_rc == 1 )) && [[ "$be_q_fake" == "reuse=no reason=no-record" ]] || fail "偽ツール PATH での未記録 --query が期待外 (rc=$be_q_fake_rc): $be_q_fake"
for tool_name in dirname zsh bash; do
  [[ ! -e "$be_spy_marks/$tool_name-called.log" ]] || fail "chk-run.sh --query が PATH 先頭の偽 $tool_name を起動した"
done
# 本実行では偽 bash を「除外済みかを確かめて /bin/bash へつなぐラッパー」に置き換え、dirname・zsh は未起動、確認コマンドはラッパー bash で回り、
# 続く rvd_checks_query ではラッパー bash も dirname・zsh も一切起動されず reuse=yes になること
be_wrap_bash="$T/be-wrap-bash"; mkdir -p "$be_wrap_bash"
cat > "$be_wrap_bash/bash" <<'EOF'
#!/usr/bin/perl
use strict;
use warnings;
my $d = $ENV{TEST_BE_SPY_MARKS};
if (defined $d && open(my $fh, '>>', "$d/wrap-bash-called.log")) {
  my $st = (exists $ENV{OPENAI_API_KEY} || exists $ENV{DUMMY_BE_SECRET}) ? "LEAK" : "CLEAN";
  print $fh "$st\n";
  close($fh);
}
exec '/bin/bash', @ARGV;
die "exec failed: $!";
EOF
chmod +x "$be_wrap_bash/bash"
rm -f "$be_shbin/bash"
typeset -a be_spy_envs=(
  TEST_BE_SPY_MARKS="$be_spy_marks"
  CHK_CACHE="$T/be-cache3/passed.tsv"
  LANES_CHECK_CMD="/usr/bin/true"
  LANES_CONF="$be_conf"
  OPENAI_API_KEY="be-spy-fixed-secret"
  DUMMY_BE_SECRET="be-spy-secret"
  PATH="$be_wrap_bash:$be_shbin:$clean_path"
)
rm -f "$be_spy_marks"/*.log(N)
be_chk3="$(run_clean 30 "${be_spy_envs[@]}" -- /bin/zsh -fc 'cd "$1" && exec /bin/bash chk-run.sh "$2" 49997 "$3"' _ "$LANES_DIR" "$wt_be" "$T/be-out3" 2>&1)"
[[ "$be_chk3" == *'recorded=tree '* ]] || fail "PATH 先頭にラッパー bash・偽 dirname・zsh を置いた chk-run.sh（/ 無し起動）が記録しない: $be_chk3"
for tool_name in dirname zsh; do
  [[ ! -e "$be_spy_marks/$tool_name-called.log" ]] || fail "chk-run.sh 本実行が PATH 先頭の偽 $tool_name を起動した"
done
[[ -f "$be_spy_marks/wrap-bash-called.log" && "$(< "$be_spy_marks/wrap-bash-called.log")" == "CLEAN" ]] \
  || fail "確認コマンドが PATH 先頭の bash で回っていないか除外前の鍵が漏れた: $(cat "$be_spy_marks/wrap-bash-called.log" 2>/dev/null || true)"
rm -f "$be_spy_marks"/*.log(N)
be_q="$(run_clean 15 "${be_spy_envs[@]}" -- /bin/zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
  rvd_checks_query "$1" "$2"
  print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
' _ "$LANES_DIR" "$wt_be")" || fail "[固定シェル] 照合が失敗した"
[[ "$be_q" == "yes:" ]] || fail "[固定シェル] 同じ PATH で記録したのに使い回せない: $be_q"
for tool_name in dirname zsh; do
  [[ ! -e "$be_spy_marks/$tool_name-called.log" ]] || fail "chk-run.sh の問い合わせが PATH 先頭の偽 $tool_name を起動した"
done
[[ ! -e "$be_spy_marks/wrap-bash-called.log" ]] || fail "rvd_checks_query の問い合わせが PATH 先頭の bash を起動した"
rm -rf "$wt_be/.venv"
# lanes.conf.example に旧仕様の「chk-run.sh には効かない」が残っておらず、chk-run.sh にも効く案内があること
example_conf_path="${LANES_DIR:h}/lanes.conf.example"
[[ -f "$example_conf_path" ]] || fail "lanes.conf.example が無い: $example_conf_path"
! grep -q 'chk-run\.sh には効かない' "$example_conf_path" || fail "lanes.conf.example に旧仕様「chk-run.sh には効かない」が残っている"
grep -q 'chk-run\.sh' "$example_conf_path" || fail "lanes.conf.example に chk-run.sh への言及が無い"
pass "キットの問い合わせでは起動設定を一度も読まず、直接実行でも除外後に再読込せず、内部処理は PATH の偽ツールを起動せず確認コマンドは PATH の bash で回る"

# 15-3. 呼び出し元が dir・root・cand・real・bash_bin・target_zsh・_lanes_pinned_shell・cache_base・CHK_STRIPPED_NAMES 等を export していても、
#       chk-run.sh の確認コマンド環境・照合の環境・振り分け先へ渡す環境が変わらない
mkrepo wt-noshadow; wt_ns="$REPLY"
ns_cache="$T/ns-cache/passed.tsv"
ns_chk_seen="$T/ns-chk-seen.json"
ns_child_seen="$T/ns-child-seen.json"
ns_chk_cmd='python3 -I -c '\''import json, os; keys=("cache_base","cache_parent","cache_trimmed","stripped_key","CHK_STRIPPED_NAMES","dir","DUMMY_STRIP_A"); open(os.environ["TEST_NS_CHK_OUT"],"w",encoding="utf-8").write(json.dumps({k: os.environ.get(k) for k in keys}))'\'''
ns_stub_cmd='python3 -I -c '\''import json, os; keys=("dir","root","cand","real","bash_bin","target_zsh","_lanes_pinned_shell","cache_base","CHK_STRIPPED_NAMES","DUMMY_STRIP_A"); open(os.environ["STUB_ENV_OUT"],"w",encoding="utf-8").write(json.dumps({k: os.environ.get(k) for k in keys}))'\'''

typeset -a ns_caller_envs=(
  LANES_CONF="$T/reuse.conf"
  CHK_CACHE="$ns_cache"
  LANES_CHECK_CMD="$ns_chk_cmd"
  TEST_NS_CHK_OUT="$ns_chk_seen"
  DUMMY_STRIP_A="ns-caller-secret"
  dir="caller-dir-val"
  root="caller-root-val"
  cand="caller-cand-val"
  real="caller-real-val"
  bash_bin="caller-bash-bin-val"
  target_zsh="caller-target-zsh-val"
  _lanes_pinned_shell="caller-pinned-shell-val"
  cache_base="X"
  cache_parent="P"
  cache_trimmed="T"
  stripped_key="S"
  CHK_STRIPPED_NAMES="Y"
  STUB_ENV_OUT="$ns_child_seen"
  STUB_RUN="$ns_stub_cmd"
)

ns_chk_out="$(run_clean 30 "${ns_caller_envs[@]}" -- /bin/bash "$LANES_DIR/chk-run.sh" "$wt_ns" 49997 "$T/ns-out" 2>&1)"
[[ "$ns_chk_out" == *'recorded=tree '* ]] || fail "環境非汚染検証の chk-run.sh が記録しない: $ns_chk_out"
"$PY_BIN" -I - "$ns_chk_seen" <<'PY' || fail "chk-run.sh の確認コマンドへ渡された環境変数が内部変数で上書きされたか消えた: $(< "$ns_chk_seen")"
import json, sys
got = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert got == {
    "cache_base": "X",
    "cache_parent": "P",
    "cache_trimmed": "T",
    "stripped_key": "S",
    "CHK_STRIPPED_NAMES": "Y",
    "dir": "caller-dir-val",
    "DUMMY_STRIP_A": None,
}, got
PY
# cache_base や CHK_STRIPPED_NAMES の値を変えると照合で input-changed になること
for changed_var in "cache_base=X2" "CHK_STRIPPED_NAMES=Y2"; do
  ns_chg_rc=0
  ns_chg_out="$(run_clean 15 "${ns_caller_envs[@]}" "$changed_var" -- /bin/bash "$LANES_DIR/chk-run.sh" "$wt_ns" --query 2>&1)" || ns_chg_rc=$?
  (( ns_chg_rc == 1 )) && [[ "$ns_chg_out" == "reuse=no reason=input-changed" ]] \
    || fail "$changed_var の変更が chk-run.sh --query で検出されない (rc=$ns_chg_rc): $ns_chg_out"
done

run_clean 60 "${ns_caller_envs[@]}" \
  -- /bin/zsh -f "$LANES_DIR/run-review.sh" "$wt_ns" "$T/prompt.md" rev-ns-r1 --base origin/develop --round 1 >/dev/null 2>&1
grep -qx 'EXIT:0' "$wt_ns/logs/rev-ns-r1.done" || fail "環境非汚染検証の run-review.sh が EXIT:0 でない: $(< "$wt_ns/logs/rev-ns-r1.done")"
grep -q '^- 必須検証: 親の chk-run の記録を使用（head ' "$wt_ns/logs/rev-ns-r1.evidence.md" \
  || fail "dir や cache_base 等を export していると親の chk-run 記録を使い回せない: $(grep '必須検証' "$wt_ns/logs/rev-ns-r1.evidence.md" || true)"
"$PY_BIN" -I - "$ns_child_seen" <<'PY' || fail "振り分け先へ渡された環境変数が書き換わったか消えた: $(< "$ns_child_seen")"
import json, sys
got = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert got == {
    "dir": "caller-dir-val",
    "root": "caller-root-val",
    "cand": "caller-cand-val",
    "real": "caller-real-val",
    "bash_bin": "caller-bash-bin-val",
    "target_zsh": "caller-target-zsh-val",
    "_lanes_pinned_shell": "caller-pinned-shell-val",
    "cache_base": "X",
    "CHK_STRIPPED_NAMES": "Y",
    "DUMMY_STRIP_A": None,
}, got
PY

# 対照: dir 無しで記録した後に dir を export して照合したとき、local dir に隠されて古い記録と誤一致せず input-changed になること
ns_cache2="$T/ns-cache2/passed.tsv"
ns_chk2="$(run_clean 30 CHK_CACHE="$ns_cache2" LANES_CHECK_CMD="/usr/bin/true" -- /bin/bash "$LANES_DIR/chk-run.sh" "$wt_ns" 49997 "$T/ns-out2" 2>&1)"
[[ "$ns_chk2" == *'recorded=tree '* ]] || fail "dir 無しの対照記録に失敗: $ns_chk2"
ns_q2="$(run_clean 15 CHK_CACHE="$ns_cache2" LANES_CHECK_CMD="/usr/bin/true" dir="added-after-record" -- /bin/zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$1/_common.sh"; lanes_python_pin "$2"; source "$1/review-dedup.zsh"
  rvd_checks_query "$1" "$2"
  print -r -- "$RVD_CHECKS_REUSE:$RVD_CHECKS_REASON"
' _ "$LANES_DIR" "$wt_ns")"
[[ "$ns_q2" == "no:input-changed" ]] || fail "後から export した dir が隠されて古い記録と誤一致した: $ns_q2"
pass "dir・root・cand・real・bash_bin・target_zsh・_lanes_pinned_shell が export されていても照合・振り分け環境と指紋再利用を変えない"

print -r -- "PASS: $count 件 / EXIT:0"
