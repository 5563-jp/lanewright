#!/bin/zsh -f
# Claude Code の Stop フック（lanes/hooks/claude-stop-watch-guard.sh）のテスト。
# 本物の見張りは回さず、--check の出力を返す偽の lanes-watch.sh・作り物のセッションの番号・見張りの心拍の記録（印）で確かめる。
# 印は本物の lanes_watch.write_heartbeat で書く。最後に、本物の lanes-watch.sh --until-wake（偽の見回りですぐ終わる）が
# 既定の場所に書いた記録を、フックが同じ設定で読めることを通しで確かめる（環境変数の LANES_RUNS_ROOT と、設定ファイル〔LANES_CONF〕だけの両方）。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-stop-guard.XXXXXX")"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
hook="$LANES_DIR/hooks/claude-stop-watch-guard.sh"
count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# 偽の lanes-watch.sh: --check で GUARD_TEST_OUT の中身を出す（空なら何も出さずに失敗）
fake="$T/lanes-watch.sh"
print -r -- '#!/bin/zsh -f
[[ "$1" == --check ]] || exit 9
[[ -n "${GUARD_TEST_OUT:-}" ]] || exit 1
print -r -- "$GUARD_TEST_OUT"
[[ "$GUARD_TEST_OUT" == "WATCH OK"* ]] && exit 0 || exit 1' > "$fake"
export LANES_WATCH_GUARD_WATCH="$fake"
# 記録の場所: LANES_WATCH_HEARTBEAT（無いときは LANES_RUNS_ROOT の下。最後の通しの確認で使う）
export LANES_RUNS_ROOT="$T/runs"
hb="$T/hb"
export LANES_WATCH_HEARTBEAT="$hb"
# 作り物のセッションの番号（UUID の形。実行時に組み立てる）
new_session() { python3 -I -c 'import uuid; print(uuid.uuid4())'; }
me="$(new_session)"; someone="$(new_session)"
[[ -n "$me" && -n "$someone" && "$me" != "$someone" ]] || fail "作り物のセッションの番号を作れない"

# 印を書く: <記録のパス> <session（空なら印なし）>。見張りと同じ書き方（本物の write_heartbeat）
mark() {
  python3 -I -B - "$LANES_DIR" "$1" "$2" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import lanes_watch
lanes_watch.write_heartbeat(Path(sys.argv[2]), "Thu Jan  1 00:00:00 2026", "QUIET", session=sys.argv[3] or None)
PY
}

dead_running=$'WATCH DEAD\nLANES RUNNING 2（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 0 件'
dead_waiting=$'WATCH STALE age=1200 pid=5\nLANES RUNNING 0（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 1 件'
dead_idle=$'WATCH DEAD\nLANES RUNNING 0（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 0 件'
ok_running=$'WATCH OK age=30 pid=5\nLANES RUNNING 2（うち STALLED 0）\n直近10分 DONE（次工程待ち）: 1 件'

# フックを動かす: <標準入力の JSON> <--check の出力>。出力を $got、終了コードを $rc に入れる。
# 20 秒で終わらなければ（記録を開くところで待ち続けたなど）止めて失敗にする
run_hook() {
  local in="$1" out="$2" n=0 pid
  print -r -- "$in" > "$T/hook.in"
  GUARD_TEST_OUT="$out" zsh -f "$hook" < "$T/hook.in" > "$T/hook.out" 2>/dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    n=$(( n + 1 ))
    if (( n > 200 )); then
      kill "$pid" 2>/dev/null || true
      # 待ち続けている読み手（FIFO を開こうとしている子）がいれば、書き手として一度開いて抜けさせる
      [[ -p "$hb" ]] && python3 -I -c 'import os,sys
try: os.close(os.open(sys.argv[1], os.O_WRONLY | os.O_NONBLOCK))
except OSError: pass' "$hb"
      fail "フックが 20 秒で終わらない"
    fi
    sleep 0.1
  done
  rc=0; wait "$pid" || rc=$?
  got="$(<"$T/hook.out")"
}
hook_input() {   # <session_id（JSON の値として埋め込む文字列）> <stop_hook_active>
  print -r -- "{\"session_id\":$1,\"transcript_path\":\"$T/no-such.jsonl\",\"stop_hook_active\":$2}"
}

# <期待 block|none> <説明> <session_id（文字列）> <stop_hook_active> <--check の出力>
case_run() {
  local want="$1" name="$2" sess="$3" active="$4" out="$5"
  run_hook "$(hook_input "\"$sess\"" "$active")" "$out"
  expect "$want" "$name"
}
expect() {   # <期待 block|none> <説明>（直前の run_hook の結果を見る）
  local want="$1" name="$2"
  (( rc == 0 )) || fail "$name: フックが 0 以外で終わった（$rc）"
  if [[ "$want" == block ]]; then
    print -r -- "$got" | python3 -I -c 'import json,sys
d=json.load(sys.stdin); assert d["decision"]=="block" and "--until-wake" in d["reason"]' 2>/dev/null || fail "$name: 止めていない（出力: $got）"
  else
    [[ -z "$got" ]] || fail "$name: 止めるべきでないのに出力がある（$got）"
  fi
  pass "$name"
}

# ---- 印がこのセッション（このセッションが見張りを起動した）----
mark "$hb" "$me"
case_run block "見張りを起動したセッションで、見張りが死にレーンが動いていれば止める" "$me" false "$dead_running"
case_run block "見張りが古く、次工程待ちがあれば止める" "$me" false "$dead_waiting"
case_run block "記録の pid が使い回されて --check が DEAD でも、印がこのセッションなら止める" "$me" false $'WATCH DEAD\nLANES RUNNING 1（うち STALLED 0）'
case_run none "見張りが生きていれば止めない" "$me" false "$ok_running"
case_run none "動いているレーンも次工程待ちも無ければ止めない" "$me" false "$dead_idle"
case_run none "止めた後の 2 回目（stop_hook_active）は止めない" "$me" true "$dead_running"
case_run none "--check が何も返さなければ止めない" "$me" false ""

# ---- 印がこのセッションでない ----
case_run none "別のセッションが起動した見張りの印しか無ければ止めない" "$someone" false "$dead_running"
case_run none "印に 1 文字足した番号のセッションは止めない（完全一致）" "${me}0" false "$dead_running"
case_run none "印の先頭だけ同じ番号のセッションは止めない（完全一致）" "${me[1,-2]}" false "$dead_running"
case_run none "大文字にした番号のセッションは止めない（完全一致）" "${(U)me}" false "$dead_running"
mark "$hb" ""
case_run none "印の無い記録（常駐の見張り・更新前の見張り）なら止めない" "$me" false "$dead_running"
rm -f -- "$hb"
case_run none "見張りの記録が無ければ止めない" "$me" false "$dead_running"
# 形の違う番号は、記録に同じ値があっても比べない
print -r -- '{"epoch": 1, "pid": 5, "lstart": "x", "result": "QUIET", "session": "a b"}' > "$hb"
case_run none "形の違うセッションの番号は比べない（止めない）" "a b" false "$dead_running"
# 大きすぎる記録は読まない（64 KiB を超えたら印なし）
python3 -I - "$hb" "$me" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump({"epoch": 1, "pid": 5, "lstart": "x", "result": "QUIET", "pad": "x" * 70000, "session": sys.argv[2]}, f)
PY
case_run none "64 KiB を超える記録は読まず、止めない" "$me" false "$dead_running"

# ---- 記録が普通のファイルでない（辿らない・待たない）----
rm -f -- "$hb"; mark "$T/real-hb" "$me"; ln -s "$T/real-hb" "$hb"
case_run none "記録が symlink なら、先に印があっても辿らず止めない" "$me" false "$dead_running"
rm -f -- "$hb"; mkfifo "$hb"
case_run none "記録が FIFO なら、待たずに止めない" "$me" false "$dead_running"
rm -f -- "$hb"; mkdir "$hb"
case_run none "記録の場所がフォルダなら止めない" "$me" false "$dead_running"
rmdir -- "$hb"; mark "$hb" "$me"

# ---- 入力が変 ----
run_hook 'こわれた入力' "$dead_running"; expect none "壊れた入力では止めない"
run_hook "{\"transcript_path\":\"$T/x.jsonl\",\"stop_hook_active\":false}" "$dead_running"; expect none "session_id が無ければ止めない"
run_hook "$(hook_input 12345 false)" "$dead_running"; expect none "session_id が文字列でなければ止めない"
run_hook '["not", "a", "dict"]' "$dead_running"; expect none "入力が辞書でなければ止めない"

# ---- 通し: 本物の見張りが既定の場所に書いた印を、フックが同じ設定で読む ----
unset LANES_WATCH_HEARTBEAT
monitor="$T/monitor.sh"
print -r -- '#!/bin/zsh -f
print -r -- "$GUARD_TEST_MONITOR"' > "$monitor"
watch_real() {   # <偽の見回りの 1 行目> <CLAUDE_CODE_SESSION_ID（空なら渡さない）> <lanes-watch.sh の引数…>
  local line="$1" sess="$2"; shift 2
  if [[ -n "$sess" ]]; then
    env GUARD_TEST_MONITOR="$line" CLAUDE_CODE_SESSION_ID="$sess" LANES_WATCH_MONITOR="$monitor" \
      zsh -f "$LANES_DIR/lanes-watch.sh" "$@" >/dev/null 2>&1
  else
    env -u CLAUDE_CODE_SESSION_ID GUARD_TEST_MONITOR="$line" LANES_WATCH_MONITOR="$monitor" \
      zsh -f "$LANES_DIR/lanes-watch.sh" "$@" >/dev/null 2>&1
  fi
}
watch_real "WAKE: テスト" "$me" --until-wake --quick-interval 0 || fail "本物の見張り（--until-wake）が終わらなかった"
[[ -f "$T/runs/.lanes-watch.heartbeat" ]] || fail "本物の見張りが既定の場所に記録を書いていない"
case_run block "本物の --until-wake の見張りが既定の場所に書いた印で、起動したセッションを止める" "$me" false "$dead_running"
case_run none "本物の見張りを起動していないセッションは止めない" "$someone" false "$dead_running"
watch_real "WAKE: テスト" "$someone" --check || true
watch_real "WAKE: テスト" "$someone" --until-wake --help || fail "--help が失敗した"
case_run block "別のセッションの --check・--help では印が変わらない（起動したセッションのまま）" "$me" false "$dead_running"
case_run none "別のセッションの --check・--help では、そのセッションの印にならない" "$someone" false "$dead_running"
watch_real QUIET "$me" --quick-interval 0 --max-hours 0.0003 || fail "本物の常駐の見張りが終わらなかった"
case_run none "常駐（--until-wake なし）の見張りが動き始めたら、前の印は消える" "$me" false "$dead_running"
watch_real "WAKE: テスト" "" --until-wake --quick-interval 0 || fail "本物の見張り（セッションなし）が終わらなかった"
case_run none "セッションの番号の無い環境で起動した見張りは、どのセッションの印にもならない" "$me" false "$dead_running"

# ---- 通し: 記録の場所を設定ファイル（LANES_CONF）だけで決める ----
# フックは Claude Code 本体の環境で動き、シェルの設定の export は届かない。利用者は設定ファイルに LANES_RUNS_ROOT を書く。
# 環境変数を外し、設定ファイルの値（~ を含む。二重引用の既定値なので ~ のまま Python へ渡り、見張りとフックの両方が展開する）だけで、
# 見張りが書いた印をフックが読むことを確かめる。設定ファイルは標準出力に書き・標準入力を読むが、フックの入力と出力（JSON）は崩れない。
# 一時フォルダの中で動かす（~ の展開が壊れても、相対の ~/… は一時フォルダの中を指す）
unset LANES_RUNS_ROOT LANES_WATCH_HEARTBEAT
export HOME="$T/home" LANES_CONF="$T/conf/lanes.conf"
mkdir -p -- "$HOME" "${LANES_CONF:h}"
cd -- "$T"
print -r -- 'echo noisy-conf
read -r _ || true
LANES_RUNS_ROOT="${LANES_RUNS_ROOT:-~/runs-conf}"' > "$LANES_CONF"
watch_real "WAKE: テスト" "$me" --until-wake --quick-interval 0 </dev/null || fail "本物の見張り（設定ファイルの場所）が終わらなかった"
[[ -f "$HOME/runs-conf/.lanes-watch.heartbeat" ]] || fail "本物の見張りが設定ファイルの場所（~ を展開した先）に記録を書いていない"
case_run block "設定ファイルだけで決めた場所の印で、起動したセッションを止める（設定ファイルの入出力はフックの JSON に混ざらない）" "$me" false "$dead_running"
case_run none "設定ファイルだけで決めた場所でも、見張りを起動していないセッションは止めない（設定ファイルの出力も出さない）" "$someone" false "$dead_running"
print -r -- "PASS: stop guard（$count 件）"
