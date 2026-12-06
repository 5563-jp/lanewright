#!/bin/zsh -f
# 指示書の名前がランチャの記録とぶつかるとき、指示書も既存の記録も動かさず理由と別名の例を出して EXIT:2 で止まることのテスト（Issue #107）。
# 確かめること:
#   1. 6 つのランチャで logs/<label>.prompt.md / .dry-run.prompt.md、run-codex.sh で logs/<label>.last.md を渡すと、
#      既存の記録（.pid・.done・.stderr.log 等）があるときは通常・--dry-run とも logs/ の全ファイルの名前と中身が 1 つも変わらず EXIT:2 になり、
#      前回の .pid / .done が無く指示書が .done 等でもない通常起動のときだけ新しい .done（EXIT:2）を書く。
#      run-codex.sh は書かない logs/<label>.prompt.md と .dry-run.prompt.md を今までどおり許可する
#   2. リンク（別名 → 記録、記録 → 外の指示書、2 ノード循環リンク）や ./logs/../logs/ の書き方でも同じく保護し、
#      リンク途中の .. を含むぶつからない指示書（brief.md → link/../logs/<label>.log、link → other/nested）は止めない
#   3. 引数の書き間違い（レビューの --round 誤記、全 7 本の不明オプション・設定値誤り）と同時にぶつかる指示書（logs/<label>.done 等）を
#      渡しても、失敗記録や回転より先に衝突検査で止まり、指示書も既存記録も動かない
#   4. 大文字・小文字だけが違う指示書名で、ファイルシステムが同一ファイルを指す環境では止まり、区別する環境では許可される
#   5. 各ランチャ固有の記録・label 省略・.done 自身の保護・前回の .pid / .done の不変・振り分け入口経由も仕様どおり
#   6. ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）では 7 つのランチャすべてで今までどおり起動する
#   7. 守りを外した写し（関数全体の無害化、および st_dev / st_ino 比較の除去）では保護条件が崩れて赤になる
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
export STUB_LOG="$T/stub.jsonl"; : > "$STUB_LOG"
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
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

base="$T/base"; wt="$T/wt"; ext="$T/ext"; mkdir -p "$ext"
git init -q -b main "$base"; lanes_test_assert_repo "$base"
print -rl -- 'logs/' 'other/' 'link' 'brief.md' > "$base/.gitignore"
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
  : > "$STUB_LOG"; RC=0
  ( cd "$run_cwd" && env "${EXTRA_ENV[@]}" zsh -f "$d_lanes/$launcher" "${cmd_args[@]}" ) > "$T/out" 2> "$T/err" || RC=$?
}

# ぶつからない指示書が正常起動（--dry-run と本実行）して元の中身のまま残ることの共通検証
assert_allowed_run() {
  local desc="$1" launcher="$2" p_arg="$3" lbl="$4" keep_file="$5" marker="$6"
  if [[ "$launcher" == run-gemini.sh || "$launcher" == run-gemini-review.sh ]] && (( ! can_sandbox_exec )); then
    invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p_arg" "$lbl"
    (( RC == 2 )) || fail "$desc: sandbox-exec 不可環境での終了コードが想定外（$RC）"
    if grep -qF 'ぶつかっている' "$T/err"; then cat "$T/err" >&2; fail "$desc: ぶつからない名前なのに名前衝突で止まった"; fi
    grep -q '端末サンドボックス' "$T/err" || { cat "$T/err" >&2; fail "$desc: 端末サンドボックスの確認まで進んでいない"; }
    [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc: 指示書が壊れた"
    return 0
  fi
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p_arg" "$lbl" --dry-run
  (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$desc [--dry-run]: EXIT:0 にならない（$RC）"; }
  [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc [--dry-run]: 指示書が残っていない"
  if [[ "$launcher" != run-codex.sh ]]; then
    grep -qF -- "$marker" "$wt/logs/$lbl.dry-run.prompt.md" || fail "$desc [--dry-run]: 組み立てたプロンプトに本文が無い"
    rm -f -- "$wt/logs/$lbl.dry-run.prompt.md"
  fi
  rm -f -- "$wt/logs/.lanes-records"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p_arg" "$lbl"
  if (( ! can_supervise )); then
    if grep -qF 'ぶつかっている' "$T/err"; then cat "$T/err" >&2; fail "$desc [run]: ぶつからない名前で衝突停止した"; fi
    [[ -f "$wt/logs/$lbl.pid" ]] || { cat "$T/out" "$T/err" >&2; fail "$desc [run]: .pid が作られていない"; }
    [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc [run]: 指示書が元のまま残っていない"
    if [[ "$launcher" != run-codex.sh ]]; then
      grep -qF -- "$marker" "$wt/logs/$lbl.prompt.md" || fail "$desc [run]: logs/$lbl.prompt.md に本文が入っていない"
    fi
    return 0
  fi
  (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$desc [run]: EXIT:0 で完走しない（$RC）"; }
  [[ "$(cli_exec_calls)" == 1 ]] || { cat "$STUB_LOG" >&2; fail "$desc [run]: 偽 CLI がちょうど 1 回呼ばれていない"; }
  [[ -f "$keep_file" && "$(<"$keep_file")" == "$marker" ]] || fail "$desc [run]: 実行後に指示書が元のまま残っていない"
  if [[ "$launcher" != run-codex.sh ]]; then
    grep -qF -- "$marker" "$wt/logs/$lbl.prompt.md" || fail "$desc [run]: logs/$lbl.prompt.md に本文が入っていない"
  fi
}

# 衝突で止まったことの共通検証:
# <説明> <期待する記録名（logs/ なし）> <label> <守るべき実ファイル（空なら無し）> <期待する中身> [期待する logs_snapshot]
assert_blocked() {
  local desc="$1" expect_rec="$2" lbl="$3" keep_file="$4" keep_body="$5" expect_snap="${6:-}"
  (( RC == 2 )) || { cat "$T/out" "$T/err" >&2; fail "$desc: 終了コードが 2 ではない（got=$RC）"; }
  [[ "$(cli_exec_calls)" == 0 ]] || { cat "$STUB_LOG" >&2; fail "$desc: 子の CLI が呼ばれた"; }
  grep -qF -- "logs/$expect_rec" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーにぶつかった記録名（logs/$expect_rec）が無い"; }
  grep -qF -- "ぶつかっている" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに衝突の理由が無い"; }
  grep -qF -- "logs/$lbl-brief.md" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに別の名前の例（logs/$lbl-brief.md）が無い"; }
  if [[ -n "$keep_file" ]]; then
    [[ -f "$keep_file" && ! -L "$keep_file" ]] || fail "$desc: 指示書の実体が通常のファイルとして残っていない: $keep_file"
    [[ "$(<"$keep_file")" == "$keep_body" ]] || fail "$desc: 指示書の中身が変わった: $keep_file"
  fi
  # 複数拡張子の記録（job.prompt.prev-*.md や job.stderr.prev-*.log）や隠しファイルも含め、回転物が 1 つも無いこと
  local -a prevs
  prevs=("$wt/logs/"*.prev-*(DN))
  (( ${#prevs} == 0 )) || fail "$desc: 記録または指示書が回転された: ${prevs[*]}"
  if [[ -n "$expect_snap" ]]; then
    local now_snap
    now_snap="$(logs_snapshot "$wt/logs")"
    [[ "$now_snap" == "$expect_snap" ]] \
      || fail "$desc: logs/ のファイル一覧または中身が変わった（before=$expect_snap / after=$now_snap）"
  fi
}

# ---- 1. 書く記録名との直接衝突（既存記録ありで完全不変 / 初回起動のみ .done 作成）と run-codex.sh の許可名 ----
idx=0
for launcher in "${PROMPT_FILE_LAUNCHERS[@]}"; do
  for rec_suffix in prompt.md dry-run.prompt.md; do
    # 1a. 既存の記録（.pid・.done・.stderr.log・.log・別名プロンプト）がある状態: 通常起動も --dry-run も logs/ が完全不変
    for dry_flag in "" "--dry-run"; do
      idx=$(( idx + 1 )); lbl="c${idx}"
      rm -rf -- "$wt/logs"
      seed_existing_records "$lbl" "$lbl.$rec_suffix"
      body="大切な指示書 $launcher $rec_suffix ${dry_flag:-normal}"
      p="$wt/logs/$lbl.$rec_suffix"
      print -r -- "$body" > "$p"
      snap_before="$(logs_snapshot "$wt/logs")"
      if [[ -n "$dry_flag" ]]; then
        invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" "$dry_flag"
      else
        invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
      fi
      assert_blocked "$launcher [既存記録あり $rec_suffix ${dry_flag:-normal}]" "$lbl.$rec_suffix" "$lbl" "$p" "$body" "$snap_before"
    done
    # 1b. 初回状態（.pid も .done も無い）: --dry-run は完全不変、通常起動は既存ファイル（.lanes-records 等も含む）を一切変えず新しい .done だけを書く
    for dry_flag in "" "--dry-run"; do
      idx=$(( idx + 1 )); lbl="cf${idx}"
      rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
      print -r -- "label:other" > "$wt/logs/.lanes-records"
      body="初回指示書 $launcher $rec_suffix ${dry_flag:-normal}"
      p="$wt/logs/$lbl.$rec_suffix"
      print -r -- "$body" > "$p"
      snap_before="$(logs_snapshot "$wt/logs")"
      if [[ -n "$dry_flag" ]]; then
        invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" "$dry_flag"
        assert_blocked "$launcher [初回 $rec_suffix --dry-run]" "$lbl.$rec_suffix" "$lbl" "$p" "$body" "$snap_before"
      else
        invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
        assert_blocked "$launcher [初回 $rec_suffix normal]" "$lbl.$rec_suffix" "$lbl" "$p" "$body"
        [[ "$(<"$wt/logs/.lanes-records")" == "label:other" && ! -e "$wt/logs/$lbl.lock" && ! -e "$wt/logs/$lbl.pid" ]] \
          || fail "$launcher [初回 $rec_suffix normal]: .done 以外のファイルを変更・作成した"
        grep -q '^EXIT:2$' "$wt/logs/$lbl.done" && grep -q '^note=起動前の誤り:' "$wt/logs/$lbl.done" \
          || { cat "$wt/logs/$lbl.done" >&2; fail "$launcher [初回 $rec_suffix normal]: .done に起動前の誤り（EXIT:2）が残っていない"; }
      fi
    done
  done
  pass "$launcher: logs/<label>.prompt.md と .dry-run.prompt.md は既存記録を 1 つも動かさず EXIT:2（初回通常起動のみ .done 作成）"
done

# 1c. run-codex.sh: 書く記録（last.md）では止まり、書かない prompt.md と dry-run.prompt.md は今までどおり使える
for dry_flag in "" "--dry-run"; do
  idx=$(( idx + 1 )); lbl="cdx${idx}"
  rm -rf -- "$wt/logs"
  seed_existing_records "$lbl" "$lbl.last.md"
  body="Codex 衝突指示書 ${dry_flag:-normal}"
  p="$wt/logs/$lbl.last.md"
  print -r -- "$body" > "$p"
  snap_before="$(logs_snapshot "$wt/logs")"
  if [[ -n "$dry_flag" ]]; then
    invoke_launcher "$LANES_DIR" run-codex.sh "$T" "$p" "$lbl" "$dry_flag"
  else
    invoke_launcher "$LANES_DIR" run-codex.sh "$T" "$p" "$lbl"
  fi
  assert_blocked "run-codex.sh [既存記録あり last.md ${dry_flag:-normal}]" "$lbl.last.md" "$lbl" "$p" "$body" "$snap_before"
done
idx=$(( idx + 1 )); lbl="cdxf${idx}"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
body="Codex 初回衝突指示書"
p="$wt/logs/$lbl.last.md"
print -r -- "$body" > "$p"
invoke_launcher "$LANES_DIR" run-codex.sh "$T" "$p" "$lbl"
assert_blocked "run-codex.sh [初回 last.md normal]" "$lbl.last.md" "$lbl" "$p" "$body"
grep -q '^EXIT:2$' "$wt/logs/$lbl.done" || fail "run-codex.sh [初回 last.md normal]: 新しい .done（EXIT:2）が無い"
for allowed_suffix in prompt.md dry-run.prompt.md; do
  idx=$(( idx + 1 )); lbl="cdxok${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  marker="Codex で使える指示書 $allowed_suffix $lbl"
  p="$wt/logs/$lbl.$allowed_suffix"
  print -r -- "$marker" > "$p"
  assert_allowed_run "run-codex.sh [書かない $allowed_suffix]" run-codex.sh "$p" "$lbl" "$p" "$marker"
done
pass "run-codex.sh: 書く記録（last.md）では既存記録を動かさず EXIT:2 になり、書かない prompt.md / dry-run.prompt.md はそのまま使える"

# ---- 2. 7 ランチャ × リンク・循環リンク・./logs/../logs/、およびリンク途中の .. を誤検知しないこと ----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"

  # 2a. 別の名前から logs/<label>.<rec> を指す symlink（既存記録ありの実在時 & リンク先未作成時 --dry-run）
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
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/dangling.md" "$lbl" --dry-run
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

  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/outside.md" "$lbl" --dry-run
  assert_blocked "$launcher [logs/$lbl.$rec_suffix -> outside.md (外の実体引数 --dry-run)]" "$lbl.$rec_suffix" "$lbl" "$ext/outside.md" "$body" "$snap_before"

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

  # 2e. [P3] brief.md -> link/../logs/<label>.log、link -> other/nested（実際の指示書は other/logs/<label>.log）を誤って止めない
  idx=$(( idx + 1 )); lbl="p3ok${idx}"
  rm -rf -- "$wt/logs" "$wt/other" "$wt/link" "$wt/brief.md"
  mkdir -p "$wt/logs" "$wt/other/nested" "$wt/other/logs"
  ln -s other/nested "$wt/link"
  ln -s "link/../logs/$lbl.log" "$wt/brief.md"
  # まずリンク先が未作成のとき、名前衝突（「ぶつかっている」）と誤判定しないことを確かめる
  invoke_launcher "$LANES_DIR" "$launcher" "$wt" "brief.md" "$lbl" --dry-run
  if grep -qF 'ぶつかっている' "$T/err"; then
    cat "$T/err" >&2
    fail "$launcher [brief.md -> link/../logs/$lbl.log 未作成]: リンク途中の .. を文字だけで消して誤衝突した"
  fi
  # 次に実際の指示書 other/logs/<label>.log と無関係な logs/<label>.log の両方がある状態で正常に起動することを確かめる
  print -r -- "前回の無関係なログ" > "$wt/logs/$lbl.log"
  marker="リンク途中の .. を経た指示書 $launcher $lbl"
  print -r -- "$marker" > "$wt/other/logs/$lbl.log"
  assert_allowed_run "$launcher [brief.md -> link/../logs/$lbl.log]" "$launcher" "$wt/brief.md" "$lbl" "$wt/other/logs/$lbl.log" "$marker"
  rm -rf -- "$wt/other" "$wt/link" "$wt/brief.md"

  pass "$launcher: リンク・循環・./logs/../logs/ で既存記録を動かさず EXIT:2 になり、brief.md -> link/../logs/ は誤検知しない"
done

# ---- 3. [P1] 引数の書き間違いと衝突が同時に起きたとき、失敗記録や回転より先に指示書を守る ----
# 3a. レビューの例: 3 つのレビューランチャで logs/job.done（実在・未作成リンクの両方）を指示書にして --round や --mode を誤記する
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
  # 未作成の logs/<label>.done を指示書にして --round を誤記したときも、指示書の場所に失敗記録を作らない
  idx=$(( idx + 1 )); lbl="baddone${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/logs/$lbl.done" "$lbl" --round bogus
  assert_blocked "$launcher [未作成 logs/$lbl.done + --round bogus]" "$lbl.done" "$lbl" "" "" "$snap_before"
done

# 3b. 全 7 ランチャで、不明なオプション（--bogus）および設定値の誤り（LANES_NOTIFY=true）と同時にぶつかる指示書を渡す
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
pass "7 つのランチャすべてで、引数や設定の誤りより先に衝突検査で止まり、指示書も既存の記録も動かない"

# ---- 4. [P2] 大文字・小文字だけが違う指示書名のテスト（ファイルシステムの区別の有無に応じた検証）----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"
  idx=$(( idx + 1 )); lbl="cs${idx}"
  upper_name="${lbl:u}.${rec_suffix:u}"
  rm -rf -- "$wt/logs"
  if (( case_insensitive )); then
    seed_existing_records "$lbl" "$lbl.$rec_suffix"
    body="大文字表記の指示書 $launcher"
    # 大文字・小文字を区別しない環境では同じ実体を指すため、衝突として止まり logs/ は不変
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
pass "大文字・小文字だけが違う指示書名で、ファイルシステムの区別（case_insensitive=$case_insensitive）どおりに判定する"

# ---- 5. ランチャ固有の記録・label 省略時の衝突・前回の .pid / .done の不変・振り分け入口経由 ----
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
# 指示書自身が .done / .pid / .lock / .lanes-records のとき（他の既存記録が無い初回状態でも）回転・上書き・新規 .done 作成をしない
for special in "sp1|sp1.done" "sp2|sp2.pid" "sp3|sp3.lock" "sp4|.lanes-records"; do
  lbl="${special%%|*}"; rec="${special#*|}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  body="特殊記録そのもの $rec"
  p="$wt/logs/$rec"
  print -r -- "$body" > "$p"
  snap_before="$(logs_snapshot "$wt/logs")"
  invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$p" "$lbl"
  assert_blocked "run-claude.sh [特殊記録 $rec]" "$rec" "$lbl" "$p" "$body" "$snap_before"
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
st_out="$(zsh -f "$LANES_DIR/lanes-status.sh" "$wt" prev1 2>&1)" || true
[[ "$st_out" == *DONE* && "$st_out" != *FAILED* ]] || fail "名前の衝突なのに前回の DONE が崩れた: $st_out"
# 振り分けの入口（run-impl.sh・run-review.sh）経由でも、振り分け先のランチャで既存記録を動かさず EXIT:2 になる
rm -rf -- "$wt/logs"
seed_existing_records ent1 ent1.prompt.md
print -r -- "入口経由 impl" > "$wt/logs/ent1.prompt.md"
snap_before="$(logs_snapshot "$wt/logs")"
: > "$STUB_LOG"; RC=0
zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$wt/logs/ent1.prompt.md" ent1 > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-impl.sh 経由" "ent1.prompt.md" ent1 "$wt/logs/ent1.prompt.md" "入口経由 impl" "$snap_before"
rm -rf -- "$wt/logs"
seed_existing_records ent2 ent2.prompt.md
print -r -- "入口経由 review" > "$wt/logs/ent2.prompt.md"
snap_before="$(logs_snapshot "$wt/logs")"
: > "$STUB_LOG"; RC=0
zsh -f "$LANES_DIR/run-review.sh" "$wt" "$wt/logs/ent2.prompt.md" ent2 --base "$base_sha" > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-review.sh 経由" "ent2.prompt.md" ent2 "$wt/logs/ent2.prompt.md" "入口経由 review" "$snap_before"
pass "各ランチャ固有の記録・label 省略・.done 自身の保護・前回の .pid / .done の不変・振り分け入口経由が仕様どおり"

# ---- 6. ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）なら今までどおり起動する ----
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

# ---- 7. 守りを外すと赤になることを確かめる ----
# 7a. lanes_require_prompt_name を無害化した写しでは 7 ランチャすべてで保護条件が崩れる
U="$T/unguarded"
cp -R "$LANES_DIR" "$U"
print -r -- $'\nlanes_require_prompt_name() { return 0; }' >> "$U/_common.sh"
for launcher in "${ALL_LAUNCHERS[@]}"; do
  rec_suffix="$(primary_suffix_for "$launcher")"
  idx=$(( idx + 1 )); lbl="ug${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  target_rec="$lbl.$rec_suffix"
  body="守りを外した検証 $launcher"
  p="$wt/logs/$target_rec"
  print -r -- "$body" > "$p"
  invoke_launcher "$U" "$launcher" "$T" "$p" "$lbl"
  still_intact=0
  if (( RC == 2 )) && [[ -f "$p" && ! -L "$p" && "$(<"$p")" == "$body" ]] \
     && grep -qF -- "logs/$target_rec" "$T/err" && grep -qF -- "ぶつかっている" "$T/err"; then
    still_intact=1
  fi
  (( still_intact == 0 )) || fail "$launcher: 守りを外した写しなのに検査が通ってしまった（赤にならない）"
done

# 7b. 大文字・小文字を区別しない環境では、識別番号（st_dev / st_ino）での比較を外した写しで大文字違いの衝突を見逃すことを確認
if (( case_insensitive )); then
  U_NOINO="$T/unguarded-noino"
  cp -R "$LANES_DIR" "$U_NOINO"
  python3 -I - "$U_NOINO/_common.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
old = """def collides(a, b):
    if a[0] is not None and b[0] is not None:
        return a[0] == b[0] or bool(a[1] & b[1])
    return bool((a[1] & b[1]) or (a[2] & b[2]))"""
new = """def collides(a, b):
    return bool(a[2] & b[2])"""
assert old in src, "collides target not found"
p.write_text(src.replace(old, new, 1), encoding="utf-8")
PY
  for launcher in run-claude.sh run-codex.sh; do
    rec_suffix="$(primary_suffix_for "$launcher")"
    idx=$(( idx + 1 )); lbl="ugnoi${idx}"
    rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
    upper_p="$wt/logs/${lbl:u}.${rec_suffix:u}"
    print -r -- "inode 比較除去の検証" > "$upper_p"
    invoke_launcher "$U_NOINO" "$launcher" "$T" "$upper_p" "$lbl"
    if (( RC == 2 )) && grep -qF 'ぶつかっている' "$T/err"; then
      fail "$launcher: st_dev / st_ino 比較を外した写しなのに大文字違いを衝突と判定した"
    fi
  done
fi
pass "守りを外した写し（関数全体の無害化・識別番号比較の除去）では保護条件が崩れて赤になることを確認"

if (( ! can_sandbox_exec || ! can_supervise )); then
  print -r -- "LANES_PARTIAL: 閉じ込め制限（sandbox-exec=${can_sandbox_exec} / ps=${can_supervise}）のある環境のため、一部の実起動完走は通過確認まで"
fi
print -r -- "PASS: prompt name guard（$count 件）"
