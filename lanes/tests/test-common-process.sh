#!/bin/bash
# 実 CLI を使わず、排他・PID 同一性・孫回収・分離起動を使い捨て環境で検証する。
set -euo pipefail
# git の環境変数を外し、一時リポの外へ git が上っていかないようにする（本物のリポを書き換えない）
source "$(cd "$(dirname "$0")" && pwd -P)/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_TEST_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export LANES_TEST_DIR
python3 - <<'PY'
import fcntl, os, pathlib, select, signal, subprocess, sys, tempfile, time

lanes = pathlib.Path(os.environ["LANES_TEST_DIR"])
scratch = os.environ.get("LANES_SCRATCH") or os.environ["TMPDIR"]
passed = 0
children = []

def check(ok, name):
    global passed
    if not ok:
        raise AssertionError(name)
    passed += 1
    print("ok", name, flush=True)

def wait_for(condition, seconds=12):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if condition():
            return True
        time.sleep(0.05)
    return False

def alive(pid):
    p = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True)
    return p.returncode == 0 and p.stdout.strip() and not p.stdout.strip().startswith("Z")

# 孫の回収を待つ場面の待ちの上限（秒）。TERM を無視する孫は、監督役が TERM の猶予（5 秒）の後に KILL して回収する。
# ほかの処理がプロセスを次々に作る負荷の下では、監督役の見回り 1 回が重くなり、回収に 15〜35 秒かかることがある（Issue #30 の追記）。
# 本体が正しく回収し終えるのを待つ（20 秒で切って、正しく終わる回まで赤にしない）。本当に止まったときは、この上限で赤になる
REAP_WAIT = 90
# 止めたランチャが終わるのを待つ上限（秒）。ランチャは監督役の回収を、12 秒 + 40 × ps 1 回の時間（3 秒で頭打ち）= 最長 132 秒まで待つ
# （_common.sh の stop-supervisor。Issue #57）。それより長く待つ（ps が遅い機械で、上限で 3 になる形を待ちの切れと取り違えない）
STOP_WAIT = 12 + 40 * 3 + 30
# 模擬の子・孫・別のレーンの寿命（秒）。待ちの上限（REAP_WAIT・STOP_WAIT）より十分長くする。待ちの途中で自然に消えると、監督役が止める合図を
# 一度も送れない不具合でも「回収できた」と合格してしまう。テストの終わりに印を消すと、この寿命を待たずに自分で終わる（hold_code）
HOLD_SLEEP = max(REAP_WAIT, STOP_WAIT) + 60

def done_note(label):
    # 終了コードが期待と違うときに、.done の EXIT と note を項目名に付けて出す（次に赤になったとき原因が分かるように）
    try:
        lines = (repo / ("logs/" + label + ".done")).read_text().splitlines()
    except OSError:
        return ".done なし"
    return " / ".join(l for l in lines if l.startswith(("EXIT:", "note=")))

with tempfile.TemporaryDirectory(prefix="common-process-", dir=scratch) as tmp:
    root = pathlib.Path(tmp)
    repo = root / "repo"
    repo.mkdir()
    # 模擬のプロセスが生き続ける部分（スクリプトの最後に付ける）。印 keep がある間だけ、最長 HOLD_SLEEP 秒生きる。
    # 生きている間は holds に共有ロックを持つ（テストの終わりに、全部終わったかを番号に頼らず確かめるため）。
    # TERM を無視する孫も、印が消えれば自分で終わる。どのスクリプトも子を作り終えてからこの部分に入るので、子にロックは受け継がれない
    keep, holds = root / "keep-holds", root / "holds.lock"
    keep.touch()
    hold_code = ('import fcntl as _f, os as _o, time as _t\n'
                 f'_l = _o.open({str(holds)!r}, _o.O_RDONLY | _o.O_CREAT, 0o600); _f.flock(_l, _f.LOCK_SH)\n'
                 f'_e = _t.monotonic() + {HOLD_SLEEP}\n'
                 f'while _t.monotonic() < _e and _o.path.exists({str(keep)!r}): _t.sleep(0.2)\n')
    env = {**os.environ, "LANES_NOTIFY": "0", "LANES_SCRATCH_ROOT": str(root / "scratch"),
           "LANES_SCRATCH": str(root), "TMPDIR": str(root) + "/", "TEST_REPO": str(repo),
           "TEST_LANES": str(lanes), "TEST_ROOT": str(root)}
    env.update({"GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"})
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
        env.pop(name, None)
    subprocess.run(["git", "init", "-q", str(repo)], env=env, check=True)
    assert os.path.realpath(subprocess.check_output(['git', '-C', str(repo), 'rev-parse', '--show-toplevel'], text=True).strip()) == os.path.realpath(str(repo)), '一時リポの外の git に届いている: ' + str(repo)   # 本物のリポを書き換えない
    subprocess.run(["git", "-C", str(repo), "-c", "user.name=Test User", "-c",
                    "user.email=you@example.com", "commit", "--allow-empty", "-qm", "test: 初期化"], env=env, check=True)
    source = 'set -euo pipefail; LANES_DIR="$TEST_LANES"; source "$LANES_DIR/_common.sh"; '

    def start(code):
        p = subprocess.Popen(["zsh", "-fc", source + code], env=env,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        children.append(p)
        return p

    def run(code):
        p = start(code)
        out, err = p.communicate(timeout=20)
        return p.returncode, out, err

    try:
        # 同じ時刻にロック取得を試みる。旧 check → write の間を広げる細工は不要。
        barrier = root / "go"
        code = ('while [[ ! -f "$TEST_ROOT/go" ]]; do sleep 0.02; done; '
                'lanes_mark_start "$TEST_REPO/logs" same test "$TEST_REPO"; '
                'print accepted; sleep 1; lanes_mark_done 0 "VERDICT: CLEAN"')
        a, b = start(code), start(code)
        barrier.touch()
        results = []
        for p in (a, b):
            out, err = p.communicate(timeout=12)
            results.append((p.returncode, out))
        check(sorted(r[0] for r in results) == [0, 2] and
              sum("accepted" in r[1] for r in results) == 1, "同一 label の同時起動は1本だけ")
        check((repo / "logs/same.done").read_text().startswith("EXIT:0"), "拒否側は所有者の終了記録を上書きしない")
        rc, _, _ = run('lanes_mark_start "$TEST_REPO/logs" same test "$TEST_REPO"; lanes_mark_done 0 "VERDICT: CLEAN"')
        check(rc == 0, "終了後は同じロックファイルで再起動できる")

        hold = start('lanes_mark_start "$TEST_REPO/logs" held test "$TEST_REPO"; '
                     'lanes_mark_done 0 "VERDICT: CLEAN"; sleep 1')
        check(wait_for(lambda: (repo / "logs/held.done").exists()), "終了記録の先行作成を待てる")
        rc, _, _ = run('lanes_mark_start "$TEST_REPO/logs" held test "$TEST_REPO"')
        check(rc == 2, "終了記録があってもランチャ終了までは排他を維持")
        hold.communicate(timeout=5)

        rc, _, _ = run('lanes_mark_start "$TEST_REPO/logs" rejected test "$TEST_REPO"; lanes_die "模擬前提エラー"')
        check(rc == 2 and "EXIT:2" in (repo / "logs/rejected.done").read_text(), "前提エラーも終了記録を残す")
        rc, _, _ = run('lanes_mark_start "$TEST_REPO/logs" rejected test "$TEST_REPO"; lanes_mark_done 0 "VERDICT: CLEAN"')
        check(rc == 0, "前提エラー後のロックは自動解放")

        unrelated = subprocess.Popen([sys.executable, "-c", hold_code])
        children.append(unrelated)
        rc, _, _ = run(f'LANES_CHILD={unrelated.pid}; LANES_CHILD_LSTART="異なる開始時刻"; lanes_kill_child')
        check(rc == 0 and unrelated.poll() is None, "開始時刻が不一致なら TERM・KILL を送らない")
        # 監督役（lanes_start_child で起動したもの）の止め方（stop-supervisor）でも同じ。外側は監督役 1 つだけを聞くので、その問い合わせでも
        # 開始時刻を照合する（同じ形の別の時刻を渡す。Issue #64）
        rc, _, _ = run(f'LANES_CHILD={unrelated.pid}; LANES_MANAGED_CHILD_PID={unrelated.pid}; '
                       'LANES_CHILD_LSTART="Thu Jan  1 00:00:00 2026"; lanes_kill_child')
        check(rc == 0 and unrelated.poll() is None, "監督役の止め方でも、開始時刻が不一致なら TERM を送らない")
        for label, fields in [('legacy', f'pid={unrelated.pid}\n'),
                              ('legacychild', f'pid=0\nchild_pid={unrelated.pid}\n')]:
            (repo / f'logs/{label}.pid').write_text(fields)
            (repo / f'logs/{label}.done').write_text('EXIT:0\n')
            rc, _, _ = run(f'lanes_mark_start "$TEST_REPO/logs" {label} test "$TEST_REPO"')
            check(rc == 2, label + ' 開始時刻なしでも再起動を拒否')
        (repo / 'logs/legacy.done').unlink()
        status = subprocess.run(['zsh', str(lanes/'lanes-status.sh'), str(repo), 'legacy'],
                                env=env, capture_output=True, text=True)
        check(status.returncode == 13 and '同一性不明' in status.stdout and 'kill ' not in status.stdout,
              '開始時刻なしの状態表示は停止を案内しない')
        unrelated.terminate()
        unrelated.wait(timeout=5)

        # 親が終わっても孫を残す模擬 CLI。TERM を無視する孫は最後の KILL も必要になる。
        grand = root / "grand.py"
        grand.write_text('import os,signal,time,pathlib,sys\n'
                         'signal.signal(signal.SIGTERM, signal.SIG_IGN)\n'
                         'pathlib.Path(sys.argv[1]).write_text(str(os.getpid()))\n' + hold_code)
        fake = root / "fake.py"
        fake.write_text('import pathlib,subprocess,sys,time\n'
                        'subprocess.Popen([sys.executable,sys.argv[1],sys.argv[2]])\n'
                        'while not pathlib.Path(sys.argv[2]).exists(): time.sleep(0.01)\n'
                        'if sys.argv[3] != "wait": sys.exit(0)\n' + hold_code)
        for signum in (None, signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
            label = "normal" if signum is None else "signal" + str(int(signum))
            marker = root / (label + ".grand")
            code = ('lanes_mark_start "$TEST_REPO/logs" ' + label + ' test "$TEST_REPO"; '
                    'lanes_start_child python3 "$TEST_ROOT/fake.py" "$TEST_ROOT/grand.py" '
                    f'"$TEST_ROOT/{label}.grand" ' + ('exit' if signum is None else 'wait') + '; '
                    'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                    'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
            p = start(code)
            check(wait_for(marker.exists), label + " 孫の起動を確認")
            grand_pid = int(marker.read_text())
            if signum is not None:
                state = subprocess.run(["zsh", str(lanes / "lanes-status.sh"), str(repo), label],
                                       env=env, capture_output=True, text=True, timeout=5)
                check(state.returncode == 10 and state.stdout.startswith("RUNNING"), label + " 稼働状態を確認")
                p.send_signal(signum)
            out, err = p.communicate(timeout=REAP_WAIT)
            expected = 0 if signum is None else 128 + int(signum)
            check(p.returncode == expected, label + " 終了コードを維持" +
                  ("" if p.returncode == expected else f"（期待 {expected}・実際 {p.returncode}・{done_note(label)}）"))
            check(not alive(grand_pid), label + " TERM を無視する孫も回収")
            check("EXIT:" + str(expected) in (repo / ("logs/" + label + ".done")).read_text(),
                  label + " 回収後に終了記録を作る")

        # 別集団へ独立した後、中間親が消えた孫。通常終了と停止競合の両経路を固定する。
        middle = root / "middle.py"
        middle.write_text('import subprocess,sys,time\n'
                          'subprocess.Popen([sys.executable,sys.argv[1],sys.argv[2]], start_new_session=True, '
                          'stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n'
                          'time.sleep(0.7)\n')
        for scenario in ("known", "fast"):
            marker = root / (scenario + ".grand")
            detached = root / "detached.py"
            if scenario == "known":
                detached.write_text('import pathlib,subprocess,sys,time\n'
                                    'subprocess.Popen([sys.executable,*sys.argv[1:]]).wait()\n'
                                    'pathlib.Path(sys.argv[3]+".ready").touch()\n' + hold_code)
                args = '"$TEST_ROOT/middle.py" "$TEST_ROOT/grand.py" "$TEST_ROOT/known.grand"'
            else:
                detached.write_text('import subprocess,sys,time\n'
                                    'time.sleep(0.045)\n'
                                    'subprocess.Popen([sys.executable,sys.argv[1],sys.argv[2]], start_new_session=True, '
                                    'stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n')
                args = '"$TEST_ROOT/grand.py" "$TEST_ROOT/fast.grand"'
            # 同じ時刻に作った別レーン相当の処理は回収対象にしない。
            other = subprocess.Popen([sys.executable, "-c", hold_code])
            children.append(other)
            p = start('lanes_mark_start "$TEST_REPO/logs" ' + scenario + ' test "$TEST_REPO"; '
                      'lanes_start_child python3 "$TEST_ROOT/detached.py" ' + args + '; '
                      'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                      'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
            ready = pathlib.Path(str(marker) + ".ready") if scenario == "known" else marker
            check(wait_for(ready.exists), scenario + " 独立した孫を起動")
            grand_pid = int(marker.read_text())
            if scenario == "known":
                p.terminate()
            p.communicate(timeout=REAP_WAIT)
            expected = 143 if scenario == "known" else 0
            check(p.returncode == expected, scenario + " 独立孫回収の終了コード" +
                  ("" if p.returncode == expected else f"（期待 {expected}・実際 {p.returncode}・{done_note(scenario)}）"))
            check(not alive(grand_pid), scenario + " 親消滅後の独立孫も回収")
            check(other.poll() is None, scenario + " 別レーン相当の処理を巻き込まない")
            other.terminate()
            other.wait(timeout=5)

        # 実子の起動後に ps 全体が失敗しても、監督役を消して孤児にしない。
        mockbin = root / 'fault-bin'; mockbin.mkdir()
        fault = root / 'ps-fault'
        ps = mockbin / 'ps'
        ps.write_text('#!/bin/sh\nif [ -f "$TEST_ROOT/ps-fault" ]; then exit 1; fi\nexec /bin/ps "$@"\n')
        ps.chmod(0o755)
        worker = root / 'fault-worker.py'
        marker = root / 'fault-child.pid'
        worker.write_text('import os,pathlib,time,sys\n'
                          'pathlib.Path(sys.argv[1]).write_text(str(os.getpid()))\n'
                          'pathlib.Path(sys.argv[2]).touch()\n' + hold_code)
        p = start('PATH="$TEST_ROOT/fault-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" fault test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/fault-worker.py" "$TEST_ROOT/fault-child.pid" "$TEST_ROOT/ps-fault"; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: NONE"; exit "$rc"')
        try:
            check(wait_for(marker.exists), 'ps 障害を起こす実子を起動')
            time.sleep(0.7)
            check(p.poll() is None and alive(int(marker.read_text())), 'ps 障害中も実子と監督を保持')
            rc, _, _ = run('lanes_mark_start "$TEST_REPO/logs" fault test "$TEST_REPO"')
            check(rc == 2, 'ps 障害中は再起動を拒否')
            fault.unlink()
            # 一時的な ps 障害では健全な実子を止めない（監督ループは再試行する）。
            time.sleep(0.7)
            check(p.poll() is None and alive(int(marker.read_text())), 'ps 復旧後も健全な実子を止めない')
            os.kill(int(marker.read_text()), signal.SIGTERM)
            p.communicate(timeout=REAP_WAIT)
            check(p.returncode == 143 and not alive(int(marker.read_text())), 'ps 復旧後は実子の終了コードをそのまま記録')
        finally:
            fault.unlink(missing_ok=True)

        # 独立直後の孫を含む所属確認の ps（新しく現れたプロセスをまとめて確かめる 1 回）だけが一度失敗しても、所属確認を諦めない。
        marker = root / 'individual-child.pid'
        fault = root / 'individual-fault'
        ps.write_text('#!' + sys.executable + '\n'
                      'import os,pathlib,sys\n'
                      'root=pathlib.Path(os.environ["TEST_ROOT"]); a=sys.argv[1:]\n'
                      'marker=root/"individual-child.pid"; fault=root/"individual-fault"\n'
                      'if a and a[0]=="eww" and marker.exists() and marker.read_text() in a[a.index("-p")+1].split(",") and not fault.exists():\n'
                      ' fault.touch(); sys.exit(1)\n'
                      'os.execv("/bin/ps",["ps",*a])\n')
        worker.write_text('import os,pathlib,sys,time\n'
                          'time.sleep(.045)\n'
                          'if os.fork(): os._exit(0)\n'
                          'os.setsid()\n'
                          'null=os.open("/dev/null",os.O_RDWR)\n'
                          'for n in (0,1,2): os.dup2(null,n)\n'
                          'pathlib.Path(sys.argv[1]).write_text(str(os.getpid()))\n' + hold_code)
        p = start('PATH="$TEST_ROOT/fault-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" individual test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/fault-worker.py" "$TEST_ROOT/individual-child.pid"; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: NONE"; exit "$rc"')
        try:
            check(wait_for(marker.exists), '個別 ps 障害用の独立孫を起動')
            p.communicate(timeout=REAP_WAIT)
            check(fault.exists(), '独立孫への個別 ps 障害を再現')
            # 障害が監督ループ中なら再試行で 0、停止処理中なら回収を確認したうえで 3（失敗を記録）になる。
            check(p.returncode in (0, 3) and not alive(int(marker.read_text())), '所属未確認の孫を再確認して回収')
        finally:
            if marker.exists() and alive(int(marker.read_text())):
                os.kill(int(marker.read_text()), signal.SIGTERM)

        def written(path):
            # 模擬の孫が番号を書き終えたか（作った直後の空のファイルを読まない）
            try:
                return path.read_text().strip().isdigit()
            except OSError:
                return False

        # 負荷の下（ps 1 回が遅い）でも、止めたランチャは監督役の回収を確かめて終わる（Issue #57）。
        # 経緯: 監督役は、新しく現れたプロセス 1 つごとに ps を呼んで所属を確かめ、外側は 12 秒で待つのをやめていたので、
        # ps が 1 回 0.3 秒かかるだけで、回収できているのに終了コード 3（回収未確認）になった。
        # 偽の ps（監督役・外側の見張り・ランチャのどの ps も通る）に 1 秒の遅れを入れ、TERM を無視する孫 3 本で止める。
        # 監督役の停止は、TERM の猶予 5 秒・KILL の確認と ps 十数回で 20 秒ほどかかる（12 秒で待つのをやめる形なら必ず 3 になる）
        slowbin = root / 'slow-bin'; slowbin.mkdir()
        (slowbin / 'ps').write_text('#!/bin/sh\nsleep 1\nexec /bin/ps "$@"\n')
        (slowbin / 'ps').chmod(0o755)
        many = root / 'many.py'
        many.write_text('import pathlib,subprocess,sys,time\n'
                        'for i in range(3): subprocess.Popen([sys.executable,sys.argv[1],sys.argv[2]+str(i)])\n'
                        'while not all(pathlib.Path(sys.argv[2]+str(i)).exists() for i in range(3)): time.sleep(0.01)\n'
                        + hold_code)
        markers = [root / f'slowps.grand{i}' for i in range(3)]
        p = start('PATH="$TEST_ROOT/slow-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" slowps test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/many.py" "$TEST_ROOT/grand.py" "$TEST_ROOT/slowps.grand"; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
        check(wait_for(lambda: all(written(m) for m in markers), REAP_WAIT), 'ps が遅いときの孫 3 本を起動')
        grand_pids = [int(m.read_text()) for m in markers]
        p.terminate()
        # ランチャの終わりを先に待つ（監督役が回収を確かめられずに残ると、出力の口を持ったままになり、終了コードを見る前に待ちが切れる）
        rc = p.wait(timeout=STOP_WAIT)
        check(rc == 143, 'ps が 1 回 1 秒かかっても、止めたランチャは回収を確かめて終わる' +
              ("" if rc == 143 else f"（期待 143・実際 {rc}・{done_note('slowps')}）"))
        check(not any(alive(pid) for pid in grand_pids), 'ps が遅くても、TERM を無視する孫 3 本を回収')
        check("EXIT:143" in (repo / "logs/slowps.done").read_text(), 'ps が遅くても、回収後に終了記録を作る')
        p.communicate(timeout=REAP_WAIT)

        # 回収を本当に確かめられない（監督役から見た ps が失敗し続ける）ときは、今までどおり 3 と .done の理由で終わる。
        # 外側の待ちは、上限なしに待ち続けない。偽の ps は、監督役（自分の集団の先頭）から呼ばれたときだけ失敗し、
        # 外側の見張り・ランチャ（どちらもランチャの集団）からは本物へ渡す。障害が消えれば、残った監督役が回収を終える
        blindbin = root / 'blind-bin'; blindbin.mkdir()
        blind = root / 'blind-fault'
        (blindbin / 'ps').write_text('#!' + sys.executable + '\n'
                                     'import os,sys\n'
                                     'pp=os.getppid()\n'
                                     'if os.path.exists(os.path.join(os.environ["TEST_ROOT"],"blind-fault")) and os.getpgid(pp)==pp: sys.exit(1)\n'
                                     'os.execv("/bin/ps",["ps",*sys.argv[1:]])\n')
        (blindbin / 'ps').chmod(0o755)
        marker = root / 'blind.grand'
        p = start('PATH="$TEST_ROOT/blind-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" blind test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/fake.py" "$TEST_ROOT/grand.py" "$TEST_ROOT/blind.grand" wait; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
        try:
            check(wait_for(lambda: written(marker), REAP_WAIT), '回収を確かめられない場面の孫を起動')
            grand_pid = int(marker.read_text())
            blind.touch()
            p.terminate()
            # 監督役は回収を続けて出力の口を持ったままなので、ランチャの終わりだけを待つ
            rc = p.wait(timeout=STOP_WAIT)
            check(rc == 3 and "子の回収未確認" in done_note('blind'),
                  '回収を確かめられないときは、待ちの上限で 3 と理由を残して終わる' +
                  ("" if rc == 3 else f"（期待 3・実際 {rc}・{done_note('blind')}）"))
        finally:
            blind.unlink(missing_ok=True)
        check(wait_for(lambda: not alive(grand_pid), REAP_WAIT), '障害が消えれば、残った監督役が孫を回収する')
        p.communicate(timeout=REAP_WAIT)

        # 停止を待つ外側の見張りは、監督役 1 つだけを聞く（0.1 秒ごとに全プロセスの一覧を取らない。Issue #64）。
        # 偽の ps は、印 outer-rec がある間の呼び出しを、時刻・呼んだプロセスの集団の番号・引数で記録する。監督役の集団（監督役は自分の集団の先頭）の
        # 外からの呼び出し（＝外側の見張り）が、止め始めてから平常の上限（12 秒）までは、全部「-p で監督役の番号 1 つに絞った問い合わせ」で、
        # 全部を並べる旗（-A・-e・-ax など）が無いこと（12 秒を過ぎても終わらないときに一覧で ps の重さを測り直すのは正しい動き）
        recbin = root / 'rec-bin'; recbin.mkdir()
        (recbin / 'ps').write_text('#!' + sys.executable + '\n'
                                   'import os,sys,time\n'
                                   'root=os.environ["TEST_ROOT"]\n'
                                   'if os.path.exists(os.path.join(root,"outer-rec")):\n'
                                   ' try: g=os.getpgid(os.getppid())\n'
                                   ' except OSError: g=-1\n'
                                   ' with open(os.path.join(root,"outer-rec.log"),"a") as f: f.write("\\t".join([str(time.time()),str(g),*sys.argv[1:]])+"\\n")\n'
                                   'os.execv("/bin/ps",["ps",*sys.argv[1:]])\n')
        (recbin / 'ps').chmod(0o755)
        marker, supfile = root / 'outer.grand', root / 'outer.sup'
        p = start('PATH="$TEST_ROOT/rec-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" outer test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/fake.py" "$TEST_ROOT/grand.py" "$TEST_ROOT/outer.grand" wait; '
                  'print -r -- "$LANES_CHILD" > "$TEST_ROOT/outer.sup"; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
        check(wait_for(lambda: written(marker) and written(supfile), REAP_WAIT), '外側の見張りを記録する場面の孫を起動')
        sup, grand_pid = int(supfile.read_text()), int(marker.read_text())
        (root / 'outer-rec').touch()
        stopped_at = time.time()
        try:
            p.terminate()
            rc = p.wait(timeout=STOP_WAIT)
        finally:
            (root / 'outer-rec').unlink(missing_ok=True)
        check(rc == 143 and not alive(grand_pid), '外側の見張りを記録する場面でも、止めたランチャは孫を回収して 143 で終わる' +
              ("" if rc == 143 else f"（期待 143・実際 {rc}・{done_note('outer')}）"))
        def narrowed(args):
            # -p で監督役の番号 1 つに絞り、全部を並べる旗（-A・-a・-e・-x を含む、値を取らない旗のまとまり）が無い呼び方
            i = args.index('-p') if '-p' in args else -1
            return (i >= 0 and args[i + 1:i + 2] == [str(sup)] and
                    not any(a[:1] == '-' and a[1:].isalpha() and set(a[1:]) & set('AaEeXx') for a in args))
        calls = [line.split('\t') for line in (root / 'outer-rec.log').read_text().splitlines()]
        outer = [(float(c[0]) - stopped_at, c[2:]) for c in calls if c[1] != str(sup)]
        wide = [' '.join(c) for at, c in outer if at < 12 and not narrowed(c)]
        ok = any(narrowed(c) for _, c in outer) and not wide
        check(ok, '停止を待つ外側の見張りは、平常の待ちの間は全プロセスの一覧を取らず、監督役 1 つだけを聞く' +
              ("" if ok else f"（外側の呼び出し {len(outer)} 回・一覧を取った呼び方: {sorted(set(wide))[:3]}）"))
        p.communicate(timeout=REAP_WAIT)

        # 全プロセスの一覧だけが遅い（1 つの pid の問い合わせは速い）機械でも、止めたランチャは監督役の回収を確かめて終わる（Issue #64）。
        # 監督役の停止は一覧を何度も取るので遅くなるが、外側が 1 つの pid の ps の時間だけで上限を決めると、12 秒ほどで切れて 3 になる
        # （#57 の症状が戻る）。外側は上限に着いたときに一覧の重さを測り直して待ちを延ばす。偽の ps は、-p の無い呼び出しだけに 2 秒の遅れを入れる
        listbin = root / 'list-slow-bin'; listbin.mkdir()
        (listbin / 'ps').write_text('#!/bin/sh\ncase " $* " in *" -p "*) ;; *) sleep 2 ;; esac\nexec /bin/ps "$@"\n')
        (listbin / 'ps').chmod(0o755)
        markers = [root / f'listslow.grand{i}' for i in range(3)]
        p = start('PATH="$TEST_ROOT/list-slow-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" listslow test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/many.py" "$TEST_ROOT/grand.py" "$TEST_ROOT/listslow.grand"; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
        check(wait_for(lambda: all(written(m) for m in markers), REAP_WAIT), '一覧だけが遅いときの孫 3 本を起動')
        grand_pids = [int(m.read_text()) for m in markers]
        stopped_at = time.monotonic()
        p.terminate()
        rc = p.wait(timeout=STOP_WAIT)
        took = time.monotonic() - stopped_at
        check(rc == 143 and not any(alive(pid) for pid in grand_pids),
              '全プロセスの一覧だけが 1 回 2 秒かかっても、止めたランチャは孫 3 本の回収を確かめて 143 で終わる' +
              ("" if rc == 143 else f"（期待 143・実際 {rc}・{took:.1f} 秒・{done_note('listslow')}）"))
        p.communicate(timeout=REAP_WAIT)

        # 外側の見張りの ps が失敗し続ける（監督役は生きている）ときは、監督役が終わったと取り違えず、待ちの上限で 3 と理由を残して終わる（Issue #64）。
        # ps -p は、番号が無いときも失敗のときも 0 以外で終わるので、失敗を「終わった」と読むと、生きている監督役と子を残したまま 0 で抜けてしまう。
        # 偽の ps は、印 outer-fault（中身は監督役の番号）がある間、監督役の集団の外からの呼び出しだけを失敗させる（監督役は見回りを続けられる）
        ofaultbin = root / 'ofault-bin'; ofaultbin.mkdir()
        (ofaultbin / 'ps').write_text('#!' + sys.executable + '\n'
                                      'import os,sys\n'
                                      'f=os.path.join(os.environ["TEST_ROOT"],"outer-fault")\n'
                                      'if os.path.exists(f):\n'
                                      ' try: g=os.getpgid(os.getppid())\n'
                                      ' except OSError: g=-1\n'
                                      ' if str(g)!=open(f).read().strip(): sys.exit(1)\n'
                                      'os.execv("/bin/ps",["ps",*sys.argv[1:]])\n')
        (ofaultbin / 'ps').chmod(0o755)
        (root / 'hold.py').write_text('import os,pathlib,sys\n'
                                      'pathlib.Path(sys.argv[1]).write_text(str(os.getpid()))\n' + hold_code)
        marker, supfile = root / 'ofault.child', root / 'ofault.sup'
        p = start('PATH="$TEST_ROOT/ofault-bin:$PATH"; '
                  'lanes_mark_start "$TEST_REPO/logs" ofault test "$TEST_REPO"; '
                  'lanes_start_child python3 "$TEST_ROOT/hold.py" "$TEST_ROOT/ofault.child"; '
                  'print -r -- "$LANES_CHILD" > "$TEST_ROOT/ofault.sup"; '
                  'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                  'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
        check(wait_for(lambda: written(marker) and written(supfile), REAP_WAIT), '外側の ps が失敗する場面の子を起動')
        sup, child_pid = int(supfile.read_text()), int(marker.read_text())
        (root / 'outer-fault').write_text(str(sup))
        try:
            p.terminate()
            rc = p.wait(timeout=STOP_WAIT)
            check(rc == 3 and "子の回収未確認" in done_note('ofault'),
                  '外側の見張りの ps が失敗し続けるときは、監督役が終わったと取り違えず、上限で 3 と理由を残す' +
                  ("" if rc == 3 else f"（期待 3・実際 {rc}・{done_note('ofault')}）"))
            check(alive(sup) and alive(child_pid), '外側が監督役を確かめられない間は、TERM を送らない（監督役も子も生きたまま）')
        finally:
            (root / 'outer-fault').unlink(missing_ok=True)
        # 後片付け: 残った監督役を止めると、子を回収して終わる
        if alive(sup):
            os.kill(sup, signal.SIGTERM)
        check(wait_for(lambda: not alive(child_pid) and not alive(sup), REAP_WAIT), '残った監督役に TERM を送ると、子を回収して終わる')
        p.communicate(timeout=REAP_WAIT)

        # 監督役の停止の最後の判定（直後のもう 1 回の確認を、毎回の確認 1 つにまとめた。Issue #64）は、メンバーが残っていれば
        # 今までどおり「回収未確認」になる。偽の ps は、印 phantom（中身は番号）がある間、監督役（自分の集団の先頭）にだけ、その集団の
        # 「消えないメンバー」を 1 行見せる。番号は OS が配らないもの（macOS は 99999、Linux は pid_max）にして、監督役が TERM・KILL を送っても
        # どのプロセスにも届かないようにする。子が自分で終わると、監督役の停止は回収を確かめられず、印を消すと再試行で回収を確かめて 3 で終わる
        phantom = 99999 if sys.platform == 'darwin' else None
        if phantom is None and os.path.exists('/proc/sys/kernel/pid_max'):
            phantom = int(pathlib.Path('/proc/sys/kernel/pid_max').read_text())
        if phantom is not None:
            try:
                os.kill(phantom, 0)
                phantom = None   # 使われている番号なら、この場面を飛ばす（本物のプロセスに信号を送らない）
            except ProcessLookupError:
                pass
            except PermissionError:
                phantom = None
        if phantom is None:
            print('skip 消えないメンバーの場面（OS が配らない番号を決められない）', flush=True)
        else:
            phbin = root / 'phantom-bin'; phbin.mkdir()
            (phbin / 'ps').write_text('#!' + sys.executable + '\n'
                                      'import os,subprocess,sys\n'
                                      'a=sys.argv[1:]; f=os.path.join(os.environ["TEST_ROOT"],"phantom"); pp=os.getppid()\n'
                                      'if os.path.exists(f) and os.getpgid(pp)==pp and a[:1]==["-axo"]:\n'
                                      ' q=subprocess.Popen(["/bin/ps",*a],stdout=subprocess.PIPE,text=True); out,_=q.communicate()\n'
                                      ' if q.returncode: sys.exit(q.returncode)\n'
                                      ' ph=open(f).read().strip()\n'
                                      ' rows=[l for l in out.splitlines() if l.split()[:1]!=[str(q.pid)]]\n'   # 自分が起動した本物の ps の行は見せない
                                      ' if not any(l.split()[:1]==[ph] for l in rows): rows.append(ph+" "+str(pp)+" "+str(pp)+" Thu Jan  1 00:00:00 2026 S")\n'
                                      ' print("\\n".join(rows)); sys.exit(0)\n'
                                      'os.execv("/bin/ps",["ps",*a])\n')
            (phbin / 'ps').chmod(0o755)
            (root / 'phantom').write_text(str(phantom))
            marker = root / 'phantom.grand'
            p = start('PATH="$TEST_ROOT/phantom-bin:$PATH"; '
                      'lanes_mark_start "$TEST_REPO/logs" phantom test "$TEST_REPO"; '
                      'lanes_start_child python3 "$TEST_ROOT/fake.py" "$TEST_ROOT/grand.py" "$TEST_ROOT/phantom.grand" exit; '
                      'rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""; '
                      'lanes_mark_done "$rc" "VERDICT: CLEAN"; exit "$rc"')
            try:
                check(wait_for(lambda: written(marker), REAP_WAIT), '消えないメンバーの場面の孫を起動')
                grand_pid = int(marker.read_text())
                # 監督役の「回収未確認」の知らせ（ランチャの標準エラーへ出る）を待つ
                err, end = b'', time.monotonic() + REAP_WAIT
                while '子の回収未確認'.encode() not in err and time.monotonic() < end:
                    if select.select([p.stderr], [], [], 0.5)[0]:
                        chunk = os.read(p.stderr.fileno(), 4096)
                        if not chunk:
                            break
                        err += chunk
                check('子の回収未確認'.encode() in err, '停止の最後にメンバーが残れば、監督役は回収未確認として再確認を続ける')
            finally:
                (root / 'phantom').unlink(missing_ok=True)
            rc = p.wait(timeout=REAP_WAIT)
            check(rc == 3 and "EXIT:3" in (repo / "logs/phantom.done").read_text() and not alive(grand_pid),
                  '回収を確かめられなかった停止は、後で回収を確かめても 3 で終わる' +
                  ("" if rc == 3 else f"（期待 3・実際 {rc}・{done_note('phantom')}）"))
            p.communicate(timeout=REAP_WAIT)

        # 子（AI の CLI・確認コマンド）は、ランチャのシェルと同じ環境変数で動く（Issue #9）。
        # 監督役の python3 が、本物の前に環境変数を書き換える入口（pyenv の shims・Xcode の /usr/bin/python3 など）を通っても、
        # 入口が足した・変えた・消した分を子へ渡さない。直に起動したときと、値の指紋・名前の一覧で比べる（作り物の値だけを表に出す）
        shim = root / 'pyshim' / 'python3'
        shim.parent.mkdir()
        shim.write_text('#!/bin/sh\n'
                        '# 偽の python3 の入口（テスト用）。本物を起動する前に環境変数を足す・変える・消す\n'
                        'FAKE_PY_GROW="hop:${FAKE_PY_GROW-}"; export FAKE_PY_GROW\n'
                        'FAKE_PY_SWAP=入口の値; export FAKE_PY_SWAP\n'
                        'unset FAKE_PY_DROP\n'
                        'exec "$FAKE_PY_REAL" "$@"\n')
        shim.chmod(0o755)
        (root / 'envsum.zsh').write_text(r'''#!/bin/zsh -f
# 環境変数の指紋（値は出さない）・作り物の変数の値・名前の一覧。SHLVL（zsh を挟むたびに増える）と監督役の印は比べない。
# 名前の付いた変数を使わない（同じ名前の環境変数と取り違えない）
set -- ${${(ko)parameters[(R)*export*]}:#(SHLVL|LANES_PROCESS_TOKEN)}
print -r -- "指紋 $(while (( $# )); do print -rn -- "$1=${(P)1}"$'\0'; shift; done | shasum -a 256 | cut -d' ' -f1)"
print -r -- "FAKE_PY_GROW=${FAKE_PY_GROW-（無し）} FAKE_PY_SWAP=${FAKE_PY_SWAP-（無し）} FAKE_PY_DROP=${FAKE_PY_DROP-（無し）}"
print -rl -- "$@"
print -r -- "印=${#LANES_PROCESS_TOKEN}:${LANES_PROCESS_TOKEN//[0-9a-f]/}"
''')
        (root / 'env-case.zsh').write_text(r'''
print -r -- "入口=$("$LANES_PY" -I -c 'import os; print(os.environ.get("FAKE_PY_GROW"))')"
# そのまま渡りにくい形も置く: 関数の中で使われがちな名前（k・log）・空の値・改行や = や日本語を含む値・関数に前置きした代入
export FAKE_PY_SWAP=呼び出し元の値 FAKE_PY_DROP=呼び出し元の値 k=呼び出し元の値 log=呼び出し元の値 FAKE_ENV_EMPTY= FAKE_ENV_TEXT=$'1 行目\n2 行目 = 日本語'
unset FAKE_PY_GROW
FAKE_ENV_PREFIX=前置き zsh -f "$TEST_ROOT/envsum.zsh" > "$TEST_ROOT/env-direct.txt"
FAKE_ENV_PREFIX=前置き lanes_start_child zsh -f "$TEST_ROOT/envsum.zsh" > "$TEST_ROOT/env-guarded.txt"
rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""
print -r -- "guarded=$rc"
# 環境の写しを渡したプロセス置換を、監督役の下にゾンビとして残さない
lanes_start_child sleep 30
sleep 1
print -r -- "zombies=$(ps -axo ppid=,stat= | awk -v p="$LANES_CHILD" '$1 == p && $2 ~ /^Z/' | wc -l | tr -d ' ')"
kill -TERM "$LANES_CHILD"; rc=0; wait "$LANES_CHILD" || rc=$?; LANES_CHILD=""
print -r -- "stopped=$rc"
# 環境の写しが途中で切れている・渡されないときは、子を起動しない（python3 の環境に倒さない）
rc=0; "$LANES_PY" -I -c "$LANES_PROCESS_GUARD" supervise touch "$TEST_ROOT/env-broken.ran" 3< <(print -rn -- 'FAKE_ENV_CUT=1') 2> "$TEST_ROOT/env-broken.err" || rc=$?
print -r -- "broken=$rc"
rc=0; "$LANES_PY" -I -c "$LANES_PROCESS_GUARD" supervise touch "$TEST_ROOT/env-nofd.ran" 3<&- 2> /dev/null || rc=$?
print -r -- "nofd=$rc"
''')
        env_case = {**env, "LANES_PY_FIXED": str(shim), "FAKE_PY_REAL": sys.executable}
        env_case.pop("FAKE_PY_GROW", None)
        p = subprocess.Popen(["zsh", "-fc", source + 'source "$TEST_ROOT/env-case.zsh"'], env=env_case,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        children.append(p)
        out, err = p.communicate(timeout=REAP_WAIT)
        result = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)
        check(p.returncode == 0 and result.get("入口") == "hop:", '偽の python3 の入口を監督役が通る（用意の確認）')
        direct = (root / 'env-direct.txt').read_text().splitlines()
        guarded = (root / 'env-guarded.txt').read_text().splitlines()
        check(len(direct) > 3 and direct[1] == 'FAKE_PY_GROW=（無し） FAKE_PY_SWAP=呼び出し元の値 FAKE_PY_DROP=呼び出し元の値'
              and {"k", "log", "FAKE_ENV_EMPTY", "FAKE_ENV_PREFIX"} <= set(direct[2:-1]), '直に起動したときの環境の指紋が取れている（用意の確認）')
        check(result.get("guarded") == "0" and guarded[:-1] == direct[:-1],
              '監督役の下の子は、ランチャのシェルと同じ環境変数で動く（python3 の入口が足した・変えた・消した分を渡さない）' +
              ("" if guarded[:-1] == direct[:-1] else
               f"（入口の変数: {guarded[1:2]}・足りない名前: {sorted(set(direct[2:-1]) - set(guarded[2:-1]))}・"
               f"多い名前: {sorted(set(guarded[2:-1]) - set(direct[2:-1]))}）"))
        check(guarded[-1:] == ["印=32:"], '監督役の下の子は、起動ごとの印（32 桁の 16 進）を受け取る')
        check(result.get("zombies") == "0" and result.get("stopped") == "143", '環境の写しを渡したプロセス置換を、監督役の下に残さない')
        check(result.get("broken") == "3" and not (root / 'env-broken.ran').exists()
              and "環境変数を受け取れない" in (root / 'env-broken.err').read_text(),
              '環境の写しが途中で切れていれば、子を起動せず 3')
        check(result.get("nofd") == "3" and not (root / 'env-nofd.ran').exists(), '環境の写しが渡されなければ、子を起動せず 3')

        # コマンド引数の記録は禁止。分離した子自身は何も表示せずすぐ終了する。
        log = root / "detached.log"
        marker = root / "detached.finished"
        sentinel = "模擬の非公開引数"
        p = subprocess.run(["zsh", str(lanes / "detach-run.sh"), str(log), sys.executable,
                            "-c", "import pathlib,sys; pathlib.Path(sys.argv[1]).touch()", str(marker), sentinel],
                           env=env, capture_output=True, text=True, timeout=5)
        check(p.returncode == 0 and wait_for(marker.exists), "分離起動が正常に完了")
        check(sentinel not in log.read_text() and sentinel not in p.stdout + p.stderr,
              "分離起動ログにコマンド引数を転記しない")
        p = subprocess.run(["zsh", str(lanes / "detach-run.sh"), str(log), str(root / sentinel)],
                           env=env, capture_output=True, text=True, timeout=5)
        check(p.returncode == 2 and sentinel not in log.read_text() + p.stdout + p.stderr,
              "分離起動失敗時も引数・例外本文を転記しない")
    finally:
        # 緑でも赤でも、模擬のプロセスを残さない。印を消すと、監督役が止めなかった孫（TERM を無視するものも）も自分で終わる
        keep.unlink(missing_ok=True)
        for p in children:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=12)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait()
        # 共有ロックが全部外れる（＝模擬のプロセスが全部終わる）まで待つ。番号を使わないので、再利用された別のプロセスを数えない
        def holds_gone(fd):
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return True
            except BlockingIOError:
                return False
        fd = os.open(holds, os.O_RDONLY | os.O_CREAT, 0o600)
        try:
            if not wait_for(lambda: holds_gone(fd), 10):
                print(f"WARN: 模擬のプロセスが 10 秒で終わらない（最長 {HOLD_SLEEP} 秒で自分で終わる）", file=sys.stderr, flush=True)
        finally:
            os.close(fd)
print(f"---- {passed} passed, 0 failed")
PY
