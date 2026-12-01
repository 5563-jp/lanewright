#!/bin/zsh -f
# テストを直接回したときも selftest.sh と同じ共通部品（env -i＋一時 HOME）で隔離されることのテスト（Issue #25）。
# 実行: zsh -f lanes/tests/test-conf-isolate.sh
# 確かめること:
#   1. 対照（守りが無い場合）: 作り物の lanes.conf（XDG_CONFIG_HOME）・BASH_ENV・HOME/.zshenv・HOME/.gitconfig（失敗する hooksPath）を置くと、
#      隔離なしではそれぞれが実際に読まれ・発動して結果が変わる（仕掛け自体が有効で、守りを外すと赤になる根拠）
#   2. 直接実行（LANES_TEST_ISOLATED 無し）で、zsh / bash の両方とも lanes_test_conf_isolate が env -i＋一時 HOME で再起動し、
#      子の bash（BASH_ENV）・-f 無しの子の zsh（HOME/.zshenv・ZDOTDIR/.zshenv）・git commit（HOME/.gitconfig の hooksPath / gpgSign）・
#      Gemini 未ログインの呼び出し元 HOME（一時 HOME に空の .gemini/antigravity-cli を用意し本物のスキルも見ない）・
#      Python のバイトコード出力（PYTHONDONTWRITEBYTECODE=1）・設定ファイル（XDG_CONFIG_HOME / HOME/.config / LANES_CONF）・
#      汚染環境変数のすべてを遮断し、制御変数・位置引数・作業場所・標準入力（/dev/null）・終了コード（0 / 77 / 赤）を保つこと
#   3. 一時ファイル・一時フォルダを作れない環境（読み取り専用 TMPDIR / TMPPREFIX）では、lanes_test_conf_isolate が未隔離のまま進まず
#      非 0 で即終了すること。lanes_test_git_unset は一時ファイル無しで GIT_* / GIT_CONFIG* を除去できること。不正引数は exit 2
#   4. selftest.sh（--every-profile を含む）が _git-isolate.sh の共通関数（lanes_test_exec_isolated）を使って各テストを動かし、
#      構成ごとの LANES_TOOLS と一時の LANES_CONF が --keep-tools 無しのテストにも消されずに届くこと（呼び出しを外した写しでは赤になること）。
#      lanes/tests/test-*.sh 全本が冒頭で lanes_test_conf_isolate [--keep-tools] "$0" "$@" を呼んでいること
#   5. 作り物の BASH_ENV・.zshenv・.gitconfig・未ログイン偽 HOME・lanes.conf・汚染環境変数の下で実テストを直接回して緑になること
set -euo pipefail
source "${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate "$0" "$@"; lanes_test_git_isolate
LANES_DIR="${0:A:h:h}"
KIT="${LANES_DIR:h}"
scratch_base="${LANES_SCRATCH:-${TMPDIR:-}}"
[[ -n "$scratch_base" && -d "$scratch_base" ]] || { print -u2 -- 'LANES_SCRATCH か TMPDIR の既存ディレクトリが必要'; exit 2; }
T="$(mktemp -d "${scratch_base%/}/test-conf-isolate.XXXXXX")"; T="${T:A}"
trap 'st=$?; (( st != 0 )) || rm -rf -- "$T"' EXIT

count=0
pass() { count=$(( count + 1 )); print -r -- "ok $count $*"; }
fail() { print -u2 -- "FAIL: $*（$T）"; exit 1; }

# テスト内で使う安全な PATH（本物の HOME は参照しない）
SAFE_PATH="/Library/Developer/CommandLineTools/usr/bin:${PATH:-/usr/bin:/bin}"

# 作り物の汚染環境（未ログインの偽 HOME・.zshenv・ZDOTDIR・BASH_ENV・失敗フック付き .gitconfig・lanes.conf）
# 偽 HOME には .gemini/antigravity-cli を作らず（未ログイン状態）、もし .gemini/antigravity-cli/skills を別ケースで置いても読まれないことも見る
mkdir -p "$T/xdg/lanewright" "$T/fakehome/.config/lanewright" "$T/zdot" "$T/hooks" "$T/wt" "$T/out" "$T/pymod"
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
cat > "$T/fakehome/.gitconfig" <<EOF
[core]
	hooksPath = $T/hooks
[commit]
	gpgSign = true
[gpg]
	program = /nonexistent/gpg
EOF

# このテスト自身も冒頭の lanes_test_conf_isolate で一時 HOME に入っているため、最初の git commit も本物の HOME を見ない
[[ "$HOME" != "$T/fakehome" && -d "$HOME/.gemini/antigravity-cli" && "${LANES_TEST_ISOLATED:-}" == 1 ]] \
  || fail "test-conf-isolate.sh 自体が隔離された一時 HOME で動いていない（HOME=$HOME）"
git -C "$T/wt" init -q -b main; lanes_test_assert_repo "$T/wt"
git -C "$T/wt" config user.name "Test User"
git -C "$T/wt" config user.email "you@example.com"
git -C "$T/wt" commit --allow-empty -qm "test: 初期化"
git -C "$T/wt" remote add origin "https://example.com/owner/my-app.git"

# ---- 1. 対照: 隔離が無ければ XDG_CONFIG_HOME・BASH_ENV・.zshenv・.gitconfig が実際に効く ----
leak="$T/leak-control"
rm -f -- "$leak"
rc=0
out="$(/usr/bin/env -i HOME="$T/fakehome" XDG_CONFIG_HOME="$T/xdg" CONF_ISOLATE_LEAK="$leak" PATH="$SAFE_PATH" TMPDIR="$T/" \
  /bin/bash "$LANES_DIR/chk-run.sh" "$T/wt" --query 2>&1)" || rc=$?
[[ -e "$leak" && "$out" == *"reason=no-record"* ]] || fail "対照の chk-run.sh --query が XDG_CONFIG_HOME の lanes.conf を読んでいない（rc=$rc out=$out）"

v_be="$(/usr/bin/env -i HOME="$T/fakehome" BASH_ENV="$T/bashenv.sh" PATH="$SAFE_PATH" /bin/bash -c 'printf "%s" "${LANES_CHECK_CMD:-}"')"
[[ "$v_be" == "revived_from_bashenv" ]] || fail "対照の BASH_ENV が効いていない: $v_be"

v_ze="$(/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" /bin/zsh -c 'printf "%s" "${LANES_CHECK_CMD:-}"')"
[[ "$v_ze" == "revived_from_home_zshenv" ]] || fail "対照の HOME/.zshenv が効いていない: $v_ze"

mkdir -p "$T/ctl-repo"
git -C "$T/ctl-repo" init -q -b main; lanes_test_assert_repo "$T/ctl-repo"
git -C "$T/ctl-repo" config user.name "Test User"; git -C "$T/ctl-repo" config user.email "you@example.com"
rc_hook=0
/usr/bin/env -i HOME="$T/fakehome" PATH="$SAFE_PATH" git -C "$T/ctl-repo" commit --allow-empty -qm "ctl" >/dev/null 2>&1 || rc_hook=$?
(( rc_hook != 0 )) || fail "対照の .gitconfig（hooksPath / gpgSign）で git commit が失敗していない"
rm -rf -- "$T/wt/logs" "$leak" "$T/ctl-repo"
pass "対照: 隔離が無ければ XDG_CONFIG_HOME・BASH_ENV・.zshenv・.gitconfig が読まれて結果が変わる"

# ---- 2. 直接実行での env -i＋一時 HOME 再起動（zsh / bash・子シェル・Gemini 認証・Python キャッシュ・引数・終了コード）----
mkdir -p "$T/caller-cwd" "$T/sock-in"
print -r -- 'secret-word' > "$T/caller-cwd/rel-deny.txt"

make_probe_script() {
  local sh_line="$1" src_expr="$2" keep_flag="$3" dest="$4"
  cat > "$dest" <<EOF_PROBE
$sh_line
set -euo pipefail
$src_expr; lanes_test_conf_isolate $keep_flag "\$0" "\$@"; lanes_test_git_isolate
mode="\${1:-check}"
case "\$mode" in
  rc77) exit 77 ;;
  rc5)  exit 5 ;;
  args)
    [ ! -t 0 ] && [ -z "\$(cat)" ] || { echo "stdin not empty" >&2; exit 31; }
    printf 'pwd=%s|argc=%d|a2=%s|a3=%s|a4=%s\n' "\$(pwd -P)" "\$#" "\$2" "\$3" "\$4"
    exit 0 ;;
esac
# 1) 自身と子の bash・-f 無しの子の zsh のどれでも汚染変数・BASH_ENV・.zshenv が復活しない
for gone in BASH_ENV ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME PYTHONPYCACHEPREFIX CUSTOM_CALLER_VAR \
    LANES_CHECK_CMD LANES_VERCEL_PROJECT LANES_VERCEL_SCOPE LANES_BASE_BRANCH LANES_COMMANDER LANES_RUNS_ROOT \
    LANES_STALL_MINUTES LANES_CHECK_INTERVAL_MIN LANES_REVIEW_MAX_ROUNDS LANES_REVIEW_REUSE_CHECKS LANES_REVIEW_REQUIRE_CHECKS \
    CLAUDE_MODEL CLAUDE_EFFORT CLAUDE_REVIEW_TOOLS CLAUDE_NO_PREAMBLE CODEX_MODEL CODEX_EFFORT CODEX_REVIEW_SANDBOX \
    GEMINI_MODEL GEMINI_EFFORT GEMINI_NO_PREAMBLE CHK_CACHE STUB_CLAUDE_AUTH LM_NO_VERCEL \
    ANTHROPIC_API_KEY OPENAI_API_KEY GEMINI_API_KEY CLAUDE_CODE_USE_BEDROCK ANTHROPIC_BASE_URL OPENAI_BASE_URL \
    RESEND_API_KEY GH_TOKEN GITHUB_TOKEN GH_HOST; do
  eval "val=\\\${\$gone-__UNSET__}"
  [ "\$val" = "__UNSET__" ] || { echo "still set: \$gone" >&2; exit 11; }
done
sub_bash="\$(/bin/bash -c 'printf "%s|%s" "\${LANES_CHECK_CMD-UNSET}" "\${BASH_ENV-UNSET}"')"
sub_zsh="\$(/bin/zsh -c 'printf "%s|%s" "\${LANES_CHECK_CMD-UNSET}" "\${ZDOTDIR-UNSET}"')"
[ "\$sub_bash" = "UNSET|UNSET" ] || { echo "bash child revived: \$sub_bash" >&2; exit 12; }
[ "\$sub_zsh" = "UNSET|UNSET" ] || { echo "zsh child revived: \$sub_zsh" >&2; exit 13; }

# 2) 一時 HOME（.config と空の .gemini/antigravity-cli あり）・LANES_CONF・偽 gh・スタブ CLI・制御変数の確認
[ "\$LANES_TEST_ISOLATED" = "1" ] || exit 14
[ "\$HOME" != "$T/fakehome" ] && [ -d "\$HOME/.config" ] && [ -d "\$HOME/.gemini/antigravity-cli" ] || exit 15
[ "\$LANES_CONF" = "\$HOME/.config/lanewright/lanes.conf" ] && [ ! -e "\$LANES_CONF" ] || exit 16
[ "\$LANES_NOTIFY" = "0" ] && [ "\$PYTHONDONTWRITEBYTECODE" = "1" ] && [ "\$GIT_ALLOW_PROTOCOL" = "file" ] || exit 17
[ "\$CLAUDE_BIN" = "$LANES_DIR/tests/stubs/claude" ] && [ "\$CODEX_BIN" = "$LANES_DIR/tests/stubs/codex" ] && [ "\$GEMINI_BIN" = "$LANES_DIR/tests/stubs/agy" ] || exit 18
[ "\$LANES_TEST_SOCKET_ROOT" = "$T/sock-in" ] && [ "\$LANES_TEST_PGBIN" = "$T/pgbin" ] || exit 19
[ "\$LANES_PRIVATE_DENYLIST" = "$T/caller-cwd/rel-deny.txt" ] && [ "\$LANES_LINT_STRICT" = "1" ] && [ "\$LANES_LINT_KIT" = "$T/lint-kit" ] && [ "\$TEST_CHK_RUN_ROOT" = "$T/chk-root" ] || exit 20
rc_gh=0; gh auth status >/dev/null 2>&1 || rc_gh=\$?
[ "\$rc_gh" = "4" ] || { echo "gh rc=\$rc_gh" >&2; exit 21; }

# 3) 一時 HOME で git commit が hooksPath / gpgSign に邪魔されず成功する
mkdir -p "\$TMPDIR/g"
git -C "\$TMPDIR/g" init -q -b main; lanes_test_assert_repo "\$TMPDIR/g"
git -C "\$TMPDIR/g" config user.name "Test User"; git -C "\$TMPDIR/g" config user.email "you@example.com"
git -C "\$TMPDIR/g" commit --allow-empty -qm "test: isolated commit"

# 4) Gemini 未ログインの呼び出し元 HOME でも lanes_gemini_auth_state が subscription を返し、呼び出し元 HOME のスキル一覧も読まれない
gem_state="\$(/bin/zsh -fc 'LANES_DIR="\$1"; source "\$LANES_DIR/_common.sh"; print -r -- "\$(lanes_gemini_auth_state)|\$(lanes_gemini_read_allow "\$2")"' _ "$LANES_DIR" "\$TMPDIR/g")"
[ "\$gem_state" = "subscription|[]" ] || { echo "bad gem_state: \$gem_state" >&2; exit 22; }

# 5) -B 無しの python3（pycache_prefix 無しを含む）でも __pycache__ / .pyc を一切作らない
( cd "$T/pymod" && python3 -c 'import sys; sys.pycache_prefix = None; import sample_mod; assert sys.dont_write_bytecode' )
[ ! -d "$T/pymod/__pycache__" ] && [ -z "\$(find "\$HOME" "$T/pymod" -name '*.pyc' 2>/dev/null)" ] || { echo "pyc created" >&2; exit 23; }

# 6) キットのスクリプト群が設定ファイルを読まず既定値で動く
rc_chk=0
out_chk="\$(LANES_CHECK_CMD="" /bin/bash "$LANES_DIR/chk-run.sh" "$T/wt" 49999 "$T/out" 2>&1)" || rc_chk=\$?
[ "\$rc_chk" = "2" ] || { echo "chk rc=\$rc_chk: \$out_chk" >&2; exit 24; }
rc_qa=0
/bin/zsh -f "$LANES_DIR/prepare-screen-qa.sh" "$T/wt" "iso-qa" >/dev/null 2>&1 || rc_qa=\$?
[ "\$rc_qa" = "2" ] || exit 25
py_val="\$(/bin/zsh -fc 'set -euo pipefail; LANES_DIR="\$1"; source "\$LANES_DIR/_common.sh"; source "\$LANES_DIR/review-dedup.zsh"; cd "\$LANES_DIR"; v="\$(python3 -c "import vercel_autoredeploy as va; print(va.PROJECT)")"; print -r -- "\$LANES_TOOLS|\$v|\$(rvd_escalate 6 \"VERDICT: NEEDS_FIX\" STOP_P0P1)"' _ "$LANES_DIR")"
printf '%s\n' "\$py_val"
EOF_PROBE
  chmod +x "$dest"
}

dirty_caller_env=(
  HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh"
  XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state"
  LANES_CONF="$T/caller.conf" CONF_ISOLATE_LEAK="$leak" ZSHENV_MARK="$T/zshenv-leaked"
  PATH="$SAFE_PATH" TMPDIR="$T/run-root"
  CUSTOM_CALLER_VAR="should_not_pass"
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
  LANES_TEST_SOCKET_ROOT="$T/sock-in" LANES_TEST_PGBIN="$T/pgbin"
  LANES_PRIVATE_DENYLIST="rel-deny.txt" LANES_LINT_STRICT="1" LANES_LINT_KIT="$T/lint-kit" TEST_CHK_RUN_ROOT="$T/chk-root"
  LANES_TOOLS="claude codex"
)

for sh_kind in zsh bash; do
  mkdir -p "$T/run-root"
  rm -f -- "$leak" "$T/zshenv-leaked"
  if [[ "$sh_kind" == zsh ]]; then
    probe="$T/probe-zsh.sh"; probe_keep="$T/probe-zsh-keep.sh"
    make_probe_script '#!/bin/zsh -f' "source ${(qq)LANES_DIR}/tests/_git-isolate.sh" "" "$probe"
    make_probe_script '#!/bin/zsh -f' "source ${(qq)LANES_DIR}/tests/_git-isolate.sh" "--keep-tools" "$probe_keep"
    runner=(/bin/zsh -f)
  else
    probe="$T/probe-bash.sh"; probe_keep="$T/probe-bash-keep.sh"
    make_probe_script '#!/bin/bash' "source ${(qq)LANES_DIR}/tests/_git-isolate.sh" "" "$probe"
    make_probe_script '#!/bin/bash' "source ${(qq)LANES_DIR}/tests/_git-isolate.sh" "--keep-tools" "$probe_keep"
    runner=(/bin/bash)
  fi

  got="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" check)" \
    || fail "$sh_kind の直接実行隔離に失敗"
  [[ "$got" == "claude codex gemini||ESCALATE" ]] || fail "$sh_kind（--keep-tools 無し）の既定値・構成が期待と違う: $got"
  [[ ! -e "$leak" && ! -e "$T/zshenv-leaked" && ! -d "$T/fake-pyc" ]] || fail "$sh_kind で設定ファイル・.zshenv・キャッシュ先が漏れた"
  [[ -z "$(ls -A "$T/run-root")" ]] || fail "$sh_kind の正常終了後に一時フォルダが残った"

  # 呼び出し元 HOME にスキルがあっても一時 HOME へ切り替わるため lanes_gemini_read_allow に混入しない
  mkdir -p "$T/fakehome-skill/.gemini/antigravity-cli/skills/fake-skill" "$T/fakehome-skill/.config"
  print -r -- '# fake' > "$T/fakehome-skill/.gemini/antigravity-cli/skills/fake-skill/SKILL.md"
  got_skill="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" HOME="$T/fakehome-skill" "${runner[@]}" "$probe" check)" \
    || fail "$sh_kind（スキル付き HOME）の直接実行隔離に失敗"
  [[ "$got_skill" == "claude codex gemini||ESCALATE" ]] || fail "$sh_kind（スキル付き HOME）の結果が期待と違う: $got_skill"

  got_keep="$(cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe_keep" check)" \
    || fail "$sh_kind --keep-tools の直接実行隔離に失敗"
  [[ "$got_keep" == "claude codex||ESCALATE" ]] || fail "$sh_kind --keep-tools が呼び出し元の LANES_TOOLS を引き継いでいない: $got_keep"

  # 位置引数（空白・空文字・--keep-tools を含む）・作業場所・標準入力（/dev/null）・終了コード（77・5）の伝達と後片付け
  arg_out="$(cd "$T/caller-cwd" && print -r -- 'unexpected-stdin' | /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" args "a b" "" "--keep-tools")" \
    || fail "$sh_kind の引数・stdin 伝達に失敗"
  [[ "$arg_out" == "pwd=${T}/caller-cwd|argc=4|a2=a b|a3=|a4=--keep-tools" ]] || fail "$sh_kind の引数・作業場所が変わった: $arg_out"
  rc77=0; (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc77) || rc77=$?
  rc5=0;  (cd "$T/caller-cwd" && /usr/bin/env -i "${dirty_caller_env[@]}" "${runner[@]}" "$probe" rc5)  || rc5=$?
  (( rc77 == 77 && rc5 == 5 )) || fail "$sh_kind の終了コード伝達に失敗（rc77=$rc77 rc5=$rc5）"
  [[ -z "$(ls -A "$T/run-root")" ]] || fail "$sh_kind の 77 / 空失敗の後に一時フォルダが残った"
  pass "$sh_kind: env -i＋一時 HOME で BASH_ENV・.zshenv・.gitconfig・未ログイン HOME・Python キャッシュを遮断し、引数と終了コードを保つ"
done

# ---- 3. 一時ディレクトリを作れないときは未隔離のまま進めず非 0 で止まる。git 変数除去は一時ファイル不要 ----
mkdir -p "$T/ro"
chmod 500 "$T/ro"
for sh_kind in zsh bash; do
  if [[ "$sh_kind" == zsh ]]; then runner=(/bin/zsh -fc); else runner=(/bin/bash -c); fi
  body_ran="$T/body-ran-$sh_kind"
  rc_ro=0
  /usr/bin/env -i HOME="$T/fakehome" TMPDIR="$T/ro" TMPPREFIX="$T/ro/zsh" LANES_CHECK_CMD="leaked" PATH="$SAFE_PATH" \
    "${runner[@]}" 'set -u; source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate "$2"; : > "$3"' _ "$LANES_DIR" "$T/probe-zsh.sh" "$body_ran" >/dev/null 2>&1 || rc_ro=$?
  (( rc_ro != 0 )) && [[ ! -e "$body_ran" ]] || { chmod 700 "$T/ro"; fail "$sh_kind で一時領域作成不可なのに停止しなかった（rc=$rc_ro）"; }

  # lanes_test_git_unset は TMPDIR=/dev/null・TMPPREFIX 書込不可でも失敗せず GIT_* と GIT_CONFIG* を外す
  git_unset_out="$(/usr/bin/env -i TMPDIR=/dev/null TMPPREFIX="$T/ro/zsh" GIT_DIR=/x GIT_WORK_TREE=/y GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/evil GIT_CONFIG_GLOBAL=/evil PATH="$SAFE_PATH" \
    "${runner[@]}" 'set -euo pipefail; source "$1/tests/_git-isolate.sh"; lanes_test_git_unset; printf "%s|%s|%s" "${GIT_DIR-U}" "${GIT_CONFIG_COUNT-U}" "${GIT_CONFIG_GLOBAL-U}"' _ "$LANES_DIR")" \
    || { chmod 700 "$T/ro"; fail "$sh_kind の lanes_test_git_unset が一時ファイル不可条件で失敗"; }
  [[ "$git_unset_out" == "U|U|U" ]] || { chmod 700 "$T/ro"; fail "$sh_kind の lanes_test_git_unset が変数を残した: $git_unset_out"; }

  # 不明なオプション・スクリプト未指定は exit 2（隔離済みでも同じ）
  for iso_flag in 0 1; do
    rc_bad1=0; rc_bad2=0
    ( LANES_TEST_ISOLATED="$iso_flag" "${runner[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate --bogus "$2"' _ "$LANES_DIR" "$T/probe-zsh.sh" ) >/dev/null 2>&1 || rc_bad1=$?
    ( LANES_TEST_ISOLATED="$iso_flag" "${runner[@]}" 'source "$1/tests/_git-isolate.sh"; lanes_test_conf_isolate' _ "$LANES_DIR" ) >/dev/null 2>&1 || rc_bad2=$?
    (( rc_bad1 == 2 && rc_bad2 == 2 )) || { chmod 700 "$T/ro"; fail "$sh_kind（isolated=$iso_flag）で不正引数が exit 2 にならない（$rc_bad1 / $rc_bad2）"; }
  done
done
chmod 700 "$T/ro"
pass "一時領域を作れないときは未隔離のまま進めず非 0 で止まり、lanes_test_git_unset は一時ファイル無しで動く"

# ---- 4. selftest.sh（--every-profile を含む）の共通部品共用と構成値保持を動作で検査する ----
mini="$T/minikit"
mkdir -p "$mini/lanes/tests"
cp "$KIT/selftest.sh" "$mini/selftest.sh"
cp "$LANES_DIR/tests/_git-isolate.sh" "$mini/lanes/tests/_git-isolate.sh"
cp -R "$LANES_DIR/tests/stubs" "$mini/lanes/tests/stubs"
cp "$LANES_DIR/lanes.env" "$mini/lanes/lanes.env"

# --keep-tools 無しのテストと、# selftest: 構成ごと（--keep-tools 有り）のテストの両方で、
# 4 構成それぞれの LANES_TOOLS・一時 LANES_CONF が届き、BASH_ENV・.zshenv・CUSTOM_CALLER_VAR が遮断されることを確かめる
write_selftest_probe() {
  local header="$1" keep_arg="$2" out_file="$3" dest="$4"
  cat > "$dest" <<EOF_ST_PROBE
#!/bin/zsh -f
$header
set -euo pipefail
source "\${0:A:h}/_git-isolate.sh"; lanes_test_conf_isolate $keep_arg "\$0" "\$@"; lanes_test_git_isolate
source "\${0:A:h:h}/lanes.env"
[[ "\$LANES_TEST_ISOLATED" == 1 ]] || exit 11
[[ "\$LANES_CONF" == "\$HOME/.config/lanewright/lanes.conf" && -d "\$HOME/.gemini/antigravity-cli" ]] || exit 12
[[ "\$PYTHONDONTWRITEBYTECODE" == 1 && -z "\${CUSTOM_CALLER_VAR:-}\${BASH_ENV:-}\${ZDOTDIR:-}" ]] || exit 13
[[ "\$(/bin/bash -c 'printf "%s" "\${LANES_CHECK_CMD-UNSET}"')" == "" ]] || exit 14
[[ "\$(/bin/zsh -c 'printf "%s" "\${LANES_CHECK_CMD-UNSET}"')" == "" ]] || exit 15
print -r -- "\$LANES_TOOLS" >> ${(qq)out_file}
EOF_ST_PROBE
  chmod +x "$dest"
}
write_selftest_probe "# 構成に依存しないプローブ" "" "$T/st-plain.log" "$mini/lanes/tests/test-probe-plain.sh"
write_selftest_probe "# selftest: 構成ごと" "--keep-tools" "$T/st-each.log" "$mini/lanes/tests/test-probe-each.sh"
git -C "$mini" init -q -b main; lanes_test_assert_repo "$mini"
git -C "$mini" add -A
git -C "$mini" -c user.name="Test User" -c user.email="you@example.com" commit -qm "test: minikit"

mkdir -p "$T/st-tmp"
rc_st=0
/usr/bin/env -i HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" XDG_CONFIG_HOME="$T/xdg" \
  CUSTOM_CALLER_VAR="leaked" LANES_CHECK_CMD="false" LANES_TOOLS="bogus" \
  PATH="$SAFE_PATH" TMPDIR="$T/st-tmp" \
  /bin/zsh -f "$mini/selftest.sh" --profile all --every-profile \
  --test lanes/tests/test-probe-plain.sh --test lanes/tests/test-probe-each.sh > "$T/st.out" 2>&1 || rc_st=$?
(( rc_st == 0 )) || { cat "$T/st.out" >&2; fail "汚染環境下の selftest.sh --every-profile が失敗（rc=$rc_st）"; }
want_profiles=$'claude codex gemini\nclaude codex\nclaude gemini\nclaude'
[[ "$(< "$T/st-plain.log")" == "$want_profiles" ]] || fail "--keep-tools 無しのテストへ selftest --every-profile の LANES_TOOLS が届いていない: $(< "$T/st-plain.log")"
[[ "$(< "$T/st-each.log")" == "$want_profiles" ]] || fail "--keep-tools 有りのテストへ selftest の LANES_TOOLS が届いていない: $(< "$T/st-each.log")"

# 守りを外すと赤になる確認: selftest.sh から lanes_test_exec_isolated 呼び出しを外した写し（コメントだけ残す）では汚染環境で赤になる
sed 's/lanes_test_exec_isolated "\$home" "\$tmp" "\$work\/g" "\$socket_root" "\${tools_of\[\$p\]}" "\$t"/# lanes_test_exec_isolated comment only\n    LANES_TEST_ISOLATED=1 LANES_TOOLS="\${tools_of[\$p]}" \/bin\/zsh -f "\$t" < \/dev\/null/' \
  "$mini/selftest.sh" > "$T/selftest-broken.sh"
rc_broken=0
/usr/bin/env -i HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" CUSTOM_CALLER_VAR="leaked" \
  PATH="$SAFE_PATH" TMPDIR="$T/st-tmp" \
  /bin/zsh -f "$T/selftest-broken.sh" --profile claude-only --test lanes/tests/test-probe-plain.sh >/dev/null 2>&1 || rc_broken=$?
(( rc_broken != 0 )) || fail "selftest.sh の lanes_test_exec_isolated 呼び出しを外しても赤にならない"

# lanes/tests/test-*.sh 全本の冒頭呼び出し検査
for tf in "$LANES_DIR"/tests/test-*.sh; do
  top="$(head -95 "$tf")"
  grep -Eq 'source .*_git-isolate\.sh.*;[[:space:]]*lanes_test_conf_isolate([[:space:]]+--keep-tools)?[[:space:]]+"\$0"[[:space:]]+"\$@"' <<< "$top" \
    || fail "冒頭で lanes_test_conf_isolate \"\$0\" \"\$@\" を呼んでいないテストがある: ${tf:t}"
  if grep -qx '# selftest: 構成ごと' <<< "$(head -15 "$tf")"; then
    grep -Eq 'lanes_test_conf_isolate --keep-tools "\$0" "\$@"' <<< "$top" \
      || fail "構成ごとのテストなのに --keep-tools が無い: ${tf:t}"
  else
    ! grep -Eq 'lanes_test_conf_isolate --keep-tools' <<< "$top" \
      || fail "構成ごとでないテストに --keep-tools がある: ${tf:t}"
  fi
done
pass "selftest.sh（--every-profile を含む）が共通関数で環境を組み、構成ごとの値が全テストへ届き、全 28 本が呼んでいる"

# ---- 5. 作り物の BASH_ENV・.zshenv・.gitconfig・未ログイン偽 HOME・lanes.conf の下で実テストを直接回す ----
run_direct_test() {
  local rel="$1"
  local first runner rc=0 sub_tmp="$T/run-${${rel:t}%.sh}"
  mkdir -p "$sub_tmp"
  rm -f -- "$leak" "$T/zshenv-leaked"
  first="$(head -1 "$KIT/$rel")"
  if [[ "$first" == *bash* ]]; then runner=(/bin/bash); else runner=(/bin/zsh -f); fi
  # LANES_TEST_ISOLATED を渡さず env -i から偽 HOME（Gemini 未ログイン・失敗フック付き .gitconfig・汚染 .zshenv）と BASH_ENV を付けて直接回す
  /usr/bin/env -i \
    HOME="$T/fakehome" ZDOTDIR="$T/zdot" BASH_ENV="$T/bashenv.sh" \
    XDG_CONFIG_HOME="$T/xdg" XDG_STATE_HOME="$T/xdg-state" \
    CONF_ISOLATE_LEAK="$leak" ZSHENV_MARK="$T/zshenv-leaked" \
    PATH="$SAFE_PATH" TMPDIR="$sub_tmp/" LANES_SCRATCH="$sub_tmp" \
    LANES_CHECK_CMD="false" LANES_VERCEL_PROJECT="fake-project" LANES_BASE_BRANCH="custom-main" \
    LANES_COMMANDER="claude" LANES_REVIEW_MAX_ROUNDS="9" LANES_STALL_MINUTES="999" LANES_CHECK_INTERVAL_MIN="60" \
    CLAUDE_EFFORT="low" CLAUDE_REVIEW_TOOLS="Edit" CLAUDE_NO_PREAMBLE="1" GEMINI_NO_PREAMBLE="1" \
    PYTHONPYCACHEPREFIX="$T/fake-pyc" CHK_CACHE="$T/fake-cache.tsv" \
    "${runner[@]}" "$KIT/$rel" > "$sub_tmp.log" 2>&1 || rc=$?
  (( rc == 0 )) || { tail -20 "$sub_tmp.log" >&2; fail "作り物の汚染環境・未ログイン HOME の下で $rel が失敗（rc=$rc）"; }
  [[ ! -e "$leak" && ! -e "$T/zshenv-leaked" && ! -d "$LANES_DIR/__pycache__" ]] \
    || fail "$rel の実行中に lanes.conf・.zshenv の読込または lanes/__pycache__ の生成があった"
  pass "直接実行で緑・汚染設定とキャッシュ出力なし: $rel"
}

for rel in \
  "lanes/tests/test-stop-guard.sh" \
  "lanes/tests/test-cleanup-pg-failures.sh"; do
  run_direct_test "$rel"
done

partial=""
if /bin/ps -p "$$" >/dev/null 2>&1 && /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny file-write*)' /usr/bin/true 2>/dev/null; then
  for rel in \
    "lanes/tests/test-chk-run.sh" \
    "lanes/tests/test-chk-regressions.sh" \
    "lanes/tests/test-lanes-monitor.sh" \
    "lanes/tests/test-prepare-screen-qa.sh" \
    "lanes/tests/test-review-dedup.sh" \
    "lanes/tests/test-gemini-launcher.sh"; do
    run_direct_test "$rel"
  done
else
  partial="端末サンドボックス内で /bin/ps と入れ子の sandbox-exec が制限されているため、6 本の直接通し実行は省略（--verify と selftest.sh で実行）"
fi

[[ -z "$partial" ]] || print -r -- "LANES_PARTIAL: $partial"
print -r -- "PASS: $count 件"
