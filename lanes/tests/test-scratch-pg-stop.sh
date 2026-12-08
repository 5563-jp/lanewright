#!/bin/zsh -f
# pg_ctl stop -w が postmaster.pid 消失時点で 0 で戻った後、プロセス本体の消滅がわずかに遅れても
# 後片付けが停止を確認して先へ進み、上限を超えても残る場合は従来どおり消さずに止まることを確かめる（Issue #85）。
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
setopt NO_BG_NICE
SOURCE_DIR="${0:A:h:h}"
T="$(mktemp -d "${LANES_SCRATCH:-$TMPDIR}/pg-stop.XXXXXX")"
export LANES_SCRATCH_ROOT="$T/scratch" LANES_ARCHIVE_ROOT="$T/archive" LANES_NOTIFY=0
export TEST_DOWNLOADS="$T/downloads"
mkdir -p "$T/lanes" "$T/bin"
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,cleanup-after-merge.sh} "$T/lanes/"
python3 - "$T/lanes/cleanup-after-merge.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
p.write_text(p.read_text().replace('local dl="$HOME/Downloads"', 'local dl="$TEST_DOWNLOADS"'))
PY

count=0; fake_pid=""
typeset -a all_fake_pids
all_fake_pids=()
stop_fake_pg() {
  if [[ -n "$fake_pid" ]]; then
    kill "$fake_pid" 2>/dev/null || true
    wait "$fake_pid" 2>/dev/null || true
    fake_pid=""
  fi
}
finish() {
  stop_fake_pg
  cd /
  rm -rf -- "$T"
}
trap finish EXIT INT TERM HUP
fail() { print -u2 -- "FAIL: $*（ログ: $T/out）"; [[ -f "$T/out" ]] && cat "$T/out" >&2; exit 1; }
ok() { count=$((count + 1)); print -- "ok $count $*"; }

# テストの一時フォルダの中だけで動く偽の postgres / pg_ctl / ps / lsof
cat > "$T/bin/fake-pg.py" <<'PY'
import os, pathlib, sys, time
data_dir = pathlib.Path(sys.argv[1])
mode = sys.argv[2]
stop_flag = pathlib.Path(sys.argv[3])
ready_flag = pathlib.Path(sys.argv[4])
os.chdir(data_dir)
ready_flag.write_text("ready\n")
while not stop_flag.exists():
    time.sleep(0.02)
if mode == "delayed":
    time.sleep(1.2)
    sys.exit(0)
while True:
    time.sleep(1.0)
PY

export REAL_PS="$(command -v ps)" REAL_LSOF="$(command -v lsof)"
cat > "$T/bin/ps" <<'MOCK'
#!/bin/zsh -f
if [[ "${4:-}" == "${PG_TEST_PID:-}" ]]; then
  kill -0 "$PG_TEST_PID" 2>/dev/null || exit 1
  case "${2:-}" in
    uid=) id -u ;;
    comm=) print postgres ;;
    lstart=) LC_ALL=C TZ=UTC date -r "$PG_TEST_START" '+%a %b %d %H:%M:%S %Y' ;;
    *) exec "$REAL_PS" "$@" ;;
  esac
else
  exec "$REAL_PS" "$@"
fi
MOCK

cat > "$T/bin/lsof" <<'MOCK'
#!/bin/zsh -f
if [[ "${3:-}" == "${PG_TEST_PID:-}" ]]; then
  kill -0 "$PG_TEST_PID" 2>/dev/null || exit 1
  print -r -- "p$PG_TEST_PID"
  print -r -- "fcwd"
  print -r -- "n${PG_TEST_DATA:A}"
else
  exec "$REAL_LSOF" "$@"
fi
MOCK

cat > "$T/bin/pg_ctl" <<'MOCK'
#!/bin/zsh -f
datadir=""
while (( $# > 0 )); do
  case "$1" in
    -D) datadir="$2"; shift 2 ;;
    *) shift ;;
  esac
done
print invoked >> "$TEST_PG_CALLS"
[[ -n "$datadir" ]] && rm -f -- "$datadir/postmaster.pid"
print stop > "$PG_STOP_FLAG"
exit 0
MOCK
chmod +x "$T/bin/ps" "$T/bin/lsof" "$T/bin/pg_ctl"

new_pg_case() {
  local name="$1" mode="$2" i
  stop_fake_pg
  case_root="$T/$name"; repo="$case_root/repo"; wt="$case_root/wt"
  git init -q --bare "$case_root/origin.git"
  git init -q -b develop "$repo"; lanes_test_assert_repo "$repo"
  git -C "$repo" config user.name you; git -C "$repo" config user.email you@example.com
  print -- 'logs/' > "$repo/.gitignore"
  print initial > "$repo/a"; git -C "$repo" add .; git -C "$repo" commit -qm 'test: 初期化'
  git -C "$repo" checkout -qb feature
  print feature > "$repo/a"; git -C "$repo" commit -qam 'test: 変更'
  git -C "$repo" checkout -q develop; git -C "$repo" merge -q --ff-only feature
  git -C "$repo" remote add origin "$case_root/origin.git"; git -C "$repo" push -q origin develop feature
  git -C "$repo" worktree add -q "$wt" feature
  d="$LANES_SCRATCH_ROOT/repo/lane-$name"; mkdir -p "$d/pg"
  printf 'worktree=%s\nlabel=lane-%s\n' "$wt" "$name" > "$d/.lane"
  export PG_STOP_FLAG="$case_root/stop-flag" TEST_PG_CALLS="$case_root/pg-calls"
  ready_flag="$case_root/ready-flag"
  python3 "$T/bin/fake-pg.py" "$d/pg" "$mode" "$PG_STOP_FLAG" "$ready_flag" &
  fake_pid=$!
  all_fake_pids+=("$fake_pid")
  for (( i = 0; i < 500; i++ )); do
    [[ -f "$ready_flag" ]] && break
    sleep 0.02
  done
  [[ -f "$ready_flag" ]] && kill -0 "$fake_pid" 2>/dev/null || fail "偽の postgres が起動しない: $name"
  export PG_TEST_PID="$fake_pid" PG_TEST_DATA="$d/pg" PG_TEST_START="$(date +%s)"
  printf '%s\n%s\n%s\n' "$fake_pid" "$d/pg" "$PG_TEST_START" > "$d/pg/postmaster.pid"
  cd "$T"
}

run_cleanup() {
  PATH="$T/bin:$PATH" zsh "$T/lanes/cleanup-after-merge.sh" "$wt" "$@" > "$T/out" 2>&1
}

# 1) postmaster.pid が消えて pg_ctl が 0 で戻った後、約 1.2 秒遅れて終わる偽の postgres:
#    dry-run は停止せず照合 OK、--apply は終了を待って停止を確認し scratch と worktree を削除する
new_pg_case delayed delayed
rc=0; run_cleanup || rc=$?
[[ "$rc" == 0 && ! -e "$TEST_PG_CALLS" && -f "$d/pg/postmaster.pid" ]] && kill -0 "$fake_pid" \
  && grep -q '\[dry-run\] 一時 PostgreSQL の実体照合 OK' "$T/out" \
  || fail "dry-run の実体照合が期待どおりでない（rc=$rc）"
checked_pid="$fake_pid"
rc=0; run_cleanup --apply || rc=$?
[[ "$rc" == 0 && ! -d "$d" && ! -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && grep -q '\[apply\] 一時 PostgreSQL の停止を確認' "$T/out" \
  || fail "遅れて終了する偽 postgres の停止を確認できない（rc=$rc）"
! kill -0 "$checked_pid" 2>/dev/null || fail "偽の postgres が残っている"
wait "$checked_pid" 2>/dev/null || true
fake_pid=""
ok 'postmaster.pid 消失後に遅れて終了する偽 postgres の停止を確認して後片付け完了'

# 2) 待ちの上限を過ぎても偽の postgres が終わらないときは、追加の停止要求も削除もせず exit 7 で止まる
new_pg_case timeout hang
rc=0; LANES_TEST_PG_STOP_WAIT_SEC=0.4 run_cleanup --apply || rc=$?
[[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && kill -0 "$fake_pid" 2>/dev/null \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "上限超過時に安全側（exit 7・未削除・直接停止なし）で止まらない（rc=$rc）"
stop_fake_pg
ok '待ちの上限を過ぎても終了しない偽 postgres では削除せず exit 7 で停止'

# 3) 待ち時間を 0 にすると、遅れて終了する偽 postgres では停止を確認できず exit 7 で止まる（守りが効いている確認）
new_pg_case zero-wait delayed
rc=0; LANES_TEST_PG_STOP_WAIT_SEC=0 run_cleanup --apply || rc=$?
[[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "待ち時間 0 なのに遅れて終了する偽 postgres を停止済み扱いした（rc=$rc）"
stop_fake_pg
ok '待ち時間 0 では遅れて終了する偽 postgres を未確認として保全'

# 4) 内部設定 LANES_TEST_PG_STOP_WAIT_SEC の不正値は pg_ctl を呼ばず安全側（exit 7）で止まる
new_pg_case bad-wait hang
for bad_wait in bad -1 nan inf 61; do
  rc=0; LANES_TEST_PG_STOP_WAIT_SEC="$bad_wait" run_cleanup --apply || rc=$?
  [[ "$rc" == 7 && ! -e "$TEST_PG_CALLS" && -f "$d/pg/postmaster.pid" && -d "$wt" ]] && kill -0 "$fake_pid" 2>/dev/null \
    || fail "不正な待ち時間 '$bad_wait' で pg_ctl を呼んだか削除した（rc=$rc）"
done
stop_fake_pg
ok '不正な待ち時間指定では pg_ctl を呼ばず安全側で保全'

for p in "${all_fake_pids[@]}"; do
  ! kill -0 "$p" 2>/dev/null || fail "偽の postgres が終了時に残っている: $p"
done
ok '起動した偽の postgres をすべて停止確認'

print -- "PASS: $count 件"
