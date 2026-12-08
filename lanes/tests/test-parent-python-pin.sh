#!/bin/zsh -f
# Issue #109: 親の補助処理の python3 を作業ツリー外の実体（"$LANES_PY" -I）に固定する回帰テスト。
# 作業ツリー内の .venv/bin/python3 を PATH の先頭に置き、PYTHONPATH に罠のモジュールを置いた状態で対象 6 入口を回して印が残らないこと、
# および各入口を python3 直呼びに戻すと印が残って赤になることを確かめる。
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate

SOURCE_DIR="${0:A:h:h}"
base_tmp="${LANES_SCRATCH:-${TMPDIR:-/tmp}}"
base_tmp="${base_tmp%/}"
[[ -d "$base_tmp" ]] || { print -u2 -- "FAIL: 一時領域の親ディレクトリが無い: ${base_tmp}"; exit 1; }
real_base="${base_tmp:A}"
lanes_test_git_isolate "$real_base"

T="$(TMPDIR="$real_base" mktemp -d "${real_base}/test-py-pin.XXXXXX")"
T="${T:A}"
cleanup() {
  cd / 2>/dev/null || true
  case "${T:-}" in
    "${real_base}"/test-py-pin.*) rm -rf -- "$T" 2>/dev/null || true ;;
  esac
}
trap cleanup EXIT

_cand_py="$(command -v python3 || true)"
[[ -n "$_cand_py" && -x "$_cand_py" ]] || { print -u2 -- "FAIL: 外部の python3 が見つからない"; exit 1; }
REAL_PY="$("$_cand_py" -I -c 'import os, sys; print(os.path.realpath(sys.executable))')"
unset _cand_py
[[ -n "$REAL_PY" && "$REAL_PY" == /* && -x "$REAL_PY" ]] || { print -u2 -- "FAIL: 外部の python3 の実体を解決できない"; exit 1; }
BASE_PATH="$PATH"

have_ps=0
/bin/ps -p "$$" >/dev/null 2>&1 && have_ps=1

export LANES_TOOLS="claude codex gemini"
export LANES_CONF="$T/lanes.conf"
export LANES_SCRATCH_ROOT="$T/scratch"
export LANES_ARCHIVE_ROOT="$T/archive"
export LANES_NOTIFY=0
print -r -- 'LANES_GENERATED_EXTRA_DIRS=".venv"' > "$LANES_CONF"

# 偽の外部 CLI（#!/usr/bin/env python3 を使わず zsh で書き、親の補助処理の python3 呼び出しだけを区別する）
STUBS="$T/stubs"
mkdir -p "$STUBS"

cat > "$STUBS/claude" <<'SH'
#!/bin/zsh -f
if [[ "${1:-}" == "--version" ]]; then
  print -r -- "0.0.0 (stub)"
  exit 0
fi
if [[ "${1:-}" == "auth" && "${2:-}" == "status" ]]; then
  print -r -- '{"loggedIn":true,"authMethod":"claude.ai"}'
  exit 0
fi
if (( $@[(Ie)-p] || $@[(Ie)--print] )); then
  cat >/dev/null
  print -r -- '{"type":"system","subtype":"init"}'
  print -r -- '{"type":"result","result":"スタブ完了\n\nVERDICT: CLEAN","is_error":false,"duration_ms":5,"total_cost_usd":0,"num_turns":1,"session_id":"stub"}'
  exit 0
fi
print -u2 -- "stub claude: unexpected args: $*"
exit 64
SH

cat > "$STUBS/codex" <<'SH'
#!/bin/zsh -f
if [[ "${1:-}" == "--version" ]]; then
  print -r -- "codex-cli 0.0.0 (stub)"
  exit 0
fi
if [[ "${1:-}" == "login" && "${2:-}" == "status" ]]; then
  print -r -- "Logged in using ChatGPT"
  exit 0
fi
if (( $@[(Ie)mcp] && $@[(Ie)list] )); then
  print -r -- "[]"
  exit 0
fi
if [[ -n "${CODEX_ARGS_LOG:-}" ]]; then
  print -r -- "$*" >> "$CODEX_ARGS_LOG"
fi
out_file=""
i=1
while (( i <= $# )); do
  if [[ "${@[i]}" == "-o" ]] && (( i < $# )); then
    out_file="${@[i + 1]}"
    break
  fi
  i=$(( i + 1 ))
done
cat >/dev/null
if [[ -n "$out_file" ]]; then
  print -r -- "VERDICT: CLEAN" > "$out_file"
fi
print -r -- "done (stub)"
exit 0
SH

cat > "$STUBS/gh" <<'SH'
#!/bin/zsh -f
if [[ "${1:-}" == "api" ]]; then
  # 空配列を返して 1 段目の Python 解析と 2 段目の gh pr list 予備検索の両方を通す
  print -r -- "[]"
  exit 0
fi
if [[ "${1:-}" == "pr" && "${2:-}" == "list" ]]; then
  printf '[{"number":11,"title":"Test PR","url":"https://example.com/pull/11","headRefOid":"%s","mergeCommit":{"oid":"%s"},"baseRefOid":""}]\n' \
    "${FAKE_HEAD_SHA:-}" "${FAKE_MERGE_SHA:-}"
  exit 0
fi
print -u2 -- "stub gh: unexpected args: $*"
exit 4
SH

chmod +x "$STUBS/claude" "$STUBS/codex" "$STUBS/gh"
export CLAUDE_BIN="$STUBS/claude"
export CODEX_BIN="$STUBS/codex"

# -I が外れていると読み込まれる PYTHONPATH の罠モジュール
POISON_PYPATH="$T/poison-pypath"
mkdir -p "$POISON_PYPATH"
for mod in json hashlib pathlib urllib; do
  cat > "$POISON_PYPATH/${mod}.py" <<'PY'
import builtins, os
m = os.environ.get("FAKE_PYPATH_MARK", "")
if m:
    builtins.open(m, "a", encoding="utf-8").write("poison-pypath\n")
raise RuntimeError("PYTHONPATH module loaded without -I")
PY
done

pass=0
fail=0
ok() { pass=$(( pass + 1 )); print -r -- "ok   $1"; }
ng() { fail=$(( fail + 1 )); print -r -- "FAIL $1"; }

# <wt>: 作業ツリー内に印を残す偽の .venv/bin/python3 を置く
install_venv_python() {
  local wt="$1"
  mkdir -p "$wt/.venv/bin"
  cat > "$wt/.venv/bin/python3" <<SH
#!/bin/zsh -f
if [[ -n "\${FAKE_VENV_MARK:-}" ]]; then
  print -r -- "venv:\$PWD:\$*" >> "\$FAKE_VENV_MARK"
fi
exec ${(q)REAL_PY} "\$@"
SH
  chmod +x "$wt/.venv/bin/python3"
}

# 既に終了した PID（>1）を 1 つ作る（postmaster.pid・終了済み QA 用）
make_dead_pid() {
  "$REAL_PY" -I -c 'import os; print(os.getpid())'
}

# <case_name> → CASE_REPO（本体・develop）・CASE_WT（linked worktree・feat）・CASE_ORIGIN・FAKE_HEAD_SHA・FAKE_MERGE_SHA
setup_merged_worktree() {
  local name="$1"
  local cdir="$T/$name"
  CASE_REPO="$cdir/repo"
  CASE_WT="$cdir/wt"
  CASE_ORIGIN="$cdir/origin.git"
  mkdir -p "$cdir"
  git init -q -b develop "$CASE_REPO"
  lanes_test_assert_repo "$CASE_REPO"
  git -C "$CASE_REPO" config user.name "Test User"
  git -C "$CASE_REPO" config user.email "you@example.com"
  printf 'logs/\n.venv/\n' > "$CASE_REPO/.gitignore"
  print -r -- "init" > "$CASE_REPO/a.txt"
  git -C "$CASE_REPO" add .gitignore a.txt
  git -C "$CASE_REPO" commit -qm "test: 初期化"
  git init -q --bare "$CASE_ORIGIN"
  git -C "$CASE_REPO" remote add origin "$CASE_ORIGIN"
  git -C "$CASE_REPO" checkout -qb "feat-${name}"
  mkdir -p "$CASE_REPO/sub"
  print -r -- "feature-${name}" > "$CASE_REPO/sub/f.txt"
  git -C "$CASE_REPO" add sub/f.txt
  git -C "$CASE_REPO" commit -qm "test: 機能追加"
  export FAKE_HEAD_SHA="$(git -C "$CASE_REPO" rev-parse HEAD)"
  git -C "$CASE_REPO" checkout -q develop
  git -C "$CASE_REPO" merge -q --no-ff "feat-${name}" -m "test: マージ"
  export FAKE_MERGE_SHA="$(git -C "$CASE_REPO" rev-parse HEAD)"
  git -C "$CASE_REPO" push -q origin develop "feat-${name}"
  git -C "$CASE_REPO" worktree add -q "$CASE_WT" "feat-${name}"
  lanes_test_assert_repo "$CASE_WT"
  install_venv_python "$CASE_WT"
}

PROMPT_FILE="$T/prompt.md"
print -r -- "テスト用の指示書" > "$PROMPT_FILE"

run_with_venv_path() {
  local wt="$1" mark="$2" pm="$3"; shift 3
  rm -f -- "$mark" "$pm"
  PATH="$wt/.venv/bin:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$mark" \
    FAKE_PYPATH_MARK="$pm" \
    PYTHONPATH="$POISON_PYPATH" \
    "$@"
}

# ---- 1. run-claude.sh ----
setup_merged_worktree "claude"
m1="$T/mark-claude"; pm1="$T/pypath-claude"; rc=0
run_with_venv_path "$CASE_WT" "$m1" "$pm1" \
  zsh -f "$SOURCE_DIR/run-claude.sh" "$CASE_WT" "$PROMPT_FILE" impl-c > "$T/claude.out" 2>&1 || rc=$?
if (( have_ps )); then
  if [[ $rc -eq 0 && ! -e "$m1" && ! -e "$pm1" ]] && grep -q 'スタブ完了' "$CASE_WT/logs/impl-c.log" 2>/dev/null; then
    ok "run-claude.sh: .venv/bin/python3 と PYTHONPATH を読まずに完走し result をログへ追記する"
  else
    ng "run-claude.sh: rc=${rc} venv_mark=$([[ -e "$m1" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm1" ]] && echo yes || echo no)"
  fi
else
  if [[ $rc -eq 3 && ! -e "$m1" && ! -e "$pm1" && -f "$CASE_WT/logs/impl-c.done" ]]; then
    ok "run-claude.sh: .venv/bin/python3 と PYTHONPATH を読まずに補助処理を完走する（サンドボックス内 /bin/ps 制限）"
  else
    ng "run-claude.sh: rc=${rc} venv_mark=$([[ -e "$m1" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm1" ]] && echo yes || echo no)"
  fi
fi

# ---- 2. run-codex.sh（--dry-run と本実行の両方）----
setup_merged_worktree "codex"
m2d="$T/mark-codex-dry"; pm2d="$T/pypath-codex-dry"; rc=0
run_with_venv_path "$CASE_WT" "$m2d" "$pm2d" \
  zsh -f "$SOURCE_DIR/run-codex.sh" "$CASE_WT" "$PROMPT_FILE" impl-xd --dry-run > "$T/codex-dry.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m2d" && ! -e "$pm2d" ]] && grep -qF 'writable_roots=' "$T/codex-dry.out" 2>/dev/null; then
  ok "run-codex.sh（--dry-run）: .venv/bin/python3 と PYTHONPATH を読まずに writable_roots を組み立てる"
else
  ng "run-codex.sh（--dry-run）: rc=${rc} venv_mark=$([[ -e "$m2d" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm2d" ]] && echo yes || echo no)"
fi

m2="$T/mark-codex"; pm2="$T/pypath-codex"; rc=0
export CODEX_ARGS_LOG="$T/codex-args.log"
run_with_venv_path "$CASE_WT" "$m2" "$pm2" \
  zsh -f "$SOURCE_DIR/run-codex.sh" "$CASE_WT" "$PROMPT_FILE" impl-x > "$T/codex.out" 2>&1 || rc=$?
unset CODEX_ARGS_LOG
if (( have_ps )); then
  if [[ $rc -eq 0 && ! -e "$m2" && ! -e "$pm2" ]] && grep -qF 'writable_roots=[' "$T/codex-args.log" 2>/dev/null; then
    ok "run-codex.sh: .venv/bin/python3 と PYTHONPATH を読まずに writable_roots を渡して完走する"
  else
    ng "run-codex.sh: rc=${rc} venv_mark=$([[ -e "$m2" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm2" ]] && echo yes || echo no)"
  fi
else
  if [[ $rc -eq 3 && ! -e "$m2" && ! -e "$pm2" && -f "$CASE_WT/logs/impl-x.done" ]]; then
    ok "run-codex.sh: .venv/bin/python3 と PYTHONPATH を読まずに補助処理を完走する（サンドボックス内 /bin/ps 制限）"
  else
    ng "run-codex.sh: rc=${rc} venv_mark=$([[ -e "$m2" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm2" ]] && echo yes || echo no)"
  fi
fi

# ---- 3. run-qa.sh（プロンプト結合・前後スナップショット・履歴確認・JSON 変換・比較の全 5 箇所）----
setup_merged_worktree "qa"
m3d="$T/mark-qa-dry"; pm3d="$T/pypath-qa-dry"; rc=0
run_with_venv_path "$CASE_WT" "$m3d" "$pm3d" \
  zsh -f "$SOURCE_DIR/run-qa.sh" "$CASE_WT" "$PROMPT_FILE" qa-dry --dry-run > "$T/qa-dry.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m3d" && ! -e "$pm3d" ]] && grep -q 'テスト用の指示書' "$CASE_WT/logs/qa-dry.dry-run.prompt.md" 2>/dev/null; then
  ok "run-qa.sh（--dry-run）: .venv/bin/python3 と PYTHONPATH を読まずにプロンプトを結合する"
else
  ng "run-qa.sh（--dry-run）: rc=${rc} venv_mark=$([[ -e "$m3d" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm3d" ]] && echo yes || echo no)"
fi

m3="$T/mark-qa"; pm3="$T/pypath-qa"; rc=0
run_with_venv_path "$CASE_WT" "$m3" "$pm3" \
  zsh -f "$SOURCE_DIR/run-qa.sh" "$CASE_WT" "$PROMPT_FILE" qa-1 > "$T/qa.out" 2>&1 || rc=$?
if (( have_ps )); then
  if [[ $rc -eq 0 && ! -e "$m3" && ! -e "$pm3" ]] && grep -q '^VERDICT: CLEAN$' "$CASE_WT/logs/qa-1.done" 2>/dev/null; then
    ok "run-qa.sh: 全補助処理で .venv/bin/python3 と PYTHONPATH を読まずに VERDICT: CLEAN で完走する"
  else
    ng "run-qa.sh: rc=${rc} venv_mark=$([[ -e "$m3" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm3" ]] && echo yes || echo no)"
  fi
else
  if [[ $rc -eq 3 && ! -e "$m3" && ! -e "$pm3" && -f "$CASE_WT/logs/qa-1.done" ]]; then
    ok "run-qa.sh: 全補助処理で .venv/bin/python3 と PYTHONPATH を読まずに完走する（サンドボックス内 /bin/ps 制限）"
  else
    ng "run-qa.sh: rc=${rc} venv_mark=$([[ -e "$m3" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm3" ]] && echo yes || echo no)"
  fi
fi

# ---- 4. prepare-screen-qa.sh（origin 整形・URL 整形の両方）----
setup_merged_worktree "screen"
git -C "$CASE_WT" remote set-url origin "https://user_p:tok_p@example.com/org/my-app.git?secret=1"
m4="$T/mark-screen"; pm4="$T/pypath-screen"; rc=0
run_with_venv_path "$CASE_WT" "$m4" "$pm4" \
  zsh -f "$SOURCE_DIR/prepare-screen-qa.sh" "$CASE_WT" sqa --url "https://user_p:tok_p@example.com/preview/app?q=1#f" > "$T/screen.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m4" && ! -e "$pm4" ]] \
   && grep -q '^preview=https://example\.com/preview/app$' "$CASE_WT/logs/sqa.meta.txt" 2>/dev/null \
   && grep -q '^project=example\.com/org/my-app$' "$CASE_WT/logs/sqa.meta.txt" 2>/dev/null; then
  ok "prepare-screen-qa.sh: .venv/bin/python3 と PYTHONPATH を読まずに origin と preview URL を整形する"
else
  ng "prepare-screen-qa.sh: rc=${rc} venv_mark=$([[ -e "$m4" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm4" ]] && echo yes || echo no)"
fi

# ---- 5. cleanup-after-merge.sh（生存 .pid 退避・stop_scratch_pg・サブディレクトリ正規化・消失 worktree）----
# 5a. 生存 .pid があるときの --apply（L70 guard_key + L81 key ハッシュ）
setup_merged_worktree "clean-active"
mkdir -p "$CASE_WT/logs"
printf 'pid=%s\n' "$$" > "$CASE_WT/logs/live.pid"
m5a="$T/mark-clean-active"; pm5a="$T/pypath-clean-active"; rc=0
( cd "$T" && run_with_venv_path "$CASE_WT" "$m5a" "$pm5a" \
    zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT" --apply ) > "$T/clean-active.out" 2>&1 || rc=$?
if [[ $rc -eq 7 && ! -e "$m5a" && ! -e "$pm5a" ]]; then
  ok "cleanup-after-merge.sh（生存 .pid 退避）: .venv/bin/python3 と PYTHONPATH を読まずに exit 7 で停止する"
else
  ng "cleanup-after-merge.sh（生存 .pid 退避）: rc=${rc} venv_mark=$([[ -e "$m5a" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm5a" ]] && echo yes || echo no)"
fi

# 5b. サブディレクトリ指定 + postmaster.pid 付き --apply（toplevel 正規化・L70・L97 stop_scratch_pg）
setup_merged_worktree "clean-apply"
dead_pg="$(make_dead_pid)"
mkdir -p "$CASE_WT/logs/pg"
printf '%s\n%s\n0\n' "$dead_pg" "$CASE_WT/logs/pg" > "$CASE_WT/logs/pg/postmaster.pid"
m5b="$T/mark-clean-apply"; pm5b="$T/pypath-clean-apply"; rc=0
( cd "$T" && run_with_venv_path "$CASE_WT" "$m5b" "$pm5b" \
    zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT/sub" --apply ) > "$T/clean-apply.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -d "$CASE_WT" && ! -e "$m5b" && ! -e "$pm5b" ]]; then
  ok "cleanup-after-merge.sh（サブディレクトリ指定 + postmaster.pid）: .venv/bin/python3 を一度も起動せず後片付け完了する"
else
  ng "cleanup-after-merge.sh（サブディレクトリ指定 + postmaster.pid）: rc=${rc} wt_exists=$([[ -d "$CASE_WT" ]] && echo yes || echo no) venv_mark=$([[ -e "$m5b" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm5b" ]] && echo yes || echo no)"
fi

# 5c. 削除済み worktree（missing_wt=1）+ scratch 保全（exit 8・PYTHONPATH 隔離）
setup_merged_worktree "clean-missing"
miss_scr="$LANES_SCRATCH_ROOT/repo/impl-miss"
mkdir -p "$miss_scr"
printf 'worktree=%s\nlabel=impl-miss\n' "$CASE_WT" > "$miss_scr/.lane"
git -C "$CASE_REPO" worktree remove --force "$CASE_WT"
m5c="$T/mark-clean-missing"; pm5c="$T/pypath-clean-missing"; rc=0
( cd "$T" && run_with_venv_path "$CASE_WT" "$m5c" "$pm5c" \
    zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT" --apply ) > "$T/clean-missing.out" 2>&1 || rc=$?
rm -rf -- "$miss_scr"
if [[ $rc -eq 8 && ! -e "$m5c" && ! -e "$pm5c" ]]; then
  ok "cleanup-after-merge.sh（削除済み worktree）: PYTHONPATH を読まずに scratch を保全して exit 8 を返す"
else
  ng "cleanup-after-merge.sh（削除済み worktree）: rc=${rc} venv_mark=$([[ -e "$m5c" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm5c" ]] && echo yes || echo no)"
fi

# ---- 6. after-develop-merge.sh（PR 解析 2 段・旧 QA 後片付け・_pending_qa_snapshot・_qa_require_local_path・run-qa 引き継ぎ）----
setup_merged_worktree "after"
# 先に終わった旧 QA worktree を置いておき、feature 削除前の _sweep_finished_qa（子の cleanup-after-merge.sh）でも feature の .venv を踏まないことを確かめる
old_qa="$LANES_SCRATCH_ROOT/repo/oldqa-checkout"
mkdir -p "${old_qa:h}"
git -C "$CASE_REPO" worktree add -q --detach "$old_qa" "$FAKE_MERGE_SHA"
mkdir -p "$old_qa/logs"
dead_qa="$(make_dead_pid)"
printf 'pid=%s\nlstart=Thu Jan  1 00:00:00 1970\n' "$dead_qa" > "$old_qa/logs/oldqa.pid"
printf 'EXIT:0\nVERDICT: CLEAN\n' > "$old_qa/logs/oldqa.done"
touch "$old_qa/logs/oldqa.done"
m6="$T/mark-after"; pm6="$T/pypath-after"; rc=0
( cd "$T" && unset LANES_DETACH_QA && run_with_venv_path "$CASE_WT" "$m6" "$pm6" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT/sub" --repo fixture/repo --apply --no-deps --label qa-after ) > "$T/after.out" 2>&1 || rc=$?
new_qa="$LANES_SCRATCH_ROOT/repo/qa-after-checkout"
if (( have_ps )); then
  if [[ $rc -eq 0 && ! -e "$m6" && ! -e "$pm6" && ! -d "$CASE_WT" && ! -d "$old_qa" ]] \
     && grep -q 'PR: 11 /' "$T/after.out" 2>/dev/null \
     && grep -q '^VERDICT: CLEAN$' "$new_qa/logs/qa-after.done" 2>/dev/null; then
    ok "after-develop-merge.sh（feature + 旧 QA 掃除 + run-qa）: .venv/bin/python3 と PYTHONPATH を読まずに QA まで完走する"
  else
    ng "after-develop-merge.sh: rc=${rc} venv_mark=$([[ -e "$m6" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm6" ]] && echo yes || echo no)"
  fi
else
  if [[ $rc -eq 3 && ! -e "$m6" && ! -e "$pm6" && ! -d "$CASE_WT" && ! -d "$old_qa" ]] \
     && grep -q 'PR: 11 /' "$T/after.out" 2>/dev/null \
     && [[ -f "$new_qa/logs/qa-after.done" ]]; then
    ok "after-develop-merge.sh（feature + 旧 QA 掃除 + run-qa）: .venv/bin/python3 と PYTHONPATH を読まずに QA 補助処理まで完走する（サンドボックス内 /bin/ps 制限）"
  else
    ng "after-develop-merge.sh: rc=${rc} venv_mark=$([[ -e "$m6" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm6" ]] && echo yes || echo no)"
  fi
fi

# 6b. 本体 checkout 自身を渡したとき（IS_MAIN=1: 本体は削除されず .venv/bin/python3 が残ったまま別 worktree で run-qa.sh へ exec する経路）
setup_merged_worktree "after-main"
install_venv_python "$CASE_REPO"
export FAKE_HEAD_SHA="$FAKE_MERGE_SHA"
m6b="$T/mark-after-main"; pm6b="$T/pypath-after-main"; rc=0
( cd "$T" && unset LANES_DETACH_QA && run_with_venv_path "$CASE_REPO" "$m6b" "$pm6b" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_REPO" --repo fixture/repo --apply --no-deps --label qa-main ) > "$T/after-main.out" 2>&1 || rc=$?
main_qa="$LANES_SCRATCH_ROOT/repo/qa-main-checkout"
if (( have_ps )); then
  if [[ $rc -eq 0 && ! -e "$m6b" && ! -e "$pm6b" ]] \
     && grep -q '^VERDICT: CLEAN$' "$main_qa/logs/qa-main.done" 2>/dev/null; then
    ok "after-develop-merge.sh（本体 checkout 指定）: 残存する本体の .venv/bin/python3 を子の run-qa.sh でも起動しない"
  else
    ng "after-develop-merge.sh（本体 checkout 指定）: rc=${rc} venv_mark=$([[ -e "$m6b" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm6b" ]] && echo yes || echo no)"
  fi
else
  if [[ $rc -eq 3 && ! -e "$m6b" && ! -e "$pm6b" && -f "$main_qa/logs/qa-main.done" ]]; then
    ok "after-develop-merge.sh（本体 checkout 指定）: 残存する本体の .venv/bin/python3 を子の run-qa.sh でも起動しない（サンドボックス内 /bin/ps 制限）"
  else
    ng "after-develop-merge.sh（本体 checkout 指定）: rc=${rc} venv_mark=$([[ -e "$m6b" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm6b" ]] && echo yes || echo no)"
  fi
fi

# ---- 7. 守りを外すと赤になることの確認（6 入口それぞれで "$LANES_PY" -I を python3 に戻すと .venv/bin/python3 の印が残る）----
MUT_DIR="$T/mut-lanes"
mkdir -p "$MUT_DIR/templates"
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,lanes-roles.sh,review-dedup.zsh,detach-run.sh,run-claude.sh,run-codex.sh,run-qa.sh,after-develop-merge.sh,cleanup-after-merge.sh,prepare-screen-qa.sh} "$MUT_DIR/"
cp "$SOURCE_DIR/templates"/*.md "$MUT_DIR/templates/"

revert_one_py() {
  local target="$1"
  "$REAL_PY" -I - "$target" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
old = '"$LANES_PY" -I'
assert old in src, f"{old} not found in {p.name}"
p.write_text(src.replace(old, "python3", 1), encoding="utf-8")
PY
}

check_red_when_unpinned() {
  local script_name="$1"; shift
  local wt="$1" mark="$T/mut-mark-${script_name%.sh}"; shift
  cp "$SOURCE_DIR/$script_name" "$MUT_DIR/$script_name"
  if ! grep -qF '"$LANES_PY" -I' "$MUT_DIR/$script_name"; then
    ng "逆検証（${script_name}）: 対象に '\"\$LANES_PY\" -I' がまだ無い"
    return 0
  fi
  revert_one_py "$MUT_DIR/$script_name"
  rm -f -- "$mark"
  ( cd "$T" && env -u PYTHONPATH -u LANES_DETACH_QA \
      PATH="$wt/.venv/bin:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$mark" "$@" ) > "$T/mut-${script_name}.out" 2>&1 || true
  cp "$SOURCE_DIR/$script_name" "$MUT_DIR/$script_name"
  if [[ -s "$mark" ]]; then
    ok "逆検証（${script_name}）: python3 に戻すと .venv/bin/python3 が起動して印が残る（赤を検出できる）"
  else
    ng "逆検証（${script_name}）: python3 に戻しても印が残らない"
  fi
}

setup_merged_worktree "mut1"
check_red_when_unpinned "run-claude.sh" "$CASE_WT" zsh -f "$MUT_DIR/run-claude.sh" "$CASE_WT" "$PROMPT_FILE" mut-c

setup_merged_worktree "mut2"
check_red_when_unpinned "run-codex.sh" "$CASE_WT" zsh -f "$MUT_DIR/run-codex.sh" "$CASE_WT" "$PROMPT_FILE" mut-x

setup_merged_worktree "mut3"
check_red_when_unpinned "run-qa.sh" "$CASE_WT" zsh -f "$MUT_DIR/run-qa.sh" "$CASE_WT" "$PROMPT_FILE" mut-q

setup_merged_worktree "mut4"
check_red_when_unpinned "prepare-screen-qa.sh" "$CASE_WT" zsh -f "$MUT_DIR/prepare-screen-qa.sh" "$CASE_WT" mut-s --url "https://example.com/preview/app"

setup_merged_worktree "mut5"
check_red_when_unpinned "cleanup-after-merge.sh" "$CASE_WT" zsh -f "$MUT_DIR/cleanup-after-merge.sh" "$CASE_WT"

setup_merged_worktree "mut6"
check_red_when_unpinned "after-develop-merge.sh" "$CASE_WT" zsh -f "$MUT_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --no-deps --label mut-a

if (( ! have_ps )); then
  print -r -- "LANES_PARTIAL: 端末サンドボックス内で /bin/ps が制限されているため、子の監督役（lanes_start_child）の終了コード 0 確認は省略（--verify と selftest.sh で実行）"
fi
print -r -- "---- ${pass} passed, ${fail} failed"
[[ $fail -eq 0 ]]
