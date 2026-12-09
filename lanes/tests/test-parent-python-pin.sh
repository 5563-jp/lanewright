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
  if [[ -n "${FAKE_QA_MID_TOUCH:-}" && ! -e "$FAKE_QA_MID_TOUCH" ]]; then
    print -r -- "touched" > "$FAKE_QA_MID_TOUCH"
  fi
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
pr_title="${FAKE_PR_TITLE:-Test PR}"
pr_url="${FAKE_PR_URL:-https://example.com/pull/11}"
if [[ "${1:-}" == "api" ]]; then
  if [[ "${FAKE_GH_API_BAD_UTF8:-0}" == "1" ]]; then
    "$FAKE_GH_BAD_PY" -I -X utf8 -c 'import sys; sys.stdout.buffer.write(b"[{\"title\":\"\xa4\xa2\"}]\n")'
    exit 0
  fi
  if [[ "${FAKE_GH_API_HIT:-0}" == "1" ]]; then
    printf '[{"number":11,"title":"%s","html_url":"%s","merged_at":"2026-01-01T00:00:00Z","base":{"ref":"develop","sha":""},"head":{"sha":"%s"},"merge_commit_sha":"%s"}]\n' \
      "$pr_title" "$pr_url" "${FAKE_HEAD_SHA:-}" "${FAKE_MERGE_SHA:-}"
    exit 0
  fi
  # 空配列を返して 1 段目の Python 解析と 2 段目の gh pr list 予備検索の両方を通す
  print -r -- "[]"
  exit 0
fi
if [[ "${1:-}" == "pr" && "${2:-}" == "list" ]]; then
  if [[ "${FAKE_GH_LIST_BAD_UTF8:-0}" == "1" ]]; then
    "$FAKE_GH_BAD_PY" -I -X utf8 -c 'import sys; sys.stdout.buffer.write(b"[{\"title\":\"\xa4\xa2\"}]\n")'
    exit 0
  fi
  printf '[{"number":11,"title":"%s","url":"%s","headRefOid":"%s","mergeCommit":{"oid":"%s"},"baseRefOid":""}]\n' \
    "$pr_title" "$pr_url" "${FAKE_HEAD_SHA:-}" "${FAKE_MERGE_SHA:-}"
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
  "$REAL_PY" -I -X utf8 - "$target" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
old = '"$LANES_PY" -I -X utf8' if '"$LANES_PY" -I -X utf8' in src else '"$LANES_PY" -I'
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

# ---- 8. サブフォルダ指定時の最上位除外と、実在非 Git フォルダでの候補起動前停止 ----
# 8a-0. 通常の入口 run-impl.sh に <wt>/sub を渡しても最上位の .venv/bin/python3 が一度も起動せず、sub/logs に記録される（P1 回帰）
setup_merged_worktree "sub-impl"
m8id="$T/mark-sub-impl-dry"; pm8id="$T/pypath-sub-impl-dry"; rc=0
LANES_TOOLS="claude codex" run_with_venv_path "$CASE_WT" "$m8id" "$pm8id" \
  zsh -f "$SOURCE_DIR/run-impl.sh" "$CASE_WT/sub" "$PROMPT_FILE" impl-sub-ed --dry-run > "$T/sub-impl-dry.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m8id" && ! -e "$pm8id" && -f "$CASE_WT/sub/logs/impl-sub-ed.dry-run.prompt.md" ]]; then
  ok "run-impl.sh（サブフォルダ指定・--dry-run）: 最上位の .venv/bin/python3 を一度も起動せず sub/logs に出力する"
else
  ng "run-impl.sh（サブフォルダ指定・--dry-run）: rc=${rc} venv_mark=$([[ -e "$m8id" ]] && echo yes || echo no) prompt=$([[ -f "$CASE_WT/sub/logs/impl-sub-ed.dry-run.prompt.md" ]] && echo yes || echo no)"
fi

m8i="$T/mark-sub-impl"; pm8i="$T/pypath-sub-impl"; rc=0
LANES_TOOLS="claude codex" run_with_venv_path "$CASE_WT" "$m8i" "$pm8i" \
  zsh -f "$SOURCE_DIR/run-impl.sh" "$CASE_WT/sub" "$PROMPT_FILE" impl-sub-e > "$T/sub-impl.out" 2>&1 || rc=$?
if [[ ! -e "$m8i" && ! -e "$pm8i" && -f "$CASE_WT/sub/logs/impl-sub-e.done" ]] && { (( have_ps )) && [[ $rc -eq 0 ]] || { (( ! have_ps )) && [[ $rc -eq 3 ]]; }; }; then
  ok "run-impl.sh（サブフォルダ指定・本実行）: 最上位の .venv/bin/python3 を一度も起動せず sub/logs に記録する"
else
  ng "run-impl.sh（サブフォルダ指定・本実行）: rc=${rc} venv_mark=$([[ -e "$m8i" ]] && echo yes || echo no) done=$([[ -f "$CASE_WT/sub/logs/impl-sub-e.done" ]] && echo yes || echo no)"
fi

# 8a. 各入口に <wt>/sub（削除済み feature は --main-checkout <repo>/sub）を渡しても最上位の .venv/bin/python3 が起動せず、ログ保存先も変わらない
setup_merged_worktree "sub-claude"
m8c="$T/mark-sub-claude"; pm8c="$T/pypath-sub-claude"; rc=0
run_with_venv_path "$CASE_WT" "$m8c" "$pm8c" \
  zsh -f "$SOURCE_DIR/run-claude.sh" "$CASE_WT/sub" "$PROMPT_FILE" impl-sub-c > "$T/sub-claude.out" 2>&1 || rc=$?
if [[ ! -e "$m8c" && ! -e "$pm8c" && -f "$CASE_WT/sub/logs/impl-sub-c.done" ]] && { (( have_ps )) && [[ $rc -eq 0 ]] || { (( ! have_ps )) && [[ $rc -eq 3 ]]; }; }; then
  ok "run-claude.sh（サブフォルダ指定）: 最上位の .venv/bin/python3 を一度も起動せず sub/logs に記録する"
else
  ng "run-claude.sh（サブフォルダ指定）: rc=${rc} venv_mark=$([[ -e "$m8c" ]] && echo yes || echo no) done=$([[ -f "$CASE_WT/sub/logs/impl-sub-c.done" ]] && echo yes || echo no)"
fi

setup_merged_worktree "sub-codex"
m8xd="$T/mark-sub-codex-dry"; pm8xd="$T/pypath-sub-codex-dry"; rc=0
run_with_venv_path "$CASE_WT" "$m8xd" "$pm8xd" \
  zsh -f "$SOURCE_DIR/run-codex.sh" "$CASE_WT/sub" "$PROMPT_FILE" impl-sub-xd --dry-run > "$T/sub-codex-dry.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m8xd" && ! -e "$pm8xd" ]] && grep -qF 'writable_roots=' "$T/sub-codex-dry.out" 2>/dev/null; then
  ok "run-codex.sh（サブフォルダ指定・--dry-run）: 最上位の .venv/bin/python3 を一度も起動しない"
else
  ng "run-codex.sh（サブフォルダ指定・--dry-run）: rc=${rc} venv_mark=$([[ -e "$m8xd" ]] && echo yes || echo no)"
fi

setup_merged_worktree "sub-qa"
m8q="$T/mark-sub-qa"; pm8q="$T/pypath-sub-qa"; rc=0
run_with_venv_path "$CASE_WT" "$m8q" "$pm8q" \
  zsh -f "$SOURCE_DIR/run-qa.sh" "$CASE_WT/sub" "$PROMPT_FILE" qa-sub > "$T/sub-qa.out" 2>&1 || rc=$?
if [[ ! -e "$m8q" && ! -e "$pm8q" && -f "$CASE_WT/sub/logs/qa-sub.done" ]] && { (( have_ps )) && [[ $rc -eq 0 ]] || { (( ! have_ps )) && [[ $rc -eq 3 ]]; }; }; then
  ok "run-qa.sh（サブフォルダ指定）: 最上位の .venv/bin/python3 を一度も起動せず sub/logs に記録する"
else
  ng "run-qa.sh（サブフォルダ指定）: rc=${rc} venv_mark=$([[ -e "$m8q" ]] && echo yes || echo no) done=$([[ -f "$CASE_WT/sub/logs/qa-sub.done" ]] && echo yes || echo no)"
fi

setup_merged_worktree "sub-screen"
git -C "$CASE_WT" remote set-url origin "https://user_p:tok_p@example.com/org/my-app.git?secret=1"
m8s="$T/mark-sub-screen"; pm8s="$T/pypath-sub-screen"; rc=0
run_with_venv_path "$CASE_WT" "$m8s" "$pm8s" \
  zsh -f "$SOURCE_DIR/prepare-screen-qa.sh" "$CASE_WT/sub" sqa-sub --url "https://example.com/preview/app?q=1" > "$T/sub-screen.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m8s" && ! -e "$pm8s" && -f "$CASE_WT/sub/logs/sqa-sub.meta.txt" ]]; then
  ok "prepare-screen-qa.sh（サブフォルダ指定）: 最上位の .venv/bin/python3 を一度も起動せず sub/logs に出力する"
else
  ng "prepare-screen-qa.sh（サブフォルダ指定）: rc=${rc} venv_mark=$([[ -e "$m8s" ]] && echo yes || echo no) meta=$([[ -f "$CASE_WT/sub/logs/sqa-sub.meta.txt" ]] && echo yes || echo no)"
fi

setup_merged_worktree "sub-after-gone"
mkdir -p "$CASE_REPO/sub"
install_venv_python "$CASE_REPO"
gone_wt="$CASE_WT"
git -C "$CASE_REPO" worktree remove --force "$CASE_WT"
m8ag="$T/mark-sub-after-gone"; pm8ag="$T/pypath-sub-after-gone"; rc=0
( cd "$T" && unset LANES_DETACH_QA && run_with_venv_path "$CASE_REPO" "$m8ag" "$pm8ag" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$gone_wt" --main-checkout "$CASE_REPO/sub" --feature-head "$FAKE_HEAD_SHA" --repo fixture/repo --no-deps --label qa-gone-sub ) > "$T/sub-after-gone.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m8ag" && ! -e "$pm8ag" ]] && grep -q 'PR: 11 /' "$T/sub-after-gone.out" 2>/dev/null; then
  ok "after-develop-merge.sh（削除済み feature + --main-checkout サブフォルダ指定）: 本体の .venv/bin/python3 を一度も起動しない"
else
  ng "after-develop-merge.sh（削除済み feature + --main-checkout サブフォルダ指定）: rc=${rc} venv_mark=$([[ -e "$m8ag" ]] && echo yes || echo no)"
fi

# 8b. 実在フォルダなのに Git の最上位を求められないとき（非 Git フォルダ・.git フォルダ）、候補の Python を 1 つも起動する前に exit 2 で止まる
CAND_BIN="$T/cand-py-bin"
mkdir -p "$CAND_BIN" "$T/not-a-git-dir"
cat > "$CAND_BIN/python3" <<SH
#!/bin/zsh -f
if [[ -n "\${FAKE_CAND_MARK:-}" ]]; then
  print -r -- "cand:\$*" >> "\$FAKE_CAND_MARK"
fi
exec ${(q)REAL_PY} "\$@"
SH
chmod +x "$CAND_BIN/python3"
setup_merged_worktree "nongit-ref"
nongit_bad=0
for bad_dir in "$T/not-a-git-dir" "$CASE_REPO/.git"; do
  for entry_spec in \
    "run-impl.sh|$bad_dir|$PROMPT_FILE|ng-i|--dry-run" \
    "run-claude.sh|$bad_dir|$PROMPT_FILE|ng-c" \
    "run-codex.sh|$bad_dir|$PROMPT_FILE|ng-x|--dry-run" \
    "run-qa.sh|$bad_dir|$PROMPT_FILE|ng-q|--dry-run" \
    "prepare-screen-qa.sh|$bad_dir|ng-s|--url|https://example.com/p" \
    "cleanup-after-merge.sh|$bad_dir" \
    "after-develop-merge.sh|$bad_dir|--no-deps"; do
    parts=("${(@s:|:)entry_spec}")
    sname="${parts[1]}"
    sargs=("${parts[@]:1}")
    cmark="$T/cand-mark-${sname%.sh}"
    rm -f -- "$cmark"
    rc=0
    PATH="$CAND_BIN:$STUBS:$BASE_PATH" FAKE_CAND_MARK="$cmark" \
      zsh -f "$SOURCE_DIR/$sname" "${sargs[@]}" > "$T/nongit-${sname}.out" 2>&1 || rc=$?
    if [[ $rc -ne 2 || -e "$cmark" ]]; then
      nongit_bad=1
      ng "${sname}（${bad_dir:t}）: 最上位不明フォルダで rc=${rc} cand_launched=$([[ -e "$cmark" ]] && echo yes || echo no)"
    fi
  done
done
(( nongit_bad )) || ok "実在する非 Git フォルダ・.git フォルダ指定時: run-impl.sh を含む全入口が候補の Python を一度も起動せず exit 2 で停止する"

# 8c. GIT_WORK_TREE 等の Git 参照先環境変数: 同じ作業ツリーを指す GIT_DIR はそのまま最上位を返し、別の作業ツリーを指す場合は候補起動前に停止する
setup_merged_worktree "gitenv-other"
OTHER_REPO="$CASE_REPO"
OTHER_WT="$CASE_WT"
setup_merged_worktree "gitenv-target"
TARGET_WT_GD="$(git -C "$CASE_WT" rev-parse --path-format=absolute --git-dir)"
gitenv_same="$(GIT_DIR="$TARGET_WT_GD" zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  lanes_python_root "$2/sub"
  print -r -- "reply=${REPLY}|gd=${GIT_DIR:-}"
' _ "$SOURCE_DIR" "$CASE_WT" 2>&1 || true)"
if [[ "$gitenv_same" == "reply=${CASE_WT}|gd=${TARGET_WT_GD}" ]]; then
  ok "lanes_python_root（同じ作業ツリーを指す GIT_DIR）: 呼び出し元の環境を変えず渡したパス自身の最上位を返す"
else
  ng "lanes_python_root（同じ作業ツリーを指す GIT_DIR）: out=[${gitenv_same}]"
fi

c8c_mis="$T/cand-gitenv-mismatch"; rm -f -- "$c8c_mis"; rc=0
gitenv_mis_out="$(GIT_DIR="$OTHER_REPO/.git" GIT_WORK_TREE="$OTHER_WT" PATH="$CAND_BIN:$BASE_PATH" FAKE_CAND_MARK="$c8c_mis" zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  lanes_python_root "$2/sub"
' _ "$SOURCE_DIR" "$CASE_WT" 2>&1)" || rc=$?
if [[ $rc -eq 2 && ! -e "$c8c_mis" && "$gitenv_mis_out" == *"Git の場所の環境変数が、渡した作業ツリーと別の場所を指している。外してから回す"* ]]; then
  ok "lanes_python_root（別作業ツリーを指す GIT_DIR + GIT_WORK_TREE）: 候補の Python を起動せず exit 2 と案内で停止する"
else
  ng "lanes_python_root（別作業ツリーを指す GIT_DIR + GIT_WORK_TREE）: rc=${rc} cand=$([[ -e "$c8c_mis" ]] && echo yes || echo no) out=[${gitenv_mis_out}]"
fi

gitenv_bad=0
for ge_spec in \
  "run-impl.sh|$CASE_WT/sub|$PROMPT_FILE|ge-impl|--dry-run" \
  "run-claude.sh|$CASE_WT|$PROMPT_FILE|ge-claude|--dry-run" \
  "run-codex.sh|$CASE_WT|$PROMPT_FILE|ge-codex|--dry-run" \
  "run-qa.sh|$CASE_WT|$PROMPT_FILE|ge-qa|--dry-run" \
  "prepare-screen-qa.sh|$CASE_WT/sub|ge-screen|--url|https://example.com/p" \
  "cleanup-after-merge.sh|$CASE_WT" \
  "after-develop-merge.sh|$CASE_WT/sub|--no-deps"; do
  ge_parts=("${(@s:|:)ge_spec}")
  ge_name="${ge_parts[1]}"
  ge_args=("${ge_parts[@]:1}")
  ge_mark="$T/mark-ge-${ge_name%.sh}"
  rm -f -- "$ge_mark"
  ( cd "$T" && LANES_TOOLS="claude codex" GIT_DIR="$OTHER_REPO/.git" GIT_WORK_TREE="$OTHER_WT" \
      PATH="$CASE_WT/.venv/bin:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$ge_mark" \
      zsh -f "$SOURCE_DIR/$ge_name" "${ge_args[@]}" ) > "$T/gitenv-${ge_name}.out" 2>&1 || true
  if [[ -e "$ge_mark" ]]; then
    gitenv_bad=1
    ng "${ge_name}（GIT_DIR + GIT_WORK_TREE 別ツリー指定）: 渡した作業ツリー内の .venv/bin/python3 が起動した"
  fi
  rm -f -- "$ge_mark"
  ( cd "$T" && LANES_TOOLS="claude codex" GIT_WORK_TREE="$OTHER_WT" \
      PATH="$CASE_WT/.venv/bin:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$ge_mark" \
      zsh -f "$SOURCE_DIR/$ge_name" "${ge_args[@]}" ) > "$T/gitenv-wt-only-${ge_name}.out" 2>&1 || true
  if [[ -e "$ge_mark" ]]; then
    gitenv_bad=1
    ng "${ge_name}（GIT_WORK_TREE 単独別ツリー指定）: 渡した作業ツリー内の .venv/bin/python3 が起動した"
  fi
done
(( gitenv_bad )) || ok "GIT_WORK_TREE（単独および GIT_DIR 併用）に別作業ツリーがある状態: 全入口で渡した作業ツリー内の python3 が起動されない"

# 8d. 後片付けで確認する作業ツリーと削除する作業ツリーの一致保証（P1 回帰）
# 8d-1. GIT_WORK_TREE（または GIT_DIR）を別の作業ツリーに向けたまま cleanup-after-merge.sh <wt> --apply（および after-develop-merge.sh --skip-qa --apply）を回すと、何も退避・削除せずに 0 以外で止まる
for mis_mode in "wt_only" "gd_only" "adm_skip_qa"; do
  setup_merged_worktree "gitenv-stop-${mis_mode}"
  print -r -- "unsaved-edit" >> "$CASE_WT/a.txt"
  mkdir -p "$CASE_WT/logs"
  print -r -- "lane-log" > "$CASE_WT/logs/keep.log"
  m8d="$T/mark-8d-${mis_mode}"; c8d="$T/cand-8d-${mis_mode}"; rm -f -- "$m8d" "$c8d"; rc=0
  if [[ "$mis_mode" == "wt_only" ]]; then
    ( cd "$T" && GIT_WORK_TREE="$OTHER_WT" \
        PATH="$CASE_WT/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$m8d" FAKE_CAND_MARK="$c8d" \
        zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT" --apply ) > "$T/8d-${mis_mode}.out" 2>&1 || rc=$?
  elif [[ "$mis_mode" == "gd_only" ]]; then
    ( cd "$T" && GIT_DIR="$OTHER_REPO/.git" \
        PATH="$CASE_WT/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$m8d" FAKE_CAND_MARK="$c8d" \
        zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT" --apply ) > "$T/8d-${mis_mode}.out" 2>&1 || rc=$?
  else
    ( cd "$T" && GIT_WORK_TREE="$OTHER_WT" \
        PATH="$CASE_WT/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$m8d" FAKE_CAND_MARK="$c8d" \
        zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --skip-qa --apply ) > "$T/8d-${mis_mode}.out" 2>&1 || rc=$?
  fi
  archived_8d=("$LANES_ARCHIVE_ROOT"/repo/*"gitenv-stop-${mis_mode}"*(N))
  if [[ $rc -ne 0 && -d "$CASE_WT" && -f "$CASE_WT/logs/keep.log" && ${#archived_8d} -eq 0 && ! -e "$m8d" && ! -e "$c8d" ]] \
     && grep -qx 'unsaved-edit' "$CASE_WT/a.txt" 2>/dev/null \
     && grep -qF 'Git の場所の環境変数が、渡した作業ツリーと別の場所を指している。外してから回す' "$T/8d-${mis_mode}.out" 2>/dev/null; then
    ok "食い違い停止（${mis_mode}）: 何も退避・削除せず Python も起動せずに rc=${rc} で停止する"
  else
    ng "食い違い停止（${mis_mode}）: rc=${rc} wt_exists=$([[ -d "$CASE_WT" ]] && echo yes || echo no) archived=${#archived_8d} venv=$([[ -e "$m8d" ]] && echo yes || echo no) cand=$([[ -e "$c8d" ]] && echo yes || echo no)"
  fi
done

# 8d-2. 同じ作業ツリーを指す GIT_DIR 付きなら今までどおり進む（linked worktree の計画表示と、本体 checkout の残骸退避 --apply）
setup_merged_worktree "gitenv-clean-same"
same_wt_gd="$(git -C "$CASE_WT" rev-parse --path-format=absolute --git-dir)"
m8d2="$T/mark-8d-same"; rm -f -- "$m8d2"; rc=0
( cd "$T" && GIT_DIR="$same_wt_gd" PATH="$CASE_WT/.venv/bin:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$m8d2" \
    zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT/sub" ) > "$T/8d-same-wt.out" 2>&1 || rc=$?
mkdir -p "$CASE_REPO/logs"
print -r -- "main-residue" > "$CASE_REPO/logs/main-res.log"
install_venv_python "$CASE_REPO"
m8d2m="$T/mark-8d-same-main"; rm -f -- "$m8d2m"; rc_main=0
( cd "$T" && GIT_DIR="$CASE_REPO/.git" PATH="$CASE_REPO/.venv/bin:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$m8d2m" \
    zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_REPO" --apply ) > "$T/8d-same-main.out" 2>&1 || rc_main=$?
if [[ $rc -eq 0 && ! -e "$m8d2" && $rc_main -eq 0 && ! -e "$m8d2m" && ! -e "$CASE_REPO/logs/main-res.log" ]] \
   && grep -q '^done: ' "$T/8d-same-wt.out" 2>/dev/null; then
  ok "同じ作業ツリーを指す GIT_DIR 付き: cleanup-after-merge.sh が今までどおり進む"
else
  ng "同じ作業ツリーを指す GIT_DIR 付き: rc_wt=${rc} rc_main=${rc_main} mark_wt=$([[ -e "$m8d2" ]] && echo yes || echo no) mark_main=$([[ -e "$m8d2m" ]] && echo yes || echo no)"
fi

# 8d-3. 逆検証: lanes_python_root の食い違い確認を直す前の形に戻すと、同じ履歴のきれいな別作業ツリーを GIT_WORK_TREE に向けた --apply で未保存変更のある対象 worktree が削除され赤になる
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,cleanup-after-merge.sh} "$MUT_DIR/"
if grep -qF 'Git の場所の環境変数が、渡した作業ツリーと別の場所を指している。外してから回す' "$MUT_DIR/_common.sh"; then
  "$REAL_PY" -I -X utf8 - "$MUT_DIR/_common.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
marker = "  if (( ${+GIT_DIR} || ${+GIT_WORK_TREE} ||"
end_marker = '  typeset -g REPLY="$top"\n}'
i = src.index(marker)
j = src.index(end_marker, i)
p.write_text(src[:i] + src[j:], encoding="utf-8")
PY
  setup_merged_worktree "mut-gitenv-clean"
  mut_clean_peer="$T/mut-gitenv-clean/clean-peer"
  git -C "$CASE_REPO" worktree add -q --detach "$mut_clean_peer" "$FAKE_HEAD_SHA"
  lanes_test_assert_repo "$mut_clean_peer"
  print -r -- "unsaved-mut" >> "$CASE_WT/a.txt"
  print -r -- "untracked-important" > "$CASE_WT/important.txt"
  mut_ge_rc=0
  ( cd "$T" && GIT_WORK_TREE="$mut_clean_peer" PATH="$STUBS:$BASE_PATH" \
      zsh -f "$MUT_DIR/cleanup-after-merge.sh" "$CASE_WT" --apply ) > "$T/mut-gitenv-clean.out" 2>&1 || mut_ge_rc=$?
  cp "$SOURCE_DIR/_common.sh" "$MUT_DIR/_common.sh"
  if [[ $mut_ge_rc -eq 0 && ! -d "$CASE_WT" ]]; then
    ok "逆検証（lanes_python_root 食い違い確認）: 確かめを外して直す前の形にすると未保存変更・未追跡のある対象 worktree が削除され赤として検出できる"
  else
    ng "逆検証（lanes_python_root 食い違い確認）: mut_rc=${mut_ge_rc} wt_exists=$([[ -d "$CASE_WT" ]] && echo yes || echo no)"
  fi
else
  ng "逆検証（lanes_python_root 食い違い確認）: _common.sh に食い違い確認がまだ無い"
fi

# ---- 9. after-develop-merge.sh で本体 checkout の .venv/bin を PATH 先頭に置いて別の feature を指定 + 複数最上位の除外 ----
setup_merged_worktree "after-both-venv"
install_venv_python "$CASE_REPO"
m9="$T/mark-after-both"; pm9="$T/pypath-after-both"; rc=0
( cd "$T" && unset LANES_DETACH_QA && PATH="$CASE_REPO/.venv/bin:$CASE_WT/.venv/bin:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9" FAKE_PYPATH_MARK="$pm9" PYTHONPATH="$POISON_PYPATH" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT/sub" --repo fixture/repo --apply --no-deps --label qa-both ) > "$T/after-both.out" 2>&1 || rc=$?
both_qa="$LANES_SCRATCH_ROOT/repo/qa-both-checkout"
if [[ ! -e "$m9" && ! -e "$pm9" && ! -d "$CASE_WT" && -f "$both_qa/logs/qa-both.done" ]] \
   && { (( have_ps )) && [[ $rc -eq 0 ]] && grep -q '^VERDICT: CLEAN$' "$both_qa/logs/qa-both.done" 2>/dev/null || { (( ! have_ps )) && [[ $rc -eq 3 ]]; }; }; then
  ok "after-develop-merge.sh（本体 .venv/bin が PATH 先頭 + 別 feature 指定）: 本体・feature 両方の偽 python3 を一度も起動しない"
else
  ng "after-develop-merge.sh（本体 .venv/bin が PATH 先頭 + 別 feature 指定）: rc=${rc} venv_mark=$([[ -e "$m9" ]] && echo yes || echo no) pypath_mark=$([[ -e "$pm9" ]] && echo yes || echo no)"
fi

# 9b. lanes_python_pin / lanes_python_require 単体で複数の最上位を同時に除外する
mkdir -p "$T/multi-a" "$T/multi-b" "$T/multi-ext"
install_venv_python "$T/multi-a"
install_venv_python "$T/multi-b"
ln -s "$REAL_PY" "$T/multi-ext/python3"
m9b="$T/mark-multi-pin"; rm -f -- "$m9b"
multi_out="$(FAKE_VENV_MARK="$m9b" zsh -fc '
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  path=("$2/.venv/bin" "$3/.venv/bin" "$4")
  rc1=0; lanes_python_pin "$2" "$3" || rc1=$?; py1="$LANES_PY"
  path=("$2/.venv/bin" "$3/.venv/bin")
  rc2=0; lanes_python_pin "$2" "$3" || rc2=$?; py2="$LANES_PY"
  print -r -- "rc1=${rc1} py1=${py1} rc2=${rc2} py2=${py2}"
' _ "$SOURCE_DIR" "$T/multi-a" "$T/multi-b" "$T/multi-ext" 2>&1)"
if [[ "$multi_out" == "rc1=0 py1=${REAL_PY} rc2=1 py2=" && ! -e "$m9b" ]]; then
  ok "lanes_python_pin（複数最上位）: 渡されたすべての最上位の候補を起動せずに飛ばし、外が無ければ失敗を返す"
else
  ng "lanes_python_pin（複数最上位）: out=[${multi_out}] venv_mark=$([[ -e "$m9b" ]] && echo yes || echo no)"
fi

# 9c. 管理フォルダを本体と別の場所に置いた構成（git init --separate-git-dir / bare）での本体の決め方と Python 選択前停止
sep_case="$T/sep-case"
sep_git="$sep_case/git-store/common-dir.git"
sep_main="$sep_case/work/main-wt"
sep_feat="$sep_case/work/feat-wt"
sep_origin="$sep_case/origin.git"
mkdir -p "$sep_case/git-store" "$sep_case/work"
git init -q -b develop --separate-git-dir="$sep_git" "$sep_main"
lanes_test_assert_repo "$sep_main"
git -C "$sep_main" config user.name "Test User"
git -C "$sep_main" config user.email "you@example.com"
printf 'logs/\n.venv/\n' > "$sep_main/.gitignore"
print -r -- "init" > "$sep_main/a.txt"
git -C "$sep_main" add .gitignore a.txt
git -C "$sep_main" commit -qm "test: 初期化"
git init -q --bare "$sep_origin"
git -C "$sep_main" remote add origin "$sep_origin"
git -C "$sep_main" checkout -qb feat-sep
print -r -- "sep-feature" > "$sep_main/f.txt"
git -C "$sep_main" add f.txt
git -C "$sep_main" commit -qm "test: 機能追加"
sep_head="$(git -C "$sep_main" rev-parse HEAD)"
git -C "$sep_main" checkout -q develop
git -C "$sep_main" merge -q --no-ff feat-sep -m "test: マージ"
sep_merge="$(git -C "$sep_main" rev-parse HEAD)"
git -C "$sep_main" push -q origin develop feat-sep
git -C "$sep_main" worktree add -q "$sep_feat" feat-sep
lanes_test_assert_repo "$sep_feat"
install_venv_python "$sep_main"
install_venv_python "$sep_feat"

m9c1="$T/mark-sep-nomain"; c9c1="$T/cand-sep-nomain"; rm -f -- "$m9c1" "$c9c1"; rc=0
( cd "$T" && FAKE_HEAD_SHA="$sep_head" FAKE_MERGE_SHA="$sep_merge" \
    PATH="$sep_main/.venv/bin:$sep_feat/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9c1" FAKE_CAND_MARK="$c9c1" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$sep_feat" --repo fixture/repo --no-deps --label qa-sep ) > "$T/sep-nomain.out" 2>&1 || rc=$?
if [[ $rc -eq 2 && ! -e "$m9c1" && ! -e "$c9c1" ]] && grep -q -- '--main-checkout' "$T/sep-nomain.out" 2>/dev/null; then
  ok "after-develop-merge.sh（--separate-git-dir・--main-checkout 省略）: Python を選ぶ前に exit 2 で止まり --main-checkout を案内する"
else
  ng "after-develop-merge.sh（--separate-git-dir・--main-checkout 省略）: rc=${rc} venv_mark=$([[ -e "$m9c1" ]] && echo yes || echo no) cand_mark=$([[ -e "$c9c1" ]] && echo yes || echo no)"
fi

m9c2="$T/mark-sep-withmain"; rm -f -- "$m9c2"; rc=0
( cd "$T" && FAKE_HEAD_SHA="$sep_head" FAKE_MERGE_SHA="$sep_merge" \
    PATH="$sep_main/.venv/bin:$sep_feat/.venv/bin:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9c2" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$sep_feat" --main-checkout "$sep_main" --repo fixture/repo --no-deps --label qa-sep-ok ) > "$T/sep-withmain.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m9c2" ]] && grep -q 'PR: 11 /' "$T/sep-withmain.out" 2>/dev/null; then
  ok "after-develop-merge.sh（--separate-git-dir・--main-checkout 指定）: 本体の .venv/bin/python3 を一度も起動せず計画表示まで進む"
else
  ng "after-develop-merge.sh（--separate-git-dir・--main-checkout 指定）: rc=${rc} venv_mark=$([[ -e "$m9c2" ]] && echo yes || echo no)"
fi

bare_case="$T/bare-case"
bare_hub="$bare_case/hub.git"
bare_wt="$bare_case/bfeat"
mkdir -p "$bare_case"
git init -q --bare "$bare_hub"
git -C "$sep_main" push -q "$bare_hub" develop feat-sep
git -C "$bare_hub" worktree add -q "$bare_wt" feat-sep
lanes_test_assert_repo "$bare_wt"
install_venv_python "$bare_wt"
m9c3="$T/mark-bare-nomain"; c9c3="$T/cand-bare-nomain"; rm -f -- "$m9c3" "$c9c3"; rc=0
( cd "$T" && FAKE_HEAD_SHA="$sep_head" FAKE_MERGE_SHA="$sep_merge" \
    PATH="$bare_wt/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9c3" FAKE_CAND_MARK="$c9c3" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$bare_wt" --repo fixture/repo --no-deps --label qa-bare ) > "$T/bare-nomain.out" 2>&1 || rc=$?
if [[ $rc -eq 2 && ! -e "$m9c3" && ! -e "$c9c3" ]] && grep -q -- '--main-checkout' "$T/bare-nomain.out" 2>/dev/null; then
  ok "after-develop-merge.sh（bare リポジトリ派生 worktree・--main-checkout 省略）: Python を選ぶ前に exit 2 で止まり --main-checkout を案内する"
else
  ng "after-develop-merge.sh（bare リポジトリ派生 worktree・--main-checkout 省略）: rc=${rc} venv_mark=$([[ -e "$m9c3" ]] && echo yes || echo no) cand_mark=$([[ -e "$c9c3" ]] && echo yes || echo no)"
fi

# 9c-4. worktree list の先頭項目が不在、または別リポジトリ（--git-common-dir 不一致）のときも Python 選択前に止まり --main-checkout を案内する
WT_LIST_GIT_BIN="$T/wtlist-git-bin"
mkdir -p "$WT_LIST_GIT_BIN"
REAL_GIT_BIN="$(command -v git)"
cat > "$WT_LIST_GIT_BIN/git" <<SH
#!/bin/zsh -f
if [[ "\$*" == *"worktree list --porcelain"* ]]; then
  printf 'worktree %s\0HEAD %s\0branch refs/heads/develop\0\0' "\$FAKE_FIRST_WT" "\$FAKE_MERGE_SHA"
  exit 0
fi
exec ${(q)REAL_GIT_BIN} "\$@"
SH
chmod +x "$WT_LIST_GIT_BIN/git"

for bad_first_spec in "missing|$T/no-such-main-wt" "other-repo|$OTHER_REPO"; do
  bf_kind="${bad_first_spec%%|*}"
  bf_path="${bad_first_spec#*|}"
  m9c4="$T/mark-bf-${bf_kind}"; c9c4="$T/cand-bf-${bf_kind}"; rm -f -- "$m9c4" "$c9c4"; rc=0
  ( cd "$T" && FAKE_FIRST_WT="$bf_path" FAKE_HEAD_SHA="$sep_head" FAKE_MERGE_SHA="$sep_merge" \
      PATH="$WT_LIST_GIT_BIN:$sep_main/.venv/bin:$sep_feat/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" \
      FAKE_VENV_MARK="$m9c4" FAKE_CAND_MARK="$c9c4" \
      zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$sep_feat" --repo fixture/repo --no-deps --label "qa-bf-${bf_kind}" ) > "$T/bf-${bf_kind}.out" 2>&1 || rc=$?
  if [[ $rc -eq 2 && ! -e "$m9c4" && ! -e "$c9c4" ]] && grep -q -- '--main-checkout' "$T/bf-${bf_kind}.out" 2>/dev/null; then
    ok "after-develop-merge.sh（worktree list 先頭が ${bf_kind}）: Python を選ぶ前に exit 2 で止まり --main-checkout を案内する"
  else
    ng "after-develop-merge.sh（worktree list 先頭が ${bf_kind}）: rc=${rc} venv_mark=$([[ -e "$m9c4" ]] && echo yes || echo no) cand_mark=$([[ -e "$c9c4" ]] && echo yes || echo no)"
  fi
done

# ---- 9d. after-develop-merge.sh の --main-checkout 検証（P1 回帰: 通常配置の別 worktree・feature 自身・正しい本体・別置き配置）----
setup_merged_worktree "adm-main-check"
install_venv_python "$CASE_REPO"
mkdir -p "$CASE_REPO/sub"
CASE_WT_PEER="$T/adm-main-check/wt-peer"
git -C "$CASE_REPO" worktree add -q -b peer-adm-main "$CASE_WT_PEER" develop
lanes_test_assert_repo "$CASE_WT_PEER"
install_venv_python "$CASE_WT_PEER"

# 9d-1. 通常の配置で、別の作業ツリーを --main-checkout に渡すと Python を選ぶ前に止まる
m9d1="$T/mark-9d-peer"; c9d1="$T/cand-9d-peer"; rm -f -- "$m9d1" "$c9d1"; rc=0
( cd "$T" && PATH="$CASE_REPO/.venv/bin:$CASE_WT/.venv/bin:$CASE_WT_PEER/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9d1" FAKE_CAND_MARK="$c9d1" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --main-checkout "$CASE_WT_PEER" --repo fixture/repo --no-deps --label qa-9d-peer ) > "$T/9d-peer.out" 2>&1 || rc=$?
if [[ $rc -eq 2 && ! -e "$m9d1" && ! -e "$c9d1" && -d "$CASE_WT" ]]; then
  ok "after-develop-merge.sh（通常配置・別作業ツリーを --main-checkout に指定）: Python を選ぶ前に exit 2 で停止する"
else
  ng "after-develop-merge.sh（通常配置・別作業ツリーを --main-checkout に指定）: rc=${rc} venv=$([[ -e "$m9d1" ]] && echo yes || echo no) cand=$([[ -e "$c9d1" ]] && echo yes || echo no)"
fi

# 9d-2. 通常の配置で、feature 自身を --main-checkout に渡しても Python を選ぶ前に止まる
m9d2="$T/mark-9d-self"; c9d2="$T/cand-9d-self"; rm -f -- "$m9d2" "$c9d2"; rc=0
( cd "$T" && PATH="$CASE_REPO/.venv/bin:$CASE_WT/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9d2" FAKE_CAND_MARK="$c9d2" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --main-checkout "$CASE_WT" --repo fixture/repo --no-deps --label qa-9d-self ) > "$T/9d-self.out" 2>&1 || rc=$?
if [[ $rc -eq 2 && ! -e "$m9d2" && ! -e "$c9d2" && -d "$CASE_WT" ]]; then
  ok "after-develop-merge.sh（通常配置・feature 自身を --main-checkout に指定）: Python を選ぶ前に exit 2 で停止する"
else
  ng "after-develop-merge.sh（通常配置・feature 自身を --main-checkout に指定）: rc=${rc} venv=$([[ -e "$m9d2" ]] && echo yes || echo no) cand=$([[ -e "$c9d2" ]] && echo yes || echo no)"
fi

# 9d-3. 通常の配置で、正しい本体（およびそのサブフォルダ）を --main-checkout に渡すと進む
m9d3="$T/mark-9d-right"; rm -f -- "$m9d3"; rc=0
( cd "$T" && PATH="$CASE_REPO/.venv/bin:$CASE_WT/.venv/bin:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9d3" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --main-checkout "$CASE_REPO/sub" --repo fixture/repo --no-deps --label qa-9d-right ) > "$T/9d-right.out" 2>&1 || rc=$?
if [[ $rc -eq 0 && ! -e "$m9d3" ]] && grep -q 'PR: 11 /' "$T/9d-right.out" 2>/dev/null; then
  ok "after-develop-merge.sh（通常配置・正しい本体を --main-checkout に指定）: 本体の .venv/bin/python3 を起動せず計画表示まで進む"
else
  ng "after-develop-merge.sh（通常配置・正しい本体を --main-checkout に指定）: rc=${rc} venv=$([[ -e "$m9d3" ]] && echo yes || echo no)"
fi

# 9d-4. 管理フォルダを別に置いた配置（--separate-git-dir）で feature 自身を --main-checkout に渡すと止まり、正しい本体を渡すと計画表示まで進む
m9d4s="$T/mark-9d-sep-self"; c9d4s="$T/cand-9d-sep-self"; rm -f -- "$m9d4s" "$c9d4s"; rc=0
( cd "$T" && FAKE_HEAD_SHA="$sep_head" FAKE_MERGE_SHA="$sep_merge" \
    PATH="$sep_main/.venv/bin:$sep_feat/.venv/bin:$CAND_BIN:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9d4s" FAKE_CAND_MARK="$c9d4s" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$sep_feat" --main-checkout "$sep_feat" --repo fixture/repo --no-deps --label qa-9d-sep-self ) > "$T/9d-sep-self.out" 2>&1 || rc=$?
m9d4o="$T/mark-9d-sep-ok"; rm -f -- "$m9d4o"; rc_sep_ok=0
( cd "$T" && FAKE_HEAD_SHA="$sep_head" FAKE_MERGE_SHA="$sep_merge" \
    PATH="$sep_main/.venv/bin:$sep_feat/.venv/bin:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m9d4o" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$sep_feat" --main-checkout "$sep_main" --repo fixture/repo --no-deps --label qa-9d-sep-ok ) > "$T/9d-sep-ok.out" 2>&1 || rc_sep_ok=$?
if [[ $rc -eq 2 && ! -e "$m9d4s" && ! -e "$c9d4s" && $rc_sep_ok -eq 0 && ! -e "$m9d4o" ]] \
   && grep -q 'PR: 11 /' "$T/9d-sep-ok.out" 2>/dev/null; then
  ok "after-develop-merge.sh（--separate-git-dir・--main-checkout 検証）: feature 自身は Python 選択前に拒否し、正しい本体では計画表示まで進む"
else
  ng "after-develop-merge.sh（--separate-git-dir・--main-checkout 検証）: rc_self=${rc} rc_ok=${rc_sep_ok} venv_self=$([[ -e "$m9d4s" ]] && echo yes || echo no) cand_self=$([[ -e "$c9d4s" ]] && echo yes || echo no)"
fi

# ---- 10. 切り離して起動する QA（LANES_DETACH_QA=1）で子の完了記録（期待する EXIT: と VERDICT: の両方）まで待って偽 python3 の印が無いことを確認 ----
wait_for_qa_done() {
  local df="$1" max_sec="${2:-30}" want_exit="0" want_verdict="VERDICT: CLEAN"
  if (( ! have_ps )); then
    want_exit="3"
    want_verdict="VERDICT: NONE"
  fi
  local deadline=$(( SECONDS + max_sec ))
  while (( SECONDS < deadline )); do
    if [[ -s "$df" ]] \
       && grep -qx "EXIT:${want_exit}" "$df" 2>/dev/null \
       && grep -qxF "$want_verdict" "$df" 2>/dev/null; then
      return 0
    fi
    sleep 0.1
  done
  return 1
}

# 10-0. 待機関数の単体確認: 1 行だけの途中書き込みや想定外の EXIT:2 では戻らず上限秒数超過で失敗すること
partial_done="$T/partial.done"
bad_exit_done="$T/bad-exit.done"
print -r -- "EXIT:0" > "$partial_done"
printf 'EXIT:2\nVERDICT: NONE\n' > "$bad_exit_done"
if ! wait_for_qa_done "$partial_done" 1 && ! wait_for_qa_done "$bad_exit_done" 1; then
  ok "wait_for_qa_done: 途中書き込み（VERDICT 欠落）や想定外の EXIT:2 では成功扱いせず上限超過で赤にする"
else
  ng "wait_for_qa_done: 不完全な .done または想定外の EXIT:2 を成功扱いした"
fi

# 10a. 本体 checkout 指定 + LANES_DETACH_QA=1
setup_merged_worktree "after-detach-main"
install_venv_python "$CASE_REPO"
export FAKE_HEAD_SHA="$FAKE_MERGE_SHA"
m10a="$T/mark-detach-main"; pm10a="$T/pypath-detach-main"; rc=0
( cd "$T" && LANES_DETACH_QA=1 run_with_venv_path "$CASE_REPO" "$m10a" "$pm10a" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_REPO" --repo fixture/repo --apply --no-deps --label qa-detach-main ) > "$T/detach-main.out" 2>&1 || rc=$?
detach_main_qa="$LANES_SCRATCH_ROOT/repo/qa-detach-main-checkout"
if [[ $rc -eq 0 ]] && grep -q 'QA 起動要求 pid=' "$T/detach-main.out" 2>/dev/null \
   && wait_for_qa_done "$detach_main_qa/logs/qa-detach-main.done" \
   && [[ ! -e "$m10a" && ! -e "$pm10a" ]]; then
  ok "after-develop-merge.sh（本体指定 + LANES_DETACH_QA=1）: 切り離した QA の EXIT/VERDICT 記録完了まで本体の .venv/bin/python3 を一度も起動しない"
else
  ng "after-develop-merge.sh（本体指定 + LANES_DETACH_QA=1）: rc=${rc} done=$([[ -s "$detach_main_qa/logs/qa-detach-main.done" ]] && echo yes || echo no) venv_mark=$([[ -e "$m10a" ]] && echo yes || echo no)"
fi

# 10b. 別 feature 指定 + 本体 .venv/bin が PATH 先頭 + LANES_DETACH_QA=1
setup_merged_worktree "after-detach-feat"
install_venv_python "$CASE_REPO"
m10b="$T/mark-detach-feat"; pm10b="$T/pypath-detach-feat"; rc=0
( cd "$T" && LANES_DETACH_QA=1 PATH="$CASE_REPO/.venv/bin:$CASE_WT/.venv/bin:$STUBS:$BASE_PATH" \
    FAKE_VENV_MARK="$m10b" FAKE_PYPATH_MARK="$pm10b" PYTHONPATH="$POISON_PYPATH" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --apply --no-deps --label qa-detach-feat ) > "$T/detach-feat.out" 2>&1 || rc=$?
detach_feat_qa="$LANES_SCRATCH_ROOT/repo/qa-detach-feat-checkout"
if [[ $rc -eq 0 ]] && grep -q 'QA 起動要求 pid=' "$T/detach-feat.out" 2>/dev/null \
   && wait_for_qa_done "$detach_feat_qa/logs/qa-detach-feat.done" \
   && [[ ! -e "$m10b" && ! -e "$pm10b" ]]; then
  ok "after-develop-merge.sh（別 feature 指定 + 本体 .venv/bin + LANES_DETACH_QA=1）: 切り離した QA の EXIT/VERDICT 記録完了まで偽 python3 を起動しない"
else
  ng "after-develop-merge.sh（別 feature 指定 + 本体 .venv/bin + LANES_DETACH_QA=1）: rc=${rc} done=$([[ -s "$detach_feat_qa/logs/qa-detach-feat.done" ]] && echo yes || echo no) venv_mark=$([[ -e "$m10b" ]] && echo yes || echo no)"
fi

# 10c. 逆検証: detach-run.sh 呼び出しから LANES_PY_FIXED の引き継ぎを外すと、切り離した QA で本体の .venv/bin/python3 が起動して印が残る
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,lanes-roles.sh,review-dedup.zsh,detach-run.sh,run-qa.sh,after-develop-merge.sh,cleanup-after-merge.sh} "$MUT_DIR/"
"$REAL_PY" -I -X utf8 - "$MUT_DIR/after-develop-merge.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
old = 'LANES_PY_FIXED="$LANES_PY" "$SCRIPT_DIR/detach-run.sh"'
assert old in src, "detach-run LANES_PY_FIXED forwarding not found"
p.write_text(src.replace(old, '"$SCRIPT_DIR/detach-run.sh"', 1), encoding="utf-8")
PY
setup_merged_worktree "mut-detach"
install_venv_python "$CASE_REPO"
export FAKE_HEAD_SHA="$FAKE_MERGE_SHA"
m10m="$T/mark-mut-detach"; rm -f -- "$m10m"
mut_detach_rc=0
( cd "$T" && env -u PYTHONPATH LANES_DETACH_QA=1 PATH="$CASE_REPO/.venv/bin:$STUBS:$BASE_PATH" FAKE_VENV_MARK="$m10m" \
    zsh -f "$MUT_DIR/after-develop-merge.sh" "$CASE_REPO" --repo fixture/repo --apply --no-deps --label qa-mut-detach ) > "$T/mut-detach.out" 2>&1 || mut_detach_rc=$?
wait_10c=0
wait_for_qa_done "$LANES_SCRATCH_ROOT/repo/qa-mut-detach-checkout/logs/qa-mut-detach.done" && wait_10c=1
cp "$SOURCE_DIR/after-develop-merge.sh" "$MUT_DIR/after-develop-merge.sh"
if [[ $mut_detach_rc -eq 0 && $wait_10c -eq 1 && -s "$m10m" ]]; then
  ok "逆検証（LANES_DETACH_QA=1 引き継ぎ）: detach-run.sh への LANES_PY_FIXED を外すと切り離し QA 完了後に本体の偽 python3 の印を検出できる"
else
  ng "逆検証（LANES_DETACH_QA=1 引き継ぎ）: rc=${mut_detach_rc} wait_ok=${wait_10c} mark=$([[ -s "$m10m" ]] && echo yes || echo no)"
fi

# ---- 11. 非 UTF-8 ロケール（LC_ALL=C・利用可能なら ja_JP.eucJP）での日本語題名・URL・出力と文字読み取り誤りの停止 ----
LOCALE_PY="$REAL_PY"
if [[ -x /Library/Developer/CommandLineTools/usr/bin/python3 ]]; then
  LOCALE_PY="/Library/Developer/CommandLineTools/usr/bin/python3"
fi
LOCALE_PY_BIN="$T/locale-py-bin"
mkdir -p "$LOCALE_PY_BIN"
ln -sf "$LOCALE_PY" "$LOCALE_PY_BIN/python3"

avail_locales="$(locale -a 2>/dev/null || true)"
typeset -a test_locales
test_locales=("C")
if grep -qx 'ja_JP.eucJP' <<< "$avail_locales"; then
  test_locales+=("ja_JP.eucJP")
else
  print -r -- "NOTE: ja_JP.eucJP ロケールがこの環境に無いため ja_JP.eucJP のケースは対象外（LC_ALL=C のみ実行）"
fi

JP_TITLE="日本語のPR題名 — 文字コード検証"
JP_URL="https://example.com/プレビュー/画面確認"
for loc in "${test_locales[@]}"; do
  loc_tag="${loc//[^A-Za-z0-9]/_}"
  # 11a. after-develop-merge.sh（1 段目 gh api ヒットと 2 段目 gh pr list 予備検索の両方で日本語題名を保持）
  for api_hit in 1 0; do
    setup_merged_worktree "loc-after-${loc_tag}-${api_hit}"
    rc=0
    ( cd "$T" && unset LANES_DETACH_QA && LC_ALL="$loc" PYTHONIOENCODING=utf-8 \
        FAKE_PR_TITLE="$JP_TITLE" FAKE_PR_URL="https://example.com/pull/11" FAKE_GH_API_HIT="$api_hit" \
        PATH="$CASE_WT/.venv/bin:$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
        zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --apply --no-deps --label "qa-loc-${loc_tag}-${api_hit}" ) > "$T/loc-after-${loc_tag}-${api_hit}.out" 2>&1 || rc=$?
    loc_qa="$LANES_SCRATCH_ROOT/repo/qa-loc-${loc_tag}-${api_hit}-checkout"
    if grep -q 'PR: 11 /' "$T/loc-after-${loc_tag}-${api_hit}.out" 2>/dev/null \
       && grep -qF -- "- PR: #11 — ${JP_TITLE}" "$loc_qa/logs/qa-case.md" 2>/dev/null \
       && { (( have_ps )) && [[ $rc -eq 0 ]] || { (( ! have_ps )) && [[ $rc -eq 3 ]]; }; }; then
      ok "after-develop-merge.sh（LC_ALL=${loc} / api_hit=${api_hit}）: 日本語 PR 題名が化けず未特定にならない"
    else
      ng "after-develop-merge.sh（LC_ALL=${loc} / api_hit=${api_hit}）: rc=${rc} PR 題名が一致しない"
    fi
  done

  # 11b. prepare-screen-qa.sh（日本語 origin と日本語 URL が UTF-8 のまま出力される）
  setup_merged_worktree "loc-screen-${loc_tag}"
  git -C "$CASE_WT" remote set-url origin "https://user_p:tok_p@example.com/組織/アプリ名.git?secret=1"
  rc=0
  LC_ALL="$loc" PATH="$CASE_WT/.venv/bin:$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
    zsh -f "$SOURCE_DIR/prepare-screen-qa.sh" "$CASE_WT" "sqa-${loc_tag}" --url "https://user_p:tok_p@example.com/プレビュー/画面確認?q=1#f" > "$T/loc-screen-${loc_tag}.out" 2>&1 || rc=$?
  if [[ $rc -eq 0 ]] \
     && grep -qxF "preview=${JP_URL}" "$CASE_WT/logs/sqa-${loc_tag}.meta.txt" 2>/dev/null \
     && grep -qxF "project=example.com/組織/アプリ名" "$CASE_WT/logs/sqa-${loc_tag}.meta.txt" 2>/dev/null; then
    ok "prepare-screen-qa.sh（LC_ALL=${loc}）: 日本語の origin と URL が UTF-8 のまま出力される"
  else
    ng "prepare-screen-qa.sh（LC_ALL=${loc}）: rc=${rc} meta の UTF-8 出力が一致しない"
  fi

  # 11c. cleanup-after-merge.sh（stop_scratch_pg の日本語エラー出力と日本語パスを含む guard_key 計算が UTF-8 で動く）
  setup_merged_worktree "loc-clean-${loc_tag}"
  mkdir -p "$CASE_WT/logs/pg"
  printf 'bad-pid\n' > "$CASE_WT/logs/pg/postmaster.pid"
  rc=0
  ( cd "$T" && LC_ALL="$loc" PATH="$CASE_WT/.venv/bin:$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
      zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT" ) > "$T/loc-clean-${loc_tag}.out" 2>&1 || rc=$?
  if [[ $rc -eq 7 ]] && grep -qF 'PostgreSQL の実体または停止を確認できない' "$T/loc-clean-${loc_tag}.out" 2>/dev/null; then
    ok "cleanup-after-merge.sh（LC_ALL=${loc}）: stop_scratch_pg の日本語出力が UTF-8 のまま出る"
  else
    ng "cleanup-after-merge.sh（LC_ALL=${loc}）: rc=${rc} UTF-8 日本語メッセージが出ない"
  fi

  # 11d. run-qa.sh の変更一覧（前後スナップショット比較）に日本語ファイル名が出る経路で UTF-8 出力を保持すること
  if [[ ! -x "${QA_TOUCH_BIN:-}/shasum" ]]; then
    QA_TOUCH_BIN="$T/qa-touch-bin"
    mkdir -p "$QA_TOUCH_BIN"
    cat > "$QA_TOUCH_BIN/shasum" <<'SH'
#!/bin/zsh -f
if [[ -n "${FAKE_QA_MID_TOUCH:-}" && ! -e "$FAKE_QA_MID_TOUCH" ]]; then
  print -r -- "touched" > "$FAKE_QA_MID_TOUCH"
fi
exec /usr/bin/shasum "$@"
SH
    chmod +x "$QA_TOUCH_BIN/shasum"
  fi
  setup_merged_worktree "loc-qa-diff-${loc_tag}"
  jp_changed_name="日本語の変更ファイル.txt"
  rc=0
  ( cd "$T" && LC_ALL="$loc" FAKE_QA_MID_TOUCH="$CASE_WT/$jp_changed_name" \
      PATH="$CASE_WT/.venv/bin:$QA_TOUCH_BIN:$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
      zsh -f "$SOURCE_DIR/run-qa.sh" "$CASE_WT" "$PROMPT_FILE" "qa-diff-${loc_tag}" ) > "$T/loc-qa-diff-${loc_tag}.out" 2>&1 || rc=$?
  qa_ev="$CASE_WT/logs/qa-diff-${loc_tag}.evidence.md"
  if [[ -f "$qa_ev" ]] \
     && { (( have_ps )) && [[ $rc -eq 4 ]] || { (( ! have_ps )) && [[ $rc -eq 3 ]]; }; } \
     && "$REAL_PY" -I -X utf8 -c 'import pathlib, sys; sys.exit(0 if ("  内容変更: \"" + sys.argv[2] + "\"\n").encode("utf-8") in pathlib.Path(sys.argv[1]).read_bytes() else 1)' "$qa_ev" "$jp_changed_name"; then
    ok "run-qa.sh（LC_ALL=${loc} / 変更一覧）: 日本語ファイル名の変更一覧が UTF-8 で出力される"
  else
    ng "run-qa.sh（LC_ALL=${loc} / 変更一覧）: rc=${rc} 証跡の UTF-8 変更一覧が一致しない"
  fi
done

# 11d-mut. 逆検証: run-qa.sh の変更一覧比較だけ -X utf8 を外すと、非 UTF-8 エンコーディングの Python 環境（ja_JP.eucJP）で UTF-8 照合が赤になる
if (( ${test_locales[(Ie)ja_JP.eucJP]} )) \
   && [[ "$(LC_ALL=ja_JP.eucJP "$LOCALE_PY" -I -c 'import sys; print(sys.stdout.encoding.lower())' 2>/dev/null || true)" != "utf-8" ]]; then
  cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,lanes-roles.sh,review-dedup.zsh,run-qa.sh} "$MUT_DIR/"
  "$REAL_PY" -I -X utf8 - "$MUT_DIR/run-qa.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
old = 'touched="$("$LANES_PY" -I -X utf8 - "$before" "$after" <<\'COMPARE\''
new = 'touched="$("$LANES_PY" -I - "$before" "$after" <<\'COMPARE\''
assert old in src, "run-qa COMPARE -X utf8 call not found"
p.write_text(src.replace(old, new, 1), encoding="utf-8")
PY
  setup_merged_worktree "mut-qa-diff-euc"
  ( cd "$T" && LC_ALL=ja_JP.eucJP FAKE_QA_MID_TOUCH="$CASE_WT/日本語の変更ファイル.txt" \
      PATH="$QA_TOUCH_BIN:$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
      zsh -f "$MUT_DIR/run-qa.sh" "$CASE_WT" "$PROMPT_FILE" qa-mut-euc ) > "$T/mut-qa-euc.out" 2>&1 || true
  cp "$SOURCE_DIR/run-qa.sh" "$MUT_DIR/run-qa.sh"
  mut_qa_ev="$CASE_WT/logs/qa-mut-euc.evidence.md"
  if [[ -f "$mut_qa_ev" ]] \
     && ! "$REAL_PY" -I -X utf8 -c 'import pathlib, sys; sys.exit(0 if "  内容変更: \"日本語の変更ファイル.txt\"\n".encode("utf-8") in pathlib.Path(sys.argv[1]).read_bytes() else 1)' "$mut_qa_ev"; then
    ok "逆検証（run-qa.sh 変更一覧 -X utf8）: 比較呼び出しの -X utf8 を外すと ja_JP.eucJP で文字化けを赤として検出できる"
  else
    ng "逆検証（run-qa.sh 変更一覧 -X utf8）: -X utf8 を外しても UTF-8 と一致した"
  fi
fi

# 11e. PR 情報の文字読み取り誤り（1 段目 gh api と 2 段目 gh pr list 予備検索の両方）で決まった文字コードエラー（exit 2）で止まること
setup_merged_worktree "bad-utf8-pr-api"
rc=0
( cd "$T" && unset LANES_DETACH_QA && FAKE_GH_BAD_PY="$REAL_PY" FAKE_GH_API_BAD_UTF8=1 \
    PATH="$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --no-deps --label qa-bad-utf8-api ) > "$T/bad-utf8-pr-api.out" 2>&1 || rc=$?
if [[ $rc -eq 2 ]] \
   && grep -qF 'PR 情報の文字コード（UTF-8）を読み取れない' "$T/bad-utf8-pr-api.out" 2>/dev/null \
   && ! grep -q 'PR: 未特定' "$T/bad-utf8-pr-api.out" 2>/dev/null; then
  ok "after-develop-merge.sh（1 段目 gh api 不正 UTF-8 入力）: 文字コードエラーの固定文言と exit 2 で停止する"
else
  ng "after-develop-merge.sh（1 段目 gh api 不正 UTF-8 入力）: rc=${rc} 期待する文字コードエラー停止にならない"
fi

setup_merged_worktree "bad-utf8-pr-list"
rc=0
( cd "$T" && unset LANES_DETACH_QA && FAKE_GH_BAD_PY="$REAL_PY" FAKE_GH_LIST_BAD_UTF8=1 \
    PATH="$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
    zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --no-deps --label qa-bad-utf8-list ) > "$T/bad-utf8-pr-list.out" 2>&1 || rc=$?
if [[ $rc -eq 2 ]] \
   && grep -qF 'PR 情報の文字コード（UTF-8）を読み取れない' "$T/bad-utf8-pr-list.out" 2>/dev/null \
   && ! grep -q 'PR: 未特定' "$T/bad-utf8-pr-list.out" 2>/dev/null; then
  ok "after-develop-merge.sh（1 段目空配列 + 2 段目 gh pr list 予備検索のみ不正 UTF-8 入力）: 文字コードエラーの固定文言と exit 2 で停止する"
else
  ng "after-develop-merge.sh（2 段目 gh pr list 予備検索のみ不正 UTF-8 入力）: rc=${rc} 期待する文字コードエラー停止にならない"
fi

# 11e-mut. 逆検証: 予備検索（2 段目）の文字コードエラー処理だけを旧来の無視（sys.exit(0)）に戻すと赤になること
cp "$SOURCE_DIR"/{_common.sh,_strip-env.zsh,lanes.env,lanes-roles.sh,after-develop-merge.sh} "$MUT_DIR/"
"$REAL_PY" -I -X utf8 - "$MUT_DIR/after-develop-merge.sh" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
anchor = src.index("gh pr list")
needle = "except UnicodeError: sys.exit(1)"
idx = src.find(needle, anchor)
assert idx != -1, "fallback UnicodeError handler not found"
mut = src[:idx] + "except UnicodeError: sys.exit(0)" + src[idx + len(needle):]
p.write_text(mut, encoding="utf-8")
PY
setup_merged_worktree "mut-bad-utf8-list"
mut_pr_rc=0
( cd "$T" && unset LANES_DETACH_QA && FAKE_GH_BAD_PY="$REAL_PY" FAKE_GH_LIST_BAD_UTF8=1 \
    PATH="$LOCALE_PY_BIN:$STUBS:$BASE_PATH" \
    zsh -f "$MUT_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --no-deps --label qa-mut-bad-list ) > "$T/mut-bad-utf8-list.out" 2>&1 || mut_pr_rc=$?
cp "$SOURCE_DIR/after-develop-merge.sh" "$MUT_DIR/after-develop-merge.sh"
if [[ $mut_pr_rc -eq 0 ]] && grep -q 'PR: 未特定' "$T/mut-bad-utf8-list.out" 2>/dev/null; then
  ok "逆検証（PR 予備検索の文字コードエラー）: 2 段目だけエラー処理を戻すと未特定へ素通りし、上の検査が赤になることを確認"
else
  ng "逆検証（PR 予備検索の文字コードエラー）: mut_rc=${mut_pr_rc}"
fi

# ---- 12. 一度選んだら選び直さないこと（実体確認プローブ起動回数 = 1・新しい最上位に含まれる固定済み LANES_PY は停止）----
PROBE_BIN="$T/probe-count-bin"
mkdir -p "$PROBE_BIN"
cat > "$PROBE_BIN/python3" <<SH
#!/bin/zsh -f
if [[ -n "\${FAKE_PROBE_LOG:-}" ]]; then
  print -r -- "probe:\$*" >> "\$FAKE_PROBE_LOG"
fi
exec ${(q)REAL_PY} "\$@"
SH
chmod +x "$PROBE_BIN/python3"

check_probe_once() {
  local title="$1" plog="$2"; shift 2
  rm -f -- "$plog"
  local rc=0 cnt=0
  ( cd "$T" && env -u LANES_PY_FIXED -u LANES_DETACH_QA FAKE_PROBE_LOG="$plog" "$@" ) > "$T/probe-${title}.out" 2>&1 || rc=$?
  [[ -f "$plog" ]] && cnt="$(wc -l < "$plog" | tr -d ' ')"
  if [[ "$cnt" == "1" ]]; then
    ok "再選択なし（${title}）: Python 実体確認プローブの起動がちょうど 1 回（rc=${rc}）"
  else
    ng "再選択なし（${title}）: Python 実体確認プローブの起動が ${cnt} 回（期待 1 回、rc=${rc}）"
  fi
}

setup_merged_worktree "once-claude"
check_probe_once "run-claude.sh" "$T/probe-claude.log" \
  PATH="$CASE_WT/.venv/bin:$PROBE_BIN:$STUBS:$BASE_PATH" zsh -f "$SOURCE_DIR/run-claude.sh" "$CASE_WT" "$PROMPT_FILE" once-c

setup_merged_worktree "once-codex"
check_probe_once "run-codex.sh" "$T/probe-codex.log" \
  PATH="$CASE_WT/.venv/bin:$PROBE_BIN:$STUBS:$BASE_PATH" zsh -f "$SOURCE_DIR/run-codex.sh" "$CASE_WT" "$PROMPT_FILE" once-x --dry-run

setup_merged_worktree "once-qa"
check_probe_once "run-qa.sh" "$T/probe-qa.log" \
  PATH="$CASE_WT/.venv/bin:$PROBE_BIN:$STUBS:$BASE_PATH" zsh -f "$SOURCE_DIR/run-qa.sh" "$CASE_WT" "$PROMPT_FILE" once-q --dry-run

setup_merged_worktree "once-screen"
check_probe_once "prepare-screen-qa.sh" "$T/probe-screen.log" \
  PATH="$CASE_WT/.venv/bin:$PROBE_BIN:$STUBS:$BASE_PATH" zsh -f "$SOURCE_DIR/prepare-screen-qa.sh" "$CASE_WT" once-s --url "https://example.com/p"

setup_merged_worktree "once-clean"
check_probe_once "cleanup-after-merge.sh" "$T/probe-clean.log" \
  PATH="$CASE_WT/.venv/bin:$PROBE_BIN:$STUBS:$BASE_PATH" zsh -f "$SOURCE_DIR/cleanup-after-merge.sh" "$CASE_WT"

setup_merged_worktree "once-after"
check_probe_once "after-develop-merge.sh" "$T/probe-after.log" \
  PATH="$CASE_WT/.venv/bin:$PROBE_BIN:$STUBS:$BASE_PATH" zsh -f "$SOURCE_DIR/after-develop-merge.sh" "$CASE_WT" --repo fixture/repo --apply --no-deps --label once-qa

# 12b. 一度固定した LANES_PY が、後から渡された新しい最上位の中にあるときは、後ろの候補へ選び直さずに止める
mkdir -p "$T/recheck-wt1" "$T/recheck-wt2/bin" "$T/recheck-fallback"
git init -q "$T/recheck-wt1"
git init -q "$T/recheck-wt2"
lanes_test_assert_repo "$T/recheck-wt1"
lanes_test_assert_repo "$T/recheck-wt2"
ln -sf "$REAL_PY" "$T/recheck-fallback/python3"
cat > "$T/recheck-wt2/bin/python3" <<SH
#!/bin/zsh -f
if [[ "\${1:-}" == "-I" && "\${2:-}" == "-c" ]]; then
  print -r -- ${(q)T}/recheck-wt2/bin/python3
  exit 0
fi
exec ${(q)REAL_PY} "\$@"
SH
chmod +x "$T/recheck-wt2/bin/python3"
rc=0
recheck_out="$(zsh -fc '
  set -euo pipefail
  LANES_DIR="$1"; source "$LANES_DIR/_common.sh"
  path=("$3/bin" "$4")
  lanes_python_require "$2"
  print -r -- "first=$LANES_PY"
  lanes_python_require "$3"
  print -r -- "second=$LANES_PY"
' _ "$SOURCE_DIR" "$T/recheck-wt1" "$T/recheck-wt2" "$T/recheck-fallback" 2>&1)" || rc=$?
if [[ $rc -eq 2 && "$recheck_out" == *"first=${T}/recheck-wt2/bin/python3"* && "$recheck_out" != *"second="* ]]; then
  ok "lanes_python_require（再呼び出し）: 固定済みの LANES_PY が新しい最上位の中にあれば選び直さず exit 2 で停止する"
else
  ng "lanes_python_require（再呼び出し）: rc=${rc} out=[${recheck_out}]"
fi

if (( ! have_ps )); then
  print -r -- "LANES_PARTIAL: 端末サンドボックス内で /bin/ps が制限されているため、子の監督役（lanes_start_child）の終了コード 0 確認は省略（--verify と selftest.sh で実行）"
fi
print -r -- "---- ${pass} passed, ${fail} failed"
[[ $fail -eq 0 ]]
