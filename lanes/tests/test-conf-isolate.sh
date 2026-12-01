#!/bin/zsh -f
# テストを直接回したときも selftest.sh と同じ共通部品（env -i＋一時 HOME＋証票照合）で隔離されることのテスト（Issue #25）。
# 実行: zsh -f lanes/tests/test-conf-isolate.sh
# 確かめること:
#   1. 対照（守りが無い場合）: 作り物の lanes.conf（XDG_CONFIG_HOME）・BASH_ENV・HOME/.zshenv・HOME/.gitconfig（失敗する hooksPath）・
#      書込不可の TMPPREFIX を置くと、隔離なしではそれぞれが実際に読まれ・発動・失敗して結果が変わる
#   2. 直接実行で、zsh / bash の両方とも lanes_test_conf_isolate が env -i＋一時 HOME＋TMPPREFIX で再起動し、
#      呼び出し元に LANES_TEST_ISOLATED=1 や似せた _LANES_TEST_ISOLATED が残っていても隔離を省略せず、
#      子の bash（BASH_ENV）・-f 無しの子の zsh（HOME/.zshenv・ZDOTDIR/.zshenv）・zsh のヒアドキュメント（TMPPREFIX）・
#      git commit（HOME/.gitconfig）・Gemini 未ログインの呼び出し元 HOME・Python バイトコード出力・設定ファイル・汚染環境変数を遮断し、
#      隔離済みの親から呼んだ子テストでは親の環境を保ち、ソケット逃がし先未指定時は元の浅い一時領域を使い、
#      終了コード 77 でも調査ログが残っていれば保持し、パスに $ や " を含んでも壊れないこと
#   3. 一時フォルダを作れない環境（書込不可の TMPDIR / LANES_SCRATCH）では、子の本体へ到達せず非 0 で即終了すること。
#      lanes_test_git_unset は一時ファイル無しで GIT_* / GIT_CONFIG* を除去できること。不正引数は exit 2
#   4. selftest.sh（--every-profile を含む）が共通関数を使い、外から渡す変数は README の 3 つだけ（LANES_LINT_KIT や
#      LANES_TEST_PG_FAILURE_EXPECTED 等は渡さない）で、壊した写し（小型キット内）では対象テストが起動して汚染・構成ずれで赤になること。
#      lanes/tests/test-*.sh 全本がコメントではない実行行の先頭で lanes_test_conf_isolate [--keep-tools] "$0" "$@" を呼んでいること
#   5. 作り物の汚染環境・未ログイン偽 HOME の下で実テストを直接回して緑になり、既存の lanes/__pycache__/ を誤検出しないこと
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
KIT="${LANES_DIR:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 -- 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-conf-isolate.XXXXXX")"; T="${T:A}"
trap 'st=$?; [[ ! -d "${T:-}/ro" ]] || chmod 700 "$T/ro" 2>/dev/null || true; (( st != 0 )) || rm -rf -- "$T"' EXIT

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# テスト内で使う安全な PATH（本物の HOME は参照しない）
SAFE_PATH="/Library/Developer/CommandLineTools/usr/bin:${PATH:-/usr/bin:/bin}"

# 作り物の汚染環境（未ログインの偽 HOME・.zshenv・ZDOTDIR・BASH_ENV・失敗フック付き .gitconfig・lanes.conf）
mkdir -p "$T/xdg/lanewright" "$T/fakehome/.config/lanewright" "$T/zdot" "$T/hooks" "$T/wt" "$T/out" "$T/pymod" "$T/ro" "$T/ok-tmp"
chmod 500 "$T/ro"
print -r -- 'X = 1' > "$T/pymod/sample_mod.py"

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
write_fake_conf "$T/fakehome/.config/lanewright/lanes.conf"
write_fake_conf "$T/caller.conf"

cat > "$T/bashenv.sh" <<'EOF'
export LANES_CHECK_CMD="revived_from_bashenv"
[[ -z "${BASH_ENV_MARK:-}" ]] || : > "$BASH_ENV_MARK"
EOF
cat > "$T/fakehome/.zshenv" <<'EOF'
export LANES_CHECK_CMD="revived_from_home_zshenv"
[[ -z "${ZSHENV_MARK:-}" ]] || : > "$ZSHENV_MARK"
EOF
cat > "$T/zdot/.zshenv" <<'EOF'
export LANES_CHECK_CMD="revived_from_zdotdir"
[[ -z "${ZSHENV_MARK:-}" ]] || : > "$ZSHENV_MARK"
EOF
cat > "$T/hooks/pre-commit" <<'EOF'
#!/bin/sh
echo "fake pre-commit hook executed" >&2
exit 91
EOF
chmod +x "$T/hooks/pre-commit"
git config --file "$T/fakehome/.gitconfig" core.hooksPath "$T/hooks"
git config --file "$T/fakehome/.gitconfig" commit.gpgSign true
git config --file "$T/fakehome/.gitconfig" gpg.program /nonexistent/gpg

# このテスト自身も冒頭の lanes_test_conf_isolate で一時 HOME・TMPPREFIX に入っているため、最初の git commit も本物の HOME を見ない
[[ "$HOME" != "$T/fakehome" && -d "$HOME/.gemini/antigravity-cli" && "${TMPPREFIX:-}" == "${TMPDIR%/}/zsh" ]] \
  || fail "test-conf-isolate.sh 自体が隔離された一時 HOME / TMPPREFIX で動いていない（HOME=$HOME TMPPREFIX=${TMPPREFIX:-}）"
git -C "$T/wt" init -q -b main; lanes_test_assert_repo "$T/wt"
git -C "$T/wt" config user.name "Test User"
git -C "$T/wt" config user.email "you@example.com"
git -C "$T/wt" commit --allow-empty -qm "test: 初期化"
git -C "$T/wt" remote add origin "https://example.com/owner/my-app.git"

# ---- 1. 対照: 隔離が無ければ XDG_CONFIG_HOME・BASH_ENV・.zshenv・.gitconfig・書込不可 TMPPREFIX が実際に効く ----
leak="$T/leak-control"
rm -f -- "$leak"
rc=0
out="$(/usr/bin/env -i HOME="$T/fakehome" XDG_CONFIG_HOME="$T/xdg" CONF_ISOLATE_LEAK="$leak" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" TMPPREFIX="$T/ok-tmp/zsh" \
  /bin/bash "$LANES_DIR/chk-run.sh" "$T/wt" --query 2>&1)" || rc=$?
[[ -e "$leak" && "$out" == *"reason=no-record"* ]] || { chmod 700 "$T/ro"; fail "対照の chk-run.sh --query が XDG_CONFIG_HOME の lanes.conf を読んでいない（rc=$rc out=$out）"; }

v_be="$(/usr/bin/env -i HOME="$T/fakehome" BASH_ENV="$T/bashenv.sh" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" /bin/bash -c 'printf "%s" "${LANES_CHECK_CMD:-}"')"
[[ "$v_be" == "revived_from_bashenv" ]] || { chmod 700 "$T/ro"; fail "対照の BASH_ENV が効いていない: $v_be"; }

v_ze="$(/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" TMPPREFIX="$T/ok-tmp/zsh" /bin/zsh -c 'printf "%s" "${LANES_CHECK_CMD:-}"')"
[[ "$v_ze" == "revived_from_home_zshenv" ]] || { chmod 700 "$T/ro"; fail "対照の HOME/.zshenv が効いていない: $v_ze"; }

rc_tp=0
/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" TMPPREFIX="$T/ro/zsh" /bin/zsh -fc 'cat <<< ok' >/dev/null 2>&1 || rc_tp=$?
(( rc_tp != 0 )) || { chmod 700 "$T/ro"; fail "対照の書込不可 TMPPREFIX で zsh の <<< が失敗していない"; }

mkdir -p "$T/ctl-repo"
git -C "$T/ctl-repo" init -q -b main; lanes_test_assert_repo "$T/ctl-repo"
git -C "$T/ctl-repo" config user.name "Test User"; git -C "$T/ctl-repo" config user.email "you@example.com"
rc_hook=0
/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" git -C "$T/ctl-repo" commit --allow-empty -qm "ctl" >/dev/null 2>&1 || rc_hook=$?
(( rc_hook != 0 )) || { chmod 700 "$T/ro"; fail "対照の .gitconfig（hooksPath / gpgSign）で git commit が失敗していない"; }
rm -rf -- "$T/wt/logs" "$leak" "$T/ctl-repo"
pass "対照: 隔離が無ければ XDG_CONFIG_HOME・BASH_ENV・.zshenv・.gitconfig・書込不可 TMPPREFIX が実際に効く"

# ---- 2. 直接実行での env -i＋一時 HOME＋証票照合＋TMPPREFIX＋ソケット逃がし先＋77 調査ログ保持 ----
mkdir -p "$T/caller-cwd" "$T/sock-in"
print -r -- 'secret-word' > "$T/caller-cwd/rel-deny.txt"

# プローブ本体はシングルクォートのヒアドキュメントで固定し、一時パスはスクリプト文字列に埋め込まず位置引数で渡す。
# 引数: <mode> <t_dir> <lanes_dir> [extra...]
make_probe_script() {
  local sh_kind="$1" keep_mode="$2" dest="$3"
  if [[ "$sh_kind" == zsh ]]; then
    print -r -- '#!/bin/zsh -f' > "$dest"
  else
    print -r -- '#!/bin/bash' > "$dest"
  fi
  if [[ "$keep_mode" == keep ]]; then
    cat >> "$dest" <<'EOF_HEAD_KEEP'
set -euo pipefail
source "$3/tests/_git-isolate.sh"; lanes_test_conf_isolate --keep-tools "$0" "$@"; lanes_test_git_isolate
EOF_HEAD_KEEP
  else
    cat >> "$dest" <<'EOF_HEAD_PLAIN'
set -euo pipefail
source "$3/tests/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; lanes_test_git_isolate
EOF_HEAD_PLAIN
  fi
  cat >> "$dest" <<'EOF_PROBE_BODY'
mode="$1"
t_dir="$2"
lanes_dir="$3"
case "$mode" in
  rc77) exit 77 ;;
  rc77keep)
    mkdir -p "$TMPDIR/diag"
    printf 'kept-77\n' > "$TMPDIR/diag/reason.log"
    printf 'DIAG=%s|%s\n' "$TMPDIR/diag" "${_LANES_TEST_ISOLATED:-}"
    exit 77 ;;
  rc5) exit 5 ;;
  rc5keep)
    mkdir -p "$TMPDIR/fail-keep"
    printf 'kept-5\n' > "$TMPDIR/fail-keep/reason.log"
    printf 'STAMP=%s\n' "${_LANES_TEST_ISOLATED:-}"
    exit 5 ;;
  stamp)
    printf '%s\n' "${_LANES_TEST_ISOLATED:-}"
    exit 0 ;;
  sockdef)
    printf '%s|%s\n' "${LANES_TEST_SOCKET_ROOT:-}" "$TMPDIR"
    exit 0 ;;
  parent_child)
    # 隔離済みの親から呼んだ子プローブは再隔離せず、親が付けた環境変数・空の LANES_TEST_SOCKET_ROOT をそのまま保つ
    PARENT_ONLY_VAR="kept_for_child" LANES_TEST_SOCKET_ROOT="" "$0" child_verify "$t_dir" "$lanes_dir"
    exit 0 ;;
  child_verify)
    [ "${PARENT_ONLY_VAR:-}" = "kept_for_child" ] && [ -z "${LANES_TEST_SOCKET_ROOT:-}" ] || exit 32
    printf 'child_ok\n'
    exit 0 ;;
  tricky_paths)
    # パスに $ や " や空白を含んでも位置引数なので展開・構文破壊が起きない
    [ -d "$t_dir" ] && [ "$4" = 'arg-$CASH-"quote" end' ] || exit 33
    printf 'tricky_ok\n'
    exit 0 ;;
  args)
    [ ! -t 0 ] && [ -z "$(cat)" ] || { echo "stdin not empty" >&2; exit 31; }
    printf 'pwd=%s|argc=%d|a4=%s|a5=%s|a6=%s\n' "$(pwd -P)" "$#" "$4" "$5" "$6"
    exit 0 ;;
esac

# 1) 自身と子の bash・-f 無しの子の zsh のどれでも汚染変数・旧 LANES_TEST_ISOLATED・BASH_ENV・.zshenv・非対象変数が残らない
for gone in LANES_TEST_ISOLATED BASH_ENV ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME PYTHONPYCACHEPREFIX CUSTOM_CALLER_VAR \
    LANES_LINT_KIT LANES_TEST_PG_FAILURE_EXPECTED LANES_TEST_CUSTOM \
    LANES_CHECK_CMD LANES_VERCEL_PROJECT LANES_VERCEL_SCOPE LANES_BASE_BRANCH LANES_COMMANDER LANES_RUNS_ROOT \
    LANES_STALL_MINUTES LANES_CHECK_INTERVAL_MIN LANES_REVIEW_MAX_ROUNDS LANES_REVIEW_REUSE_CHECKS LANES_REVIEW_REQUIRE_CHECKS \
    CLAUDE_MODEL CLAUDE_EFFORT CLAUDE_REVIEW_TOOLS CLAUDE_NO_PREAMBLE CODEX_MODEL CODEX_EFFORT CODEX_REVIEW_SANDBOX \
    GEMINI_MODEL GEMINI_EFFORT GEMINI_NO_PREAMBLE CHK_CACHE STUB_CLAUDE_AUTH LM_NO_VERCEL \
    ANTHROPIC_API_KEY OPENAI_API_KEY GEMINI_API_KEY CLAUDE_CODE_USE_BEDROCK ANTHROPIC_BASE_URL OPENAI_BASE_URL \
    RESEND_API_KEY GH_TOKEN GITHUB_TOKEN GH_HOST; do
  eval "val=\${$gone-__UNSET__}"
  [ "$val" = "__UNSET__" ] || { echo "still set: $gone" >&2; exit 11; }
done
sub_bash="$(BASH_ENV_MARK="$TMPDIR/child-be-mark" /bin/bash -c 'printf "%s|%s" "${LANES_CHECK_CMD-UNSET}" "${BASH_ENV-UNSET}"')"
sub_zsh="$(ZSHENV_MARK="$TMPDIR/child-ze-mark" /bin/zsh -c 'printf "%s|%s|%s" "${LANES_CHECK_CMD-UNSET}" "${ZDOTDIR-UNSET}" "$TMPPREFIX"')"
[ "$sub_bash" = "UNSET|UNSET" ] && [ ! -e "$TMPDIR/child-be-mark" ] || { echo "bash child revived: $sub_bash" >&2; exit 12; }
[ "$sub_zsh" = "UNSET|UNSET|${TMPDIR%/}/zsh" ] && [ ! -e "$TMPDIR/child-ze-mark" ] || { echo "zsh child bad: $sub_zsh" >&2; exit 13; }

# 2) zsh のヒアドキュメント・<<< が指定の一時領域の TMPPREFIX で動く（/tmp/zsh ではない）
[ "${TMPPREFIX:-}" = "${TMPDIR%/}/zsh" ] || { echo "bad TMPPREFIX: ${TMPPREFIX:-}" >&2; exit 14; }
hs_zsh="$(/bin/zsh -fc 'a="$(cat <<< hs1)"; b="$(cat <<EOF
hs2
EOF
)"; printf "%s|%s|%s" "$a" "$b" "$TMPPREFIX"')"
[ "$hs_zsh" = "hs1|hs2|${TMPDIR%/}/zsh" ] || { echo "zsh heredoc failed: $hs_zsh" >&2; exit 14; }

# 3) 一時 HOME（.config と空の .gemini/antigravity-cli と証票あり）・LANES_CONF・偽 gh・スタブ CLI・明示制御変数の確認
[ "$HOME" != "$t_dir/fakehome" ] && [ -d "$HOME/.config" ] && [ -d "$HOME/.gemini/antigravity-cli" ] || exit 15
case "${_LANES_TEST_ISOLATED:-}" in
  "$HOME":.lanes-iso.?*) [ -f "$HOME/${_LANES_TEST_ISOLATED##*:}" ] || exit 15 ;;
  *) exit 15 ;;
esac
[ "$LANES_CONF" = "$HOME/.config/lanewright/lanes.conf" ] && [ ! -e "$LANES_CONF" ] || exit 16
[ "$LANES_NOTIFY" = "0" ] && [ "$PYTHONDONTWRITEBYTECODE" = "1" ] && [ "$GIT_ALLOW_PROTOCOL" = "file" ] || exit 17
[ "$CLAUDE_BIN" = "$lanes_dir/tests/stubs/claude" ] && [ "$CODEX_BIN" = "$lanes_dir/tests/stubs/codex" ] && [ "$GEMINI_BIN" = "$lanes_dir/tests/stubs/agy" ] || exit 18
[ "$LANES_TEST_SOCKET_ROOT" = "$t_dir/sock-in" ] && [ "$LANES_TEST_PGBIN" = "$t_dir/pgbin" ] && [ "$LANES_TEST_SOCKET_LIMIT" = "103" ] || exit 19
[ "$LANES_PRIVATE_DENYLIST" = "$t_dir/caller-cwd/rel-deny.txt" ] && [ "$LANES_LINT_STRICT" = "1" ] && [ "$TEST_CHK_RUN_ROOT" = "$t_dir/chk-root" ] || exit 20
rc_gh=0; gh auth status >/dev/null 2>&1 || rc_gh=$?
[ "$rc_gh" = "4" ] || { echo "gh rc=$rc_gh" >&2; exit 21; }

# 4) 一時 HOME で git commit が hooksPath / gpgSign に邪魔されず成功する
mkdir -p "$TMPDIR/g"
git -C "$TMPDIR/g" init -q -b main; lanes_test_assert_repo "$TMPDIR/g"
git -C "$TMPDIR/g" config user.name "Test User"; git -C "$TMPDIR/g" config user.email "you@example.com"
git -C "$TMPDIR/g" commit --allow-empty -qm "test: isolated commit"

# 5) Gemini 未ログインの呼び出し元 HOME でも lanes_gemini_auth_state が subscription を返し、呼び出し元 HOME のスキル一覧も読まれない
gem_state="$(/bin/zsh -fc 'LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; print -r -- "$(lanes_gemini_auth_state)|$(lanes_gemini_read_allow "$2")"' _ "$lanes_dir" "$TMPDIR/g")"
[ "$gem_state" = "subscription|[]" ] || { echo "bad gem_state: $gem_state" >&2; exit 22; }

# 6) -B 無しの python3（pycache_prefix 無しを含む）でも __pycache__ / .pyc を一切作らない
( cd "$t_dir/pymod" && python3 -c 'import sys; sys.pycache_prefix = None; import sample_mod; assert sys.dont_write_bytecode' )
[ ! -d "$t_dir/pymod/__pycache__" ] && [ -z "$(find "$HOME" "$t_dir/pymod" -name '*.pyc' 2>/dev/null)" ] || { echo "pyc created" >&2; exit 23; }

# 7) キットのスクリプト群が設定ファイルを読まず既定値で動く
rc_chk=0
out_chk="$(LANES_CHECK_CMD="" /bin/bash "$lanes_dir/chk-run.sh" "$t_dir/wt" 49999 "$t_dir/out" 2>&1)" || rc_chk=$?
[ "$rc_chk" = "2" ] || { echo "chk rc=$rc_chk: $out_chk" >&2; exit 24; }
rc_qa=0
/bin/zsh -f "$lanes_dir/prepare-screen-qa.sh" "$t_dir/wt" "iso-qa" >/dev/null 2>&1 || rc_qa=$?
[ "$rc_qa" = "2" ] || exit 25
py_val="$(/bin/zsh -fc 'set -euo pipefail; LANES_DIR="$1"; source "$LANES_DIR/_common.sh"; source "$LANES_DIR/review-dedup.zsh"; cd "$LANES_DIR"; v="$(python3 -c "import vercel_autoredeploy as va; print(va.PROJECT)")"; print -r -- "$LANES_TOOLS|$v|$(rvd_escalate 6 \"VERDICT: NEEDS_FIX\" STOP_P0P1)"' _ "$lanes_dir")"
printf '%s\n' "$py_val"
EOF_PROBE_BODY
  chmod +x "$dest"
}

# 似せ証票の試験用ファイルを fakehome に用意する（中身不一致ファイルと symlink）
print -r -- 'wrong-content' > "$T/fakehome/.lanes-iso.badcnt"
print -r -- 'lanes-isolated:.lanes-iso.symlnk' > "$T/real-stamp-target"
ln -s "$T/real-stamp-target" "$T/fakehome/.lanes-iso.symlnk"

dirty_caller_env=(
  LANES_TEST_ISOLATED="1"
  HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh"
  XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state"
  LANES_CONF="$T/caller.conf" CONF_ISOLATE_LEAK="$leak" ZSHENV_MARK="$T/zshenv-leaked"
  PATH="$SAFE_PATH" TMPDIR="$T/run-root" TMPPREFIX="$T/ro/zsh"
  CUSTOM_CALLER_VAR="should_not_pass"
  LANES_LINT_KIT="$T/lint-kit" LANES_TEST_PG_FAILURE_EXPECTED="1" LANES_TEST_CUSTOM="leaked"
  LANES_CHECK_CMD="false" LANES_VERCEL_PROJECT="fake-project" LANES_VERCEL_SCOPE="fake-scope"
  LANES_BASE_BRANCH="custom-main" LANES_COMMANDER="claude" LANES_RUNS_ROOT="$T/fake-runs"
  LANES_STALL_MINUTES="999" LANES_CHECK_INTERVAL_MIN="60" LANES_REVIEW_MAX_ROUNDS="9"
  LANES_REVIEW_REUSE_CHECKS="0" LANES_REVIEW_REQUIRE_CHECKS="1" LANES_NOTIFY="1"
  CLAUDE_BIN="/nonexistent/claude" CODEX_BIN="/nonexistent/codex" GEMINI_BIN="/nonexistent/agy"
  CLAUDE_MODEL="m1" CLAUDE_EFFORT="low" CLAUDE_REVIEW_TOOLS="Edit" CLAUDE_NO_PREAMBLE="1"
  CODEX_MODEL="m2" CODEX_EFFORT="low" CODEX_REVIEW_SANDBOX="danger-full-access"
  GEMINI_MODEL="m3" GEMINI_EFFORT="low" GEMINI_NO_PREAMBLE="1"
  CHK_CACHE="$T/fake-cache.tsv" STUB_CLAUDE_AUTH="none" LM_NO_VERCEL="1"
  ANTHROPIC_API_KEY="dummy-a" OPENAI_API_KEY="dummy-o" GEMINI_API_KEY="dummy-g"
  CLAUDE_CODE_USE_BEDROCK="1" ANTHROPIC_BASE_URL="https://example.invalid" OPENAI_BASE_URL="https://example.invalid"
  RESEND_API_KEY="dummy-r" GH_TOKEN="dummy-gh" GITHUB_TOKEN="dummy-gh2" GH_HOST="example.invalid"
  PYTHONPYCACHEPREFIX="$T/fake-pyc"
  LANES_TEST_SOCKET_ROOT="$T/sock-in" LANES_TEST_PGBIN="$T/pgbin" LANES_TEST_SOCKET_LIMIT="103"
  LANES_PRIVATE_DENYLIST="rel-deny.txt" LANES_LINT_STRICT="1" TEST_CHK_RUN_ROOT="$T/chk-root"
  LANES_TOOLS="claude codex"
)

for sh_kind in zsh bash; do
  mkdir -p "$T/run-root"
  rm -f -- "$leak" "$T/zshenv-leaked"
  if [[ "$sh_kind" == zsh ]]; then
    probe="$T/probe-zsh.sh"; probe_keep="$T/probe-zsh-keep.sh"
    runner=(/bin/zsh -f)
  else
    probe="$T/probe-bash.sh"; probe_keep="$T/probe-bash-keep.sh"
    runner=(/bin/bash)
  fi
  make_probe_script "$sh_kind" "plain" "$probe"
  make_probe_script "$sh_kind" "keep" "$probe_keep"

  # LANES_TEST_ISOLATED=1 と書込不可 TMPPREFIX="$T/ro/zsh" が付いた状態からの直接実行
  got="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の直接実行隔離に失敗（LANES_TEST_ISOLATED=1 や書込不可 TMPPREFIX で漏れた可能性）"; }
  [[ "$got" == "claude codex gemini||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind（--keep-tools 無し）の既定値・構成が期待と違う: $got"; }
  [[ ! -e "$leak" && ! -e "$T/zshenv-leaked" && ! -d "$T/fake-pyc" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind で設定ファイル・.zshenv・キャッシュ先が漏れた"; }
  [[ -z "$(ls -A "$T/run-root")" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の正常終了後に一時フォルダが残った"; }

  # 終了した実行の _LANES_TEST_ISOLATED（および失敗保持時の残骸）や似せた値でも、すべて弾いて再隔離する
  old_stamp="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" stamp "$T" "$LANES_DIR")"
  mkdir -p "$T/run-stale"
  rc_stale=0
  stale_out="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" TMPDIR="$T/run-stale" "${runner[@]}" "$probe" rc5keep "$T" "$LANES_DIR")" || rc_stale=$?
  stale_stamp="${stale_out#STAMP=}"
  stale_home="${stale_stamp%:*}"
  for fake_iso in \
    "1" \
    "$T/fakehome:.lanes-iso.missing" \
    "$T/fakehome:.zshenv" \
    "$T/fakehome:../real-stamp-target" \
    "$T/fakehome:.lanes-iso.badcnt" \
    "$T/fakehome:.lanes-iso.symlnk" \
    "$old_stamp" \
    "$stale_stamp"; do
    got_spoof="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" _LANES_TEST_ISOLATED="$fake_iso" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
      || { chmod 700 "$T/ro"; fail "$sh_kind で似せ証票（$fake_iso）付きの直接実行が隔離されず失敗"; }
    [[ "$got_spoof" == "claude codex gemini||ESCALATE" && ! -e "$leak" && ! -e "$T/zshenv-leaked" ]] \
      || { chmod 700 "$T/ro"; fail "$sh_kind で似せ証票（$fake_iso）がすり抜けた"; }
  done
  # 失敗保持後に HOME まで前回の場所へ合わせた場合でも、h/ と証票が削除済みなので素通りしない
  if [[ -n "$stale_home" ]]; then
    mkdir -p "$stale_home"
    got_stale_home="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" HOME="$stale_home" _LANES_TEST_ISOLATED="$stale_stamp" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
      || { chmod 700 "$T/ro"; fail "$sh_kind で終了済み証票＋HOME 一致の直接実行が隔離されず失敗"; }
    [[ "$got_stale_home" == "claude codex gemini||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind で終了済み証票が再利用できた"; }
  fi
  rm -rf -- "$T/run-stale"

  # 隔離済みの親テストから呼んだ子テストは再隔離せず、親が渡した変数と空の LANES_TEST_SOCKET_ROOT を保つ
  got_child="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" parent_child "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の親テスト→子テスト伝達に失敗"; }
  [[ "$got_child" == "child_ok" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の子テスト出力が想定外: $got_child"; }

  # 呼び出し元 HOME にスキルがあっても一時 HOME へ切り替わるため lanes_gemini_read_allow に混入しない
  mkdir -p "$T/fakehome-skill/.gemini/antigravity-cli/skills/fake-skill" "$T/fakehome-skill/.config"
  print -r -- '# fake' > "$T/fakehome-skill/.gemini/antigravity-cli/skills/fake-skill/SKILL.md"
  got_skill="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" HOME="$T/fakehome-skill" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind（スキル付き HOME）の直接実行隔離に失敗"; }
  [[ "$got_skill" == "claude codex gemini||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind（スキル付き HOME）の結果が期待と違う: $got_skill"; }

  got_keep="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe_keep" check "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind --keep-tools の直接実行隔離に失敗"; }
  [[ "$got_keep" == "claude codex||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind --keep-tools が呼び出し元の LANES_TOOLS を引き継いでいない: $got_keep"; }

  # ソケット逃がし先未指定時は lt.XXXXXX ではなく元の浅い一時領域（TMPDIR / LANES_SCRATCH の実パス）になる
  sockdef_out="$(cd "$T/caller-cwd" && /usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/run-root" "${runner[@]}" "$probe" sockdef "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の既定ソケット逃がし先確認に失敗"; }
  [[ "${sockdef_out%%|*}" == "$T/run-root" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の既定ソケット逃がし先が元の浅い一時領域でない: $sockdef_out"; }

  # パスに $ や " や空白を含むディレクトリでも位置引数渡しのため構文エラーや別変数展開を起こさない
  tricky_dir="$T/dir-\$CASH-\"quote\" space"
  mkdir -p "$tricky_dir"
  tricky_out="$(cd "$tricky_dir" && /usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/run-root" "${runner[@]}" "$probe" tricky_paths "$tricky_dir" "$LANES_DIR" 'arg-$CASH-"quote" end')" \
    || { chmod 700 "$T/ro"; fail "$sh_kind で $ や \" を含むパスが壊れた"; }
  [[ "$tricky_out" == "tricky_ok" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の特殊文字パス確認が想定外: $tricky_out"; }
  rm -rf -- "$tricky_dir"

  # 位置引数（空白・空文字・--keep-tools を含む）・作業場所・標準入力（/dev/null）・終了コード（空の 77 と 5 は削除、調査ログありの 77 は保持）
  arg_out="$(cd "$T/caller-cwd" && print -r -- 'unexpected-stdin' | /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" args "$T" "$LANES_DIR" "a b" "" "--keep-tools")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の引数・stdin 伝達に失敗"; }
  [[ "$arg_out" == "pwd=${T}/caller-cwd|argc=6|a4=a b|a5=|a6=--keep-tools" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の引数・作業場所が変わった: $arg_out"; }
  rc77=0; (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc77 "$T" "$LANES_DIR") || rc77=$?
  rc5=0;  (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc5 "$T" "$LANES_DIR")  || rc5=$?
  (( rc77 == 77 && rc5 == 5 )) || { chmod 700 "$T/ro"; fail "$sh_kind の終了コード伝達に失敗（rc77=$rc77 rc5=$rc5）"; }
  [[ -z "$(ls -A "$T/run-root")" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の空の 77 / 5 の後に一時フォルダが残った"; }

  rc77k=0
  keep77_out="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc77keep "$T" "$LANES_DIR")" || rc77k=$?
  diag77="${${keep77_out#DIAG=}%%|*}"
  stamp77="${keep77_out##*|}"
  (( rc77k == 77 )) && [[ -f "$diag77/reason.log" && ! -d "${stamp77%:*}" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind で終了コード 77 の調査ログが消えたか証票が残った（rc=$rc77k diag=$diag77）"; }
  rm -rf -- "$T/run-root"/*
  pass "$sh_kind: 似せ証票・書込不可 TMPPREFIX・特殊文字パスでも安全に隔離し、浅いソケット逃がし先と 77 調査ログを保つ"
done

# 75 バイト相当の浅い一時領域（上限 = base長 + 28）で test-scratch-cleanup.sh をソケット未指定で直接実行すると、
# 元の浅い一時領域の下に p.XXXXX（base長 + 23 ≦ 上限）を作って PG 起動経路へ進み、上限超過時（77）は原因調査ログが消えずに残る
mkdir -p "$T/pg-mock" "$T/sock-depth"
cat > "$T/pg-mock/initdb" <<'EOF_MOCK_INIT'
#!/bin/zsh -f
mkdir -p "$2"
EOF_MOCK_INIT
cat > "$T/pg-mock/pg_ctl" <<'EOF_MOCK_CTL'
#!/bin/zsh -f
if [[ "${*: -1}" == start ]]; then
  print -u2 -- '模擬 pg_ctl 起動到達'
  exit 1
fi
exit 0
EOF_MOCK_CTL
chmod +x "$T/pg-mock/initdb" "$T/pg-mock/pg_ctl"
# 75 バイトで上限 103 バイトと同じ余裕（+28 バイト）。lt.XXXXXX 経由（+33 バイト）だと超過して 77 に落ちる設定
depth_base="$T/sock-depth"
depth_limit=$(( ${#depth_base} + 28 ))
rc_depth=0
/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$depth_base/" TMPPREFIX="$depth_base/zsh" \
  LANES_TEST_PGBIN="$T/pg-mock" LANES_TEST_SOCKET_LIMIT="$depth_limit" \
  /bin/zsh -f "$LANES_DIR/tests/test-scratch-cleanup.sh" > "$T/depth-ok.log" 2>&1 || rc_depth=$?
# PG 起動まで到達して模擬 pg_ctl 失敗（EXPECTED 無しのため rc=1・start.log あり、パス長 77 ではない）になることを確かめる
(( rc_depth == 1 )) && grep -q 'LANES_TEST_SOCKET_ROOT の下の専用フォルダに置く:' "$T/depth-ok.log" \
  || { cat "$T/depth-ok.log" >&2; chmod 700 "$T/ro"; fail "75 バイト相当の一時領域でソケット逃がしが上限内に収まらなかった（rc=$rc_depth）"; }
kept_diag1="$(sed -n 's/^原因調査用ログを保持: //p' "$T/depth-ok.log" | tail -1)"
[[ -f "$kept_diag1/start.log" ]] && grep -q '模擬 pg_ctl 起動到達' "$kept_diag1/start.log" \
  || { chmod 700 "$T/ro"; fail "模擬 pg_ctl の起動経路に到達していない: $kept_diag1"; }
rm -rf -- "$depth_base"/*

# 逃がし先でも収まらない上限（終了コード 77）の直接実行でも、test-scratch-cleanup.sh が保持した原因調査用ログが親に消されない
rc_skip77=0
/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$depth_base/" TMPPREFIX="$depth_base/zsh" \
  LANES_TEST_PGBIN="$T/pg-mock" LANES_TEST_SOCKET_LIMIT=10 \
  /bin/zsh -f "$LANES_DIR/tests/test-scratch-cleanup.sh" > "$T/depth-77.log" 2>&1 || rc_skip77=$?
kept_diag77="$(sed -n 's/^原因調査用ログを保持: //p' "$T/depth-77.log" | tail -1)"
(( rc_skip77 == 77 )) && [[ -n "$kept_diag77" && -f "$kept_diag77/pg-reason.log" ]] \
  || { cat "$T/depth-77.log" >&2; chmod 700 "$T/ro"; fail "直接実行の exit 77 で保持された原因調査用ログが親に消された（rc=$rc_skip77 diag=$kept_diag77）"; }
rm -rf -- "$depth_base"
pass "直接実行の test-scratch-cleanup.sh: 75 バイト相当の浅い逃がし先で PG 経路に届き、exit 77 の原因調査用ログも保持される"

# ---- 3. 一時ディレクトリを作れないときは子の本体へ到達せず非 0 で止まる。git 変数除去は一時ファイル不要 ----
write_ro_child() {
  local sh_line="$1" dest="$2"
  print -r -- "$sh_line" > "$dest"
  cat >> "$dest" <<'EOF_RO_CHILD'
set -euo pipefail
source "$1/tests/_git-isolate.sh"
lanes_test_conf_isolate "$0" "$@"
: > "$2"
exit 0
EOF_RO_CHILD
  chmod +x "$dest"
}
write_ro_child '#!/bin/zsh -f' "$T/ro-child-zsh.sh"
write_ro_child '#!/bin/bash' "$T/ro-child-bash.sh"

for sh_kind in zsh bash; do
  if [[ "$sh_kind" == zsh ]]; then
    ro_child="$T/ro-child-zsh.sh"; runner=(/bin/zsh -f); runner_c=(/bin/zsh -fc)
  else
    ro_child="$T/ro-child-bash.sh"; runner=(/bin/bash); runner_c=(/bin/bash -c)
  fi
  body_ran="$T/body-ran-$sh_kind"
  rm -f -- "$body_ran"
  # 対照: 書込可能な TMPDIR なら子の本体に到達して body_ran を作り exit 0 になる
  /usr/bin/env -i HOME="$T/fakehome" TMPDIR="$T/ok-tmp" TMPPREFIX="$T/ok-tmp/zsh" PATH="$SAFE_PATH" \
    "${runner[@]}" "$ro_child" "$LANES_DIR" "$body_ran" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の専用プローブが書込可能な TMPDIR で動かない"; }
  [[ -e "$body_ran" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の専用プローブが body_ran を作らない（用意が誤り）"; }
  rm -f -- "$body_ran"

  # 本試験: TMPDIR 書込不可、および LANES_SCRATCH 書込不可（TMPDIR は書込可能でも勝手に逃げない）で本体未到達・非 0
  rc_ro1=0; rc_ro2=0
  /usr/bin/env -i HOME="$T/fakehome" TMPDIR="$T/ro" TMPPREFIX="$T/ro/zsh" LANES_CHECK_CMD="leaked" PATH="$SAFE_PATH" \
    "${runner[@]}" "$ro_child" "$LANES_DIR" "$body_ran" >/dev/null 2>&1 || rc_ro1=$?
  /usr/bin/env -i HOME="$T/fakehome" LANES_SCRATCH="$T/ro" TMPDIR="$T/ok-tmp" TMPPREFIX="$T/ro/zsh" LANES_CHECK_CMD="leaked" PATH="$SAFE_PATH" \
    "${runner[@]}" "$ro_child" "$LANES_DIR" "$body_ran" >/dev/null 2>&1 || rc_ro2=$?
  (( rc_ro1 != 0 && rc_ro2 != 0 )) && [[ ! -e "$body_ran" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind で一時領域作成不可なのに停止しないか子の本体に到達した（$rc_ro1 / $rc_ro2）"; }

  # lanes_test_git_unset は TMPDIR=/dev/null・TMPPREFIX 書込不可でも失敗せず GIT_* と GIT_CONFIG* を外す
  git_unset_out="$(/usr/bin/env -i TMPDIR=/dev/null TMPPREFIX="$T/ro/zsh" GIT_DIR=/x GIT_WORK_TREE=/y GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/evil GIT_CONFIG_GLOBAL=/evil PATH="$SAFE_PATH" \
    "${runner_c[@]}" 'set -euo pipefail; source "$1/tests/_git-isolate.sh"; lanes_test_git_unset; printf "%s|%s|%s" "${GIT_DIR-U}" "${GIT_CONFIG_COUNT-U}" "${GIT_CONFIG_GLOBAL-U}"' _ "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の lanes_test_git_unset が一時ファイル不可条件で失敗"; }
  [[ "$git_unset_out" == "U|U|U" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の lanes_test_git_unset が変数を残した: $git_unset_out"; }

  # 不明なオプション・スクリプト未指定は exit 2（現に隔離環境の中でも未隔離でも同じ）
  rc_bad1=0; rc_bad2=0; rc_bad3=0; rc_bad4=0
  ( "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate --bogus "$2"' _ "$LANES_DIR" "$ro_child" ) >/dev/null 2>&1 || rc_bad1=$?
  ( "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate' _ "$LANES_DIR" ) >/dev/null 2>&1 || rc_bad2=$?
  ( _LANES_TEST_ISOLATED="" "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate --bogus "$2"' _ "$LANES_DIR" "$ro_child" ) >/dev/null 2>&1 || rc_bad3=$?
  ( _LANES_TEST_ISOLATED="" "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate' _ "$LANES_DIR" ) >/dev/null 2>&1 || rc_bad4=$?
  (( rc_bad1 == 2 && rc_bad2 == 2 && rc_bad3 == 2 && rc_bad4 == 2 )) \
    || { chmod 700 "$T/ro"; fail "$sh_kind で不正引数が exit 2 にならない（$rc_bad1/$rc_bad2/$rc_bad3/$rc_bad4）"; }
done
pass "一時領域を作れないときは子の本体に到達せず非 0 で止まり、lanes_test_git_unset は一時ファイル無しで動く"

# ---- 4. selftest.sh の 3 項目限定引き継ぎ・小型キット内の対照試験・コメント除外の冒頭検査 ----
mini="$T/minikit"
mkdir -p "$mini/lanes/tests" "$mini/tests"
cp "$KIT/selftest.sh" "$mini/selftest.sh"
cp "$LANES_DIR/tests/_git-isolate.sh" "$mini/lanes/tests/_git-isolate.sh"
cp -R "$LANES_DIR/tests/stubs" "$mini/lanes/tests/stubs"
cp "$LANES_DIR/lanes.env" "$mini/lanes/lanes.env"

# パスを埋め込まず、キット親ディレクトリ（$mini/.. = $T）に結果を書き出す固定プローブ
write_selftest_probe() {
  local header="$1" keep_mode="$2" log_name="$3" dest="$4"
  print -r -- '#!/bin/zsh -f' > "$dest"
  print -r -- "$header" >> "$dest"
  if [[ "$keep_mode" == keep ]]; then
    cat >> "$dest" <<'EOF_ST_KEEP'
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate --keep-tools "$0" "$@"; lanes_test_git_isolate
EOF_ST_KEEP
  else
    cat >> "$dest" <<'EOF_ST_PLAIN'
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; lanes_test_git_isolate
EOF_ST_PLAIN
  fi
  print -r -- "log_name=${(qq)log_name}" >> "$dest"
  cat >> "$dest" <<'EOF_ST_BODY'
out_dir="${0:A:h:h:h:h}"
source "${0:A:h:h}/lanes.env"
[[ "$LANES_CONF" == "$HOME/.config/lanewright/lanes.conf" && -d "$HOME/.gemini/antigravity-cli" ]] || exit 12
[[ "${TMPPREFIX:-}" == "${TMPDIR%/}/zsh" && "$PYTHONDONTWRITEBYTECODE" == 1 ]] || exit 12
# selftest.sh が外から受け取るのは README の 3 つだけ（LANES_LINT_KIT や LANES_TEST_* 全体・TEST_CHK_RUN_ROOT は届かない）
[[ -n "${LANES_PRIVATE_DENYLIST:-}" && "${LANES_PRIVATE_DENYLIST}" == /*/rel-deny.txt ]] || exit 13
[[ -n "${LANES_TEST_SOCKET_ROOT:-}" && "${LANES_LINT_STRICT:-}" == 1 ]] || exit 13
if [[ -n "${CUSTOM_CALLER_VAR:-}${BASH_ENV:-}${ZDOTDIR:-}${LANES_LINT_KIT:-}${LANES_TEST_PG_FAILURE_EXPECTED:-}${LANES_TEST_PGBIN:-}${LANES_TEST_SOCKET_LIMIT:-}${LANES_TEST_CUSTOM:-}${TEST_CHK_RUN_ROOT:-}" ]]; then
  print -u2 -- "PROBE_POLLUTED: unexpected env leaked into selftest child"
  exit 13
fi
[[ "$(/bin/bash -c 'printf "%s" "${LANES_CHECK_CMD-}"')" == "" ]] || exit 14
[[ "$(/bin/zsh -c 'printf "%s" "${LANES_CHECK_CMD-}"')" == "" ]] || exit 15
print -r -- "$LANES_TOOLS" >> "$out_dir/$log_name"
EOF_ST_BODY
  chmod +x "$dest"
}
write_selftest_probe "# 構成に依存しないプローブ" "plain" "st-plain.log" "$mini/lanes/tests/test-probe-plain.sh"
write_selftest_probe "# selftest: 構成ごと" "keep" "st-each.log" "$mini/lanes/tests/test-probe-each.sh"

# tests/ 直下のテスト（lanes_test_conf_isolate を持たず selftest.sh の lanes_test_exec_isolated だけで守られる形）
cat > "$mini/tests/test-probe-st-only.sh" <<'EOF_ST_ONLY'
#!/bin/zsh -f
set -euo pipefail
if [[ -n "${CUSTOM_CALLER_VAR:-}${BASH_ENV:-}${ZDOTDIR:-}${LANES_LINT_KIT:-}${LANES_TEST_PG_FAILURE_EXPECTED:-}${LANES_TEST_CUSTOM:-}" ]]; then
  print -u2 -- "PROBE_POLLUTED: selftest did not isolate tests/ child"
  exit 13
fi
[[ "${TMPPREFIX:-}" == "${TMPDIR%/}/zsh" ]] || { print -u2 -- "PROBE_BAD_TMPPREFIX: ${TMPPREFIX:-}"; exit 14; }
[[ "$LANES_TOOLS" == "claude" || "$LANES_TOOLS" == "claude "* ]] || { print -u2 -- "PROBE_BAD_PROFILE: $LANES_TOOLS"; exit 16; }
exit 0
EOF_ST_ONLY
chmod +x "$mini/tests/test-probe-st-only.sh"

git -C "$mini" init -q -b main; lanes_test_assert_repo "$mini"
git -C "$mini" add -A
git -C "$mini" -c user.name="Test User" -c user.email="you@example.com" commit -qm "test: minikit"

mkdir -p "$T/st-tmp" "$T/st-sock"
# selftest.sh 自身も書込不可 TMPPREFIX="$T/ro/zsh" から起動されても work/zsh に切り替えて動き、README の 3 つだけを渡す
rc_st=0
(
  cd "$T/caller-cwd" && /usr/bin/env -i \
    LANES_TEST_ISOLATED="1" HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" XDG_CONFIG_HOME="$T/xdg" \
    CUSTOM_CALLER_VAR="leaked" LANES_CHECK_CMD="false" LANES_TOOLS="bogus" \
    LANES_PRIVATE_DENYLIST="rel-deny.txt" LANES_TEST_SOCKET_ROOT="$T/st-sock" LANES_LINT_STRICT="1" \
    LANES_LINT_KIT="$T/evil-lint-kit" LANES_TEST_PG_FAILURE_EXPECTED="1" LANES_TEST_PGBIN="$T/pgbin" \
    LANES_TEST_SOCKET_LIMIT="999" LANES_TEST_CUSTOM="leaked" TEST_CHK_RUN_ROOT="$T/chk-root" \
    PATH="$SAFE_PATH" TMPDIR="$T/st-tmp" TMPPREFIX="$T/ro/zsh" \
    /bin/zsh -f "$mini/selftest.sh" --profile all --every-profile \
    --test lanes/tests/test-probe-plain.sh --test lanes/tests/test-probe-each.sh --test tests/test-probe-st-only.sh > "$T/st.out" 2>&1
) || rc_st=$?
chmod 700 "$T/ro"
(( rc_st == 0 )) || { cat "$T/st.out" >&2; fail "汚染環境下の selftest.sh --every-profile が失敗（rc=$rc_st）"; }
want_profiles=$'claude codex gemini\nclaude codex\nclaude gemini\nclaude'
[[ "$(< "$T/st-plain.log")" == "$want_profiles" ]] || fail "--keep-tools 無しのテストへ selftest --every-profile の LANES_TOOLS が届いていない: $(< "$T/st-plain.log")"
[[ "$(< "$T/st-each.log")" == "$want_profiles" ]] || fail "--keep-tools 有りのテストへ selftest の LANES_TOOLS が届いていない: $(< "$T/st-each.log")"

# 守りを外すと赤になる対照確認: 小型キットの写しの中で selftest.sh の lanes_test_exec_isolated 呼び出しを外すと、
# スタブ不在の exit 2 ではなく、対象テストが実際に起動して PROBE_POLLUTED（rc=13）で exit 1 になることを照合する
mini_broken="$T/minikit-broken"
cp -R "$mini" "$mini_broken"
lanes_test_assert_repo "$mini_broken"
sed 's/lanes_test_exec_isolated "\$home" "\$tmp" "\$work\/g" "\$socket_root" "\${tools_of\[\$p\]}" "\$t"/LANES_TOOLS="\${tools_of[\$p]}" \/bin\/zsh -f "\$t" < \/dev\/null/' \
  "$mini/selftest.sh" > "$mini_broken/selftest.sh"
chmod +x "$mini_broken/selftest.sh"
git -C "$mini_broken" -c user.name="Test User" -c user.email="you@example.com" commit -qam "test: break selftest isolation"
rc_broken=0
/usr/bin/env -i HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" CUSTOM_CALLER_VAR="leaked" \
  PATH="$SAFE_PATH" TMPDIR="$T/st-tmp" TMPPREFIX="$T/st-tmp/zsh" \
  /bin/zsh -f "$mini_broken/selftest.sh" --profile claude-only \
  --test tests/test-probe-st-only.sh --test lanes/tests/test-probe-plain.sh > "$T/st-broken.out" 2>&1 || rc_broken=$?
(( rc_broken == 1 )) \
  && grep -q '赤(13).*tests/test-probe-st-only\.sh' "$T/st-broken.out" \
  && grep -q 'PROBE_POLLUTED:' "$T/st-broken.out" \
  && ! grep -q 'スタブが無い' "$T/st-broken.out" \
  || { cat "$T/st-broken.out" >&2; fail "壊した selftest.sh が対象テストの汚染検出（赤(13) PROBE_POLLUTED）で落ちていない（rc=$rc_broken）"; }

# lanes/tests/test-*.sh 全本の冒頭呼び出し検査（コメントを除いた実行行の先頭から照合する）
check_isolate_header() {
  local tf="$1" top exec_lines
  top="$(head -95 "$tf")"
  exec_lines="$(grep -Ev '^[[:space:]]*#' <<< "$top" || true)"
  if grep -qx '# selftest: 構成ごと' <<< "$(head -15 "$tf")"; then
    grep -Eq '^[[:space:]]*source[[:space:]][^#]*_git-isolate\.sh[^#]*;[[:space:]]*lanes_test_conf_isolate[[:space:]]+--keep-tools[[:space:]]+"\$0"[[:space:]]+"\$@"([[:space:]]*;|$)' <<< "$exec_lines"
  else
    grep -Eq '^[[:space:]]*source[[:space:]][^#]*_git-isolate\.sh[^#]*;[[:space:]]*lanes_test_conf_isolate[[:space:]]+"\$0"[[:space:]]+"\$@"([[:space:]]*;|$)' <<< "$exec_lines" \
      && ! grep -Eq '^[^#]*lanes_test_conf_isolate[^#]*--keep-tools' <<< "$exec_lines"
  fi
}

for tf in "$LANES_DIR"/tests/test-*.sh; do
  check_isolate_header "$tf" || fail "冒頭の実行行で lanes_test_conf_isolate [--keep-tools] \"\$0\" \"\$@\" を正しく呼んでいない: ${tf:t}"
done

# 対照: 行頭コメント化・途中コメント化・--keep-tools の過不足はすべて check_isolate_header が赤にする
sed 's/^\([[:space:]]*source .*_git-isolate\.sh\)/# \1/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr1.sh"
sed 's/;[[:space:]]*lanes_test_conf_isolate/ # ; lanes_test_conf_isolate/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr2.sh"
sed 's/lanes_test_conf_isolate --keep-tools/lanes_test_conf_isolate/' "$LANES_DIR/tests/test-gemini-launcher.sh" > "$T/bad-hdr3.sh"
sed 's/lanes_test_conf_isolate "\$0"/lanes_test_conf_isolate --keep-tools "$0"/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr4.sh"
for bad_h in "$T"/bad-hdr*.sh; do
  ! check_isolate_header "$bad_h" || fail "コメント化または --keep-tools 不一致のヘッダを見逃した: ${bad_h:t}"
done
pass "selftest.sh は README の 3 項目だけを渡し、小型キット対照試験とコメント除外の冒頭検査（全 28 本）が通る"

# ---- 5. 作り物の汚染環境・未ログイン偽 HOME の下で実テストを直接回し、既存の __pycache__ を誤検出しない ----
pycache_state() {
  python3 -I -B - "$1" <<'PY_CACHE_STATE'
import hashlib, os, sys
root = sys.argv[1]
entries = []
for cur, dirs, files in os.walk(root):
    dirs.sort()
    files.sort()
    rel_cur = os.path.relpath(cur, root)
    if os.path.basename(cur) == "__pycache__":
        entries.append(f"D:{rel_cur}")
    for name in files:
        if name.endswith((".pyc", ".pyo")) or os.path.basename(cur) == "__pycache__":
            full = os.path.join(cur, name)
            rel = os.path.relpath(full, root)
            st = os.lstat(full)
            h = hashlib.sha256()
            if os.path.isfile(full) and not os.path.islink(full):
                with open(full, "rb") as f:
                    h.update(f.read())
            entries.append(f"F:{rel}:{st.st_mode}:{st.st_size}:{h.hexdigest()}")
print("\n".join(entries))
PY_CACHE_STATE
}

# pycache_state 自体の対照確認: 既存キャッシュがあっても変化が無ければ一致し、新規作成・書き換えがあれば不一致になる
mkdir -p "$T/pyc-check/lanes/__pycache__"
print -rn -- 'existing-bytecode' > "$T/pyc-check/lanes/__pycache__/mod.cpython-312.pyc"
s_init="$(pycache_state "$T/pyc-check/lanes")"
[[ -n "$s_init" && "$(pycache_state "$T/pyc-check/lanes")" == "$s_init" ]] || fail "既存 __pycache__ の前後比較が安定しない"
print -rn -- 'changed' > "$T/pyc-check/lanes/__pycache__/mod.cpython-312.pyc"
s_changed="$(pycache_state "$T/pyc-check/lanes")"
[[ "$s_changed" != "$s_init" ]] || fail "__pycache__ の中身変更を検出できない"
print -rn -- 'new' > "$T/pyc-check/lanes/__pycache__/new.pyc"
[[ "$(pycache_state "$T/pyc-check/lanes")" != "$s_changed" ]] || fail "__pycache__ の新規ファイル作成を検出できない"
rm -rf -- "$T/pyc-check"

run_direct_test() {
  local rel="$1"
  local first runner rc=0 sub_tmp="$T/run-${${rel:t}%.sh}" pyc_before pyc_after
  mkdir -p "$sub_tmp"
  rm -f -- "$leak" "$T/zshenv-leaked"
  pyc_before="$(pycache_state "$LANES_DIR")"
  first="$(head -1 "$KIT/$rel")"
  if [[ "$first" == *bash* ]]; then runner=(/bin/bash); else runner=(/bin/zsh -f); fi
  # LANES_TEST_ISOLATED=1 が残っている汚染環境・未ログイン偽 HOME・失敗フック付き .gitconfig・BASH_ENV の下で直接回す
  /usr/bin/env -i \
    LANES_TEST_ISOLATED="1" \
    HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" \
    XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state" \
    CONF_ISOLATE_LEAK="$leak" ZSHENV_MARK="$T/zshenv-leaked" \
    PATH="$SAFE_PATH" TMPDIR="$sub_tmp/" TMPPREFIX="$sub_tmp/zsh" LANES_SCRATCH="$sub_tmp" \
    LANES_CHECK_CMD="false" LANES_VERCEL_PROJECT="fake-project" LANES_BASE_BRANCH="custom-main" \
    LANES_COMMANDER="claude" LANES_REVIEW_MAX_ROUNDS="9" LANES_STALL_MINUTES="999" LANES_CHECK_INTERVAL_MIN="60" \
    CLAUDE_EFFORT="low" CLAUDE_REVIEW_TOOLS="Edit" CLAUDE_NO_PREAMBLE="1" GEMINI_NO_PREAMBLE="1" \
    PYTHONPYCACHEPREFIX="$T/fake-pyc" CHK_CACHE="$T/fake-cache.tsv" \
    "${runner[@]}" "$KIT/$rel" > "$sub_tmp.log" 2>&1 || rc=$?
  (( rc == 0 )) || { tail -20 "$sub_tmp.log" >&2; fail "作り物の汚染環境・未ログイン HOME の下で $rel が失敗（rc=$rc）"; }
  pyc_after="$(pycache_state "$LANES_DIR")"
  [[ ! -e "$leak" && ! -e "$T/zshenv-leaked" && "$pyc_after" == "$pyc_before" ]] \
    || fail "$rel の実行中に lanes.conf・.zshenv の読込または lanes/__pycache__ の新規作成・変更があった"
  pass "直接実行で緑・汚染設定とキャッシュ変化なし: $rel"
}

for rel in \
  "lanes/tests/test-stop-guard.sh" \
  "lanes/tests/test-cleanup-pg-failures.sh"; do
  run_direct_test "$rel"
done

typeset -a partial_reasons
partial_reasons=()
if /bin/ps -p "$$" >/dev/null 2>&1; then
  for rel in \
    "lanes/tests/test-chk-run.sh" \
    "lanes/tests/test-chk-regressions.sh" \
    "lanes/tests/test-lanes-monitor.sh" \
    "lanes/tests/test-prepare-screen-qa.sh" \
    "lanes/tests/test-review-dedup.sh"; do
    run_direct_test "$rel"
  done
  if /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny file-write*)' /usr/bin/true 2>/dev/null; then
    run_direct_test "lanes/tests/test-gemini-launcher.sh"
  else
    partial_reasons+=("入れ子の sandbox-exec が制限されているため test-gemini-launcher.sh の直接通し実行は省略")
  fi
else
  partial_reasons+=("端末サンドボックス内で /bin/ps と入れ子の sandbox-exec が制限されているため、6 本の直接通し実行は省略（--verify と selftest.sh で実行）")
fi

(( ! ${#partial_reasons} )) || print -r -- "LANES_PARTIAL: ${(j:・:)partial_reasons}"
print -r -- "PASS: $count 件"
