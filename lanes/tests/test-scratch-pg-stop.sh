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
T="${T:A}"
REAL_PY="$(command -v python3 || true)"
[[ -n "$REAL_PY" && "$REAL_PY" == /* && -x "$REAL_PY" ]] || { print -u2 -- "FAIL: python3 が見つからない"; exit 1; }
WRAP_PY="$T/pywrap/python3"
export PG_REAL_PYTHON="$REAL_PY" PG_SITE_DIR="$T/site"
export LANES_SCRATCH_ROOT="$T/scratch" LANES_ARCHIVE_ROOT="$T/archive" LANES_NOTIFY=0
export TEST_DOWNLOADS="$T/downloads"
mkdir -p "$T/lanes" "$T/bin" "$T/site" "$T/pywrap"
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,cleanup-after-merge.sh} "$T/lanes/"
python3 - "$T/lanes/cleanup-after-merge.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
p.write_text(p.read_text().replace('local dl="$HOME/Downloads"', 'local dl="$TEST_DOWNLOADS"'))
PY

count=0
_finished=0
fake_pid=""; fake_lock=""; fake_exit_flag=""
cleanup_runner_pid=""
RUNNER_ABORT_FLAG="$T/runner-abort"
typeset -a all_fake_locks all_fake_exits all_fake_pids
all_fake_locks=(); all_fake_exits=(); all_fake_pids=()

# ロックファイルが排他ロック中（＝このテストが起動したプロセス自身がまだ生存中）かを確認する。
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
fake_pg_stopped() { ! fake_pg_alive "$1"; }

stop_cleanup_runner() {
  print abort > "$RUNNER_ABORT_FLAG" 2>/dev/null || true
  if [[ -n "$cleanup_runner_pid" ]]; then
    wait "$cleanup_runner_pid" 2>/dev/null || true
    cleanup_runner_pid=""
  fi
}

# 偽プロセスの停止は終了指示ファイルと起動した子の wait 回収のみで行う（番号指定の kill は使わない）
stop_fake_pg() {
  if [[ -n "$fake_exit_flag" ]]; then
    print exit > "$fake_exit_flag" 2>/dev/null || true
  fi
  if [[ -n "$fake_pid" ]]; then
    wait "$fake_pid" 2>/dev/null || true
    fake_pid=""
  fi
  fake_lock=""; fake_exit_flag=""
}

finish() {
  (( _finished )) && return 0
  _finished=1
  local ef pid
  stop_cleanup_runner
  stop_fake_pg
  for ef in "${all_fake_exits[@]}"; do
    [[ -n "$ef" ]] && { print exit > "$ef" 2>/dev/null || true; }
  done
  for pid in "${all_fake_pids[@]}"; do
    [[ -n "$pid" ]] && { wait "$pid" 2>/dev/null || true; }
  done
  cd /
  rm -rf -- "$T"
}
trap 'finish; exit 130' INT
trap 'finish; exit 143' TERM
trap 'finish; exit 129' HUP
trap 'finish; exit 142' ALRM
trap finish EXIT
fail() { print -u2 -- "FAIL: $*（ログ: $T/out）"; [[ -f "$T/out" ]] && cat "$T/out" >&2; exit 1; }
ok() { count=$((count + 1)); print -- "ok $count $*"; }
require_hook_loaded() {
  [[ -f "$PG_HOOK_LOG" ]] && grep -qx 'loaded' "$PG_HOOK_LOG" \
    || fail "停止待ちの Python に見張りが入っていない（${1}）"
}

# テストの一時フォルダの中だけで動く偽の postgres / pg_ctl / ps / lsof と観測フック・待機役
# 偽の postgres はケース専用のロックを保持し、終了指示ファイル（exit_flag）が置かれるまで生存する（異常時は上限秒数で自動終了）
cat > "$T/bin/fake-pg.py" <<'PY'
import fcntl, os, pathlib, sys, time
data_dir = pathlib.Path(sys.argv[1])
lock_path = pathlib.Path(sys.argv[2])
exit_flag = pathlib.Path(sys.argv[3])
ready_flag = pathlib.Path(sys.argv[4])
life_sec = max(120.0, float(os.environ.get("TEST_CLEANUP_TIMEOUT_SEC", "60")) + 60.0)
os.chdir(data_dir)
lock_fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
ready_flag.write_text("ready\n")
deadline = time.monotonic() + life_sec
while not exit_flag.exists() and time.monotonic() < deadline:
    time.sleep(0.02)
sys.exit(0)
PY

# stop_scratch_pg の Python プロセスだけを識別し、pg_ctl 終了後の最初の生存確認（os.kill(pid, 0)）と待機（time.sleep）を観測・同期する
cat > "$T/site/sitecustomize.py" <<'PY'
import fcntl, os, pathlib, sys, time

_orig_kill = os.kill
_orig_sleep = time.sleep
_first_alive_seen = False
_held_lock_fds = []

def _is_stop_pg_proc():
    return (
        len(sys.argv) == 4
        and sys.argv[0] == "-"
        and sys.argv[1].endswith("/postmaster.pid")
        and sys.argv[2] in ("0", "1")
    )

def _ensure_hold_lock():
    hold_path = os.environ.get("PG_HOLD_LOCK_IN_STOP", "")
    if hold_path and not _held_lock_fds and _is_stop_pg_proc():
        fd = os.open(hold_path, os.O_CREAT | os.O_RDWR, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        _held_lock_fds.append(fd)

def _hook_kill(pid, sig):
    global _first_alive_seen
    _ensure_hold_lock()
    res = _orig_kill(pid, sig)
    if sig == 0 and _is_stop_pg_proc():
        stop_flag = os.environ.get("PG_STOP_FLAG", "")
        target = os.environ.get("PG_TEST_PID", "")
        if stop_flag and target and pid == int(target) and os.path.exists(stop_flag):
            poll_log = os.environ.get("PG_POLL_LOG", "")
            if poll_log:
                with open(poll_log, "a", encoding="utf-8") as f:
                    f.write("alive\n")
            if not _first_alive_seen:
                _first_alive_seen = True
                if os.environ.get("PG_RECREATE_PIDFILE_AFTER_FIRST_ALIVE", "") == "1":
                    pmf = pathlib.Path(sys.argv[1])
                    started = int(os.environ.get("PG_TEST_START", "0")) + 5
                    pmf.write_text(f"99999\n{pmf.parent}\n{started}\n", encoding="utf-8")
                exit_after = os.environ.get("PG_EXIT_AFTER_FIRST_ALIVE", "")
                if exit_after:
                    pathlib.Path(exit_after).write_text("exit\n", encoding="utf-8")
    return res

def _hook_sleep(secs):
    _ensure_hold_lock()
    if _is_stop_pg_proc():
        stop_flag = os.environ.get("PG_STOP_FLAG", "")
        sleep_log = os.environ.get("PG_SLEEP_LOG", "")
        if stop_flag and sleep_log and os.path.exists(stop_flag):
            with open(sleep_log, "a", encoding="utf-8") as f:
                f.write(f"{secs}\n")
    return _orig_sleep(secs)

os.kill = _hook_kill
time.sleep = _hook_sleep
if _is_stop_pg_proc():
    _hook_log = os.environ.get("PG_HOOK_LOG", "")
    if _hook_log:
        with open(_hook_log, "a", encoding="utf-8") as _f:
            _f.write("loaded\n")
PY

# cleanup-after-merge.sh の親補助 Python は "$LANES_PY" -I -X utf8 で動くため PYTHONPATH を読まない（Issue #109）。
# 入口から LANES_PY_FIXED でこの包み役を渡し、stop_scratch_pg（-I -X utf8 - <…/postmaster.pid> <0|1> <pg_ctl>）のときだけ
# -I -X utf8 を保ったまま sitecustomize を読み込んで標準入力を __main__ として実行する。それ以外はそのまま本物の Python へ exec する。
cat > "$WRAP_PY" <<'WRAP'
#!/bin/zsh -f
if (( $# == 7 )) && [[ "$1" == "-I" && "$2" == "-X" && "$3" == "utf8" && "$4" == "-" && "$5" == */postmaster.pid && ( "$6" == "0" || "$6" == "1" ) ]]; then
  exec "$PG_REAL_PYTHON" -I -X utf8 -c '
def _run():
    import os, sys
    b = __builtins__
    sys.argv[0] = "-"
    s = os.environ["PG_SITE_DIR"]
    sys.modules.pop("sitecustomize", None)
    sys.path.insert(0, s)
    import sitecustomize
    assert os.path.realpath(getattr(sitecustomize, "__file__", None) or "") == os.path.realpath(os.path.join(s, "sitecustomize.py"))
    if sys.path and sys.path[0] == s:
        sys.path.pop(0)
    code = compile(sys.stdin.buffer.read(), "<stdin>", "exec")
    g = globals()
    g.clear()
    g.update({"__name__": "__main__", "__doc__": None, "__package__": None, "__loader__": None, "__spec__": None, "__builtins__": b})
    exec(code, g)
_run()
' "$5" "$6" "$7"
fi
exec "$PG_REAL_PYTHON" "$@"
WRAP
chmod +x "$WRAP_PY"

# 新しいセッションで後片付けを起動し、期限超過時だけでなくシグナル中断・中断ファイル検出時にも子のグループを停止・回収する待機役
cat > "$T/bin/run-cleanup.py" <<'PY'
import os, signal, subprocess, sys, time

limit = float(sys.argv[1])
out_path = sys.argv[2]
abort_flag = sys.argv[3]
cmd = ["zsh", *sys.argv[4:]]

got_sig = 0
in_wait = False

class _Interrupted(BaseException):
    pass

def _on_sig(signum, _frame):
    global got_sig
    if not got_sig:
        got_sig = signum
    if in_wait:
        raise _Interrupted()

for _s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGALRM):
    signal.signal(_s, _on_sig)

def _group_alive(pgid):
    try:
        os.killpg(pgid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True

def _stop_group(p):
    pgid = p.pid
    try:
        os.killpg(pgid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    deadline = time.monotonic() + 2.0
    while time.monotonic() < deadline:
        if p.poll() is not None and not _group_alive(pgid):
            break
        time.sleep(0.02)
    if p.poll() is None or _group_alive(pgid):
        try:
            os.killpg(pgid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        deadline = time.monotonic() + 2.0
        while time.monotonic() < deadline:
            if p.poll() is not None and not _group_alive(pgid):
                break
            time.sleep(0.02)
    try:
        p.wait(timeout=1.0)
    except subprocess.TimeoutExpired:
        pass

if got_sig or os.path.exists(abort_flag):
    sys.exit(128 + (got_sig or int(signal.SIGTERM)))

with open(out_path, "wb") as out:
    p = subprocess.Popen(cmd, stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        deadline = time.monotonic() + limit
        while True:
            if got_sig or os.path.exists(abort_flag):
                raise _Interrupted()
            rem = deadline - time.monotonic()
            if rem <= 0:
                raise subprocess.TimeoutExpired(cmd, limit)
            in_wait = True
            try:
                rc = p.wait(timeout=min(0.05, rem))
                in_wait = False
                break
            except subprocess.TimeoutExpired:
                in_wait = False
        if got_sig or os.path.exists(abort_flag):
            raise _Interrupted()
    except subprocess.TimeoutExpired:
        in_wait = False
        _stop_group(p)
        out.write(b"\n[test-timeout] cleanup-after-merge.sh exceeded TEST_CLEANUP_TIMEOUT_SEC\n")
        sys.exit(124)
    except BaseException:
        in_wait = False
        _stop_group(p)
        sys.exit(128 + (got_sig or int(signal.SIGTERM)))
sys.exit(rc)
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
  local name="$1" ready_end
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
  export PG_POLL_LOG="$case_root/poll-calls" PG_SLEEP_LOG="$case_root/sleep-calls" PG_HOOK_LOG="$case_root/hook-loaded"
  unset PG_AFTER_STOP_REUSE PG_EXIT_AFTER_FIRST_ALIVE PG_RECREATE_PIDFILE_AFTER_FIRST_ALIVE PG_HOLD_LOCK_IN_STOP
  fake_lock="$case_root/fake-pg.lock"
  fake_exit_flag="$case_root/exit-flag"
  ready_flag="$case_root/ready-flag"
  python3 "$T/bin/fake-pg.py" "$d/pg" "$fake_lock" "$fake_exit_flag" "$ready_flag" &
  fake_pid=$!
  all_fake_locks+=("$fake_lock")
  all_fake_exits+=("$fake_exit_flag")
  all_fake_pids+=("$fake_pid")
  ready_end=$(( SECONDS + ${TEST_CLEANUP_TIMEOUT_SEC:-60} ))
  while (( SECONDS < ready_end )); do
    [[ -f "$ready_flag" ]] && break
    sleep 0.02
  done
  [[ -f "$ready_flag" ]] && fake_pg_alive "$fake_lock" || fail "偽の postgres が起動しない: $name"
  export PG_TEST_PID="$fake_pid" PG_TEST_DATA="$d/pg" PG_TEST_START="$(date +%s)"
  printf '%s\n%s\n%s\n' "$fake_pid" "$d/pg" "$PG_TEST_START" > "$d/pg/postmaster.pid"
  cd "$T"
}

# 実装の待ち上限が壊れて無限待機になった場合や中断時にもテスト全体や孤児が残らないよう、待機役経由で時間上限・中断回収付きで実行する
start_cleanup_bg() {
  local limit="${TEST_CLEANUP_TIMEOUT_SEC:-60}"
  rm -f -- "$RUNNER_ABORT_FLAG"
  LANES_PY_FIXED="$WRAP_PY" PATH="$T/bin:$PATH" python3 "$T/bin/run-cleanup.py" \
    "$limit" "$T/out" "$RUNNER_ABORT_FLAG" "$T/lanes/cleanup-after-merge.sh" "$wt" "$@" &
  cleanup_runner_pid=$!
}

run_cleanup() {
  local run_rc=0
  start_cleanup_bg "$@"
  wait "$cleanup_runner_pid" 2>/dev/null || run_rc=$?
  cleanup_runner_pid=""
  return "$run_rc"
}

# 1) postmaster.pid が消えて pg_ctl が 0 で戻った後、最初の生存確認が「生存」を観測した印を受けて終わる偽の postgres:
#    dry-run は停止せず照合 OK、--apply は終了を待って停止を確認し scratch と worktree を削除する（それぞれ独立した偽プロセスで検証）
new_pg_case delayed-dry
rc=0; run_cleanup || rc=$?
[[ "$rc" == 0 && ! -e "$TEST_PG_CALLS" && ! -e "$PG_POLL_LOG" && ! -e "$PG_SLEEP_LOG" && -f "$d/pg/postmaster.pid" ]] \
  && fake_pg_alive "$fake_lock" \
  && grep -q '\[dry-run\] 一時 PostgreSQL の実体照合 OK' "$T/out" \
  || fail "dry-run の実体照合が期待どおりでない（rc=$rc）"
stop_fake_pg

new_pg_case delayed-apply
rc=0; PG_EXIT_AFTER_FIRST_ALIVE="$fake_exit_flag" run_cleanup --apply || rc=$?
require_hook_loaded delayed-apply
[[ "$rc" == 0 && ! -d "$d" && ! -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && [[ -s "$PG_POLL_LOG" && -s "$PG_SLEEP_LOG" ]] \
  && grep -q '\[apply\] 一時 PostgreSQL の停止を確認' "$T/out" \
  || fail "初回生存確認後に終了する偽 postgres の停止を確認できない（rc=$rc）"
fake_pg_stopped "$fake_lock" || fail "偽の postgres が残っている"
stop_fake_pg
ok 'postmaster.pid 消失後に初回の生存確認と同期して終了する偽 postgres の停止を確認して後片付け完了'

# 2) 待ちの上限を過ぎても偽の postgres が終わらないときは、追加の停止要求も削除もせず exit 7 で止まる
new_pg_case timeout
rc=0; LANES_TEST_PG_STOP_WAIT_SEC=0.4 run_cleanup --apply || rc=$?
require_hook_loaded timeout
[[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && [[ -s "$PG_POLL_LOG" && -s "$PG_SLEEP_LOG" ]] \
  && fake_pg_alive "$fake_lock" \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "上限超過時に安全側（exit 7・未削除・直接停止なし）で止まらない（rc=$rc）"
stop_fake_pg
ok '待ちの上限を過ぎても終了しない偽 postgres では削除せず exit 7 で停止'

# 3) 待ち時間を 0 にすると、初回の生存確認だけを 1 回行い待機処理（sleep）を一切呼ばずに exit 7 で止まる
new_pg_case zero-wait
rc=0; LANES_TEST_PG_STOP_WAIT_SEC=0 run_cleanup --apply || rc=$?
require_hook_loaded zero-wait
[[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && [[ -f "$PG_POLL_LOG" && "$(wc -l < "$PG_POLL_LOG" | tr -d ' ')" == 1 && ! -e "$PG_SLEEP_LOG" ]] \
  && fake_pg_alive "$fake_lock" \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "待ち時間 0 で待機処理を呼んだか、生存中の偽 postgres を停止済み扱いした（rc=$rc）"
stop_fake_pg
ok '待ち時間 0 では待機処理を呼ばず未終了の偽 postgres を未確認として保全'

# 4) 内部設定 LANES_TEST_PG_STOP_WAIT_SEC の不正値は入力ごとに独立した偽プロセスで検証し、pg_ctl を呼ばず安全側（exit 7）で止まる
bad_idx=0
for bad_wait in bad -1 nan inf 61; do
  bad_idx=$((bad_idx + 1))
  new_pg_case "bad-wait-$bad_idx"
  rc=0; LANES_TEST_PG_STOP_WAIT_SEC="$bad_wait" run_cleanup --apply || rc=$?
  [[ "$rc" == 7 && ! -e "$TEST_PG_CALLS" && ! -e "$PG_SLEEP_LOG" && -f "$d/pg/postmaster.pid" && -d "$wt" ]] && fake_pg_alive "$fake_lock" \
    || fail "不正な待ち時間 '$bad_wait' で pg_ctl を呼んだか削除した（rc=$rc）"
  stop_fake_pg
done
ok '不正な待ち時間指定では独立検証ごとに pg_ctl を呼ばず安全側で保全'

# 5) 停止待ちの間（初回生存確認直後）、または元プロセス消滅直後に同じデータ領域へ新しい postmaster.pid（壊れたリンク等の中身不問）が
#    作られた場合は、元プロセスが終了していても削除せず exit 7 で止まる
new_pg_case pidfile-recreated
rc=0
PG_RECREATE_PIDFILE_AFTER_FIRST_ALIVE=1 PG_EXIT_AFTER_FIRST_ALIVE="$fake_exit_flag" run_cleanup --apply || rc=$?
require_hook_loaded pidfile-recreated
[[ "$rc" == 7 && -f "$d/pg/postmaster.pid" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && [[ -s "$PG_POLL_LOG" ]] \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "待機中に postmaster.pid が再作成されたのに削除したか追加停止した（rc=$rc）"
stop_fake_pg

new_pg_case pidfile-broken-link
rc=0
PG_RECREATE_IN_PGCTL=broken-symlink PG_EXIT_IN_PGCTL="$fake_exit_flag" PG_WAIT_LOCK_IN_PGCTL="$fake_lock" \
  run_cleanup --apply || rc=$?
require_hook_loaded pidfile-broken-link
[[ "$rc" == 7 && -L "$d/pg/postmaster.pid" && -d "$wt" ]] \
  && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
  && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
  || fail "元プロセス消滅済みかつ壊れたリンクの postmaster.pid 再出現で削除したか追加停止した（rc=$rc）"
stop_fake_pg
ok '待機中・消滅後に postmaster.pid が再作成されたら（壊れたリンクを含む）削除も追加停止もせず exit 7 で保全'

# 6) pg_ctl が戻った後に同じプロセス番号が別プロセス（開始時刻・実行名・所有者のいずれか不一致）として残る場合も独立検証ごとに exit 7 で保全
for reuse_kind in time comm owner; do
  new_pg_case "pid-reuse-$reuse_kind"
  rc=0; PG_AFTER_STOP_REUSE="$reuse_kind" LANES_TEST_PG_STOP_WAIT_SEC=0.2 run_cleanup --apply || rc=$?
  require_hook_loaded "pid-reuse-$reuse_kind"
  [[ "$rc" == 7 && -d "$d/pg" && -d "$wt" ]] \
    && [[ -f "$TEST_PG_CALLS" && "$(wc -l < "$TEST_PG_CALLS" | tr -d ' ')" == 1 ]] \
    && fake_pg_alive "$fake_lock" \
    && grep -q 'PostgreSQL の実体または停止を確認できない' "$T/out" \
    || fail "停止要求後の番号再利用（$reuse_kind）で削除したか追加停止した（rc=$rc）"
  stop_fake_pg
done
ok '停止要求後に同じ番号が別プロセスとして残る場合は独立検証ごとに削除せず exit 7 で保全'

# 7) 待機中に待機役がシグナルまたは親の中断指示で止められた場合も、別セッションの後片付けグループを回収してから戻る
run_interrupt_signal_check() {
  local limit="${TEST_CLEANUP_TIMEOUT_SEC:-60}" sub_rc=0
  rm -f -- "$RUNNER_ABORT_FLAG"
  LANES_PY_FIXED="$WRAP_PY" PATH="$T/bin:$PATH" PG_HOLD_LOCK_IN_STOP="$stop_active_lock" LANES_TEST_PG_STOP_WAIT_SEC=30 \
    python3 - "$limit" "$T/bin/run-cleanup.py" "$T/out" "$RUNNER_ABORT_FLAG" "$T/lanes/cleanup-after-merge.sh" "$wt" --apply "$PG_POLL_LOG" <<'PY' &
import os, pathlib, signal, subprocess, sys, time
limit = float(sys.argv[1])
runner, out, abort_flag, cleanup_sh, wt, apply_arg, poll_log = sys.argv[2:]
p = subprocess.Popen([sys.executable, runner, str(limit), out, abort_flag, cleanup_sh, wt, apply_arg])
def _forward(_sig, _frame):
    p.terminate()
for _s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGALRM):
    signal.signal(_s, _forward)
poll_path = pathlib.Path(poll_log)
deadline = time.monotonic() + limit
while time.monotonic() < deadline:
    if os.path.exists(abort_flag) or (poll_path.exists() and poll_path.stat().st_size > 0):
        break
    if p.poll() is not None:
        break
    time.sleep(0.02)
if not (poll_path.exists() and poll_path.stat().st_size > 0):
    p.terminate()
    p.wait(timeout=10.0)
    sys.exit(2)
p.terminate()
sys.exit(p.wait(timeout=10.0))
PY
  cleanup_runner_pid=$!
  wait "$cleanup_runner_pid" 2>/dev/null || sub_rc=$?
  cleanup_runner_pid=""
  return "$sub_rc"
}

new_pg_case interrupt-signal
stop_active_lock="$case_root/stop-active.lock"
rc=0; run_interrupt_signal_check || rc=$?
require_hook_loaded interrupt-signal
[[ "$rc" == 143 && -d "$d/pg" && -d "$wt" ]] \
  && fake_pg_stopped "$stop_active_lock" \
  && fake_pg_alive "$fake_lock" \
  || fail "待機役の SIGTERM 中断時に別セッションの後片付けが回収されなかった（rc=$rc）"
stop_fake_pg

new_pg_case interrupt-abort
stop_active_lock="$case_root/stop-active.lock"
PG_HOLD_LOCK_IN_STOP="$stop_active_lock" LANES_TEST_PG_STOP_WAIT_SEC=30 start_cleanup_bg --apply
wait_end=$(( SECONDS + ${TEST_CLEANUP_TIMEOUT_SEC:-60} ))
while (( SECONDS < wait_end )); do
  [[ -s "$PG_POLL_LOG" ]] && fake_pg_alive "$stop_active_lock" && break
  sleep 0.02
done
require_hook_loaded interrupt-abort
[[ -s "$PG_POLL_LOG" ]] && fake_pg_alive "$stop_active_lock" || fail "中断確認用の後片付け待機に入らなかった"
stop_cleanup_runner
rm -f -- "$RUNNER_ABORT_FLAG"
[[ -d "$d/pg" && -d "$wt" ]] \
  && fake_pg_stopped "$stop_active_lock" \
  && fake_pg_alive "$fake_lock" \
  || fail "親の中断指示時に別セッションの後片付けが回収されなかった"
stop_fake_pg
ok '待機中の中断時（シグナル・親の後始末）にも別セッションの後片付けグループを回収してから停止'

for lock in "${all_fake_locks[@]}"; do
  fake_pg_stopped "$lock" || fail "偽の postgres が終了時に残っている: $lock"
done
ok '起動した偽の postgres をすべて停止確認'

print -- "PASS: $count 件"
