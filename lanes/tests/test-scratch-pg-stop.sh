#!/bin/zsh -f
# pg_ctl stop -w が postmaster.pid 消失時点で 0 で戻った後、プロセス本体の消滅がわずかに遅れても
# 後片付けが停止を確認して先へ進み、上限超過・待機中の postmaster.pid 再作成・停止要求後の番号再利用では
# 従来どおり消さずに止まることを確かめる（Issue #85）。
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

count=0
fake_pid=""; fake_lock=""; fake_exit_flag=""
trigger_pid=""; trigger_stop_flag=""
typeset -a all_fake_locks
all_fake_locks=()

# ロックファイルが排他ロック中（＝このテストが起動した偽プロセス自身がまだ生存中）かを確認する。
# PID 番号だけで生存を見ないため、終了直後に別プロセスへ番号が再利用されても誤認しない。
fake_pg_alive() {
  local lockfile="$1"
  [[ -n "$lockfile" && -f "$lockfile" ]] || return 1
  python3 - "$lockfile" <<'PY'
import errno, fcntl, os, sys
try:
    fd = os.open(sys.argv[1], os.O_RDONLY)
except FileNotFoundError:
    sys.exit(1)
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError as e:
    os.close(fd)
    if e.errno in (errno.EACCES, errno.EAGAIN):
        sys.exit(0)
    raise
fcntl.flock(fd, fcntl.LOCK_UN)
os.close(fd)
sys.exit(1)
PY
}

stop_trigger() {
  if [[ -n "$trigger_stop_flag" ]]; then
    print stop > "$trigger_stop_flag" 2>/dev/null || true
  fi
  if [[ -n "$trigger_pid" ]]; then
    wait "$trigger_pid" 2>/dev/null || true
    trigger_pid=""
  fi
  trigger_stop_flag=""
}

stop_fake_pg() {
  local i
  stop_trigger
  if [[ -n "$fake_exit_flag" ]]; then
    print exit > "$fake_exit_flag" 2>/dev/null || true
  fi
  if [[ -n "$fake_pid" ]]; then
    for (( i = 0; i < 150; i++ )); do
      fake_pg_alive "$fake_lock" || break
      sleep 0.02
    done
    # 終了指示後も同じ実体がロックを握り続けている異常時のみシグナルを送る（ロック保持中は PID 再利用が起きない）
    if fake_pg_alive "$fake_lock"; then
      kill "$fake_pid" 2>/dev/null || true
      for (( i = 0; i < 50; i++ )); do
        fake_pg_alive "$fake_lock" || break
        sleep 0.02
      done
      if fake_pg_alive "$fake_lock"; then
        kill -9 "$fake_pid" 2>/dev/null || true
      fi
    fi
    wait "$fake_pid" 2>/dev/null || true
    fake_pid=""
  fi
  fake_lock=""; fake_exit_flag=""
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
# 偽の postgres はケース専用のロックを保持し、終了指示ファイル（exit_flag）が置かれるまで生存する
cat > "$T/bin/fake-pg.py" <<'PY'
import fcntl, os, pathlib, sys, time
data_dir = pathlib.Path(sys.argv[1])
lock_path = pathlib.Path(sys.argv[2])
exit_flag = pathlib.Path(sys.argv[3])
ready_flag = pathlib.Path(sys.argv[4])
os.chdir(data_dir)
lock_fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
ready_flag.write_text("ready\n")
deadline = time.monotonic() + 120.0
while not exit_flag.exists() and time.monotonic() < deadline:
    time.sleep(0.02)
sys.exit(0)
PY

export REAL_PS="$(command -v ps)" REAL_LSOF="$(command -v lsof)"
cat > "$T/bin/ps" <<'MOCK'
#!/bin/zsh -f
if [[ "${4:-}" == "${PG_TEST_PID:-}" ]]; then
  kill -0 "$PG_TEST_PID" 2>/dev/null || exit 1
  reuse=""
  if [[ -n "${PG_AFTER_STOP_REUSE:-}" && -n "${PG_STOP_FLAG:-}" && -f "$PG_STOP_FLAG" ]]; then
    reuse="$PG_AFTER_STOP_REUSE"
  fi
  case "${2:-}" in
    uid=)
      if [[ "$reuse" == owner ]]; then print 98765; else id -u; fi ;;
    comm=)
      if [[ "$reuse" == comm ]]; then print other-proc; else print postgres; fi ;;
    lstart=)
      ts="$PG_TEST_START"
      [[ "$reuse" == time ]] && ts=$(( PG_TEST_START + 10 ))
      LC_ALL=C TZ=UTC date -r "$ts" '+%a %b %d %H:%M:%S %Y' ;;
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
  if [[ -n "${PG_AFTER_STOP_REUSE:-}" && -n "${PG_STOP_FLAG:-}" && -f "$PG_STOP_FLAG" ]]; then
    print -r -- "n/nonexistent-reused-cwd"
  else
    print -r -- "n${PG_TEST_DATA:A}"
  fi
else
  exec "$REAL_LSOF" "$@"
fi
MOCK

cat > "$T/bin/pg_ctl" <<'MOCK'
#!/bin/zsh -f
zmodload zsh/system
lock_fd=""
if [[ -n "${PG_CTL_LOCK:-}" ]]; then
  : >> "$PG_CTL_LOCK"
  zsystem flock -f lock_fd "$PG_CTL_LOCK"
fi
datadir=""
while (( $# > 0 )); do
  case "$1" in
    -D) datadir="$2"; shift 2 ;;
    *) shift ;;
  esac
done
print invoked >> "$TEST_PG_CALLS"
[[ -n "$datadir" ]] && rm -f -- "$datadir/postmaster.pid"
if [[ "${PG_RECREATE_IN_PGCTL:-}" == broken-symlink && -n "$datadir" ]]; then
  ln -s "$datadir/no-such-target" "$datadir/postmaster.pid"
fi
if [[ -n "${PG_EXIT_IN_PGCTL:-}" ]]; then
  print exit > "$PG_EXIT_IN_PGCTL"
  for (( i = 0; i < 150; i++ )); do
    [[ ! -f "${PG_WAIT_LOCK_IN_PGCTL:-}" ]] && break
    python3 -c '
import errno, fcntl, os, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError as e:
    sys.exit(0 if e.errno in (errno.EACCES, errno.EAGAIN) else 2)
sys.exit(1)
' "$PG_WAIT_LOCK_IN_PGCTL" || break
    sleep 0.02
  done
fi
print stop > "$PG_STOP_FLAG"
exit 0
MOCK
chmod +x "$T/bin/ps" "$T/bin/lsof" "$T/bin/pg_ctl"

new_pg_case() {
  local name="$1" i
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
  export PG_STOP_FLAG="$case_root/stop-flag" PG_CTL_LOCK="$case_root/pgctl.lock" TEST_PG_CALLS="$case_root/pg-calls"
  unset PG_AFTER_STOP_REUSE
  fake_lock="$case_root/fake-pg.lock"
  fake_exit_flag="$case_root/exit-flag"
  ready_flag="$case_root/ready-flag"
  python3 "$T/bin/fake-pg.py" "$d/pg" "$fake_lock" "$fake_exit_flag" "$ready_flag" &
  fake_pid=$!
  all_fake_locks+=("$fake_lock")
  for (( i = 0; i < 500; i++ )); do
    [[ -f "$ready_flag" ]] && break
    sleep 0.02
  done
  [[ -f "$ready_flag" ]] && fake_pg_alive "$fake_lock" || fail "偽の postgres が起動しない: $name"
  export PG_TEST_PID="$fake_pid" PG_TEST_DATA="$d/pg" PG_TEST_START="$(date +%s)"
  printf '%s\n%s\n%s\n' "$fake_pid" "$d/pg" "$PG_TEST_START" > "$d/pg/postmaster.pid"
  cd "$T"
}

# pg_ctl が postmaster.pid を消して終了した後に、必要なら新しい postmaster.pid を置いてから偽プロセスを終了させる合図役
start_after_pgctl_trigger() {
  local recreate_pidfile="${1:-0}"
  local max_sec=$(( ${TEST_CLEANUP_TIMEOUT_SEC:-60} + 5 ))
  stop_trigger
  trigger_stop_flag="$case_root/trigger-stop"
  (
    local end_at=$(( SECONDS + max_sec ))
    while (( SECONDS < end_at )); do
      [[ -f "$trigger_stop_flag" ]] && exit 0
      [[ -f "$PG_STOP_FLAG" ]] && ! fake_pg_alive "$PG_CTL_LOCK" && break
      sleep 0.02
    done
    [[ -f "$trigger_stop_flag" || ! -f "$PG_STOP_FLAG" ]] && exit 0
    # stop_scratch_pg が pg_ctl 終了後の最初の生存確認に入る猶予を置いてから状態を遷移させる
    sleep 0.1
    [[ -f "$trigger_stop_flag" ]] && exit 0
    if [[ "$recreate_pidfile" == 1 ]]; then
      printf '99999\n%s\n%s\n' "$d/pg" "$(( PG_TEST_START + 5 ))" > "$d/pg/postmaster.pid"
    fi
    print exit > "$fake_exit_flag"
  ) &
  trigger_pid=$!
}

# 実装の待ち上限が壊れて無限待機になった場合でもテスト全体が止まらないよう、新しいセッションごと時間上限で回収する
run_cleanup() {
  local limit="${TEST_CLEANUP_TIMEOUT_SEC:-60}"
  PATH="$T/bin:$PATH" python3 - "$limit" "$T/out" "$T/lanes/cleanup-after-merge.sh" "$wt" "$@" <<'PY'
import os, signal, subprocess, sys
limit = float(sys.argv[1])
out_path = sys.argv[2]
cmd = ["zsh", *sys.argv[3:]]
with open(out_path, "wb") as out:
    p = subprocess.Popen(cmd, stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        sys.exit(p.wait(timeout=limit))
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            p.wait(timeout=2.0)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            p.wait()
        out.write(b"\n[test-timeout] cleanup-after-merge.sh exceeded TEST_CLEANUP_TIMEOUT_SEC\n")
        sys.exit(124)
PY
}

# 1) postmaster.pid が消えて pg_ctl が 0 で戻った後、合図を受けて遅れて終わる偽の postgres:
#    dry-run は停止せず照合 OK、--apply は終了を待って停止を確認し scratch と worktree を削除する
new_pg_case delayed
rc=0; run_cleanup || rc=$?
[[ "$rc" == 0 && ! -e "$TEST_PG_CALLS" && -f "$d/pg/postmaster.pid" ]] && fake_pg_alive "$fake_lock" \
  && grep -q '\[dry-run\] 一時 PostgreSQL の実体照合 OK' "$T/out" \
  || fail "dry-run の実体照合が期待どおりでない（rc=$rc）"
start_after_pgctl_trigger 0
rc=0; run_cleanup --apply || rc=$?
stop_trigger
[[ "$rc" == 0 && ! -d "$d" && ! -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && grep -q '\[apply\] 一時 PostgreSQL の停止を確認' "$T/out" \
  || fail "遅れて終了する偽 postgres の停止を確認できない（rc=$rc）"
! fake_pg_alive "$fake_lock" || fail "偽の postgres が残っている"
stop_fake_pg
ok 'postmaster.pid 消失後に遅れて終了する偽 postgres の停止を確認して後片付け完了'

# 2) 待ちの上限を過ぎても偽の postgres が終わらないときは、追加の停止要求も削除もせず exit 7 で止まる
new_pg_case timeout
rc=0; LANES_TEST_PG_STOP_WAIT_SEC=0.4 run_cleanup --apply || rc=$?
[[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && fake_pg_alive "$fake_lock" \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "上限超過時に安全側（exit 7・未削除・直接停止なし）で止まらない（rc=$rc）"
stop_fake_pg
ok '待ちの上限を過ぎても終了しない偽 postgres では削除せず exit 7 で停止'

# 3) 待ち時間を 0 にすると、判定完了まで生存している偽 postgres では停止を確認できず exit 7 で止まる（負荷非依存）
new_pg_case zero-wait
rc=0; LANES_TEST_PG_STOP_WAIT_SEC=0 run_cleanup --apply || rc=$?
[[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && fake_pg_alive "$fake_lock" \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "待ち時間 0 なのに生存中の偽 postgres を停止済み扱いした（rc=$rc）"
stop_fake_pg
ok '待ち時間 0 では未終了の偽 postgres を未確認として保全'

# 4) 内部設定 LANES_TEST_PG_STOP_WAIT_SEC の不正値は pg_ctl を呼ばず安全側（exit 7）で止まる
new_pg_case bad-wait
for bad_wait in bad -1 nan inf 61; do
  rc=0; LANES_TEST_PG_STOP_WAIT_SEC="$bad_wait" run_cleanup --apply || rc=$?
  [[ "$rc" == 7 && ! -e "$TEST_PG_CALLS" && -f "$d/pg/postmaster.pid" && -d "$wt" ]] && fake_pg_alive "$fake_lock" \
    || fail "不正な待ち時間 '$bad_wait' で pg_ctl を呼んだか削除した（rc=$rc）"
done
stop_fake_pg
ok '不正な待ち時間指定では pg_ctl を呼ばず安全側で保全'

# 5) 停止待ちの間、または元プロセス消滅直後に同じデータ領域へ新しい postmaster.pid（壊れたリンク等の中身不問）が
#    作られた場合は、元プロセスが終了していても削除せず exit 7 で止まる
new_pg_case pidfile-recreated
start_after_pgctl_trigger 1
rc=0; run_cleanup --apply || rc=$?
stop_trigger
[[ "$rc" == 7 && -f "$d/pg/postmaster.pid" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "待機中に postmaster.pid が再作成されたのに削除したか追加停止した（rc=$rc）"
stop_fake_pg
new_pg_case pidfile-broken-link
rc=0
PG_RECREATE_IN_PGCTL=broken-symlink PG_EXIT_IN_PGCTL="$fake_exit_flag" PG_WAIT_LOCK_IN_PGCTL="$fake_lock" \
  run_cleanup --apply || rc=$?
[[ "$rc" == 7 && -L "$d/pg/postmaster.pid" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "元プロセス消滅済みかつ壊れたリンクの postmaster.pid 再出現で削除したか追加停止した（rc=$rc）"
stop_fake_pg
ok '待機中・消滅後に postmaster.pid が再作成されたら（壊れたリンクを含む）削除も追加停止もせず exit 7 で保全'

# 6) pg_ctl が戻った後に同じプロセス番号が別プロセス（開始時刻・実行名・所有者のいずれか不一致）として残る場合も exit 7 で保全
new_pg_case pid-reuse
for reuse_kind in time comm owner; do
  rm -f -- "$PG_STOP_FLAG" "$TEST_PG_CALLS"
  printf '%s\n%s\n%s\n' "$fake_pid" "$d/pg" "$PG_TEST_START" > "$d/pg/postmaster.pid"
  rc=0; PG_AFTER_STOP_REUSE="$reuse_kind" LANES_TEST_PG_STOP_WAIT_SEC=0.2 run_cleanup --apply || rc=$?
  [[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
    && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
    && fake_pg_alive "$fake_lock" \
    && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
    || fail "停止要求後の番号再利用（$reuse_kind）で削除したか追加停止した（rc=$rc）"
done
stop_fake_pg
ok '停止要求後に同じ番号が別プロセスとして残る場合は削除せず exit 7 で保全'

for lock in "${all_fake_locks[@]}"; do
  ! fake_pg_alive "$lock" || fail "偽の postgres が終了時に残っている: $lock"
done
ok '起動した偽の postgres をすべて停止確認'

print -- "PASS: $count 件"
