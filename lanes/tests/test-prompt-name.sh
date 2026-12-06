#!/bin/zsh -f
# 指示書の名前がランチャの記録とぶつかるとき、指示書も既存の記録も動かさず理由と別名の例を出して EXIT:2 で止まることのテスト（Issue #107）。
# 確かめること:
#   1. 7 つのランチャすべてで、logs/<label>.prompt.md を渡すと指示書が元の場所に中身のまま残り、理由と別名の例を出して EXIT:2 になる
#   2. --dry-run の記録名（logs/<label>.dry-run.prompt.md）でも、--dry-run・通常起動の両方で同じく EXIT:2 になる
#   3. リンク（別の名前 → logs/<label>.prompt.md、logs/<label>.prompt.md → 外の指示書、2 ノード循環リンク）や ./logs/../logs/ の書き方でも同じ
#   4. 各ランチャ固有の記録（logs/<label>.log・.json・.verify.log・.last.md・.completion.json・レビュー系列の記録など）と label 省略時の衝突でも同じ
#      指示書自身が .done / .pid / .lock / .lanes-records のときも指示書を回転・上書きしない。--dry-run では前回の .done も回転しない
#   5. ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）なら 7 つのランチャすべてで今までどおり起動し、指示書もそのまま残る
#   6. 守りを外すと、退避・上書き・衝突理由欠落が起きてこの検査が赤になる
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
print -r -- 'logs/' > "$base/.gitignore"; print -r -- '初期内容' > "$base/a.txt"
git -C "$base" add -A
git -C "$base" -c user.name="Test User" -c user.email=you@example.com -c commit.gpgSign=false commit -qm 'test: 初期化'
base_sha="$(git -C "$base" rev-parse HEAD)"
git -C "$base" worktree add -q -b feat/prompt-name "$wt"
git -C "$wt" config user.name "Test User"; git -C "$wt" config user.email you@example.com; git -C "$wt" config commit.gpgSign false
git -C "$wt" update-ref refs/remotes/origin/develop "$base_sha"
print -r -- '変更内容' > "$wt/a.txt"; git -C "$wt" add -A; git -C "$wt" commit -qm 'feat: テスト変更'

typeset -ga ALL_LAUNCHERS=(
  run-claude.sh
  run-gemini.sh
  run-qa.sh
  run-claude-review.sh
  run-codex-review.sh
  run-gemini-review.sh
  run-codex.sh
)

# <ランチャ> → REPLY_ARGS に必須の追加引数を入れる
extra_args_for() {
  typeset -ga REPLY_ARGS=()
  case "$1" in
    run-gemini.sh) REPLY_ARGS=(--verify true --allow-path a.txt --no-push) ;;
    run-claude-review.sh|run-codex-review.sh|run-gemini-review.sh) REPLY_ARGS=(--base "$base_sha") ;;
  esac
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
invoke_launcher() {
  local d_lanes="$1" launcher="$2" run_cwd="$3" p_arg="$4" lbl="$5"; shift 5
  extra_args_for "$launcher"
  local -a cmd_args
  cmd_args=("$wt" "$p_arg")
  [[ -n "$lbl" ]] && cmd_args+=("$lbl")
  cmd_args+=("${REPLY_ARGS[@]}" "$@")
  : > "$STUB_LOG"; RC=0
  ( cd "$run_cwd" && zsh -f "$d_lanes/$launcher" "${cmd_args[@]}" ) > "$T/out" 2> "$T/err" || RC=$?
}

# 衝突で止まったことの共通検証: <説明> <期待する記録名（logs/ なし）> <label> <守るべき実ファイル（空なら無し）> <期待する中身>
assert_blocked() {
  local desc="$1" expect_rec="$2" lbl="$3" keep_file="$4" keep_body="$5"
  (( RC == 2 )) || { cat "$T/out" "$T/err" >&2; fail "$desc: 終了コードが 2 ではない（got=$RC）"; }
  [[ "$(cli_exec_calls)" == 0 ]] || { cat "$STUB_LOG" >&2; fail "$desc: 子の CLI が呼ばれた"; }
  grep -qF -- "logs/$expect_rec" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーにぶつかった記録名（logs/$expect_rec）が無い"; }
  grep -qF -- "ぶつかっている" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに衝突の理由が無い"; }
  grep -qF -- "logs/$lbl-brief.md" "$T/err" || { cat "$T/err" >&2; fail "$desc: 標準エラーに別の名前の例（logs/$lbl-brief.md）が無い"; }
  if [[ -n "$keep_file" ]]; then
    [[ -f "$keep_file" && ! -L "$keep_file" ]] || fail "$desc: 指示書の実体が通常のファイルとして残っていない: $keep_file"
    [[ "$(<"$keep_file")" == "$keep_body" ]] || fail "$desc: 指示書の中身が変わった: $keep_file"
  fi
  local prevs=("$wt/logs/$lbl".prev-*(N))
  (( ${#prevs} == 0 )) || fail "$desc: 記録または指示書が回転された: ${prevs[*]}"
}

# ---- 1. 7 ランチャ × 直接の logs/<label>.prompt.md と logs/<label>.dry-run.prompt.md（通常 & --dry-run）----
idx=0
for launcher in "${ALL_LAUNCHERS[@]}"; do
  for rec_suffix in prompt.md dry-run.prompt.md; do
    for dry_flag in "" "--dry-run"; do
      idx=$(( idx + 1 )); lbl="c${idx}"
      rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
      body="大切な指示書 $launcher $rec_suffix $dry_flag"
      p="$wt/logs/$lbl.$rec_suffix"
      print -r -- "$body" > "$p"
      if [[ -n "$dry_flag" ]]; then
        invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" "$dry_flag"
      else
        invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
      fi
      assert_blocked "$launcher [$rec_suffix ${dry_flag:-normal}]" "$lbl.$rec_suffix" "$lbl" "$p" "$body"
      if [[ -n "$dry_flag" ]]; then
        [[ ! -e "$wt/logs/$lbl.done" && ! -e "$wt/logs/$lbl.pid" && ! -e "$wt/logs/.lanes-records" ]] \
          || fail "$launcher [$rec_suffix --dry-run]: dry-run なのに記録を作った"
      else
        grep -q '^EXIT:2$' "$wt/logs/$lbl.done" && grep -q '^note=起動前の誤り:' "$wt/logs/$lbl.done" \
          || { cat "$wt/logs/$lbl.done" >&2; fail "$launcher [$rec_suffix normal]: .done に起動前の誤り（EXIT:2）が残っていない"; }
      fi
    done
  done
  pass "$launcher: logs/<label>.prompt.md と .dry-run.prompt.md は通常・--dry-run とも指示書を動かさず EXIT:2"
done

# ---- 2. 7 ランチャ × リンク（別名 → logs/<label>.prompt.md、logs/<label>.prompt.md → 外の指示書、循環リンク）と ./logs/../logs/ ----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  # 2a. 別の名前から logs/<label>.prompt.md を指す symlink（実在時 & リンク先未作成時 & --dry-run）
  idx=$(( idx + 1 )); lbl="ln${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$wt/logs" "$ext"
  body="リンク先の指示書 $launcher"
  print -r -- "$body" > "$wt/logs/$lbl.prompt.md"
  ln -s "$wt/logs/$lbl.prompt.md" "$ext/alias.md"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/alias.md" "$lbl"
  assert_blocked "$launcher [alias -> logs/$lbl.prompt.md]" "$lbl.prompt.md" "$lbl" "$wt/logs/$lbl.prompt.md" "$body"
  [[ -L "$ext/alias.md" ]] || fail "$launcher: 渡したリンク自体が消えた"

  idx=$(( idx + 1 )); lbl="lnd${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$ext"
  ln -s "$wt/logs/$lbl.dry-run.prompt.md" "$ext/dangling-dry.md"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/dangling-dry.md" "$lbl" --dry-run
  assert_blocked "$launcher [dangling alias -> dry-run.prompt.md]" "$lbl.dry-run.prompt.md" "$lbl" "" ""

  # 2b. logs/<label>.prompt.md が外の指示書を指す symlink（logs 側を渡す & 外の実体側を渡す）
  idx=$(( idx + 1 )); lbl="out${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$wt/logs" "$ext"
  body="外の指示書 $launcher"
  print -r -- "$body" > "$ext/outside.md"
  ln -s "$ext/outside.md" "$wt/logs/$lbl.prompt.md"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/logs/$lbl.prompt.md" "$lbl"
  assert_blocked "$launcher [logs/$lbl.prompt.md -> outside.md (logs 引数)]" "$lbl.prompt.md" "$lbl" "$ext/outside.md" "$body"
  [[ -L "$wt/logs/$lbl.prompt.md" ]] || fail "$launcher: logs 内の symlink が動かされた"
  [[ ! -e "$wt/logs/$lbl.done" ]] || fail "$launcher: logs 内に symlink があるのに .done を書いた"

  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/outside.md" "$lbl" --dry-run
  assert_blocked "$launcher [logs/$lbl.prompt.md -> outside.md (外の実体引数 --dry-run)]" "$lbl.prompt.md" "$lbl" "$ext/outside.md" "$body"
  [[ -L "$wt/logs/$lbl.prompt.md" ]] || fail "$launcher: 外の実体を渡したときに logs 内の symlink が動かされた"

  # 2c. 2 ノード循環 symlink（ext/loop.md <-> logs/<label>.prompt.md）
  idx=$(( idx + 1 )); lbl="lp${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$wt/logs" "$ext"
  ln -s "$ext/loop.md" "$wt/logs/$lbl.prompt.md"
  ln -s "$wt/logs/$lbl.prompt.md" "$ext/loop.md"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$ext/loop.md" "$lbl"
  assert_blocked "$launcher [2-node symlink loop]" "$lbl.prompt.md" "$lbl" "" ""
  [[ -L "$wt/logs/$lbl.prompt.md" && -L "$ext/loop.md" ]] || fail "$launcher: 循環 symlink が動かされた"

  # 2d. ./logs/../logs/<label>.prompt.md の書き方（相対パス・絶対パス）
  idx=$(( idx + 1 )); lbl="rel${idx}"
  rm -rf -- "$wt/logs" "$ext"; mkdir -p "$wt/logs" "$ext"
  body="相対正規化の指示書 $launcher"
  print -r -- "$body" > "$wt/logs/$lbl.prompt.md"
  invoke_launcher "$LANES_DIR" "$launcher" "$wt" "./logs/../logs/$lbl.prompt.md" "$lbl"
  assert_blocked "$launcher [./logs/../logs/ 相対]" "$lbl.prompt.md" "$lbl" "$wt/logs/$lbl.prompt.md" "$body"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$wt/./logs/../logs/$lbl.dry-run.prompt.md" "$lbl" --dry-run
  assert_blocked "$launcher [wt/./logs/../logs/ --dry-run]" "$lbl.dry-run.prompt.md" "$lbl" "$wt/logs/$lbl.prompt.md" "$body"

  pass "$launcher: リンク（内向き・外向き・循環）と ./logs/../logs/ でも指示書を動かさず EXIT:2"
done

# ---- 3. ランチャ固有の記録・label 省略時の衝突・前回の .done の扱い・.done 自体との衝突 ----
check_extra_record() {
  local launcher="$1" lbl="$2" rec_name="$3"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  local body="固有記録テスト $launcher $rec_name"
  local p="$wt/logs/$rec_name"
  print -r -- "$body" > "$p"
  invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
  assert_blocked "$launcher [固有記録 $rec_name]" "$rec_name" "$lbl" "$p" "$body"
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
# 指示書自身が .done / .pid / .lock / .lanes-records のときも、回転・上書きせず元の場所に中身のまま残る
for special in "sp1|sp1.done" "sp2|sp2.pid" "sp3|sp3.lock" "sp4|.lanes-records"; do
  lbl="${special%%|*}"; rec="${special#*|}"
  check_extra_record run-claude.sh "$lbl" "$rec"
done
# label 省略で logs/auto.log を渡すと label=auto になり logs/auto.log 自身とぶつかる → 動かさず EXIT:2
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
body="label 省略の衝突"
print -r -- "$body" > "$wt/logs/auto.log"
invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$wt/logs/auto.log" ""
assert_blocked "run-claude.sh [label 省略 logs/auto.log]" "auto.log" "auto" "$wt/logs/auto.log" "$body"
# 前回の .done（EXIT:0）があるとき: --dry-run なら前回の .done を回転せずそのまま残し、通常起動なら他の起動前の誤りと同じく今回の FAILED を残す
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
print -r -- $'pid=999999\nlstart=\nlane=claude' > "$wt/logs/prev1.pid"
print -r -- $'EXIT:0\nVERDICT: CLEAN\nfinished=2000-01-01 00:00:00 JST\nelapsed_min=1' > "$wt/logs/prev1.done"
print -r -- "dry-run 衝突" > "$wt/logs/prev1.prompt.md"
invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$wt/logs/prev1.prompt.md" prev1 --dry-run
assert_blocked "run-claude.sh [前回 .done あり + --dry-run]" "prev1.prompt.md" prev1 "$wt/logs/prev1.prompt.md" "dry-run 衝突"
grep -q '^EXIT:0$' "$wt/logs/prev1.done" || fail "--dry-run で前回の .done が書き換わった"
invoke_launcher "$LANES_DIR" run-claude.sh "$T" "$wt/logs/prev1.prompt.md" prev1
(( RC == 2 )) && grep -q '^EXIT:2$' "$wt/logs/prev1.done" && grep -q '^note=起動前の誤り:' "$wt/logs/prev1.done" \
  || fail "通常起動で前回の .done が今回の失敗（EXIT:2）に更新されない"
[[ "$(<"$wt/logs/prev1.prompt.md")" == "dry-run 衝突" ]] || fail "通常起動で指示書が書き換わった"
st_out="$(zsh -f "$LANES_DIR/lanes-status.sh" "$wt" prev1 2>&1)" || true
[[ "$st_out" == *FAILED* ]] || fail "lanes-status.sh が FAILED を返さない: $st_out"
# 振り分けの入口（run-impl.sh・run-review.sh）経由でも、振り分け先のランチャで同じく EXIT:2 になり指示書が残る
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
print -r -- "入口経由 impl" > "$wt/logs/ent1.prompt.md"
: > "$STUB_LOG"; RC=0
zsh -f "$LANES_DIR/run-impl.sh" "$wt" "$wt/logs/ent1.prompt.md" ent1 > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-impl.sh 経由" "ent1.prompt.md" ent1 "$wt/logs/ent1.prompt.md" "入口経由 impl"
rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
print -r -- "入口経由 review" > "$wt/logs/ent2.prompt.md"
: > "$STUB_LOG"; RC=0
zsh -f "$LANES_DIR/run-review.sh" "$wt" "$wt/logs/ent2.prompt.md" ent2 --base "$base_sha" > "$T/out" 2> "$T/err" || RC=$?
assert_blocked "run-review.sh 経由" "ent2.prompt.md" ent2 "$wt/logs/ent2.prompt.md" "入口経由 review"
pass "各ランチャ固有の記録・label 省略・.done 自身の保護・前回の .done の扱い・振り分け入口経由が仕様どおり"

# ---- 4. ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）なら今までどおり起動する ----
for launcher in "${ALL_LAUNCHERS[@]}"; do
  for naming in brief notes; do
    idx=$(( idx + 1 )); lbl="ok${idx}"
    rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
    if [[ "$naming" == brief ]]; then p="$wt/logs/$lbl-brief.md"; else p="$wt/logs/$lbl.notes.md"; fi
    marker="正常起動の指示書 $launcher $naming $lbl"
    print -r -- "$marker" > "$p"
    if [[ "$launcher" == run-gemini.sh || "$launcher" == run-gemini-review.sh ]] && (( ! can_sandbox_exec )); then
      # 入れ子サンドボックス等、sandbox-exec を有効にできない環境では名前検査を通過して sandbox-exec の確認まで進むことを確かめる
      invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
      (( RC == 2 )) || fail "$launcher [$naming]: sandbox-exec 不可環境での終了コードが想定外（$RC）"
      if grep -qF 'ぶつかっている' "$T/err"; then cat "$T/err" >&2; fail "$launcher [$naming]: ぶつからない名前なのに名前衝突で止まった"; fi
      grep -q '端末サンドボックス' "$T/err" || { cat "$T/err" >&2; fail "$launcher [$naming]: 端末サンドボックスの確認まで進んでいない"; }
      [[ -f "$p" && "$(<"$p")" == "$marker" ]] || fail "$launcher [$naming]: 指示書が壊れた"
      continue
    fi
    # --dry-run
    invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl" --dry-run
    (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$launcher [$naming --dry-run]: EXIT:0 にならない（$RC）"; }
    [[ -f "$p" && "$(<"$p")" == "$marker" ]] || fail "$launcher [$naming --dry-run]: 指示書が残っていない"
    if [[ "$launcher" != run-codex.sh ]]; then
      grep -qF -- "$marker" "$wt/logs/$lbl.dry-run.prompt.md" || fail "$launcher [$naming --dry-run]: 組み立てたプロンプトに本文が無い"
    fi
    # 本物の起動（偽 CLI）
    rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
    print -r -- "$marker" > "$p"
    invoke_launcher "$LANES_DIR" "$launcher" "$T" "$p" "$lbl"
    if (( ! can_supervise )); then
      # ps -axo が拒否される閉じ込め内では監督役が EXIT:3 になるため、名前検査・プロンプト作成まで進んだことを確かめる
      if grep -qF 'ぶつかっている' "$T/err"; then cat "$T/err" >&2; fail "$launcher [$naming run]: ぶつからない名前で衝突停止した"; fi
      [[ -f "$wt/logs/$lbl.pid" ]] || { cat "$T/out" "$T/err" >&2; fail "$launcher [$naming run]: .pid が作られていない"; }
      [[ -f "$p" && "$(<"$p")" == "$marker" ]] || fail "$launcher [$naming run]: 指示書が元のまま残っていない"
      if [[ "$launcher" != run-codex.sh ]]; then
        grep -qF -- "$marker" "$wt/logs/$lbl.prompt.md" || fail "$launcher [$naming run]: logs/$lbl.prompt.md に本文が入っていない"
      fi
      continue
    fi
    (( RC == 0 )) || { cat "$T/out" "$T/err" >&2; fail "$launcher [$naming run]: EXIT:0 で完走しない（$RC）"; }
    [[ "$(cli_exec_calls)" == 1 ]] || { cat "$STUB_LOG" >&2; fail "$launcher [$naming run]: 偽 CLI がちょうど 1 回呼ばれていない"; }
    [[ -f "$p" && "$(<"$p")" == "$marker" ]] || fail "$launcher [$naming run]: 実行後に指示書が元のまま残っていない"
    if [[ "$launcher" != run-codex.sh ]]; then
      grep -qF -- "$marker" "$wt/logs/$lbl.prompt.md" || fail "$launcher [$naming run]: logs/$lbl.prompt.md に本文が入っていない"
    fi
  done
  pass "$launcher: ぶつからない名前（logs/<label>-brief.md・logs/<label>.notes.md）では今までどおり動く"
done

# ---- 5. 守りを外すと赤になることを確かめる（lanes_require_prompt_name を無害化した写しで 7 ランチャすべてが保護に失敗する）----
U="$T/unguarded"
cp -R "$LANES_DIR" "$U"
print -r -- $'\nlanes_require_prompt_name() { return 0; }' >> "$U/_common.sh"
for launcher in "${ALL_LAUNCHERS[@]}"; do
  idx=$(( idx + 1 )); lbl="ug${idx}"
  rm -rf -- "$wt/logs"; mkdir -p "$wt/logs"
  target_rec="$lbl.prompt.md"
  body="守りを外した検証 $launcher"
  p="$wt/logs/$target_rec"
  print -r -- "$body" > "$p"
  invoke_launcher "$U" "$launcher" "$T" "$p" "$lbl"
  # 守りが生きていれば「EXIT:2 かつ 指示書が無傷 かつ 衝突理由と別名例が出る」が全部そろう。守りを外せば必ずどれかが崩れる
  still_intact=0
  if (( RC == 2 )) && [[ -f "$p" && ! -L "$p" && "$(<"$p")" == "$body" ]] \
     && grep -qF -- "logs/$target_rec" "$T/err" && grep -qF -- "ぶつかっている" "$T/err"; then
    still_intact=1
  fi
  (( still_intact == 0 )) || fail "$launcher: 守りを外した写しなのに検査が通ってしまった（赤にならない）"
done
pass "守りを外した写しでは 7 つのランチャすべてで保護条件が崩れて赤になることを確認"

if (( ! can_sandbox_exec || ! can_supervise )); then
  print -r -- "LANES_PARTIAL: 閉じ込め制限（sandbox-exec=${can_sandbox_exec} / ps=${can_supervise}）のある環境のため、一部の実起動完走は通過確認まで"
fi
print -r -- "PASS: prompt name guard（$count 件）"
