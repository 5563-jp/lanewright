#!/bin/zsh -f
# Claude Code の Stop フック（Claude が返事を終えようとしたときに走る）用。司令塔のセッションが、5 分の見張り
# （lanes-watch.sh --until-wake）を付けないまま待ちに入るのを、仕組みで止める。
#
# 止める条件（全部そろったときだけ）:
#   1. 見張りの心拍の記録（lanes-watch.sh が置く .lanes-watch.heartbeat）に、このセッションの印がある
#      ＝このセッションが `--until-wake` の見張りを起動し、その見張りが動き始めた。
#      印は、--until-wake の見張りが、Claude Code が Bash ツールのコマンドに渡すセッションの番号（環境変数 CLAUDE_CODE_SESSION_ID）を
#      記録の "session" に書いたもの。Stop フックに渡る session_id と同じ値なので、完全に一致したときだけ司令塔とみなす。
#      見張りの起動のしかた（コマンドの書き方）は見ない。見張りを起動していない・別のセッションが起動したセッションには何もしない
#   2. `lanes-watch.sh --check` が WATCH OK でない（見張りが止まった・古い）
#   3. 動いているレーンがある（LANES RUNNING が 1 以上）か、次工程待ちのレーンがある（直近 N 分 DONE が 1 以上）
# 止めるときは {"decision":"block","reason":...} を返し、見張りをかけ直すよう Claude に伝える。
# 止めたあとの 2 回目（stop_hook_active が true）は止めない（同じ理由で止め続けて抜けられなくなるのを防ぐ）。
# どこかで失敗したら止めない（フックの不具合でセッションを止めない）。記録がリンク・FIFO などの普通のファイルでないときも、辿らず・待たずに止めない。
#
# 登録（~/.claude/settings.json または対象のリポの .claude/settings.json の "hooks"）:
#   "Stop": [{"hooks": [{"type": "command", "command": "zsh -f <kit>/lanes/hooks/claude-stop-watch-guard.sh"}]}]
# 見張りのスクリプトの場所は、このファイルの 1 つ上の lanes-watch.sh（LANES_WATCH_GUARD_WATCH で差し替え可。テスト用）。
# 記録の場所は、見張りと同じ設定（このファイルの 1 つ上の lanes.env が読む設定ファイル・環境変数）から、見張りと同じ決め方で決める。
emulate -L zsh
setopt pipe_fail
input="$(cat 2>/dev/null)" || exit 0
watch="${LANES_WATCH_GUARD_WATCH:-${0:A:h:h}/lanes-watch.sh}"
[[ -f "$watch" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
# 1. このセッションの印があるか（無い・読めない・2 回目なら、ここで止めずに終わる）。
#    設定の読み込み（lanes.env）の入出力は捨て、標準入力の JSON はそのあとの Python に渡す
mark_prog="$(cat <<'PY'
import json, os, re, stat, sys
from pathlib import Path
SESSION_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,127}")   # lanes_watch.py の SESSION_RE と同じ形
try:
    d = json.load(sys.stdin)
    if not isinstance(d, dict) or d.get("stop_hook_active"):
        sys.exit(1)
    session = d.get("session_id")
    if not isinstance(session, str) or not SESSION_RE.fullmatch(session):
        sys.exit(1)
    # lanes_watch.py の main（記録の場所）と lanes_monitor.py の RUNS と同じ決め方
    runs = os.path.abspath(os.path.expanduser(os.environ.get("LANES_RUNS_ROOT", "~/dev/_runs")))
    path = Path(os.environ.get("LANES_WATCH_HEARTBEAT", str(Path(runs) / ".lanes-watch.heartbeat"))).expanduser().absolute()
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            sys.exit(1)
        data = b""
        while len(data) <= 65536:
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            data += chunk
    finally:
        os.close(fd)
    mark = json.loads(data.decode("utf-8")) if len(data) <= 65536 else None
    sys.exit(0 if isinstance(mark, dict) and mark.get("session") == session else 1)
except Exception:
    sys.exit(1)
PY
)" || exit 0
print -r -- "$input" | zsh -f -c 'source "$1" </dev/null >/dev/null 2>&1 || exit 1; exec python3 -I -c "$2"' \
  zsh "${0:A:h:h}/lanes.env" "$mark_prog" 2>/dev/null || exit 0
# 2・3. 見張りが止まっていて、動いているレーンか次工程待ちがあるときだけ止める
out="$(zsh -f "$watch" --check 2>/dev/null)"; rc=$?
first="${${(f)out}[1]:-}"
[[ "$first" == "WATCH OK"* ]] && exit 0
# --check が全く動かない（出力が無い）ときは判断できないので止めない
[[ -n "$first" ]] || exit 0
running="$(print -r -- "$out" | sed -n 's/^LANES RUNNING \([0-9][0-9]*\).*/\1/p' | head -1)"
waiting="$(print -r -- "$out" | sed -n 's/^直近[0-9]*分 DONE（次工程待ち）: \([0-9][0-9]*\) 件.*/\1/p' | head -1)"
(( ${running:-0} > 0 || ${waiting:-0} > 0 )) || exit 0
python3 -I -c 'import json,sys
first, running, waiting, watch = sys.argv[1:5]
reason = (f"見張りが止まっている（{first}）のに、動いているレーンが {running} 本、次工程待ちが {waiting} 件ある。"
          f"返事を終える前に `zsh -f {watch} --until-wake` をバックグラウンドで起動し直し、"
          "次工程待ちのレーンがあれば次の作業へつなぐこと。")
print(json.dumps({"decision": "block", "reason": reason}, ensure_ascii=False))' "$first" "${running:-0}" "${waiting:-0}" "$watch" || exit 0
exit 0
