#!/bin/zsh -f
# テストをどこから回しても（直接・selftest.sh・親テストの子として）、selftest.sh と同じ共通部品（env -i＋一時 HOME）で必ず起動し直して
# 隔離されることのテスト（Issue #25）。起動し直しを省く判定は無く、起動し直した子だけが先頭の内部用の引数で自分だと分かる。
# 実行: zsh -f lanes/tests/test-conf-isolate.sh
# 確かめること:
#   1. 対照（守りが無い場合）: 作り物の lanes.conf（XDG_CONFIG_HOME）・BASH_ENV・HOME/.zshenv・HOME/.gitconfig（失敗する hooksPath）・
#      システム設定 GIT_CONFIG_SYSTEM（trace2.normalTarget・失敗 hooksPath）・書込不可の TMPPREFIX を置くと、隔離なしではそれぞれが実際に読まれ・発動・失敗して結果が変わる
#      （対照でも本物の git のシステム設定は読まない。使わない対照では空の作り物を GIT_CONFIG_SYSTEM で明示する）
#   2. 直接実行で、zsh / bash の両方とも lanes_test_conf_isolate が env -i＋一時 HOME＋TMPPREFIX＋GIT_CONFIG_NOSYSTEM=1 で起動し直し、
#      呼び出し元に前の形の印（LANES_TEST_ISOLATED=1・_LANES_TEST_ISOLATED）・中身の合う証票（生きている無関係な番号・範囲外の番号 4294967296）・
#      印に似た環境変数が残っていても必ず隔離すること。
#      子の bash（BASH_ENV）・-f 無しの子の zsh（HOME/.zshenv・ZDOTDIR/.zshenv）・zsh のヒアドキュメント（TMPPREFIX）・
#      git commit とシステム設定（HOME/.gitconfig・GIT_CONFIG_NOSYSTEM=1。明示した GIT_CONFIG_GLOBAL・GIT_CONFIG は効く）・
#      Gemini 未ログインの呼び出し元 HOME・Python バイトコード出力・設定ファイル・汚染環境変数を遮断し、名前を決めたテストの制御の値だけを渡すこと。
#      隔離済みの親から呼んだ子テストも必ず隔離し直し、制御の値（空の LANES_TEST_SOCKET_ROOT を含む）だけが届き、ほかの変数と親の一時 HOME は届かないこと。
#      ソケット逃がし先未指定時は元の浅い一時領域を使い（指定は、リンクの絶対パスはそのまま・相対パスは作業場所からの絶対パスで届く）、
#      成功（0）なら作業領域ごと消し、77 か、呼び出し元が LANES_TEST_KEEP_TMP=1 を付けた 0 なら子が一時領域に残したものを消さず
#      （一時 HOME と偽 gh だけ消す）、その値は子へ届かないこと。
#      生成・起動・一時領域のパスに $ や " や | や空白を含んでも壊れないこと
#      （パスは区切り文字で切り分けず、子の中で比べるか別々のファイルで受け取る）。ソケットの上限はバイト数で測る（日本語の場所でも）
#   3. 一時フォルダを作れない環境（書込不可の TMPDIR / LANES_SCRATCH）では、子の本体へ到達せず非 0 で即終了すること。
#      lanes_test_git_unset は一時ファイル無しで GIT_* / GIT_CONFIG* を除去できること。不正引数は exit 2
#   4. selftest.sh（--every-profile を含む）が共通関数を使い、外から渡す変数は README の 3 つだけ（LANES_LINT_KIT や
#      LANES_TEST_PG_FAILURE_EXPECTED 等は渡さない）で、壊した写し（小型キット内）では対象テストが起動して汚染・構成ずれで赤になること。
#      書込不可の TMPPREFIX から --every-profile 無しで回しても構成ごとのテストが 4 構成とも動き（selftest.sh 自身の TMPPREFIX）、
#      短いシンボリックリンクの TMPDIR ではソケットの逃がし先がリンク側の短いパスのままであること。
#      selftest.sh 自身の git も、git のシステム設定を読まない（GIT_CONFIG_NOSYSTEM=1）こと。その確かめ（偽の git の記録）は、
#      出力の空・非空ではなく終了コードで判定し、空の値・0・未設定の呼び出しが 1 回でもあれば赤にする（selftest.sh の写しで守りを外して確かめる）。
#      偽の git は 1 以外の呼び出しでは本物の git を起動しない（守りを外した試験でも、手元の本物のシステム設定に触れない）。
#      lanes/tests/test-*.sh 全本がコメントではない実行行の先頭で lanes_test_conf_isolate [--keep-tools] "$0" "$@"; shift を呼んでいること
#   5. 作り物の汚染環境・未ログイン偽 HOME の下で実テストを直接回して緑になり、既存の lanes/__pycache__/ を誤検出しないこと
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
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
git config --file "$T/fake-sys.gitconfig" trace2.normalTarget 2
git config --file "$T/fake-sys.gitconfig" core.hooksPath "$T/hooks"
git config --file "$T/fake-sys.gitconfig" user.name "SysLeaked"
# システム設定を使わない対照で、本物の git のシステム設定（/etc/gitconfig など）を読まないための空の作り物
: > "$T/empty-sys.gitconfig"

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
  GIT_CONFIG_SYSTEM="$T/empty-sys.gitconfig" /bin/bash "$LANES_DIR/chk-run.sh" "$T/wt" --query 2>&1)" || rc=$?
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
/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" GIT_CONFIG_SYSTEM="$T/empty-sys.gitconfig" \
  git -C "$T/ctl-repo" commit --allow-empty -qm "ctl" >/dev/null 2>&1 || rc_hook=$?
(( rc_hook != 0 )) || { chmod 700 "$T/ro"; fail "対照の .gitconfig（hooksPath / gpgSign）で git commit が失敗していない"; }
rc_sys=0
sys_val="$(/usr/bin/env -i HOME="$T/ok-tmp" GIT_CEILING_DIRECTORIES="$T" GIT_CONFIG_SYSTEM="$T/fake-sys.gitconfig" PATH="$SAFE_PATH" TMPDIR="$T/ok-tmp/" \
  git -C "$T/ok-tmp" config --get user.name 2>"$T/sys-ctl.err")" || rc_sys=$?
(( rc_sys == 0 )) && [[ "$sys_val" == "SysLeaked" && -s "$T/sys-ctl.err" ]] \
  || { chmod 700 "$T/ro"; fail "対照のシステム設定（GIT_CONFIG_SYSTEM / trace2.normalTarget）が効いていない: rc=$rc_sys val=$sys_val"; }
rm -rf -- "$T/wt/logs" "$leak" "$T/ctl-repo" "$T/sys-ctl.err"
pass "対照: 隔離が無ければ XDG_CONFIG_HOME・BASH_ENV・.zshenv・.gitconfig・システム設定・書込不可 TMPPREFIX が実際に効く"

# ---- 2. 直接実行での env -i＋一時 HOME＋TMPPREFIX＋必ず隔離し直す＋制御の値＋ソケット逃がし先＋子が残した調査ログの保持 ----
mkdir -p "$T/caller-cwd" "$T/sock-in"
print -r -- 'secret-word' > "$T/caller-cwd/rel-deny.txt"

# プローブは、本物のテストと同じ冒頭（自分の置き場所の _git-isolate.sh を読み、隔離の呼び出しの後で shift）にするため、
# _git-isolate.sh とスタブの写しを置いたフォルダ（<root>/lanes/tests）の中に生成する。本体はシングルクォートのヒアドキュメントで固定し、
# 一時パスはスクリプト文字列に埋め込まず位置引数で渡す。引数: <mode> <t_dir> <lanes_dir> [extra...]（lanes_dir はキットの本体を回す場所）
make_probe_kit() {   # <root>: <root>/lanes/tests に _git-isolate.sh とスタブの写しを置く
  mkdir -p "$1/lanes/tests"
  cp "$LANES_DIR/tests/_git-isolate.sh" "$1/lanes/tests/_git-isolate.sh"
  cp -R "$LANES_DIR/tests/stubs" "$1/lanes/tests/stubs"
}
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
source "$(cd "$(dirname "$0")" && pwd -P)/_git-isolate.sh"; lanes_test_conf_isolate --keep-tools "$0" "$@"; shift; pre_nosys="${GIT_CONFIG_NOSYSTEM:-}"; lanes_test_git_isolate
EOF_HEAD_KEEP
  else
    cat >> "$dest" <<'EOF_HEAD_PLAIN'
set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd -P)/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; pre_nosys="${GIT_CONFIG_NOSYSTEM:-}"; lanes_test_git_isolate
EOF_HEAD_PLAIN
  fi
  cat >> "$dest" <<'EOF_PROBE_BODY'
mode="$1"
t_dir="$2"
lanes_dir="$3"
probe_dir="$(cd "$(dirname "$0")" && pwd -P)"
case "$mode" in
  rc77) exit 77 ;;
  rc5) exit 5 ;;
  rc77keep|rc0keep)
    # 子が一時領域に残した調査ログ（$4 に場所）と一時 HOME（$5）は、区切り文字で並べず別々のファイルへ書く。終了コードは 77 か 0。
    # LANES_TEST_KEEP_TMP は呼び出し元の隔離の後片付けにだけ効き、子へは届かない
    [ -z "${LANES_TEST_KEEP_TMP+x}" ] || { echo "LANES_TEST_KEEP_TMP reached the child" >&2; exit 35; }
    mkdir -p "$TMPDIR/diag"
    printf 'kept\n' > "$TMPDIR/diag/reason.log"
    printf '%s' "$TMPDIR/diag" > "$4"
    printf '%s' "$HOME" > "$5"
    [ "$mode" = rc0keep ] && exit 0
    exit 77 ;;
  tools)
    printf '%s\n' "$LANES_TOOLS|${LANES_TEST_TOOLS-}"
    exit 0 ;;
  sockdef)
    # 期待するソケットの逃がし先（$4）と子の中で比べる（パスを区切り文字で切り分けない）
    [ "${LANES_TEST_SOCKET_ROOT:-}" = "$4" ] || { printf 'bad socket root: %s\n' "${LANES_TEST_SOCKET_ROOT:-}" >&2; exit 34; }
    printf 'sockdef_ok\n'
    exit 0 ;;
  parent_child)
    # 隔離済みの親から呼んだ子プローブも必ず隔離し直す。親が付けた値のうち、名前を決めた制御の値（空の LANES_TEST_SOCKET_ROOT・
    # 空の FAKE_PY_GROW を含む）だけが届き、ほかの変数（PARENT_ONLY_VAR）と親の一時 HOME は届かない
    PARENT_ONLY_VAR="must_not_reach" LANES_TEST_SOCKET_ROOT="" PG_TEST_FAILURE="from-parent" FAKE_PY_GROW="" \
      "$0" child_verify "$t_dir" "$lanes_dir" "$HOME"
    exit 0 ;;
  child_verify)
    [ -z "${PARENT_ONLY_VAR+x}" ] || { echo "child got PARENT_ONLY_VAR" >&2; exit 32; }
    [ -n "${LANES_TEST_SOCKET_ROOT+x}" ] && [ -z "$LANES_TEST_SOCKET_ROOT" ] || { echo "child socket root not empty-set" >&2; exit 32; }
    [ "${PG_TEST_FAILURE-}" = "from-parent" ] && [ -n "${FAKE_PY_GROW+x}" ] && [ -z "$FAKE_PY_GROW" ] || { echo "child control values lost" >&2; exit 32; }
    [ "$HOME" != "$4" ] && [ -d "$HOME/.gemini/antigravity-cli" ] || { echo "child kept parent HOME" >&2; exit 32; }
    printf 'child_ok\n'
    exit 0 ;;
  tricky_paths)
    # 生成・起動・一時領域のパスに $ や " や | や空白を含んでも、位置引数と環境変数のまま届く（展開・構文破壊・切り分けが起きない）
    [ -d "$t_dir" ] && [ "$4" = 'arg-$CASH-"quote" end' ] || exit 33
    [ "$CLAUDE_BIN" = "$lanes_dir/tests/stubs/claude" ] && [ "$probe_dir" = "$lanes_dir/tests" ] && [ "$(pwd -P)" = "$t_dir" ] || exit 33
    case "$TMPDIR" in "$t_dir"/run/*) ;; *) exit 33 ;; esac
    printf 'tricky_ok\n'
    exit 0 ;;
  args)
    [ ! -t 0 ] && [ -z "$(cat)" ] || { echo "stdin not empty" >&2; exit 31; }
    printf 'pwd=%s|argc=%d|a4=%s|a5=%s|a6=%s\n' "$(pwd -P)" "$#" "$4" "$5" "$6"
    exit 0 ;;
esac

# 1) 自身と子の bash・-f 無しの子の zsh のどれでも汚染変数・前の形の印・BASH_ENV・.zshenv・非対象変数が残らない
for gone in LANES_TEST_ISOLATED _LANES_TEST_ISOLATED _LANES_TEST_REEXEC BASH_ENV ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME PYTHONPYCACHEPREFIX CUSTOM_CALLER_VAR \
    GIT_CONFIG_SYSTEM LANES_LINT_KIT LANES_TEST_CUSTOM \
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

# 3) 一時 HOME（.config と空の .gemini/antigravity-cli）・LANES_CONF・偽 gh・スタブ CLI・名前を決めた制御の値の確認
[ "$HOME" != "$t_dir/fakehome" ] && [ -d "$HOME/.config" ] && [ -d "$HOME/.gemini/antigravity-cli" ] && [ ! -e "$HOME/.lanes-iso.live" ] || exit 15
[ "$LANES_CONF" = "$HOME/.config/lanewright/lanes.conf" ] && [ ! -e "$LANES_CONF" ] || exit 16
[ "$LANES_NOTIFY" = "0" ] && [ "$PYTHONDONTWRITEBYTECODE" = "1" ] && [ "$GIT_ALLOW_PROTOCOL" = "file" ] && [ "$pre_nosys" = "1" ] && [ "$GIT_CONFIG_NOSYSTEM" = "1" ] || exit 17
[ "$CLAUDE_BIN" = "$probe_dir/stubs/claude" ] && [ "$CODEX_BIN" = "$probe_dir/stubs/codex" ] && [ "$GEMINI_BIN" = "$probe_dir/stubs/agy" ] || exit 18
[ "$LANES_TEST_SOCKET_ROOT" = "$t_dir/sock-in" ] && [ "$LANES_TEST_PGBIN" = "$t_dir/pgbin" ] && [ "$LANES_TEST_SOCKET_LIMIT" = "103" ] || exit 19
[ "$LANES_PRIVATE_DENYLIST" = "$t_dir/caller-cwd/rel-deny.txt" ] && [ "$LANES_LINT_STRICT" = "1" ] && [ "$TEST_CHK_RUN_ROOT" = "$t_dir/chk-root" ] || exit 20
[ "$LANES_TEST_PG_FAILURE_EXPECTED" = "1" ] && [ "$PG_TEST_FAILURE" = "pgf" ] && [ "$FAKE_PY_GROW" = "hop:" ] && [ "$FAKE_PY_DIR" = "$t_dir" ] \
  && [ "$LANES_TEST_TOOLS" = "$LANES_TOOLS" ] || exit 20
rc_gh=0; gh auth status >/dev/null 2>&1 || rc_gh=$?
[ "$rc_gh" = "4" ] || { echo "gh rc=$rc_gh" >&2; exit 21; }

# 4) 一時 HOME と GIT_CONFIG_NOSYSTEM=1 で、システム設定（trace2・hooksPath）を読まず標準エラーも空で動き、明示した GIT_CONFIG_GLOBAL・GIT_CONFIG は効く
mkdir -p "$TMPDIR/g"
git -C "$TMPDIR/g" init -q -b main; lanes_test_assert_repo "$TMPDIR/g"
git -C "$TMPDIR/g" config user.name "Test User"; git -C "$TMPDIR/g" config user.email "you@example.com"
GIT_CONFIG_SYSTEM="$t_dir/fake-sys.gitconfig" git -C "$TMPDIR/g" commit --allow-empty -qm "test: isolated commit" 2>"$TMPDIR/g-sys.err"
[ ! -s "$TMPDIR/g-sys.err" ] || { echo "system trace2 leaked to stderr" >&2; exit 26; }
git config --file "$TMPDIR/custom-glb.cfg" user.name "Explicit Global"
git config --file "$TMPDIR/custom-one.cfg" custom.probe "explicit-one"
glb_u="$(GIT_CONFIG_SYSTEM="$t_dir/fake-sys.gitconfig" GIT_CONFIG_GLOBAL="$TMPDIR/custom-glb.cfg" git config --global --get user.name 2>>"$TMPDIR/g-sys.err")"
one_v="$(GIT_CONFIG_SYSTEM="$t_dir/fake-sys.gitconfig" GIT_CONFIG="$TMPDIR/custom-one.cfg" git config --get custom.probe 2>>"$TMPDIR/g-sys.err")"
[ "$glb_u" = "Explicit Global" ] && [ "$one_v" = "explicit-one" ] && [ ! -s "$TMPDIR/g-sys.err" ] || { echo "explicit git config broken: $glb_u|$one_v" >&2; exit 26; }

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
# このプローブが一時領域に作ったもの（一時リポ・ログ）は消さずに終える。成功（0）なら隔離の後片付けが作業フォルダごと消す
printf '%s\n' "$py_val"
EOF_PROBE_BODY
  chmod +x "$dest"
}

# 前の形の印・証票の作り物を fakehome に置く。中身の合う証票（印の値と一致し、番号はこのテスト自身の $$ = 生きている無関係なプロセス）と、
# 番号が範囲外（4294967296。Mac の zsh の kill -0 が成功する値）のもの。今の作りは印・証票・番号を見ないので、どれが残っていても必ず隔離する
# （32 桁の値は固有名・ID 検査に掛からないよう 16 桁 2 つを実行時に連結）
spoof_half="0123456789abcdef"
spoof_val="${spoof_half}${spoof_half}"
print -r -- "lanes-isolated:$spoof_val:$$" > "$T/fakehome/.lanes-iso.live"
print -r -- "lanes-isolated:$spoof_val:4294967296" > "$T/fakehome/.lanes-iso.big"
print -r -- 'lanes-isolated:.lanes-iso.oldfmt' > "$T/fakehome/.lanes-iso.oldfmt"

dirty_caller_env=(
  LANES_TEST_ISOLATED="1"
  GIT_CONFIG_NOSYSTEM="0" GIT_CONFIG_SYSTEM="$T/fake-sys.gitconfig"
  HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh"
  XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state"
  LANES_CONF="$T/caller.conf" CONF_ISOLATE_LEAK="$leak" ZSHENV_MARK="$T/zshenv-leaked"
  PATH="$SAFE_PATH" TMPDIR="$T/run-root" TMPPREFIX="$T/ro/zsh"
  CUSTOM_CALLER_VAR="should_not_pass"
  LANES_LINT_KIT="$T/lint-kit" LANES_TEST_CUSTOM="leaked"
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
  LANES_TEST_PG_FAILURE_EXPECTED="1" PG_TEST_FAILURE="pgf" FAKE_PY_GROW="hop:" FAKE_PY_DIR="$T"
  LANES_TOOLS="claude codex"
)

pk="$T/probe-kit"
make_probe_kit "$pk"
for sh_kind in zsh bash; do
  mkdir -p "$T/run-root"
  rm -f -- "$leak" "$T/zshenv-leaked"
  if [[ "$sh_kind" == zsh ]]; then runner=(/bin/zsh -f); else runner=(/bin/bash); fi
  probe="$pk/lanes/tests/probe-$sh_kind.sh"; probe_keep="$pk/lanes/tests/probe-$sh_kind-keep.sh"
  make_probe_script "$sh_kind" "plain" "$probe"
  make_probe_script "$sh_kind" "keep" "$probe_keep"

  # LANES_TEST_ISOLATED=1 と書込不可 TMPPREFIX="$T/ro/zsh" が付いた状態からの直接実行
  got="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の直接実行隔離に失敗（LANES_TEST_ISOLATED=1・書込不可 TMPPREFIX・GIT_CONFIG_NOSYSTEM=1・制御の値などを確認）"; }
  [[ "$got" == "claude codex gemini||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind（--keep-tools 無し）の既定値・構成が期待と違う: $got"; }
  [[ ! -e "$leak" && ! -e "$T/zshenv-leaked" && ! -d "$T/fake-pyc" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind で設定ファイル・.zshenv・キャッシュ先が漏れた"; }
  [[ -z "$(ls -A "$T/run-root")" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の正常終了後に、隔離の作業領域（一時 HOME・偽 gh・テストが一時領域に残したもの）が残った"; }

  # 呼び出し元に前の形の印・中身の合う証票（生きている無関係な番号・範囲外の番号）・印に似た環境変数が残っていても、必ず隔離する
  for fake_iso in \
    "1" \
    ".lanes-iso.live:$spoof_val" \
    ".lanes-iso.big:$spoof_val" \
    ".lanes-iso.oldfmt:.lanes-iso.oldfmt"; do
    got_spoof="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" _LANES_TEST_ISOLATED="$fake_iso" _LANES_TEST_REEXEC="1" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
      || { chmod 700 "$T/ro"; fail "$sh_kind で前の形の印・証票（$fake_iso）付きの直接実行が隔離されず失敗"; }
    [[ "$got_spoof" == "claude codex gemini||ESCALATE" && ! -e "$leak" && ! -e "$T/zshenv-leaked" ]] \
      || { chmod 700 "$T/ro"; fail "$sh_kind で前の形の印・証票（$fake_iso）で隔離が省かれた"; }
  done

  # 隔離済みの親テストから呼んだ子テストも必ず隔離し直し、名前を決めた制御の値（空の LANES_TEST_SOCKET_ROOT を含む）だけが届く
  got_child="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" parent_child "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の親テスト→子テストの隔離・制御の値の受け渡しに失敗"; }
  [[ "$got_child" == "child_ok" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の子テスト出力が想定外: $got_child"; }

  # 呼び出し元 HOME にスキルがあっても一時 HOME へ切り替わるため lanes_gemini_read_allow に混入しない
  mkdir -p "$T/fakehome-skill/.gemini/antigravity-cli/skills/fake-skill" "$T/fakehome-skill/.config"
  print -r -- '# fake' > "$T/fakehome-skill/.gemini/antigravity-cli/skills/fake-skill/SKILL.md"
  got_skill="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" HOME="$T/fakehome-skill" "${runner[@]}" "$probe" check "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind（スキル付き HOME）の直接実行隔離に失敗"; }
  [[ "$got_skill" == "claude codex gemini||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind（スキル付き HOME）の結果が期待と違う: $got_skill"; }

  # 構成: --keep-tools は呼び出し元の LANES_TOOLS、--keep-tools 無しは LANES_TEST_TOOLS（無ければ既定）。どちらも子へ LANES_TEST_TOOLS で引き継ぐ
  got_keep="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe_keep" check "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind --keep-tools の直接実行隔離に失敗"; }
  [[ "$got_keep" == "claude codex||ESCALATE" ]] || { chmod 700 "$T/ro"; fail "$sh_kind --keep-tools が呼び出し元の LANES_TOOLS を引き継いでいない: $got_keep"; }
  got_tt="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" LANES_TEST_TOOLS="claude gemini" "${runner[@]}" "$probe" tools "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の LANES_TEST_TOOLS 付きの直接実行に失敗"; }
  got_tt_keep="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" LANES_TEST_TOOLS="claude gemini" "${runner[@]}" "$probe_keep" tools "$T" "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind --keep-tools の LANES_TEST_TOOLS 付きの直接実行に失敗"; }
  [[ "$got_tt" == "claude gemini|claude gemini" && "$got_tt_keep" == "claude codex|claude codex" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind の構成の決め方が想定外（--keep-tools 無し: $got_tt / 有り: $got_tt_keep）"; }

  # 生成・起動・一時領域のパスに $ や " や | や空白を含む場所: 共通部品とスタブの写しを置き、プローブもその中に生成して、そこから起動する
  # （生成時にパスをシェルのコードへ埋め込むと、ここで構文が壊れる）
  tricky_root="$T/dir-\$CASH-\"quote\"|pipe space-$sh_kind"
  make_probe_kit "$tricky_root"
  mkdir -p "$tricky_root/run"
  tricky_probe="$tricky_root/lanes/tests/probe.sh"
  make_probe_script "$sh_kind" "plain" "$tricky_probe"
  tricky_out="$(cd "$tricky_root" && /usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$tricky_root/run" "${runner[@]}" "$tricky_probe" tricky_paths "$tricky_root" "$tricky_root/lanes" 'arg-$CASH-"quote" end')" \
    || { chmod 700 "$T/ro"; fail "$sh_kind で生成・起動・一時領域のパスの \$ や \" や | が壊れた"; }
  [[ "$tricky_out" == "tricky_ok" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の特殊文字パス確認が想定外: $tricky_out"; }

  # ソケット逃がし先未指定時は lt.XXXXXX ではなく元の浅い一時領域（TMPDIR / LANES_SCRATCH の実パス）になる。期待値は子へ渡して子の中で比べる
  sockdef_out="$(cd "$T/caller-cwd" && /usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$tricky_root/run" "${runner[@]}" "$tricky_probe" sockdef "$tricky_root" "$tricky_root/lanes" "$tricky_root/run")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の既定ソケット逃がし先が元の浅い一時領域でない（| を含む場所）"; }
  [[ "$sockdef_out" == "sockdef_ok" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の既定ソケット逃がし先確認が想定外: $sockdef_out"; }
  # 指定したソケットの逃がし先: 絶対パスはシンボリックリンクを展開せずそのまま（起動し直すたびに長い実体へ延びない）、
  # 相対パスは呼び出し元の作業場所を前に付けた絶対パスで届く
  mkdir -p "$T/sock-real-directory-$sh_kind" "$T/caller-cwd/rel-sock"
  ln -sfn "$T/sock-real-directory-$sh_kind" "$T/sock-link-$sh_kind"
  sockabs_out="$(cd "$T/caller-cwd" && /usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/run-root" LANES_TEST_SOCKET_ROOT="$T/sock-link-$sh_kind" "${runner[@]}" "$probe" sockdef "$T" "$LANES_DIR" "$T/sock-link-$sh_kind")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind で指定したソケット逃がし先（リンク）が、リンク側のパスのまま届かない"; }
  sockrel_out="$(cd "$T/caller-cwd" && /usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" TMPDIR="$T/run-root" LANES_TEST_SOCKET_ROOT="rel-sock" "${runner[@]}" "$probe" sockdef "$T" "$LANES_DIR" "$T/caller-cwd/rel-sock")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind で相対パスのソケット逃がし先が、呼び出し元の作業場所からの絶対パスで届かない"; }
  [[ "$sockabs_out" == "sockdef_ok" && "$sockrel_out" == "sockdef_ok" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind の指定ソケット逃がし先確認が想定外: $sockabs_out / $sockrel_out"; }
  [[ -z "$(ls -A "$T/run-root")" ]] || { chmod 700 "$T/ro"; fail "$sh_kind のソケット逃がし先の確認の後に一時フォルダが残った"; }

  # 位置引数（空白・空文字・--keep-tools を含む）・作業場所・標準入力（/dev/null）・終了コード（何も残さない 77 と 5 は作業領域ごと片付く）
  arg_out="$(cd "$T/caller-cwd" && print -r -- 'unexpected-stdin' | /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" args "$T" "$LANES_DIR" "a b" "" "--keep-tools")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の引数・stdin 伝達に失敗"; }
  [[ "$arg_out" == "pwd=${T}/caller-cwd|argc=6|a4=a b|a5=|a6=--keep-tools" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の引数・作業場所が変わった: $arg_out"; }
  rc77=0; (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc77 "$T" "$LANES_DIR") || rc77=$?
  rc5=0;  (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc5 "$T" "$LANES_DIR")  || rc5=$?
  (( rc77 == 77 && rc5 == 5 )) || { chmod 700 "$T/ro"; fail "$sh_kind の終了コード伝達に失敗（rc77=$rc77 rc5=$rc5）"; }
  [[ -z "$(ls -A "$T/run-root")" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の空の 77 / 5 の後に一時フォルダが残った"; }

  # 子が一時領域に残した調査ログは、77 なら残り、0 なら呼び出し元が LANES_TEST_KEEP_TMP=1 を付けたとき（親テストが成功した子の調査ログを
  # 後から読むとき）だけ残る。どちらも一時 HOME と偽 gh は消える。付けずに 0 で終わったら、作業フォルダごと消えて何も残らない。
  # | を含む一時領域で回す。調査ログの場所と一時 HOME は別々のファイルで受け取る
  for keep_kind in rc77keep rc0keep rc0wipe; do
    rck=0; keep_env=(); probe_mode="$keep_kind"; want_rc=77
    [[ "$keep_kind" == rc0keep ]] && keep_env=(LANES_TEST_KEEP_TMP=1)
    [[ "$keep_kind" == rc0wipe ]] && probe_mode=rc0keep
    [[ "$keep_kind" == rc77keep ]] || want_rc=0
    (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${keep_env[@]}" TMPDIR="$tricky_root/run" "${runner[@]}" "$tricky_probe" "$probe_mode" "$tricky_root" "$tricky_root/lanes" "$T/outk-diag" "$T/outk-home") || rck=$?
    # プローブが途中で止まって書かなかったときは空として扱い、下の FAIL で終了コードを出す（ここで読めずに落ちない）
    diagk=""; homek=""
    [[ -f "$T/outk-diag" ]] && diagk="$(< "$T/outk-diag")"
    [[ -f "$T/outk-home" ]] && homek="$(< "$T/outk-home")"
    if [[ "$keep_kind" == rc0wipe ]]; then
      (( rck == 0 )) && [[ "$diagk" == "$tricky_root/run/"* && ! -e "$diagk" && -z "$(ls -A "$tricky_root/run")" ]] \
        || { chmod 700 "$T/ro"; fail "$sh_kind で、LANES_TEST_KEEP_TMP 無しで成功した子の一時領域が残った（rc=$rck diag=$diagk）"; }
    else
      (( rck == want_rc )) && [[ "$diagk" == "$tricky_root/run/"* && -f "$diagk/reason.log" && -n "$homek" && ! -d "$homek" && ! -d "${homek%/h}/g" ]] \
        || { chmod 700 "$T/ro"; fail "$sh_kind の $keep_kind で、子が残した調査ログが消えたか、一時 HOME・偽 gh が残った（rc=$rck diag=$diagk）"; }
    fi
    rm -rf -- "$tricky_root/run"/*(N) "$T/outk-diag" "$T/outk-home"
  done
  rm -rf -- "$T/run-root"/*(N) "$tricky_root"
  pass "$sh_kind: 前の形の印・中身の合う証票（生きている番号・範囲外の番号）でも必ず隔離し、親→子も隔離し直して制御の値だけを渡し、子が残した調査ログを保つ"
done

# 75 バイト相当の浅い一時領域（上限 = base のバイト数 + 28）で test-scratch-cleanup.sh をソケット未指定で直接実行すると、
# 元の浅い一時領域の下に p.XXXXX（base のバイト数 + 23 ≦ 上限）を作って PG 起動経路へ進み、上限超過時（77）は原因調査ログが消えずに残る。
# 一時領域の名前に日本語を入れ、上限も test-scratch-cleanup.sh と同じ測り方（os.fsencode のバイト数）で求める。日本語 4 文字は文字数とバイト数が
# 8 バイト違い、上限の余裕（28 - 23 = 5 バイト）より大きいので、文字数で求めると上限が足りず 77 に落ちる
depth_base="$T/sock-深い場所"
mkdir -p "$T/pg-mock" "$depth_base"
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
depth_bytes="$(python3 -I -c 'import os, sys; print(len(os.fsencode(sys.argv[1])))' "$depth_base")"
depth_limit=$(( depth_bytes + 28 ))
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
pass "直接実行の test-scratch-cleanup.sh: 75 バイト相当の浅い逃がし先（日本語の場所・バイト数で測る）で PG 経路に届き、exit 77 の原因調査用ログも保持される"

# ---- 3. 一時ディレクトリを作れないときは子の本体へ到達せず非 0 で止まる。git 変数除去は一時ファイル不要 ----
# 専用の子: 隔離の呼び出しの直後の最初の処理で、本体に着いた印（<自分のパス>.ran。引数の位置に依らない）を書く。
# 隔離が誤って成功を返しても、誤った場所で起動し直しても、印が書かれて赤になる（git の設定は 2 節と 4 節で別に確かめる）
write_ro_child() {
  local sh_line="$1" dest="$2"
  print -r -- "$sh_line" > "$dest"
  cat >> "$dest" <<'EOF_RO_CHILD'
set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd -P)/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"
: > "$0.ran"
shift
exit 0
EOF_RO_CHILD
  chmod +x "$dest"
}
write_ro_child '#!/bin/zsh -f' "$pk/lanes/tests/ro-child-zsh.sh"
write_ro_child '#!/bin/bash' "$pk/lanes/tests/ro-child-bash.sh"

for sh_kind in zsh bash; do
  if [[ "$sh_kind" == zsh ]]; then
    ro_child="$pk/lanes/tests/ro-child-zsh.sh"; runner=(/bin/zsh -f); runner_c=(/bin/zsh -fc)
  else
    ro_child="$pk/lanes/tests/ro-child-bash.sh"; runner=(/bin/bash); runner_c=(/bin/bash -c)
  fi
  body_ran="$ro_child.ran"
  rm -f -- "$body_ran"
  # 対照: 書込可能な TMPDIR なら子の本体に到達して body_ran を作り exit 0 になる
  /usr/bin/env -i HOME="$T/fakehome" TMPDIR="$T/ok-tmp" TMPPREFIX="$T/ok-tmp/zsh" PATH="$SAFE_PATH" \
    "${runner[@]}" "$ro_child" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の専用プローブが書込可能な TMPDIR で動かない"; }
  [[ -e "$body_ran" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の専用プローブが body_ran を作らない（用意が誤り）"; }
  rm -f -- "$body_ran"

  # 本試験: TMPDIR 書込不可、および LANES_SCRATCH 書込不可（TMPDIR は書込可能でも勝手に逃げない）で本体未到達・非 0
  rc_ro1=0; rc_ro2=0
  /usr/bin/env -i HOME="$T/fakehome" TMPDIR="$T/ro" TMPPREFIX="$T/ro/zsh" LANES_CHECK_CMD="leaked" PATH="$SAFE_PATH" \
    "${runner[@]}" "$ro_child" >/dev/null 2>&1 || rc_ro1=$?
  /usr/bin/env -i HOME="$T/fakehome" LANES_SCRATCH="$T/ro" TMPDIR="$T/ok-tmp" TMPPREFIX="$T/ro/zsh" LANES_CHECK_CMD="leaked" PATH="$SAFE_PATH" \
    "${runner[@]}" "$ro_child" >/dev/null 2>&1 || rc_ro2=$?
  (( rc_ro1 != 0 && rc_ro2 != 0 )) && [[ ! -e "$body_ran" ]] \
    || { chmod 700 "$T/ro"; fail "$sh_kind で一時領域作成不可なのに停止しないか子の本体に到達した（$rc_ro1 / $rc_ro2）"; }

  # lanes_test_git_unset は TMPDIR=/dev/null・TMPPREFIX 書込不可でも失敗せず GIT_* と GIT_CONFIG* を外す
  git_unset_out="$(/usr/bin/env -i TMPDIR=/dev/null TMPPREFIX="$T/ro/zsh" GIT_DIR=/x GIT_WORK_TREE=/y GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/evil GIT_CONFIG_GLOBAL=/evil GIT_CONFIG_SYSTEM=/evil GIT_CONFIG_NOSYSTEM=0 PATH="$SAFE_PATH" \
    "${runner_c[@]}" 'set -euo pipefail; source "$1/tests/_git-isolate.sh"; lanes_test_git_unset; printf "%s|%s|%s|%s|%s" "${GIT_DIR-U}" "${GIT_CONFIG_COUNT-U}" "${GIT_CONFIG_GLOBAL-U}" "${GIT_CONFIG_SYSTEM-U}" "${GIT_CONFIG_NOSYSTEM-U}"' _ "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の lanes_test_git_unset が一時ファイル不可条件で失敗"; }
  [[ "$git_unset_out" == "U|U|U|U|U" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の lanes_test_git_unset が変数を残した: $git_unset_out"; }

  # 不明なオプション・スクリプト未指定・無いスクリプトは exit 2（内部用の引数が付いていても同じ。引数の検査を先に行う）
  rc_bad1=0; rc_bad2=0; rc_bad3=0; rc_bad4=0
  ( "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate --bogus "$2"' _ "$LANES_DIR" "$ro_child" ) >/dev/null 2>&1 || rc_bad1=$?
  ( "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate' _ "$LANES_DIR" ) >/dev/null 2>&1 || rc_bad2=$?
  ( "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate --bogus "$2" --lanes-internal-reexec' _ "$LANES_DIR" "$ro_child" ) >/dev/null 2>&1 || rc_bad3=$?
  ( "${runner_c[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate "$2" --lanes-internal-reexec' _ "$LANES_DIR" "$T/no-such-script.sh" ) >/dev/null 2>&1 || rc_bad4=$?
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
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate --keep-tools "$0" "$@"; shift; lanes_test_git_isolate
EOF_ST_KEEP
  else
    cat >> "$dest" <<'EOF_ST_PLAIN'
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; shift; lanes_test_git_isolate
EOF_ST_PLAIN
  fi
  print -r -- "log_name=${(qq)log_name}" >> "$dest"
  cat >> "$dest" <<'EOF_ST_BODY'
out_dir="${0:A:h:h:h:h}"
source "${0:A:h:h}/lanes.env"
[[ "$LANES_CONF" == "$HOME/.config/lanewright/lanes.conf" && -d "$HOME/.gemini/antigravity-cli" ]] || exit 12
[[ "${TMPPREFIX:-}" == "${TMPDIR%/}/zsh" && "$PYTHONDONTWRITEBYTECODE" == 1 && "${GIT_ALLOW_PROTOCOL:-}" == file && "${GIT_CONFIG_NOSYSTEM:-}" == 1 ]] || exit 12
# selftest.sh が外から受け取るのは README の 3 つだけ（LANES_LINT_KIT や LANES_TEST_* 全体・TEST_CHK_RUN_ROOT・GIT_CONFIG_SYSTEM は届かない）
[[ -n "${LANES_PRIVATE_DENYLIST:-}" && "${LANES_PRIVATE_DENYLIST}" == /*/rel-deny.txt ]] || exit 13
[[ -n "${LANES_TEST_SOCKET_ROOT:-}" && "${LANES_LINT_STRICT:-}" == 1 && "${LANES_TEST_TOOLS:-}" == "$LANES_TOOLS" ]] || exit 13
if [[ -n "${CUSTOM_CALLER_VAR:-}${BASH_ENV:-}${ZDOTDIR:-}${GIT_CONFIG_SYSTEM:-}${LANES_LINT_KIT:-}${LANES_TEST_PG_FAILURE_EXPECTED:-}${LANES_TEST_PGBIN:-}${LANES_TEST_SOCKET_LIMIT:-}${LANES_TEST_CUSTOM:-}${TEST_CHK_RUN_ROOT:-}" ]]; then
  print -u2 -- "PROBE_POLLUTED: unexpected env leaked into selftest child"
  exit 13
fi
[[ "$(/bin/bash -c 'printf "%s" "${LANES_CHECK_CMD-}"')" == "" ]] || exit 14
[[ "$(/bin/zsh -c 'printf "%s" "${LANES_CHECK_CMD-}"')" == "" ]] || exit 15
git config --file "$TMPDIR/st-glb.cfg" user.name "Selftest Global"
[[ "$(GIT_CONFIG_SYSTEM="$out_dir/fake-sys.gitconfig" GIT_CONFIG_GLOBAL="$TMPDIR/st-glb.cfg" git config --global --get user.name 2>"$TMPDIR/st-git.err")" == "Selftest Global" && ! -s "$TMPDIR/st-git.err" ]] || exit 16
print -r -- "$LANES_TOOLS" >> "$out_dir/$log_name"
print -r -- "$LANES_TEST_SOCKET_ROOT" >> "$out_dir/${log_name%.log}-sock.log"
EOF_ST_BODY
  chmod +x "$dest"
}
write_selftest_probe "# 構成に依存しないプローブ" "plain" "st-plain.log" "$mini/lanes/tests/test-probe-plain.sh"
write_selftest_probe "# selftest: 構成ごと" "keep" "st-each.log" "$mini/lanes/tests/test-probe-each.sh"

# tests/ 直下のテスト（lanes_test_conf_isolate を持たず selftest.sh の lanes_test_exec_isolated だけで守られる形）
cat > "$mini/tests/test-probe-st-only.sh" <<'EOF_ST_ONLY'
#!/bin/zsh -f
set -euo pipefail
if [[ -n "${CUSTOM_CALLER_VAR:-}${BASH_ENV:-}${ZDOTDIR:-}${GIT_CONFIG_SYSTEM:-}${LANES_LINT_KIT:-}${LANES_TEST_PG_FAILURE_EXPECTED:-}${LANES_TEST_CUSTOM:-}" ]]; then
  print -u2 -- "PROBE_POLLUTED: selftest did not isolate tests/ child"
  exit 13
fi
[[ "${TMPPREFIX:-}" == "${TMPDIR%/}/zsh" ]] || { print -u2 -- "PROBE_BAD_TMPPREFIX: ${TMPPREFIX:-}"; exit 14; }
[[ "${GIT_ALLOW_PROTOCOL:-}" == file && "${GIT_CONFIG_NOSYSTEM:-}" == 1 ]] || { print -u2 -- "PROBE_BAD_GIT_ENV: ${GIT_ALLOW_PROTOCOL:-}|${GIT_CONFIG_NOSYSTEM:-}"; exit 15; }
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
    LANES_TEST_ISOLATED="1" GIT_CONFIG_NOSYSTEM="0" GIT_CONFIG_SYSTEM="$T/fake-sys.gitconfig" \
    HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" XDG_CONFIG_HOME="$T/xdg" \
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

# selftest.sh 自身の TMPPREFIX と、ソケットの逃がし先の短いパス: 書込不可の TMPPREFIX から --every-profile 無し・逃がし先未指定・
# TMPDIR が短いシンボリックリンク（実体は長い場所）で回す。構成ごとのプローブは <<< を使う構成判定を通って 4 回、構成に依らないプローブは 1 回だけ動き、
# テストへ届くソケットの逃がし先はリンク側の短いパス（<リンク>/st.XXXXXX）のまま（selftest.sh が TMPPREFIX を切り替えないと構成ごとの
# プローブが 1 回しか動かず、リンクを実体へ展開すると逃がし先が長くなって、どちらも赤）
mkdir -p "$T/st-tmp-real-directory-with-a-much-longer-name-for-sockets"
ln -s "$T/st-tmp-real-directory-with-a-much-longer-name-for-sockets" "$T/stl"
rm -f -- "$T/st-plain.log" "$T/st-each.log" "$T/st-plain-sock.log" "$T/st-each-sock.log"
# selftest.sh 自身の git（前後比較の git status など）も git のシステム設定を読まないことを、PATH の先頭に置いた偽の git で確かめる。
# 偽の git は、呼ばれたときの GIT_CONFIG_NOSYSTEM を記録し（未設定は unset、空の値は空の行）、1 のときだけ本物の git に渡す
# （1 以外では本物を起動せずに 97 で終える。守りを外した試験でも、手元の本物の git のシステム設定に触れない）。呼び出し元は GIT_CONFIG_NOSYSTEM=0 で来る
real_git="$(command -v git)" || fail "git が無い"
make_gitspy() {   # <dir>: <dir>/git を偽の git にする。記録は <dir>/calls.log
  mkdir -p "$1"
  print -r -- '#!/bin/sh' > "$1/git"
  print -r -- 'printf '"'"'%s\n'"'"' "${GIT_CONFIG_NOSYSTEM-unset}" >> "${0%/*}/calls.log"' >> "$1/git"
  print -r -- '[ "${GIT_CONFIG_NOSYSTEM-}" = 1 ] || { echo "偽の git: GIT_CONFIG_NOSYSTEM が 1 でない呼び出しなので、本物の git を起動しない" >&2; exit 97; }' >> "$1/git"
  print -r -- "exec ${(qq)real_git} \"\$@\"" >> "$1/git"
  chmod +x "$1/git"
}
# 偽の git の記録が 1 行以上あり、全部の行が「1」のときだけ真。出力の空・非空ではなく grep の終了コードで判定する
# （$(...) は改行を取り除くので、空の値の行（git は 0 と同じに扱い、システム設定を読む）を見逃す）。
# grep の終了コード: 0 = 1 以外の行がある / 1 = 無い / 2 = 読めない。1 のときだけ合格にする（読めないときも不合格）
nosys_all_one() {
  local rc=0
  [[ -s "$1" ]] || return 1
  grep -qvx 1 "$1" || rc=$?
  (( rc == 1 ))
}
# 確かめの道具そのものの対照: 記録に「1」以外の値（空・0・unset）が 1 行でも混ざれば不合格、空の記録も不合格。
# 偽の git は 1 なら本物を起動し、空・0・未設定なら起動しない（本物の git --version の出力が出ない）
make_gitspy "$T/gitspy-unit"
for v in 1 '' 0 unset; do
  print -r -- 1 > "$T/nosys-unit.log"; print -r -- "$v" >> "$T/nosys-unit.log"
  if [[ "$v" == 1 ]]; then
    nosys_all_one "$T/nosys-unit.log" || fail "記録が全部 1 なのに、GIT_CONFIG_NOSYSTEM の確かめが不合格"
  else
    ! nosys_all_one "$T/nosys-unit.log" || fail "記録に GIT_CONFIG_NOSYSTEM の「${v}」（1 以外）が混ざっているのに、確かめが合格した"
  fi
done
: > "$T/nosys-unit.log"
! nosys_all_one "$T/nosys-unit.log" || fail "記録が空（git が一度も呼ばれていない）なのに、GIT_CONFIG_NOSYSTEM の確かめが合格した"
for v in 1 '' 0 unset; do
  rm -f -- "$T/gitspy-unit/calls.log"; rc_spy=0
  if [[ "$v" == unset ]]; then
    spy_out="$(/usr/bin/env -u GIT_CONFIG_NOSYSTEM "$T/gitspy-unit/git" --version 2>/dev/null)" || rc_spy=$?
  else
    spy_out="$(GIT_CONFIG_NOSYSTEM="$v" "$T/gitspy-unit/git" --version 2>/dev/null)" || rc_spy=$?
  fi
  if [[ "$v" == 1 ]]; then
    (( rc_spy == 0 )) && [[ "$spy_out" == "git version"* ]] && nosys_all_one "$T/gitspy-unit/calls.log" \
      || fail "偽の git が GIT_CONFIG_NOSYSTEM=1 の呼び出しを本物へ渡していない（rc=$rc_spy）"
  else
    (( rc_spy == 97 )) && [[ -z "$spy_out" ]] && ! nosys_all_one "$T/gitspy-unit/calls.log" \
      || fail "偽の git が GIT_CONFIG_NOSYSTEM「${v}」の呼び出しで本物の git を起動したか、記録しなかった（rc=$rc_spy）"
  fi
done
make_gitspy "$T/gitspy"
chmod 500 "$T/ro"
rc_st2=0
(
  cd "$T/caller-cwd" && /usr/bin/env -i \
    GIT_CONFIG_NOSYSTEM="0" GIT_CONFIG_SYSTEM="$T/fake-sys.gitconfig" \
    HOME="$T/fakehome" PATH="$T/gitspy:$SAFE_PATH" TMPDIR="$T/stl" TMPPREFIX="$T/ro/zsh" \
    LANES_PRIVATE_DENYLIST="rel-deny.txt" LANES_LINT_STRICT="1" \
    /bin/zsh -f "$mini/selftest.sh" --profile all \
    --test lanes/tests/test-probe-plain.sh --test lanes/tests/test-probe-each.sh > "$T/st2.out" 2>&1
) || rc_st2=$?
chmod 700 "$T/ro"
(( rc_st2 == 0 )) || { cat "$T/st2.out" >&2; fail "書込不可 TMPPREFIX・短いリンクの TMPDIR から --every-profile 無しで回した selftest.sh が失敗（rc=$rc_st2）"; }
[[ "$(< "$T/st-each.log")" == "$want_profiles" ]] \
  || fail "書込不可 TMPPREFIX から --every-profile 無しで回した selftest.sh で、構成ごとのテストが 4 構成とも動いていない（selftest.sh 自身の TMPPREFIX の疑い）: $(< "$T/st-each.log")"
[[ "$(< "$T/st-plain.log")" == "claude codex gemini" ]] || fail "構成に依らないテストが最初の構成で 1 回だけ動いていない: $(< "$T/st-plain.log")"
for sock_seen in "${(@f)$(< "$T/st-each-sock.log")}" "${(@f)$(< "$T/st-plain-sock.log")}"; do
  [[ "$sock_seen" == "$T/stl/st."* && "${sock_seen#"$T/stl/st."}" != */* ]] \
    || fail "selftest.sh の既定のソケット逃がし先が、短いリンク側の TMPDIR のままでない（実体の長いパスへ展開した疑い）: $sock_seen"
done
nosys_all_one "$T/gitspy/calls.log" \
  || fail "selftest.sh かテストの git が、git のシステム設定を読む状態で動いた（GIT_CONFIG_NOSYSTEM が 1 でない呼び出し: $(LC_ALL=C sort "$T/gitspy/calls.log" 2>/dev/null | uniq -c | tr '\n' ' ')）"
# 守りを外すと赤になる対照: 小型キットの写しで selftest.sh の GIT_CONFIG_NOSYSTEM=1 を空の値・0・未設定に書き換えて偽の git の下で回すと、
# 記録の確かめが不合格になり、selftest.sh も成功しない（偽の git が本物を起動しないので、キットのリポを読めずに止まる）
for nosys_kind in empty zero unset; do
  # nosys_want: 偽の git の記録に出るはずの値（空の値は空の行）。記録が無いまま合格しないよう、その行があることも確かめる
  case "$nosys_kind" in
    empty) nosys_line='export GIT_CONFIG_NOSYSTEM='; nosys_want='' ;;
    zero)  nosys_line='export GIT_CONFIG_NOSYSTEM=0'; nosys_want='0' ;;
    unset) nosys_line='unset GIT_CONFIG_NOSYSTEM'; nosys_want='unset' ;;
  esac
  mini_nosys="$T/minikit-nosys-$nosys_kind"
  cp -R "$mini" "$mini_nosys"
  lanes_test_assert_repo "$mini_nosys"
  sed "s/^export GIT_CONFIG_NOSYSTEM=1\$/$nosys_line/" "$mini/selftest.sh" > "$mini_nosys/selftest.sh"
  grep -qx "$nosys_line" "$mini_nosys/selftest.sh" && ! grep -qx 'export GIT_CONFIG_NOSYSTEM=1' "$mini_nosys/selftest.sh" \
    || fail "守りを外した selftest.sh の写しを作れていない（用意が誤り: $nosys_kind）"
  make_gitspy "$T/gitspy-$nosys_kind"
  rc_nosys=0
  (
    cd "$T/caller-cwd" && /usr/bin/env -i \
      GIT_CONFIG_NOSYSTEM="0" GIT_CONFIG_SYSTEM="$T/fake-sys.gitconfig" \
      HOME="$T/fakehome" PATH="$T/gitspy-$nosys_kind:$SAFE_PATH" TMPDIR="$T/st-tmp" TMPPREFIX="$T/st-tmp/zsh" \
      /bin/zsh -f "$mini_nosys/selftest.sh" --profile claude-only --test tests/test-probe-st-only.sh > "$T/st-nosys-$nosys_kind.out" 2>&1
  ) || rc_nosys=$?
  grep -qx -- "$nosys_want" "$T/gitspy-$nosys_kind/calls.log" 2>/dev/null \
    || { cat "$T/st-nosys-$nosys_kind.out" >&2; fail "守りを外した selftest.sh（$nosys_kind）の git の呼び出しが、偽の git の記録に残っていない（用意が誤り）"; }
  ! nosys_all_one "$T/gitspy-$nosys_kind/calls.log" \
    || { cat "$T/st-nosys-$nosys_kind.out" >&2; fail "selftest.sh の GIT_CONFIG_NOSYSTEM を $nosys_kind にしても、記録の確かめが赤にならない"; }
  (( rc_nosys != 0 )) || { cat "$T/st-nosys-$nosys_kind.out" >&2; fail "selftest.sh の GIT_CONFIG_NOSYSTEM を $nosys_kind にしたのに、selftest.sh が成功した"; }
done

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
    grep -Eq '^[[:space:]]*source[[:space:]][^#]*_git-isolate\.sh[^#]*;[[:space:]]*lanes_test_conf_isolate[[:space:]]+--keep-tools[[:space:]]+"\$0"[[:space:]]+"\$@"[[:space:]]*;[[:space:]]*shift([[:space:]]*;|[[:space:]]*$)' <<< "$exec_lines"
  else
    grep -Eq '^[[:space:]]*source[[:space:]][^#]*_git-isolate\.sh[^#]*;[[:space:]]*lanes_test_conf_isolate[[:space:]]+"\$0"[[:space:]]+"\$@"[[:space:]]*;[[:space:]]*shift([[:space:]]*;|[[:space:]]*$)' <<< "$exec_lines" \
      && ! grep -Eq '^[^#]*lanes_test_conf_isolate[^#]*--keep-tools' <<< "$exec_lines"
  fi
}

for tf in "$LANES_DIR"/tests/test-*.sh; do
  check_isolate_header "$tf" || fail "冒頭の実行行で lanes_test_conf_isolate [--keep-tools] \"\$0\" \"\$@\"; shift を正しく呼んでいない: ${tf:t}"
done

# 対照: 行頭コメント化・途中コメント化・--keep-tools の過不足・shift の抜けはすべて check_isolate_header が赤にする
sed 's/^\([[:space:]]*source .*_git-isolate\.sh\)/# \1/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr1.sh"
sed 's/;[[:space:]]*lanes_test_conf_isolate/ # ; lanes_test_conf_isolate/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr2.sh"
sed 's/lanes_test_conf_isolate --keep-tools/lanes_test_conf_isolate/' "$LANES_DIR/tests/test-gemini-launcher.sh" > "$T/bad-hdr3.sh"
sed 's/lanes_test_conf_isolate "\$0"/lanes_test_conf_isolate --keep-tools "$0"/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr4.sh"
sed 's/"\$@"; shift;/"$@";/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr5.sh"
sed 's/"\$@"; shift;/"$@"; shift 2;/' "$LANES_DIR/tests/test-doctor.sh" > "$T/bad-hdr6.sh"
for bad_h in "$T"/bad-hdr*.sh; do
  ! check_isolate_header "$bad_h" || fail "コメント化または --keep-tools 不一致のヘッダを見逃した: ${bad_h:t}"
done
pass "selftest.sh は README の 3 項目だけを渡し、自身の git もシステム設定を読まず（空の値・0・未設定の守り外しは赤）、小型キット対照試験とコメント除外の冒頭検査（全 28 本）が通る"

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
    LANES_TEST_ISOLATED="1" GIT_CONFIG_NOSYSTEM="0" GIT_CONFIG_SYSTEM="$T/fake-sys.gitconfig" \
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
