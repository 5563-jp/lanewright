#!/bin/zsh -f
# 指示書の名前がランチャの記録とぶつかるとき、および指示書が無い・普通のファイルでないとき、
# 何も書かず・何も動かさず理由を出して EXIT:2 で止まることのテスト（Issue #107）。
# 確かめること:
#   1. 6 つのランチャで logs/<label>.prompt.md / .dry-run.prompt.md、run-codex.sh で logs/<label>.last.md を渡すと、
#      既存記録の有無・通常起動か --dry-run かに関わらず、.done を含めファイルを 1 つも作らず・動かさず EXIT:2 になり、
#      lanes-status.sh は前の状態のまま（初回なら NONE）になる。
#      run-codex.sh は書かない logs/<label>.prompt.md と .dry-run.prompt.md を今までどおり許可する
#   2. リンク（別名 → 記録、記録 → 外の指示書、2 ノード循環リンク）や ./logs/../logs/ の書き方でも同じく保護し、
#      親のリンクを先にたどるパス（brief.md → link/../logs/<label>.log、および link/../logs/<label>.log 直接指定、link → other/nested）は
#      比較・読み込みとも実際の指示書 other/logs/<label>.log を使い、無関係な logs/<label>.log とぶつからず別ファイルも読まない
#   3. 引数の書き間違い（レビューの --round 誤記、全 7 本の不明オプション・設定値誤り）と同時にぶつかる指示書を渡しても、
#      失敗記録や回転より先に衝突検査で止まり、ファイルを 1 つも作らず・動かさない
#   4. 大文字・小文字だけが違う実在の指示書名で、ファイルシステムが同一ファイルを指す環境では止まり、区別する環境では許可される
#   5. 衝突検査の直後・記録を作る前に、指示書が実在する普通のファイルかを確かめ、未作成（大文字違いの logs/JOB.PID・logs/.LANES-RECORDS を含む）・
#      ディレクトリ・FIFO（読み手なしでも待たない）・リンク切れでは偽の CLI を呼ばず何も作らず EXIT:2 で止まる
#   6. 各ランチャ固有の記録・label 省略（別名リンク brief.md → logs/job.log を含む）・.done 等の保護・前回の .pid / .done の不変・振り分け入口経由（入口自身の label 決定を含む）も仕様どおり
#   7. ぶつからない実在の通常ファイル（logs/<label>-brief.md・logs/<label>.notes.md、および空白や \ を含む一時フォルダ・リポジトリ名と記録からの読み戻し）では 7 つのランチャすべてで今までどおり起動する
#   8. 守りを 1 つずつ外した写し・部品差し替え・崩れた表示例（出力命令の書式に依存しない形）では、それぞれ想定した壊れ方で保護条件が崩れて赤になる（差し替えの異常終了や空出力は失敗にする）
# 偽の CLI（lanes/tests/stubs）と一時リポだけを使い、本物の CLI・ネットワークには触らない。全データを一時領域に置く。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-prompt-name.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT
H="$T/home"; mkdir -p "$H/.gemini/antigravity-cli" "$H/.config"
STUBS="${0:A:h}/stubs"
for v in ${(k)parameters[(I)LANES_*]} ${(k)parameters[(I)CHK_*]} ${(k)parameters[(I)STUB_*]} ${(k)parameters[(I)GEMINI_*]} \
    CLAUDE_BIN CODEX_BIN GEMINI_BIN CLAUDE_MODEL CODEX_MODEL GEMINI_MODEL CLAUDE_EFFORT CODEX_EFFORT GEMINI_EFFORT \
    CLAUDE_IMPL_PERMISSION_MODE CLAUDE_IMPL_ALLOWED_TOOLS CODEX_IMPL_SANDBOX CODEX_REVIEW_SANDBOX XDG_CONFIG_HOME XDG_STATE_HOME; do
  unset "$v" 2>/dev/null || true
done
LANES_DIR="${0:A:h:h}"
export HOME="$H" PATH="$STUBS:$PATH" LANES_CONF="$T/no-such.conf" LANES_NOTIFY=0 LANES_TOOLS="claude codex gemini"
export LANES_REVIEW_REUSE_CHECKS=0
export LANES_SCRATCH_ROOT="$T/scratch" TMPDIR="$T/" LANES_SCRATCH="$T" XDG_CONFIG_HOME="$H/.config" XDG_STATE_HOME="$T/state"
export CLAUDE_BIN="$STUBS/claude" CODEX_BIN="$STUBS/codex" GEMINI_BIN="$STUBS/agy"
export CHK_CACHE="$T/chk-cache/passed.tsv" PYTHONPYCACHEPREFIX="$T/pycache"
export GEMINI_POLL_SEC=1 GEMINI_IDLE_GRACE=5 GEMINI_IDLE_RESUME_GRACE=5 GEMINI_NOOUTPUT_SEC=30 GEMINI_PRINT_TIMEOUT=20s GEMINI_REVIEW_PRINT_TIMEOUT=20s
export STUB_LOG="$T/stub.jsonl" STUB_CODEX_STDIN="$T/codex.stdin"
: > "$STUB_LOG"
CLEAN_BODY=$'問題なし\nCHECKS: typecheck=NA lint=NA unit=NA build=SKIP\nVERDICT: CLEAN'
export STUB_CLAUDE_RESULT="$CLEAN_BODY" STUB_AGY_RESPONSE="$CLEAN_BODY" STUB_CODEX_RESULT=$'作業完了\nVERDICT: CLEAN'

can_sandbox_exec=0
if [[ "$(uname -s)" == Darwin && -x /usr/bin/sandbox-exec ]] \
   && /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny file-write*)' /usr/bin/true 2>/dev/null; then
  can_sandbox_exec=1
fi
can_supervise=0
if ps -axo pid=,ppid=,pgid=,lstart=,stat= >/dev/null 2>&1; then
  can_supervise=1
fi

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -ru2 -- "FAIL: $*（$T）"; exit 1; }

base="$T/base"; wt="$T/wt"; ext="$T/ext"; mkdir -p "$ext"
git init -q -b main "$base"; lanes_test_assert_repo "$base"
print -rl -- 'logs/' 'other/' 'link' 'badlink' 'brief.md' > "$base/.gitignore"
print -r -- '初期内容' > "$base/a.txt"
git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
base_sha="$(git -C "$base" rev-parse HEAD)"
git -C "$base" worktree add -q -b feat/prompt-name "$wt"
git -C "$wt" config user.name "Test User"; git -C "$wt" config user.email you@example.com; git -C "$wt" config commit.gpgSign false
git -C "$wt" update-ref refs/remotes/origin/develop "$base_sha"
print -r -- '変更内容' > "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm 'feat: テスト変更'

# 実行場所のファイルシステムが大文字・小文字を区別しない（同じ inode を指す）かを実測する
mkdir -p "$wt/logs"
print -r -- probe > "$wt/logs/.case-probe"
case_insensitive=0
if [[ -e "$wt/logs/.CASE-PROBE" ]] && python3 -I -c 'import os, sys
sys.exit(0 if os.path.samestat(os.stat(sys.argv[1]), os.stat(sys.argv[2])) else 1)' \
   "$wt/logs/.case-probe" "$wt/logs/.CASE-PROBE" 2>/dev/null; then
  case_insensitive=1
fi
rm -rf -- "$wt/logs"

typeset -ga ALL_LAUNCHERS=(
  run-claude.sh
  run-gemini.sh
  run-qa.sh
  run-claude-review.sh
  run-codex-review.sh
  run-gemini-review.sh
  run-codex.sh
)
typeset -ga PROMPT_FILE_LAUNCHERS=(
  run-claude.sh
  run-gemini.sh
  run-qa.sh
  run-claude-review.sh
  run-codex-review.sh
  run-gemini-review.sh
)
typeset -ga REVIEW_LAUNCHERS=(
  run-claude-review.sh
  run-codex-review.sh
  run-gemini-review.sh
)

# 各ランチャが主に書く代表記録の拡張子（run-codex.sh は last.md、ほか 6 本は prompt.md）
primary_suffix_for() {
  if [[ "$1" == run-codex.sh ]]; then print -r -- last.md; else print -r -- prompt.md; fi
}

# <ランチャ> → REPLY_ARGS に必須の追加引数を入れる
extra_args_for() {
  typeset -ga REPLY_ARGS=()
  case "$1" in
    run-gemini.sh) REPLY_ARGS=(--verify true --allow-path a.txt --no-push) ;;
    run-claude-review.sh|run-codex-review.sh|run-gemini-review.sh) REPLY_ARGS=(--base "$base_sha") ;;
  esac
}

# logs/ 内の全エントリ（隠しファイル・複数拡張子の .prev-* も含む）の名前・種別・内容指紋を JSON 1 行で返す
logs_snapshot() {
  python3 -I - "$1" <<'PY'
import hashlib, json, os, stat, sys
d = sys.argv[1]
if not os.path.lexists(d):
    print("MISSING")
    sys.exit(0)
items = {}
for name in sorted(os.listdir(d)):
    p = os.path.join(d, name)
    st = os.lstat(p)
    if stat.S_ISLNK(st.st_mode):
        items[name] = ["link", os.readlink(p)]
    elif stat.S_ISREG(st.st_mode):
        with open(p, "rb") as f:
            items[name] = ["file", hashlib.sha256(f.read()).hexdigest()]
    else:
        items[name] = ["other", stat.S_IFMT(st.st_mode)]
print(json.dumps(items, ensure_ascii=False, sort_keys=True))
PY
}

# lanes-status.sh が指定の状態語を返すことを確かめる
assert_status_word() {
  local d_lanes="$1" lbl="$2" want_word="$3" want_rc="$4" desc="$5"
  local st_out="" st_rc=0
  st_out="$(zsh -f "$d_lanes/lanes-status.sh" "$wt" "$lbl" 2>&1)" || st_rc=$?
  (( st_rc == want_rc )) && [[ "$st_out" == *"$want_word"* ]] \
    || fail "$desc: lanes-status.sh の結果が想定外（want=$want_word/$want_rc got_rc=$st_rc out=$st_out）"
}

# 指示書とは別の既存の記録一式（.pid・.done・.stderr.log・.log・.prompt.md 等。渡した衝突ファイル名だけは除く）を用意する
seed_existing_records() {
  local lbl="$1" skip_name="${2:-}"
  mkdir -p "$wt/logs"
  local pair rn rb
  for pair in \
      "$lbl.pid|pid=999999"$'\n'"lstart="$'\n'"lane=claude" \
      "$lbl.done|EXIT:0"$'\n'"VERDICT: CLEAN"$'\n'"finished=2000-01-01 00:00:00 JST"$'\n'"elapsed_min=1" \
      "$lbl.stderr.log|前回の標準エラー $lbl" \
      "$lbl.log|前回の本文ログ $lbl" \
      "$lbl.prompt.md|前回の結合プロンプト $lbl"; do
    rn="${pair%%|*}"; rb="${pair#*|}"
    [[ "$rn" == "$skip_name" ]] && continue
    print -r -- "$rb" > "$wt/logs/$rn"
  done
}

# 偽の CLI が本処理（claude -p / codex exec / agy -p）として呼ばれた回数
cli_exec_calls() {
  python3 -I - "$STUB_LOG" <<'PY'
import json, sys
n = 0
for line in open(sys.argv[1], encoding="utf-8"):
    if not line.strip():
        continue
    c = json.loads(line)
    a = c.get("args", [])
    b = c.get("bin", "")
    if b in ("claude", "agy") and ("-p" in a or "--print" in a):
        n += 1
    elif b == "codex" and "exec" in a:
        n += 1
print(n)
PY
}

# <dir_lanes> <ランチャ> <cwd> <prompt引数> <label（空なら省略）> [追加フラグ...]
typeset -ga EXTRA_ENV=()
invoke_launcher() {
  local d_lanes="$1" launcher="$2" run_cwd="$3" p_arg="$4" lbl="$5"; shift 5
  extra_args_for "$launcher"
  local -a cmd_args
  cmd_args=("$wt" "$p_arg")
  [[ -n "$lbl" ]] && cmd_args+=("$lbl")
  cmd_args+=("${REPLY_ARGS[@]}" "$@")
  : > "$STUB_LOG"; rm -f -- "$STUB_CODEX_STDIN"; RC=0
  ( cd "$run_cwd" && env "${EXTRA_ENV[@]}" zsh -f "$d_lanes/$launcher" "${cmd_args[@]}" ) > "$T/out" 2> "$T/err" || RC=$?
}

# 上限秒つきでコマンドを実行し、時間切れならグループごと SIGKILL する（FIFO 待ちの退行でもハングしない）
invoke_launcher_within() {
  local limit="$1" d_lanes="$2" launcher="$3" run_cwd="$4" p_arg="$5" lbl="$6"; shift 6
  extra_args_for "$launcher"
  local -a cmd_args
  cmd_args=("$wt" "$p_arg")
  [[ -n "$lbl" ]] && cmd_args+=("$lbl")
  cmd_args+=("${REPLY_ARGS[@]}" "$@")
  : > "$STUB_LOG"; rm -f -- "$STUB_CODEX_STDIN"; RC=0
  local res
  res="$(python3 -I - "$limit" "$run_cwd" "$T/out" "$T/err" "$d_lanes/$launcher" "${cmd_args[@]}" <<'PY'
import os, signal, subprocess, sys
limit, cwd, out, err, script = float(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
args = sys.argv[6:]
with open(out, "wb") as o, open(err, "wb") as e:
    p = subprocess.Popen(["zsh", "-f", script, *args], cwd=cwd, stdin=subprocess.DEVNULL,
                         stdout=o, stderr=e, start_new_session=True)
    try:
        rc = p.wait(timeout=limit)
        print(rc if rc >= 0 else 128 - rc)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
        print("timeout")
PY
)"
  [[ "$res" != timeout ]] || fail "$launcher [$p_arg]: ${limit}s 以内に返らない（FIFO 等を open して待っている疑い）"
  RC="$res"
}

# run-codex.sh の --dry-run 標準出力と logs/<label>.log の prompt 行の照合（print -r のそのままの表示に合わせる）
codex_dry_matches() {
  [[ -s "$1" ]] || return 1
  local line needle="< ${(q)2} >"
  for line in "${(@f)$(<"$1")}"; do
    [[ "$line" == "[dry-run] "*"$needle"* ]] && return 0
  done
  return 1
}
codex_log_matches() {
  [[ -s "$1" ]] || return 1
  local line want="prompt: $2"
  for line in "${(@f)$(<"$1")}"; do
    [[ "$line" == "$want" ]] && return 0
  done
  return 1
}
# 直す前（print --）の表示で空白の引用や \t・\\ が実際に崩れた行であること（空の出力や該当行の無いログは通さない）
codex_dry_garbled() {
  local want_tail='/lanes test\tdir\\sub/ext\tdir/real brief\t1.md >' line
  ! codex_dry_matches "$1" "$2" || return 1
  [[ -s "$1" ]] || return 1
  for line in "${(@f)$(<"$1")}"; do
    [[ "$line" == "[dry-run] "*" < "*"$want_tail"* ]] && return 0
  done
  return 1
}
codex_log_garbled() {
  local want_tail='/lanes test'$'\t''dir\sub/ext'$'\t''dir/real brief'$'\t''1.md' line
  ! codex_log_matches "$1" "$2" || return 1
  [[ -s "$1" ]] || return 1
  for line in "${(@f)$(<"$1")}"; do
    [[ "$line" == "prompt: "*"$want_tail" ]] && return 0
  done
  return 1
}

# ぶつからない指示書が正常起動（--dry-run と本実行）して実際の指示書を読み、元の中身のまま残ることの共通検証
# <説明> <ランチャ> <cwd> <prompt引数> <label> <実際のファイル（realpath）> <期待マーカー> [混入禁止マーカー]
assert_allowed_run_from() {
  local desc="$1" launcher="$2" run_cwd="$3" p_arg="$4" lbl="$5" keep_file="$6" marker="$7" forbid="${8:-}"
  local real_keep
  real_keep="$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$keep_file")"
  if [[ "$launcher" == run-gemini.sh || "$launcher" == run-gemini-review.sh ]] && (( ! can_sandbox_exec )); then
    invoke_launcher "$LANES_DIR" "$launcher" "$run_cwd" "$p_arg" "$lbl"
    (( RC == 2 )) || fail "$desc: sandbox-exec 不可環境での終了コードが想定外（$RC）"
    if grep -qF 'ぶつかっている' "$T/err"; then cat "$T/err" >&2; fail "$desc: ぶつからない名前なのに名前衝突で止まった"; fi
    grep -q '端末サンドボックス' "$T/err" || { cat "$T/err" >&2; fail "$desc: 端末サンドボックスの確認まで進んでいない"; }
    [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc: 指示書が壊れた"
    return 0
  fi
  invoke_launcher "$LANES_DIR" "$launcher" "$run_cwd" "$p_arg" "$lbl" --dry-run
  (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$desc [--dry-run]: EXIT:0 にならない（$RC）"; }
  [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc [--dry-run]: 指示書が残っていない"
  if [[ "$launcher" == run-codex.sh ]]; then
    codex_dry_matches "$T/out" "$real_keep" || { cat "$T/out" >&2; fail "$desc [--dry-run]: 実際の指示書パス（$real_keep）を読んでいない"; }
  else
    grep -qF -- "$marker" "$wt/logs/$lbl.dry-run.prompt.md" || fail "$desc [--dry-run]: 組み立てたプロンプトに本文が無い"
    if [[ -n "$forbid" ]] && grep -qF -- "$forbid" "$wt/logs/$lbl.dry-run.prompt.md"; then
      fail "$desc [--dry-run]: 無関係なファイルの中身を読んだ"
    fi
    rm -f -- "$wt/logs/$lbl.dry-run.prompt.md"
  fi
  rm -f -- "$wt/logs/.lanes-records"
  invoke_launcher "$LANES_DIR" "$launcher" "$run_cwd" "$p_arg" "$lbl"
  if (( ! can_supervise )); then
    if grep -qF 'ぶつかっている' "$T/err"; then cat "$T/err" >&2; fail "$desc [run]: ぶつからない名前で衝突停止した"; fi
    [[ -f "$wt/logs/$lbl.pid" ]] || { cat "$T/out" "$T/err" >&2; fail "$desc [run]: .pid が作られていない"; }
    [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc [run]: 指示書が元のまま残っていない"
    if [[ "$launcher" == run-codex.sh ]]; then
      codex_log_matches "$wt/logs/$lbl.log" "$real_keep" || { cat "$wt/logs/$lbl.log" >&2; fail "$desc [run]: logs/$lbl.log の prompt が実際のパスでない"; }
    else
      grep -qF -- "$marker" "$wt/logs/$lbl.prompt.md" || fail "$desc [run]: logs/$lbl.prompt.md に本文が入っていない"
      if [[ -n "$forbid" ]] && grep -qF -- "$forbid" "$wt/logs/$lbl.prompt.md"; then
        fail "$desc [run]: 無関係なファイルの中身を読んだ"
      fi
    fi
    return 0
  fi
  (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$desc [run]: EXIT:0 で完走しない（$RC）"; }
  [[ "$(cli_exec_calls)" == 1 ]] || { cat "$STUB_LOG" >&2; fail "$desc [run]: 偽 CLI がちょうど 1 回呼ばれていない"; }
  [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc [run]: 実行後に指示書が元のまま残っていない"
  if [[ "$launcher" == run-codex.sh ]]; then
    codex_log_matches "$wt/logs/$lbl.log" "$real_keep" \
      || { cat "$wt/logs/$lbl.log" >&2; fail "$desc [run]: logs/$lbl.log の prompt が実際のパスでない"; }
    [[ -f "$STUB_CODEX_STDIN" ]] && grep -qF -- "$marker" "$STUB_CODEX_STDIN" \
      || fail "$desc [run]: run-codex.sh が実際の指示書の本文を標準入力へ渡していない"
    if [[ -n "$forbid" ]] && grep -qF -- "$forbid" "$STUB_CODEX_STDIN"; then
      fail "$desc [run]: run-codex.sh が無関係なファイルの中身を読んだ"
    fi
  else
    grep -qF -- "$marker" "$wt/logs/$lbl.prompt.md" || fail "$desc [run]: logs/$lbl.prompt.md に本文が入っていない"
    if [[ -n "$forbid" ]] && grep -qF -- "$forbid" "$wt/logs/$lbl.prompt.md"; then
      fail "$desc [run]: 無関係なファイルの中身を読んだ"
    fi
  fi
}

assert_allowed_run() {
  assert_allowed_run_from "$1" "$2" "$T" "$3" "$4" "$5" "$6" "${7:-}"
}

# 衝突で止まったことの共通検証（常に logs_snapshot が完全不変であることを確かめる）:
# <説明> <期待する記録名（logs/ なし）> <label> <守るべき実ファイル（空なら無し）> <期待する中身> <期待する logs_snapshot>
assert_blocked() {
  local desc="$1" expect_rec="$2" lbl="$3" keep_file="$4" keep_body="$5" expect_snap="$6"
  (( RC == 2 )) || { cat "$T/out" "$T/err" >&2; fail "$desc: 終了コードが 2 ではない（got=$RC）"; }
  [[ "$(cli_exec_calls)" == 0 ]] || { cat "$STUB_LOG" >&2; fail "$desc: 子の CLI が呼ばれた"; }
  grep -qF -- "logs/$expect_rec" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーにぶつかった記録名（logs/$expect_rec）が無い"; }
  grep -qF -- "ぶつかっている" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに衝突の理由が無い"; }
  grep -qF -- "logs/$lbl-brief.md" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに別の名前の例（logs/$lbl-brief.md）が無い"; }
  if [[ -n "$keep_file" ]]; then
    [[ -f "$keep_file" && ! -L "$keep_file" ]] || fail "$desc: 指示書の実体が通常のファイルとして残っていない: $keep_file"
    [[ "$(<"$keep_file")" == "$keep_body" ]] || fail "$desc: 指示書の中身が変わった: $keep_file"
  fi
  local -a prevs
  prevs=("$wt/logs/"*.prev-*(DN))
  (( ${#prevs} == 0 )) || fail "$desc: 記録または指示書が回転された: ${prevs[*]}"
  local now_snap
  now_snap="$(logs_snapshot "$wt/logs")"
  [[ "$now_snap" == "$expect_snap" ]] \
    || fail "$desc: logs/ のファイル一覧または中身が変わった（before=$expect_snap / after=$now_snap）"
}

# 指示書が無い・普通のファイルでないときに何も書かず EXIT:2 で止まったことの共通検証:
# <説明> <期待するエラー断片> <期待する logs_snapshot>
assert_bad_prompt() {
  local desc="$1" expect_err="$2" expect_snap="$3"
  (( RC == 2 )) || { cat "$T/out" "$T/err" >&2; fail "$desc: 終了コードが 2 ではない（got=$RC）"; }
  [[ "$(cli_exec_calls)" == 0 ]] || { cat "$STUB_LOG" >&2; fail "$desc: 子の CLI が呼ばれた"; }
  grep -qF -- "$expect_err" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに「$expect_err」が無い"; }
  local now_snap
  now_snap="$(logs_snapshot "$wt/logs")"
  [[ "$now_snap" == "$expect_snap" ]] \
    || fail "$desc: logs/ に何かが作られた・変わった（before=$expect_snap / after=$now_snap）"
}

# ---- 1. 書く記録名との直接衝突（既存記録ありでも初回状態でも .done を含め何も書かない）と run-codex.sh の許可名 ----
idx=0
for launcher in "${PROMPT_FILE_LAUNCHERS[@]}"; do
  for rec_suffix in prompt.md dry-run.prompt.md; do
    # 1a. 既存の記録がある状態: 通常起動も --dry-run も logs/ が完全不変
    for dry_flag in "" "--dry-run"; do
      idx=$(( idx + 1 )); lbl="c${idx}"
      rm -rf -- "$wt/logs"
      seed_existing_records "$lbl" "$lbl.$rec_suffix"
      body="大切な指示書 $launcher $rec_suffix ${dry_flag:-normal}"
      p="$wt/logs/$lbl.$rec_suffix"
      print -r -- "$body" > "$p"
      snap_before="$(logs_snapshot "$wt/logs")"
      invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" ${dry_flag:+"$dry_flag"}
      assert_blocked "$launcher [既存記録あり $rec_suffix ${dry_flag:-normal}]" "$lbl.$rec_suffix" "$lbl" "$p" "$body" "$snap_before"
      assert_status_word "$LANES_DIR" "$lbl" DONE 0 "$launcher [既存記録あり $rec_suffix]"
    done
    # 1b. 初回状態（.pid も .done も無い）: 通常起動も --dry-run も .done を含め 1 ファイルも作らず logs/ は完全不変、status は NONE
    for dry_flag in "" "--dry-run"; do
      idx=$(( idx + 1 )); lbl="cf${idx}"
      rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
      print -r -- "label:other" > "$wt/logs/.lanes-records"
      body="初回指示書 $launcher $rec_suffix ${dry_flag:-normal}"
      p="$wt/logs/$lbl.$rec_suffix"
      print -r -- "$body" > "$p"
      snap_before="$(logs_snapshot "$wt/logs")"
      invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" ${dry_flag:+"$dry_flag"}
      assert_blocked "$launcher [初回 $rec_suffix ${dry_flag:-normal}]" "$lbl.$rec_suffix" "$lbl" "$p" "$body" "$snap_before"
      assert_status_word "$LANES_DIR" "$lbl" NONE 14 "$launcher [初回 $rec_suffix ${dry_flag:-normal}]"
    done
  done
  pass "$launcher: logs/<label>.prompt.md と .dry-run.prompt.md は既存記録あり・初回とも何も書かず EXIT:2（初回は NONE のまま）"
done

# 1c. run-codex.sh: 書く記録（last.md）では既存記録あり・初回とも何も書かず EXIT:2、書かない prompt.md / dry-run.prompt.md はそのまま使える
for dry_flag in "" "--dry-run"; do
  idx=$(( idx + 1 )); lbl="cdx${idx}"
  rm -rf -- "$wt/logs"
  seed_existing_records "$lbl" "$lbl.last.md"
  body="Codex 衝突指示書 ${dry_flag:-normal}"
  p="$wt/logs/$lbl.last.md"
  print -r -- "$body" > "$p"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" run-codex.sh "$T" "$p" "$lbl" ${dry_flag:+"$dry_flag"}
  assert_blocked "run-codex.sh [既存記録あり last.md ${dry_flag:-normal}]" "$lbl.last.md" "$lbl" "$p" "$body" "$snap_before"
done
idx=$(( idx + 1 )); lbl="cdxf${idx}"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
body="Codex 初回衝突指示書"
p="$wt/logs/$lbl.last.md"
print -r -- "$body" > "$p"
snap_before="$(logs_snapshot "$wt/logs")"
invoke_launcher "$LANES_DIR" run-codex.sh "$T" "$p" "$lbl"
assert_blocked "run-codex.sh [初回 last.md normal]" "$lbl.last.md" "$lbl" "$p" "$body" "$snap_before"
assert_status_word "$LANES_DIR" "$lbl" NONE 14 "run-codex.sh [初回 last.md normal]"
for allowed_suffix in prompt.md dry-run.prompt.md; do
  idx=$(( idx + 1 )); lbl="cdxok${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  marker="Codex で使える指示書 $allowed_suffix $lbl"
  p="$wt/logs/$lbl.$allowed_suffix"
  print -r -- "$marker" > "$p"
  assert_allowed_run "run-codex.sh [書かない $allowed_suffix]" run-codex.sh "$p" "$lbl" "$p" "$marker"
done
pass "run-codex.sh: 書く記録（last.md）では何も書かず EXIT:2 になり、書かない prompt.md / dry-run.prompt.md はそのまま使える"

# ---- 2. 7 ランチャ × リンク・循環リンク・./logs/../logs/、および親のリンクを先にたどるパス（リンク経由・直接指定とも）----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"

  # 2a. 別の名前から logs/<label>.<rec> を指す symlink（実在時 & リンク先未作成時）
  idx=$(( idx + 1 )); lbl="ln${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$ext"
  seed_existing_records "$lbl" "$lbl.$rec_suffix"
  body="リンク先の指示書 $launcher"
  print -r -- "$body" > "$wt/logs/$lbl.$rec_suffix"
  ln -s "$wt/logs/$lbl.$rec_suffix" "$ext/alias.md"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/alias.md" "$lbl"
  assert_blocked "$launcher [alias -> logs/$lbl.$rec_suffix]" "$lbl.$rec_suffix" "$lbl" "$wt/logs/$lbl.$rec_suffix" "$body" "$snap_before"
  [[ -L "$ext/alias.md" ]] || fail "$launcher: 渡したリンク自体が消えた"

  idx=$(( idx + 1 )); lbl="lnd${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$ext"
  dangling_rec="$lbl.dry-run.prompt.md"
  [[ "$launcher" == run-codex.sh ]] && dangling_rec="$lbl.last.md"
  ln -s "$wt/logs/$dangling_rec" "$ext/dangling.md"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/dangling.md" "$lbl"
  assert_blocked "$launcher [dangling alias -> $dangling_rec]" "$dangling_rec" "$lbl" "" "" "MISSING"

  # 2b. logs/<label>.<rec> が外の指示書を指す symlink（logs 側を渡す & 外の実体側を渡す）
  idx=$(( idx + 1 )); lbl="out${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$wt/logs" "$ext"
  body="外の指示書 $launcher"
  print -r -- "$body" > "$ext/outside.md"
  ln -s "$ext/outside.md" "$wt/logs/$lbl.$rec_suffix"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/logs/$lbl.$rec_suffix" "$lbl"
  assert_blocked "$launcher [logs/$lbl.$rec_suffix -> outside.md (logs 引数)]" "$lbl.$rec_suffix" "$lbl" "$ext/outside.md" "$body" "$snap_before"
  [[ -L "$wt/logs/$lbl.$rec_suffix" ]] || fail "$launcher: logs 内の symlink が動かされた"

  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/outside.md" "$lbl"
  assert_blocked "$launcher [logs/$lbl.$rec_suffix -> outside.md (外の実体引数)]" "$lbl.$rec_suffix" "$lbl" "$ext/outside.md" "$body" "$snap_before"

  # 2c. 2 ノード循環 symlink（ext/loop.md <-> logs/<label>.<rec>）
  idx=$(( idx + 1 )); lbl="lp${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$wt/logs" "$ext"
  ln -s "$ext/loop.md" "$wt/logs/$lbl.$rec_suffix"
  ln -s "$wt/logs/$lbl.$rec_suffix" "$ext/loop.md"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/loop.md" "$lbl"
  assert_blocked "$launcher [2-node symlink loop]" "$lbl.$rec_suffix" "$lbl" "" "" "$snap_before"
  [[ -L "$wt/logs/$lbl.$rec_suffix" && -L "$ext/loop.md" ]] || fail "$launcher: 循環 symlink が動かされた"

  # 2d. ./logs/../logs/<label>.<rec> の書き方（相対パス・絶対パス）
  idx=$(( idx + 1 )); lbl="rel${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$ext"
  seed_existing_records "$lbl" "$lbl.$rec_suffix"
  body="相対正規化の指示書 $launcher"
  print -r -- "$body" > "$wt/logs/$lbl.$rec_suffix"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$wt" "./logs/../logs/$lbl.$rec_suffix" "$lbl"
  assert_blocked "$launcher [./logs/../logs/ 相対]" "$lbl.$rec_suffix" "$lbl" "$wt/logs/$lbl.$rec_suffix" "$body" "$snap_before"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/./logs/../logs/$lbl.$rec_suffix" "$lbl" --dry-run
  assert_blocked "$launcher [wt/./logs/../logs/ --dry-run]" "$lbl.$rec_suffix" "$lbl" "$wt/logs/$lbl.$rec_suffix" "$body" "$snap_before"

  # 2e. [P3] link -> other/nested のとき、brief.md -> link/../logs/<label>.log と link/../logs/<label>.log 直接指定の両方で
  #     実際の指示書 other/logs/<label>.log を比較・読み込みに使い、無関係な logs/<label>.log とぶつからず別ファイルも読まない
  idx=$(( idx + 1 )); lbl="p3sym${idx}"
  rm -rf -- "$wt/logs" "$wt/other" "$wt/link" "$wt/badlink" "$wt/brief.md"
  mkdir -p "$wt/logs" "$wt/other/nested" "$wt/other/logs"
  ln -s other/nested "$wt/link"
  ln -s "link/../logs/$lbl.log" "$wt/brief.md"
  unrel="無関係な前回のログ $launcher $lbl"
  print -r -- "$unrel" > "$wt/logs/$lbl.log"
  marker="リンク経由の実際の指示書 $launcher $lbl"
  print -r -- "$marker" > "$wt/other/logs/$lbl.log"
  assert_allowed_run_from "$launcher [brief.md -> link/../logs/$lbl.log]" "$launcher" "$wt" "brief.md" "$lbl" "$wt/other/logs/$lbl.log" "$marker" "$unrel"

  idx=$(( idx + 1 )); lbl="p3dir${idx}"
  rm -rf -- "$wt/logs" "$wt/other/logs"
  mkdir -p "$wt/logs" "$wt/other/logs"
  snap_empty="$(logs_snapshot "$wt/logs")"
  # 直接指定で実際の先が未作成のとき、「ぶつかっている」ではなく「指示書が無い」で何も書かず EXIT:2
  invoke_launcher "$LANES_DIR" "$launcher" "$wt" "link/../logs/$lbl.log" "$lbl"
  if grep -qF 'ぶつかっている' "$T/err"; then
    cat "$T/err" >&2
    fail "$launcher [link/../logs/$lbl.log 直接・未作成]: 親のリンクを先にたどらず誤衝突した"
  fi
  assert_bad_prompt "$launcher [link/../logs/$lbl.log 直接・未作成]" "指示書が無い" "$snap_empty"
  # 無関係な logs/<label>.log と実際の other/logs/<label>.log の両方がある状態で直接渡し、other 側だけを読むこと
  unrel2="直接指定時の無関係なログ $launcher $lbl"
  print -r -- "$unrel2" > "$wt/logs/$lbl.log"
  marker2="直接指定の実際の指示書 $launcher $lbl"
  print -r -- "$marker2" > "$wt/other/logs/$lbl.log"
  assert_allowed_run_from "$launcher [link/../logs/$lbl.log 直接指定]" "$launcher" "$wt" "link/../logs/$lbl.log" "$lbl" "$wt/other/logs/$lbl.log" "$marker2" "$unrel2"

  # 途中のリンク自体が壊れている badlink/../logs/<label>-brief.md は、other/logs 側に実在ファイルがあっても読まずに EXIT:2
  ln -s other/missing_nested "$wt/badlink"
  print -r -- "読まれてはいけない別ファイル" > "$wt/other/logs/$lbl-brief.md"
  rm -rf -- "$wt/logs"
  invoke_launcher "$LANES_DIR" "$launcher" "$wt" "badlink/../logs/$lbl-brief.md" "$lbl"
  assert_bad_prompt "$launcher [壊れた中間リンク badlink/../logs/]" "指示書が無い" "MISSING"
  rm -rf -- "$wt/other" "$wt/link" "$wt/badlink" "$wt/brief.md"

  pass "$launcher: リンク・循環・./logs/../logs/ は何も書かず EXIT:2、link/../logs/ は直接指定もリンク経由も実際の指示書を読む"
done

# ---- 3. 引数の書き間違い・設定値の誤りと衝突が同時に起きたとき、失敗記録や回転より先に何も書かず止まる ----
for launcher in "${REVIEW_LAUNCHERS[@]}"; do
  for bad_opt in "--round|not-a-number" "--round|" "--mode|invalid-mode"; do
    opt_name="${bad_opt%%|*}"; opt_val="${bad_opt#*|}"
    idx=$(( idx + 1 )); lbl="badrev${idx}"
    rm -rf -- "$wt/logs"
    seed_existing_records "$lbl" "$lbl.done"
    body="大切な指示書（.done 名） $launcher $opt_name $opt_val"
    p="$wt/logs/$lbl.done"
    print -r -- "$body" > "$p"
    snap_before="$(logs_snapshot "$wt/logs")"
    if [[ -n "$opt_val" ]]; then
      invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" "$opt_name" "$opt_val"
    else
      invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" "$opt_name"
    fi
    assert_blocked "$launcher [logs/$lbl.done + $opt_name $opt_val]" "$lbl.done" "$lbl" "$p" "$body" "$snap_before"
  done
  idx=$(( idx + 1 )); lbl="baddone${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/logs/$lbl.done" "$lbl" --round bogus
  assert_blocked "$launcher [未作成 logs/$lbl.done + --round bogus]" "$lbl.done" "$lbl" "" "" "$snap_before"
done

for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"
  idx=$(( idx + 1 )); lbl="badopt${idx}"
  rm -rf -- "$wt/logs"
  seed_existing_records "$lbl" "$lbl.done"
  body="指示書（.done 名 + 不明オプション） $launcher"
  p="$wt/logs/$lbl.done"
  print -r -- "$body" > "$p"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" --bogus val
  assert_blocked "$launcher [logs/$lbl.done + --bogus]" "$lbl.done" "$lbl" "$p" "$body" "$snap_before"

  idx=$(( idx + 1 )); lbl="badcfg${idx}"
  rm -rf -- "$wt/logs"
  seed_existing_records "$lbl" "$lbl.$rec_suffix"
  body="指示書（設定誤り併用） $launcher"
  p="$wt/logs/$lbl.$rec_suffix"
  print -r -- "$body" > "$p"
  snap_before="$(logs_snapshot "$wt/logs")"
  EXTRA_ENV=(LANES_NOTIFY=true)
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
  EXTRA_ENV=()
  assert_blocked "$launcher [logs/$lbl.$rec_suffix + LANES_NOTIFY=true]" "$lbl.$rec_suffix" "$lbl" "$p" "$body" "$snap_before"
done
pass "7 つのランチャすべてで、引数や設定の誤りより先に衝突検査で止まり、ファイルを 1 つも作らず・動かさない"

# ---- 4. 大文字・小文字だけが違う実在の指示書名の入出力テスト（ファイルシステムの区別の有無に応じた検証）----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"
  idx=$(( idx + 1 )); lbl="cs${idx}"
  upper_name="${lbl:u}.${rec_suffix:u}"
  rm -rf -- "$wt/logs"
  if (( case_insensitive )); then
    seed_existing_records "$lbl" "$lbl.$rec_suffix"
    body="大文字表記の指示書 $launcher"
    p="$wt/logs/$upper_name"
    print -r -- "$body" > "$p"
    snap_before="$(logs_snapshot "$wt/logs")"
    invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
    assert_blocked "$launcher [大文字違い $upper_name (case-insensitive)]" "$lbl.$rec_suffix" "$lbl" "$p" "$body" "$snap_before"
  else
    mkdir -p "$wt/logs"
    marker="大文字表記の別ファイル指示書 $launcher"
    p="$wt/logs/$upper_name"
    print -r -- "$marker" > "$p"
    assert_allowed_run "$launcher [大文字違い $upper_name (case-sensitive)]" "$launcher" "$p" "$lbl" "$p" "$marker"
  fi
done
pass "大文字・小文字だけが違う実在の指示書名で、ファイルシステムの区別（case_insensitive=$case_insensitive）どおりに判定する"

# ---- 5. [P2] 衝突検査の直後・記録を作る前に、指示書が実在する普通のファイルかを確かめる ----
mkdir -p "$T/dir-as-prompt"
mkfifo "$T/fifo-as-prompt"
ln -s "$T/nowhere-target.md" "$T/dangling-plain.md"
for launcher in "${ALL_LAUNCHERS[@]}"; do
  # 5a. レビューの例: まだ無い logs/JOB.PID とまだ無い logs/.LANES-RECORDS（label=job）で、.pid・.lock・.lanes-records 等を作らず偽 CLI も呼ばない
  for missing_upper in "JOB.PID" ".LANES-RECORDS"; do
    rm -rf -- "$wt/logs"
    invoke_launcher "$LANES_DIR" "$launcher" "$wt" "logs/$missing_upper" job
    assert_bad_prompt "$launcher [logs/ 未作成 + logs/$missing_upper]" "指示書が無い" "MISSING"
    assert_status_word "$LANES_DIR" job NONE 14 "$launcher [logs/ 未作成 + logs/$missing_upper]"

    mkdir -p "$wt/logs"
    snap_before="$(logs_snapshot "$wt/logs")"
    invoke_launcher "$LANES_DIR" "$launcher" "$wt" "logs/$missing_upper" job
    assert_bad_prompt "$launcher [空の logs/ + logs/$missing_upper]" "指示書が無い" "$snap_before"
    assert_status_word "$LANES_DIR" job NONE 14 "$launcher [空の logs/ + logs/$missing_upper]"
  done

  # 5b. 存在しない普通のパス（通常・--dry-run・不正オプション併用・既存記録あり）でも何も書かず動かさない
  idx=$(( idx + 1 )); lbl="miss${idx}"
  rm -rf -- "$wt/logs"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$T/no-such-brief.md" "$lbl"
  assert_bad_prompt "$launcher [存在しない指示書 normal]" "指示書が無い" "MISSING"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$T/no-such-brief.md" "$lbl" --dry-run
  assert_bad_prompt "$launcher [存在しない指示書 --dry-run]" "指示書が無い" "MISSING"
  seed_existing_records "$lbl"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$T/no-such-brief.md" "$lbl" --bogus val
  assert_bad_prompt "$launcher [存在しない指示書 + --bogus + 既存記録]" "指示書が無い" "$snap_before"
  assert_status_word "$LANES_DIR" "$lbl" DONE 0 "$launcher [存在しない指示書 + 既存記録 DONE 維持]"

  # 5c. ディレクトリ・FIFO（読み手なしでも待たない）・リンク切れでも、何も書かず EXIT:2
  rm -rf -- "$wt/logs"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$T/dir-as-prompt" "$lbl"
  assert_bad_prompt "$launcher [指示書がディレクトリ]" "普通のファイルではない" "MISSING"
  invoke_launcher_within 20 "$LANES_DIR" "$launcher" "$T" "$T/fifo-as-prompt" "$lbl"
  assert_bad_prompt "$launcher [指示書が FIFO]" "普通のファイルではない" "MISSING"
  [[ -p "$T/fifo-as-prompt" ]] || fail "$launcher: FIFO が壊れた"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$T/dangling-plain.md" "$lbl"
  assert_bad_prompt "$launcher [指示書が壊れたリンク]" "普通のファイルではない" "MISSING"
done
pass "7 つのランチャすべてで、未作成（JOB.PID・.LANES-RECORDS を含む）・ディレクトリ・FIFO・壊れたリンクの指示書は記録を作る前に EXIT:2 で止まる"

# ---- 6. ランチャ固有の記録・label 省略時の衝突・.done 等の保護・前回の .pid / .done の不変・振り分け入口経由 ----
check_extra_record() {
  local launcher="$1" lbl="$2" rec_name="$3"
  rm -rf -- "$wt/logs"
  seed_existing_records "$lbl" "$rec_name"
  local body="固有記録テスト $launcher $rec_name"
  local p="$wt/logs/$rec_name"
  print -r -- "$body" > "$p"
  local snap_before
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
  assert_blocked "$launcher [固有記録 $rec_name]" "$rec_name" "$lbl" "$p" "$body" "$snap_before"
}
check_extra_record run-claude.sh ex1 ex1.json
check_extra_record run-claude.sh ex2 ex2.stderr.log
check_extra_record run-gemini.sh ex3 ex3.verify.log
check_extra_record run-gemini.sh ex4 ex4.try1.json
check_extra_record run-qa.sh ex5 ex5.evidence.md
check_extra_record run-claude-review.sh ex6-r3 .ex6.review-state
check_extra_record run-claude-review.sh ex7-r3 ex7.followups.md
check_extra_record run-codex-review.sh ex8-r2 ex8-r2.completion.json
check_extra_record run-codex-review.sh ex9-r2 ex9-r2.last.md
check_extra_record run-gemini-review.sh ex10-r2 .review-reuse-blocked
check_extra_record run-codex.sh ex11 ex11.last.md
# 初回状態で指示書が .done / .pid / .lock / .lanes-records / .prompt.md のどれであっても、同じく何も書かず・動かさず NONE のまま EXIT:2
for special in "sp1|sp1.done" "sp2|sp2.pid" "sp3|sp3.lock" "sp4|.lanes-records" "sp5|sp5.prompt.md"; do
  lbl="${special%%|*}"; rec="${special#*|}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  body="記録そのもの $rec"
  p="$wt/logs/$rec"
  print -r -- "$body" > "$p"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$p" "$lbl"
  assert_blocked "run-claude.sh [初回衝突 $rec]" "$rec" "$lbl" "$p" "$body" "$snap_before"
  if [[ "$rec" != "$lbl.done" && "$rec" != "$lbl.pid" ]]; then
    assert_status_word "$LANES_DIR" "$lbl" NONE 14 "run-claude.sh [初回衝突 $rec -> NONE]"
  fi
done
# label 省略で logs/auto.log を渡すと label=auto になり logs/auto.log 自身とぶつかる → 動かさず EXIT:2
rm -rf -- "$wt/logs"
seed_existing_records auto auto.log
body="label 省略の衝突"
print -r -- "$body" > "$wt/logs/auto.log"
snap_before="$(logs_snapshot "$wt/logs")"
invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$wt/logs/auto.log" ""
assert_blocked "run-claude.sh [label 省略 logs/auto.log]" "auto.log" "auto" "$wt/logs/auto.log" "$body" "$snap_before"
# 前回の完了済み .pid / .done（EXIT:0）があるとき: --dry-run でも通常起動でも前回の .pid・.done を一切変えず DONE のまま保つ
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
pid_body=$'pid=999999\nlstart=\nlane=claude'
done_body=$'EXIT:0\nVERDICT: CLEAN\nfinished=2000-01-01 00:00:00 JST\nelapsed_min=1'
print -r -- "$pid_body" > "$wt/logs/prev1.pid"
print -r -- "$done_body" > "$wt/logs/prev1.done"
print -r -- "衝突する指示書" > "$wt/logs/prev1.prompt.md"
snap_before="$(logs_snapshot "$wt/logs")"
invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$wt/logs/prev1.prompt.md" prev1 --dry-run
assert_blocked "run-claude.sh [前回 .done あり + --dry-run]" "prev1.prompt.md" prev1 "$wt/logs/prev1.prompt.md" "衝突する指示書" "$snap_before"
invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$wt/logs/prev1.prompt.md" prev1
assert_blocked "run-claude.sh [前回 .done あり + 通常起動]" "prev1.prompt.md" prev1 "$wt/logs/prev1.prompt.md" "衝突する指示書" "$snap_before"
[[ "$(<"$wt/logs/prev1.pid")" == "$pid_body" ]] || fail "通常起動で前回の .pid が変わった"
[[ "$(<"$wt/logs/prev1.done")" == "$done_body" ]] || fail "通常起動で前回の .done が変わった"
assert_status_word "$LANES_DIR" prev1 DONE 0 "run-claude.sh [前回 .done あり]"
# 振り分けの入口（run-impl.sh・run-review.sh）経由でも、振り分け先のランチャで何も書かず EXIT:2 になる
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
print -r -- "入口経由 impl" > "$wt/logs/ent1.prompt.md"
snap_before="$(logs_snapshot "$wt/logs")"
: > "$STUB_LOG"; RC=0
zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$wt/logs/ent1.prompt.md" ent1 > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-impl.sh 経由" "ent1.prompt.md" ent1 "$wt/logs/ent1.prompt.md" "入口経由 impl" "$snap_before"
assert_status_word "$LANES_DIR" ent1 NONE 14 "run-impl.sh 経由 [初回 NONE]"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
print -r -- "入口経由 review" > "$wt/logs/ent2.prompt.md"
snap_before="$(logs_snapshot "$wt/logs")"
: > "$STUB_LOG"; RC=0
zsh -f "$LANES_DIR/run-review.sh" "$wt" "$wt/logs/ent2.prompt.md" ent2 --base "$base_sha" > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-review.sh 経由" "ent2.prompt.md" ent2 "$wt/logs/ent2.prompt.md" "入口経由 review" "$snap_before"
assert_status_word "$LANES_DIR" ent2 NONE 14 "run-review.sh 経由 [初回 NONE]"
# 別名のリンク（brief.md → logs/job.log）を label 省略で渡したとき、7 ランチャと 2 つの入口すべてで label=job になり衝突で止まる
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rm -rf -- "$wt/logs" "$wt/brief.md"
  seed_existing_records job job.log
  body="別名リンク label 省略 $launcher"
  print -r -- "$body" > "$wt/logs/job.log"
  ln -s logs/job.log "$wt/brief.md"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$wt" "brief.md" ""
  assert_blocked "$launcher [brief.md -> logs/job.log label 省略]" "job.log" job "$wt/logs/job.log" "$body" "$snap_before"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/brief.md" "" --dry-run
  assert_blocked "$launcher [wt/brief.md -> logs/job.log label 省略 --dry-run]" "job.log" job "$wt/logs/job.log" "$body" "$snap_before"
done
rm -rf -- "$wt/logs" "$wt/brief.md"; mkdir -p "$wt/logs"
body="入口 impl 別名リンク label 省略"
print -r -- "$body" > "$wt/logs/job.log"
ln -s logs/job.log "$wt/brief.md"
snap_before="$(logs_snapshot "$wt/logs")"
: > "$STUB_LOG"; RC=0
( cd "$wt" && zsh -f "$LANES_DIR/run-impl.sh" "$wt" "brief.md" ) > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-impl.sh [brief.md -> logs/job.log label 省略]" "job.log" job "$wt/logs/job.log" "$body" "$snap_before"
assert_status_word "$LANES_DIR" job NONE 14 "run-impl.sh [brief.md -> logs/job.log job=NONE]"
assert_status_word "$LANES_DIR" brief NONE 14 "run-impl.sh [brief.md -> logs/job.log brief=NONE]"
: > "$STUB_LOG"; RC=0
( cd "$wt" && zsh -f "$LANES_DIR/run-review.sh" "$wt" "brief.md" --base "$base_sha" ) > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-review.sh [brief.md -> logs/job.log label 省略]" "job.log" job "$wt/logs/job.log" "$body" "$snap_before"
assert_status_word "$LANES_DIR" job NONE 14 "run-review.sh [brief.md -> logs/job.log job=NONE]"
assert_status_word "$LANES_DIR" brief NONE 14 "run-review.sh [brief.md -> logs/job.log brief=NONE]"
# ぶつからない別名リンク（brief.md → other/job.md）を label 省略で run-impl.sh に渡し、入口自身の --engine 誤りで止めたとき、
# 失敗の記録がリンク先の job（job.done）だけに残り、brief の名前には何も残らない
rm -rf -- "$wt/logs" "$wt/brief.md" "$wt/other"
mkdir -p "$wt/logs" "$wt/other"
print -r -- "別名リンク経由の実装指示" > "$wt/other/job.md"
ln -s other/job.md "$wt/brief.md"
: > "$STUB_LOG"; RC=0
( cd "$wt" && zsh -f "$LANES_DIR/run-impl.sh" "$wt" "brief.md" --engine bogus ) > "$T/out" 2> "$T/err" || RC=$?
(( RC == 2 )) || { cat "$T/out" "$T/err" >&2; fail "run-impl.sh [brief.md -> other/job.md --engine bogus]: EXIT:2 にならない（$RC）"; }
[[ "$(cli_exec_calls)" == 0 ]] || { cat "$STUB_LOG" >&2; fail "run-impl.sh [--engine bogus]: 子の CLI が呼ばれた"; }
grep -qF -- "--engine は claude か gemini" "$T/err" \
  || { cat "$T/err" >&2; fail "run-impl.sh [--engine bogus]: 入口自身の --engine エラーが出ていない"; }
[[ -f "$wt/logs/job.done" ]] && grep -qxF -- "EXIT:2" "$wt/logs/job.done" \
  || { ls -la "$wt/logs" >&2; fail "run-impl.sh [brief.md -> other/job.md]: logs/job.done に EXIT:2 が記録されていない"; }
grep -qxF -- "label:job" "$wt/logs/.lanes-records" && ! grep -qF -- "brief" "$wt/logs/.lanes-records" \
  || { cat "$wt/logs/.lanes-records" >&2 2>/dev/null || true; fail "run-impl.sh [brief.md -> other/job.md]: .lanes-records の記録先が job だけになっていない"; }
impl_brief_recs=("$wt/logs/brief"*(DN))
(( ${#impl_brief_recs} == 0 )) \
  || fail "run-impl.sh [brief.md -> other/job.md]: brief 名の記録が作られた: ${impl_brief_recs[*]}"
assert_status_word "$LANES_DIR" job FAILED 13 "run-impl.sh [brief.md -> other/job.md job=FAILED]"
assert_status_word "$LANES_DIR" brief NONE 14 "run-impl.sh [brief.md -> other/job.md brief=NONE]"
# ぶつからない別名リンク（brief.md → other/revlink-r2.md）を label 省略で run-review.sh に渡したとき、入口とランチャで系列・label が一致する
rm -rf -- "$wt/logs" "$wt/brief.md" "$wt/other"
mkdir -p "$wt/logs" "$wt/other"
print -r -- "## Claude レビュー証跡（revlink-r1）" > "$wt/logs/revlink-r1.evidence.md"
print -r -- "別名リンク経由のレビュー指示" > "$wt/other/revlink-r2.md"
ln -s other/revlink-r2.md "$wt/brief.md"
RC=0
( cd "$wt" && LANES_TOOLS="claude codex" zsh -f "$LANES_DIR/run-review.sh" "$wt" "brief.md" --base "$base_sha" --dry-run ) > "$T/out" 2> "$T/err" || RC=$?
(( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "run-review.sh [brief.md -> other/revlink-r2.md --dry-run]: EXIT:0 にならない（$RC）"; }
grep -qF -- "レビュー役: claude（同じ系列（revlink）の前回のレビュー役を続ける）→ run-claude-review.sh" "$T/err" \
  || { cat "$T/err" >&2; fail "run-review.sh: リンク先の系列 revlink から前回の役 claude を選んでいない"; }
[[ -f "$wt/logs/revlink-r2.dry-run.prompt.md" && ! -e "$wt/logs/brief.dry-run.prompt.md" ]] \
  || fail "run-review.sh: 振り分け先ランチャの label が revlink-r2 で揃っていない"
grep -qF -- "別名リンク経由のレビュー指示" "$wt/logs/revlink-r2.dry-run.prompt.md" \
  || fail "run-review.sh: revlink-r2.dry-run.prompt.md に指示書本文が入っていない"
rm -rf -- "$wt/logs" "$wt/brief.md" "$wt/other"
pass "各ランチャ固有の記録・label 省略（別名リンクを含む）・記録自身の保護・前回の DONE 維持・振り分け入口経由が仕様どおり"

# ---- 7. ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）および空白・\ を含む一時フォルダなら今までどおり起動する ----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  for naming in brief notes; do
    idx=$(( idx + 1 )); lbl="ok${idx}"
    rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
    if [[ "$naming" == brief ]]; then p="$wt/logs/$lbl-brief.md"; else p="$wt/logs/$lbl.notes.md"; fi
    marker="正常起動の指示書 $launcher $naming $lbl"
    print -r -- "$marker" > "$p"
    assert_allowed_run "$launcher [$naming]" "$launcher" "$p" "$lbl" "$p" "$marker"
  done
  pass "$launcher: ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）では今までどおり動く"
done

# 7b. 空白と \（\t や \\）を含むリポジトリ名・一時フォルダの下でも、run-codex.sh の表示照合・本文渡しと .lane / .pid / 再取得パスが一致する
SP_ROOT="$T"'/lanes test\tdir\\sub'
SP_BASE="$SP_ROOT"'/repo\tbase'; SP_WT="$SP_ROOT"'/wt\tdir'; SP_EXT="$SP_ROOT"'/ext\tdir'
mkdir -p "$SP_EXT"
git init -q -b main "$SP_BASE"; lanes_test_assert_repo "$SP_BASE"
print -rl -- 'logs/' 'brief.md' > "$SP_BASE/.gitignore"
print -r -- '初期内容' > "$SP_BASE/a.txt"
git -C "$SP_BASE" add -A
git -C "$SP_BASE" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 空白・\ パス初期化'
git -C "$SP_BASE" worktree add -q -b feat/space-backslash "$SP_WT"
git -C "$SP_WT" config user.name "Test User"; git -C "$SP_WT" config user.email you@example.com; git -C "$SP_WT" config commit.gpgSign false
saved_wt="$wt"; saved_scratch_root="$LANES_SCRATCH_ROOT"; saved_tmpdir="$TMPDIR"; saved_scratch="$LANES_SCRATCH"; saved_state="$XDG_STATE_HOME"
restore_sp_env() {
  wt="$saved_wt"
  export LANES_SCRATCH_ROOT="$saved_scratch_root" TMPDIR="$saved_tmpdir" LANES_SCRATCH="$saved_scratch" XDG_STATE_HOME="$saved_state"
}
wt="$SP_WT"
export LANES_SCRATCH_ROOT="$SP_ROOT/scratch" TMPDIR="$SP_ROOT/" LANES_SCRATCH="$SP_ROOT" XDG_STATE_HOME="$SP_ROOT/state"
real_sp_wt="$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$SP_WT")"
real_sp_repo="$(python3 -I -c 'import os, sys; print(os.path.basename(os.path.realpath(sys.argv[1])))' "$SP_BASE")"

# 作成直後の .lane・.pid に書かれたパスと、同じ label でもう一度求めた一時領域が期待パスと一致するかの検証（0=一致 / 1=不一致）
check_scratch_records() {
  local d_lanes="$1" cur_wt="$2" lbl="$3" want_scratch="$4" want_wt="$5"
  [[ -d "$want_scratch" && ! -L "$want_scratch" && -f "$want_scratch/.lane" && ! -L "$want_scratch/.lane" ]] || return 1
  [[ -f "$cur_wt/logs/$lbl.pid" && ! -L "$cur_wt/logs/$lbl.pid" ]] || return 1
  python3 -I - "$want_scratch/.lane" "$cur_wt/logs/$lbl.pid" "$want_scratch" "$want_wt" "$lbl" <<'PY' || return 1
import sys
lane_path, pid_path, want_scratch, want_wt, want_lbl = sys.argv[1:6]
def kv(path):
    out = {}
    for line in open(path, encoding="utf-8").read().splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            out.setdefault(k, v)
    return out
ln, pd = kv(lane_path), kv(pid_path)
ok = (
    ln.get("worktree") == want_wt
    and ln.get("label") == want_lbl
    and pd.get("worktree") == want_wt
    and pd.get("scratch") == want_scratch
)
sys.exit(0 if ok else 1)
PY
  local state_vals
  state_vals="$(zsh -f -c '
    set -euo pipefail
    LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
    ln_raw="$(lanes_state_read "$2")"
    pd_raw="$(lanes_state_read "$3")"
    print -r -- "$(lanes_state_value "$ln_raw" worktree)"
    print -r -- "$(lanes_state_value "$pd_raw" worktree)"
    print -r -- "$(lanes_state_value "$pd_raw" scratch)"
    lanes_scratch_path "$4" "$5"
  ' _ "$d_lanes" "$want_scratch/.lane" "$cur_wt/logs/$lbl.pid" "$cur_wt" "$lbl")" || return 1
  [[ "$state_vals" == "$want_wt"$'\n'"$want_wt"$'\n'"$want_scratch"$'\n'"$want_scratch" ]] || return 1
  [[ ! -e "$want_scratch-2" && ! -L "$want_scratch-2" ]] || return 1
  return 0
}
assert_scratch_records() {
  local desc="$1" lbl="$2" want_scratch
  want_scratch="$LANES_SCRATCH_ROOT/$real_sp_repo/$lbl"
  if ! check_scratch_records "$LANES_DIR" "$wt" "$lbl" "$want_scratch" "$real_sp_wt"; then
    cat "$want_scratch/.lane" "$wt/logs/$lbl.pid" >&2 2>/dev/null || true
    restore_sp_env
    fail "$desc: .lane・.pid の記録パスまたは同一 label の再取得パスが期待値（$want_scratch / $real_sp_wt）と一致しない"
  fi
}

mkdir -p "$wt/logs"
sp_marker="空白とバックスラッシュの一時パス指示書"
sp_keep="$SP_EXT"'/real brief\t1.md'
print -r -- "$sp_marker" > "$sp_keep"
ln -s "$sp_keep" "$wt/brief.md"
assert_allowed_run_from "run-codex.sh [空白・\\ 一時フォルダ直接]" run-codex.sh "$wt" "$sp_keep" spcdx1 "$sp_keep" "$sp_marker"
assert_scratch_records "run-codex.sh [空白・\\ 一時フォルダ直接]" spcdx1
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
assert_allowed_run_from "run-codex.sh [空白・\\ 一時フォルダリンク]" run-codex.sh "$wt" "brief.md" spcdx2 "$sp_keep" "$sp_marker"
assert_scratch_records "run-codex.sh [空白・\\ 一時フォルダリンク]" spcdx2
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
assert_allowed_run_from "run-claude.sh [空白・\\ 一時フォルダ]" run-claude.sh "$wt" "$sp_keep" spcld1 "$sp_keep" "$sp_marker"
assert_scratch_records "run-claude.sh [空白・\\ 一時フォルダ]" spcld1
restore_sp_env
pass "空白・\\（\\t・\\\\）を含むリポジトリ名・一時フォルダでも表示照合・本文渡し・.lane / .pid / 再取得パスが一致する"

# ---- 8. 守りを 1 つずつ外すと想定した壊れ方で赤になることを確かめる（関数本文の書式に依存しない差し替え）----
REAL_PY="$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.executable))')"
cat > "$T/pyshim" <<EOF
#!/bin/sh
if [ "\${1:-}" = "-I" ] && [ "\${2:-}" = "-" ] && [ -n "\${PROMPT_SHIM_MODE:-}" ]; then
  mode="\$PROMPT_SHIM_MODE"
  unset PROMPT_SHIM_MODE
  shift 2
  if [ "\$mode" = "crash" ]; then
    exit 1
  fi
  exec "$REAL_PY" -I -c 'import hashlib, os, sys
mode = sys.argv.pop(1)
code = sys.stdin.read()
if mode == "noino":
    _stat, _lstat = os.stat, os.lstat
    _in_rp = False
    def _wrap(fn):
        def _f(p, *a, **kw):
            global _in_rp
            if _in_rp or isinstance(p, int) or kw:
                return fn(p, *a, **kw)
            st = fn(p, *a, **kw)
            _in_rp = True
            try:
                rp = os.path.realpath(p)
            finally:
                _in_rp = False
            ino = int.from_bytes(hashlib.blake2b(os.fsencode(rp), digest_size=7).digest(), "big")
            return os.stat_result((st.st_mode, ino, st.st_dev, st.st_nlink, st.st_uid, st.st_gid, st.st_size, st.st_atime, st.st_mtime, st.st_ctime))
        return _f
    os.stat, os.lstat = _wrap(_stat), _wrap(_lstat)
elif mode == "abspath":
    os.path.realpath = os.path.abspath
sys.argv = ["-"] + sys.argv[1:]
exec(compile(code, "<stdin>", "exec"), {"__name__": "__main__"})
' "\$mode" "\$@"
fi
exec "$REAL_PY" "\$@"
EOF
chmod +x "$T/pyshim"

# 8a. lanes_require_prompt_name を無害化した写し、および衝突時に .done を書いてしまう写しでは想定した形で保護条件が崩れる
U1="$T/unguarded-name"
cp -R "$LANES_DIR" "$U1"
print -r -- $'\nlanes_require_prompt_name() { typeset -g REPLY="${3:A}"; return 0; }' >> "$U1/_common.sh"
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"
  idx=$(( idx + 1 )); lbl="ug${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  target_rec="$lbl.$rec_suffix"
  body="守りを外した検証 $launcher"
  p="$wt/logs/$target_rec"
  print -r -- "$body" > "$p"
  invoke_launcher "$U1" "$launcher" "$T" "$p" "$lbl" --dry-run
  if [[ "$launcher" == run-gemini.sh || "$launcher" == run-gemini-review.sh ]] && (( ! can_sandbox_exec )); then
    (( RC == 2 )) && grep -q '端末サンドボックス' "$T/err" \
      || { cat "$T/out" "$T/err" >&2; fail "$launcher: 守りを外した写しの --dry-run が端末サンドボックス確認まで進んでいない（RC=$RC）"; }
  else
    (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$launcher: 守りを外した写しの --dry-run が別の理由で落ちた（RC=$RC）"; }
  fi
done
U1_DONE="$T/unguarded-done"
cp -R "$LANES_DIR" "$U1_DONE"
print -r -- $'\nlanes_require_prompt_name() { print -r -- "EXIT:2" > "$1/$2.done"; print -ru2 -- "ERROR: logs/$2.prompt.md とぶつかっている（logs/$2-brief.md）"; exit 2; }' >> "$U1_DONE/_common.sh"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
print -r -- "初回衝突で .done を書く退行" > "$wt/logs/ugdone.prompt.md"
snap_before="$(logs_snapshot "$wt/logs")"
invoke_launcher "$U1_DONE" run-claude.sh "$T" "$wt/logs/ugdone.prompt.md" ugdone
[[ -f "$wt/logs/ugdone.done" ]] || fail "U1_DONE が .done を書いていない"
if ( assert_blocked "退行確認" "ugdone.prompt.md" ugdone "$wt/logs/ugdone.prompt.md" "初回衝突で .done を書く退行" "$snap_before" ) 2>/dev/null; then
  fail "衝突時に .done を書く写しなのに assert_blocked が見逃した"
fi

# 8b. 指示書が実在する普通のファイルかの確かめ（lanes_require_prompt_regular_ok）を外した写しでは、未作成の指示書で .pid 等の記録が作られる
U2="$T/unguarded-regular"
cp -R "$LANES_DIR" "$U2"
print -r -- $'\nlanes_require_prompt_regular_ok() { return 0; }' >> "$U2/_common.sh"
for launcher in run-claude.sh run-codex.sh; do
  rm -rf -- "$wt/logs"
  if (( case_insensitive )); then
    invoke_launcher "$U2" "$launcher" "$wt" "logs/JOB.PID" job
  else
    invoke_launcher "$U2" "$launcher" "$wt" "$T/no-such-ung2.md" job
  fi
  if [[ ! -f "$wt/logs/job.pid" && ! -f "$wt/logs/job.done" ]]; then
    cat "$T/out" "$T/err" >&2
    fail "$launcher: 通常ファイル確認を外した写しで想定どおり記録（job.pid / job.done）が作られていない（RC=$RC）"
  fi
done

# 8c. 親のリンクを先にたどらず文字だけで .. を消す解決へ戻すと、比較（対象の記録名を含む誤衝突）も読み込み（正常終了して別ファイル誤読）も崩れる
rm -rf -- "$wt/logs" "$wt/other" "$wt/link"
mkdir -p "$wt/logs" "$wt/other/nested" "$wt/other/logs"
ln -s other/nested "$wt/link"
print -r -- "実際の指示書（8c）" > "$wt/other/logs/ugp3.log"
EXTRA_ENV=(LANES_PY_FIXED="$T/pyshim" PROMPT_SHIM_MODE=abspath)
invoke_launcher "$LANES_DIR" run-claude.sh "$wt" "link/../logs/ugp3.log" ugp3 --dry-run
EXTRA_ENV=()
if ! { (( RC == 2 )) && grep -qF -- 'logs/ugp3.log' "$T/err" && grep -qF -- 'ぶつかっている' "$T/err"; }; then
  rm -rf -- "$wt/other" "$wt/link"
  cat "$T/out" "$T/err" >&2
  fail "run-claude.sh: realpath を abspath に差し替えたときに想定した logs/ugp3.log の衝突エラーになっていない（RC=$RC）"
fi
U3_READ="$T/unguarded-readpath"
cp -R "$LANES_DIR" "$U3_READ"
print -r -- $'\n_orig_rpn="$(functions lanes_require_prompt_name)"; eval "${_orig_rpn/lanes_require_prompt_name/_orig_require_prompt_name}"\nlanes_require_prompt_name() { _orig_require_prompt_name "$@"; typeset -g REPLY="${3:A}"; }' >> "$U3_READ/_common.sh"
print -r -- "無関係な別ファイル（8c）" > "$wt/logs/ugp3-brief.md"
print -r -- "実際の指示書本文（8c）" > "$wt/other/logs/ugp3-brief.md"
invoke_launcher "$U3_READ" run-claude.sh "$wt" "link/../logs/ugp3-brief.md" ugp3r --dry-run
if ! { (( RC == 0 )) && [[ -f "$wt/logs/ugp3r.dry-run.prompt.md" ]] \
       && grep -qF -- '無関係な別ファイル（8c）' "$wt/logs/ugp3r.dry-run.prompt.md" \
       && ! grep -qF -- '実際の指示書本文（8c）' "$wt/logs/ugp3r.dry-run.prompt.md"; }; then
  rm -rf -- "$wt/other" "$wt/link"
  cat "$T/out" "$T/err" >&2
  fail "run-claude.sh: 読むパスだけを \${prompt:A} に戻した写しが正常終了して別ファイルの本文を読む壊れ方になっていない（RC=$RC）"
fi
# 差し替えプログラムが終了コード 1 で異常終了するだけのときは、上の「想定した壊れ方」の条件を満たさず区別できることも確かめる
EXTRA_ENV=(LANES_PY_FIXED="$T/pyshim" PROMPT_SHIM_MODE=crash)
invoke_launcher "$LANES_DIR" run-claude.sh "$wt" "link/../logs/ugp3.log" ugp3 --dry-run
EXTRA_ENV=()
rm -rf -- "$wt/other" "$wt/link"
if { (( RC == 2 )) && grep -qF -- 'logs/ugp3.log' "$T/err" && grep -qF -- 'ぶつかっている' "$T/err"; } || (( RC == 0 )); then
  fail "差し替えプログラムの異常終了（crash）が想定した壊れ方の条件を通過してしまった（RC=$RC）"
fi

# 8d. 大文字・小文字を区別しない環境では、識別番号（st_ino）をパス文字列ごとに分ける差し替えで大文字違いの名前が検査を通過する
if (( case_insensitive )); then
  for launcher in run-claude.sh run-codex.sh; do
    rec_suffix="$(primary_suffix_for "$launcher")"
    idx=$(( idx + 1 )); lbl="ugnoi${idx}"
    rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
    upper_p="$wt/logs/${lbl:u}.${rec_suffix:u}"
    print -r -- "inode 比較除去の検証" > "$upper_p"
    real_upper="$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$upper_p")"
    EXTRA_ENV=(LANES_PY_FIXED="$T/pyshim" PROMPT_SHIM_MODE=noino)
    invoke_launcher "$LANES_DIR" "$launcher" "$T" "$upper_p" "$lbl" --dry-run
    EXTRA_ENV=()
    if [[ "$launcher" == run-codex.sh ]]; then
      if ! { (( RC == 0 )) && codex_dry_matches "$T/out" "$real_upper"; }; then
        cat "$T/out" "$T/err" >&2
        fail "$launcher: 識別番号の一致を無効化したときに大文字違いの名前が検査を通過していない（RC=$RC）"
      fi
    else
      if ! { (( RC == 0 )) && [[ -f "$wt/logs/$lbl.dry-run.prompt.md" ]] \
             && grep -qF -- 'inode 比較除去の検証' "$wt/logs/$lbl.dry-run.prompt.md"; }; then
        cat "$T/out" "$T/err" >&2
        fail "$launcher: 識別番号の一致を無効化したときに大文字違いの名前が検査を通過していない（RC=$RC）"
      fi
    fi
  done
fi

# 8e. 省略時の label をリンク先ではなく渡された名前（${1:t:r}）で決める写しでは、brief.md → logs/uglbl.log を label なしで渡すと検査を通過して過去ログを読む
U_LBL="$T/unguarded-default-label"
cp -R "$LANES_DIR" "$U_LBL"
print -r -- $'\nlanes_default_label() { typeset -g REPLY="${1:t:r}"; }' >> "$U_LBL/_common.sh"
rm -rf -- "$wt/logs" "$wt/brief.md"; mkdir -p "$wt/logs"
print -r -- "過去ログ誤読確認（8e）" > "$wt/logs/uglbl.log"
ln -s logs/uglbl.log "$wt/brief.md"
invoke_launcher "$U_LBL" run-claude.sh "$wt" "brief.md" "" --dry-run
rm -rf -- "$wt/brief.md"
if ! { (( RC == 0 )) && [[ -f "$wt/logs/brief.dry-run.prompt.md" ]] \
       && grep -qF -- '過去ログ誤読確認（8e）' "$wt/logs/brief.dry-run.prompt.md"; }; then
  cat "$T/out" "$T/err" >&2
  fail "lanes_default_label を渡された名前に戻した写しで想定どおり brief として通過・誤読していない（RC=$RC）"
fi
# 入口（run-impl.sh）だけが渡された名前（${1:t:r}）を選ぶ退行写しでは、brief.md → other/job.md + --engine bogus で brief.done に書かれ job.done が作られない
U_IMPL_LBL="$T/unguarded-impl-label"
cp -R "$LANES_DIR" "$U_IMPL_LBL"
print -r -- $'\nif [[ "${ZSH_SCRIPT:t}" == run-impl.sh ]]; then lanes_default_label() { typeset -g REPLY="${1:t:r}"; }; fi' >> "$U_IMPL_LBL/_common.sh"
rm -rf -- "$wt/logs" "$wt/brief.md" "$wt/other"
mkdir -p "$wt/logs" "$wt/other"
print -r -- "入口単独退行確認（8e）" > "$wt/other/job.md"
ln -s other/job.md "$wt/brief.md"
RC=0
( cd "$wt" && zsh -f "$U_IMPL_LBL/run-impl.sh" "$wt" "brief.md" --engine bogus ) > "$T/out" 2> "$T/err" || RC=$?
rm -rf -- "$wt/brief.md" "$wt/other"
if ! { (( RC == 2 )) && [[ -f "$wt/logs/brief.done" && ! -e "$wt/logs/job.done" ]]; }; then
  cat "$T/out" "$T/err" >&2
  fail "run-impl.sh だけが渡された名前を選ぶ写しで想定どおり brief.done のみが作られる壊れ方になっていない（RC=$RC）"
fi

# 8f. 空白・\（\t・\\）を含むパスで、実ランチャは正しい表示を出し、直す前（print --）の崩れた表示例は崩れた行として区別され、
#     空の出力や [dry-run]・prompt: 行の無いログではどちらも通らない（出力命令の書き方に非依存）
saved_wt="$wt"; saved_scratch_root="$LANES_SCRATCH_ROOT"; saved_tmpdir="$TMPDIR"; saved_scratch="$LANES_SCRATCH"; saved_state="$XDG_STATE_HOME"
wt="$SP_WT"
export LANES_SCRATCH_ROOT="$SP_ROOT/scratch" TMPDIR="$SP_ROOT/" LANES_SCRATCH="$SP_ROOT" XDG_STATE_HOME="$SP_ROOT/state"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
real_sp="$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$sp_keep")"
invoke_launcher "$LANES_DIR" run-codex.sh "$wt" "$sp_keep" ugcdx --dry-run
if ! { (( RC == 0 )) && codex_dry_matches "$T/out" "$real_sp" && ! codex_dry_garbled "$T/out" "$real_sp"; }; then
  cat "$T/out" "$T/err" >&2
  restore_sp_env
  fail "run-codex.sh [--dry-run]: 実ランチャの空白・\\ パス表示が期待どおりでない（RC=$RC）"
fi
invoke_launcher "$LANES_DIR" run-codex.sh "$wt" "$sp_keep" ugcdx
if (( can_supervise )) && (( RC != 0 )); then
  cat "$SP_WT/logs/ugcdx.log" "$T/out" "$T/err" >&2 2>/dev/null || true
  restore_sp_env
  fail "run-codex.sh [run]: 実ランチャが EXIT:0 で完走しない（RC=$RC）"
fi
if ! { [[ -f "$SP_WT/logs/ugcdx.pid" && -f "$SP_WT/logs/ugcdx.log" ]] \
       && codex_log_matches "$SP_WT/logs/ugcdx.log" "$real_sp" \
       && ! codex_log_garbled "$SP_WT/logs/ugcdx.log" "$real_sp"; }; then
  cat "$SP_WT/logs/ugcdx.log" "$T/out" "$T/err" >&2 2>/dev/null || true
  restore_sp_env
  fail "run-codex.sh [run]: 実ランチャの logs/ugcdx.log の prompt 表示が期待どおりでない（RC=$RC）"
fi
sample_wt='/lanes-sample/lanes test\tdir\\sub/wt\tdir'
sample_sp='/lanes-sample/lanes test\tdir\\sub/ext\tdir/real brief\t1.md'
builtin print -- "[dry-run] cd ${(q)sample_wt} && /lanes-sample/bin/codex exec - < ${(q)sample_sp} > ${(q)sample_wt}/logs/ugcdx.log 2>&1" > "$T/ugcdx-pre.out"
{
  print -r -- "# run-codex: ugcdx"
  builtin print -- "prompt: $sample_sp"
  print -r -- "----"
} > "$T/ugcdx-pre.log"
if ! { ! codex_dry_matches "$T/ugcdx-pre.out" "$sample_sp" && codex_dry_garbled "$T/ugcdx-pre.out" "$sample_sp"; }; then
  cat "$T/ugcdx-pre.out" >&2
  restore_sp_env
  fail "直す前の --dry-run 表示例（空白の引用崩れ）が想定どおり崩れた行として判定されていない"
fi
if ! { ! codex_log_matches "$T/ugcdx-pre.log" "$sample_sp" && codex_log_garbled "$T/ugcdx-pre.log" "$sample_sp"; }; then
  cat "$T/ugcdx-pre.log" >&2
  restore_sp_env
  fail "直す前の prompt: 行表示例（\\t・\\\\ 崩れ）が想定どおり崩れた行として判定されていない"
fi
: > "$T/ugcdx-empty"
print -r -- "別の出力行のみ" > "$T/ugcdx-nodry.out"
print -r -- $'# run-codex: ugcdx\nworktree: '"$SP_WT"$'\n----' > "$T/ugcdx-noprompt.log"
for bad_dry_sample in "$T/ugcdx-empty" "$T/ugcdx-nodry.out"; do
  if codex_dry_matches "$bad_dry_sample" "$real_sp" || codex_dry_garbled "$bad_dry_sample" "$real_sp"; then
    restore_sp_env
    fail "空または [dry-run] 行の無い出力（$bad_dry_sample）が表示検査を通過してしまった"
  fi
done
for bad_log_sample in "$T/ugcdx-empty" "$T/ugcdx-noprompt.log"; do
  if codex_log_matches "$bad_log_sample" "$real_sp" || codex_log_garbled "$bad_log_sample" "$real_sp"; then
    restore_sp_env
    fail "空または prompt: 行の無いログ（$bad_log_sample）が表示検査を通過してしまった"
  fi
done

# 8g. リポジトリ名の \t 展開・.lane の worktree= タブ化・.pid の scratch= 単独タブ化では、完走または想定値書き込みのうえで一時領域の記録・再取得検査が赤になる
tab_ch=$'\t'
want_ugcdx="$LANES_SCRATCH_ROOT/$real_sp_repo/ugcdx"
if ! check_scratch_records "$LANES_DIR" "$wt" ugcdx "$want_ugcdx" "$real_sp_wt"; then
  cat "$want_ugcdx/.lane" "$wt/logs/ugcdx.pid" >&2 2>/dev/null || true
  restore_sp_env
  fail "壊す前の ugcdx の一時領域記録が期待値と一致していない"
fi
tab_ugcdx="${want_ugcdx//\\t/$tab_ch}"
ugcdx_pid_lines=("${(@f)$(cat -- "$wt/logs/ugcdx.pid")}")
print -rl -- "${(@)ugcdx_pid_lines/#scratch=*/scratch=$tab_ugcdx}" > "$wt/logs/ugcdx.pid"
if check_scratch_records "$LANES_DIR" "$wt" ugcdx "$want_ugcdx" "$real_sp_wt"; then
  cat "$wt/logs/ugcdx.pid" >&2 2>/dev/null || true
  restore_sp_env
  fail ".pid の scratch= だけがタブに化けた状態で check_scratch_records が赤になっていない"
fi
U_SCR_REPO="$T/unguarded-scratch-repo"
cp -R "$LANES_DIR" "$U_SCR_REPO"
print -r -- $'\nlanes_scratch_repo() { local c; c="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || c=""; c="${${c:h}:t}"; builtin print -- "${c:-misc}"; }' >> "$U_SCR_REPO/_common.sh"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
invoke_launcher "$U_SCR_REPO" run-codex.sh "$wt" "$sp_keep" ugscr1
want_ugscr1="$LANES_SCRATCH_ROOT/$real_sp_repo/ugscr1"
tab_repo_dir="$LANES_SCRATCH_ROOT/repo"$'\t'"base/ugscr1"
if ! { (( ! can_supervise || RC == 0 )) \
       && [[ ! -e "$want_ugscr1" && ! -L "$want_ugscr1" && -f "$wt/logs/ugscr1.log" ]] \
       && codex_log_matches "$wt/logs/ugscr1.log" "$real_sp" \
       && check_scratch_records "$U_SCR_REPO" "$wt" ugscr1 "$tab_repo_dir" "$real_sp_wt" \
       && ! check_scratch_records "$U_SCR_REPO" "$wt" ugscr1 "$want_ugscr1" "$real_sp_wt"; }; then
  cat "$tab_repo_dir/.lane" "$wt/logs/ugscr1.pid" "$wt/logs/ugscr1.log" "$T/out" "$T/err" >&2 2>/dev/null || true
  restore_sp_env
  fail "lanes_scratch_repo が \\t を展開する写しで正常進行のうえ一時領域検査が赤になっていない（RC=$RC）"
fi
U_SCR_LANE="$T/unguarded-scratch-lane"
cp -R "$LANES_DIR" "$U_SCR_LANE"
cat >> "$U_SCR_LANE/_common.sh" <<'EOF'
_orig_lsp="$(functions lanes_scratch_prepare)"
eval "${_orig_lsp/lanes_scratch_prepare/_orig_scratch_prepare}"
lanes_scratch_prepare() {
  _orig_scratch_prepare "$@"
  local top tab=$'\t'
  top="$(lanes_scratch_toplevel "$1")"
  top="${top//\\t/$tab}"
  { print -r -- "worktree=$top"; print -r -- "label=$2"; print -r -- "lane=$3"; } > "$LANES_SCRATCH/.lane"
}
EOF
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
invoke_launcher "$U_SCR_LANE" run-codex.sh "$wt" "$sp_keep" ugscr2
want_ugscr2="$LANES_SCRATCH_ROOT/$real_sp_repo/ugscr2"
tab_sp_wt="${real_sp_wt//\\t/$tab_ch}"
ugscr2_vals="$(zsh -f -c '
  set -euo pipefail
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  ln_raw="$(lanes_state_read "$2")"
  pd_raw="$(lanes_state_read "$3")"
  print -r -- "$(lanes_state_value "$ln_raw" worktree)"
  print -r -- "$(lanes_state_value "$ln_raw" label)"
  print -r -- "$(lanes_state_value "$pd_raw" scratch)"
  lanes_scratch_path "$4" ugscr2
' _ "$U_SCR_LANE" "$want_ugscr2/.lane" "$wt/logs/ugscr2.pid" "$wt")" || ugscr2_vals=""
if ! { (( ! can_supervise || RC == 0 )) \
       && [[ -f "$want_ugscr2/.lane" && ! -L "$want_ugscr2/.lane" && -f "$wt/logs/ugscr2.log" ]] \
       && codex_log_matches "$wt/logs/ugscr2.log" "$real_sp" \
       && [[ "$ugscr2_vals" == "$tab_sp_wt"$'\n'"ugscr2"$'\n'"$want_ugscr2"$'\n'"$want_ugscr2-2" ]] \
       && ! check_scratch_records "$U_SCR_LANE" "$wt" ugscr2 "$want_ugscr2" "$real_sp_wt"; }; then
  cat "$want_ugscr2/.lane" "$wt/logs/ugscr2.pid" "$wt/logs/ugscr2.log" "$T/out" "$T/err" >&2 2>/dev/null || true
  restore_sp_env
  fail ".lane の worktree= がタブに化ける写しで正常進行・タブ入り値書き込み・再利用ずれ（-2）・記録不一致を確認できていない（RC=$RC）"
fi
restore_sp_env
rm -rf -- "$SP_ROOT"
pass "すべての守りを 1 つずつ外すと想定した壊れ方で赤になることを確認（関数本文の書式に非依存・異常終了は区別）"

if (( ! can_sandbox_exec || ! can_supervise )); then
  print -r -- "LANES_PARTIAL: 閉じ込め制限（sandbox-exec=${can_sandbox_exec} / ps=${can_supervise}）のある環境のため、一部の実起動完走は通過確認まで"
fi
print -r -- "PASS: prompt name guard（$count 件）"
