#!/bin/zsh -f
# 名前付きパイプ（FIFO）やリンクがあっても、書き込み・読み込みで止まらない・辿らないことのテスト（Issue #6）。
#   1. 部品（_common.sh の LANES_REGULAR_IO）: 書く先が FIFO（読み手なし・あり）・symlink・行き先の無い symlink・ハードリンク・フォルダ・
#      親のフォルダが symlink なら、書かずに 2 で終わる。普通のファイルは同じ inode のまま置き換える。exec の形は、標準出力と標準エラーを
#      同じ開き口に流し、コマンドの終了コードを返し、SIGPIPE を既定に戻してから起動する。読むほうは FIFO を「読めない」（1）にする。
#   2. 状態ファイルの読み込み（.pid・scratch の .lane・監督役の状態ファイル）: 名前で確かめた直後に FIFO へ差し替わっても止まらない。
#   3. chk-run.sh の出力先（fetch.log・merge.log・check.log・check-state.json）と記録（passed.tsv）: 前からある FIFO・ハードリンクは exit 2 で
#      断り、確かめた後に FIFO へ差し替わっても止まらない。普通の場面は今までどおり書いて記録する。
#   4. prepare-screen-qa.sh と、dry-run を持つ 6 つのランチャ: logs/ の中の FIFO・symlink を理由に断り（exit 2）、書く先の FIFO・リンクへ書かない。
#      書く直前に FIFO へ差し替わっても止まらない。書く所をパイプにしても、結合の途中の失敗では今までどおり止まる。
#      logs の名前そのものが FIFO・普通のファイル・行き先の無い symlink なら、prepare-screen-qa.sh と本物の起動（lanes_mark_start）は作らずに
#      exit 2 で理由を出す。prepare-screen-qa.sh は logs を作る時に外を指すリンクへ差し替わっても、その先へ書かない。
# 止まるかどうかは上限つきの待ちで確かめる（子は新しいセッション（プロセスグループ）で起動し、時間切れならグループごと止めて赤にする）。
# 差し替えの隙は、直す前（sed・> で開く）と直した後（部品で開く）の両方で同じ所に効く仕掛け（sed の関数・python3 の包み・git / date の包み）で作る。
# 一時リポと偽の CLI（tests/stubs）だけを使い、本物の CLI・ネットワークには触らない。全データを一時領域に置く。
set -euo pipefail
# 裏で起動する読み手（hold_reader）の優先度を下げない（nice を変えられない環境で、& のたびに警告が出ないように）
setopt NO_BG_NICE
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-fifo-writes.XXXXXX")"; T="${T:A}"
# 裏の読み手の pid と、その準備の印（hold_reader が入れ、reader_got_nothing が回収して空に戻す）
reader_pid=""; reader_ready=""
# 赤で途中で終わっても、裏の読み手（FIFO を開いたまま最長 60 秒待つ）を残さない
trap 'st=$?; if [[ -n "${reader_pid:-}" ]]; then kill "$reader_pid" 2>/dev/null || true; wait "$reader_pid" 2>/dev/null || true; fi; (( st != 0 )) || rm -rf -- "$T"' EXIT
H="$T/home"; mkdir -p "$H/.gemini/antigravity-cli" "$H/.config"
STUBS="$LANES_DIR/tests/stubs"
# 呼び出し元の設定を持ち込まない
for v in ${(k)parameters[(I)LANES_*]} ${(k)parameters[(I)CHK_*]} ${(k)parameters[(I)STUB_*]} ${(k)parameters[(I)GEMINI_*]} \
    CLAUDE_BIN CODEX_BIN CLAUDE_MODEL CODEX_MODEL CLAUDE_EFFORT CODEX_EFFORT CLAUDE_IMPL_PERMISSION_MODE CLAUDE_IMPL_ALLOWED_TOOLS \
    CODEX_IMPL_SANDBOX CODEX_REVIEW_SANDBOX XDG_CONFIG_HOME XDG_STATE_HOME; do
  unset "$v" 2>/dev/null || true
done
LANES_DIR="${0:A:h:h}"
export LANES_DIR HOME="$H" PATH="$STUBS:$PATH" LANES_CONF="$T/no-such.conf" LANES_NOTIFY=0 LANES_TOOLS="claude codex gemini"
export LANES_SCRATCH_ROOT="$T/scratch" TMPDIR="$T/" LANES_SCRATCH="$T" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$T/state"
export CLAUDE_BIN="$STUBS/claude" CODEX_BIN="$STUBS/codex" GEMINI_BIN="$STUBS/agy"
export CHK_CACHE="$T/chk-cache/passed.tsv" PYTHONPYCACHEPREFIX="$T/pycache"
REAL_PY="$(command -v python3)"; REAL_GIT="$(command -v git)"
[[ "$REAL_PY" == /* && "$REAL_GIT" == /* ]] || { print -u2 'python3 と git が要る'; exit 2; }

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# <秒> <コマンド...>: 上限つきで回す。標準出力を $T/w.out、標準エラーを $T/w.err、終了コードを within_rc に入れる（時間切れは timeout）。
# 子は新しいセッション（プロセスグループ）で起動し、時間切れならグループごと SIGKILL する（FIFO を開こうとして待つ子を残さない）
within() {
  local limit="$1"; shift
  within_rc="$(python3 -I - "$limit" "$T/w.out" "$T/w.err" "$@" <<'PY'
import os, signal, subprocess, sys
limit, out, err, cmd = float(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
with open(out, "wb") as o, open(err, "wb") as e:
    p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=o, stderr=e, start_new_session=True)
    try:
        rc = p.wait(timeout=limit)
        print(rc if rc >= 0 else 128 - rc)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
        print("timeout")
PY
)"
}
# <期待の終了コード> <説明>: 直前の within の結果を確かめる（時間切れ・違う終了コードなら出力を見せて赤）
expect_rc() {
  [[ "$within_rc" == "$1" ]] && return 0
  print -u2 -- "--- stdout"; cat "$T/w.out" >&2; print -u2 -- "--- stderr"; cat "$T/w.err" >&2
  if [[ "$within_rc" == timeout ]]; then fail "$2: 時間内に返らない（FIFO を開こうとして待ち続けている）"; fi
  fail "$2: 終了コード expected=$1 got=$within_rc"
}
err_has() { grep -qF -- "$1" "$T/w.err" || { cat "$T/w.err" >&2; fail "$2: 標準エラーに「$1」が無い"; }; }
out_has() { grep -qF -- "$1" "$T/w.out" || { cat "$T/w.out" >&2; fail "$2: 標準出力に「$1」が無い"; }; }
still_fifo() { [[ -p "$1" ]] || fail "$2: FIFO が別の物に置き換わった: $1"; }
# _common.sh を読んだ zsh で、スクリプトを上限つきで回す: <秒> <スクリプト> [引数...]（スクリプトの中では $1… が引数）
cz() {
  local limit="$1" script="$2"; shift 2
  within "$limit" zsh -fc "set -euo pipefail; source \"\$LANES_DIR/_common.sh\"; $script" cz "$@"
}
# FIFO の読み口を待たずに開いて持つ（書き手の O_NONBLOCK の open が通る状態にする）。<fifo> <終わりの合図のファイル> <読めた量の書き先>
# 合図のファイルができたら、たまっている分を待たずに読んでバイト数を書く（最長 60 秒）。開いたら <fifo>.ready を作る。
# 前の回の印（.ready）が残っていると、読み手が開く前に準備ができたことになり、書く側が読み手のいない FIFO（ENXIO）で断るだけで通って
# しまう（開いた後の fstat の確かめを確かめない）ので、先に消してから起動する。準備待ちはほかの待ちと同じくらい（30 秒）まで待ち、
# 読み手が先に終わったら待たずに赤にする
hold_reader() {
  rm -f -- "$1.ready" "$2" "$3"
  python3 -I -c 'import os, sys, time
fifo, done, out = sys.argv[1:4]
fd = os.open(fifo, os.O_RDONLY | os.O_NONBLOCK)
try:
    open(fifo + ".ready", "w").close()
    end = time.monotonic() + 60
    while not os.path.exists(done) and time.monotonic() < end:
        time.sleep(0.05)
    n = 0
    try:
        while True:
            b = os.read(fd, 65536)
            if not b:
                break
            n += len(b)
    except BlockingIOError:
        pass
finally:
    os.close(fd)
open(out, "w").write(str(n))' "$@" &
  reader_pid=$! reader_ready="$1.ready"
  local n=0
  while [[ ! -e "$reader_ready" ]]; do
    kill -0 "$reader_pid" 2>/dev/null || fail "FIFO の読み手が、読み口を開く前に終わった"
    n=$(( n + 1 )); (( n <= 600 )) || fail "FIFO の読み口を 30 秒で開けない"
    sleep 0.05
  done
}
# hold_reader を終わらせ、FIFO に何も書かれていないことを確かめる（読み手を回収し、準備の印を消す）
reader_got_nothing() {   # <終わりの合図のファイル> <読めた量の書き先> <説明>
  : > "$1"; wait "$reader_pid" || true
  reader_pid=""; rm -f -- "$reader_ready"
  [[ -f "$2" ]] || fail "$3: 読み手が読めた量を残していない"
  [[ "$(<"$2")" == 0 ]] || fail "$3: FIFO の先（読み手）へ書いた（$(<"$2") バイト）"
}

# ---- 1. 部品（LANES_REGULAR_IO）----
U="$T/unit"; mkdir -p "$U/real"
mkfifo "$U/fifo"
cz 30 'print -r -- 中身 | lanes_write_file "$1"' "$U/fifo"
expect_rc 2 "読み手の無い FIFO へ書く"; err_has 'ERROR: 書き込み先が普通のファイルではない' "読み手の無い FIFO へ書く"; still_fifo "$U/fifo" "読み手の無い FIFO へ書く"
hold_reader "$U/fifo" "$U/done1" "$U/got1"
cz 30 'print -r -- 中身 | lanes_write_file "$1"' "$U/fifo"
expect_rc 2 "読み手のいる FIFO へ書く"; reader_got_nothing "$U/done1" "$U/got1" "読み手のいる FIFO へ書く"
# 断るときは入力を読み捨ててから終わる（パイプの容量より大きい中身でも、左の Python が壊れたパイプの例外を出さない）
cz 30 'python3 -I -c "import sys; sys.stdout.buffer.write(b\"x\" * 300000)" | lanes_write_file "$1"' "$U/fifo"
expect_rc 2 "大きい中身を FIFO へ書く"
if grep -q 'BrokenPipe\|Broken pipe' "$T/w.err"; then cat "$T/w.err" >&2; fail "断った後、パイプの左が壊れたパイプの例外を出した（入力を読み捨てていない）"; fi
pass "部品: 書く先が FIFO なら、読み手がいてもいなくても待たずに 2 で断り、FIFO へ書かない（左のコマンドに壊れたパイプを返さない）"
print -r -- '守る中身' > "$U/victim"
ln -s "$U/victim" "$U/link"; ln -s "$U/nowhere" "$U/dangling"; ln "$U/victim" "$U/hard"; mkdir "$U/dir"; ln -s "$U/real" "$U/dirlink"
for target in link dangling hard dir dirlink/new; do
  cz 30 'print -r -- 書き換え | lanes_write_file "$1"' "$U/$target"
  expect_rc 2 "書く先 $target"; err_has 'ERROR: 書き込み先が普通のファイルではない' "書く先 $target"
done
[[ "$(<"$U/victim")" == '守る中身' && ! -e "$U/nowhere" && -z "$(ls -A "$U/real")" && -z "$(ls -A "$U/dir")" ]] \
  || fail "部品が symlink・ハードリンク・親の symlink の先を書き換えた・作った"
pass "部品: symlink・行き先の無い symlink・ハードリンク・フォルダ・親のフォルダの symlink には書かず、先も書き換えない"
inode() { python3 -I -c 'import os, sys; print(os.lstat(sys.argv[1]).st_ino)' "$1"; }
print -r -- '前の長い中身の行' > "$U/plain"; ino="$(inode "$U/plain")"
cz 30 'print -r -- 新しい | lanes_write_file "$1"' "$U/plain"
expect_rc 0 "普通のファイルへ書く"
[[ "$(<"$U/plain")" == '新しい' && "$(inode "$U/plain")" == "$ino" ]] || fail "普通のファイルを > と同じく（同じ inode で）置き換えていない: $(<"$U/plain")"
cz 30 'print -r -- 作る | lanes_write_file "$1"' "$U/new"
expect_rc 0 "無いファイルへ書く"; [[ -f "$U/new" && "$(<"$U/new")" == '作る' ]] || fail "無いファイルを作って書いていない"
pass "部品: 普通のファイルは同じ inode のまま置き換え、無ければ作る（> と同じ）"
cz 30 'lanes_write_file "$1" sh -c "echo 出力1; echo エラー >&2; echo 出力2; exit 7"' "$U/exec.log"
expect_rc 7 "exec の形の終了コード"
[[ "$(<"$U/exec.log")" == $'出力1\nエラー\n出力2' ]] || fail "exec の形が標準出力と標準エラーを同じ開き口に順番どおり流していない: $(<"$U/exec.log")"
cz 30 'lanes_write_file "$1" bash -c "yes | head -1 >/dev/null; echo rc=\${PIPESTATUS[0]}"' "$U/pipe.log"
expect_rc 0 "exec の形の SIGPIPE"
[[ "$(<"$U/pipe.log")" == 'rc=141' ]] || fail "exec したコマンドで SIGPIPE が既定に戻っていない（無視のまま引き継いだ）: $(<"$U/pipe.log")"
hold_reader "$U/fifo" "$U/done2" "$U/got2"
cz 30 'lanes_write_file "$1" touch "$2"' "$U/fifo" "$U/started"
expect_rc 2 "exec の形で書く先が FIFO"; reader_got_nothing "$U/done2" "$U/got2" "exec の形で書く先が FIFO"
[[ ! -e "$U/started" ]] || fail "書く先が FIFO なのにコマンドを起動した"
pass "部品（exec の形）: 終了コード・出力の順番を保ち、SIGPIPE を既定に戻して起動する。書く先が FIFO なら起動しない"
cz 30 'lanes_state_read "$1"' "$U/plain"; expect_rc 0 "普通のファイルを読む"; [[ "$(<"$T/w.out")" == '新しい' ]] || fail "読んだ中身が違う"
cz 30 'lanes_state_read "$1"' "$U/fifo"; expect_rc 1 "書き手の無い FIFO を読む"; [[ ! -s "$T/w.out" ]] || fail "FIFO から何か出した"
cz 30 'lanes_state_read "$1"' "$U/link"; expect_rc 0 "symlink を読む（今までの [[ -f ]] と同じく辿る）"
cz 30 'print -r -- "[$(lanes_state_value $'"'"'a=1\npid=42\npid=43'"'"' pid)][$(lanes_state_value x pid)]"'
expect_rc 0 "値の取り出し"; [[ "$(<"$T/w.out")" == '[42][]' ]] || fail "最初の pid= の値を取り出していない: $(<"$T/w.out")"
pass "部品（読む）: FIFO は待たずに「読めない」（1）、普通のファイルと symlink の先は読む。値は最初の <キー>= の行から取る"

# ---- 2. 状態ファイルの読み込み: 名前で確かめた直後に FIFO へ差し替わっても止まらない ----
# 差し替えの仕掛け: 直す前は sed が状態ファイルを開き、直した後は python3（read）が開く。その状態ファイルを引数に持つ呼び出しの
# どちらか先の方が、開く直前に 1 回だけ差し替える（ほかの sed・python3 の呼び出しでは差し替えない）
cat > "$T/pyshim" <<EOF
#!/bin/sh
prev=""
for a in "\$@"; do
  if [ "\$prev" = read ] && [ "\$a" = "\$SWAP_TARGET" ] && [ ! -e "\$SWAP_MARK" ]; then
    : > "\$SWAP_MARK"; rm -f -- "\$SWAP_TARGET"; mkfifo -- "\$SWAP_TARGET"
  fi
  prev=\$a
done
exec "$REAL_PY" "\$@"
EOF
chmod +x "$T/pyshim"
SED_SHIM='sed() { local a; for a in "$@"; do if [[ "$a" == "$SWAP_TARGET" && ! -e "$SWAP_MARK" ]]; then : > "$SWAP_MARK"; rm -f -- "$SWAP_TARGET"; mkfifo -- "$SWAP_TARGET"; fi; done; command sed "$@"; }; '
S="$T/state"; mkdir -p "$S"
dead_pid="$(zsh -fc 'sleep 0 & p=$!; wait; print -r -- $p')"
# <説明> <差し替える状態ファイル> <スクリプト> [引数...]
swap_case() {
  local what="$1" target="$2" script="$3"; shift 3
  rm -f -- "$S/mark"
  SWAP_TARGET="$target" SWAP_MARK="$S/mark" LANES_PY_FIXED="$T/pyshim" cz 30 "$SED_SHIM$script" "$@"
  [[ "$within_rc" != timeout ]] || expect_rc 0 "$what"
  [[ -e "$S/mark" ]] || fail "$what: 差し替えの仕掛けが効いていない（テストの用意の誤り）"
  still_fifo "$target" "$what"
}
print -r -- $'pid='"$dead_pid"$'\nlstart=Thu Jan  1 00:00:00 1970' > "$S/a.pid"
swap_case "lanes_pid_alive" "$S/a.pid" 'lanes_pid_alive "$1" || true' "$S/a.pid"
rm -f -- "$S/a.pid"; print -r -- $'child_pid='"$dead_pid"$'\nchild_lstart=Thu Jan  1 00:00:00 1970' > "$S/a.pid"
swap_case "lanes_child_alive" "$S/a.pid" 'lanes_child_alive "$1" || true' "$S/a.pid"
rm -f -- "$S/a.pid"; print -r -- $'child_pid='"$dead_pid"$'\nchild_lstart=Thu Jan  1 00:00:00 1970' > "$S/a.pid"
swap_case "lanes_kill_child" "$S/a.pid" 'LANES_CHILD="$2" LANES_CHILD_LSTART="" LANES_PIDFILE="$1"; lanes_kill_child || true; LANES_CHILD=""' "$S/a.pid" "$dead_pid"
pass "状態ファイル: .pid が名前で確かめた直後に FIFO へ差し替わっても、lanes_pid_alive・lanes_child_alive・lanes_kill_child は止まらない"
# 起動の排他: 生きている .pid（自分のシェル）を読んだ直後に FIFO へ差し替わっても、止める理由（pid の表示）を出すところで止まらない
SW="$T/sw"; git init -q -b main "$SW"; lanes_test_assert_repo "$SW"
git -C "$SW" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit --allow-empty -qm 'test: 初期化'
mkdir -p "$SW/logs"
rm -f -- "$S/mark"
SWAP_TARGET="$SW/logs/x.pid" SWAP_MARK="$S/mark" LANES_PY_FIXED="$T/pyshim" cz 30 "$SED_SHIM"'
print -r -- "pid=$$"$'"'"'\n'"'"'"lstart=$(lanes_ps_lstart $$)" > "$1/logs/x.pid"
lanes_mark_start "$1/logs" x claude "$1"' "$SW"
expect_rc 2 "lanes_mark_start（生きている .pid）"; err_has '同じ label が実行中' "lanes_mark_start（生きている .pid）"
[[ -e "$S/mark" ]] || fail "lanes_mark_start: 差し替えの仕掛けが効いていない"
pass "状態ファイル: 起動の排他で .pid を読んだ直後に FIFO へ差し替わっても止まらず、実行中として断る（exit 2）"
# scratch の .lane: 名前で確かめた直後に FIFO へ差し替わっても止まらず、読めないものとして使わずにずらす
sroot="$LANES_SCRATCH_ROOT/$(zsh -fc 'source "$LANES_DIR/_common.sh"; lanes_scratch_repo "$1"' x "$SW")/lab"
mkdir -p "$sroot"; print -r -- "worktree=${SW:A}" > "$sroot/.lane"
swap_case "lanes_scratch_path" "$sroot/.lane" 'lanes_scratch_path "$1" lab' "$SW"
expect_rc 0 "lanes_scratch_path"; [[ "$(<"$T/w.out")" == "$sroot-2" ]] || fail "読めない .lane の scratch を使った（ずらしていない）: $(<"$T/w.out")"
pass "状態ファイル: scratch の .lane が確かめた直後に FIFO へ差し替わっても止まらず、その scratch を使わずにずらす"
# 監督役の状態ファイル（owns-child）: FIFO なら待たずに「確かめられない」（exit 3）
mkfifo "$S/state.json"
cz 30 'python3 -I -c "$LANES_PROCESS_GUARD" owns-child $$ "Thu Jan  1 00:00:00 1970" "$1"' "$S/state.json"
expect_rc 3 "監督役の状態ファイルが FIFO（owns-child）"; still_fifo "$S/state.json" "owns-child"
pass "状態ファイル: 監督役の状態ファイルが FIFO でも、owns-child は待たずに確かめられないと返す（exit 3）"

# ---- 3. chk-run.sh の出力先と記録 ----
C="$T/chk"; git init -q -b main "$C"; lanes_test_assert_repo "$C"
print -r -- 'logs/' > "$C/.gitignore"; print -r -- '中身' > "$C/a.txt"; git -C "$C" add -A
git -C "$C" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
git clone -q --bare "$C" "$T/origin.git"; git -C "$C" remote add origin "$T/origin.git"; git -C "$C" fetch -q origin
port=49991
# <説明> <出力先> [追加の環境...]: chk-run.sh を --merge origin/main 付きで上限つきで回す
chk() {
  local what="$1" o="$2"; shift 2
  within 90 env LANES_CHECK_CMD='echo 確認の出力; echo 確認のエラー >&2' "$@" bash "$LANES_DIR/chk-run.sh" "$C" "$port" "$o" --merge origin/main --force
}
# 普通の場面: 4 つの出力を普通のファイルとして書き、確認コマンドの出力を順番どおり残して記録する
o="$T/out-ok"; chk "普通の場面" "$o"; expect_rc 0 "chk-run.sh（普通の場面）"; out_has 'recorded=' "chk-run.sh（普通の場面）"
for name in fetch.log merge.log check.log check-state.json; do [[ -f "$o/$name" && ! -L "$o/$name" ]] || fail "出力 $name が普通のファイルでない"; done
[[ "$(<"$o/check.log")" == $'確認の出力\n確認のエラー' ]] || fail "check.log に確認コマンドの出力が順番どおり残っていない: $(<"$o/check.log")"
python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1])); sys.exit(0 if d.get("phase") == "stopping" and d.get("root") else 1)' "$o/check-state.json" \
  || fail "check-state.json に監督役の状態が無い"
pass "chk-run.sh: 普通の場面は今までどおり 4 つの出力を書き、check.log に出力を順番どおり残して記録する"
# 前からある FIFO・ハードリンク: 何も回さずに exit 2（名前を出す）
for name in fetch.log merge.log check.log check-state.json; do
  o="$T/out-fifo-$name"; mkdir -p "$o"; mkfifo "$o/$name"
  chk "出力先の $name が FIFO" "$o"; expect_rc 2 "出力先の $name が FIFO"
  err_has "出力先に普通のファイルでない物" "出力先の $name が FIFO"; err_has "$name" "出力先の $name が FIFO"; still_fifo "$o/$name" "出力先の $name"
done
o="$T/out-hard"; mkdir -p "$o"; print -r -- '守る中身' > "$T/hard-victim"; ln "$T/hard-victim" "$o/check.log"
chk "出力先の check.log がハードリンク" "$o"; expect_rc 2 "出力先の check.log がハードリンク"
[[ "$(<"$T/hard-victim")" == '守る中身' ]] || fail "ハードリンクの先を書き換えた"
mkdir -p "$T/fifo-cache"; mkfifo "$T/fifo-cache/passed.tsv"
o="$T/out-cache"; chk "記録（passed.tsv）が FIFO" "$o" CHK_CACHE="$T/fifo-cache/passed.tsv"
expect_rc 2 "記録（passed.tsv）が FIFO"; err_has 'passed.tsv' "記録（passed.tsv）が FIFO"; still_fifo "$T/fifo-cache/passed.tsv" "記録"
pass "chk-run.sh: 出力先（fetch.log・merge.log・check.log・check-state.json）の FIFO・ハードリンクと、記録の FIFO は、待たずに exit 2 で断る"
# 確かめた後の差し替え: git の包みが、決めた git の呼び出しの時に 1 回だけ出力を FIFO へ差し替える
mkdir -p "$T/gitshim"
cat > "$T/gitshim/git" <<EOF
#!/bin/sh
case " \$* " in
  *" \$SWAP_ON "*) if [ ! -e "\$SWAP_MARK" ]; then : > "\$SWAP_MARK"; rm -f -- "\$SWAP_TARGET"; mkfifo -- "\$SWAP_TARGET"; fi ;;
esac
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$T/gitshim/git"
# <差し替える出力> <差し替える時の git の引数> <期待の終了コード> <期待の出力>
race_chk() {
  local name="$1" on="$2" want="$3" says="$4" o="$T/out-race-$1"
  mkdir -p "$o"; rm -f -- "$T/gitshim.mark"
  chk "確かめた後に $name が FIFO" "$o" PATH="$T/gitshim:$PATH" SWAP_ON="$on" SWAP_TARGET="$o/$name" SWAP_MARK="$T/gitshim.mark"
  [[ -e "$T/gitshim.mark" ]] || { cat "$T/w.err" >&2; fail "$name: 差し替えの仕掛けが効いていない（テストの用意の誤り）"; }
  expect_rc "$want" "確かめた後に $name が FIFO"
  err_has 'ERROR: 書き込み先が普通のファイルではない' "確かめた後に $name が FIFO"; out_has "$says" "確かめた後に $name が FIFO"
  still_fifo "$o/$name" "確かめた後の $name"
}
race_chk fetch.log 'remote get-url origin' 1 'fetch=FAIL'
race_chk merge.log 'fetch -q origin' 1 'merge=FAIL'
race_chk check-state.json 'rev-parse --verify HEAD^{tree}' 1 'head='
race_chk check.log 'rev-parse --verify HEAD^{tree}' 1 'check=2（LANES_CHECK_CMD）'
# 失敗したときのログの末尾も待たずに読む: fetch が失敗した後、末尾を読むために fetch.log を開く直前に FIFO へ差し替える。
# 直した後の形（"$py" … read <fetch.log> | tail -5）では、2 節の pyshim が、読む python3 を起動する直前に差し替える。直す前の形
# （tail -5 <fetch.log>）では、引数に fetch.log を持つ tail の包みが差し替える。直した後の形の tail は標準入力を読むので包みは差し替えず、
# パイプの左右のどちらが先に起動しても、差し替えは必ず開く前に起きる（左右の競走で、差し替える前の普通のファイルを読んで通ることは無い）。
# どちらでもない読み方（cat <fetch.log> | tail など）に変えると差し替えが起きず、仕掛けが効いていないとして赤になる
C2="$T/chk2"; git clone -q "$C" "$C2"; lanes_test_assert_repo "$C2"; git -C "$C2" remote set-url origin "$T/no-such-origin.git"
REAL_TAIL="$(command -v tail)"; mkdir -p "$T/tailshim"
cat > "$T/tailshim/tail" <<EOF
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = "\$SWAP_TARGET" ] && [ ! -e "\$SWAP_MARK" ]; then : > "\$SWAP_MARK"; rm -f -- "\$SWAP_TARGET"; mkfifo -- "\$SWAP_TARGET"; fi
done
exec "$REAL_TAIL" "\$@"
EOF
chmod +x "$T/tailshim/tail"
o="$T/out-tail"; mkdir -p "$o"; rm -f -- "$T/tail.mark"
within 90 env LANES_CHECK_CMD=true LANES_PY_FIXED="$T/pyshim" PATH="$T/tailshim:$PATH" SWAP_TARGET="$o/fetch.log" SWAP_MARK="$T/tail.mark" \
  bash "$LANES_DIR/chk-run.sh" "$C2" "$port" "$o" --force
[[ -e "$T/tail.mark" ]] || { cat "$T/w.err" >&2; fail "失敗ログの末尾: 差し替えの仕掛けが効いていない"; }
expect_rc 1 "chk-run.sh（失敗ログの末尾を出す直前に FIFO）"; out_has 'fetch=FAIL' "chk-run.sh（失敗ログの末尾を出す直前に FIFO）"
still_fifo "$o/fetch.log" "失敗ログの末尾"
pass "chk-run.sh: 確かめた後に出力が FIFO へ差し替わっても止まらず、書かずに失敗で終わる（fetch=FAIL・merge=FAIL・check=2 など）。失敗ログの末尾を出す所も止まらない"

# ---- 4. prepare-screen-qa.sh と dry-run ----
base="$T/base"; wt="$T/wt"
git init -q -b main "$base"; lanes_test_assert_repo "$base"
print -r -- 'logs/' > "$base/.gitignore"; print -r -- '元の内容' > "$base/a.txt"; git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
git -C "$base" worktree add -q -b feat/fifo "$wt"
git -C "$wt" update-ref refs/remotes/origin/develop HEAD
head="$(git -C "$wt" rev-parse HEAD)"
print -r -- '担当の確認だけを行う。' > "$T/prompt.md"
L="$wt/logs"
psq() { within 60 env "$@" zsh -f "$LANES_DIR/prepare-screen-qa.sh" "$wt" sq --url https://preview.example.com/; }
for name in sq.prompt.md sq.meta.txt other.fifo; do
  rm -rf -- "$L"; mkdir -p "$L"; mkfifo "$L/$name"
  psq; expect_rc 2 "prepare-screen-qa.sh（logs/$name が FIFO）"; err_has "logs/$name" "prepare-screen-qa.sh（logs/$name が FIFO）"
  err_has '特殊ファイル' "prepare-screen-qa.sh（logs/$name が FIFO）"; still_fifo "$L/$name" "prepare-screen-qa.sh"
done
rm -rf -- "$L"
psq; expect_rc 0 "prepare-screen-qa.sh（普通の場面）"
[[ -f "$L/sq.prompt.md" && -f "$L/sq.meta.txt" ]] && grep -q '^preview=https://preview.example.com/$' "$L/sq.meta.txt" || fail "prepare-screen-qa.sh が普通の場面で書いていない"
# 確かめた後の差し替え: プロンプトを書いている間（中で date を呼ぶ）に meta を FIFO へ差し替える
mkdir -p "$T/dateshim"
cat > "$T/dateshim/date" <<EOF
#!/bin/sh
if [ ! -e "\$SWAP_MARK" ]; then : > "\$SWAP_MARK"; rm -f -- "\$SWAP_TARGET"; mkfifo -- "\$SWAP_TARGET"; fi
exec /bin/date "\$@"
EOF
chmod +x "$T/dateshim/date"
rm -rf -- "$L" "$T/date.mark"
psq PATH="$T/dateshim:$PATH" SWAP_TARGET="$L/sq.meta.txt" SWAP_MARK="$T/date.mark"
[[ -e "$T/date.mark" ]] || fail "prepare-screen-qa.sh: 差し替えの仕掛けが効いていない"
expect_rc 2 "prepare-screen-qa.sh（書く直前に meta が FIFO）"; err_has 'ERROR: 書き込み先が普通のファイルではない' "prepare-screen-qa.sh（書く直前に meta が FIFO）"
still_fifo "$L/sq.meta.txt" "prepare-screen-qa.sh"
# 確かめた後の差し替え: 台帳へ載せる時（logs/ の検査の後・プロンプトを書く前）に、プロンプトの名前を FIFO へ差し替える
cat > "$T/pyclaim" <<EOF
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = "\$SWAP_ON_ARG" ] && [ ! -e "\$SWAP_MARK" ]; then : > "\$SWAP_MARK"; rm -f -- "\$SWAP_TARGET"; mkfifo -- "\$SWAP_TARGET"; fi
done
exec "$REAL_PY" "\$@"
EOF
chmod +x "$T/pyclaim"
rm -rf -- "$L" "$T/claim.mark"
psq LANES_PY_FIXED="$T/pyclaim" SWAP_ON_ARG=label:sq SWAP_TARGET="$L/sq.prompt.md" SWAP_MARK="$T/claim.mark"
[[ -e "$T/claim.mark" ]] || { cat "$T/w.err" >&2; fail "prepare-screen-qa.sh: 台帳での差し替えの仕掛けが効いていない"; }
expect_rc 2 "prepare-screen-qa.sh（書く直前にプロンプトが FIFO）"; err_has 'ERROR: 書き込み先が普通のファイルではない' "prepare-screen-qa.sh（書く直前にプロンプトが FIFO）"
still_fifo "$L/sq.prompt.md" "prepare-screen-qa.sh"
pass "prepare-screen-qa.sh: logs/ に FIFO があれば exit 2 で断り（書く先でも、ほかの名前でも）、書く直前に FIFO へ差し替わっても止まらない"
# logs の名前そのものが FIFO・普通のファイル・行き先の無い symlink: logs を作る mkdir で落ちず（exit 1）、本物の起動と同じ検査の理由を出して exit 2
for kind in fifo file dangling; do
  rm -rf -- "$L" "$T/no-such-logs"
  case "$kind" in
    fifo) mkfifo "$L" ;;
    file) print -r -- '守る中身' > "$L" ;;
    dangling) ln -s "$T/no-such-logs" "$L" ;;
  esac
  psq; expect_rc 2 "prepare-screen-qa.sh（logs が $kind）"; err_has '本物のフォルダではない' "prepare-screen-qa.sh（logs が $kind）"
  cz 30 'lanes_mark_start "$1/logs" x claude "$1"' "$wt"
  expect_rc 2 "lanes_mark_start（logs が $kind）"; err_has '本物のフォルダではない' "lanes_mark_start（logs が $kind）"
  [[ ! -e "$T/no-such-logs" ]] || fail "logs が $kind: 行き先の無い symlink の先を作った"
  case "$kind" in
    fifo) still_fifo "$L" "logs が FIFO" ;;
    file) [[ -f "$L" && "$(<"$L")" == '守る中身' ]] || fail "logs が普通のファイル: 置き換えた・書き換えた" ;;
    dangling) [[ -L "$L" ]] || fail "logs が行き先の無い symlink: 置き換えた" ;;
  esac
done
rm -f -- "$L"
pass "prepare-screen-qa.sh・lanes_mark_start: logs の名前が FIFO・普通のファイル・行き先の無い symlink なら、作らずに理由を出して exit 2（mkdir の失敗の 1 ではない）"
# 検査の後の差し替え: logs を作る mkdir の直前に、logs を作業ツリーの外のフォルダへのリンクへ差し替える
# （リンクを展開した logs のパスで書くと、台帳・プロンプト・meta をリンクの先（作業ツリーの外）へ書いてしまう）
REAL_MKDIR="$(command -v mkdir)"; [[ "$REAL_MKDIR" == /* ]] || fail "mkdir が外のコマンドではない（テストの前提の誤り）"
mkdir -p "$T/mkdirshim"
cat > "$T/mkdirshim/mkdir" <<EOF
#!/bin/sh
for a in "\$@"; do
  if [ "\$a" = "\$SWAP_TARGET" ] && [ ! -e "\$SWAP_MARK" ]; then : > "\$SWAP_MARK"; rm -rf -- "\$SWAP_TARGET"; ln -s -- "\$SWAP_TO" "\$SWAP_TARGET"; fi
done
exec "$REAL_MKDIR" "\$@"
EOF
chmod +x "$T/mkdirshim/mkdir"
rm -rf -- "$L" "$T/mkdir.mark" "$T/psq-evil"; mkdir -p "$T/psq-evil"
psq PATH="$T/mkdirshim:$PATH" SWAP_TARGET="$L" SWAP_TO="$T/psq-evil" SWAP_MARK="$T/mkdir.mark"
[[ -e "$T/mkdir.mark" ]] || { cat "$T/w.err" >&2; fail "prepare-screen-qa.sh: mkdir での差し替えの仕掛けが効いていない（テストの用意の誤り）"; }
expect_rc 2 "prepare-screen-qa.sh（logs を作る時に外へのリンクへ差し替え）"
err_has '本物のフォルダではない' "prepare-screen-qa.sh（logs を作る時に外へのリンクへ差し替え）"
[[ -z "$(ls -A "$T/psq-evil")" ]] || fail "prepare-screen-qa.sh が logs のリンクの先（作業ツリーの外）に書いた: $(ls -A "$T/psq-evil")"
rm -f -- "$L"
pass "prepare-screen-qa.sh: logs を作る時に作業ツリーの外へのリンクへ差し替えられても、リンクを展開して外へ書かず、exit 2 で断る"

# dry-run を持つランチャ。<ランチャ> <label> [引数...]
gemini_review=1
[[ "$(uname -s)" == Darwin && -x /usr/bin/sandbox-exec ]] || gemini_review=0
dry() { local name="$1" label="$2"; shift 2; within 60 zsh -f "$LANES_DIR/$name" "$wt" "$T/prompt.md" "$label" "$@" --dry-run; }
typeset -a launchers
launchers=("run-claude.sh d1" "run-claude-review.sh d2 --base $head" "run-codex-review.sh d3 --base $head" "run-qa.sh d4"
  "run-gemini.sh d5 --verify true --allow-path a.txt")
(( gemini_review )) && launchers+=("run-gemini-review.sh d6 --base $head")
print -r -- '守る中身' > "$T/dry-victim"
for spec in "${launchers[@]}"; do
  args=(${=spec}); name="$args[1]"; label="$args[2]"
  # 普通の場面: 書く
  rm -rf -- "$L"
  dry "${args[@]}"; expect_rc 0 "$name --dry-run（普通の場面）"
  [[ -f "$L/$label.dry-run.prompt.md" && ! -L "$L/$label.dry-run.prompt.md" ]] || fail "$name: dry-run が指示書を書いていない"
  [[ ! -e "$L/$label.pid" && ! -e "$L/$label.done" ]] || fail "$name: dry-run が .pid / .done を作った"
  # 書く先が FIFO: 待たずに断る
  rm -rf -- "$L"; mkdir -p "$L"; mkfifo "$L/$label.dry-run.prompt.md"
  dry "${args[@]}"; expect_rc 2 "$name --dry-run（書く先が FIFO）"
  err_has "logs/$label.dry-run.prompt.md" "$name --dry-run（書く先が FIFO）"; still_fifo "$L/$label.dry-run.prompt.md" "$name --dry-run"
  [[ ! -e "$L/$label.pid" && ! -e "$L/$label.done" ]] || fail "$name: 断った dry-run が .pid / .done を作った"
  # 書く先が symlink: 断って、先を書き換えない
  rm -rf -- "$L"; mkdir -p "$L"; ln -s "$T/dry-victim" "$L/$label.dry-run.prompt.md"
  dry "${args[@]}"; expect_rc 2 "$name --dry-run（書く先が symlink）"
  [[ "$(<"$T/dry-victim")" == '守る中身' && -L "$L/$label.dry-run.prompt.md" ]] || fail "$name: dry-run が symlink の先を書き換えた・置き換えた"
  # logs/ が symlink: 断って、先に何も書かない
  rm -rf -- "$L" "$T/dry-evil"; mkdir -p "$T/dry-evil"; ln -s "$T/dry-evil" "$L"
  dry "${args[@]}"; expect_rc 2 "$name --dry-run（logs/ が symlink）"; err_has '本物のフォルダではない' "$name --dry-run（logs/ が symlink）"
  [[ -z "$(ls -A "$T/dry-evil")" ]] || fail "$name: dry-run が logs/ の symlink の先に書いた: $(ls -A "$T/dry-evil")"
  rm -f -- "$L"
  pass "$name --dry-run: 書く先の FIFO・symlink、logs/ の symlink を、本物の起動と同じ検査で断り（exit 2）、先へ書かない"
done
(( gemini_review )) || print -r -- "LANES_PARTIAL: 端末サンドボックス（sandbox-exec）の無い環境なので run-gemini-review.sh の dry-run は確かめていない"
# 確かめた後の差し替え: logs/ の検査の後・書く直前（枝の名前を git に聞く時）に、指示書の名前を FIFO へ差し替える
# （run-gemini-review.sh は別の名前に書いてから置き換えるので FIFO を開かない。ここでは扱わない）
for spec in "${launchers[@]}"; do
  args=(${=spec}); name="$args[1]"; label="$args[2]"
  [[ "$name" != run-gemini-review.sh ]] || continue
  rm -rf -- "$L" "$T/gitshim.mark"
  within 60 env PATH="$T/gitshim:$PATH" SWAP_ON='branch --show-current' SWAP_TARGET="$L/$label.dry-run.prompt.md" SWAP_MARK="$T/gitshim.mark" \
    zsh -f "$LANES_DIR/$name" "$wt" "$T/prompt.md" "$label" "${(@)args[3,-1]}" --dry-run
  [[ -e "$T/gitshim.mark" ]] || { cat "$T/w.err" >&2; fail "$name: 差し替えの仕掛けが効いていない"; }
  expect_rc 2 "$name --dry-run（書く直前に FIFO）"; err_has 'ERROR: 書き込み先が普通のファイルではない' "$name --dry-run（書く直前に FIFO）"
  if grep -q 'BrokenPipe\|Broken pipe\|Traceback' "$T/w.err"; then cat "$T/w.err" >&2; fail "$name: 断った後に、結合が壊れたパイプの例外を出した"; fi
  still_fifo "$L/$label.dry-run.prompt.md" "$name --dry-run"
  pass "$name --dry-run: 検査の後・書く直前に FIFO へ差し替わっても止まらず、書かずに exit 2"
done
# 書く所をパイプ（{ … } | lanes_write_file）にしても、結合の途中の失敗では今までの { … } > と同じく止まる
# （|| で受けると、zsh は左の { } の中で set -e を効かせず、前置きを落とした指示書を書き切って 0 で終わる）
K="$T/kit"; mkdir -p "$K"; cp -R "$LANES_DIR" "$K/lanes"; chmod 000 "$K/lanes/templates/claude-impl-preamble.md"
if [[ -r "$K/lanes/templates/claude-impl-preamble.md" ]]; then
  print -r -- "LANES_PARTIAL: 読めないファイルを作れない（root など）ので、結合の途中の失敗で止まることは確かめていない"
else
  rm -rf -- "$L"
  within 60 zsh -f "$K/lanes/run-claude.sh" "$wt" "$T/prompt.md" d7 --dry-run
  [[ "$within_rc" != 0 && "$within_rc" != timeout ]] || { cat "$T/w.err" >&2; fail "前置きを読めないのに止まらなかった（rc=$within_rc）"; }
  if grep -qF '担当の確認だけを行う。' "$L/d7.dry-run.prompt.md" 2>/dev/null; then fail "前置きを読めないのに、前置きを落とした指示書を書き切った"; fi
  pass "run-claude.sh --dry-run: 結合の途中（前置きを読めない）で失敗したら、今までどおり止まり、前置きを落とした指示書を書き切らない"
fi
chmod 644 "$K/lanes/templates/claude-impl-preamble.md"

print -r -- "PASS: fifo writes（$count 件）"
