#!/bin/zsh -f
# テストを直接回したときに、利用者の設定ファイル（lanes.conf）と呼び出し元の設定環境変数を持ち込まないことのテスト（Issue #25）。
# 実行: zsh -f lanes/tests/test-conf-isolate.sh
# 確かめること:
#   1. 対照（守りが無い場合）: XDG_CONFIG_HOME に作り物の lanes.conf を置き LANES_CONF を未設定にすると、
#      隔離なしでは設定ファイルが読まれ、未設定を試す chk-run.sh や prepare-screen-qa.sh の結果が変わる（守りを外すと赤になる根拠）
#   2. zsh -f と bash の両方で、lanes_test_conf_isolate が HOME を変えずに XDG_CONFIG_HOME・HOME/.config・呼び出し元の LANES_CONF の
#      設定ファイルをすべて遮断し、chk-run.sh・prepare-screen-qa.sh・vercel_autoredeploy.py・review-dedup.zsh が既定値で動くこと
#   3. 呼び出し元の設定・CLI・認証・状態の環境変数を外し、selftest.sh や親テストが渡す制御用の例外（LANES_SCRATCH・LANES_TEST_*・
#      LANES_PRIVATE_DENYLIST・LANES_LINT_STRICT・LANES_LINT_KIT、および --keep-tools 時の LANES_TOOLS）を残し、
#      LANES_NOTIFY=0 と偽 CLI（CLAUDE_BIN / CODEX_BIN / GEMINI_BIN）を設定すること。不明な引数は exit 2
#   4. 外す変数の一覧を _git-isolate.sh の 1 か所で管理し selftest.sh も同じ関数を使うこと。
#      lanes/tests/test-*.sh の全本が lanes_test_conf_isolate を呼び、「# selftest: 構成ごと」の有無と --keep-tools が一致すること
#   5. 作り物の設定ファイルを XDG_CONFIG_HOME（LANES_CONF 未設定）に置き、呼び出し元の設定環境変数も汚した状態で、
#      直したテストを直接回して緑になること（設定ファイルが 1 度も読まれないことも印で確かめる）
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_git_isolate; lanes_test_conf_isolate
LANES_DIR="${0:A:h:h}"
KIT="${LANES_DIR:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 -- 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-conf-isolate.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# 作り物の設定ファイル（読まれたら CONF_ISOLATE_LEAK に印を作り、各テストが壊れる値を入れる）
mkdir -p "$T/xdg/lanewright" "$T/h/.config/lanewright" "$T/wt" "$T/out"
write_fake_conf() {
  cat > "$1" <<'EOF'
[[ -z "${CONF_ISOLATE_LEAK:-}" ]] || : > "$CONF_ISOLATE_LEAK"
LANES_TOOLS="${LANES_TOOLS:-claude}"
LANES_COMMANDER="${LANES_COMMANDER:-claude}"
LANES_BASE_BRANCH="${LANES_BASE_BRANCH:-custom-main}"
LANES_CHECK_CMD="${LANES_CHECK_CMD:-false}"
LANES_SCREEN_QA_MAP="${LANES_SCREEN_QA_MAP:-owner/my-app|https://fake.example.com|qa.md}"
LANES_VERCEL_PROJECT="${LANES_VERCEL_PROJECT:-fake-project}"
LANES_VERCEL_SCOPE="${LANES_VERCEL_SCOPE:-fake-scope}"
LANES_REVIEW_REUSE_CHECKS="${LANES_REVIEW_REUSE_CHECKS:-0}"
LANES_REVIEW_REQUIRE_CHECKS="${LANES_REVIEW_REQUIRE_CHECKS:-1}"
LANES_REVIEW_MAX_ROUNDS="${LANES_REVIEW_MAX_ROUNDS:-9}"
LANES_STALL_MINUTES="${LANES_STALL_MINUTES:-999}"
LANES_CHECK_INTERVAL_MIN="${LANES_CHECK_INTERVAL_MIN:-60}"
CLAUDE_MODEL="${CLAUDE_MODEL:-fake-model}"
CLAUDE_EFFORT="${CLAUDE_EFFORT-low}"
EOF
}
write_fake_conf "$T/xdg/lanewright/lanes.conf"
write_fake_conf "$T/h/.config/lanewright/lanes.conf"
write_fake_conf "$T/caller.conf"

git -C "$T/wt" init -q -b main; lanes_test_assert_repo "$T/wt"
git -C "$T/wt" config user.name "Test User"
git -C "$T/wt" config user.email "you@example.com"
git -C "$T/wt" -c commit.gpgSign=false commit --allow-empty -qm "test: 初期化"
git -C "$T/wt" remote add origin "https://example.com/owner/my-app.git"

# ---- 1. 対照: 隔離が無ければ XDG_CONFIG_HOME の設定ファイルを読んで結果が変わる（作り物の設定ファイルが効くことの確認）----
leak="$T/leak-control"
rm -f -- "$leak"
rc=0
out="$(env -u LANES_CONF -u LANES_CHECK_CMD HOME="$T/h" XDG_CONFIG_HOME="$T/xdg" CONF_ISOLATE_LEAK="$leak" \
  bash "$LANES_DIR/chk-run.sh" "$T/wt" --query 2>&1)" || rc=$?
[[ -e "$leak" && "$out" == *"reason=no-record"* ]] || fail "対照の chk-run.sh --query が設定ファイルの LANES_CHECK_CMD を読んでいない（rc=$rc out=$out）"
rm -f -- "$leak"
rc=0
env -u LANES_CONF -u LANES_SCREEN_QA_MAP HOME="$T/h" XDG_CONFIG_HOME="$T/xdg" CONF_ISOLATE_LEAK="$leak" \
  zsh -f "$LANES_DIR/prepare-screen-qa.sh" "$T/wt" ctl-qa >/dev/null 2>&1 || rc=$?
[[ -e "$leak" && "$rc" == 0 ]] || fail "対照の prepare-screen-qa.sh が設定ファイルの LANES_SCREEN_QA_MAP を読んでいない（rc=$rc）"
rm -rf -- "$T/wt/logs" "$leak"
pass "対照: 隔離が無ければ XDG_CONFIG_HOME の設定ファイルが読まれ、未設定の確認が崩れる"

# ---- 2. zsh -f と bash の両方で、HOME を変えずに設定ファイルを遮断する ----
for sh_kind in zsh bash; do
  if [[ "$sh_kind" == zsh ]]; then runner=(zsh -fc); else runner=(bash -c); fi
  for conf_mode in xdg caller; do
    rm -f -- "$leak"
    typeset -a cenv
    cenv=(HOME="$T/h" XDG_CONFIG_HOME="$T/xdg" CONF_ISOLATE_LEAK="$leak" TMPDIR="$T/" LANES_SCRATCH="$T")
    if [[ "$conf_mode" == xdg ]]; then cenv=(-u LANES_CONF "${cenv[@]}"); else cenv=(LANES_CONF="$T/caller.conf" "${cenv[@]}"); fi
    got="$(env "${cenv[@]}" "${runner[@]}" '
      set -euo pipefail
      source "$1/tests/_git-isolate.sh"
      lanes_test_git_isolate
      lanes_test_conf_isolate
      [ "$HOME" = "$2" ] || { echo "HOME changed: $HOME" >&2; exit 11; }
      [ "$LANES_CONF" = "/dev/null/lanes.conf" ] || { echo "bad LANES_CONF: $LANES_CONF" >&2; exit 12; }
      rc_chk=0
      out_chk="$(LANES_CHECK_CMD="" bash "$1/chk-run.sh" "$3" 49999 "$4" 2>&1)" || rc_chk=$?
      [ "$rc_chk" = 2 ] || { echo "chk rc=$rc_chk: $out_chk" >&2; exit 13; }
      printf "%s\n" "$out_chk" | grep -q "\.lanes/check\.sh" || exit 14
      ! printf "%s\n" "$out_chk" | grep -q "^check=" || exit 15
      rc_qa=0
      zsh -f "$1/prepare-screen-qa.sh" "$3" "iso-qa" >/dev/null 2>&1 || rc_qa=$?
      [ "$rc_qa" = 2 ] || exit 16
      py_val="$(zsh -fc '\''set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; source "$LANES_DIR/review-dedup.zsh"; cd "$LANES_DIR"; v="$(python3 -B -c "import vercel_autoredeploy as va; print(va.PROJECT)")"; print -r -- "$v|$(rvd_escalate 6 \"VERDICT: NEEDS_FIX\" STOP_P0P1)"'\'' _ "$1")"
      printf "%s\n" "$py_val"
    ' _ "$LANES_DIR" "$T/h" "$T/wt" "$T/out")" || fail "$sh_kind [$conf_mode] の設定ファイル遮断に失敗"
    [[ ! -e "$leak" ]] || fail "$sh_kind [$conf_mode] で設定ファイルが読まれた"
    [[ "$got" == "|ESCALATE" ]] || fail "$sh_kind [$conf_mode] で既定値になっていない: $got"
  done
  pass "$sh_kind: HOME を維持したまま XDG_CONFIG_HOME・HOME/.config・LANES_CONF の設定ファイルを遮断する"
done

# ---- 3. 呼び出し元の環境変数の除去と、テスト制御変数の保持（zsh -f / bash・--keep-tools・不正引数）----
dirty_env=(
  LANES_CHECK_CMD="false" LANES_VERCEL_PROJECT="fake-project" LANES_VERCEL_SCOPE="fake-scope"
  LANES_BASE_BRANCH="custom-main" LANES_COMMANDER="claude" LANES_RUNS_ROOT="$T/fake-runs"
  LANES_STALL_MINUTES="999" LANES_CHECK_INTERVAL_MIN="60" LANES_REVIEW_MAX_ROUNDS="9"
  LANES_REVIEW_REUSE_CHECKS="0" LANES_REVIEW_REQUIRE_CHECKS="1" LANES_NOTIFY="1"
  CLAUDE_BIN="/nonexistent/claude" CODEX_BIN="/nonexistent/codex" GEMINI_BIN="/nonexistent/agy"
  CLAUDE_MODEL="m1" CLAUDE_EFFORT="low" CLAUDE_REVIEW_TOOLS="Edit" CLAUDE_NO_PREAMBLE="1"
  CODEX_MODEL="m2" CODEX_EFFORT="low" CODEX_REVIEW_SANDBOX="danger-full-access"
  GEMINI_MODEL="m3" GEMINI_EFFORT="low" GEMINI_NO_PREAMBLE="1"
  CHK_CACHE="$T/fake-cache.tsv" STUB_CLAUDE_AUTH="none" LM_NO_VERCEL="1"
  XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state"
  ANTHROPIC_API_KEY="dummy-a" OPENAI_API_KEY="dummy-o" GEMINI_API_KEY="dummy-g"
  CLAUDE_CODE_USE_BEDROCK="1" ANTHROPIC_BASE_URL="https://example.invalid" OPENAI_BASE_URL="https://example.invalid"
  RESEND_API_KEY="dummy-r" GH_TOKEN="dummy-gh" GITHUB_TOKEN="dummy-gh2" GH_HOST="example.invalid"
  PYTHONPYCACHEPREFIX="$T/fake-pyc"
  LANES_SCRATCH="$T" LANES_TEST_SOCKET_ROOT="$T/sock" LANES_TEST_PGBIN="$T/pgbin"
  LANES_PRIVATE_DENYLIST="$T/deny.txt" LANES_LINT_STRICT="1" LANES_LINT_KIT="$T/lint-kit"
  LANES_TOOLS="claude codex"
)
for sh_kind in zsh bash; do
  if [[ "$sh_kind" == zsh ]]; then runner=(zsh -fc); else runner=(bash -c); fi
  env "${dirty_env[@]}" "${runner[@]}" '
    set -euo pipefail
    source "$1/tests/_git-isolate.sh"
    lanes_test_conf_isolate
    for gone in LANES_CHECK_CMD LANES_VERCEL_PROJECT LANES_VERCEL_SCOPE LANES_BASE_BRANCH LANES_COMMANDER LANES_RUNS_ROOT \
        LANES_STALL_MINUTES LANES_CHECK_INTERVAL_MIN LANES_REVIEW_MAX_ROUNDS LANES_REVIEW_REUSE_CHECKS LANES_REVIEW_REQUIRE_CHECKS \
        LANES_TOOLS CLAUDE_MODEL CLAUDE_EFFORT CLAUDE_REVIEW_TOOLS CLAUDE_NO_PREAMBLE CODEX_MODEL CODEX_EFFORT CODEX_REVIEW_SANDBOX \
        GEMINI_MODEL GEMINI_EFFORT GEMINI_NO_PREAMBLE CHK_CACHE STUB_CLAUDE_AUTH LM_NO_VERCEL XDG_CONFIG_HOME XDG_STATE_HOME \
        ANTHROPIC_API_KEY OPENAI_API_KEY GEMINI_API_KEY CLAUDE_CODE_USE_BEDROCK ANTHROPIC_BASE_URL OPENAI_BASE_URL \
        RESEND_API_KEY GH_TOKEN GITHUB_TOKEN GH_HOST PYTHONPYCACHEPREFIX; do
      eval "val=\${$gone-__UNSET__}"
      [ "$val" = "__UNSET__" ] || { echo "still set: $gone" >&2; exit 21; }
    done
    [ "$LANES_SCRATCH" = "$2" ] && [ "$LANES_TEST_SOCKET_ROOT" = "$2/sock" ] && [ "$LANES_TEST_PGBIN" = "$2/pgbin" ] || exit 22
    [ "$LANES_PRIVATE_DENYLIST" = "$2/deny.txt" ] && [ "$LANES_LINT_STRICT" = "1" ] && [ "$LANES_LINT_KIT" = "$2/lint-kit" ] || exit 23
    [ "$LANES_NOTIFY" = "0" ] && [ "$LANES_CONF" = "/dev/null/lanes.conf" ] || exit 24
    [ "$CLAUDE_BIN" = "$1/tests/stubs/claude" ] && [ "$CODEX_BIN" = "$1/tests/stubs/codex" ] && [ "$GEMINI_BIN" = "$1/tests/stubs/agy" ] || exit 25
  ' _ "$LANES_DIR" "$T" || fail "$sh_kind で環境変数の除去・保持が期待と違う"

  kept_tools="$(env "${dirty_env[@]}" "${runner[@]}" '
    set -euo pipefail
    source "$1/tests/_git-isolate.sh"
    lanes_test_conf_isolate --keep-tools
    printf "%s\n" "${LANES_TOOLS:-}"
  ' _ "$LANES_DIR")" || fail "$sh_kind の --keep-tools が失敗"
  [[ "$kept_tools" == "claude codex" ]] || fail "$sh_kind の --keep-tools が LANES_TOOLS を残していない: $kept_tools"

  rc=0
  ( "${runner[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate --bogus' _ "$LANES_DIR" ) >/dev/null 2>&1 || rc=$?
  (( rc == 2 )) || fail "$sh_kind で不明な引数が exit 2 にならない（rc=$rc）"
  pass "$sh_kind: 不要な設定・認証変数を外し、selftest 等の制御変数とスタブ CLI パスを保つ"
done

# ---- 4. 一覧の 1 か所管理と、lanes/tests/test-*.sh 全本の冒頭呼び出し検査 ----
grep -q 'lanes_test_git_drop_names' "$KIT/selftest.sh" && grep -q 'lanes_test_conf_drop_names' "$KIT/selftest.sh" \
  || fail "selftest.sh が _git-isolate.sh の共通一覧関数を使っていない"
for tf in "$LANES_DIR"/tests/test-*.sh; do
  top="$(head -95 "$tf")"
  grep -Eq '^source .*_git-isolate\.sh.*;[[:space:]]*lanes_test_conf_isolate([[:space:]]+--keep-tools)?$' <<< "$top" \
    || fail "冒頭で lanes_test_conf_isolate を呼んでいないテストがある: ${tf:t}"
  if grep -qx '# selftest: 構成ごと' <<< "$(head -15 "$tf")"; then
    grep -Eq '^source .*_git-isolate\.sh.*;[[:space:]]*lanes_test_conf_isolate --keep-tools$' <<< "$top" \
      || fail "構成ごとのテストなのに --keep-tools が無い: ${tf:t}"
  else
    ! grep -Eq '^source .*_git-isolate\.sh.*;[[:space:]]*lanes_test_conf_isolate --keep-tools$' <<< "$top" \
      || fail "構成ごとでないテストに --keep-tools がある: ${tf:t}"
  fi
done
pass "外す変数一覧は _git-isolate.sh の 1 か所で selftest.sh と共有し、lanes/tests/test-*.sh 全本が呼んでいる"

# ---- 5. 作り物の設定ファイル（XDG_CONFIG_HOME・LANES_CONF 未設定）と汚染環境変数で実テストを直接回す ----
run_direct_test() {
  local rel="$1"
  local first runner rc=0 sub_tmp="$T/run-${${rel:t}%.sh}"
  mkdir -p "$sub_tmp"
  rm -f -- "$leak"
  first="$(head -1 "$KIT/$rel")"
  if [[ "$first" == *bash* ]]; then runner=(bash); else runner=(zsh -f); fi
  env -u LANES_CONF \
    XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state" CONF_ISOLATE_LEAK="$leak" \
    TMPDIR="$sub_tmp/" LANES_SCRATCH="$sub_tmp" \
    LANES_CHECK_CMD="false" LANES_VERCEL_PROJECT="fake-project" LANES_BASE_BRANCH="custom-main" \
    LANES_COMMANDER="claude" LANES_REVIEW_MAX_ROUNDS="9" LANES_STALL_MINUTES="999" LANES_CHECK_INTERVAL_MIN="60" \
    CLAUDE_EFFORT="low" CLAUDE_REVIEW_TOOLS="Edit" CLAUDE_NO_PREAMBLE="1" GEMINI_NO_PREAMBLE="1" \
    CHK_CACHE="$T/fake-cache.tsv" \
    "${runner[@]}" "$KIT/$rel" > "$sub_tmp.log" 2>&1 || rc=$?
  (( rc == 0 )) || { tail -20 "$sub_tmp.log" >&2; fail "作り物の設定・環境変数の下で $rel が失敗（rc=$rc）"; }
  [[ ! -e "$leak" ]] || fail "$rel の実行中に作り物の lanes.conf が読まれた"
  pass "直接実行で緑・設定ファイル未読込: $rel"
}

run_direct_test "lanes/tests/test-stop-guard.sh"

partial=""
if /bin/ps -p "$$" >/dev/null 2>&1; then
  for rel in \
    "lanes/tests/test-chk-run.sh" \
    "lanes/tests/test-chk-regressions.sh" \
    "lanes/tests/test-lanes-monitor.sh" \
    "lanes/tests/test-prepare-screen-qa.sh"; do
    run_direct_test "$rel"
  done
else
  partial="端末サンドボックス内で /bin/ps が制限されているため、ps を使うテスト 4 本の直接通し実行は省略（--verify と selftest.sh で実行）"
fi

[[ -z "$partial" ]] || print -r -- "LANES_PARTIAL: $partial"
print -r -- "PASS: $count 件"
